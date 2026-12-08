# scripts —— 安装 / 修复 / 卸载脚本

这里的 `.cmd`（`Install.cmd` / `Initialization.cmd` / `uninstall.cmd` / `Fixed.cmd`）
都只是**薄包装**（纯 ASCII，避免批处理按控制台代码页解析中文出问题），真正的逻辑是同目录的 `.ps1`。

**发行版里没有 `scripts\`**：安装包把 `Install.ps1` / `_Common.ps1` / `Migrate.ps1` /
`default-config.ps1` 内嵌进 `Install.exe`，装到 `{tmp}` 执行完即删；卸载器
`uninstall.exe` 把 `Uninstall.ps1` + `_Common.ps1` 按原字节内嵌。所以用户机器上
只有 `.exe`，这些脚本仍然只有一份实现。

| 文件 | 干什么 | 会不会改 `DshLauncherDaemon_Config.ps1` |
|---|---|---|
| `Install.ps1` | 安装 / dev 树初始化：修安装位置相关的一切 + 建 `log\` + 生成 `defaults.json` + 写 `install.json` + 跑完整数据校验 | **不会**（文件不存在时按模板生成一次） |
| `Initialization.ps1` | 文件夹被移动/改名后修复绝对路径：`DshLauncher.json`、**4 个 `.lnk`**；启动文件夹**已有**同名项才覆盖 | **不会** |
| `Uninstall.ps1` | 三段式：安装数据 / 安装目录 / 用户数据，逐项问，默认全不 | 由你决定（第 3 段删的是整个数据目录） |
| `Fixed.ps1` | 五项修复菜单（重置配置、重建 defaults、**重建快捷方式**、修 JSON、修编码） | **只有它会**整体覆盖，且先备份 |
| `Migrate.ps1` | 旧布局（`<根>\DshLauncher\`）→ 新布局的迁移；**只搬用户数据，不覆盖刚装的二进制** | 迁移时会合并旧值 |
| `_Common.ps1` | 上面几个共用的函数库 | — |
| `tests\Run-Tests.ps1` | PowerShell 测试入口（884 条断言，`-Filter <名字>` 可只跑一部分） | — |

### 什么时候跑哪个

| 场景 | 跑什么 |
|---|---|
| 新机器 / 新用户 | 发行版：`Install.exe`；源码树：`scripts\Install.cmd` |
| 整个文件夹被移动或改名 | 发行版：重启托盘（自愈）；源码树：`scripts\Initialization.cmd` |
| 卸载 | 发行版：`uninstall.exe`；源码树：`scripts\uninstall.cmd` |
| 配置被改坏、想整体重置 | `scripts\Fixed.cmd`（唯一会覆盖配置的入口） |
| 从 0.3.0 的旧布局升级 | `Install.exe` 会自动检测并调用内嵌的 `Migrate.ps1` |

## 职责边界（重要）

改配置只有两条路：直接编辑 `DshLauncherDaemon_Config.ps1`，或在
`confighost\DshConfigHost.exe` 窗口里改。`Install` 与 `Initialization` **都不碰它**。
整体重置是 `Fixed.cmd` 的职责 —— 这样"装一遍就把我的配置冲掉"这种事不会发生。

默认值的唯一来源是 `src\confighost\default-config.ps1`：`defaults.json` 和整体重置
都从它推导，两处不再各自维护字段清单。

## 礼貌退出：为什么卸载不用 Kill

托盘（C#）与守护进程（PS2EXE）都是没有输入通道的进程：前者是 WinExe，
后者是 `-noConsole` 的宿主。外部想让它们退出，只能 `Kill` —— 那样它们
来不及写完日志，调用方也无法区分「正常退出」和「被杀」。

两边各建一个同名的**命名事件**，外部 `Set` 一下就请它们自己退：

```
Local\DshLauncher.<Tray|Daemon>.Exit.<sha256(小写化的安装根) 的前 8 字节>
```

- 派生算法在**三处**必须逐字节一致：`_Common.ps1` 的 `Get-ExitEventName`、
  `src\shared\ExitSignalName.cs` 的 `ExitSignalName.For`、守护进程里内联的
  `Get-DaemonExitEventName`（它刻意不 dot-source `_Common.ps1`）。
  一致性由 `tests\ExitSignal.Tests.ps1` 的跨语言 parity 钉住。
- 用安装根做哈希，所以同一台机器上**两棵树（dev 与真机安装）互不干扰**。
- `Request-GracefulExit` 只发信号、等进程消失，**不 Kill**；是否升级到强杀
  由调用方决定（卸载里默认强杀，`-NoKillRunning` 关掉）。
- **`node.exe` 不在这个体系里**：它由托盘菜单按需启停，卸载一律不碰。

## 路径规则：数据目录 vs 安装根

安装位置与用户数据是**分开**的，所有脚本都按同一套规则推导（`docs\path-rules.md`）：

- **安装根** = 组件 exe 目录的上一级；日志在 `<安装根>\log\`；
- **数据目录**按 4 条优先级：显式 `-DataDir` → `DSH_LAUNCHER_DATA` 环境变量 →
  `<安装根>\data\` **目录存在** → `%APPDATA%\DshLauncher\`。

所以发行版的数据在 `%APPDATA%\DshLauncher\`，dev 树的数据在 `dist\dev-install\data\`，
两者天然隔离。脚本里拼路径一律用 `[System.IO.Path]::Combine`（`Join-Path` 在盘符
不存在时返回空，会与 C# 侧分叉）。

## 写 `DshLauncher.json` 时必须保留打开方式

那份 JSON 里除了本脚本负责的 `daemonExe` / `webPort`，还有配置窗口写入的
**`openMode` / `edgeAppId`**（「打开方式」）。`Write-JsonConfig` 只管前两个键，
但必须把后两个**原样读出来再写回去** —— 否则 `Install.ps1` 或 `Initialization.ps1`
跑一次就会把用户的打开方式重置成默认浏览器。

`daemonExe` 现在写成**相对安装根**的相对路径（`daemon\DshLauncherDaemon.exe`），
这样安装根可以整体搬动而不失效。

改动这个函数后请跑一次 `Install.cmd`，确认 `DshLauncher.json` 里的
`openMode` 没被改成 `browser`。

## 四个快捷方式：谁维护、什么时候

| 快捷方式 | 位置 | 用途 | 维护者 |
|---|---|---|---|
| `DshLauncher.lnk` | 安装根目录 | 双击启动托盘（`WindowStyle = 1`） | `Install.ps1` / `Initialization.ps1` / `Fixed.ps1`（第 3 项）/ **托盘启动时自愈** |
| `DshLauncherDaemon.lnk` | 安装根目录 | 双击启动守护进程（`WindowStyle = 1`） | 同上 |
| `LaunchDshLauncherDaemon.lnk` | `launcher\` | 守护进程开机自启的**源文件**（指向 VBS，`WindowStyle = 7`） | 同上 |
| `LaunchDshLauncher.lnk` | `launcher\` | 托盘开机自启的**源文件**（直接指托盘 EXE，`WindowStyle = 7`） | 同上 |

- 安装根那两个是给用户**手动双击**的入口，**始终存在**；`launcher\` 下那两个只是
  源文件，装不装进启动文件夹由用户在配置窗口决定。
- 四个都由 `Write-AutostartShortcut` 重建，唯一区别是目标与 `-WindowStyle`。
- 托盘启动时 `ShortcutSelfHeal.EnsureAll` 会校验并重建这四个（目标文件不存在就跳过，
  不会制造死链）—— 所以搬目录后用户不需要跑任何脚本。
- `Test-InstallIntegrity` 会把安装根那两个当必备项检查：
  缺失 → `FAIL`，指向错文件 → `WARN`。
- 卸载时它们随「安装目录的内容」一起删。

## 约定

- **所有 `.ps1` 必须是 UTF-8 带 BOM**。Windows PowerShell 5.1 读无 BOM 的文件时按
  本机 ANSI（中文机器是 GBK）解码，中文注释会变乱码并**破坏字符串/here-string 的
  边界**，报出指向错误行号的"字符串缺少终止符"这种误导性错误。
- 用编辑器/工具改完 `.ps1` 后**务必复查首三字节是 `EF BB BF`**：
  有些编辑器与自动化工具保存时会悄悄去掉 BOM。
- **文件开头的说明请用 `#` 行注释，不要用 `<# ... #>` 块注释。**
  块注释依赖**第一个字符**是 `<#`；一旦那个标记丢了（改文件的工具吃掉首行时就会），
  整段说明会变成裸文本，PowerShell 把每行的第一个词当命令名 →
  运行期报 "`'========='` 不是 cmdlet"，而**语法解析器却报 0 错误**
  （裸词在 PowerShell 里是合法的命令调用）。这个坑在本项目里中过 4 次。
