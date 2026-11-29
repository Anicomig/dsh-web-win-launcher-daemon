# 内部工作方式

面向维护者。用户向说明见 [README](../README.md)。

## 数据流

```
调用方（托盘 / CLI）
   │
   ├─ 读 $DSH_HOME/local-bridge.secret         ← 每次 DSH 启动重新生成，0600
   │
   └─ GET http://127.0.0.1:<port>/local-bridge/auth
         X-DSH-Bridge-Secret: <secret>
      ↓
      {
        "ok": true,
        "url": "http://127.0.0.1:3080/?token=...",
        "origin": "http://127.0.0.1:3080",
        "secretPath": "C:\\Users\\<user>\\.dsh\\local-bridge.secret"
      }
```

密钥也可以放进 query string：`?secret=<secret>`（文档化的回退形式，插件两处都读）。

## 关键实现点

| 位置 | 做法 | 为什么 |
|---|---|---|
| 路由注册 | `ctx.effect(() => ctx.webServer.register({...}))` | `register()` 返回一个 disposer；丢掉它会让旧路由在卸载后残留，下次 `apply()` 撞上 `duplicate exact route`，插件静默死掉 |
| 密钥路径 | 每次调用时解析，不用模块级常量 | 模块级常量会冻结首次 import 时的 `DSH_HOME`，之后换 home 就写到客户端找不到的地方 |
| 密钥写入 | 先 `unlinkSync` 再 `writeFileSync(..., {mode:0o600})` | `mode` 只在创建时生效；不先删就可能在极短窗口内保持旧的可读权限 |
| 清理 | `ctx.effect(() => () => unlinkSync(secretPath()))` | `ctx.effect` 接收的是「返回 disposer 的函数」；写成 `() => unlinkSync(...)` 会在启动时立刻执行并注册空清理 |
| token 铸造 | `ctx.connection.authenticatedUrl(base)` | 进程级 `launchToken` 的唯一公开出口，与启动打印的那行完全同源 |

## 为什么路由不在 `/api` 下

DSH 在分发前会先鉴权**整个 `/api` 通道**：

```js
const rejection = connection.requestRejection(req);
if (rejection !== void 0) { res.writeHead(rejection); res.end(...); return; }
await bridge(req, res, fetchHandler, ...);
```

所以挂在 `/api/...` 的桥接，恰恰会被它要服务的那个**未认证调用方**挡住——鸡生蛋。

第一版就是这么写的，结果自己的路由返回 401。

现在经 `ctx.webServer.register` 挂在 `/local-bridge/auth`，脱离鉴权通道。保护该路由的
责任随之落到插件自己身上，见 [security.md](security.md)。

## token 的来源与生命周期

DSH 在 `@deepseek-ai/dsh-client-connection` 里：

```js
function processLaunchToken(owner) {
    const existing = PROCESS_LAUNCH_TOKENS.get(owner);
    if (existing !== void 0) return existing;
    const created = encodeBase64Url(randomBytes(SECRET_BYTES));
    PROCESS_LAUNCH_TOKENS.set(owner, created);
    return created;
}
```

- 进程级常量，**不是一次性 nonce**：同一 token 可反复换取 cookie（实测连测两次都是 303）
- 只存在于内存，不落盘、不进环境变量
- 进程重启即失效
- `authenticatedUrl(baseUrl)` 只是把它拼到 query 上：

```js
authenticatedUrl(baseUrl) {
    const url = new URL(baseUrl);
    url.searchParams.set(TOKEN_QUERY, this.launchToken);
    return url.href;
}
```

这解释了为什么本插件不需要任何「校验 token 是否过期」的逻辑：它每次都是从活着的
进程里现取。

## 与托盘的关系

托盘的 `BridgeClient` 先试桥接，失败才回退到读捕获日志
（`ResolveTokenUrl`）。所以：

- 装了插件 → 永远拿到当前有效地址
- 没装插件 → 回退路径仍可用，但可能拿到过期值（详见 DshLauncher 主 README）
