# dsh-local-bridge（内置版）

让**本机工具**直接取得当前 DSH Web 的**带 token 地址**，不必人工从终端复制。

这是 DshLauncher 托盘菜单「复制 localhost/token」与「打开网页」的**主要数据来源**。

- **host 服务**：`connection`、`webServer`（因此只能装在 web profile）
- **路由**：`GET /local-bridge/auth`（故意不在 `/api` 下）
- **要求**：DSH ≥ 0.1.5-rc.1，Node ≥ 20
- **无依赖**：只用 Node 内置模块，不 import 任何 `@deepseek-ai/*`

---

## 为什么需要它

`dsh web` 启动时打印一行就绪信息，里面带着进程级 token：

```
dsh web: http://127.0.0.1:3080/?token=<随机串>
```

裸地址 `http://127.0.0.1:3080/` 会返回 **401**（实测），必须带 token 才能换到会话
cookie。而 token 由进程内 `randomBytes` 生成，**不落盘、不进环境变量**，进程重启就换一个。

进程外的工具（托盘、CLI）想知道「现在这个 token 是什么」，在插件出现前只有两条路：

| 办法 | 问题 |
|---|---|
| 从捕获的 stdout 日志里正则抠 | 托盘自己启动 dsh web 时没有日志；日志可能属于已死实例，会拿到过期 token |
| 让用户手工复制 | token 会进 shell 历史、聊天记录 |

本插件跑在 **DSH 进程内部**，那里 `ctx.connection.authenticatedUrl()` 能**现场铸造**
一个新鲜有效的 URL —— 与上面那行打印的完全同源，但永远不会过期。

---

## 工作方式

```
调用方（托盘 / CLI）
   │
   ├─ 读 $DSH_HOME/local-bridge.secret         ← 每次 DSH 启动重新生成，0600
   │
   └─ GET http://127.0.0.1:<port>/local-bridge/auth
         X-DSH-Bridge-Secret: <secret>
      ↓
      { "ok": true, "url": "http://127.0.0.1:3080/?token=...", "origin": "...", "secretPath": "..." }
```

调用方也可以把密钥放进 query string：`?secret=<secret>`（文档化的回退形式）。

### 为什么路由不在 `/api` 下

DSH 在分发前会先鉴权**整个 `/api` 通道**：

```js
const rejection = connection.requestRejection(req);
if (rejection !== void 0) { res.writeHead(rejection); ...; return; }
```

所以挂在 `/api/...` 的桥接，恰恰会被它要服务的那个**未认证调用方**挡住（鸡生蛋）。
第一版就是这么写的，结果自己的路由返回 401。现在经 `ctx.webServer.register` 挂在
`/local-bridge/auth`，脱离鉴权通道，保护责任随之落到插件自己身上。

---

## 安全模型

路由会交出凭据，因此有三层防护：

| 防护 | 作用 |
|---|---|
| **仅 loopback** | `Host` 头必须是 loopback 字面量（`localhost` / `127.0.0.1` / `[::1]` / `::1`）。隧道或 DNS rebinding 进来的请求**在铸造 token 之前**就被拒绝 |
| **每次启动的共享密钥** | 启动时生成 32 字节随机密钥，写入 `$DSH_HOME/local-bridge.secret`（0600），调用方必须回传 |
| **URL 不落盘** | 带 token 的 URL 只在响应体里出现一次，不写文件、不进日志 |

**不防御**：以同一用户身份运行、且能读取密钥文件的进程 —— 这样的进程本来就能附着到
DSH 进程上。威胁模型是「走失的本机工具与意外泄露」，不是「已在你账号下运行的恶意软件」。

---

## 安装

本插件随 DshLauncher 一起分发，就在本仓库的 `plugins/dsh-local-bridge`。

### 从本仓库安装（推荐）

**GUI 最省事**：复制下面这一整行，粘到 **插件 → 添加插件** 的输入框，回车。

```
github:Anicomig/dsh-web-win-launcher-daemon#path:/plugins/dsh-local-bridge
```

命令行等价写法：

```bash
dsh plugin --profile web add \
  "github:Anicomig/dsh-web-win-launcher-daemon#path:/plugins/dsh-local-bridge"
```

> ⚠️ 不带 `#path:/plugins/dsh-local-bridge` 会失败（仓库根没有 `package.json`）。

### 从本地目录安装

```bash
dsh plugin --profile web add "<DshLauncher 解压目录>/plugins/dsh-local-bridge"
```

或 GUI：**插件 → 添加插件 → 选择本地目录**。

### 装完必须完整重启 DSH

不是重载配置，是**退出进程再启动**。之后：

```bash
dsh plugin --profile web list | grep dsh-local-bridge
curl -s -H "X-DSH-Bridge-Secret: $(cat ~/.dsh/local-bridge.secret)" \
     http://127.0.0.1:3080/local-bridge/auth
```

返回 `{"ok":true,"url":"..."}` 即成功。