- **判断 `.ps1` 有没有坏，不能只看 `Parser::ParseFile` 的错误数**（见上一条），
  要真正点载一次：`powershell -NoProfile -Command ". '<路径>'"`
- 不注册任何协议、不写 HKLM（清理遗留的 `dshlauncher` 键除外，那是给老用户擦尾巴）。
- 不申请管理员权限。
- 任何一步失败都不静默：收集到 `$script:Problems`，最后统一汇报。

## 测试用的开关

普通用户不需要，但值得知道它们存在（这也是这些脚本能被验证的原因）：

| 脚本 | 开关 | 作用 |
|---|---|---|
| 全部 | `-Root <路径>` | 对指定目录操作 |
| `Install.ps1` | `-DataDir <路径>` | 指定数据目录（默认走 `Get-DataDir` 规则） |
| `Install.ps1` | `-Version <v>` | 写进 `install.json` 的版本号（安装器会传 `{#AppVersion}`） |
| `Install.ps1` | `-StartupDir <路径>` | 注入假启动文件夹，避免测试动到真机 |
| `Uninstall.ps1` | `-DryRun` | 只打印要做什么，一个文件不动 |
| `Uninstall.ps1` | `-Answer1/2/3 yes\|no` | 预先给定三段的答案 |
| `Uninstall.ps1` | `-ForceDeleteDir` | 跳过确认词（**仅测试用**，双击时仍需手输） |
| `Uninstall.ps1` | `-NoKillRunning` | 礼貌退出超时后**不**强杀托盘/守护进程（默认会强杀）。注意它**不管 node** |
| `Uninstall.ps1` | `-StartupDir` / `-LocalAppDataDir` | 注入假目录，避免测试动到真实机器 |
| `Fixed.ps1` | `-Fix 1..5` / `-All` / `-DryRun` | 指定修哪几项 / 全修 / 只演示 |
| `Migrate.ps1` | `-SkipProcessCheck` | **仅测试用**：本机若真有托盘在跑，测试没法做进程拦截 |
| 四个 `.cmd` | 环境变量 `DSH_NO_PAUSE=1` | 结尾不 pause。**故意不用命令行参数**：包装器 `%*` 会把哨兵一起传给 `.ps1`，PowerShell 会当成未知参数报错 |

## 跑测试

```powershell
# 全量（884 条断言）
powershell -NoProfile -ExecutionPolicy Bypass -File scripts\tests\Run-Tests.ps1

# 只跑名字里含 Layout 的测试文件
powershell -NoProfile -ExecutionPolicy Bypass -File scripts\tests\Run-Tests.ps1 -Filter Layout
```

`tests\` 下的 `*.Tests.ps1` 共享同一个作用域，所以测试内部的临时变量一律加
`$__dsh` 前缀；**禁止**在测试文件里 `$script:Failures.Clear()`（会抹掉其它文件
已累积的真实失败）。断言库 `TestFramework.ps1` 的断言**永不抛异常**，只累积失败。
