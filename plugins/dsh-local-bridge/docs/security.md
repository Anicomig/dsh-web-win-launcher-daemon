# 安全模型

这条路由会**交出凭据**，所以它自己负责保护自己——因为它在 DSH 的鉴权通道之外
（见 [how-it-works.md](how-it-works.md)）。

## 三层防护

| 防护 | 做法 | 效果 |
|---|---|---|
| **仅 loopback** | `Host` 头必须解析为 loopback 字面量：`localhost` / `127.0.0.1` / `[::1]` / `::1` | 隧道、反代或 DNS rebinding 进来的请求**在铸造 token 之前**就被 403 拒绝 |
| **每次启动的共享密钥** | 启动时 `randomBytes(32)` 生成，base64url 写入 `$DSH_HOME/local-bridge.secret`（0600），调用方必须回传（header 或 query） | 没跟 DSH 一起启动的本机进程猜不到；密钥每次重启轮换 |
| **URL 不落盘** | 带 token 的 URL 只出现在响应体里一次 | 不写文件、不进日志；旧密钥对应的 URL 在重启后自然失效 |

`Host` 头的判定实现：

```js
const LOOPBACK = new Set(["localhost", "127.0.0.1", "[::1]", "::1"]);

function isLoopback(req) {
    const raw = String(req.headers?.host ?? "");
    const bare = raw.startsWith("[")
        ? raw.slice(0, raw.indexOf("]") + 1)   // IPv6 带方括号
        : raw.split(":")[0];                    // 去掉端口
    return LOOPBACK.has(bare);
}
```

注意它取的是 **Host 头**而不是 socket 地址：从同一个 socket 也可能被请求伪造 Host，
所以用 Host 才能挡住经隧道进来的请求。`127.0.0.1.evil.com`、`10.0.0.5`、`0.0.0.0`、
空 Host 全部被拒（单元测试逐条覆盖）。

## 不防御什么

**以同一用户身份运行、且能读取密钥文件的进程。**

这样的进程本来就能附着到 DSH 进程上、读它的内存，加多少层都挡不住。威胁模型是
「走失的本机工具与意外泄露」，不是「已在你账号下运行的恶意软件」。

同理，密钥文件是 0600 但**不是加密的**——它就是一个共享口令。如果本机多用户共享
同一个 `$DSH_HOME`，那么这些用户之间没有隔离。

## 与 cookie 的关系

本插件不签发 cookie，也不碰 cookie。它只把带 token 的 URL 交出去；调用方（浏览器、
托盘）拿这个 URL 访问 `http://127.0.0.1:<port>/?token=...` 时，由 DSH 服务端
兑换成 HttpOnly 的会话 cookie。

`HttpOnly` 意味着 token URL 进入浏览器后，页面脚本读不到 cookie，但 URL 本身会
出现在浏览器历史里。这是 DSH 自身的设计，本插件未改变它。

## 测试覆盖

`test/index.test.js` 里与安全相关的用例（Windows 上 30 通过 / 2 项 POSIX 权限断言
跳过）：

- 非 loopback Host 逐个拒绝：`example.com`、`10.0.0.5:3080`、`127.0.0.1.evil.com:3080`、`0.0.0.0:3080`、空值
- loopback Host 接受：`localhost:3080`、`127.0.0.1:3080`、`[::1]:3080`
- **在铸造任何 URL 之前**就拒绝
- 错误密钥 / 缺失密钥拒绝
- 每次启动密钥都变；旧启动的密钥立即失效
- 响应标记 `no-store`
- 密钥文件只包含密钥本身

两个 POSIX 用例（`0600` 权限、把宽松文件收紧到 `0600`）在 Windows 上跳过：Windows
没有 group/world-readable 权限位，`mode & 0o777` 恒为 `0o666`，断言无意义。插件仍然
在创建时传 `mode: 0o600`，在 POSIX 主机上生效。
