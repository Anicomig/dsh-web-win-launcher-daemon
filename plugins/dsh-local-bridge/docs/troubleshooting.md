# 故障排查

用户向说明见 [README](../README.md)。这里把每种失败对应到具体原因。

## 按 HTTP 状态码

| 状态 | 错误体 | 含义 | 怎么办 |
|---|---|---|---|
| **200** | `{"ok":true,"url":"..."}` | 正常 | — |
| **403** | `{"ok":false,"error":"loopback-only"}` | `Host` 头不是 loopback 字面量 | 请求必须直连 `127.0.0.1`/`localhost`，不能经隧道、反代或 DNS rebinding |
| **403** | `{"ok":false,"error":"bad-secret"}` | 密钥不对 | 重新读 `$DSH_HOME/local-bridge.secret`；若同时跑多个实例，见下一节 |
| **404** | — | 路由不存在，插件没加载 | 用 `dsh plugin add` 登记过吗？装完重启 DSH 进程了吗？ |
| **401** | `{"ok":false,"error":"unauthorized"}` | 路由被挂到了 `/api` 下 | 必须是 `/local-bridge/auth`。这是早期版本的错误 |
| **500** | `{"ok":false,"error":"..."}` | 铸造 URL 时抛异常 | 看 `error` 内容；通常是 `connection` 服务未就绪 |

## 插件列表里看不到 / 显示裸名

| 现象 | 原因 |
|---|---|
| 列表里完全没有 | 只把目录复制进了 `node_modules/`。DSH 看不到未登记的目录（`--dump-config` 里条目为 0）。用 `dsh plugin add` |
| 有，但名字是 `dsh-local-bridge` 而不是 **Get Token URL** | ① 装完没重启 DSH 进程；② `package.json` 的 `exports` 没声明 `"./locale/*.json"`（见 [packaging.md](packaging.md)） |
| 有名字但图标是空白 | 同上，缺 `"./icon"` 或 `icon.svg` 不在包里 |
| `--dump-config` 找不到 | 同「只复制目录」 |

## `bad-secret` 且确实装了插件

最常见的原因是**同时跑了多个 DSH 实例**。密钥文件 `$DSH_HOME/local-bridge.secret` 是
**全局唯一**的：每个实例启动都会覆盖它，所以只有**最后启动的那个**实例的桥接可用，
其它实例会返回 403。

这不是缺陷，是「一个 home 一个密钥」的设计。

处理办法：

- 让每个实例用不同的 `DSH_HOME`（各自的 `local-bridge.secret` 就分开了）
- 或者只用单实例
- 或者接受回退：DshLauncher 托盘在这种情况下会退回读捕获日志

## 插件加载失败：`duplicate exact route`

```
webserver: duplicate exact route "/local-bridge/auth"
```

原因：从 0.1.0 升级时只替换了文件，而 0.1.0 把 `webServer.register()` 返回的
disposer 丢掉了，旧路由在插件卸载后仍留在路由表里。

处理：**完整重启 DSH 进程**（退出再启动，不是重载配置）。若仍失败，说明进程里既没有
路由也没有密钥文件，只能整进程重启。

## 端口不是 3080

插件返回的 URL 用的是**请求的 `Host` 头**里的端口：

```js
const base = `http://${req.headers.host ?? "127.0.0.1:3080"}`;
```

所以请求哪个端口就拿哪个端口的地址。DshLauncher 的托盘按自己配置的 `webPort` 发起
请求，两边天然一致。

## 托盘侧的现象

| 现象 | 原因 |
|---|---|
| 「复制 localhost/token」是灰的/消失 | 桥接不可用**且**没有可回退的日志。先按本文档上面的 HTTP 状态码排查 |
| 能复制但打开是 401 | 拿到的 token 已过期。装了插件的话不应该发生；检查是否装的是旧版本（`dsh plugin list` 看版本号） |
| PWA 窗口空白，提示 `dsh web authentication required` | cookie 过期。托盘右键 →「打开网页」，走浏览器重新登录一次 |

## 需要更多信息时

```bash
# 插件装没装、什么版本
dsh plugin --profile web list | grep dsh-local-bridge

# 插件有没有被组合进配置
dsh --profile web --dump-config | grep -c dsh-local-bridge    # 应为非 0

# 密钥文件在不在
ls -l "$DSH_HOME/local-bridge.secret"    # 或 ~/.dsh/local-bridge.secret

# 直接打路由
curl -sv -H "X-DSH-Bridge-Secret: $(cat ~/.dsh/local-bridge.secret)" \
     http://127.0.0.1:3080/local-bridge/auth
```
