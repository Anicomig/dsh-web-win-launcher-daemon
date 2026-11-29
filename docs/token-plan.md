# Token 方案重构计划

> 状态：待确认。确认后开始实施。
> 分支：基于 `fix/tray-exit-submenu-third-item`（该分支已含「关闭 Daemon 及 dsh web」第三项，尚未提交合并）

---

## 一、要解决的问题

`打开网页` / `打开网页应用` 目前只打开裸地址 `http://127.0.0.1:<port>/`，在没有会话
cookie 的机器上（首次使用、清过站点数据、换浏览器）会被 401 拦住。

`?token=` 能解决，但现状有四个真实缺陷：

| # | 缺陷 | 实测证据 |
|---|---|---|
| 1 | **会读到过期 token** | 最新 6 个日志中仅第 1 个 token 有效（303），其余全部 401 |
| 2 | **托盘启动的 dsh web 不写日志** | `DshWebLauncher.cs` 故意不重定向 stdout（否则托盘退出会断开管道） |
| 3 | **PWA 无法通过命令行携带 token** | `--app-url=...?token=` 实测被丢弃，PWA 仍黑屏报 `authentication required` |
| 4 | **PWA 启动前必须已有 cookie** | 先用浏览器访问带 token 的 URL 种下 cookie 后，PWA 裸启动即可正常进入 |

---

## 二、关键实测结论（本计划的事实基础）

### 2.1 `dsh` 没有日志参数

`dsh web --help` 全部参数：`--host / --port / --no-open / --public-url /
--trusted-host / --tls-cert / --tls-key`。**没有任何日志选项**，token 只能靠捕获 stdout。

### 2.2 token 在进程运行期间就写出（不是退出时才写）

```
t+ 2s  size=0      alive=True
t+ 6s  size=246    alive=True
t+20s  size=1023   alive=True
t+22s  size=1105   token=True  alive=True   ← 进程仍在运行
```

行缓冲增量刷新，约 20 秒后可用。

### 2.3 token 有效性判据可靠且可重复

```
GET /?token=<候选>  →  303 = 有效
                    →  401 = 过期/无效
```

同一 token 连测两次均为 303（`launchToken` 是进程级常量，非一次性 nonce），
因此探测**不会消耗** token。

### 2.4 PWA 的四组对照实验（清 cookie 后）

| # | 操作 | 结果 |
|---|---|---|
| 1 | PWA 裸启动 | ❌ 黑屏 `dsh web authentication required` |
| 2 | PWA + `--app-url=?token=` | ❌ 同样黑屏 |
| 3 | PWA + `--app-url`，关闭残留窗口重测 | ❌ 同样黑屏 |
| 4 | **先用浏览器带 token 访问，再裸启动 PWA** | ✅ 完整进入 |

结论：**cookie 是 PWA 唯一可用的认证通道，且必须由浏览器侧请求先种下。**

---

## 三、方案设计

### 3.1 新增 `token.json`（两处启动路径统一写）

位置：`<安装根>\token.json`（与 `DshLauncherDaemon.exe` 同目录）

```json
{
  "token": "<43-char-token-占位符>",
  "port": 3080,
  "pid": 12345,
  "pidStart": "2026-11-28T22:18:56.123+08:00",
  "writtenAt": "2026-11-28T22:19:24.456+08:00",
  "source": "daemon"
}
```

| 字段 | 用途 |
|---|---|
| `token` | 待验证的候选值 |
| `port` | 与当前配置端口比对，防串端口 |
| `pid` | 写入者的 PID |
| `pidStart` | 该 PID 的进程启动时间，**防 PID 复用** |
| `writtenAt` | 诊断用 |
| `source` | `daemon` / `tray`，诊断用 |

**写入方**：
- **daemon**：`Start-DshWeb` 捕获 stdout 时，解析到就绪行即写 `token.json`
- **托盘启动**：`DshWebLauncher` 改为 `-RedirectStandardOutput <临时文件>`（**不用管道**，
  因此托盘退出不会影响子进程），解析后写同一份 `token.json`

**清理方**：daemon 停止 / 托盘停止 dsh web 时删除该文件（避免留下僵尸凭证）。

### 3.2 三层校验（全部通过才认为 token 可用）

```
第 1 层：port   == 当前配置端口
第 2 层：pid    仍在运行 && 进程启动时间 ≈ pidStart（容差 ±3s）
第 3 层：GET /?token=<token> 返回 303
```

任一层失败 → 视为「无有效 token」。第 3 层是最终判据，能识破一切过期情况。

**性能**：三层均为本地操作；HTTP 探测约 5–50ms，超时上限 800ms。
按你的选择（B 方案），**每次右键都探测**，不做缓存，保证永不使用旧 token。

### 3.3 PWA 模式自动种 cookie（B 方案）

点击父项「打开网页应用」时：

```
token 有效 → 静默 GET /?token=<token>（种下 cookie）→ 启动 PWA
token 无效 → 直接启动 PWA（与现状一致）
```

静默请求由托盘发出，失败不打扰用户（PWA 仍会照常启动，能进就进）。

---

## 四、菜单文字（最终）

### 4.1 网页模式（openMode = browser）