> ⚠️ 只把目录复制进 `node_modules/` 是不够的 —— DSH 完全看不到它（`--dump-config`
> 里条目为 0）。必须用 `dsh plugin add` 登记，它会处理 `dsh.bundle.patch`。

---

## 插件页显示

| 项 | 值 | 来源 |
|---|---|---|
| 标题 | **Get Token URL** | `locale/en.json`、`locale/zh.json`、`locale/zh-CN.json` 的 `meta.title` |
| 说明 | 一句话描述 + 用途 | 同上 `meta.description` |
| 图标 | 蓝色节点连接图 | `exports["./icon"]` → `icon.svg` |

上游没有这三样，插件列表里会显示裸包名 `dsh-local-bridge` 和空白图标 —— 这是内置版
补上的。

### 关键：`exports` 必须声明这三个子路径

DSH 是以**包子路径**的形式去读这些资源的：

```
resolve('dsh-local-bridge/locale/en.json')
resolve('dsh-local-bridge/icon')
resolve('dsh-local-bridge/package.json')
```

Node 的 `exports` 字段一旦存在，就会**封死所有未列出的子路径**。少写一行，DSH 拿到的是
`ERR_PACKAGE_PATH_NOT_EXPORTED`，于是静默回退成包名 + 无图标 —— 这正是第一版的现象。

所以 `package.json` 必须有：

```json
"exports": {
  ".": "./lib/index.js",
  "./locale/*.json": "./locale/*.json",
  "./icon": "./icon.svg",
  "./package.json": "./package.json"
}
```

且 `files` 要包含 `locale` 与 `icon.svg`，否则发布包里没有这些文件。

> 对照参考：`dsh-minimax-image` 就是这么写的 —— 它的 `exports` 里同时有
> `"./locale/*.json"`、`"./icon"`、`"./package.json"`，locale 文件名用 `en.json` + `zh.json`。
> 本插件额外多一个 `zh-CN.json`，两种中文区域都覆盖。

---

## 已知限制

**密钥文件是全局唯一的。** 每个 DSH 实例启动都会覆盖
`$DSH_HOME/local-bridge.secret`，所以同时跑多个实例（例如 3080 + 3081）时，只有
**最后启动的那个**桥接可用；另一个会返回 403 `bad-secret`。

这不是缺陷，是「一个 home 一个密钥」的设计使然。单实例日常使用不会遇到。DshLauncher
托盘在这种情况下会自动回退到读捕获日志（可能拿到过期 token，但不会崩）。

---

## 故障排查

| 现象 | 原因 / 处理 |
|---|---|
| `dsh plugin list` 里没有它 | 没用 `dsh plugin add`，只复制了目录 |
| `--dump-config` 找不到 | 同上，或装完没重启 DSH |
| 403 `bad-secret` | 密钥随 DSH 重启轮换了，重新读 `$DSH_HOME/local-bridge.secret`（调用方程序通常会自动）；或者你连的是另一个实例 |
| 403 `loopback-only` | 请求的 `Host` 头不是 loopback 字面量，被设计拒绝 |
| 404 | 插件没加载（未登记 / 未重启） |
| 401 `unauthorized` | 路由被误挂在 `/api` 下，必须是 `/local-bridge/auth` |
| `duplicate exact route` 且桥接一直不通 | 从 0.1.0 升级时只换了文件。**完整重启 DSH 进程** |

密钥文件在进程退出时自动删除。

---

## 测试

```bash
cd plugins/dsh-local-bridge
node --test
```

Windows 上 30 通过 / 0 失败 / 2 跳过（跳过的是 POSIX `0600` 权限断言 —— Windows 没有
group/world-readable 位可断言）。Linux/macOS 上应全绿。

---

## 与上游的关系

本目录是 [jijiwu3526/dsh-local-bridge](https://github.com/jijiwu3526/dsh-local-bridge)
的**内置副本**（MIT），随 DshLauncher 分发，用户不必额外装一个包。

在上游基础上的改动（**插件逻辑 `lib/index.js` 未改**）：

| 改动 | 原因 |
|---|---|
| `exports` 增加 `"./locale/*.json"`、`"./icon"`、`"./package.json"` | **关键修复**。上游的 `exports` 只声明了 `"."`，Node 会封死其余子路径，DSH 读到 `ERR_PACKAGE_PATH_NOT_EXPORTED`，于是标题回退成包名、图标为空 |
| 新增 `icon.svg`（包根） | 上游没有图标，列表里是空白方块 |
| 新增 `locale/en.json`、`locale/zh.json`、`locale/zh-CN.json` | 显示 **Get Token URL** 并带说明 |
| `files` 增加 `locale`、`icon.svg` | 让上述文件进发布包 |
| `test/index.test.js` 两个 POSIX 断言加 Windows 跳过 | 环境差异，非代码缺陷 |
| 版本 0.1.2 → 0.1.4 | 标记内置修改版 |

上游原始说明保留在 [`README.upstream.md`](README.upstream.md)。

---

## 许可

MIT，与上游一致。见 [`LICENSE`](LICENSE)。
