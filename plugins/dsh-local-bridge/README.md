# dsh-local-bridge（内置版）

让**本机工具**直接取得当前 DSH Web 的**带 token 地址**，不必人工从终端复制。

这是 DshLauncher 托盘菜单「复制 localhost/token」与「打开网页」的主要数据来源。

---

## 它是干什么的

`dsh web` 启动时会在终端打印一行：

```
dsh web: http://127.0.0.1:3080/?token=<一串随机码>
```

只有带这串码的地址才能直接进去——裸地址 `http://127.0.0.1:3080/` 会返回 **401**。
而这串码每次启动都换，且只存在于内存里，不会写进任何文件。

于是任何**进程外的工具**（比如 DshLauncher 的托盘）都面临同一个问题：现在这串码是
什么？在插件出现之前，只能靠人从终端复制，于是码会留在 shell 历史和聊天记录里。

本插件跑在 DSH **进程内部**，能现场生成一个新鲜的带码地址，通过本机回环接口交出去。
装好之后：

- 托盘右键 →「复制 localhost/token」拿到的一定是**当前有效**的地址
- 托盘右键 →「打开网页」自动带上有效 token，不会 401
- 换机器、清过 cookie、或者码过期，点一下就能重新登录

---

## 安装

**最省事**：复制下面这一整行，粘到 **插件 → 添加插件** 的输入框，回车。

```
github:Anicomig/dsh-web-win-launcher-daemon#path:/plugins/dsh-local-bridge
```

也可以用命令行：

```bash
dsh plugin --profile web add \
  "github:Anicomig/dsh-web-win-launcher-daemon#path:/plugins/dsh-local-bridge"
```

或者装本地目录（DshLauncher 解压目录里就有这份）：

```bash
dsh plugin --profile web add "<解压目录>/plugins/dsh-local-bridge"
```

GUI 也行：**插件 → 添加插件 → 选择本地目录**。

> 地址里那段 `#path:/plugins/dsh-local-bridge` 不能省。DshLauncher 的仓库里还有
> 托盘程序、配置窗口和脚本，仓库根不是插件包本身。

### 装完要完整重启 DSH

不是重载配置，是**退出进程再启动**。重启后插件列表里应该出现一行
**Get Token URL**（带图标），就是它。

---

## 确认它在工作

```bash
# 1. 看插件在不在
dsh plugin --profile web list | grep dsh-local-bridge

# 2. 直接问它要地址（应返回 {"ok":true,"url":"..."}）
curl -s -H "X-DSH-Bridge-Secret: $(cat ~/.dsh/local-bridge.secret)" \
     http://127.0.0.1:3080/local-bridge/auth
```

两条都通过，说明桥接正常。托盘的「复制 localhost/token」此时一定可用。

---

## 不用它会怎样

**不影响 DshLauncher 的其它功能。** 没装插件时，托盘会退回去读 `dsh web` 捕获的
启动日志来猜 token——在正常重启的情况下也能用，但有两种情况会拿到过期值：

- 托盘自己启动的 dsh web（没有日志可读）
- 日志属于已经退出的旧实例

所以**建议装**，但装了才有完整能力。

---

## 已知限制

**密钥文件是全局唯一的。** 每个 DSH 实例启动都会覆盖
`$DSH_HOME/local-bridge.secret`，所以同时跑多个实例（例如 3080 + 3081）时，只有
**最后启动的那个**桥接可用；另一个会返回 403，托盘随之回退到读日志。

这不是缺陷，是「一个 home 一个密钥」的设计使然。单实例日常使用不会遇到。

---

## 出问题了

| 现象 | 怎么办 |
|---|---|
| 插件列表里没有它 | 没装成功。用上面的 `dsh plugin add` 装，别只复制目录 |
| 装了但列表里还是裸名 `dsh-local-bridge` | 重启 DSH 进程（不是重载） |
| 「复制 localhost/token」是灰的/消失 | DSH 没起来，或插件没加载。先用上面「确认它在工作」的两条命令排查 |
| 托盘能开网页但 PWA 窗口空白 | cookie 过期了。托盘右键 →「打开网页」，走浏览器重新登录一次 |

更细的排障（403、404、401 各自含义）见 [`docs/troubleshooting.md`](docs/troubleshooting.md)。

---

## 更多

| 想了解 | 看这里 |
|---|---|
| 它内部怎么工作、为什么路由不在 `/api` 下 | [`docs/how-it-works.md`](docs/how-it-works.md) |
| 安全模型（三层防护、不防御什么） | [`docs/security.md`](docs/security.md) |
| 显示名/图标怎么配、`exports` 的坑 | [`docs/packaging.md`](docs/packaging.md) |
| 出错的详细对照表 | [`docs/troubleshooting.md`](docs/troubleshooting.md) |
| 与上游项目的差异 | [`docs/upstream-diff.md`](docs/upstream-diff.md) |
| 上游原始说明 | [`README.upstream.md`](README.upstream.md) |

---

## 许可

MIT，与上游一致。见 [`LICENSE`](LICENSE)。