**token 有效**
```
打开网页 (3080)                    ▶
 ├─ 复制 localhost/token
 └─ localhost:3080
```
- 点击父项 → 默认浏览器打开 **带 token** 的地址（顺带刷新 cookie）
- `复制 localhost/token` → 剪贴板写入带 token 的地址
- `localhost:3080` → 剪贴板写入裸地址

**token 无效**
```
打开网页 (3080)
 └─ localhost:3080
```
- 点击父项 → 默认浏览器打开裸地址
- 含 token 的项**不显示**

### 4.2 网页应用模式（openMode = app）

**token 有效**
```
打开网页应用 (3080)                ▶
 ├─ 打开网页
 ├─ 复制 localhost/token
 └─ localhost:3080
```
- 点击父项 → 静默种 cookie → 启动 PWA
- `打开网页` → 默认浏览器打开**带 token** 的地址

**token 无效**
```
打开网页应用 (3080)                ▶
 ├─ 打开网页
 └─ localhost:3080
```
- 点击父项 → 直接启动 PWA（不种 cookie）
- `打开网页` **保留**（cookie 失效时唯一补救通路），打开裸地址
- `复制 localhost/token` **不显示**

### 4.3 文字对照表

| 位置 | 网页模式 | 网页应用模式 | token 无效时 |
|---|---|---|---|
| 父项 | `打开网页 (3080)` | `打开网页应用 (3080)` | 文字不变 |
| 子项 1 | —（无） | `打开网页` | `打开网页`（仅 app 模式） |
| 子项 2 | `复制 localhost/token` | `复制 localhost/token` | **隐藏** |
| 子项 3 | `localhost:3080` | `localhost:3080` | `localhost:3080` |

> 端口为动态值（读 `cfg.WebPort`）。父项文字不随 token 状态变化。

### 4.4 退出区（不受 token 影响，始终 3 项）

```
退出 Launcher                      ▶
 ├─ 关闭 Daemon 及 dsh web
 ├─ 退出 Daemon 及 Launcher
 └─ 关闭 dsh web，Daemon 及 Launcher
```
父项点击 = 仅退出托盘。

---

## 五、改动清单

| 文件 | 改动 |
|---|---|
| `DshLauncher/Tray/TokenStore.cs` | **新增**。`token.json` 读写、三层校验、原子写入 |
| `DshLauncher/Tray/WebTokenReader.cs` | 保留日志扫描作为**回退来源**；主路径改为 `TokenStore` |
| `DshLauncher/Tray/ContextMenuBuilder.cs` | 菜单项重构（按第四节文字）、token 状态驱动显示/隐藏、PWA 种 cookie |
| `DshLauncher/Tray/DaemonController.cs` | `OpenWeb` 改为「有效 token 优先」；PWA 模式先种 cookie |
| `DshLauncher/Tray/DshWebLauncher.cs` | 托盘启动改为重定向到**文件**（非管道），解析后写 `token.json` |
| `DshLauncher/DshLauncher/Tray/TrayConfig.cs` | 增加 `InstallRoot`（`token.json` 定位用） |
| `DshLauncherDaemon.ps1` | 捕获就绪行时写 `token.json`；进程退出/停止时删除 |
| `scripts/_Common.ps1` | 卸载 / `Fixed.cmd` 重置时清理 `token.json` |
| `.gitignore` | 忽略 `token.json`（含实时凭证，绝不入库） |

---

## 六、验证计划

| 项 | 方法 | 通过标准 |
|---|---|---|
| JSON 写入 | daemon 启动后读 `token.json` | 字段完整，`pid` 与 3080 的 node 一致 |
| 三层校验 | 构造 4 种伪造 JSON（错端口 / 死 PID / PID 复用 / 旧 token） | 全部判定为无效 |
| 探测可靠性 | 同一 token 连测 3 次 | 均 303 |
| 菜单文字 | 反射构造菜单，遍历 4 种状态 | 与第四节完全一致 |
| PWA 种 cookie | 清 cookie → 点父项 | PWA 正常进入（非黑屏） |
| 网页模式带 token | 清 cookie → 点父项 | 浏览器直接进入（非 401） |
| 回归 | Node 16 / C# 19 / selftest 33 / page-test 76 | 全绿 |

---

## 七、回滚

单个提交，`git revert` 即可。`token.json` 为新增文件，删除无副作用。
`DshWebLauncher` 的重定向改动独立成一段，可单独回退。

---

## 八、风险与对策

| 风险 | 对策 |
|---|---|
| 托盘重定向文件后，托盘退出是否影响 dsh web | 已确认：文件句柄非管道，托盘退出不影响子进程；实施后实测验证 |
| 每次右键 HTTP 探测拖慢菜单 | 本地回环，实测 5–50ms；设 800ms 上限，超时视为无效 |
| `token.json` 泄露凭证 | 已加入 `.gitignore`；停止 dsh web 时删除 |
| 20 秒内 token 尚未写出 | 三层校验会判为无效，菜单自动降级；用户稍后右键即可 |
| daemon 与托盘同时写 JSON | 原子写（临时文件 + `File.Replace`），以最后写入为准 |
