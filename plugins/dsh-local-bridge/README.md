# dsh-local-bridge（内置版）

DSH 插件：让**本机工具**直接取得当前 DSH Web 的**带 token 地址**，不必人工从终端复制。

这是 DshLauncher 托盘菜单「复制 localhost/token」与「打开网页（含 token）」的**主要数据来源**。

---

## 为什么托盘需要它

`dsh web` 启动时打印一行就绪信息，里面带着进程级 token：

```
dsh web: http://127.0.0.1:3080/?token=<随机串>
```

裸地址 `http://127.0.0.1:3080/` 会返回 **401**（实测），必须带 token 才能换到会话
cookie。而 token 是进程内 `randomBytes` 生成的，**不落盘、不进环境变量**，进程重启
就换一个。

托盘是个独立进程，想知道「现在这个 token 是什么」，在这个插件出现之前只有两条路：

| 办法 | 问题 |
|---|---|
| 从 daemon 捕获的 stdout 日志里正则抠 | 托盘自己启动 dsh web 时没有日志；日志可能是已死实例留下的，会拿到过期 token |
| 让用户手工复制 | 正是本插件要消灭的做法（token 会进 shell 历史、聊天记录） |

本插件跑在 **DSH 进程内部**，那里 `ctx.connection.authenticatedUrl()` 能**现场铸造**
一个新鲜有效的 URL —— 与上面那行打印出来的完全同源，但永远不会过期。

---

## 工作方式

```
托盘（或任何本机工具）
   │
   ├─ 读 ~/.dsh/local-bridge.secret          ← 每次 DSH 启动重新生成，0600
   │
   └─ GET http://127.0.0.1:<port>/local-bridge/auth
         X-DSH-Bridge-Secret: <secret>
      ↓
      { "ok": true, "url": "http://127.0.0.1:3080/?token=..." }
```

路由**故意不在 `/api` 下**。DSH 在分发前会先鉴权整个 `/api` 通道，挂在 `/api/...`
的桥接恰恰会被它要服务的那个未认证调用方挡住（鸡生蛋问题）。

防护来自插件自己：

| 防护 | 作用 |
|---|---|
| 仅 loopback | `Host` 头必须是 loopback 字面量，隧道 / DNS rebinding 进来的请求在铸造 token 之前就被拒 |
| 每次启动的共享密钥 | 32 字节随机密钥，写入 `$DSH_HOME/local-bridge.secret`（0600），调用方必须回传 |
| URL 不落盘 | 带 token 的地址只出现在响应体里一次，不写文件、不进日志 |

不防御：以同一用户身份运行、且能读密钥文件的进程 —— 那样的进程本来就能附着到 DSH。

---

## 安装

```bash
dsh plugin --profile web add <本仓库路径>/plugins/dsh-local-bridge
# 然后完整重启 DSH 进程（不是重载配置）
```

> ⚠️ 只把目录复制进 `node_modules/` 是不够的 —— DSH 会完全看不到它（`--dump-config`
> 里条目为 0）。必须用 `dsh plugin add` 登记，它会自动处理 `dsh.bundle.patch`。

验证：

```bash
dsh plugin --profile web list | grep dsh-local-bridge
curl -s -H "X-DSH-Bridge-Secret: $(cat ~/.dsh/local-bridge.secret)" \
     http://127.0.0.1:3080/local-bridge/auth
```

---

## 与上游的关系

本目录是 [jijiwu3526/dsh-local-bridge](https://github.com/jijiwu3526/dsh-local-bridge)
的**内置副本**（MIT），随 DshLauncher 一起分发，因此用户不必额外装一个包。

在上游基础上的改动：

| 改动 | 原因 |
|---|---|
| `package.json` 增加 `icon` 字段 | 上游没有图标，插件列表里显示为空白方块 |
| 新增 `locale/en.json` + `locale/zh-CN.json` | 上游的列表标题回退成裸包名 `dsh-local-bridge`；现在显示 **Get Token URL** 并带一句说明 |
| `files` 增加 `locale` 与 `assets` | 让上述两个目录进入发布包 |
| 版本号 0.1.2 → 0.1.3 | 标记这是内置修改版 |

插件自身的逻辑（`lib/index.js`）**与上游完全一致，未做修改**。

上游原始说明保留在 [`README.upstream.md`](README.upstream.md)。

---

## 故障排查

| 现象 | 原因 |
|---|---|
| `dsh plugin list` 里没有它 | 没用 `dsh plugin add`，只复制了目录 |
| `--dump-config` 找不到 | 同上，或装完没重启 DSH |
| 403 `bad-secret` | 密钥随 DSH 重启轮换了，重新读 `~/.dsh/local-bridge.secret` |
| 404 | 插件没加载 |
| 401 `unauthorized` | 路由被误挂在 `/api` 下，必须是 `/local-bridge/auth` |
| `duplicate exact route` 且桥接一直不通 | 从旧版升级时只换了文件。**完整重启 DSH 进程**，不是改配置 |

密钥文件在进程退出时自动删除。

---

## 许可

MIT，与上游一致。见 [`LICENSE`](LICENSE)。
