# 接口对齐表（主表）

> **本文件是跨任务接口的唯一权威。**
> 分支：`refactor/layout`　worktree：`.agents/worktrees/refactor-layout`
> 配套计划：
> - `docs/superpowers/plans/2026-12-04-layout-restructure.md`（B0–B2，Task 1–11）
> - `docs/superpowers/plans/2026-12-04-installer.md`（B3–B4，Task A1–A11）
>
> 简记：B0–B2 的任务记作 `T1`…`T11`；B3–B4 的任务记作 `A1`…`A11`。

---

## 使用方式（子代理必读）

1. **开工前**：只读 §1 主表里与你任务相关的行。**主表是契约，不是你自由发挥的地方**。
   你产出的名字、签名、字段名**必须逐字符合主表**。
2. **发现问题**：若主表与源码实际情况冲突（例如主表说某函数在第 120 行，实际在 140 行），
   **不要自己改主表**，也不要默默按你的想法实现。在 §2 你的任务记录里写：
   `⚠️ 主表冲突：<字段/签名> —— 主表说 X，实际是 Y —— 建议改成 Z`。
3. **完工后**：在 §2 里填你那一节（模板见 §2 开头）。**填写的是「实际产出」**，
   不是「计划产出」的复制。如果和主表一致，写「与主表一致」即可；不一致必须列出差异。
4. **轮到下一个任务**：lead 会核对你的记录、更新 §1 主表、再派下一个任务。
   **下游任务只信主表**。

---

## §0 已知环境约定（所有任务适用）

1. **所有 `.ps1` 一律 UTF-8 带 BOM + CRLF**（PowerShell 5.1 读中文必须有 BOM）。
   与 `scripts\_Common.ps1`、`DshLauncherDaemon.ps1` 保持一致。
2. **所有 `.cmd` 一律纯 ASCII**（批处理按控制台代码页解析中文）。
3. **PowerShell 运行时一律 `powershell.exe`（5.1），不是 `pwsh` 7**。
   禁用 `-AsByteStream`；字节读写一律用 .NET API
   （`[System.IO.File]::ReadAllBytes` / `WriteAllBytes`）。
4. `build/` 目录已由 T1 创建。
5. **测试的红灯必须真实**：`& <不存在的脚本>` 抛 `CommandNotFoundException` 会**中止 `try` 块却不记录失败**，
   导致假绿。任何"先断言某个文件存在再调用它"的测试，**必须显式 `Test-Path` + `Assert-True` 守卫**，
   并用 `if (...) { ... }` 包住后续调用。
6. **本 worktree 与主检出都已设为 Medium 完整性**（2026-12-07 由 lead 执行
   `icacls <path> /setintegritylevel "(OI)(CI)Medium"`）。
   **这不止影响 `dotnet test`** —— 2026-12-07 合并后实测：主检出继承
   `F:\...\projectForDP` 的 **Low** 标签，导致 `pathprobe.exe` 里的
   `Directory.Exists(<tmp>\...\data)` **返回 false**（Low 进程读不到 Medium
   临时目录下新建的子目录），于是数据目录判定回退到 APPDATA，
   PathParity 出现 28 条假失败。
   > 症状识别：**同一份 dll**，用 `xxx.exe` 启动得到 APPDATA，
   > 用 `dotnet xxx.dll` 启动得到正确值 —— 这不是代码问题，是完整性级别。
   > 把产物复制到 `%TEMP%` 下运行就正常，也是同一征兆。
   修复：对**每个检出**（主检出 + 各 worktree）都执行一次上面那条 `icacls`。
   > **必须带 `/T` 递归**：`icacls <path> /setintegritylevel "(OI)(CI)Medium" /T /C`
   > —— 不带 `/T` 的话，**已存在的子目录仍是 Low**，而**新建的子目录会继承父目录的 Low**。
   > 本项目在 2026-12-07 踩了两次同样的坑（主检出一次、新建 dist\tmp 目录一次）。
   > `build\Check-Toolchain.ps1` 现在会报告这项（`OK: integrity — Medium (...)`）。
   迁移到新机器 / 新克隆后要重做。

7. **`src/launcher/build.cmd` 编译完必须 `icacls <exe> /setintegritylevel Medium`** ——
   低完整性的托盘 exe 会**静默注册不上托盘图标**（`Shell_NotifyIcon` 返回 ACCESS_DENIED）。
   `src/daemon/build.cmd` 同理。
8. **`.ps1` 没有 BOM 会静默假绿**（T3 实测）：无 BOM 的中文 `.ps1` 在 PS 5.1 下
   `ParseException`，dot-source 失败但**退出码仍是 0**，断言数为 0。
   新建 `.ps1` 后**先确认能 dot-source**（`powershell -NoProfile -Command ". '<file>'"`）再判红绿。
9. **发行树的 `launcher\` 里没有两个自启 `.lnk` 源文件**（它们是安装期生成的）。
   它们由 `Install.ps1` 运行时创建。**A6 的 `.iss` 不得把 `launcher\*.lnk` 列为 `[Files]` 源** ——
   否则 iscc 因源缺失失败。发行树里 `launcher\` 只有 `DshLauncher.exe` + `LaunchDshLauncherDaemon.vbs`。
10. **发行树的 `daemon\` 里有 `DshLauncherDaemon.ps1`**（源码副本）。
    **2026-12-08 起它不再承载注入的版本号** —— 版本改由 exe 自身的 PE 资源提供
    （PS2EXE `-version` 在构建时写入，脚本运行时用 `FileVersionInfo` 读回），
    所以发行树里的 `.ps1` 是**原样复制**，与源码树逐字节相同。
    这**仍然是有意的**，不是多余文件。
11. **测试统一入口已就位（T4 起）**：所有任务的红绿阶段一律用
    `powershell -NoProfile -ExecutionPolicy Bypass -File scripts\tests\Run-Tests.ps1 [-Filter <名字>]`。
    不要再手写 dot-source 的单文件命令。
12. **测试文件共享同一个作用域**（dot-source 到一起）：
    - 测试内部的临时变量**一律加前缀**（`$__dshXxx`），否则会覆盖 `Run-Tests.ps1` 的循环变量。
    - **禁止**在测试文件里调用 `$script:Failures.Clear()` —— 会把其它测试文件已累积的真实失败一起抹掉。
      需要"从零开始计"时用 delta 探针（记录 `Count` 前后差值）。
13. **`Assert-Throws` 内部固定 `$ErrorActionPreference='Continue'`**，
    保证在 `Run-Tests.ps1`（设了 `Stop`）与手动调用两种环境下结果一致。
14. **拼路径必须用 `[System.IO.Path]::Combine`，不要用 PowerShell 的 `Join-Path`**
    （2026-12-07 lead 实测并修复）：
    `Join-Path 'Z:\nope' '_backup'` 在盘符不存在时**返回空**（非终止错误），
    而 C# 的 `Path.Combine` 正常拼接 → PS 与 C# 的 parity 在"不存在的盘符"用例上分叉
    （`DaemonConfig` / `TrayJson` / `DefaultsJson` / `InstallJson` / `BackupDir` 五个字段变空）。
    `Resolve-DaemonPaths` 已改用 `[System.IO.Path]::Combine`，C# 侧本就用 `Path.Combine`。
    **脚本层（T10 的 `Get-DataDir` / `Get-Layout`）同理用 `[System.IO.Path]::Combine`**，
    否则同一份规则会有两套行为。
    > 注：`Join-Path` 用于"已在磁盘上存在的目录"是安全的；只有**构造假设路径**时必须用 `Path.Combine`。
15. **`WScript.Shell` COM 只保证在交互式桌面会话可用**（T8 实测：本机 5 个快捷方式测试全绿）。
    在服务会话 / 无桌面的 CI 里 `GetTypeFromProgID` 返回 null，`ShortcutSelfHeal.EnsureAll`
    按设计**吞掉异常返回空表** —— 此时那组测试会失败。
    **CI 里应加 `[Trait("Category","RequiresDesktop")]` 并排除，不要删除测试。**
16. **托盘语义变更（T8 起）**：`TrayConfig.DaemonDirectory` 现在返回 `Paths.DaemonDir`，
    **不再**由 JSON 里的 `daemonExe` 反推。`DaemonExePath` 仍是**绝对路径**（供启动进程用）。
    下游不要拿 `DaemonDirectory` 当"安装根"或当"daemonExe 的目录"用。
17. **`TrayConfig.BuildJson` 已改为 `internal static BuildJson(ResolvedPaths paths, ...)`**
    （首参 `ResolvedPaths`，为让 `daemonExe` 能相对化）。它是托盘 JSON 的唯一写入口。
18. **`--selftest` 在"配置文件不存在"时必须给出可读结论，不得崩溃**（2026-12-07 lead 实测并修复）：
    `Bridge` 的方法在失败时返回 `{ok:false, message}`，**不含**成功时才有的字段
    （如 `ReadConfig` 的 `text` / `GetAutostart` 的 `states`）。
    直接 `GetProperty("text")` 会抛 `KeyNotFoundException`，让整份自检在打印任何一行前崩溃。
    规则：**凡读桥返回的 JSON，一律先 `TryGetProperty`，缺失时记 FAIL 并继续**。
    `SelfTest` 现在会在 `!AppEnv.ConfigExists` 时记一条 FAIL + SKIP 后续依赖段并正常退出。
19. **`default-config.ps1` 模板本身是 CRLF**；真实 `Install` 会把它归一成 **LF + UTF-8 BOM**
    再写到数据目录。若你手工复制模板当配置来测（会踩"配置文件是 LF"这条自检），
    必须自己归一：`($tpl -replace "`r`n", "`n")` 后用 `UTF8Encoding($true)` 写。
    **T10 的 `Install.ps1` 必须保留这个归一化**，否则自检的 LF 断言会失败。
20. **`edit` 工具会剥掉 `.ps1` 的 UTF-8 BOM**（T10 实测）→ PS 5.1 报误导性的
    `ParseException: Missing closing '}'` 并伴随乱码。
    **每次用 `edit` 改完 `.ps1`，必须重新写回 BOM**：
    ```powershell
    $p = '<file>'; $t = [System.IO.File]::ReadAllText($p, [System.Text.Encoding]::UTF8)
    [System.IO.File]::WriteAllText($p, $t, (New-Object System.Text.UTF8Encoding($true)))
    ```
    然后 `powershell -NoProfile -Command ". '<file>'"` 确认能点载。
21. **T10 把 `install.json` 内联写在 `Install.ps1` 里**（因为 A2 的 `Write-InstallJson` 还没实现）。
    **A2 必须把它抽成 `Write-InstallJson` 并替换掉内联逻辑**，字段名已与 B3 契约一致
    （`installRoot` / `version` / `components` / `installedAt`）。
22. **`Install.ps1 -DataDir` 走 `Get-DataDir` 的 4 条优先级**，不是"没传就用 APPDATA"：
    给了 `-DataDir` 用它；没给则 `<root>\data` **存在**时优先（这正是 dev 树隔离的实现方式）。
    **A6 的 `[Run]` 调 `Install.ps1` 时不要传 `-DataDir`**，否则发行安装会写进安装根而不是 APPDATA。
23. **`Get-TemplatePath` / `Write-DefaultsJsonFromTemplate` 的签名是 `-Layout`，不是 `-Root`**
    （T10 改的）。B3 计划里写成 `-Root` 的地方按 `-Layout` 实现。
24. **`<安装根>\log\` 根下只放当前版本的日志；旧版日志归档到子目录**
    `log\Legacy_Logs_<版本区间>\`（如 `Legacy_Logs_0.1.0-0.3.0\`），**不要平铺回根下**。
    理由：托盘靠扫 `web_*.log` 里 `dsh web: ...?token=...` 那一行拿当前进程令牌，
    而 `WebTokenReader.NewestLogs` 用 `Directory.GetFiles(logDir, "web_*.log")`，
    **不递归**。平铺会让托盘把旧日志当候选，拿到早已失效的 token
    （token 每次 dsh 重启都轮换）。子目录里则一定扫不到。
    另注：`<安装根>\log\web_*.log` 会被活着的 node 锁住（句柄由 node 继承，
    守护进程退出后仍不释放），所以归档时**只能复制、不能移动**，且不得结束 node。

---

## §1 主表（权威契约）

### 1.0 当前测试基线（每轮改动后必须不低于此）

| 套件 | 命令 | 断言数 |
|---|---|---|
| PowerShell | `powershell -NoProfile -ExecutionPolicy Bypass -File scripts\tests\Run-Tests.ps1` | **884**（BuildRelease 71 / DaemonPaths 59 / E2E 83 / ExitSignal 17 / Framework 40 / InnoScript 36 / Installer 21 / InstallJson 13 / Layout 30 / Migrate 35 / PathParity 345 / Scripts 76 / Toolchain 5 / UninstallCarrier 26 / UninstallGraceful 18 / UninstallReg 9） |
| 托盘 C# | `dotnet test src\launcher\tests\Tray.Tests.csproj` | **37**（16 路径 + 8 TrayConfig + 5 ShortcutSelfHeal + 3 ComponentPresence + 5 点击去抖） |
| ConfigHost C# | `dotnet test src\confighost\tests\ConfigHost.Tests.csproj` | **48**（19 原有 + 11 路径 + 18 T9 AppEnv） |
| 页面逻辑 | `node --test src\tools\test-page-logic.mjs` | **16** |

> 托盘 32 → **37**（2026-12-12 托盘左键点击）：新增 5 条点击去抖断言
> （`TrayClickArbiterTests.cs`，纯逻辑仲裁器，见 §7）；其余三套不变。

> 新增测试只会让数字变大。**任何一条变绿为红都是回归，必须修。**

### 1.1 路径规则的规范用例（所有实现必须逐字符合）

| # | exeDir | dataDirOverride | 环境变量 | `<root>\data\` 存在 | → installRoot | → dataDir |
|---|---|---|---|---|---|---|
| F1 | `<t>\launcher` | 无 | 无 | 否 | `<t>` | `%APPDATA%\DshLauncher` |
| F2 | `<t>\launcher` | 无 | 无 | **是** | `<t>` | `<t>\data` |
| F3 | `<t>\launcher` | `<t>\other` | 任意 | 任意 | `<t>` | `<t>\other` |
| F4 | `<t>\daemon` | 无 | 无 | 是 | `<t>` | `<t>\data` |
| F5 | `<t>\confighost` | 无 | 无 | 否 | `<t>` | `%APPDATA%\DshLauncher` |
| F6 | `<t>\launcher` | 无 | `<t>\env` | 是 | `<t>` | `<t>\env` |

**数据目录优先级**（PS 与 C# 必须逐字一致）：

1. 显式 override 非空 → 用它
2. `DSH_LAUNCHER_DATA` 环境变量非空 → 用它
3. `<installRoot>\data\` **目录存在** → 用它
4. 否则 → `%APPDATA%\DshLauncher\`

> 规则 3 用**目录存在**，不是"`install.json` 存在" —— 消除"先有鸡还是先有蛋"。

### 1.2 路径字段名（14 个，PS / C# / JSON 三处逐字一致）

| 字段 | 含义 | 示例（root=`D:\App`） |
|---|---|---|
| `InstallRoot` | 安装根 = 组件 exe 目录的上一级 | `D:\App` |
| `DataDir` | 数据目录（§1.1 规则） | `C:\Users\u\AppData\Roaming\DshLauncher` |
| `LogDir` | `<root>\log` | `D:\App\log` |
| `LauncherDir` | `<root>\launcher` | `D:\App\launcher` |
| `DaemonDir` | `<root>\daemon` | `D:\App\daemon` |
| `ConfigHostDir` | `<root>\confighost` | `D:\App\confighost` |
| `DaemonExe` | `<root>\daemon\DshLauncherDaemon.exe` | `D:\App\daemon\DshLauncherDaemon.exe` |
| `TrayExe` | `<root>\launcher\DshLauncher.exe` | `D:\App\launcher\DshLauncher.exe` |
| `ConfigHostExe` | `<root>\confighost\DshConfigHost.exe` | `D:\App\confighost\DshConfigHost.exe` |
| `DaemonConfig` | `<data>\DshLauncherDaemon_Config.ps1` | `…\DshLauncher\DshLauncherDaemon_Config.ps1` |
| `TrayJson` | `<data>\DshLauncher.json` | `…\DshLauncher\DshLauncher.json` |
| `DefaultsJson` | `<data>\defaults.json` | `…\DshLauncher\defaults.json` |
| `InstallJson` | `<data>\install.json` | `…\DshLauncher\install.json` |
| `BackupDir` | `<data>\_backup` | `…\DshLauncher\_backup` |

> **这是 14 个**。T5（PS）、T6（C#）、T7（parity 测试）三处必须完全相同的字段集合。

### 1.3 各任务的对外产出

| 任务 | 产出物 | 对外签名 / 内容 |
|---|---|---|
| **T1** | `build/Check-Toolchain.ps1` | `-RepoRoot <path>`（默认取脚本上级）、`-Quiet`。退出码 0=全就绪 / 1=有缺失。缺失时每项打印 `MISSING: <name> — <how to fix>`。检查项：`dotnet`、`csc`（`C:\Windows\Microsoft.NET\Framework64\v4.0.30319\csc.exe`）、`ps2exe`（`Get-Module -ListAvailable`）、`iscc`（`<RepoRoot>\tools\innosetup\ISCC.exe`）。**一次报全，不提前退出**。输出行前缀固定为 `OK: ` / `MISSING: ` |
| | `scripts/tests/TestFramework.ps1` | **T1 阶段只建 4 个**：`Add-Failure` `Assert-True` `Assert-Equal` `Assert-Contains`。**T4 补全到 11 个**：再增 `Assert-False` `Assert-FileExists` `Assert-FileNotExists` `Assert-Throws` `New-TestDir` `Remove-TestDir` `Get-TestSummary`。全部**不抛异常**，只累积 `$script:Failures`（+ `$script:Assertions` 计数） |
| **T2** | `src/launcher/build.cmd` | 产出 `dist\dev-install\launcher\DshLauncher.exe`；接受可选 `-Out <dir>` |
| | `src/confighost/build.cmd` | 产出 `dist\dev-install\confighost\`：`DshConfigHost.exe` + **6 个 dll** + `wwwroot\` + `default-config.ps1`；接受可选 `-Out <dir>`。**6 个 dll 的确切名单见 §1.4 `components.json` 的 confighost.runtime**（`WebView2Loader` `D3DCompiler_47_cor3` `PenImc_cor3` `PresentationNative_cor3` `vcruntime140_cor3` `wpfgfx_cor3`） |
| | `src/daemon/build.cmd` | 产出 `dist\dev-install\daemon\DshLauncherDaemon.exe`；接受可选 `-Out <dir>`。**必须带 `-noError`，且编译后检查产物存在性** |
| **T3** | `build/components.json` | 结构见 §1.4——**只有 `components` 数组**。`version` / `appId` 已于 2026-12-08 拆到 `build/version.json`（见 §1.4b）。`appId` = `{D5A7E2C1-4B93-4F08-9E6D-3A1B7C5D8E24}`（固定） |
| | `build/version.json` | 结构见 §1.4b。**`version` 当前 = `0.4.0`**；`appId` 固定。发版用 `build/Bump-Version.ps1` |
| | `build/Build-Release.ps1` | `-Out <dir>`（默认 `dist\release`）、`-Version <v>`（默认取 manifest）、`-SkipPlugins`。产出：发行树（`launcher\` `confighost\` `daemon\` `plugins\` `log\`）+ **`<-Out 的父目录>\release-meta\version.txt`** + 同目录 `tray-build.cmd`。**发行树不得含 `data\` / `scripts\` / `autostart\`**。含 `-Out` 安全闸（拒绝仓库根及其祖先）与产物的 `icacls /setintegritylevel Medium` |
| **T4** | `scripts/tests/Run-Tests.ps1` | `-Filter <子串>`。跑同目录所有 `*.Tests.ps1`（排序，排除 `TestFramework.ps1`），每个文件打印 `── <name>` 与 `断言 N 条，失败 M 条`，结尾打印总计；任一失败 → 退出码 1；**无匹配文件 → 打印「（没有匹配的测试文件）」且退出码 0**。**当前全集：143 条断言** |
| | `scripts/tests/TestFramework.ps1` | **11 个函数全部就位**（签名见下）。`Get-TestSummary` → `@{Failures=<int>; Assertions=<int>}`。断言**永不抛异常** |
| | `scripts/tests/Framework.Tests.ps1` | 基座自测（40 条断言）；**不得**用 `$script:Failures.Clear()`（会抹掉其它文件已累积的失败），用 delta 探针 |

11 个函数签名（**下游写测试时只用这些**）：

```powershell
Add-Failure           ([string] $Message)
Assert-True           ($Condition, [string] $Message)
Assert-False          ($Condition, [string] $Message)
Assert-Equal          ($Expected, $Actual, [string] $Message)      # 用 -eq，大小写不敏感
Assert-FileExists     ([string] $Path, [string] $Message)
Assert-FileNotExists  ([string] $Path, [string] $Message)
Assert-Contains       ([string] $Haystack, [string] $Needle, [string] $Message)
Assert-Throws         ([scriptblock] $Action, [string] $Message)
New-TestDir           ([string] $Prefix = 'dsh-test')              # 返回 %TEMP%\<prefix>-<guid>
Remove-TestDir        ([string] $Path)                             # 不存在时静默
Get-TestSummary       ()                                           # @{Failures=<int>; Assertions=<int>}
```
| **T5** | `src/daemon/DshLauncherDaemon.ps1` | 脚本级 `param()`：`-PrintPaths` `-ExeDir <p>` `-DataDir <p>` `-OutFile <p>`。函数 `Resolve-DaemonPaths -ExeDir <p> -DataDirOverride <p>` → 14 字段对象（§1.2）。`-PrintPaths` 写一行 JSON 到 `-OutFile`（无 `-OutFile` 才写 stdout），`exit 0`，**不读配置、不建日志目录、不进主循环** |
| | `docs/path-rules.md` | §1.1 + §1.2 的成文表述 |
| **T6** | `src/shared/PathResolver.cs` | 命名空间 `LauncherPaths`。**C# 5 语法**。`public static class PathResolver`：`const string DataDirEnvVar = "DSH_LAUNCHER_DATA"`、`ResolvedPaths Resolve(string exeDir)`、`ResolvedPaths Resolve(string exeDir, string dataDirOverride)`（后者**纯函数，不读环境变量**）。`public sealed class ResolvedPaths`：14 个 `public string` 属性，**setter 为 `internal set`** |
| | `src/tools/pathprobe/` | `pathprobe <exeDir> [dataDirOverride]` → stdout 一行 JSON，字段名 = §1.2 的 14 个 |
| **T7** | `scripts/tests/PathParity.Tests.ps1` | 对同一组输入，断言 PS 与 C# 的 **14 个字段逐一相等**。**345 条断言**。覆盖 F1–F6 + 尾斜杠 + 不存在盘符 override 等变体。需先有 `dist\tools\pathprobe\pathprobe.exe`（缺失时自动 `dotnet publish`） |
| **T8** | `src/launcher/Tray/TrayConfig.cs` | `Paths`（`ResolvedPaths`）、`Load()`、`internal static TrayConfig Load(ResolvedPaths paths)`、`CanOpenConfigHost`（bool）、`HasDaemon`（bool）、`internal static string ResolveDaemonExe(ResolvedPaths paths, string jsonValue)`、`DaemonExePath`（**绝对路径，供启动进程用**）、`BuildJson` 写**相对路径**、`ToRelativeDaemonExe(paths, abs)` |
| | `src/launcher/Tray/ShortcutSelfHeal.cs` | `internal static IList<string> EnsureAll(LauncherPaths.ResolvedPaths paths)` → 被修复的 `.lnk` 文件名列表（无则空表） |
| | `ConfigPageLauncher.OpenConfigPage` | `(string installRoot, string trayExePath)`，`installRoot` = **真正的安装根**；`HostDirName = "confighost"`；组件缺失返回降级提示 |
| | `DshWebLauncher.StartDshWeb` | `(LauncherPaths.ResolvedPaths paths)` |
| **T9** | `src/confighost/AppEnv.cs` | `Paths`（`ResolvedPaths`）、`HostDir`（保留）、`InstallRoot`、`ConfigFile`、`DaemonExe`、`AutostartSrcDir`（=`LauncherDir`）、`DefaultsPath`、`BackupDir`、`TrayJsonPath`、`ConfigExists` |
| **T10** | `scripts/_Common.ps1` | `Get-DataDir -InstallRoot <p> [-Override <p>]`；`Get-Layout -Root <p> [-DataDir <p>]` → §1.5 的 22 字段；`Merge-ConfigFromOld -OldConfigPath <p> -TemplatePath <p>` → `@{ Text=<string>; Merged=<hashtable>; Undetected=<string[]> }`；`Write-JsonConfig -JsonPath <p> -DaemonExePath <p> -Port <int> -InstallRoot <p>`；`Test-InstallIntegrity` 支持 `OK/INFO/WARN/FAIL` 四级 |
| | `scripts/Install.ps1` | `-Root <p>` `-DataDir <p>` `-Version <v>` `-StartupDir <p>`。写 `<data>\install.json` |
| | `scripts/Uninstall.ps1` | `-Root <p>` `-DataDir <p>` `-StartupDir <p>` `-LocalAppDataDir <p>` `-DryRun` `-Answer1/2/3` `-ForceDeleteDir`。**含"像不像安装根"安全闸**，不像则 `exit 2` |
| | `scripts/Fixed.ps1` `scripts/Initialization.ps1` | 适配新布局；`Fixed` 备份到 `<data>\_backup` |
| **T11** | `scripts/tests/E2E.Tests.ps1` | dev 树跑通 / 搬走仍可用 / 真机 APPDATA 逐字节不变 |
| **A2** | `scripts/_Common.ps1` 新增 | `Get-InstallJsonPath -DataDir <p>`、`Read-InstallJson -DataDir <p>`（不存在→`$null`，坏 JSON→`$null`，**不抛异常**）、`Write-InstallJson -DataDir <p> -InstallRoot <p> -Version <v>` → 返回路径 |
| **A3** | `scripts/Migrate.ps1` | `-Root <p>` `-TargetRoot <p>` `-DataDir <p>` `-Version <v>` `-BackupRoot <p>`。**只搬用户数据，绝不覆盖 Inno 刚装的二进制**。**迁移前检查运行中进程**，失败回滚 |
| **A4** | `src/uninstaller/` → `dist\release\uninstall.exe` | .NET 8 自包含单文件。内嵌 `Uninstall.ps1` + `_Common.ps1`（**按原字节复制，不重新编码**）。启动时自拷贝到 `%TEMP%`，释放 ps1，执行 `powershell -File <tmp>\Uninstall.ps1 -Root "<installRoot>"` |
| **A6** | `build/installer/DshLauncher.iss` + `build/installer/code.iss` + `build/installer/messages.iss` | 生成物 + 手写片段。GUID 花括号转义为 `{{…}}`；`[Languages]` 必须有 `zhName`；`[Run]` 带 `logoutput` |

### 1.4 `build/components.json` 结构

组件清单**只管组件**。版本号与 `appId` 在 `build/version.json`（见 §1.4b）。

```json
{
  "components": [
    { "id": "launcher",   "name": "启动托盘", "source": "src/launcher",
      "defaultSelected": true,
      "runtime": ["DshLauncher.exe", "LaunchDshLauncher.lnk", "LaunchDshLauncherDaemon.lnk", "LaunchDshLauncherDaemon.vbs"] },
    { "id": "confighost", "name": "配置窗口", "source": "src/confighost",
      "defaultSelected": true,
      "runtime": ["DshConfigHost.exe", "WebView2Loader.dll", "D3DCompiler_47_cor3.dll",
                  "PenImc_cor3.dll", "PresentationNative_cor3.dll",
                  "vcruntime140_cor3.dll", "wpfgfx_cor3.dll", "wwwroot/", "default-config.ps1"] },
    { "id": "daemon",     "name": "守护进程", "source": "src/daemon",
      "defaultSelected": true,
      "runtime": ["DshLauncherDaemon.exe"] },
    { "id": "plugins",    "name": "DSH 插件", "source": "plugins",
      "defaultSelected": false,
      "runtime": ["dsh-get-token-url/"] }
  ]
}
```

> 字段名 `defaultSelected`（不是 `optional`）。

### 1.4b `build/version.json` 结构

版本号与产品元数据的**唯一真相**（2026-12-08 从 `components.json` 拆出，
理由与实测见 §5）。

```json
{
  "version": "0.4.1",
  "appId": "{D5A7E2C1-4B93-4F08-9E6D-3A1B7C5D8E24}",
  "productName": "DSH Web Launcher",
  "publisher": "DSH"
}
```

> 上面的 `version` 是**示例当前值**；唯一真相仍是 `build\version.json` 本身。
> 发版时它由 `Bump-Version.ps1` 改，本表不随版本自动同步（L4 记录里已列为已知滞后项）。

> `appId` **必须固定**（Inno 靠它识别"已安装"）。
>
> `version` 是**产品版本**，托盘/配置窗口/守护进程三者共用（它们一起装、一起卸、
> 共享同一份配置，不存在只升级其一的场景）。插件有独立仓库与独立版本线。
>
> 改版本号用 `build/Bump-Version.ps1`：它改这个文件、同步文档里的"当前版本"、
> 跑四条构建链，最后**回读四个产物的 FileVersion 逐个核对**。
> 版本是**构建时封进 PE 资源**的——改 JSON 不重编译，exe 的版本不会变。


### 1.5 `Get-Layout` 返回字段（22 个）

`Root` `DataDir` `DaemonExe` `ConfigPs1` `LogDir` `TrayDir` `TrayExe` `Json`
`LauncherShortcut` `DaemonShortcut` `AutostartDir` `Vbs` `Shortcut` `TrayShortcut`
`ConfigHostDir` `ConfigHostExe` `WwwRoot` `Template` `DefaultsJson` `BackupDir`
`InstallJson` `PluginsDir`

其中：
- `AutostartDir` = `TrayDir`（保留旧名，减少改动面）
- `LauncherShortcut` = `<root>\DshLauncher.lnk`
- `DaemonShortcut` = `<root>\DshLauncherDaemon.lnk`
- `Vbs` = `<root>\launcher\LaunchDshLauncherDaemon.vbs`
- `Shortcut` = `<root>\launcher\LaunchDshLauncherDaemon.lnk`
- `TrayShortcut` = `<root>\launcher\LaunchDshLauncher.lnk`
- `Template` = `<root>\confighost\default-config.ps1`
- `DefaultsJson` = `<data>\defaults.json`
- `InstallJson` = `<data>\install.json`
- `PluginsDir` = `<root>\plugins`

---

## §2 任务执行记录

> **每个子代理完工后在对应节填写。模板：**
>
> ```
> ### Tx 记录（<任务名>）
> 状态：完成 / 部分完成 / 阻塞
> 提交：<git commit hash>
>
> #### 与主表一致的部分
> - <字段/签名>：一致
>
> #### 与主表不一致的部分（必须逐条列出）
> - <字段/签名>：主表说 A，实际是 B，原因：…，建议主表改成：…
>
> #### 主表未覆盖但下游可能需要知道的
> - <新增的公开函数/文件/约定>
>
> #### 验证证据（实际跑过的命令与输出）
> - `<命令>` → <输出摘要>
> ```

---

### T1 记录（工具链检查器与 .gitignore）

状态：完成
提交：`fb860e0` build: add toolchain checker and PS test skeleton

#### 与主表一致的部分
- `build/Check-Toolchain.ps1` 参数 `-RepoRoot <path>`（默认取脚本上级目录）、`-Quiet`：一致
- 退出码 0=全就绪 / 1=有缺失：一致
- 缺失时每项一行 `MISSING: <name> — <how to fix>`：一致（em dash `—`，与主表逐字相同）
- 检查项四项 `dotnet` / `csc` / `ps2exe` / `iscc`：一致
  - `dotnet`：`Get-Command dotnet`，回退 `%ProgramFiles%\dotnet\dotnet.exe`
  - `csc`：`C:\Windows\Microsoft.NET\Framework64\v4.0.30319\csc.exe`
  - `ps2exe`：`Get-Module -ListAvailable ps2exe`
  - `iscc`：`<RepoRoot>\tools\innosetup\ISCC.exe`
- 一次报全、不提前退出：一致（实测同时缺 3 项时一次输出 3 行 MISSING，退出 1）
- `scripts/tests/TestFramework.ps1` 骨架：主表 §1.3 列的是 T4 完成后的 10 个函数全集，
  本任务按计划只建 4 个（`Add-Failure` `Assert-True` `Assert-Equal` `Assert-Contains`），
  T4 再补全 —— 与计划 Task 1 Step 1 一致，不算偏离主表（主表描述的是最终态）。

#### 与主表不一致的部分（必须逐条列出）
- 无签名级不一致。**一处对计划正文的偏离**（不是对主表的偏离），需 lead 知悉：
  计划 Task 1 Step 1 给的 `Toolchain.Tests.ps1` 代码**红灯是假的**。实测：
  `& <不存在的脚本>` 抛 `CommandNotFoundException`，该异常**中止 try 块且不写入任何失败**，
  `$script:Failures.Count` 仍为 0 → 计划 Step 2 的"Expected: FAIL"实际是**退出码 0（绿）**。
  我加了 `$checkerExists = Test-Path ...` + `Assert-True $checkerExists` + `if ($checkerExists) { ... }`
  包住后续调用，使红灯真正来自断言失败。建议：把这条守卫补进计划正文（Task 1 Step 1）。
- 计划 Task 1 Step 1 的骨架**没有 `Assert-Contains`**，但同一步的 `Toolchain.Tests.ps1` 第 161 行
  就调用了它 → 按计划逐字执行时该断言会因函数未定义而静默跳过。
  我按"只创建 Task 1 的步骤需要的函数"的指示，把 `Assert-Contains` 纳入骨架（第 4 个函数）。
  建议：计划 Task 1 Step 1 的骨架补上 `Assert-Contains`，或在 Step 1 注明"本任务需要它"。

#### 主表未覆盖但下游可能需要知道的
- **`build/` 目录此前不存在**，由本任务创建（Task 3 的 `build/components.json`、`Build-Release.ps1` 会复用）。
- 检查器额外遵守：`-Quiet` 时不打印任何 `OK:` 行（测试里用 `(?m)^OK:` 断言锁住）。
  下游若解析输出，请按 `^OK: ` / `^MISSING: ` 前缀判断。
- 检查器在脚本内定义了私有 helper `Write-Ok` / `Write-Missing`。若下游要 dot-source 本脚本，
  注意它们会被导入当前作用域（目前无下游 dot-source，Task 2 是以 `&` 调用的）。
- 三个 `.ps1` 均按仓库既有约定写 **UTF-8 with BOM + CRLF**（与 `scripts\_Common.ps1`、
  `DshLauncherDaemon.ps1` 一致；PowerShell 5.1 读中文注释/字符串必须有 BOM）。
- `.gitignore` 变更明细（均验证 `git check-ignore` 生效）：
  - 改写：`DshLauncher/dist/`→`src/launcher/dist/`、`DshLauncher/DshLauncher.json`→`src/launcher/DshLauncher.json`、
    `ConfigHost/defaults.json`→`src/confighost/defaults.json`、`ConfigHost/DshConfigHost.exe`→`src/confighost/DshConfigHost.exe`、
    `ConfigHost/*.dll`→`src/confighost/*.dll`、`autostart/*.lnk`→`src/launcher/*.lnk`
  - 追加：`dist/`、`tools/innosetup/`、`src/daemon/DshLauncherDaemon.exe`、`DshLauncherDaemon.lnk`
  - `DshLauncher.lnk` 条目原本已存在，未动（主表/计划 Step 6 把它列在"新增"里，实际是**已有**）。
  - 校验：`git ls-files -i -c --exclude-standard` 为空 → 没有已跟踪文件被新规则误伤。
    （注：`autostart/LaunchDshLauncherDaemon.vbs` 仍被跟踪且未被忽略，Task 2 会把它 `git mv` 到
    `src/launcher/`，届时 `src/launcher/*.lnk` 不会误伤 `.vbs`。）

#### 验证证据（实际跑过的命令与输出）
- 临时单文件测试命令（计划 Task 1 Step 4）
  `powershell -NoProfile -ExecutionPolicy Bypass -Command ". .\scripts\tests\TestFramework.ps1; . .\scripts\tests\Toolchain.Tests.ps1; if($script:Failures.Count){exit 1}"`
  → `Assertions=5 Failures=0`，**退出码 0**，无 FAIL 行
- 红灯对照（临时移走检查器后跑同一条命令）→ `FAIL  build\Check-Toolchain.ps1 必须存在`，
  `Assertions=1 Failures=1`，**退出码 1**（证明测试真的会红）
- 真仓库跑检查器（计划 Task 1 Step 5）
  `powershell -NoProfile -ExecutionPolicy Bypass -File build\Check-Toolchain.ps1`
  → 三行 OK（dotnet `C:\Program Files\dotnet\dotnet.exe` / csc `C:\Windows\Microsoft.NET\Framework64\v4.0.30319\csc.exe` /
  ps2exe `ps2exe 1.0.17 (F:\Users\Anicomig\Documents\WindowsPowerShell\Modules\ps2exe)`）
  \+ 一行 `MISSING: iscc — run: build\Install-InnoSetup.ps1`，**退出码 1**
- `-Quiet` 真仓库 → 仅一行 `MISSING: iscc — run: build\Install-InnoSetup.ps1`，退出码 1
- 一次报全验证（复制检查器并把 csc/ps2exe 路径改为不存在）→ 一次输出 3 行 MISSING，退出码 1
- `git log --oneline -1` → `fb860e0 build: add toolchain checker and PS test skeleton`

---

### T2 记录（目录归位与三条构建链）

状态：完成
提交：`95e4608` refactor: flatten source tree into src/{launcher,confighost,daemon,tools}
　　　（T2 记录本身随下一个 docs 提交入库，与 T1 记录同一约定）

#### 与主表一致的部分
- `src/launcher/build.cmd` 产出 `dist\dev-install\launcher\DshLauncher.exe`：一致
- `src/confighost/build.cmd` 产出 `dist\dev-install\confighost\`（exe + 6 dll + `wwwroot\` + `default-config.ps1`）：一致
- `src/daemon/build.cmd` 产出 `dist\dev-install\daemon\DshLauncherDaemon.exe`，带 `-noError`、编译后检查产物存在性：一致
- 三个 `build.cmd` 均接受可选 `-Out <dir>`（默认 `..\..\dist\dev-install\<component>`）：一致
- 目录归位（`src/{launcher,confighost,daemon,tools,shared}` + `scripts\*.cmd`）：与「文件结构 → 移动」表逐条一致

#### 与主表不一致的部分（必须逐条列出）
- **⚠️ 主表冲突：§1.3 T2 行「exe + **7** dll」—— 主表说 7，实际是 **6** —— 建议改成 6。**
  实测 `dist\dev-install\confighost\` 的 DLL 恰好 6 个：`WebView2Loader.dll` `D3DCompiler_47_cor3.dll`
  `PenImc_cor3.dll` `PresentationNative_cor3.dll` `vcruntime140_cor3.dll` `wpfgfx_cor3.dll`。
  §1.4 `components.json` 的 `runtime` 数组自己列的也正好是这 6 个 —— **§1.3 与 §1.4 互相矛盾，§1.4 是对的**。
  该数量在 T2 之前就是 6（旧 `ConfigHost/build.cmd` 只 `copy` 这 6 个），本任务未改变。

#### 对计划正文的偏离（不是对主表的偏离）
1. **`ConfigHost.csproj` 必须额外加 `<Compile Remove="tests\**" />`（计划 Step 10 第 1 条漏了）**。
   拍平后 `tests\` 成了 csproj 的**子目录**，SDK 默认 `**\*.cs` glob 会把 xUnit 测试文件
   （`ConfigEditorTests.cs` / `FolderTargetTests.cs`）编进宿主 exe，`dotnet publish` 直接失败：
   `error CS0246: 未能找到类型或命名空间名"Fact"`。除计划要求的 `None/Content Remove="wwwroot\**"`
   之外，还必须 `<Compile Remove="tests\**" />` + `<None Remove="tests\**" />`。
2. **`src/confighost/build.cmd` 的 `PUB` 值必须变**。计划 Step 6 说「`:11` 的 `set OUT=src\bin\Release\publish`
   改名为 `set PUB=...`（**值不变**）」—— 值不能不变：csproj 已从 `ConfigHost\src\` 拍平到
   `src\confighost\`，`src\bin\...` 会指向不存在的 `src\confighost\src\bin\...`。
   实际用 `set PUB=bin\Release\publish`（相对 `src\confighost\`）。`DEST` 按计划为
   `%ROOT%\..\..\dist\dev-install\confighost`，两者**确实是分开的两个变量**（`copy X X` 未出现）。
3. **`-Out` 在计划的 Step 4/6/7 代码里根本没实现**（主表 §1.3 要求）。三处我都补上了
   `if /i "%~1"=="-Out" if not "%~2"=="" set OUT=%~2`（confighost 是 `set DEST=%~2`）。
   实测三条链 `-Out <临时目录>` 均 rc=0 且产物存在。
4. **`git mv DshLauncher/DshLauncher.json` 失败**（`bad source`）—— 该文件从未入库，与计划 Step 3
   的括注一致。未搬，工作区里也不存在。
5. **`.cmd` 行尾统一 CRLF**：新建的两个 `.cmd` 初写成 LF，已改回 CRLF（仓库既有 `.cmd` 全是 CRLF）。
6. **`Layout.Tests.ps1` 的 ASCII 循环加了 `Test-Path` 守卫**（计划正文的版本没有）。
   按计划逐字执行时，`[System.IO.File]::ReadAllBytes` 对不存在的文件抛异常，
   **中止循环且不记录失败** → 4 条 ASCII 断言在红阶段静默丢失（正是 §0.5 那条陷阱）。
   加守卫后红阶段 30 条断言 30 条失败（而非 26/26）。
7. **Step 13 的 `powershell -File <exe>` 无法照做**：`-File` 只接受 `.ps1`（计划自己在 Step 7 的
   注释里也写了）。改为直接 `& <exe>` 起进程验证：进程能起来、无 MessageBox 挂起。
   本机该 exe 与 T2 之前的旧编译产物**同样以退出码 1 结束**（缺配置文件），属既有行为，非回归。

#### 主表未覆盖但下游可能需要知道的
- **`src/confighost/tests\` 是 `ConfigHost.csproj` 的子目录** —— T3 的发行组装、T9 的 ConfigHost 改造
  若再动 `ConfigHost.csproj` 的 ItemGroup，**务必保留 `<Compile Remove="tests\**" />`**，否则 publish 必挂。
- `src/confighost/build.cmd` 的中间产物目录是 `src\confighost\bin\Release\publish`（`PUB`），
  **不是** dev 树；dev 树只放 exe + 6 dll + `wwwroot\` + `default-config.ps1`。
  `deps.json` / `runtimeconfig.json` / `runtimes\` **不会**进 dev 树（已验证）。
- `wwwroot` 会被 `dotnet publish` 打进**单文件 exe**，所以 `publish\wwwroot\` 可能是空目录；
  但 `build.cmd` 仍用 `xcopy` 从源码树 staging 到 dev 树（`HostWindow.cs:92` 按
  `AppContext.BaseDirectory` 找 `wwwroot\`）。**dev 树必须有 `wwwroot\index.html`**，已验证存在。
- `.gitignore` 本任务**未改动**（T1 已备好）：`dist/` 覆盖 `dist\dev-install\`，
  `bin/`/`obj/` 覆盖 `src/confighost/bin|obj`。`git ls-files -i -c --exclude-standard` 为空。
  遗留：`src/launcher/dist/` 这条 T1 加的规则现在已无人写入（旧 build.cmd 的 `%ROOT%\dist`），
  留着无害，T3 可删。
- 根目录 `同步到发布版.cmd` **未动**：它指向 `scripts\Sync-Release.ps1`，`Sync-Release.ps1` 仍在
  `scripts\`，路径依然正确。
- 4 个 `.cmd` 现在用 `%~dp0<Name>.ps1` 定位同级脚本（`Install.cmd`→`Install.ps1` 等）。
- `src/launcher/LaunchDshLauncherDaemon.vbs` 现在指 `..\daemon\DshLauncherDaemon.exe`。

#### 验证证据（实际跑过的命令与输出）
- 红阶段 `powershell -NoProfile -ExecutionPolicy Bypass -Command ". .\scripts\tests\TestFramework.ps1; . .\scripts\tests\Layout.Tests.ps1; if($script:Failures.Count){exit 1}"`
  → `Assertions=26 Failures=26`，**退出码 1**（加守卫前 26/26；守卫后含 4 条 ASCII 断言共 30 条）
- 绿阶段 同一条命令 → `Assertions=30 Failures=0`，**退出码 0**
- `T1 回归` `Toolchain.Tests.ps1` → `Assertions=5 Failures=0`，退出码 0
- 三条链（清空 `dist\dev-install` + `src\confighost\bin|obj` 后从零构建）：
  - `cd src\launcher && build.cmd` → **EXIT=0**，`Built ...\dist\dev-install\launcher\DshLauncher.exe`
  - `cd src\confighost && build.cmd` → **EXIT=0**，`exe bytes: 62350217`
  - `cd src\daemon && build.cmd` → **EXIT=0**，`Output file ...\dist\dev-install\daemon\DshLauncherDaemon.exe written`
- 产物存在性（逐条 `Test-Path`）：5/5 全 OK
  - `dist\dev-install\launcher\DshLauncher.exe`（110592）
  - `dist\dev-install\confighost\DshConfigHost.exe`（62350217）+ `wwwroot\index.html`（8687）+ `default-config.ps1`（3514）
  - `dist\dev-install\daemon\DshLauncherDaemon.exe`（51712）
  - 6 个 DLL 全 OK
- `node --test src/tools/test-page-logic.mjs` → `tests 16 / pass 16 / fail 0`，**退出码 0**
- `dotnet test src/confighost/tests/ConfigHost.Tests.csproj` → **在本 worktree 内中止**，
  testhost 报 `System.ComponentModel.Win32Exception (5): 拒绝访问`（`SetParentProcessExitCallback`）。
  **非代码问题、非本任务回归**，已定位到环境：worktree 整棵路径继承
  `Mandatory Label\Low Mandatory Level`（来自 `F:\Users\Anicomig\Documents\projectForDP`），
  低完整性进程无权打开其高完整性父进程句柄。证据：
  - `icacls` 沿路径上溯：`...\refactor-layout`、`worktrees`、`.agents`、`DshWebLauncherDaemon`、
    `projectForDP` 全是 `Mandatory Label\Low Mandatory Level`；`F:\Users\Anicomig\Documents` 及以上无此标签。
  - 把**同一份代码**复制到 `%TEMP%`（C: 盘、无 Low 标签）→ `已通过! 失败: 0，通过: 19`，退出码 0。
  - 把 **T2 之前的 HEAD 原版 `ConfigHost`** 解包到 worktree 内跑 → **同样中止**（证明与我的改动无关）。
  - worktree 内 `testhost.exe` 标签 = Low；TEMP 副本的 `testhost.exe` = 无标签（Medium）。
  - 建议 lead 在验收时用 `dotnet test` 于 Medium 完整性路径，或对 `dist`/`bin` 产物执行
    `icacls <path> /setintegritylevel Medium`（本会话 `icacls` 写操作被自动审查拒绝，未能就地修复）。
- 纯 ASCII 校验：仓库内 8 个 `.cmd` 全部 `high-bytes=0`
- 行尾校验：新建/改动的 `.cmd` 全部 CRLF、bare-LF=0
- `Select-String -Path src\launcher\build.cmd -Pattern 'dist'` → 仅 2 行：
  `L13: rem Output directory: default <repo>\dist\dev-install\launcher.` 与
  `L15: set OUT=%REPO%\dist\dev-install\launcher`；`%ROOT%\dist` **无匹配**
- 陈旧路径扫描（`DshLauncher\DshLauncher\` / `ConfigHost\src\` / `ConfigHost\wwwroot` /
  `ConfigHost\tests` / `tools\test-page-logic` / `%ROOT%\dist`）→ 全为 none
- `git check-ignore`：`dist\dev-install\**` ← `.gitignore:69 dist/`；
  `src\confighost\bin|obj\**` ← `.gitignore:17 bin/`、`:18 obj/`
- `git ls-files -i -c --exclude-standard` → 空
- `-Out` 覆盖验证：三条链各 `-Out <临时目录>` → 均 rc=0 且目标 exe 存在
- `git log --oneline -3`（T2 提交后）→ 见提交字段

---

### T3 记录（组件清单与发行组装器）

状态：完成
提交：见本任务实现提交与记录提交（哈希在报告里给出；记录本身随下一个 docs 提交入库）

#### 与主表一致的部分
- `build/components.json`：`version` `0.3.0`、`appId` `{D5A7E2C1-4B93-4F08-9E6D-3A1B7C5D8E24}`、4 个组件
  （`launcher` `confighost` `daemon` `plugins`）、字段名 `defaultSelected`（**不是** `optional`）、
  `runtime` 数组内容与 §1.4 **逐字一致**（含 confighost 的 **6 个** dll + `wwwroot/` + `default-config.ps1`）：一致
- `build/Build-Release.ps1` 三个开关 `-Out <dir>`（默认 `dist\release`）、`-Version <v>`（默认取清单）、
  `-SkipPlugins`：一致
- 产物：发行树 `launcher\` `confighost\` `daemon\` `log\`（`-SkipPlugins` 时无 `plugins\`）
  + `<Out>\..\release-meta\version.txt` + `<Out>\..\release-meta\tray-build.cmd`：一致
- 硬约束「发行树不得含 `data\` / `scripts\` / `autostart\`」：一致，且脚本结尾会**主动校验**，
  发现即 `exit 1`（不是只靠测试）
- 版本注入：daemon 的 `$script:DAEMON_VERSION` 注入到**发行树副本**（源码树逐字节不动，已测）；
  托盘 `set VERSION=` 注入到 `release-meta\tray-build.cmd` 的 4 段形式 `0.3.0.0`：一致
- `src/confighost/build.cmd` 从 manifest 读 `version` 并加 `/p:Version=%VERSION%`：一致
  （实测 exe 的 `FileVersion=0.3.0.0`，字节数 62350217 → 62350225）
- `uninstall.exe` 的判据式处理：`src\uninstaller` 不存在 → 写 `uninstall.exe.placeholder`：一致

#### 与主表不一致的部分（必须逐条列出）
- 无签名级不一致。**§1.3 T2 行的「7 个 dll」仍是笔误**（T2 已记录、§1.4 是对的），本任务按 6 个实现并加断言锁住。
- **对计划正文的 4 处偏离**（不是对主表的偏离）：
  1. **`version.txt` / `tray-build.cmd` 落在 `<Out>` 的兄弟目录，而不是固定 `dist\release-meta\`**。
     计划代码写 `Join-Path $out '..\release-meta\version.txt'`（测试也是），所以实现用
     `<Parent of Out>\release-meta`。默认 `-Out dist\release` 时正好是 `dist\release-meta\`（与主表一致）；
     但测试若把 `-Out` 指向 `%TEMP%\<guid>`，`release-meta` 会落到**共享的 `%TEMP%\release-meta`**，
     既污染全局目录、`finally` 也清不掉。测试改为 `<tmp>\release` + `<tmp>\v2\release` 两级，
     让两棵树的 meta 各自隔离在 `<tmp>\release-meta` 与 `<tmp>\v2\release-meta`。
     **建议主表/计划写明「release-meta 是 Out 的兄弟目录」**，别让下游以为是硬编码路径。
  2. **`daemon` 组件多复制了一个 `daemon\DshLauncherDaemon.ps1`**（清单 `runtime` 只有 exe）。
     原因：exe 是 ps2exe 编译产物，**事后无法改内嵌版本字符串**，而计划要求「daemon 的版本注入写到发行树副本」。
     所以脚本额外把注入了版本号的 `.ps1` 放到 `<Out>\daemon\`（UTF-8 带 BOM），并保留 exe。
     若源码版本 ≠ 清单版本，脚本打印 WARN 指出「exe 内嵌的是旧版本，要更新请重跑 build.cmd」——
     这是本任务不重编译带来的**真实缺口**，需 lead 知悉。
  3. **计划 Step 4 第 3 条（ConfigHost 版本注入）的措辞有歧义**：「版本注入留给 build.cmd」是对的，
     但计划没说清 `Build-Release.ps1` 是否要校验 dev 树 exe 的版本。实现**不校验**（读 exe 版本资源不可靠且昂贵），
     只在 `src\confighost\build.cmd` 里注入。B3 若需要「发行树里 exe 版本 == 清单版本」的强保证，
     必须在 Build-Release 前重编译。
  4. **`Build-Release.ps1` 多了两个计划未要求的守卫**：(a) `-Out` 安全闸，拒绝仓库根 / 仓库祖先 / 源码目录
     （脚本会整个 `Remove-Item -Recurse` 目标目录，没有这层闸一条手误命令就能删掉源码）；
     (b) 复制后对所有 `*.exe` 重打 `icacls /setintegritylevel Medium`（§0.7，复制可能丢标签）。

#### 主表未覆盖但下游可能需要知道的
- **`Build-Release.ps1` 不重编译任何组件**。它只从 `dist\dev-install\` 取产物，所以**必须先跑三条 `build.cmd`**。
  缺产物时脚本 `exit 1` 并指出该跑哪条链（`缺少运行物 confighost\DshConfigHost.exe —— 请先跑 src\confighost\build.cmd`）。
- **`release-meta` 的语义 = `Split-Path -Parent $Out` 下的 `release-meta\`**。B3 的 `.iss` 生成器应这么算，
  不要硬编码 `dist\release-meta`。
- **launcher 的两个 `.lnk` 目前不存在**（源码树里本来就没有，安装时由 `Install.ps1` 生成）。
  `Build-Release.ps1` 对它们只打 `WARN ... 安装时生成，源码树里没有，本次组装跳过（非错误）`，
  **不失败、也不产出**。所以**发行树的 `launcher\` 目前只有 exe + vbs，没有 `.lnk`** ——
  B3 的 `.iss` 若把 `.lnk` 列进 `[Files]` 会找不到源。**A6 必须自己负责 `.lnk` 的生成**（安装时建，而不是打包时）。
- **`plugins` 组件的来源是 `plugins\`（仓库根），不是 `dist\dev-install\`**。submodule 为空时
  （本 worktree 现状）WARN 并跳过，**不建空的 `plugins\` 目录**；`-SkipPlugins` 同样不建。
  下游别假设 `plugins\` 一定存在。
- **`-Version` 只影响 3 个可注入点**：`version.txt`、`tray-build.cmd` 的 `set VERSION=`、发行树的 daemon `.ps1` 副本。
  它**改不了**已编译的 exe（daemon/托盘/ConfigHost 的内嵌版本仍是 dev 树里那次编译的）。
- **测试 `BuildRelease.Tests.ps1` 会先跑三条 `build.cmd`**（计划如此，约 10–60s，取决于 dotnet 增量状态）。
  它共 68 条断言，含：清单结构 22 条、发行树结构 10 条、`data\`/`scripts\`/`autostart\` 三条反向断言、
  `uninstall.exe.placeholder` 判据、`version.txt`/`tray-build.cmd` 注入、`.cmd` 纯 ASCII、
  **版本注入不改源码树**（用 `-Version 9.9.9` 组装第二棵树后回查源码仍是 `0.3.0`）。
- `build/Build-Release.ps1` 与 `scripts/tests/BuildRelease.Tests.ps1` 均为 **UTF-8 带 BOM + CRLF**（§0.1）。
  首次写文件时漏了 BOM，`powershell -Command ". <ps1>"` 直接 **ParseException + 0 断言 + exit 0**
  —— 又一次「假绿」，与 §0.5 同类。**任何新建 `.ps1` 都要先转 BOM 再跑红/绿**。

#### 验证证据（实际跑过的命令与输出）
- 红阶段（临时把 `build\Build-Release.ps1` 改名为 `.bak`）
  `powershell -NoProfile -ExecutionPolicy Bypass -Command ". .\scripts\tests\TestFramework.ps1; . .\scripts\tests\BuildRelease.Tests.ps1; Write-Host (...); if($script:Failures.Count){exit 1}"`
  → `FAIL  build\Build-Release.ps1 必须存在`，`Assertions=1 Failures=1`，**退出码 1**（真红，不是异常中止）
- 绿阶段 同一条命令 → **`Assertions=68 Failures=0`，退出码 0**（含三条 build.cmd 重编译，约 10s）
- T1/T2 回归 `Toolchain.Tests.ps1` + `Layout.Tests.ps1` → `Assertions=30 Failures=0`，退出码 0
- 手工组装 `powershell -File build\Build-Release.ps1 -Out <temp> -SkipPlugins` → **退出码 0**，
  树顶层：`confighost`(10 files) / `daemon`(2) / `launcher`(2) / `log`(0) / `uninstall.exe.placeholder`
- 三条反向断言 `Test-Path <temp>\data|scripts|autostart` → 全 **False**
- `release-meta\version.txt` → `0.3.0`（7 字节）；`Select-String tray-build.cmd -Pattern 'VERSION='` → `39: set VERSION=0.3.0.0`（唯一一行）
- `-SkipPlugins` 时不建 `plugins\`（`Test-Path` False）；不加 `-SkipPlugins`（submodule 空）→
  `WARN plugins\dsh-get-token-url/: 不存在或为空（submodule 未初始化），跳过`，退出码 0，仍不建 `plugins\`
- 安全闸：`-Out .` → `ERROR: 发行树不能是仓库根`，退出码 1；`-Out src` → `ERROR: 发行树不能是仓库里的源码目录`，退出码 1
- `-Version 1.2.3` → `version.txt=1.2.3`、`tray-build.cmd` `set VERSION=1.2.3.0`，
  并 WARN `daemon exe 内嵌的是源码版本 0.3.0，与清单版本 1.2.3 不同`；源码树回查仍是 `'0.3.0'` / `0.3.0.0`
- `src\confighost\build.cmd` 改动后重建 → **退出码 0**，`version: 0.3.0`，
  `dist\dev-install\confighost\DshConfigHost.exe` 存在（62350225 字节），`FileVersion=0.3.0.0`
- `src\confighost\build.cmd` 纯 ASCII 校验 → high-bytes=0，bare-LF=0

---

### T4 记录（PowerShell 测试基座）

状态：完成
提交：`af9c8c8` test: add zero-dependency PowerShell test harness
　　　（本记录随下一个 docs 提交入库，与 T1–T3 记录同一约定）

#### 与主表一致的部分
- `scripts/tests/TestFramework.ps1` **11 个函数**（`Add-Failure` `Assert-True` `Assert-False` `Assert-Equal`
  `Assert-FileExists` `Assert-FileNotExists` `Assert-Contains` `Assert-Throws` `New-TestDir` `Remove-TestDir`
  `Get-TestSummary`）：一致，签名逐字符合计划 Task 4 Step 3：
  - `Add-Failure { param([string] $Message) }`
  - `Assert-True { param($Condition, [string] $Message) }`
  - `Assert-False { param($Condition, [string] $Message) }`
  - `Assert-Equal { param($Expected, $Actual, [string] $Message) }`
  - `Assert-FileExists { param([string] $Path, [string] $Message) }`
  - `Assert-FileNotExists { param([string] $Path, [string] $Message) }`
  - `Assert-Contains { param([string] $Haystack, [string] $Needle, [string] $Message) }`
  - `Assert-Throws { param([scriptblock] $Action, [string] $Message) }`
  - `New-TestDir { param([string] $Prefix = 'dsh-test') }`
  - `Remove-TestDir { param([string] $Path) }`
  - `Get-TestSummary { }`
- 「全部不抛异常，只累积 `$script:Failures`（+ `$script:Assertions` 计数）」：一致
- `Assert-Equal` 用 `-eq`（大小写不敏感，适合 Windows 路径）：一致
- `New-TestDir` 返回 `%TEMP%\<prefix>-<guid>`；`Remove-TestDir` 对不存在的目录静默：一致
- `Get-TestSummary` 返回 `@{ Failures = <int>; Assertions = <int> }`：一致（恰好两个键）
- `scripts/tests/Run-Tests.ps1`：`-Filter <子串>`；跑同目录所有 `*.Tests.ps1`（按名排序、排除 `TestFramework.ps1`）；
  每文件前打印 `── <文件名>`；结尾打印 `断言 N 条，失败 M 条`；任一失败 → 退出码 1；
  **无匹配测试文件 → 退出码 0**：一致
- 三个 `.ps1` 均 **UTF-8 with BOM + CRLF**（§0.1）：一致（`239 187 191`，bare-LF=0）

#### 与主表不一致的部分（必须逐条列出）
- **无签名级不一致。** 以下是对**计划正文**的 3 处偏离（不是对主表的偏离），需 lead 知悉：

  1. **计划 Step 1 的 `Framework.Tests.ps1` 红灯是假的（§0.5 同类陷阱）。**
     计划版本直接调用尚未定义的 `Assert-False` / `Assert-Throws` / `New-TestDir` 等。
     实测：调用不存在的函数抛的是**非终止** `CommandNotFoundException`，它既不中止脚本、
     也不写入 `$script:Failures` —— 计划 Step 2 声称的 "Expected: FAIL" 实测是
     **`Assertions=23 Failures=0`、退出码 0（绿）**。
     实现改为：先 `Get-Command` 逐个断言 11 个函数都在，缺失则 `Assert-True` 报失败后 `return`。
     现在红灯真实：`Assertions=1 Failures=1`，退出码 1。
     **建议把这条守卫写进计划 Step 1。**

  2. **计划 Step 1 的 `$script:Failures.Clear()` 会抹掉其他文件的真实失败（假绿）。**
     `Run-Tests.ps1` 把所有 `*.Tests.ps1` dot-source 进同一作用域，失败列表共享；
     `Framework.Tests.ps1` 按字母序排在 `BuildRelease.Tests.ps1` **之后**、`Layout/Toolchain` 之前，
     它一 `Clear()` 就会把 BuildRelease 的真实失败一起清掉，随后 `Layout/Toolchain` 全绿 →
     runner 报「失败 0 条」、退出码 0。实现改为 `Invoke-FailureProbe`：只按前后差值
     `RemoveAt` 掉探针自己新增的条目，其他文件的失败原样保留。
     **建议计划 Step 1 不要用 `Clear()`，或注明「测试文件不得清空共享失败列表」。**

  3. **计划 Step 4 没提作用域隔离，但 dot-source 会串变量。**
     实测 `Framework.Tests.ps1` 里的 `$assertionsBefore` 覆盖了 runner 的同名局部变量，
     导致该文件被算成 **15** 条断言而不是 40（总数却是对的 143）。
     实现：每个文件放进 `Invoke-TestFile` 函数作用域执行，且 runner 局部变量统一加 `__dsh` 前缀。
     隔离后逐文件 68 / 40 / 30 / 5 = 143，正确。
     **建议计划 Step 4 注明「每文件在函数作用域内 dot-source，runner 局部变量避免与测试文件撞名」。**

- **一处对计划签名的**非**偏离但需说明**：`Assert-Throws` 内部显式钉住 `$ErrorActionPreference = 'Continue'`。
  原因：`Run-Tests.ps1` 在脚本作用域设了 `Stop`，而计划 Step 2 的单文件手动命令没有 ——
  不钉住的话同一条断言在两种入口下结果不同。钉住后语义与 Pester `Should -Throw` 一致：
  只认**终止性**错误（需要捕获非终止错误请在脚本块里自带 `-ErrorAction Stop`）。

#### 主表未覆盖但下游可能需要知道的
- **`Run-Tests.ps1` 的 `-Filter` 匹配的是文件名（`-like '*<Filter>*'`），不是路径也不是内容。**
  `-Filter Layout` → 只跑 `Layout.Tests.ps1`；`-Filter NoSuchTest` → 打印「（没有匹配的测试文件）」，
  `断言 0 条，失败 0 条`，**退出码 0**。
- **测试文件抛未捕获异常会被记成一条失败**，打印
  `FAIL 测试文件抛出未捕获异常：<文件名> — <消息>`，该文件行尾追加「（异常中止）」，
  runner 退出码 1。**不会**再出现「异常中止但退出 0」的假绿。
- **断言库的初始化是幂等的**（`$script:Failures` / `$script:Assertions` 为 `$null` 才初始化），
  所以 `Run-Tests.ps1` 先 dot-source、各测试文件开头再 dot-source 一次不会清零计数。
- **`Assert-Contains` 是字面量子串匹配**（`IndexOf` + `OrdinalIgnoreCase`），不是 `-like` ——
  needle 里的 `[` `]` `*` `?` 不会被当通配符。现有 T1/T2/T3 测试只用普通子串，行为不变。
- **`New-TestDir` 会把 prefix 里的非 `[\w-]` 字符替换成 `_`**（目录名合法性），
  空/空白 prefix 回退为 `dsh-test`。
- **`Remove-TestDir` 对 `$null` / 空串 / 不存在的目录全部静默**，可安全放进 `finally`。
- 全量跑一遍约 **10–15s**（`BuildRelease.Tests.ps1` 会跑三条 `build.cmd`，占绝大部分时间）。
- 逐文件断言数基线（后续任务改测试时对照）：BuildRelease **68** / Framework **40** / Layout **30** / Toolchain **5**，
  合计 **143**。

#### 验证证据（实际跑过的命令与输出）
- **红灯（真实）**：把 `TestFramework.ps1` 还原成 T1 骨架后
  `powershell -NoProfile -ExecutionPolicy Bypass -Command ". .\scripts\tests\TestFramework.ps1; . .\scripts\tests\Framework.Tests.ps1; ... if($script:Failures.Count){exit 1}"`
  → `FAIL  TestFramework.ps1 必须提供 11 个函数，缺少：Assert-False, Assert-FileExists, Assert-FileNotExists, Assert-Throws, New-TestDir, Remove-TestDir, Get-TestSummary`
  ，`Assertions=1 Failures=1`，**退出码 1**
- **绿灯**：`powershell -NoProfile -ExecutionPolicy Bypass -File scripts\tests\Run-Tests.ps1` →
  ```
  ── BuildRelease.Tests.ps1
     断言 68 条，失败 0 条
  ── Framework.Tests.ps1
     断言 40 条，失败 0 条
  ── Layout.Tests.ps1
     断言 30 条，失败 0 条
  ── Toolchain.Tests.ps1
     断言 5 条，失败 0 条
  断言 143 条，失败 0 条
  ```
  **退出码 0**
- **runner 真会红**（临时加 `ZzProbe.Tests.ps1`，含 2 条故意失败）→ `断言 2 条，失败 2 条`，**退出码 1**；
  删除探针后 `Test-Path` = False
- **异常路径**（临时加 `ZzThrow.Tests.ps1` 中途 `throw`）→
  `FAIL  测试文件抛出未捕获异常：ZzThrow.Tests.ps1 — 测试文件自己炸了`，
  `断言 1 条，失败 1 条（异常中止）`，**退出码 1**
- `-Filter Layout` → 只 `── Layout.Tests.ps1`，`断言 30 条，失败 0 条`，退出码 0
- `-Filter NoSuchTest` → `（没有匹配的测试文件）`，`断言 0 条，失败 0 条`，**退出码 0**
- `-Filter Framework` → 只 `── Framework.Tests.ps1`，`断言 40 条，失败 0 条`，退出码 0
- **幂等验证**：连续 dot-source 两次后 2 条断言仍计 2（`Assertions=2 Failures=0`，退出码 0）
- **两种入口一致性**：`-File Run-Tests.ps1` 与计划式手动 `-Command` 下 `Framework.Tests.ps1` 均 `Assertions=40 Failures=0`
- **BOM / 行尾**（三个文件）：
  `TestFramework.ps1 BOM=239 187 191 CRLF=102 bareLF=0` /
  `Run-Tests.ps1 BOM=239 187 191 CRLF=87 bareLF=0` /
  `Framework.Tests.ps1 BOM=239 187 191 CRLF=151 bareLF=0`
- **dot-source 解析检查**（§0.8）：三个文件单独 `. <file>` 均 **退出码 0**（无 ParseException）
- **回归**：
  - `node --test src\tools\test-page-logic.mjs` → `tests 16 / pass 16 / fail 0`，退出码 0
  - `dotnet test src\confighost\tests\ConfigHost.Tests.csproj` → `已通过! 失败: 0，通过: 19，总计: 19`，退出码 0
    （§0.6 的 Medium 完整性修复生效，不再出现 T2 记录里的 `Win32Exception (5)`）
  - T1/T2/T3 三个既有测试文件经 `Run-Tests.ps1` 全通过（68 / 30 / 5，失败 0）

---

### T5 记录（路径规则成文与 daemon 侧实现）

状态：完成
提交：`9a89524` feat(daemon): resolve install root and data dir from own location
　　　（本记录随下一个 docs 提交入库，与 T1–T4 记录同一约定）

#### 与主表一致的部分
- `docs/path-rules.md`：**新建**。含 R1/R2/R3、数据目录 4 步优先级（含"规则 3 用目录存在而非
  `install.json` 存在"的理由）、**F1–F6 规范用例表**（与 §1.1 逐格一致，含 F6）、
  **§1.2 的 14 个字段表**（含示例列）、`-PrintPaths` 诊断入口说明、"发行树不得含 `data\`"硬约束、
  测试对照表。
- 脚本级 `param()`：`-PrintPaths`（switch）、`-ExeDir <p>`、`-DataDir <p>`、`-OutFile <p>`：
  **逐字一致**，且**是文件里第一条语句**（前面只有注释与 `[CmdletBinding()]`）。
- `function Resolve-DaemonPaths { param([string] $ExeDir, [string] $DataDirOverride) }`：
  一致（`$ExeDir` 带 `[Parameter(Mandatory=$true)]`，与计划 Step 4(c) 相同）。
- 返回 **14 个字段、字段名与 §1.2 逐字一致**（见下方"实际产出的 14 个字段名"）。
- `-PrintPaths` 短路位置：**在配置加载之前**（在 `$script:CONFIG_FILE` 赋值、`Test-Path` 配置、
  `LOG_DIR` 创建、主循环之前），写一行 JSON 后 `exit 0`：一致。
- `-OutFile` 给了就写文件，没给才写 stdout：一致。
- `CONFIG_FILE` 改为 `$script:PATHS.DaemonConfig`、`LOG_DIR` 改为 `$script:PATHS.LogDir`：一致。
- 环境变量 `DSH_LAUNCHER_DATA` 作为 override 的第二优先级来源：一致。
- `scripts/tests/DaemonPaths.Tests.ps1` 覆盖 **F1–F6 全部六个用例**（含 F6 环境变量）：
  一致（54 条断言）。

**实际产出的 14 个字段名**（`ConvertTo-Json` 键序 = 下表顺序）：
`InstallRoot` `DataDir` `LogDir` `LauncherDir` `DaemonDir` `ConfigHostDir` `DaemonExe` `TrayExe`
`ConfigHostExe` `DaemonConfig` `TrayJson` `DefaultsJson` `InstallJson` `BackupDir`

#### 与主表不一致的部分（必须逐条列出）
- **无主表级不一致。** 以下是对**计划正文**的偏离（不是对 §1.1/§1.2 的偏离），需 lead 知悉：

  1. **⚠️ 计划 Task 5 的 `Interfaces` 块只列了 10 个字段**（`InstallRoot; DataDir; LogDir; DaemonDir;
     DaemonExe; DaemonConfig; TrayJson; DefaultsJson; InstallJson; BackupDir`），漏了
     `LauncherDir` / `ConfigHostDir` / `TrayExe` / `ConfigHostExe`；而**同一任务的 Step 4(c)、
     §1.2 与主表 §1.3 都说 14 个**。实现按 §1.2 输出 14 个。**建议把计划 Interfaces 块改成 14 个**
     ——否则按计划 Interfaces 逐字实现的子代理会少 4 个字段，T7 parity 必红。
  2. **`Resolve-DaemonPaths` 对 exeDir 的解析加了容错**。计划 Step 4(c) 写
     `(Resolve-Path -LiteralPath $ExeDir).Path`，目录不存在时**抛终止异常**，`-PrintPaths`
     因此无法用来探测"一个还不存在的目录"（诊断场景很常见）。实现改为
     `try { Resolve-Path } catch { [System.IO.Path]::GetFullPath($ExeDir) }`。
     **对已存在的目录，输出与计划版本完全一致**（同一个 `Resolve-Path` 规范化 + 去尾部 `\`）。
  3. **exeDir 是驱动器根（如 `D:\`）时显式 `throw`**。`Split-Path -Parent 'D:'` 返回空串，
     计划版本会拼出 `\launcher`、`\log` 这类假路径。主表未覆盖该输入，实现选择报错而非编造路径。
  4. **计划 Step 2 的测试只对 F4/F5 断言了 `installRoot`，没断言 14 个字段**，也没验证
     "`-PrintPaths` 不建日志目录、不读配置"。实现补上：14 字段集合断言 + 逐字段取值断言 +
     `Assert-False (Test-Path <root>\log)` + **哨兵文件**（在数据目录放一个会被执行的
     `DshLauncherDaemon_Config.ps1`，断言其副作用文件未生成）。断言数 13 → **54**。
  5. **计划 Step 2 测试里的函数名 `Resolve-With` 是裸名**，会污染 `Run-Tests.ps1` 的共享作用域
     （§0.12）。实现改为 `__Resolve-DshPathsProbe`（带 `__dsh` 前缀的变量同理）。

#### 主表未覆盖但下游可能需要知道的
- **`DataDir` 的 override 逐字使用，不做任何规范化**：不 `TrimEnd('\')`、不转绝对路径、不展开
  `~`。传相对路径时 JSON 里就是相对路径。**T6 的 C# `Resolve(exeDir, dataDirOverride)` 必须同样
  逐字使用**，否则 T7 parity 测试会在"override 带尾斜杠/相对路径"的用例上红。
  （`DSH_LAUNCHER_DATA` 走同一条路径，同样不规范化。）
- **`ExeDir` 会被规范化**：`Resolve-Path`（已存在时）或 `GetFullPath`（不存在时）→ 去掉尾部 `\`；
  `InstallRoot` 是它的父目录，同样无尾部 `\`。所有 14 个路径**都不以 `\` 结尾**，分隔符是 `\`。
- **`-PrintPaths` 的 JSON 是单行、UTF-8 无 BOM、`ConvertTo-Json -Compress`**，键序 = §1.2 表格顺序。
  解析方不要依赖 BOM；T7 若要逐字节比较，注意 PS 用 `\` 而非 `/`。
- **`Resolve-DaemonPaths` 纯解析，不创建任何目录、不写文件、不读配置**。唯一的外部输入是
  `$env:DSH_LAUNCHER_DATA` 与 `$env:APPDATA`。**`$env:APPDATA` 为空时 `Join-Path` 会抛** ——
  C# 侧应回退到 `Environment.GetFolderPath(SpecialFolder.ApplicationData)`。
- **`-ExeDir` 同时决定 `$script:APP_DIR`**（优先级高于 `$PSScriptRoot` / `$ScriptRoot` / exe 路径），
  所以 `-PrintPaths` 与生产路径走的是同一个变量，不会出现"探针一套、运行另一套"。
- **正常路径（不带 `-PrintPaths`）实测**：配置文件从**数据目录**读（`<data>\DshLauncherDaemon_Config.ps1`）、
  日志写 `<root>\log`。在临时树里放一个空数据目录跑 exe → 生成 `log\日志说明.txt` + 当日日志，
  日志里 `Config file:` 指向数据目录，随后按既有行为打印
  `FATAL: configuration is incomplete` 并 **exit 1**（**不是回归**：缺配置本来就 exit 1）。
- `-PrintPaths -OutFile <p>` 的父目录必须已存在：`[System.IO.File]::WriteAllText` 不建目录，
  父目录缺失会抛异常 → 退出码 1。
- `scripts/tests/DaemonPaths.Tests.ps1` 的探针**一律走 `-PrintPaths -OutFile`**，从不依赖 stdout
  （§1.3 T5 与计划的实测结论：`-noConsole` 宿主把 stdout 变成 MessageBox 并挂死）。
- 编译后的 exe 若**不传 `-ExeDir`**，`$ScriptRoot` 在 PS2EXE 宿主里可用，仍能正确推出安装根
  （已实测：`InstallRoot` = `dist\dev-install`）。

#### 验证证据（实际跑过的命令与输出）
- **红阶段**（实现前）`powershell -NoProfile -ExecutionPolicy Bypass -File scripts\tests\Run-Tests.ps1 -Filter DaemonPaths`
  → `断言 54 条，失败 51 条`，**退出码 1**；失败信息形如
  `FAIL F1 -PrintPaths 必须以退出码 0 结束（期望 [0]，实际 [1]）`、
  `FAIL F2 JSON 必须恰好 14 个字段（§1.2）（期望 [14]，实际 [1]）`
- **绿阶段**（实现后，同一条命令）→ `断言 54 条，失败 0 条`，**退出码 0**
- **全量回归** `Run-Tests.ps1`（无 filter）→
  `BuildRelease 68 / DaemonPaths 54 / Framework 40 / Layout 30 / Toolchain 5`，
  `断言 197 条，失败 0 条`，**退出码 0**（基线 143 + 本任务 54 = 197）
- **重编译** `cmd /c src\daemon\build.cmd` → `Output file ...\dist\dev-install\daemon\DshLauncherDaemon.exe written`，
  `Built ...`，**EXIT=0**，exe 存在（57856 字节）
- **编译产物上验证 `-PrintPaths`（本任务的核心）**：
  `Start-Process <exe> -ArgumentList @('-PrintPaths','-ExeDir','<repo>\dist\dev-install\daemon','-OutFile','<tmp>.json') -PassThru -NoNewWindow` + `WaitForExit(15000)`
  → **`terminated=True exitcode=0 elapsedMs=250`**（**没有挂起**），输出文件 1709 字节、UTF-8 无 BOM，
  内容为一行 JSON：`{"InstallRoot":"...\\dist\\dev-install","DataDir":"C:\\Users\\...\\AppData\\Roaming\\DshLauncher",
  "LogDir":"...\\dist\\dev-install\\log", ... ,"BackupDir":"...\\_backup"}`
- **编译产物上验证自动推导**（不传 `-ExeDir`）：
  `<exe> -PrintPaths -OutFile <tmp>` → `terminated=True exitcode=0 elapsedMs=250`，
  `InstallRoot=<repo>\dist\dev-install`、`DataDir=%APPDATA%\DshLauncher`、`DaemonDir=<repo>\dist\dev-install\daemon`
- **`-PrintPaths` 无副作用**：跑完后 `Test-Path dist\dev-install\log` = **False**、
  `Test-Path %APPDATA%\DshLauncher` = **False**（没建日志目录、没碰真机数据目录）
- **正常路径未被 `-PrintPaths` 短路破坏**：临时树 `<t>\daemon` + `<t>\data` 跑 exe（无 `-PrintPaths`）
  → `terminated=True exitcode=1 elapsedMs=240`，`<t>\log\日志说明.txt` 与
  `<t>\log\dsh_daemon_2026-12-07-15-53_53.log` 生成，日志含
  `Config file: <t>\data\DshLauncherDaemon_Config.ps1` / `Load error : missing file: ...` /
  `FATAL: configuration is incomplete, refusing to start`（既有行为）
- **stdout 模式（仅 .ps1）**：`powershell -File src\daemon\DshLauncherDaemon.ps1 -PrintPaths -ExeDir <t>\launcher`
  → 退出码 0，stdout **恰好 1 行** JSON
- **`node --test src\tools\test-page-logic.mjs`** → `tests 16 / pass 16 / fail 0`，**退出码 0**
- **`dotnet test src\confighost\tests\ConfigHost.Tests.csproj`** → `已通过! - 失败: 0，通过: 19，总计: 19`，**退出码 0**
- **编码**：`src\daemon\DshLauncherDaemon.ps1`、`scripts\tests\DaemonPaths.Tests.ps1` 均
  **UTF-8 带 BOM + CRLF**（bare-LF=0）；`docs\path-rules.md` 为 **UTF-8 无 BOM + CRLF**
  （与同目录 `docs\config-host.md` 一致）

---

### T6 记录（共享 C# 路径解析）

状态：完成
提交：`d193dc2` feat: add shared C# path resolver with cross-project tests
　　　（本记录随下一个 docs 提交入库，与 T1–T5 记录同一约定）

#### 与主表一致的部分
- `src/shared/PathResolver.cs`，命名空间 `LauncherPaths`，**C# 5 语法**：一致
  （已用托盘真实的 `csc.exe` + `src/launcher/build.cmd` 的 4 个 `/reference` 实测编译通过；
  该引用集**不含 `System.Core`**，所以实现里也没有用 LINQ）。
- `public sealed class ResolvedPaths` —— **14 个 `public string` 属性，setter 是 `internal set`**：
  逐字一致。**属性声明顺序 = §1.2 表格顺序**（测试用反射锁住顺序与个数）：
  `InstallRoot` `DataDir` `LogDir` `LauncherDir` `DaemonDir` `ConfigHostDir` `DaemonExe`
  `TrayExe` `ConfigHostExe` `DaemonConfig` `TrayJson` `DefaultsJson` `InstallJson` `BackupDir`
- `public const string DataDirEnvVar = "DSH_LAUNCHER_DATA";`：一致
- `public static ResolvedPaths Resolve(string exeDir)` —— 读环境变量后委托：一致
- `public static ResolvedPaths Resolve(string exeDir, string dataDirOverride)` —— **纯函数，不读环境变量**：
  一致（有专门用例 `TwoArgOverload_DoesNotReadEnvVar` 锁住）。
- 数据目录 4 步优先级（§1.1）、override **逐字使用**、只有 `ExeDir` 被规范化、14 个字段**都不以 `\` 结尾**：
  一致 —— 与 T5 的 `Resolve-DaemonPaths` 逐条对齐，见下方"验证证据"的实测比对。
- `src/tools/pathprobe/`：`pathprobe <exeDir> [dataDirOverride]` → stdout **一行** JSON，
  **14 个键、键序 = §1.2**：一致。
- `src/launcher/tests/Tray.Tests.csproj`（xUnit / `net8.0-windows` / `<Compile Include="..\..\shared\PathResolver.cs" Link="PathResolver.cs" />`）：
  一致。`src/confighost/tests/ConfigHost.Tests.csproj` 加了**同一条** `<Compile Include>`，
  **未删除**它原有的 `..\ConfigEditor.cs` / `..\FolderTarget.cs` 两条，也未动
  `src\confighost\ConfigHost.csproj` 里 T2 加的 `<Compile Remove="tests\**" />`：一致。

#### 与主表不一致的部分（必须逐条列出）
- **无签名级不一致。** 以下是需要 lead 与 T7 知悉的**行为差异与计划偏离**：

  1. **⚠️ 唯一的行为偏差：`Join-Path` 在"驱动器不存在"时的失败语义没有复刻。**
     实测 T5 的 `Resolve-DaemonPaths`：`Join-Path 'Z:\data' 'x'`（机器上没有 Z:）抛
     **非终止** `DriveNotFoundException` 并返回 `$null`，于是 **5 个以 data 为前缀的字段
     （`DaemonConfig` `TrayJson` `DefaultsJson` `InstallJson` `BackupDir`）变成 `null`**，
     `-PrintPaths` 仍 `exit 0`（`ConvertTo-Json` 把它们写成 `{}`）。C# 侧返回正确路径。
     **这是我刻意不复刻的**，理由：(a) 探针的用途正是"如果装在 Z: 上会算出什么"，
     返回 null 等于拒绝回答；(b) null 会让 T8 的 `TrayConfig`、T9 的 `AppEnv` 在
     `Path.Combine`/`File.Exists` 上直接 NRE。**T7 的 parity 用例不得使用"驱动器不存在"的
     exeDir/override**（本机存在 C/D/E/F/G；用 `%TEMP%` 下的临时树天然满足）。
     其余同类偏差（`\\?\` 长路径前缀、以空格开头的 override）也只在 PS 侧报错/返回 null，
     现实输入不会出现；已在 `PathResolver.JoinPath` 的 `<remarks>` 里成文。
     **建议主表 §1.1 补一句**：「parity 用例只允许使用本机存在的驱动器 / UNC / 相对路径」。

  2. **`pathprobe` 的 overload 选择必须与 daemon 对齐，否则 F6 必红（我第一版就踩了）。**
     `pathprobe` 只有 2 个参数时**不能**一律调纯函数 `Resolve(exeDir, ov)` ——
     那会跳过 `DSH_LAUNCHER_DATA`，实测 F6 两个用例直接 FAIL（PS 用 env，CS 用 `<root>\data`）。
     现在的规则与 T5 的 `if (-not $override) { $override = $env:DSH_LAUNCHER_DATA }` 逐字对应：
     **override 非空 → 走纯函数（完全不看 env）；override 为空/缺省 → 走 `Resolve(exeDir)`（读 env）**。
     这是 §1.3 T6 行没写清的细节，**建议主表注明**。

  3. **`Resolve(exeDir)` 读环境变量时用 `try/catch` 包住**（计划 Step 3 的示例已如此）。
     环境被锁死的进程 `GetEnvironmentVariable` 可能抛；捕获后退化为"没有环境变量"。

  4. **`Resolve(exeDir, ov)` 对退化输入抛 `ArgumentException`**：驱动器根（`C:\`、`C:`）、
     UNC 共享根没有父目录时显式抛错，与 T5 的 `throw` 对应（T5 是 `RuntimeException`，
     C# 是 `ArgumentException`；两者都是"拒绝编造路径"，`pathprobe` 都退 1）。
     计划 Step 3 的示例没有这段（`Path.GetDirectoryName('C:\')` 返回 `null`，
     示例会拼出 `\log` 这类假路径）。**建议计划补上**。

  5. **`pathprobe` 的 JSON 是手写序列化，不是 `JsonSerializer`。**
     计划 Step 5 用 `JsonSerializer.Serialize(new { ... })` —— 匿名类型的属性顺序由编译器
     实现决定，且需要 `System.Text.Json`。手写保证**键序是 §1.2 的字面顺序**、
     与 T5 的 `ConvertTo-Json -Compress` 输出**逐字节可比**（实测两边的 14 个键顺序完全一致）。
     代价是多 30 行转义代码；收益是 T7 可以按字节比对。

#### 主表未覆盖但下游可能需要知道的
- **`pathprobe.exe` 的发布位置固定为 `dist\tools\pathprobe\`**（`dotnet publish ... -o dist\tools\pathprobe`）。
  `dist/` 在 `.gitignore` 里，T7 的 parity 测试若发现缺失需自行 publish（计划 Step 1 已这么写）。
  发布产物是 **framework-dependent**（`pathprobe.exe` 151 KB + `pathprobe.dll` + `.deps.json` +
  `.runtimeconfig.json`），**不是** self-contained 单文件 —— 本机有 .NET 8 运行时即可跑。
  T7 若在无 .NET 8 的机器上跑，需要改成 `-r win-x64 --self-contained`。
- **`pathprobe` 的退出码**：`0` = 解析成功；`1` = 路径规则拒绝（驱动器根/UNC 根）；
  `2` = 参数个数不对（打印 usage 到 stderr）。daemon 的 `-PrintPaths` 在同类退化输入上是 `1`。
- **`ResolvedPaths` 的 setter 是 `internal`**，所以 `Tray.Tests` / `ConfigHost.Tests` / `pathprobe`
  三个 assembly **都只能读**（它们与 `PathResolver` 在同一编译单元里，赋值发生在
  `PathResolver.Resolve` 内部）。下游（T8/T9）拿到的实例天然只读，别试图 `new ResolvedPaths()` 赋值。
- **`NormalizeExeDir` 的语义 = PS `Resolve-Path`（存在时）/ `GetFullPath`（不存在时）+ `TrimEnd('\')`。**
  "存在时"走**纯词法折叠**（不查文件系统、不改大小写、不展开 8.3 短名），因为实测
  `Resolve-Path` 对已存在目录**保留调用方拼写**（`mixedcase` 仍是 `mixedcase`），
  而 `GetFullPath` 会展开 `PROGRA~1`→`Program Files`、并吃掉路径**尾部的空格**。
  两条分支的差异只在"驱动器/短名/尾空格"这类输入上，现实路径不触发；已实测 14/14 一致。
- **环境变量 `APPDATA` 优先，`GetFolderPath` 兜底**（T5 记录里点名要求：PS 侧 `$env:APPDATA`
  为空时 `Join-Path` 会抛，C# 侧不该跟着抛）。正常机器两者恒等。
- 新增文件共 7 个：`src/shared/PathResolver.cs`、`src/launcher/tests/{Tray.Tests.csproj,PathResolverTests.cs}`、
  `src/confighost/tests/PathResolverTests.cs`、`src/tools/pathprobe/{pathprobe.csproj,Program.cs}`；
  修改 1 个：`src/confighost/tests/ConfigHost.Tests.csproj`（只加一条 `Compile Include`）。

#### 验证证据（实际跑过的命令与输出）
- **红阶段（真实）**：把 `src/shared/PathResolver.cs` 临时改名后
  - `dotnet test src\launcher\tests\Tray.Tests.csproj` →
    `error CS2001: 未能找到源文件“...\src\shared\PathResolver.cs”`，**退出码 1**
  - `dotnet test src\confighost\tests\ConfigHost.Tests.csproj` → 同一条 `CS2001`，**退出码 1**
  （不是"测试跑起来但断言失败"——文件缺失时编译就红，符合计划 Step 2 的 Expected。）
- **绿阶段**：
  - `dotnet test src\launcher\tests\Tray.Tests.csproj` → **`已通过! 失败: 0，通过: 16，总计: 16`**，退出码 0
  - `dotnet test src\confighost\tests\ConfigHost.Tests.csproj` →
    **`已通过! 失败: 0，通过: 30，总计: 30`**（原有 19 条 + 新增 11 条），退出码 0
- **F1–F6 在两侧都覆盖**：`Tray.Tests` 与 `ConfigHost.Tests` 各有一份 `PathResolverTests`，
  两个类都含 F1/F2/F3/F4/F5/F6 六个用例（方法名 `F1_NoDataDir_UsesAppData` …
  `F6_EnvVar_WinsOverRootData_LosesToExplicitOverride`），**两侧全绿**。
  Tray 侧另加 10 条：常量名、二参重载纯度、空 override、override 逐字、exeDir 规范化、
  不存在的 exeDir、14 字段集合与顺序、无尾反斜杠、驱动器根抛错、空 exeDir 抛错。
- **C# 5 合规（用托盘的真实编译器，不是 dotnet）**：
  `csc.exe /langversion:5 /target:library /platform:anycpu /optimize+ /reference:System.dll
  /reference:System.Drawing.dll /reference:System.Windows.Forms.dll /reference:System.Management.dll
  src\shared\PathResolver.cs` → **退出码 0**，产物存在。
  另做禁用语法扫描（去掉注释后）：`?.` 0 处、`$"` 0 处、`nameof` 0 处、表达式体成员 0 处。
- **`dotnet build src\confighost\ConfigHost.csproj -c Release`** → **0 警告 0 错误**，退出码 0
  （确认 T2 的 `<Compile Remove="tests\**" />` 仍生效，新增的测试文件没有漏进宿主 exe）。
- **pathprobe 编译**：`dotnet publish src\tools\pathprobe\pathprobe.csproj -c Release -o dist\tools\pathprobe`
  → 退出码 0，产物 `pathprobe.exe`(151552) + `pathprobe.dll`(12288) + `.deps.json` + `.runtimeconfig.json`
- **pathprobe 的 14 键与键序**（样例 `exeDir=<t>\root\launcher`，`<root>\data` 不存在）：
  ```
  {"InstallRoot":"...\\root","DataDir":"C:\\Users\\...\\AppData\\Roaming\\DshLauncher",
   "LogDir":"...\\root\\log","LauncherDir":"...\\root\\launcher","DaemonDir":"...\\root\\daemon",
   "ConfigHostDir":"...\\root\\confighost","DaemonExe":"...\\root\\daemon\\DshLauncherDaemon.exe",
   "TrayExe":"...\\root\\launcher\\DshLauncher.exe","ConfigHostExe":"...\\root\\confighost\\DshConfigHost.exe",
   "DaemonConfig":"...\\DshLauncherDaemon_Config.ps1","TrayJson":"...\\DshLauncher.json",
   "DefaultsJson":"...\\defaults.json","InstallJson":"...\\install.json","BackupDir":"...\\_backup"}
  ```
  `ConvertFrom-Json` 读回的键序 = `InstallRoot,DataDir,LogDir,LauncherDir,DaemonDir,ConfigHostDir,
  DaemonExe,TrayExe,ConfigHostExe,DaemonConfig,TrayJson,DefaultsJson,InstallJson,BackupDir`，**恰好 14 个**。
- **人工 parity 抽查（daemon `-PrintPaths -OutFile` vs `pathprobe`，逐字段比对 14 个）**：
  4 组输入，**全部 14/14 相同，0 处不一致** ——
  ① `<t>\shop\launcher`（无 `<root>\data`）→ DataDir=`%APPDATA%\DshLauncher`；
  ② 同上但建了 `<root>\data` → DataDir=`<t>\shop\data`；
  ③ `<t>\fresh\launcher`（全新根，F1）→ `%APPDATA%\DshLauncher`；
  ④ override=`<t>\altdata\`（带尾反斜杠）→ DataDir **逐字**保留尾反斜杠，5 个派生字段全部 `altdata\xxx`。
  另用**编译后的 daemon exe**（`dist\dev-install\daemon\DshLauncherDaemon.exe`）跑同一组输入，
  与 `pathprobe` 的输出 **`BYTE-IDENTICAL: True`**（两边都是单行 `ConvertTo-Json -Compress` 形式）。
- **扩展 parity 矩阵（26 组，写脚本跑的）**：`=== parity summary: PASS=26  FAIL=0 ===`，覆盖
  F1（含尾反斜杠 / 正斜杠 / 尾正斜杠 / `.` / `..` / 双分隔符 / 不存在的目录 / 相对 exeDir）、
  F2/F4/F5、F3（普通 / 尾 `\` / 双 `\\` / 尾 `/` / 相对 / 相对+`\` / 单空格 / `C:`）、
  F6（env / env+尾`\` / env+override）、退化输入（`C:\` 与 `C:` 两边都拒绝，rc 都是 1）。
- **全量回归**：
  - `Run-Tests.ps1` → `BuildRelease 68 / DaemonPaths 54 / Framework 40 / Layout 30 / Toolchain 5`，
    **`断言 197 条，失败 0 条`**，退出码 0（与 T5 基线 197 完全一致，无回归）
  - `node --test src\tools\test-page-logic.mjs` → `tests 16 / pass 16 / fail 0`，退出码 0
- `git log --oneline -2` → `d193dc2 feat: add shared C# path resolver with cross-project tests`
  / `ae633db docs: fix Task 5 interface field list (10 -> 14) ...`

---

### T7 记录（跨语言路径一致性）

状态：完成
提交：`d2538ed` test: pin PS and C# path resolution to identical results
　　　（本记录随下一个 docs 提交入库，与 T1–T6 记录同一约定）

#### 与主表一致的部分
- `scripts/tests/PathParity.Tests.ps1`：**新建**，对同一组输入断言 PS 与 C# 的 **14 个字段逐一相等**：一致。
- 两侧都读**真实现**，测试不自己算期望值来自证：
  - PS 侧：`powershell -File src\daemon\DshLauncherDaemon.ps1 -PrintPaths -ExeDir <p> -OutFile <json>`
  - C# 侧：`dist\tools\pathprobe\pathprobe.exe <exeDir> [dataDirOverride]`（stdout 一行 JSON）
- **走 `-OutFile`，不依赖 daemon 的 stdout**（§0 的 noConsole MessageBox 陷阱）：一致。
- 按需编译：`dist\tools\pathprobe\pathprobe.exe` 缺失时 `dotnet publish`（计划 Step 1）：一致。
- 失败信息**点名字段并同时给出两侧值**（`Assert-Equal` 的 `期望/实际` 格式）：一致。

#### 用例矩阵（15 个）
| 用例 | exeDir | override | 环境变量 | 覆盖点 |
|---|---|---|---|---|
| F1 | `<t>\f1\launcher` | — | — | 无 `<root>\data` → `%APPDATA%\DshLauncher` |
| F2 | `<t>\f2\launcher` | — | — | 有 `<root>\data` → `<root>\data` |
| F3 | `<t>\f2\launcher` | `<t>\f3data` | — | override 赢过已存在的 `<root>\data` |
| F3+ | 同上 | `<t>\f3data\` | — | **override 逐字使用**，尾反斜杠保留 |
| F4 | `<t>\f4\daemon` | — | — | daemon 目录推出同一 installRoot |
| F5 | `<t>\f5\confighost` | — | — | confighost 同上，且无 data → APPDATA |
| F6 | `<t>\f6\launcher` | — | `<t>\f6env` | 环境变量赢过 `<root>\data` |
| F6+ | 同上 | `<t>\f3data` | `<t>\f6env` | 优先级 1 赢过优先级 2 |
| E1 | `<t>\f2\launcher\` | — | — | **尾反斜杠 exeDir** |
| E2 | `<t>\nested\deeper\launcher` | — | — | **嵌套且不存在的 exeDir**（父目录也不存在） |
| E3 | `f2\launcher` | — | — | **相对 exeDir**（相对子进程 cwd） |
| E4 | `<t>\f2\launcher` | `<Z>:\nope` | — | **override 在不存在的盘符**（§0.14 回归用例） |
| E5 | `<Z>:\nope\launcher` | — | — | exeDir 在不存在的盘符 |
| E6 | `<t>\sp ace\launcher\` | — | — | **带空格 + 尾反斜杠**（命令行引号最易翻车） |
| E7 | `<t>\f2\launcher` | `rel\data` | — | **相对 override**，逐字使用不做绝对化 |

`<Z>` 不是硬编码 `Z:`：测试从 `Z` 往前扫，取**本机确实未挂载**的第一个盘符，
所以换一台机器（Z: 存在）也不会假红。

#### 断言构成（**345 条**，稳定态，实测逐段计数）
- 每个用例 **19** 条：退出码一致 1 + 两侧 JSON 可解析 2 + 两侧键序/键集合 2 + **14 个字段逐一** 14。
  15 × 19 = **285**。
- 规范期望值 **54** 条：带 `ExpectInstallRoot` / `ExpectDataDir` 的用例（共 **27** 个期望键），
  **PS 与 C# 各自**对照 `docs/path-rules.md` 的规范值 → 27 × 2 = 54。
  这一组是独立的第二道闸 —— 见下方"防止自证"。
- 固定守卫 **6** 条：`DshLauncherDaemon.ps1` / `powershell.exe` 存在性 2、
  pathprobe 产物存在性 1、源码指纹文件存在性与一致性 2、未挂载盘符探测 1。
- 合计 285 + 54 + 6 = **345**。
- **首次运行或源码变化时为 347 条**：pathprobe 重编分支多出 `dotnet` 可用性 1 条 +
  编译退出码 1 条。

#### 与主表不一致的部分（必须逐条列出）
- **无签名级不一致，无任何 PS/C# 分歧。** 全部 15 个用例 × 14 字段 = **210 次字段比对全部相等**。
  以下是 4 处对**计划正文**的偏离（不是对主表的偏离），需 lead 与下游知悉：

  1. **计划 Step 1 的测试代码不能照抄：它只覆盖 3 个 exeDir、不覆盖 F1–F6 全集，
     也不覆盖尾反斜杠 / 不存在的盘符 / 相对路径。** 已按主表 §1.1 + 任务要求扩到 15 个用例。
  2. **计划 Step 1 用 `& powershell ... | Out-Null` 与 `& $probe $exeDir | ConvertFrom-Json`，
     在"带空格的路径 + 尾反斜杠"上会被 PowerShell 5.1 的原生参数拼接吃掉收尾引号。**
     实测：`-A "C:\temp\sp ace\launcher\"` 传给子进程变成 `C:\temp\sp ace\launcher"`（多一个引号、
     少一个反斜杠），daemon 直接 `Illegal characters in path` 崩掉。
     实现改为 `ProcessStartInfo` + MSVC 命令行引号规则（`\` 在收尾引号前必须成对）自己拼参数。
  3. **计划 Step 1 的测试在 PS 侧喷大量错误时会死锁。** 先 `ReadToEnd()` stdout 再读 stderr，
     子进程写满 64 KB 的 stderr 管道缓冲后就阻塞，而父进程卡在 stdout 上等它退出 ——
     红灯阶段实测**整个套件挂死**（超过 120s 仍未结束）。改为两路 `ReadToEndAsync()` 并发读，
     并加 120s 超时强杀（`-noConsole` 的 MessageBox 陷阱也会表现为不退出）。
  4. **计划 Step 1 只判断 `Test-Path $probe`，会拿旧二进制比对新实现。** 本任务实测踩到：
     `dotnet publish` 是增量的，源文件改过而产物没重编时测试"绿"得毫无意义；
     更隐蔽的是 **mtime 不可靠** —— `git checkout` / 还原备份把源文件 mtime 变旧后，
     MSBuild 认为产物最新，连 `-t:Rebuild` 都不重编（实测）。
     实现改为**内容指纹**：把 `Program.cs` / `PathResolver.cs` / `pathprobe.csproj` 三个源文件的
     SHA-256 写进 `dist\tools\pathprobe\.source-stamp.txt`，指纹不符就清掉 `bin/obj/dist` 全量重编
     （实测约 4s），并在结尾断言指纹与当前源一致。

- **`src/tools/pathprobe/pathprobe.csproj` 未修改**（计划 Files 里列了"Modify"）。
  它已经固定 `<AssemblyName>pathprobe</AssemblyName>`，发布位置由测试的 `-o dist\tools\pathprobe`
  决定，无需改动。实测 `dotnet publish` 产物路径符合预期。

#### 主表未覆盖但下游可能需要知道的
- **"不存在的盘符"用例现在是常驻回归**（E4/E5）。它锁住的正是 lead 在 `9ef88f1` 修的那条
  分歧（`Join-Path` 返回 `$null` → 5 个 data 派生字段变空）。**任何人把 `__Join` 改回 `Join-Path`
  都会立刻看到 E4 的 5 条失败 + E5 的 14 条失败**，实测共 19 条。
- **测试对 pathprobe 的源码新鲜度是"内容级"的，不是时间戳级。** 下游改 `PathResolver.cs` 后
  直接跑测试即可，测试会自己重编（约 4s），不需要手动 `dotnet publish`。
- **`dist\tools\pathprobe\.source-stamp.txt` 是测试写的**（`dist/` 已在 `.gitignore` 里，不会入库）。
  删掉它只会让下一次跑多花 4s 重编，不会假绿。
- **`Invoke-DshNative` / `ConvertTo-DshNativeArg` / `Get-DshPsProbe` / `Get-DshCsProbe` /
  `Assert-DshPathParity` 都是本文件内的私有函数**（dot-source 会导入共享作用域，函数名带 `Dsh`
  前缀避免与其它测试文件撞名）。下游若要复用"跑一个原生程序并拿 stdout/stderr/退出码"，
  建议直接照抄 `Invoke-DshNative`，不要 dot-source 本测试文件。
- **单文件耗时约 5–7s**（15 个用例 × 2 个进程；pathprobe 需重编时约 +4s）。
  全量套件从 197 条涨到 **542 条**，耗时约 17s。

#### 验证证据（实际跑过的命令与输出）
- **红灯 A（真的会红，且不是异常中止）**：C# 侧把 `DefaultsJson` 的叶子名改成 `defaults.json.RED`
  → `断言 347 条，失败 15 条`，**退出码 1**。15 个用例各失败 1 条，格式为
  `FAIL  F1：字段 DefaultsJson 的 PS 与 C# 值必须逐字相同（期望 [...\defaults.json]，实际 [...\defaults.json.RED]）`
  —— 字段名与两侧值都在。
- **红灯 B（历史回归，E4 专治）**：把 PS 侧 `__Join` 改回 `Join-Path $base $leaf`
  → `断言 345 条，失败 19 条`，**退出码 1**。其中 E4 恰好失败 **5 条**：
  `DaemonConfig` / `TrayJson` / `DefaultsJson` / `InstallJson` / `BackupDir` 的 PS 值变空
  （`期望 []，实际 [Z:\nope\...]`），与 lead 在 §0.14 描述的故障形态**逐字段吻合**。
- **红灯 C（证明测试不会"自证"）**：把 F1 的规范期望值改成 `...\DshLauncher\WRONG`
  → **PS 与 C# 各失败 1 条**（`F1：PS 的 DataDir 必须等于规范值` / `F1：C# 的 DataDir ...`），
  `断言 345 条，失败 2 条`，退出码 1。
  这说明"两侧相等"与"两侧各自符合规范"是**两道独立的闸**，不是拿一个值跟自己比。
- **绿灯**：`powershell -NoProfile -ExecutionPolicy Bypass -File scripts\tests\Run-Tests.ps1 -Filter PathParity`
  ```
  ── PathParity.Tests.ps1
     断言 345 条，失败 0 条
  ```
  **退出码 0**，耗时 6s；连续跑第二次仍 345 条（不重编，5s）。
- **全量套件**：`Run-Tests.ps1`
  ```
  BuildRelease 68 / DaemonPaths 54 / Framework 40 / Layout 30 / PathParity 345 / Toolchain 5
  断言 542 条，失败 0 条
  ```
  **退出码 0**（T6 基线 197 + 本任务 345 = 542，无回归）。
- **C# 回归**：`dotnet test src\launcher\tests\Tray.Tests.csproj` → `失败: 0，通过: 16，总计: 16`，退出码 0；
  `dotnet test src\confighost\tests\ConfigHost.Tests.csproj` → `失败: 0，通过: 30，总计: 30`，退出码 0。
- **node 回归**：`node --test src\tools\test-page-logic.mjs` → `tests 16 / pass 16 / fail 0`，退出码 0。
- **BOM / 行尾**：`BOM=239 187 191`、`CRLF=472`、`bareLF=0`（§0.1）；dot-source 单独加载退出码 0（§0.8）。
- **恢复干净**：所有红灯实验后 `git diff --exit-code -- src\daemon\DshLauncherDaemon.ps1 src\shared\PathResolver.cs`
  **退出码 0**（两个实现与 HEAD 逐字节相同，未被测试改动）。
- `git log --oneline -3` → `d2538ed test: pin PS and C# path resolution to identical results`
  / `9ef88f1 fix(daemon): use Path.Combine so PS and C# path resolution match on absent drives`
  / `5d347ff docs: record T6 shared C# path resolver`

---

### T8 记录（托盘改造与快捷方式自愈）

状态：完成
提交：`109e35b` feat(tray): resolve paths from install root and self-heal shortcuts
　　　（本记录随下一个 docs 提交入库，与 T1–T7 记录同一约定）

#### 与主表一致的部分

- `TrayConfig.Paths`（`ResolvedPaths`）：一致，`public ResolvedPaths Paths { get; }`
- `TrayConfig.Load()`：一致；内部改为 `LoadCore(PathResolver.Resolve(GetExeDirectory()), ...)`
- `TrayConfig.Load(ResolvedPaths paths)`：一致，`internal static`，测试用的重载
- `TrayConfig.CanOpenConfigHost`：一致，`= File.Exists(Paths.ConfigHostExe)`
- `TrayConfig.HasDaemon`：一致，`= File.Exists(Paths.DaemonExe)`
- `TrayConfig.ResolveDaemonExe(ResolvedPaths paths, string jsonValue)`：一致，`internal static`；
  空/空白 → `paths.DaemonExe`；`Path.IsPathRooted` → 原样返回（兼容 0.3.0 绝对路径）；
  否则 `Path.Combine(paths.InstallRoot, v)`
- `TrayConfig.ToRelativeDaemonExe(ResolvedPaths paths, string absDaemonExe)`：一致，`internal static`；
  在安装根下 → 去掉根前缀（形如 `daemon\DshLauncherDaemon.exe`）；不在根下 → 保留绝对值；
  空 → `string.Empty`
- **`DaemonExePath` 保持绝对**：一致。字段 `_daemonExePath` 存绝对路径（`DaemonController` 的
  `File.Exists` / `si.FileName` 用它），只有 `BuildJson` 序列化时经 `ToRelativeDaemonExe` 转相对。
  `RefreshPortFromDaemonConfig` 也走 `BuildJson`，因此同样相对化 —— 计划 Step 3(d) 的subtle 点已按要求落地。
- `BuildJson` 写相对 `daemonExe`：一致（签名扩展为 `BuildJson(paths, daemonExe, port, openMode, edgeAppId)`，
  多一个 `ResolvedPaths` 参数，否则无法相对化）
- `ShortcutSelfHeal.EnsureAll(LauncherPaths.ResolvedPaths paths)` → `IList<string>`：一致，`internal static`；
  返回被创建/修复的 `.lnk` **文件名**列表（无则空表，永不为 null）；**所有异常吞掉**
- `ConfigPageLauncher.OpenConfigPage(string installRoot, string trayExePath)`：一致；
  `HostDirName = "confighost"`；缺组件返回 `未安装配置窗口组件（confighost）`（降级提示，
  不再出现"请先运行 build.cmd"）
- `ContextMenuBuilder`：一致，`OnConfig` 传 `cfg.Paths.InstallRoot`（真正的安装根），
  `RefreshMenuState` 里 `_configItem.Visible = cfg.CanOpenConfigHost`（R3 隐藏「配置」项）
- `DaemonController`：一致。`StartDaemon` 入口 `if (!cfg.HasDaemon) return "未安装守护进程组件（daemon）";`；
  `si.WorkingDirectory = cfg.Paths.DaemonDir`；`StartDshWeb` 改传 `cfg.Paths`
- `DshWebLauncher.StartDshWeb(LauncherPaths.ResolvedPaths paths)`：一致；内部用 `paths.DaemonConfig`
  （数据目录），工作目录回退 `paths.DaemonDir`
- 测试：`TrayConfigTests.cs`（8 条）、`ShortcutSelfHealTests.cs`（5 条）、`ComponentPresenceTests.cs`（3 条），
  共 **16** 条新测试；`Tray.Tests.csproj` 追加两个 `<Compile Include>`；全部断言**真实行为**
- `src/launcher/build.cmd` csc 列表：一致，已加 `Tray\ShortcutSelfHeal.cs` 与 `..\shared\PathResolver.cs`

#### 与主表不一致的部分（必须逐条列出）

- **`TrayConfig.Load()` 的调用方签名无变化，但新增了 `Load(ResolvedPaths)` 为 `internal`。**
  与主表一致，无偏差 —— 记在这里只是提醒：**T9 若也想用"注入路径"的重载，不能跨程序集调 `internal`**，
  ConfigHost 需要自己写 `AppEnv`（计划 Task 9 正是这么做的）。
- **`DaemonDirectory` / `LogDirectory` / `ConfigFilePath` 三个属性保留为兼容别名**，主表没要求保留也没要求删除。
  保留原因：`DaemonController` 有 7 处、`WebTokenReader` 有 1 处仍在读它们，删掉会扩大改动面。
  `DaemonDirectory` 现在返回 `Paths.DaemonDir`、`LogDirectory` 返回 `Paths.LogDir`，
  **不再是从 `_daemonExePath` 反推的目录** —— 这是语义变化，但结果更正确（旧实现会跟着
  JSON 里 `daemonExe` 的目录走，新实现固定为安装根的 `daemon\`）。**T9/T10 不要依赖旧语义**。
- **`BuildJson` 从 `private static BuildJson(string, int, string, string)` 变为
  `internal static BuildJson(ResolvedPaths, string, int, string, string)`**。主表只写"`BuildJson` 写相对路径"，
  没给签名；多出的 `ResolvedPaths` 参数是相对化的必要输入（否则 `ToRelativeDaemonExe` 无根可用）。
  改为 `internal` 是为了测试能直接断言序列化结果（`BuildJson_WritesRelativeDaemonExe`）。
- **`ShortcutSelfHeal` 的 4 个 `.lnk` 文件名提为 `internal const`**（`TrayShortcutName`
  `DaemonShortcutName` `AutostartTrayShortcutName` `AutostartDaemonShortcutName`）＋ `DaemonVbsName`。
  主表没列，属新增公开面（`internal`，不出程序集）。
- **`ConfigPageLauncher.HostDirName` / `HostExeName` 从 `private const` 改为 `internal const`**，
  并新增 `internal const string NotInstalledMessage`。同样是为了测试能引用而不写死字面量。

#### 主表未覆盖但下游可能需要知道的

1. **`TrayConfig` 的构造是私有的，且 `_paths` 是 `readonly`。** 所有实例必须经 `Load()` /
   `Load(ResolvedPaths)` 产生。若某处需要"空路径"实例，`EmptyPaths()` 会给出 14 个空串
   （不是 null）—— **消费方可以无条件解引用 `cfg.Paths.*`，不必判空**。
2. **`TrayConfig.Load()` 读环境变量 `DSH_LAUNCHER_DATA`**（走 `PathResolver.Resolve(exeDir)` 单参重载），
   而 `Load(ResolvedPaths)` 不读。测试一律用 `PathResolver.Resolve(dir, null)` 纯重载构造路径，
   避免与 `PathResolverTests` 的 `WithEnv` 相互干扰（xUnit 并行跑测试类）。
3. **`CanOpenConfigHost` / `HasDaemon` 每次读属性都会打一次 `File.Exists`**（没有缓存）。
   菜单每次右键重算一次，代价可忽略；但**不要在循环里反复读**。
4. **`ShortcutSelfHeal` 依赖 `WScript.Shell` COM**（`Type.GetTypeFromProgID` + `InvokeMember` late binding），
   不引入 COM interop 引用。无桌面会话（服务 / headless CI）下 `GetTypeFromProgID` 返回 null，
   `EnsureAll` 吞掉异常返回空表 —— **托盘照常启动**。`ShortcutSelfHealTests` 在那种环境下会失败，
   按计划应打 `[Trait("Category","RequiresDesktop")]` 并在 CI 排除，**不要删测试**。
   本机（交互式桌面）5 条全绿，`TargetPath` 用 COM 读回逐条比对。
5. **`EnsureAll` 会跳过目标文件不存在的项**（不造指向不存在文件的快捷方式），该 `.lnk` 不进入返回列表。
   所以"只装了 launcher"的机器上第一次跑只会修 3 个（缺 `DshLauncherDaemon.lnk`）。
6. **`IsAlreadyCorrect` 同时比较 `TargetPath` 与 `WorkingDirectory`**（`OrdinalIgnoreCase`）。
   只比 `TargetPath` 会漏掉"指向对但工作目录错"的快捷方式，而 daemon 是按自身目录解析配置的。
7. **`Program.HealShortcuts()` 在 `Application.Run` 之前调用**，并把修复结果写进 `tray_startup.log`
   （`shortcuts repaired: a.lnk, b.lnk`），失败写 `shortcut self-heal skipped: <msg>`。
8. **托盘 exe 的 csc 列表新增两项**：`Tray\ShortcutSelfHeal.cs` 与 `..\shared\PathResolver.cs`。
   后者路径相对 `%PROJDIR%`（= `src\launcher`），即 `src\shared\PathResolver.cs`。
9. **`TrayConfig.cs` 删除了三个私有 helper**（`GetDefaultDaemonDirectory` / `GetDefaultDaemonExePath` /
   `SafeDirectoryName`）与 `PreferredConfigPath` —— 安装根的推导已完全交给 `PathResolver`。
   若下游 grep 这些名字找不到，属预期。
10. **JSON 候选路径顺序改为**（计划 Step 3e）：`Paths.TrayJson`（数据目录）→
    `Paths.LauncherDir\DshLauncher.json`（dev 树未初始化）→ `<exeDir>\DshLauncher.json`（旧布局回退）。
    `ConfigFilePath` 在"一个都不存在"时返回 `Paths.TrayJson`（即将创建的位置），不再返回某个父目录路径。

#### 验证证据（实际跑过的命令与输出）

- **红灯 A（编译级）**：只加测试、未实现 `ShortcutSelfHeal` 时
  `dotnet test src\launcher\tests\Tray.Tests.csproj` →
  `CSC : error CS2001: 未能找到源文件“…\src\launcher\tests\..\Tray\ShortcutSelfHeal.cs”`，**退出码 1**
- **红灯 B（断言级，针对计划 Step 3(d) 的 subtle 点）**：把 `BuildJson` 里的
  `string path = ToRelativeDaemonExe(paths, daemonExe);` 改回 `string path = daemonExe;`
  → `失败: 2，通过: 30`，**退出码 1**，失败项：
  `TrayConfigTests.BuildJson_WritesRelativeDaemonExe` 与
  `TrayConfigTests.RefreshPort_WritesRelativeDaemonExeAndNewPort`
  —— 正好覆盖"序列化相对化"与"刷新端口也相对化"两条独立断言
- **红灯 C（组件判据）**：把 `CanOpenConfigHost` 改成读 `_paths.DaemonExe`
  → `ComponentPresenceTests.HalfInstall_FlagsAreIndependent` 失败（`Assert.False() Failure`），**退出码 1**
- **红灯 D（快捷方式指向）**：把第 1 个 `Ensure` 的 target 从 `paths.TrayExe` 改成 `paths.DaemonExe`
  → 3 条失败（`MissingShortcuts_AreRecreatedWithCorrectTargets` /
  `MovedInstall_RepairsStaleTargets` / `MissingTargetFile_IsSkippedNotCreated`），**退出码 1**
  —— 证明测试看的是 `TargetPath` 内容，不是"文件存在"
- **绿灯（托盘 C#）**：`dotnet test src\launcher\tests\Tray.Tests.csproj` →
  `已通过! 失败: 0，通过: 32，总计: 32`，**退出码 0**
  - 逐文件 `[Fact]` 计数（实测）：`PathResolverTests` **16**（T6 基线）+
    `TrayConfigTests` **8** + `ShortcutSelfHealTests` **5** + `ComponentPresenceTests` **3** = **32**
  - 即 **16 新增**（8+5+3），基线 16 一条未减 → 满足 §1.0「不得降低」
- **托盘 csc 编译（真正的 C# 5 检查）**：`cd src\launcher && build.cmd` →
  `Built …\dist\dev-install\launcher\DshLauncher.exe`，**退出码 0**（无语法/版本错误）
- **`build.cmd` 源码列表**：`git diff -- src/launcher/build.cmd` →
  ```
  +  "%PROJDIR%\Tray\ShortcutSelfHeal.cs" ^
  +  "%PROJDIR%\..\shared\PathResolver.cs" ^
  ```
  （2 行新增，`TrayConfig.cs` 原本就在列表里）
- **全量 PS 回归**：`powershell -NoProfile -ExecutionPolicy Bypass -File scripts\tests\Run-Tests.ps1`
  → `BuildRelease 68 / DaemonPaths 54 / Framework 40 / Layout 30 / PathParity 345 / Toolchain 5`，
  `断言 542 条，失败 0 条`，**退出码 0**（与 §1.0 基线一致，无回归）
- **ConfigHost 回归**：`dotnet test src\confighost\tests\ConfigHost.Tests.csproj` →
  `已通过! 失败: 0，通过: 30，总计: 30`，**退出码 0**
- **页面逻辑回归**：`node --test src\tools\test-page-logic.mjs` → `tests 16 / pass 16 / fail 0`，**退出码 0**
- **编码 / 行尾**（§0.1 的 C# 侧对应约定）：改动的 7 个 `.cs` 与 `.cmd` / `.csproj` 全部
  `bareLF=0`（CRLF），BOM 状态与 HEAD 逐文件一致（`Program.cs` / `ConfigPageLauncher.cs` /
  `DshWebLauncher.cs` 保留 BOM；其余保持无 BOM）
- **`git status --short`（提交后）** → 工作区干净（仅剩本 docs 记录待提交）
- `git log --oneline -3` → `109e35b feat(tray): resolve paths from install root and self-heal shortcuts`
  / `811fcdd docs: pin test baseline (542 PS / 46 C# / 16 node) and T7 parity coverage`
  / `8af88e4 docs: record T7 cross-language path parity test`

---

### T9 记录（ConfigHost 改造）

状态：完成
提交：`f8c0333` feat(confighost): resolve config, data and daemon paths from install root
　　　（本记录随下一个 docs 提交入库，与 T1–T8 记录同一约定）

#### 与主表一致的部分

`AppEnv` 的 10 个成员全部就位（`internal static`，与 `HostDir` 原有可见性一致）：

| 成员 | 实际实现 | 与主表 |
|---|---|---|
| `Paths` | `public static ResolvedPaths Paths { get; } = PathResolver.Resolve(AppContext.BaseDirectory.TrimEnd('\\'))` | 一致 |
| `HostDir` | 保留，`AppContext.BaseDirectory.TrimEnd('\\')`（`HostWindow` / `PageTest` 用它找 `wwwroot`） | 一致（保留） |
| `InstallRoot` | `Paths.InstallRoot` | 一致 |
| `ConfigFile` | `Paths.DaemonConfig` | 一致 |
| `DaemonExe` | `Paths.DaemonExe` | 一致 |
| `AutostartSrcDir` | `Paths.LauncherDir` | 一致 |
| `DefaultsPath` | `Paths.DefaultsJson` | 一致 |
| `BackupDir` | `Paths.BackupDir` | 一致（新增） |
| `TrayJsonPath` | `Paths.TrayJson` | 一致（新增） |
| `ConfigExists` | `File.Exists(ConfigFile)` | 一致 |

`StartupDir`（`SpecialFolder.Startup`）与 `HostVersion` 保留原样，主表未列但也不该来自 `Paths`。

`HostBridge.cs` 的四处改动：`_backup` → `AppEnv.BackupDir`（`:194`）；`JsonConfigPath()` → `AppEnv.TrayJsonPath`
（`:371`）；`daemonExe` 兜底 → 相对形式 `daemon\DshLauncherDaemon.exe` 并统一过 `ToRelativeDaemonExe`；
`ReadPortFromConfig()` 的向上找 `ConfigHost` 循环整体删除 → 直读 `AppEnv.ConfigFile`。

`Program.cs`：`ReadPort()` 同样删除向上找循环 → 直读 `AppEnv.ConfigFile`；`--print-env` 增加
`dataDir` / `trayJsonPath` / `backupDir` / `daemonExe` / `autostartSrcDir` 五行。

`ConfigHost.csproj`：加 `<Compile Include="..\shared\PathResolver.cs" Link="PathResolver.cs" />`，
**T2 的 `<Compile Remove="tests\**" />` 与 `<None Remove="tests\**" />` 原样保留**（下方构建证据验证仍生效）。
`build.cmd` 未改（`dotnet publish` 按 csproj 编入）。

`StartupManager.cs`：**零改动**（`git diff` 为空）。它的唯一路径输入是 `AppEnv.AutostartSrcDir`，
现在指向 `launcher\`；`SourceNames` 的两个 `.lnk` 名保持不变。计划 Step 6 的判断正确。

#### 与主表不一致的部分（必须逐条列出）

1. **`AppEnv.ToRelativeDaemonExe(string)` 是主表没列的新增 `internal static` 成员。**
   计划 Step 4 只写了「`SetOpenMode` 写相对路径」的规则，没给实现位置。放在 `AppEnv` 而不是
   `HostBridge` 私有方法的理由：它是**路径规则**，与 `Paths` 同源；且可以单测（`HostBridge` 的
   `SetOpenMode` 要落盘，单测会写用户数据目录）。规则与托盘 T8 的 `TrayConfig.ToRelativeDaemonExe`
   逐条一致（绝对且在根下→截前缀；绝对且在根外→保留；相对→原样；null/空→空串），
   **但没有跨程序集复用**：`TrayConfig` 的是 `internal`，ConfigHost 拿不到，这是 §0 记录里
   已提醒过的限制，所以两份实现必须同步演进。
2. **`SetOpenMode` 在数据目录不存在时改为「建目录」而不是「报错」。**
   旧实现：`if (!Directory.Exists(dir)) return Fail("找不到托盘目录：" + dir);`。
   新布局下 `DshLauncher.json` 落在**数据目录**（发行版 `%APPDATA%\DshLauncher\`），
   首次安装/首次点「打开方式」时那个目录可能还没建出来，而本方法正是第一个想往里写的人。
   改成 `Directory.CreateDirectory(dir)`；建不出来才 `Fail`。**这是一处行为放宽**，理由是
   旧断言保护的「托盘目录缺失」场景在新布局下不再等价于配置错误。
3. **`--print-env` 的输出行数从 7 行变 12 行。** 主表只要求「增加 `dataDir=` 一行」；
   我顺带把 `trayJsonPath` / `backupDir` / `daemonExe` / `autostartSrcDir` 也打了出来，
   因为它们是本次新增/语义变化的字段，排查「装错目录」时一次看全比再改一次便宜。
   任何按行号/行数解析 `--print-env` 的下游会受影响（目前无）。
4. **`SelfTest.cs` 的断言**不只是「值不需要改」，而是**必须改**（见下一条）。
5. **⚠️ 计划 Step 7 的判断有误，已按实际情况修正。** 计划说「`:37` 的 `Directory.Exists(InstallRoot)`
   与 `:131-132` 的 `*.tmp-*` 断言仍成立，不需要改」。前半句对，**后半句错**：
   `:131` 查的是 `Directory.GetFiles(AppEnv.InstallRoot, "*.tmp-*")`，而 `ConfigEditor.WriteFileAtomically`
   与 `SetOpenMode` 都把临时文件写在**目标文件所在目录** —— 配置与托盘 JSON 现在都在数据目录，
   所以「安装根下无残留」变成了一条**永远为真的空断言**（假绿）。已改为同时检查
   `Paths.DataDir` 与 `InstallRoot`。**这是本次唯一发现的计划缺陷，建议 lead 在计划里更正。**
   另新增 8 条 AppEnv 关系断言（`Paths` 非空、configFile/defaultsPath/trayJsonPath/backupDir 在数据目录、
   daemonExe 在 daemon 目录、autostartSrcDir = launcher 目录等），自检项从 33 条变 **42 条**。

#### 主表未覆盖但下游可能需要知道的

1. **`AppEnv.Paths` 是 `static` 只读、进程内只解析一次。** 它读 `AppContext.BaseDirectory` 与
   `DSH_LAUNCHER_DATA`（走 `PathResolver.Resolve(exeDir)` 单参重载）。所以**同一个进程里改环境变量
   不会生效** —— 测试要换数据目录必须换进程（本记录的做法就是每次起一个新进程）。
   `TrayConfig.Load(ResolvedPaths)` 那种「注入路径」的重载 `AppEnv` **没有**，因为它是 `internal`
   静态类且无实例状态；`AppEnvTests` 是把 `AppEnv.cs` 链接进测试项目来断言的。
2. **`src/confighost/tests/ConfigHost.Tests.csproj` 新增了第三条 `Compile Include`：`..\AppEnv.cs`。**
   `AppEnv` 只依赖 `PathResolver` + BCL（不碰 WebView2/WinForms），所以能像 `ConfigEditor` 一样单文件
   链进来；`internal` 可见性因此天然满足。**不要把 `HostBridge.cs` 也链进来** —— 它依赖
   `IRestartHost`/`DaemonController`/`EdgeAppDetector`，会连锁拖进半个宿主。
3. **`ReadPortFromConfig` / `ReadPort` 现在都只读数据目录里的配置。** 旧行为（向上找 `ConfigHost` 目录）
   在 Debug 产物下能歪打正着找到 `src\ConfigHost\..\DshLauncherDaemon_Config.ps1`；现在没有这条退路 ——
   **在 `bin\Debug` 里直接跑 exe 读不到端口，这是预期行为**（数据目录里没配置就返回 0/「端口未知」）。
   要本地验证端口读取，用 `DSH_LAUNCHER_DATA` 指一个放了配置的目录（本记录的验证证据就是这么做的）。
4. **`HostBridge.SetOpenMode` 的 `daemonExe` 三条分支已在真实 exe 上逐条实测**（见验证证据）：
   根下绝对值→相对、根外绝对值→保留、已是相对→原样。托盘 T8 的 `ResolveDaemonExe` 能读回这三种形式
   （`Path.IsPathRooted` 分支 + `Path.Combine(root, v)` 分支），所以**写读闭环成立**。
5. **`AppEnv` 保留了 4 个 `const`（`ConfigFileName` / `DaemonExeName` / `DaemonProcName` / `DefaultsFile`）。**
   主表没列，但 `HostBridge.BackupConfigOnce`、`DaemonController.ProcName`、`SelfTest` 与新增的
   `AppEnvTests` 都在用；删掉会扩大改动面。它们是**文件名**不是路径，不与 `Paths` 冲突。
6. **`ConfigHost.csproj` 里新加的 `Compile Include` 用的是 `..\shared\PathResolver.cs`**（反斜杠，与
   T2/T6 既有风格一致），不是计划 Step 8 写的 `..\shared\PathResolver.cs` 之外的变体。
   注意本 csproj 已有 `<Compile Include="$(MSBuildProjectDirectory)*.cs" />` 显式 glob，
   新增的链接项**不会**被它重复包含（不同路径）。
7. **托盘侧无回归**：`TrayConfig` 的 `DaemonDirectory` 语义变更（T8 记录第 2 条）与本次无关；
   ConfigHost 不读 `DshLauncher.json` 的 `daemonExe` 来推目录，只原样保留该键。

#### 验证证据（实际跑过的命令与输出）

- **红灯 A（转发关系）**：把 `ConfigFile` 改回 `Path.Combine(Paths.InstallRoot, ConfigFileName)`、
  `AutostartSrcDir` 改回 `Path.Combine(Paths.InstallRoot, "autostart")` →
  `dotnet test src\confighost\tests\ConfigHost.Tests.csproj` →
  `失败! - 失败: 2，通过: 46，总计: 48`，**退出码 1**，失败项
  `AppEnvTests.ConfigFile_IsInTheDataDirectory`、`AppEnvTests.AutostartSrcDir_IsTheLauncherDirectory`
- **红灯 B（相对化规则）**：把 `ToRelativeDaemonExe` 里的 `if (!Path.IsPathRooted(v)) return v;`
  改成无条件 `return v;`（即不做相对化）→ 同命令 →
  `失败! - 失败: 2，通过: 46，总计: 48`，**退出码 1**，失败项
  `ToRelativeDaemonExe_StripsTheInstallRootPrefix`、`ToRelativeDaemonExe_StripsThePrefixCaseInsensitively`
- **绿灯（ConfigHost C#）**：`dotnet test src\confighost\tests\ConfigHost.Tests.csproj` →
  `已通过! - 失败: 0，通过: 48，已跳过: 0，总计: 48`，**退出码 0**
  - 基线 30 一条未减（`ConfigEditorTests` 10 + `FolderTargetTests` 6 + `PathResolverTests` 11 … 共 30），
    新增 `AppEnvTests` **18** 条 → 48。满足 §1.0「不得降低」
- **宿主构建**：`dotnet build src\confighost\ConfigHost.csproj -c Release` → **0 警告 0 错误**，退出码 0
  （证明 T2 的 `tests\**` 排除仍生效：`AppEnvTests.cs` 没有被编进宿主 exe）
- **`build.cmd`**：`src\confighost\build.cmd` → `[4/4] result / exe bytes: 62352658`，**退出码 0**；
  产物 `dist\dev-install\confighost\DshConfigHost.exe` 存在、
  `dist\dev-install\confighost\wwwroot\index.html` 存在、**恰好 6 个 dll**
  （`WebView2Loader` `D3DCompiler_47_cor3` `PenImc_cor3` `PresentationNative_cor3`
  `vcruntime140_cor3` `wpfgfx_cor3`）+ `default-config.ps1`
- **`--print-env`（真实 exe，未设 `DSH_LAUNCHER_DATA`）**：
  ```
  installRoot=…\worktrees\refactor-layout\dist\dev-install
  hostDir=…\dist\dev-install\confighost
  dataDir=C:\Users\Anicomig\AppData\Roaming\DshLauncher
  configFile=C:\Users\Anicomig\AppData\Roaming\DshLauncher\DshLauncherDaemon_Config.ps1
  configExists=False
  startupDir=C:\Users\Anicomig\AppData\Roaming\Microsoft\Windows\Start Menu\Programs\Startup
  defaultsPath=C:\Users\Anicomig\AppData\Roaming\DshLauncher\defaults.json
  trayJsonPath=C:\Users\Anicomig\AppData\Roaming\DshLauncher\DshLauncher.json
  backupDir=C:\Users\Anicomig\AppData\Roaming\DshLauncher\_backup
  daemonExe=…\dist\dev-install\daemon\DshLauncherDaemon.exe
  autostartSrcDir=…\dist\dev-install\launcher
  hostVersion=0.3.0
  ```
  —— 配置/默认值/托盘 JSON/备份全在数据目录，daemon exe 在 `daemon\`，自启源在 `launcher\`，逐条符合 §1.2
- **`--selftest`（真实 exe，`DSH_LAUNCHER_DATA` 指向临时目录，配置为 UTF-8 BOM + 纯 LF）**：
  `===== 42 通过 / 0 失败 =====`，**退出码 0**
  （含新增的 8 条 AppEnv 关系断言 + 两条 `★` 只读铁律断言）
  > 说明：本机**不需要** GUI/WebView2 —— `--selftest` 是纯控制台路径（`SelfTest.Run()` 不建窗口），
  > 所以计划 Step 3 的「若需 GUI 就用单测代替」不适用，直接给了真实输出。
  > 首次用 `default-config.ps1` **原样**当配置跑时出现 1 条 FAIL（`配置文件是 LF（无 CR） -> CR 个数=62`）——
  > 那是我的夹具问题：模板本身是 CRLF，而 `_Common.ps1:369` 在写运行时配置时会
  > `-replace "`r`n","`n"` 归一成纯 LF。按真实安装产物复刻夹具后 **42/0**。
- **`SetOpenMode` 三条分支（真实 exe + `--openmode-test keep`，每次独立临时数据目录）**：
  - 文件不存在（首次写）→ 落盘 `"daemonExe": "daemon\\DshLauncherDaemon.exe"`
  - 旧值 = `<installRoot>\daemon\DshLauncherDaemon.exe`（绝对且在根下）→ 落盘 `daemon\\DshLauncherDaemon.exe`
  - 旧值 = `C:\Other\DshLauncherDaemon.exe`（绝对且在根外）→ 落盘 `C:\\Other\\DshLauncherDaemon.exe`（保留）
  - 旧值 = `daemon\DshLauncherDaemon.exe`（已相对）→ 原样保留
  - 同时 `webPort` / `openMode` / `edgeAppId` 三键保留，JSON 仍是 CRLF + 无 BOM
- **端口读取（两条路径都改了）**：
  - `--detect-app`（走 `Program.ReadPort`），配置在临时数据目录且 `$CONFIG_PORT = 3999` → `usePort=3999`，退出码 0
  - `--detect-app-bridge`（走 `HostBridge.ReadPortFromConfig`）同配置 → `{"ok":true,…}`，退出码 0
  - **负例**：数据目录里没有配置 → `{"ok":false,"message":"端口未知，无法检测"}`（返回 0，不崩、不瞎猜）
  - 对照：`dist\dev-install\DshLauncherDaemon_Config.ps1` 与
    `dist\dev-install\confighost\DshLauncherDaemon_Config.ps1` **都不存在** —— 旧实现找的就是这两处，
    证明「旧 walk 在新布局下必然静默找不到」
- **向上找循环已绝迹**：`Select-String -Path src\confighost\*.cs -Pattern 'ConfigHost"'` → 仅 4 处，
  全部是**注释**（`HostBridge.cs:598` `Program.cs:245` 说明该循环已删除）或无关的
  `"DshConfigHost","WebView2"` 用户数据目录名（`HostWindow.cs:85` `PageTest.cs:91`）。
  另用 `GetFileName\(dir\)|for \(int up = 0|up < 6` 扫全目录 → **0 处**
- **全量 PS 回归**：`powershell -NoProfile -ExecutionPolicy Bypass -File scripts\tests\Run-Tests.ps1`
  → `Framework 40 / Layout 30 / PathParity 345 / Toolchain 5 …`，`断言 542 条，失败 0 条`，**退出码 0**
  （与 §1.0 基线一致，无回归）
- **托盘 C# 回归**：`dotnet test src\launcher\tests\Tray.Tests.csproj` →
  `已通过! - 失败: 0，通过: 32，总计: 32`，**退出码 0**
- **页面逻辑回归**：`node --test src\tools\test-page-logic.mjs` → `tests 16 / pass 16 / fail 0`，**退出码 0**
- **编码 / 行尾**：改动的 6 个文件全部 `bareLF=0`（CRLF），BOM 状态与 HEAD 逐文件一致
  （`AppEnv.cs` / `SelfTest.cs` 保留 BOM；`HostBridge.cs` / `Program.cs` / 两个 `.csproj` 无 BOM）。
  新建的 `AppEnvTests.cs` 为 LF（与 T6/T7 建立的测试文件约定一致：`PathResolverTests.cs` 也是 LF）
- **`git status --short`（提交后）** → 工作区干净（仅剩本 docs 记录待提交）
- `git log --oneline -3` → `f8c0333 feat(confighost): resolve config, data and daemon paths from install root`
  / `1e5f27d docs: record T8 tray signatures, DaemonDirectory semantic change and COM caveat`
  / `f0ba23a docs: record T8 tray path resolution and shortcut self-heal`

---

### T10 记录（脚本层改造）

状态：完成
提交：`4655dca` feat(scripts): move user data to data dir and adopt new layout
　　　（本记录随下一个 docs 提交入库，与 T1–T9 记录同一约定）

#### 与主表一致的部分

`Get-Layout -Root <p> [-DataDir <p>]` → **22 个字段逐字符合 §1.5，顺序也一致**：

```
Root DataDir DaemonExe ConfigPs1 LogDir TrayDir TrayExe Json
LauncherShortcut DaemonShortcut AutostartDir Vbs Shortcut TrayShortcut
ConfigHostDir ConfigHostExe WwwRoot Template DefaultsJson BackupDir
InstallJson PluginsDir
```

实测 `(@($layout.PSObject.Properties.Name)).Count = 22`，`-join ','` 与 §1.5 逐字相等（测试钉住）。
`AutostartDir` = `TrayDir`；`LauncherShortcut` = `<root>\DshLauncher.lnk`；
`DaemonShortcut` = `<root>\DshLauncherDaemon.lnk`；`Template` = `<root>\confighost\default-config.ps1`；
`DefaultsJson` / `InstallJson` / `BackupDir` 在**数据目录**；`PluginsDir` = `<root>\plugins`：一致。

| 主表 §1.3 T10 项 | 实际实现 | 一致 |
|---|---|---|
| `Get-DataDir -InstallRoot <p> [-Override <p>]` | 4 条优先级逐字：override → `DSH_LAUNCHER_DATA` → `<root>\data` **目录存在** → `%APPDATA%\DshLauncher` | ✅ |
| `Get-Layout -Root <p> [-DataDir <p>]` | 22 字段（见上）；不给 `-DataDir` 时走 `Get-DataDir` | ✅ |
| `Merge-ConfigFromOld -OldConfigPath -TemplatePath` → `@{Text;Merged;Undetected}` | 三键齐全；**MatchEvaluator**（非字符串替换） | ✅ |
| `Write-JsonConfig -JsonPath -DaemonExePath -Port -InstallRoot` | `daemonExe` 写相对安装根；`openMode`/`edgeAppId` 一字未改地保留 | ✅ |
| `Test-InstallIntegrity` 支持 `OK/INFO/WARN/FAIL` | 四级；`Show-Integrity` 扩展为四级（INFO 深灰） | ✅ |
| `Install.ps1` `-Root -DataDir -Version -StartupDir`；写 `install.json` | 四个参数齐全；`install.json` UTF-8 **无 BOM** | ✅ |
| `Uninstall.ps1` `-Root -DataDir -StartupDir -LocalAppDataDir -DryRun -Answer1/2/3 -ForceDeleteDir` | 全部保留，新增 `-DataDir`；第 [3] 段目标 = 整个数据目录；`$keep=@()` | ✅ |
| `Fixed.ps1` / `Initialization.ps1` 适配新布局 | `Fixed` 备份到 `<data>\_backup`；`Initialization` 不再改 JSON 的 `daemonExe` | ✅ |

**Step 3b（阻塞项）已修**：`$script:TemplateRelPath = 'confighost\default-config.ps1'`、
`$script:DefaultsJsonRel = 'defaults.json'`；`Get-TemplatePath` 与
`Write-DefaultsJsonFromTemplate` **都改为只接受 `-Layout`**（不再有 `-Root`）。
测试断言 `Write-DefaultsJsonFromTemplate` 真的产出 `<data>\defaults.json` 且
**不再**写到 `confighost\defaults.json`（防回归）。实测 smoke 里 `[页面] defaults.json 已按模板生成（15 项）`。

**`Write-JsonConfig` 的两处调用点都补了 `-InstallRoot`**：
- `_Common.ps1` `Invoke-Initialization` 第 2 步 → `-InstallRoot $Layout.Root`
- `Fixed.ps1` `Fix-TrayJson` → `-InstallRoot $Layout.Root`

**`Test-InstallIntegrity` 的 `daemonExe` 比较已改为两种形式都接受**（相对路径按 `$Layout.Root`
解析后比，绝对路径原样比）。三条分支各有断言：相对 → OK、0.3.0 的绝对 → OK、指向别处 → FAIL。
不做这个改动会永远 FAIL，`Install.ps1` 恒 exit 1。

**`Install.ps1` 保留模板归一化（§0.19）**：配置由 `Invoke-Initialization` 的
`Write-Utf8Bom ... ($r.Text -replace "`r`n", "`n")` 写出。实测 smoke：`BOM=True`、`CR count=0`、`LF=39`。

#### 与主表不一致的部分（必须逐条列出）

1. **`Get-TemplatePath` 的签名变了，且主表 §1.3 T10 没列它。**
   B3 计划（`2026-12-04-installer.md:404`、`:547`）写的是 `Get-TemplatePath -Root <root>`。
   **实际是 `Get-TemplatePath -Layout <layout>`**（返回 `$Layout.Template`）。这是计划
   Step 3b 明确要求的（"改为 `-Layout`"），但与 B3 的调用方式冲突。
   **建议 lead 更新 B3 计划 Task 3 Step 6 的调用为 `Get-TemplatePath -Layout (Get-Layout -Root $targetRoot)`**，
   或在 §1.3 的 A2 行里把 `Get-TemplatePath` 的签名写成 `-Layout`。
   同理 `Write-DefaultsJsonFromTemplate` 也**只接受 `-Layout`**（原 `-Root`）—— 主表完全没列这个函数。

2. **`Install.ps1` 的 `-DataDir` 语义与 B3 计划有一处需要 lead 拍板的冲突。**
   主表 §1.3 T10 与计划 Task 10 Step 6 都说「不给 `-DataDir` → `%APPDATA%\DshLauncher`；
   给了 → 用它（并创建它）」。实际实现**严格走 `Get-DataDir`**，即：
   `-DataDir` 为空时还会看 `DSH_LAUNCHER_DATA` 与 `<root>\data` 是否存在。
   后果：**dev 树里如果不传 `-DataDir`，而 `<root>\data` 已存在，数据目录就是 `<root>\data`**
   （这正是 spec §5.7 想要的 dev 隔离），而不是 APPDATA。只有「`<root>\data` 不存在且无环境变量」
   才落到 APPDATA。我认为这符合 §1.1（数据目录优先级是全局规则，`Install` 不该是例外），
   但**字面上与计划那句"不给 → APPDATA"不一致**。建议主表按 §1.1 表述为「不给 → 按 `Get-DataDir` 解析」。

3. **`Uninstall.ps1` 的安全闸放在 `Get-DataDir` 之前，且 `-DataDir` 解析在闸之后。**
   主表只要求「含安全闸，不像则 exit 2」。实现细节：闸只检查 `daemon\DshLauncherDaemon.exe`、
   `launcher\DshLauncher.exe`、`uninstall.exe` 三个入口（与计划 Step 8 逐字一致）。
   **副作用（下游需知）**：dev 树 `dist\dev-install\` 里既没有 `uninstall.exe` 也没有
   `launcher\DshLauncher.exe` 时（只编译了 daemon）会被拒绝 —— 这是有意的保守行为。

4. **`Install.ps1` 的 `install.json` 由 `Install.ps1` 自己写，没有用 `Write-InstallJson`。**
   B3 计划 Task 2 要在 `_Common.ps1` 里新增 `Get-InstallJsonPath` / `Read-InstallJson` /
   `Write-InstallJson`，并把 `Install.ps1` 改成调用它们。**T10 阶段这三个函数还不存在**（属 A2），
   所以现在是内联 `[ordered]@{...} | ConvertTo-Json` + `Write-Utf8NoBom`。
   **A2 落地时应把这段替换成 `Write-InstallJson`，删掉内联版本**，否则会有两份写入口
   （违反"不产生第二份真相"）。字段名 `installRoot` / `version` / `components` / `installedAt`
   与 B3 的 `Write-InstallJson` 契约逐字一致，替换是纯机械操作。

5. **`Install.ps1` 额外加了插件提示**（`dsh plugin add "<plugins>\dsh-get-token-url"`），
   这是 **B3 计划 Task 2 Step 4** 的内容，不是 T10 的。加的理由：`PluginsDir` 字段是 T10 新增的，
   而安装脚本是唯一合适的提示位置；提前实现不影响 B3（B3 只需确认不再重复添加）。
   同理 `components` 数组按入口文件判定时**包含 `plugins`**（B3 的测试断言 4 个组件，已对齐）。

6. **`Get-AutostartShortcuts` 的 `Target` 语义未变**（daemon 那条指向 VBS，托盘那条指向 exe），
   但新增了一个按 `Target` 前缀判定"归属组件"的逻辑（`Test-InstallIntegrity` 内部用），
   用来在缺组件时把对应的自启源检查降级为 INFO。这是主表没覆盖的实现细节。

#### 主表未覆盖但下游可能需要知道的

- **新增公开函数 `Write-DaemonShortcut -Layout <layout>`**（`_Common.ps1`）：建/修根目录
  `DshLauncherDaemon.lnk`（指向 `daemon\DshLauncherDaemon.exe`，`WindowStyle=1`）。
  `Invoke-Initialization` 与 `Fixed.ps1` 的 `Fix-Shortcuts` 都会调用它 —— 现在安装会建
  **4 个** `.lnk`（根目录 2 + `launcher\` 2），与 spec §5.6 的自愈清单一致。
- **新增 `$script:DaemonShortcutName = 'DshLauncherDaemon.lnk'`**（`_Common.ps1` 顶部常量区）。
- **`Resolve-TrayExe` 的 `dist\` 回退已删除**（主表 §1.3 T10 的括注要求）。函数仍在，
  签名不变，只是恒返回 `<TrayDir>\DshLauncher.exe`。**下游不要再指望源码树的 `dist\` 回退**。
- **`Get-DataDir` 的 override / 环境变量值按原样返回**（不 TrimEnd、不绝对化），
  与 `PathResolver.Resolve(exeDir, dataDirOverride)` 的"verbatim"契约一致；
  `$InstallRoot` 自身会被 `TrimEnd('\')`。**注意这与计划 Step 3 的示例代码不同**
  （计划写的是 `$Override.TrimEnd('\')`）—— 我按 §1.1 + C# 侧的 parity 要求实现，
  否则 `PathParity` 的带尾斜杠用例会分叉。`Get-Layout` 里 `$DataDir.TrimEnd('\')` 仍在
  （布局字段统一无尾斜杠），两处不矛盾。
- **`Test-InstallIntegrity` 的 `INFO` 级别不参与失败计数**，`Install.ps1` 只看 `FAIL`
  决定 exit code（`$nf -gt 0 → exit 1`）。所以「只装 daemon」的安装根会 exit 0。
- **`Show-Integrity` 会往 information 流写大量行**。测试里调用它要用 `6>$null` 否则
  整张体检表会刷进测试日志（`Scripts.Tests.ps1` 已这么写）。
- **`Uninstall.ps1` 的 `-DataDir` 是新增参数**（主表 §1.3 T10 行没列，但 §1.3 T10 的
  `Uninstall.ps1` 签名里有 `-DataDir`）—— 已实现。
- **`Install.ps1` 写 `install.json` 的位置在体检之前**（B3 计划要求），所以体检 FAIL
  也一定留下安装记录。
- **`$script:TemplateRelPath` / `$script:DefaultsJsonRel` 仍保留**（`Fixed.ps1` 的提示语已改用
  `$Layout.Template`，但常量还在，作为"相对名"的文档）。它们**不得**再被用于拼路径。

#### 验证证据（实际跑过的命令与输出）

- **红灯（真实）**：`git stash` 掉 `_Common.ps1` 后
  `powershell -NoProfile -ExecutionPolicy Bypass -File scripts\tests\Run-Tests.ps1 -Filter Scripts`
  → `FAIL 测试文件抛出未捕获异常：Scripts.Tests.ps1 — The term 'Get-DataDir' is not recognized`，
  `断言 1 条，失败 1 条`，**退出码 1**（不是假绿：异常被 runner 记成失败）
- **绿灯**：同命令 → `断言 76 条，失败 0 条`，**退出码 0**
- **全量 PS 回归**：`powershell ... -File scripts\tests\Run-Tests.ps1`
  → `断言 618 条，失败 0 条`，**退出码 0**
  （基线 542 → 618，**+76 全部来自新增的 `Scripts.Tests.ps1`**，其余 6 个文件一条未减：
  BuildRelease 68 / DaemonPaths 54 / Framework 40 / Layout 30 / PathParity 345 / Toolchain 5）
- **托盘 C#**：`dotnet test src\launcher\tests\Tray.Tests.csproj`
  → `已通过! - 失败: 0，通过: 32，已跳过: 0，总计: 32`，**退出码 0**（与 §1.0 一致）
- **ConfigHost C#**：`dotnet test src\confighost\tests\ConfigHost.Tests.csproj`
  → `已通过! - 失败: 0，通过: 48，已跳过: 0，总计: 48`，**退出码 0**（与 §1.0 一致）
- **页面逻辑**：`node --test src\tools\test-page-logic.mjs`
  → `tests 16 / pass 16 / fail 0`，**退出码 0**
- **端到端 smoke**（合成树 = `launcher\` + `confighost\{wwwroot,default-config.ps1}` + `daemon\` + `log\`；
  模板原样复制 = CRLF）：
  `Install.ps1 -Root <tmp>\install -DataDir <tmp>\data -StartupDir <tmp>\startup -Version 9.9.9`
  → **退出码 0**，体检 21 项**全部 OK**（无 WARN 无 FAIL），并且：
  - `install.json` 存在、**无 BOM**、内容
    `{"installRoot":"<tmp>\\install","version":"9.9.9","components":["launcher","confighost","daemon"],"installedAt":"2026-12-07T18:39:23…"}`
  - 配置 `DshLauncherDaemon_Config.ps1`：**BOM=True、CR=0、LF=39**（§0.19 的归一化生效）
  - 根目录 `DshLauncher.lnk` → `<tmp>\install\launcher\DshLauncher.exe`
  - 根目录 `DshLauncherDaemon.lnk` → `<tmp>\install\daemon\DshLauncherDaemon.exe`
  - `launcher\LaunchDshLauncherDaemon.lnk` / `LaunchDshLauncher.lnk` 均生成
  - 托盘 JSON：`"daemonExe": "daemon\\DshLauncherDaemon.exe"`（相对路径）
  - `defaults.json` 生成在 `<tmp>\data\`（**证明 Step 3b 修好了**）
  - **真机 `%APPDATA%\DshLauncher` 逐字节指纹不变**（`Get-FileHash` 逐文件比对 → `True`）
  - 临时树已清理
- **Uninstall 安全闸**（三道，`-DryRun` + 全部 `-Answer n`，**没有让任何东西被删**）：
  1. `-Root <本仓库根>`（模拟从 `scripts\` 误启动）→ 打印
     `拒绝删除：… 不像一个安装根（缺 daemon\DshLauncherDaemon.exe、launcher\DshLauncher.exe 与 uninstall.exe）。`
     **退出码 2**；仓库根子项数 **14 → 14 不变**；`scripts\_Common.ps1` / `src\daemon\…ps1` / `.git` 全部仍在
  2. `-Root <空临时目录>`（用户指错目录）→ 同样**退出码 2**，目录仍存在
  3. 正例：`-Root <有 daemon\DshLauncherDaemon.exe 的合成根>` → 闸通过，**退出码 0**，
     `-DryRun` 下安装树与数据目录都原封不动
- **编码 / 行尾**：改动的 5 个 `.ps1` + 新建的 `Scripts.Tests.ps1` 全部
  **UTF-8 带 BOM + CRLF**，`Parser::ParseFile` 逐个 `PARSE OK`（§0.1 / §0.8）。
  过程中踩到一次真实事故并已修复：`edit` 工具写文件会**丢 BOM**，导致
  `_Common.ps1` 在 PS 5.1 下 `ParseException`（"Missing closing '}'"）+ 中文乱码 ——
  **每次用 `edit` 改完 `.ps1` 都必须重写 BOM**。
- `git log --oneline -1` → `4655dca feat(scripts): move user data to data dir and adopt new layout`
- `git status --short`（提交后）→ 工作区干净（仅剩本 docs 记录待提交）

---

### T11 记录（端到端验收）

状态：完成
提交：`d42259f` test: end-to-end coverage for dev tree, relocation and APPDATA isolation
　　　`853ff7b` fix(build): stage autostart VBS and runtime dlls, keep install-time .lnk out of release

#### 与主表一致的部分

- `scripts/tests/E2E.Tests.ps1` 产出：一致。**83 条断言**，覆盖主表 §1.3 T11 行的三件事：
  dev 树跑通 / 搬走仍可用 / 真机 APPDATA 逐字节不变。
- 用 `[System.IO.Path]::Combine` 拼路径（§0.14）、临时变量 `__dsh` 前缀（§0.12）、
  未调用 `$script:Failures.Clear()`：一致。
- `-StartupDir` 全程指向临时目录，测试从未触碰真实启动文件夹：一致。
- 未改动 §1 主表（本轮只填 §2）。

#### 与主表不一致的部分（必须逐条列出）

无签名级不一致。**三处对计划 Task 11 Step 1 示例代码的偏离**（都是让测试真的能红）：

1. **计划里的 `& <exe> -PrintPaths -OutFile $out` 拿不到退出码，也拿不到输出文件。**
   daemon 是 PS2EXE `-noConsole` 的 **Windows 子系统**程序，`&` 调用不等待它结束就返回
   （实测 `$LASTEXITCODE` 为空，紧接着读 `-OutFile` 时文件还没写出来）。已改为
   `Start-Process -Wait -PassThru` 拿真实 `ExitCode`。
2. **计划里的 `& powershell ... 2>&1 | Out-Null` 在 `Run-Tests.ps1` 下可能抛 NativeCommandError。**
   runner 设了 `$ErrorActionPreference='Stop'`，对原生 stderr 做管道重定向会把真实失败变成
   「测试文件抛出未捕获异常」。已改为 `Start-Process -RedirectStandardOutput/-RedirectStandardError`
   再读文件，并用 `[Text.Encoding]::Default`（本机 GBK）解码，失败时把输出尾部拼进断言消息。
3. **计划用「只比哈希」证明配置未被修改 —— 这条能假绿。** 实测把 `_Common.ps1` 的
   `if (Test-Path $Layout.ConfigPs1)` 改成 `if ($false)`（即 Install/Initialization 无条件重建配置），
   哈希断言**仍然全绿**：`Write-Utf8Bom` 用同样内容重写，SHA256 一模一样。
   已改为 `Get-DshFileStamp`（SHA256 + 字节数 + `LastWriteTimeUtc.Ticks`）。改完后同一条变异
   稳定失败 2 条（哈希相同、mtime 不同），见验证证据「红灯 C」。
   这条也说明完成标准 #10 的「不修改」在字节层面**不足以**被哈希证明。

#### 主表未覆盖但下游可能需要知道的

1. **本任务修好了三个真实缺陷**（都是写 E2E 时暴露的 silent-green，不是 T11 引入的）：
   - `src/launcher/build.cmd` 从未把 `LaunchDshLauncherDaemon.vbs` staging 进
     `dist\dev-install\launcher\`。后果：`Install.ps1` 建不出
     `launcher\LaunchDshLauncherDaemon.lnk`，体检判 FAIL、**退出码 1**，dev 树只装出 3 个 `.lnk`。
     这直接违反完成标准 #3（dev 树与发行树同构）。已在 build.cmd 末尾 `copy` 并检查存在性。
   - `src/confighost/build.cmd` 只检查 exe 与 `wwwroot\index.html`。`dotnet publish` 是**增量**的：
     `%PUB%` 里缺 dll 时 MSBuild 认为输出已是最新、不会补回，脚本照样打印 `staged into ...`
     并 **exit 0**，而 dev 树的 `confighost\` 静默丢掉全部 6 个原生 dll（`DshConfigHost.exe` 起不来）。
     实测复现：删掉 `%PUB%` 的 6 个 dll 后跑旧 build.cmd → `EXIT=0`、`dev dll count=0`。
     已改为校验 6 个 dll → 缺失则 `rmdir %PUB%` 强制一次干净 publish → 重新 staging →
     逐个 `if not exist` 检查（缺任何一个 `exit /b 1`）。
   - `build/Build-Release.ps1` 在 dev 树里存在 `launcher\*.lnk` 时会**把它们复制进发行树**。
     那两个 `.lnk` 是 `Install.ps1` 安装期生成的，内部是**指向开发者机器**的绝对路径；
     开发机跑过一次 Install / E2E 之后再组装，发行树就带上死链。
     已改为这两项只从 `src\launcher` 解析（那里永远没有 → 走既有的 `InstallTimeShortcuts`
     WARN 跳过分支）。修复后发行树 `launcher\` 恰好是 `DshLauncher.exe` + `LaunchDshLauncherDaemon.vbs`，
     与 §0.9 一致。
2. **`BuildRelease.Tests.ps1` 增加 3 条断言**（68 → 71）钉住上面第 3 个缺陷：
   两个 `.lnk` 必须 `Assert-FileNotExists`，且发行树 `launcher\` 的文件名集合必须**恰好**
   是 `DshLauncher.exe,LaunchDshLauncherDaemon.vbs`。**这一条只有在 dev 树里真的存在
   `launcher\*.lnk` 时才会红** —— 顺序上 `BuildRelease.Tests.ps1` 排在 `E2E.Tests.ps1` 之前，
   而 E2E 会建出那两个 `.lnk` 并留在 `dist\dev-install\` 里，所以**第二次**跑全量才覆盖到它。
   这是测试间的顺序耦合，已实测（见红灯 D）；若要 CI 单跑 `-Filter BuildRelease`，
   需先让 dev 树存在 `.lnk`（跑一次 E2E 或 Install）。
3. **E2E 自己会改 dev 树**：它会跑 `Install.ps1`（写 `dist\dev-install\data\*`、4 个 `.lnk`、`log\`）、
   跑 `Initialization.ps1`、跑一次 `Fixed.ps1 -Fix 1`（写 `<dev>\data\_backup\<stamp>-fixed\`）。
   这是有意的（计划 Step 3 要求「复用安装脚本本身」），但意味着 **E2E 不是只读测试**。
   `dist/` 已在 `.gitignore` 里，不会污染工作区。
4. **`Invoke-DshProcess` / `Get-DshFingerprint` / `Get-DshFileStamp` 是本文件内的私有函数**
   （dot-source 会导入共享作用域）。下游若要「跑原生进程拿退出码+输出」，照抄即可，
   **不要 dot-source 本测试文件**（会连 83 条断言一起执行）。
5. **真机 `%APPDATA%\DshLauncher` 在本机不存在**（E2E 跑完仍不存在）。所以
   Review Focus #3 那条断言在本机靠**哨兵文件**成立，而不是靠真实用户数据。
   为避免「指纹恒为空 → 没变 → 假绿」，额外加了两条**指纹探针**断言：新增一个文件指纹必须变、
   删掉后必须复原。本机实测 3 条全过。
6. **`Fixed -Fix 1` 依赖 `confighost\default-config.ps1`**，且它会重置 `$CONFIG_PORT` 为模板值。
   E2E 因此先故意把 `$CONFIG_PORT` 改成 3999 再跑 Fixed，断言「被模板值覆盖 + 留下 `.bak`」——
   这是完成标准 #10 后半句（「只有 Fixed 会整体覆盖，且先备份」）的机械证据。
7. **E2E 依赖 `DshConfigHost.exe --print-env`**（T9 加的输出）验证配置窗口也跟着搬。
   该命令是纯控制台路径，本机 177ms、退出码 0，不需要 GUI/WebView2。

#### 验证证据（实际跑过的命令与输出）

**红灯 A（真实、非测试写错）** —— 首次 `Run-Tests.ps1 -Filter E2E`：
```
  FAIL  dev 树的 launcher\ 必须含 LaunchDshLauncherDaemon.vbs（文件不存在：…\dist\dev-install\launcher\LaunchDshLauncherDaemon.vbs）
  FAIL  dev 初始化必须成功（Install.ps1 退出码 0） — 输出尾部: … 快捷方式目标不存在: …\launcher\LaunchDshLauncherDaemon.vbs（期望 [0]，实际 [1]）
  FAIL  安装必须生成 launcher\LaunchDshLauncherDaemon.lnk（文件不存在）
  FAIL  重复安装必须成功（幂等）（期望 [0]，实际 [1]）
   断言 68 条，失败 4 条
断言 68 条，失败 4 条   EXIT=1
```
4 条失败同一个根因（build 链没 staging VBS），**不是**断言写错。

**红灯 B（把旧 build.cmd 放回去，证明新断言不是形式主义）**：
`git show HEAD:src/confighost/build.cmd` 覆盖回工作区 + 删掉 `%PUB%` 的 6 个 dll 后：
- 旧 build.cmd → `EXIT=0`、`dev dll count=0`（**这就是静默假绿本身**）
- `Run-Tests.ps1 -Filter E2E` → **7 条失败**（6 个 dll + 「恰好 6 个 dll」），`断言 83 条，失败 7 条`，退出码 1

**红灯 C（完成标准 #10 的变异，暴露计划里「只比哈希」能假绿）**：
把 `_Common.ps1` 的 `if (Test-Path -LiteralPath $Layout.ConfigPs1) {` 改成 `if ($false) {`
（Install/Initialization 无条件重建配置）→ 用**只比哈希**的旧断言时 **`断言 71 条，失败 0 条`、退出码 0（假绿）**；
改成 `Get-DshFileStamp` 后同一条变异：
```
  FAIL  Install 不得修改已有的 DshLauncherDaemon_Config.ps1（…）（期望 [4CA8595…|2166|639322385711083071]，实际 [4CA8595…|2166|639322385732339906]）
  FAIL  Initialization 不得修改已有的 DshLauncherDaemon_Config.ps1（…）（期望 […711083071]，实际 […752087902]）
   断言 71 条，失败 2 条   EXIT=1
```
（哈希完全相同、只有 mtime 变了 —— 正是「原样重写」这种违约形态。）
变异后 `git diff --exit-code -- scripts/_Common.ps1` → 退出码 0（已恢复）。

**红灯 D（发行树 .lnk 污染，变异 = 旧组装器）**：
`git show HEAD:build/Build-Release.ps1` 覆盖回去 + dev 树里存在 E2E 建出的两个 `.lnk`：
```
  FAIL  发行树不得含安装期生成的 launcher\LaunchDshLauncher.lnk（§0.9）
  FAIL  发行树不得含安装期生成的 launcher\LaunchDshLauncherDaemon.lnk（§0.9）
  FAIL  发行树的 launcher\ 必须恰好是 exe + vbs（§0.9）（期望 [DshLauncher.exe,LaunchDshLauncherDaemon.vbs]，实际 [DshLauncher.exe,LaunchDshLauncher.lnk,LaunchDshLauncherDaemon.lnk,LaunchDshLauncherDaemon.vbs]）
   断言 71 条，失败 3 条   EXIT=1
```
修复后：`build exit=0`，`WARN launcher\LaunchDshLauncher.lnk: 安装时生成，源码树里没有，本次组装跳过`，
发行树 `launcher\` = `DshLauncher.exe` + `LaunchDshLauncherDaemon.vbs`，**`launcher: 复制 2 个文件`**。

**绿灯（E2E 单独）**：`Run-Tests.ps1 -Filter E2E`
```
── E2E.Tests.ps1
   断言 83 条，失败 0 条
断言 83 条，失败 0 条   EXIT=0
```

**绿灯（全量，连跑两次结果相同）**：
```
BuildRelease 71 / DaemonPaths 54 / E2E 83 / Framework 40 / Layout 30 / PathParity 345 / Scripts 76 / Toolchain 5
断言 704 条，失败 0 条   EXIT=0
```
= 基线 618 + E2E 83 + BuildRelease 新增 3，其余 6 个文件一条未减。第二次同命令仍 **704 / 0**。

**从零构建**：`Remove-Item dist\dev-install -Recurse -Force` 后直接跑 `-Filter E2E`
→ `断言 71 条，失败 0 条`（当时 E2E 还是 71 条），退出码 0 —— 证明 E2E 不依赖上一轮遗留产物
（计划 Step 2 明确要求的那条）。

**C# 回归**：`dotnet test src\launcher\tests\Tray.Tests.csproj` → `失败: 0，通过: 32，总计: 32`，退出码 0；
`dotnet test src\confighost\tests\ConfigHost.Tests.csproj` → `失败: 0，通过: 48，总计: 48`，退出码 0。

**node 回归**：`node --test src\tools\test-page-logic.mjs` → `tests 16 / pass 16 / fail 0`，退出码 0。

**真机 APPDATA**：E2E 跑前/跑后 `Test-Path $env:APPDATA\DshLauncher` 均 **False**（本机从未装过）。
哨兵文件已按计划在 finally 里删除；目录只在「本次测试自己创建且已空」时才删（用户原有的空目录不动）。

**编码 / 行尾**：`build\Build-Release.ps1` / `scripts\tests\BuildRelease.Tests.ps1` /
`scripts\tests\E2E.Tests.ps1` 均 **UTF-8 BOM + CRLF、bareLF=0**；
`src\confighost\build.cmd` / `src\launcher\build.cmd` 均 **纯 ASCII（highBytes=0）+ CRLF**。
过程中再次踩到 §0.20：`edit` 改完 `Build-Release.ps1` 后 BOM 被剥掉 → PS 5.1 报
`Missing closing '}'` + 中文乱码（实测 `build exit=1`）；重写 BOM 后 `Parser::ParseFile` → `PARSE OK`。

**`git status --short`（两个提交之后）** → 工作区干净（仅剩本 docs 记录待提交）。
`git log --oneline -3` → `853ff7b fix(build): stage autostart VBS and runtime dlls, keep install-time .lnk out of release`
/ `d42259f test: end-to-end coverage for dev tree, relocation and APPDATA isolation`
/ `24fce5a docs: pin T10 signatures, BOM-on-edit trap and B3 handoff notes`

#### 完成标准（10 项）逐条结论

| # | 标准 | 结论 | 证据 |
|---|---|---|---|
| 1 | `src/{launcher,confighost,daemon,tools}` 就位，根目录无散落 `.cmd` / `DshLauncherDaemon.ps1` | ✅ 成立 | 5 个目录全部存在；根目录 `DshLauncherDaemon.ps1` 不存在；根目录 `.cmd` 仅剩 `同步到发布版.cmd`（T2 记录明确「未动」，它指向 `scripts\Sync-Release.ps1`，路径仍正确）。**注**：T2 记录把它算作「有意保留」，不算散落。 |
| 2 | 三条构建链产出可运行文件，落在 `dist\dev-install\` 正确位置 | ✅ 成立（**修好后**） | E2E 逐个检查退出码 0 + 产物存在；`confighost` 还额外校验 6 个 dll + `--print-env` 退出码 0。**原状态不成立**：`launcher` 链不 staging VBS、`confighost` 链会静默丢 6 个 dll（红灯 B）。 |
| 3 | dev 树与发行布局同构；发行树不含 `data\`/`scripts\`/`autostart\` | ✅ 成立（**修好后**） | dev 树 = `{launcher,confighost,daemon,data,log}` + 2 个根 `.lnk`；发行树实测 `data/scripts/autostart` 三者全 False，`launcher\` 恰好 exe + vbs。**原状态不成立**：dev 树 `launcher\` 缺 VBS；发行树会混入安装期 `.lnk`（红灯 D）。 |
| 4 | 用户数据全在数据目录；发行版 `%APPDATA%\DshLauncher`，dev 树 `dist\dev-install\data\` | ✅ 成立 | dev 树 `data\` 里 `install.json` / `DshLauncherDaemon_Config.ps1` / `DshLauncher.json` / `defaults.json` 全在；发行树 `DshConfigHost.exe --print-env` → `dataDir=C:\Users\…\AppData\Roaming\DshLauncher`、`installRoot=<发行树>`。 |
| 5 | 整棵 dev 树复制到别处后，daemon / 托盘 / 配置窗口都能正确定位路径 | ✅ 成立 | E2E：`Copy-Item` 到临时目录后，daemon `-PrintPaths` 14 字段全对（`InstallRoot`/`DataDir`/`DaemonDir` 跟着走，且断言「不等于原 dev 根」防恒真）；托盘 JSON `daemonExe` 是相对路径；`DshConfigHost --print-env` 的 `installRoot`/`dataDir` 也指向新位置。 |
| 6 | dev 跑完真机 `%APPDATA%\DshLauncher` 逐字节不变 | ✅ 成立（**但本机是哨兵口径**） | 指纹在构建 + Install + 重复 Install + Initialization + Fixed 全流程前后相等；本机该目录不存在，靠哨兵 + 两条指纹探针避免空转。**局限**：未在「真实已安装」的机器上验证过。 |
| 7 | 组件缺失时降级而非报错 | ✅ 成立 | `Scripts.Tests.ps1` 76 条（含「没装 confighost / launcher 时不得判 FAIL、必须出 INFO」）；`ComponentPresenceTests` 3 条（T8，托盘侧 `CanOpenConfigHost`/`HasDaemon` 独立）。本轮未改动相关代码，回归全绿。 |
| 8 | 托盘启动时自愈 4 个 `.lnk` | ✅ 成立（**部分为间接证据**） | `ShortcutSelfHealTests` 5 条全绿（含 `MissingShortcuts_AreRecreatedWithCorrectTargets` 用 COM 读回 `TargetPath`、`MovedInstall_RepairsStaleTargets`）；E2E 断言 4 个 `.lnk` 都由安装建出。**未做**：本机已有一个真实托盘实例占用单实例互斥体，我启动的托盘按设计「另一实例已在运行 → exit 0」，**没有**在真实桌面会话里观察托盘图标出现后自愈 4 个 `.lnk`（会干扰用户正在运行的托盘）。 |
| 9 | PS 与 C# 路径解析逐字段一致 | ✅ 成立 | `PathParity.Tests.ps1` **345 条**全绿（14 字段 × 多组用例，F1–F6 + 尾斜杠 + 不存在盘符）。本轮未改路径实现。 |
| 10 | `Install`/`Initialization` **不修改** `DshLauncherDaemon_Config.ps1`；只有 `Fixed` 会整体覆盖且先备份 | ✅ 成立（**已用变异证明**） | 写点审计：`_Common.ps1:452` 是唯一「不存在时首次生成」；`Install.ps1`/`Initialization.ps1`/`Uninstall.ps1` **0 个**写点；`Fixed.ps1` 4 个（两处 `Backup-File` + 两处 `Write-FixedFile`）。E2E：重复 Install、跑 Initialization 后配置 stamp（哈希+大小+mtime）不变；`Fixed -Fix 1` 把改坏的 3999 覆盖回 3080 且 `_backup\<stamp>-fixed\*.bak` 存在。**计划原写法只比哈希会假绿**（红灯 C）。 |

**结论：10 条全部成立**，但其中 #2 / #3 是**本次修好之后**才成立（原状态有 3 个 silent-green 缺陷），
#6 / #8 的证据口径有上面注明的局限。

---

### A1–A11 记录（B3–B4）

_（B0–B2 已全部完成，B3 从这里开始）_

---

### A1 记录（Inno Setup 装进工作区）

状态：完成
提交：（见本次 commit）

#### 与主表一致的部分
- 安装在 `tools/innosetup/`，**不入 git**（`.gitignore` 已含 `tools/innosetup/` 与 `tools/downloads/`）
- `iscc.exe` 位于 `tools/innosetup/ISCC.exe` —— 与 `build/Check-Toolchain.ps1` 的查找路径一致
- 下载用 aria2 CLI（`download-aria2-cli` 技能的 `aria2cli.py`），带 `--sha256` 校验

#### 与主表不一致的部分（必须逐条列出）
- **版本从 6.7.3 改为 6.7.4**：6.7.3 已从官方下载页下架
  （`files.jrsoftware.org/is/6/innosetup-6.7.3.exe` 返回 404）。6.7.4 同为 6.x，
  本计划用到的指令（Uninstallable / CreateUninstallRegKey / PrivilegesRequired /
  Components + iscustom / CurUninstallStepChanged）在 6.x 内语义一致。
  **未选 7.1.1**：7.x 改了 32/64 位注册表视图与类型库注册规则，会让已核对的 [Registry] 行为变化。
- **下载源从 jrsoftware.org 改为 GitHub Releases**：
  https://github.com/jrsoftware/issrc/releases/download/is-6_7_4/innosetup-6.7.4.exe
  （`files.jrsoftware.org/is/6/` 只托管 `.issig`，不托管 exe）。

#### 主表未覆盖但下游可能需要知道的
1. **官方 SHA-256 与大小（6.7.4）**：
   - sha256 = a549929319f9120716677c685535ca4671e4b937b5fdc87e2585f32d8eb30e8c
   - size   = 10604576
   - 来源：`https://files.jrsoftware.org/is/6/innosetup-6.7.4.exe.issig` 的 `file-hash` / `file-size` 行
   - 三方验证全通过：复算哈希匹配、大小匹配、Authenticode `Valid`（`CN=Pyrsys B.V.`）
2. **`Languages\ChineseSimplified.isl` 不在安装包里**（A6 的硬前置）：
   Inno 只随附 29 种语言，**不含简体中文**。已从官方仓库补装：
   https://raw.githubusercontent.com/jrsoftware/issrc/main/Files/Languages/ChineseSimplified.isl
   （6.5.0+，UTF-8，`LanguageName=简体中文`，`LanguageID=$0804`，`LanguageCodePage=936`）。
   **换机器 / CI 时必须重新补这一步**，否则 `.iss` 的
   `MessagesFile: "compiler:Languages\ChineseSimplified.isl"` 会编译失败。
3. **`.iss` 关键语法已实测通过**（用 `iscc` 编出一个 2.1 MB 的 Setup.exe，exit 0）：
   - GUID 花括号转义写成 `AppId={{D5A7...}}`（`{{` = 字面 `{`，`}}` = 字面 `}`）
   - `[Languages]` + 中文 `.isl` 可正常加载
   - `[CustomMessages]` 的换行是 `%n`、占位符是 `%1`（写成 `\n` / `{1}` 会失败）
4. **安装后的目录占用**：`tools/innosetup` 32.6 MB，`tools/downloads` 10.1 MB（均被忽略）。

#### 验证证据（实际跑过的命令与输出）
- `aria2cli.py check` 两个 URL → jrsoftware 404、GitHub `ok:true`
- `aria2cli.py dl ... --sha256 a5499293...` → `completed`，`bytes=10604576`，exit 0
- `Get-FileHash` 复算 → 与官方一致；`Get-AuthenticodeSignature` → `Valid` / `CN=Pyrsys B.V.`
- 静默安装 `/SP- /VERYSILENT /SUPPRESSMSGBOXES /NORESTART /CURRENTUSER /DIR=...` → exit 0
- `ISCC.exe` → `Inno Setup 6 Command-Line Compiler`
- **编译冒烟**：含 GUID 转义 + 中文 [Languages] + [CustomMessages] %n/%1 的 .iss
  → `Successful compile (1.047 sec)`，产物 2096559 bytes，exit 0
- `build\Check-Toolchain.ps1` → 四项全 `OK`（dotnet / csc / ps2exe / **iscc**），exit 0
- `git check-ignore` → `tools/innosetup/` 与 `tools/downloads/` 均生效

---

### A2 记录（install.json 的唯一读写实现）

状态：完成
提交：`a644887` feat(scripts): single implementation for install.json read/write
　　　（本记录单独提交，与 T1–T9 / A1 记录同一约定）

#### 与主表一致的部分

三个函数在 `scripts/_Common.ps1`（新增 137 行，插在「路径推导」之后、「端口 / 配置读取」之前），
签名与计划 Task 2 的 Interfaces 块**逐字一致**：

```powershell
function Get-InstallJsonPath {
    param([Parameter(Mandatory=$true)][string] $DataDir)
}

function Read-InstallJson {
    param([Parameter(Mandatory=$true)][string] $DataDir)
}

function Write-InstallJson {
    param(
        [Parameter(Mandatory=$true)][string]   $DataDir,
        [Parameter(Mandatory=$true)][string]   $InstallRoot,
        [Parameter(Mandatory=$true)][string]   $Version,
        [string[]] $Components = @(),
        [string]   $InstalledAt = ''
    )
}
```

- `Get-InstallJsonPath` 返回 `<DataDir>\install.json`（用 `[System.IO.Path]::Combine`，§0.14）：一致
- `Read-InstallJson` 返回 `$null`（**从不抛异常**）的四种情形全部覆盖：文件不存在 / 空文件 /
  JSON 解析失败 / 顶层不是对象。`components` 一律 `@(...)` 成**数组**：一致
- `Write-InstallJson`：建数据目录、**UTF-8 无 BOM**（走已有的 `Write-Utf8NoBom`）、返回文件路径；
  `$InstalledAt` 为空时 `(Get-Date).ToString('o')`；字段顺序固定
  `installRoot, version, components, installedAt`：一致
- `-Components` 为空时按**入口文件是否存在**判定，且只按这张表（不读清单）：
  `launcher`→`<root>\launcher\DshLauncher.exe`（Leaf）、
  `confighost`→`<root>\confighost\DshConfigHost.exe`（Leaf）、
  `daemon`→`<root>\daemon\DshLauncherDaemon.exe`（Leaf）、
  `plugins`→`<root>\plugins\dsh-get-token-url`（**Container**）：一致
- `scripts/Install.ps1`：保留 `-Version` 参数与 `build\components.json` 回退（拿不到写
  `0.0.0-unknown` + WARN）；**写 install.json 仍在体检之前**；删掉了内联的
  `$installRecord` + `Write-Utf8NoBom` 那一整段（§0.21）；插件提示行保留（`plugins\dsh-get-token-url\`
  存在时打印 `dsh plugin add "<path>"`）：一致
- `scripts/tests/InstallJson.Tests.ps1`：新建，覆盖计划 Step 1 的全部 6 组断言
  （缺失→`$null` / 写读往返 4 项 / 坏 JSON→`$null` / 无 BOM / dev 数据目录不碰真机 APPDATA）：
  一致（**13 条断言**）

#### 与主表不一致的部分（必须逐条列出）

- **无主表级不一致。** 以下是 5 处对**计划正文**的偏离（不是对主表/Interfaces 块的偏离），需 lead 与下游知悉：

  1. **计划 Step 1 的测试示例用裸变量名（`$t` / `$data` / `$root` / `$path` / `$j` / `$bytes` /
     `$before` / `$after` / `$repo` / `$real` / `$devData`），与 §0.12「临时变量一律加 `__dsh` 前缀」冲突。**
     实现全部改成 `$__dsh` 前缀（断言文案与计划逐字相同）。这是必须的：`Run-Tests.ps1` 把所有
     `*.Tests.ps1` dot-source 进**同一个作用域**，`$t` / `$path` 这类通用名会覆盖其它测试文件与
     runner 的变量。

  2. **计划 Step 1 的测试**没有**守卫（§0.5 同类陷阱）**：直接调用未定义的
     `Read-InstallJson` 会抛 `CommandNotFoundException` 中止整个文件，红阶段只剩
     「异常中止」一条，看不到到底缺什么。实现加了 3 个函数名存在性守卫
     （`Get-Command` 收集缺失名 → `Assert-True` → `if (缺失) { return }`），红阶段因此报
     `FAIL _Common.ps1 必须提供 3 个函数，缺少：Get-InstallJsonPath, Read-InstallJson, Write-InstallJson`，
     **断言 2 条、失败 1 条、退出码 1**（真红）。建议把这条守卫补进计划正文。

  3. **`_Common.ps1` 开了 `Set-StrictMode -Version 2.0`，测试里读 `$__dshJ.components` 会抛。**
     与 `Scripts.Tests.ps1` 一样，测试 dot-source 后显式 `Set-StrictMode -Off`。
     不关的话，一旦某条 JSON 缺字段，`$__dshJ.components` 抛错会中止文件、后面的断言全丢（假绿）。
     实现里 `Read-InstallJson` 自身**不受 StrictMode 影响**：逐字段取值一律走
     `$obj.PSObject.Properties['name']`，缺字段给空串 / 空数组，不抛。

  4. **顶层「不是对象」的判定不能只靠 `ConvertFrom-Json` 的返回类型。**
     PS 5.1 会把顶层单元素数组 `[{"installRoot":"x"}]` 管道展开成那个元素本身，
     类型看起来仍是 `PSCustomObject`（实测）。实现先做**词法**检查：`$text.TrimStart()` 必须以
     `{` 开头，否则 `$null`。这样 `[]` / `null` / `"str"` / `[{...}]` 四种退化输入全部返回 `$null`
     （已逐条实测，见下方证据）。

  5. **`Install.ps1` 里 `Write-InstallJson` 的返回值被 `| Out-Null` 吞掉，打印用的组件列表改为
     `Read-InstallJson` 回读。** 原因：计划只要求「改成调用 `Write-InstallJson`」，但如果在这里
     再抄一遍组件判定来打印，就会**重新引入第二份判定**（正是 §0.21 要消灭的东西）。
     回读一次代价可忽略，且保证「打印的 == 文件里的」。计划 Step 4 没规定打印来源，
     按主表「只留这一份实现」的精神处理。

#### 主表未覆盖但下游可能需要知道的

1. **`Read-InstallJson` 的返回值是新建的 `[PSCustomObject]`，永远四个字段齐全**（缺失字段给
   空串 / 空数组），不是原始 JSON 对象。所以调用方可以无条件解引用
   `$j.installRoot` / `$j.components`（**但测试里仍需 `Set-StrictMode -Off`**，因为属性来自
   `PSObject` 而 StrictMode 2.0 对 PSCustomObject 的属性访问是宽松的 —— 实测只有访问**不存在**
   的成员才抛；返回值保证四个都在，所以生产代码在 StrictMode 下安全）。
2. **`components` 永远是数组**（`@($obj.components)`）：0 项 → 空数组（`.Count -eq 0`，
   不是 `$null`），1 项 → 1 元素数组。下游别写 `if ($j.components)` 判空（空数组在 PS 里是
   `$false`，但 `@()` 的 `.Count` 才可靠）。
3. **A3 `Migrate.ps1` 注意**：
   - 迁移后写记录请用 `Write-InstallJson -DataDir <目标数据目录> -InstallRoot <TargetRoot> -Version <v>`，
     **不要传 `-Components`**（迁移的目标树里二进制是 Inno 刚装的，入口文件判定才是真相）；
     若确实要指定，`-Components` 会**完全覆盖**探测结果（不做并集）。
   - `Read-InstallJson` 是判断「有没有既有安装」的唯一入口；**别自己 `Get-Content | ConvertFrom-Json`**
     （坏 JSON 会抛，而这里保证不抛）。
4. **A6 `.iss` 生成器 / `[Code]` 三态检测注意**：
   - 字段名固定 `installRoot` / `version` / `components` / `installedAt`，**按名字取，不依赖顺序**
     （虽然顺序也固定）。
   - 文件是 **UTF-8 无 BOM**，Inno 的 Pascal 侧读取请按无 BOM 处理；`components` 是 JSON 数组。
   - 三态检测只该看 `installRoot`（或文件存在性），**不要**用它判断组件是否可用 ——
     组件可用性按入口文件 `File.Exists` 判定（R3）。
5. **`Write-InstallJson` 会建数据目录**（`New-Item -ItemType Directory -Force`），所以调用方不必先建。
   它**不**校验 `-InstallRoot` 是否存在（允许"先写记录再落盘"的顺序，Inno 的 `[Files]` 之后才 `[Run]`）。
6. **`Install.ps1` 的 `-DataDir` 语义未变**（§0.22）：A6 的 `[Run]` **不要传 `-DataDir`**，
   否则发行安装会写进安装根而不是 `%APPDATA%`。本任务没有改这条路径。
7. **新增测试文件 `InstallJson.Tests.ps1` 的断言数 = 13**，全量 PS 基线从 **704 → 717**。
   文件排序在 `Framework.Tests.ps1` 与 `Layout.Tests.ps1` 之间，**不依赖**其它测试文件的副作用
   （自建临时树、`finally` 清理），可单独 `-Filter InstallJson` 跑。

#### 验证证据（实际跑过的命令与输出）

- **红灯（真实，不是异常中止）**：实现前
  `powershell -NoProfile -ExecutionPolicy Bypass -File scripts\tests\Run-Tests.ps1 -Filter InstallJson`
  ```
  ── InstallJson.Tests.ps1
    FAIL  _Common.ps1 必须提供 3 个函数，缺少：Get-InstallJsonPath, Read-InstallJson, Write-InstallJson
     断言 2 条，失败 1 条
  断言 2 条，失败 1 条
  ```
  **退出码 1**
- **绿灯（实现后，同一条命令）**：
  ```
  ── InstallJson.Tests.ps1
     断言 13 条，失败 0 条
  断言 13 条，失败 0 条
  ```
  **退出码 0**
- **全量 PS 套件** `powershell -NoProfile -ExecutionPolicy Bypass -File scripts\tests\Run-Tests.ps1`：
  ```
  BuildRelease 71 / DaemonPaths 54 / E2E 83 / Framework 40 / InstallJson 13
  / Layout 30 / PathParity 345 / Scripts 76 / Toolchain 5
  断言 717 条，失败 0 条
  ```
  **退出码 0**（基线 704 + 本任务 13 = 717，逐文件与 §1.0 完全一致，无回归）
- **其它三套**：
  - `dotnet test src\launcher\tests\Tray.Tests.csproj` → `已通过! - 失败: 0，通过: 32，总计: 32`，退出码 0
  - `dotnet test src\confighost\tests\ConfigHost.Tests.csproj` → `已通过! - 失败: 0，通过: 48，总计: 48`，退出码 0
  - `node --test src\tools\test-page-logic.mjs` → `tests 16 / pass 16 / fail 0`，退出码 0
- **BOM / 行尾**（三个被改动的 `.ps1`，`[System.IO.File]::ReadAllBytes($p)[0..2]`）：
  ```
  scripts\_Common.ps1                 BOM=239 187 191  CRLF=1323  bareLF=0
  scripts\Install.ps1                 BOM=239 187 191  CRLF=156   bareLF=0
  scripts\tests\InstallJson.Tests.ps1 BOM=239 187 191  CRLF=82    bareLF=0
  ```
- **dot-source / 解析**（§0.8）：
  - `powershell -NoProfile -Command ". '.\scripts\_Common.ps1'"` → **退出码 0**，
    且 `(Get-Command Write-InstallJson).Name` 等三行均输出函数名
  - `powershell -NoProfile -Command ". '.\scripts\tests\InstallJson.Tests.ps1'"` → 退出码 0
  - `Install.ps1` 不能 dot-source（会真的执行安装），改用 PS 5.1 的
    `[System.Management.Automation.Language.Parser]::ParseFile(...)` → `Install.ps1 parse OK errors=0`，退出码 0
- **`Read-InstallJson` 的退化输入（逐条实测，全部 `$null` 且不抛）**：
  `missing file` / `empty file` / `[]` / `null` / `"str"` / `[{"installRoot":"x"}]` → **6/6 为 True**；
  `{"installRoot":"x"}`（只有 1 个字段）→ 返回对象，`components` 是数组且 `.Count=0`，`installRoot=x`
- **`Write-InstallJson` 的组件判定**：
  - 四个入口都在 → `components` 4 项，含 `launcher` 与 `plugins`
  - 只有 `launcher\DshLauncher.exe` → 1 项且**仍是数组**（`-is [array]` = True）
  - 空根目录 → 0 项（空数组，非 `$null`）
  - 显式 `-Components @('plugins') -InstalledAt 'FIXED-STAMP'` → 完全覆盖探测结果，
    `installedAt` 逐字保留
- **端到端（合成树）**：`dist\dev-install` 用 `robocopy /E` 复制到 `%TEMP%\dsh-a2-e2e2-*\app`，
  然后
  `powershell -NoProfile -ExecutionPolicy Bypass -File scripts\Install.ps1 -Root <temp>\app -DataDir <temp>\data -StartupDir <temp>\startup -Version 9.9.9`
  → **退出码 0**，日志 `[安装记录] install.json ............... version=9.9.9, components=launcher, confighost, daemon`，
  体检 21 项全 `ok`。产物 `<temp>\data\install.json`：
  ```
  bytes=356  first3=123,13,10  hasBOM=False
  {
      "installRoot":  "C:\\Users\\...\\Temp\\dsh-a2-e2e2-...\\app",
      "version":  "9.9.9",
      "components":  [ "launcher", "confighost", "daemon" ],
      "installedAt":  "2026-12-07T21:53:54.1625981+08:00"
  }
  fields=4  order=installRoot,version,components,installedAt
  ```
  跑完 `Remove-Item -Recurse` → `cleaned=True`；**真机 `%APPDATA%\DshLauncher` 未变**
  （mtime 仍是 19:34/19:35，且**没有** `install.json` —— 该目录的 3 个文件都是本任务之前就有的）
- **插件分支端到端**：在合成树里建 `plugins\dsh-get-token-url\` 后重跑 →
  `components` 变成 **4 项**（多出 `plugins`），且打印
  `dsh plugin add "<temp>\app\plugins\dsh-get-token-url"`；退出码 0，已清理
- `git log --oneline -3` / `git status --short` → 见下方「提交」

#### 提交

- 实现提交：`a644887` feat(scripts): single implementation for install.json read/write
  （3 files changed, 228 insertions(+), 16 deletions(-)）
- 本记录提交：紧随其后的 `docs: record A2 single install.json implementation`


### A3 记录（scripts/Migrate.ps1 —— 旧布局迁移）

状态：完成
提交：`5d66b45` feat(scripts): migrate legacy layout without losing user config

#### 与主表一致的部分
- 命令行契约：`powershell -File scripts\Migrate.ps1 -Root <旧根> [-TargetRoot <新根>] [-DataDir <数据目录>] [-BackupRoot <备份目录>] [-Version <版本>] [-DryRun]`
- 退出码：`0` = 迁移完成**或**"没检测到旧布局，什么都没做"；`1` = 失败（旧目录原封不动）；`2` = 参数错误
- 复用 B2 的 `Merge-ConfigFromOld` / `Write-JsonConfig` / `Get-Layout` / `Resolve-Port` / `Write-InstallJson`，
  **没有重写任何一份实现**
- `Get-TemplatePath` 实际签名是 `-Layout`（不是计划正文写的 `-Root`）——计划正文有误，已按实际签名实现

#### 与主表不一致的部分（必须逐条列出）
- **新增 `-SkipProcessCheck` 开关（仅测试用）**：本机真的有一个托盘 + daemon 在运行，
  进程检查会正确地拦截迁移，测试就跑不了。该开关只跳过检查，生产路径永远做检查。
  `Migrate.Tests.ps1` 第 6 段**用真实的 `DshConfigHost` 进程**验证拦截仍然生效（不是 mock）。
- **二进制搬移规则比计划更严**：计划测试写的是"托盘必须搬到 launcher\"，但审查修正 #1 要求
  **不覆盖 Inno 刚装好的新版本**。两者在"新根为空"时一致，在"新根已有新版本"时冲突。
  实现取审查修正：**目标已存在 -> 保留新版本（记 "保留已存在的新版本"）；目标不存在 -> 搬过去**。
  两种情况都有独立测试。

#### 主表未覆盖但下游（A4 uninstall.exe / A6 .iss）需要知道的
1. `Get-Layout` 在 **PS 侧叫 `TrayDir`，C# 侧叫 `LauncherDir`**（§1.2 / §1.5 的命名差异）。
   写脚本时用 `$Layout.TrayDir`，写 C# 时用 `Paths.LauncherDir`。本次就踩了这个坑
   （`The property 'LauncherDir' cannot be found on this object`）。
2. **回滚机制已实测有效**：迁移中途出错时自动从备份恢复旧目录，退出 1。
3. `install.json` 里 `installRoot` 是 **JSON 转义后**的路径（反斜杠变两个）。
   比对时要**字面** `.Replace('\','\\')`，用正则 `-replace` 会多转一层。

#### 验证证据（实际跑过的命令与输出）
- `Run-Tests.ps1 -Filter Migrate` → **35 条断言，0 失败**，exit 0
- 全量 `Run-Tests.ps1` → **752 条断言，0 失败**（717 基线 + 35）
- Tray 32 / ConfigHost 48 / node 16 → 全绿
- `Migrate.ps1` 与 `Migrate.Tests.ps1` → BOM `239 187 191`、语法 0 错误
- `-Root` 不存在 → exit **2**
- 已是新布局 → exit **0**，不建备份目录
- `-DryRun` → exit **0**，旧目录/数据目录/备份目录均未被创建
- **真实进程拦截**：启动一个名为 `DshConfigHost.exe` 的进程后迁移 → exit **1**，
  旧目录 `DshLauncher\` 原封不动
- **不覆盖新版本**：在新根预置内容为 `NEW-VERSION` 的 exe → 迁移后仍是 `NEW-VERSION`
- 旧配置的 `9999` / `D:\my\node.exe` / `C:\Users\me\.dsh` 全部存活；无 `__DETECT_*__` 残留
- 托盘 JSON 的 `openMode: app` / `edgeAppId` / `webPort: 3081` 全部保留，
  `daemonExe` 改写为 `daemon\DshLauncherDaemon.exe`


### A4 记录（uninstall.exe 载体）

状态：完成
提交：`a4dc0a1` feat(installer): add uninstall.exe carrier that runs the PS uninstaller

#### 与主表一致的部分
- 命令行契约：
  - `uninstall.exe`（无参数）-> 完整卸载流程
  - `uninstall.exe --self-test` -> 只准备并打印 4 行 `KEY=VALUE`，**不删任何东西**，退出 0
  - `uninstall.exe --install-root <p> --parent-pid <pid>` -> 内部重启模式，不面向用户
  - 其它参数 -> 打印用法，退出 `2`
  - 正常卸载 -> **透传** `Uninstall.ps1` 的退出码
- 两段式流程：第 1 段把自己拷到临时目录、拉起副本、立刻退出 0；第 2 段等父进程退出、
  释放 ps1、跑 powershell、透传退出码、安排延迟删除临时目录。
- 释放内嵌资源时**复制原始字节**，与源文件逐字节一致（已用 SHA-256 验证）。
- powershell 用 `UseShellExecute = false` 且**不重定向输出**（三段式问答要看得见）。
- 产物落在 `dist\release\uninstall.exe`（33.5 MB 自包含单文件），`.iss` 的 `[Files]` 可引用。

#### 与主表不一致的部分（必须逐条列出）
- **新增 `--temp-dir` 参数**（内部用 + 测试用）：第 1 段与第 2 段必须用**同一个**临时目录，
  靠它传递；测试也需要指定一个本机可写的位置。
- **临时目录改为多候选 + 探针验证**，不再固定用 `%TEMP%\DshLauncherUninstall`：
  候选顺序 = ① 安装根的**父目录** ② `%TEMP%` ③ `%LOCALAPPDATA%` ④ `%TEMP%`/`%TMP%`
  ⑤ `%USERPROFILE%\AppData\Local` ⑥ `%SystemRoot%\Temp`；
  每个候选都要**写探针文件**确认可写（`CreateDirectory` 可能"成功"但不可写）。
  理由见下"主表未覆盖"第 1、2 条。
- **`GetFolderPath` 一律不用**：`SpecialFolder.LocalApplicationData` / `SpecialFolder.System`
  在**单文件发布**下实测会返回**空串**，导致 `Path.Combine("", name)` 得到**相对路径**
  ——相对路径的临时目录会建在当前工作目录里，卸载时清不掉。
  改用环境变量（`LOCALAPPDATA` / `TEMP` / `TMP` / `USERPROFILE` / `SystemRoot`）拼。

#### 主表未覆盖但下游（A5 / A6）需要知道的
1. **.NET 8 的 `Directory.CreateDirectory` 在本机会抛 UnauthorizedAccessException**：
   它会沿路径向上遍历并访问祖先目录的属性，而 `%LOCALAPPDATA%` 所在的 `AppData`
   目录 ACL 禁止枚举（实测 `%LOCALAPPDATA%\Temp\...`、`%USERPROFILE%\Documents\...`
   、`%SystemRoot%\Temp\...` 全部失败，PowerShell 的 `New-Item` 却正常）。
   **载体必须有多候选回退**，不能只认 `%TEMP%`。
2. **临时目录不能落在安装根里面**：卸载要删整个安装根，而载体自己就在临时目录里。
   所以放在**安装根的父目录**（`TempDirBesideInstallRoot`）。
3. `Check-Toolchain.ps1` 新增第 5 项 **`integrity`**：报告仓库目录的完整性级别。
   Low 标签会让 .NET 的 `Directory.Exists` 在 `%TEMP%` 下失败，
   表现为 PathParity **28 条假失败**（同一份 dll，`xxx.exe` 与 `dotnet xxx.dll` 结果不同）。
   修复：`icacls "<repo>" /setintegritylevel "(OI)(CI)Medium" /T /C`（**必须带 /T** ——
   不带的话已有子目录还是 Low，新建子目录也会继承 Low）。
4. **测试里 `&` 调用退出码非零的 exe 会抛 NativeCommandError**，
   在 `Run-Tests.ps1` 的 `ErrorActionPreference=Stop` 下会中断整个测试文件。
   测"退出码非零"的场景要用 `cmd /c`。
5. **测载体时临时目录要放在仓库内**（`dist\tmp\...`），不能用 `%TEMP%` ——
   见第 1 条。

#### 验证证据（实际跑过的命令与输出）
- `dotnet publish` -> exit 0；`dist\release\uninstall.exe` = 35115271 bytes
- `--self-test` -> 打印 4 行，exit 0，路径全是**绝对路径**：
  ```
  TEMP=F:\...\dist\DshLauncherUninstall
  UNINSTALL_PS1=F:\...\dist\DshLauncherUninstall\Uninstall.ps1
  COMMON_PS1=F:\...\dist\DshLauncherUninstall\_Common.ps1
  COMMAND="C:\WINDOWS\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -ExecutionPolicy Bypass -File ... -Root ...
  ```
- **逐字节一致**：释放出的 `Uninstall.ps1` / `_Common.ps1` 与 `scripts\` 里的源文件
  SHA-256 完全相同；前 3 字节 `239 187 191`，**无双 BOM**
- 未知参数 -> exit **2** 且打印 `usage:`
- `--temp-dir` 缺参数 -> exit **2**
- `Run-Tests.ps1 -Filter UninstallCarrier` -> **26 条断言，0 失败**
- 全量 `Run-Tests.ps1` -> **778 条断言，0 失败**
- Tray 32 / ConfigHost 48 / node 16 -> 全绿


### A5 记录（卸载时清掉「程序和功能」条目）

状态：完成
提交：`9b7a816` feat(uninstall): remove the Add/Remove Programs entry for our install root
　　　`71bdeb7` build: rebuild carrier and add a staleness check for it

#### 与主表一致的部分
- `Uninstall.ps1` 新增参数 `[string] $LegacyProtocolRegKey = 'HKCU:\Software\Classes\dshlauncher'`
  —— 只为让测试指向一个假键，默认行为不变。
- 第 [1] 段新增：**删除所有 `UninstallString` 里含本次安装根的 ARP 条目**
  （`HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*`）。
- 匹配用 `IndexOf($root, [StringComparison]::OrdinalIgnoreCase) -ge 0`，
  **不是 `-like`** —— 路径里的 `[` `]` 在 `-like` 里是通配符；PS 5.1 也没有
  `String.Contains(string, StringComparison)` 这个重载。
- 条目在提问前**列出来**（`Describe-Targets` 之后单独一段），用户答「否」时不删。

#### 与主表不一致的部分
- 无。

#### 主表未覆盖但下游（A6/A7）需要知道的
1. **改了 `scripts\Uninstall.ps1` 或 `_Common.ps1` 就必须重编 `uninstall.exe`**：
   载体把这两个脚本**内嵌**进二进制。不重编的话装出来的卸载器跑的还是旧逻辑，
   而且**没有任何报错**。本项目今天已经踩了两次。
   `build\Check-Toolchain.ps1` 现在会检查（比较产物 mtime 与两个脚本的 mtime），
   过期时报 `MISSING: uninstall.exe — 产物比内嵌脚本旧`。
2. **`Uninstall.ps1` 有"像不像安装根"的安全闸**：判据是
   `<root>\daemon\DshLauncherDaemon.exe`、`<root>\launcher\DshLauncher.exe`、
   `<root>\uninstall.exe` 三者之一存在。**测试树必须造出其中至少一个**，
   否则卸载脚本直接 exit 2（本次测试第一版就栽在这里）。
3. ARP 条目按 `UninstallString` 里**是否含本次安装根**匹配，所以：
   - 同一个 AppId 重装到不同目录时，旧目录的条目不会被新卸载器误删（各自的根不同）；
   - 指向别处的条目不受影响（已单独测）。

#### 验证证据（实际跑过的命令与输出）
- `Run-Tests.ps1 -Filter UninstallReg` → **9 条断言，0 失败**，exit 0
- 全量 `Run-Tests.ps1` → **787 条断言，0 失败**
- 场景覆盖：
  - 第 [1] 段答「是」→ ARP 条目被删、遗留协议键（测试那个）被删、**真机遗留键不受影响**
  - 第 [1] 段答「否」→ ARP 条目留下
  - 第 [3] 段答「否」→ 用户数据文件数不变
  - 不指向本安装根的 ARP 条目 → **不被删**
- `Check-Toolchain.ps1` 新检查实测：把 `_Common.ps1` 的 mtime 推后 5 分钟 →
  报 `MISSING: uninstall.exe`，exit 1；恢复后 → `OK`，exit 0


### A6 记录（.iss 生成器 + [Code] 三态检测）

状态：完成
提交：`b8ca066` build: generate the Inno script from the component manifest

#### 与主表一致的部分
- `build/Build-Release.ps1` 新增 `-EmitIssOnly` 与 `-CheckIss`，与已有 `-Out` / `-Version` / `-SkipPlugins` 并存
- `build/installer/DshLauncher.iss` 是**生成物**，已提交进仓库
- 段落顺序：`[Setup] [Languages] [Types] [Components] [Tasks] [Files] [Icons] [Registry] [CustomMessages] [Code]`
- `.iss` 是 `components.json` + 两个手写片段的**纯函数**：无本机路径、无 payload 大小
- `-CheckIss` 逐字节比较（先统一 CRLF），一致打印 `ISS OK`，不一致打印第一处差异的行号与两侧内容

#### 与主表不一致的部分（必须逐条列出）
1. **初始化改由 `[Code]` 执行，`[Run]` 段为空**。计划给了二选一，本实现选了更可靠的那条：
   `RunInitialization` 用 `Exec()` 跑 `Install.ps1` / `Migrate.ps1` 并**检查退出码**，
   非 0 时 `Abort`。`[Run]` 会吞掉被调程序的退出码，初始化失败会被报告成安装成功。
2. **`-SkipPlugins` 时也从生成的 `.iss` 里去掉 plugins 组件**（计划没写这条）。
   否则发行树里确实没有 `plugins\`，而 `[Files]` 还引用它，iscc 会因匹配不到文件失败。

#### 主表未覆盖但下游（A7 起）需要知道的 —— **六条 Inno/Pascal Script 硬规则**
1. **`[Code]` 段里 `;` 不是注释**。Pascal Script 用 `//` 或 `{ }`。
   `;` 开头的行会被当代码解析，报 `Column 1: 'BEGIN' expected`。
2. **`{ }` 注释不能含裸花括号**。`{app}`、JSON 示例里的 `{` 都会**提前闭合注释**，
   后面报出无关的语法错误。注释里要么写 `//`，要么把花括号去掉。
3. **行首的 `[` 会被当段落标签**。Pascal 的数组字面量 `[a, b]` 不能以行首 `[` 开头，
   否则报 `Invalid section tag`。把它留在同一行。
4. **Pascal Script 没有 `forward`**。被调用的函数必须**定义在调用者之前**。
5. **Inno 6 是 Unicode 版，三处原型变了**：
   - `LoadStringFromFile(path, var S: AnsiString)` —— 传 `String` 报 Type mismatch
   - `StringChangeEx(var S, ...)` —— **原地修改**、返回 Boolean，不能写 `Result := StringChangeEx(...)`
   - 环境变量函数是 **`GetEnv`**，不是 `GetEnvironmentVariable`（那是 Win32/.NET 的名字）
6. **`{sys}\powershell.exe` 不存在**。powershell 在 `{sys}\WindowsPowerShell\v1.0\powershell.exe`。
   写错时 `Exec` 返回 False 且 `rc=2`，看起来像"执行失败"而实际是"路径不存在"。

#### 验证证据
- `-EmitIssOnly` → exit 0，生成 `build/installer/DshLauncher.iss`
- `-CheckIss` → `ISS OK`，exit 0；手工把 `PrivilegesRequired=lowest` 改成 `admin` 后
  → 打印「第一处差异在第 22 行」并 exit 1
- `Run-Tests.ps1 -Filter InnoScript` → **33 条断言，0 失败**
- 完整构建（组装 + 生成 + iscc）→ exit 0，`dist/installer/Install.exe` = **84.9 MB**

---

### A7 记录（端到端 —— 编译 Install.exe 并做静默安装冒烟）

状态：完成
提交：`e73befd` test: end-to-end coverage for the installer; fix what it exposed

#### 与主表一致的部分
- `scripts/tests/Installer.Tests.ps1` 驱动**真实的** `Install.exe` 做静默安装，
  APPDATA / LOCALAPPDATA 都重定向到临时目录，真机一个字节不碰
- 三条核心断言全部成立：
  1. 只勾 `launcher,daemon` 时**只落盘这两个**，`install.json` 的 `components` 与之一致
  2. 安装根有 `Install.exe` + `uninstall.exe`，**没有** `scripts\`、**没有** `data\`
  3. 从别处再启动 → 日志出现 `DSHSTATE=REPAIR DSHROOT=<安装根>`

#### 与主表不一致的部分（必须逐条列出）
**这条测试暴露了 5 个真实缺陷，全部已修：**
1. **`{sys}\powershell.exe` 路径不存在** → `Exec` 返回 False、初始化从不执行。见 A6 第 6 条。
2. **`MsgBox` 在 `/VERYSILENT` 下仍会弹出** → 无人值守安装**永久挂死**在无人能点的对话框上
   （实测挂了 20 分钟）。现在静默模式只写日志不弹框。
3. **配置模板只住在 confighost 组件里** → 不勾 confighost 就没有模板，
   `Install.ps1` 生成不出配置、以退出码 1 结束。
   现在模板**也内嵌进安装包**（与三个 ps1 一样装到 `{tmp}`），
   `Get-TemplatePath` 按「安装根 → 脚本所在目录」的顺序找。
4. **`[Environment]::GetFolderPath(Startup)` 会返回空串**（受限进程 / 单文件宿主）
   → `Sync-StartupShortcuts` 里 `Join-Path` 抛异常，整个安装失败。
   现在回退到 `%APPDATA%\Microsoft\Windows\Start Menu\Programs\Startup`，都拿不到就跳过。
5. **`ReadInstallRootFromJson` 把 JSON 开头的 `{` 留在解析结果里**
   → 结果是 `"{C:\test\app"`，`DirExists` 失败 → 从别处启动时误判成 `FRESH`。
   现在把结果裁到盘符为止（`while Result[2] <> ':' ... Delete(Result, 1, 1)`）。

另有一处**判定降级**：`配置含未替换占位符` 从 `FAIL` 改成 `WARN`。
没装 dsh CLI 的机器上 `__DETECT_DSH_CLI__` 本来就会留着，
为此让整个安装以退出码 1 结束是错的 —— 托盘和守护进程都能正常装。

#### 主表未覆盖但下游（A8–A11 收尾）需要知道的
1. **`Install.exe` 的完整构建链**：`build\Build-Release.ps1`（不带开关）会
   组装发行树 → 生成 `.iss` → 调 `iscc` → 产出 `dist\installer\Install.exe`（84.9 MB）。
   改任何 `scripts\*.ps1` 后都要重跑它，否则装出来的还是旧逻辑
   （`Check-Toolchain.ps1` 会检查 `uninstall.exe` 是否过期）。
2. **`build\installer\DshLauncher.iss` 是生成物，必须提交**：
   `-CheckIss` 会拿它做逐字节比较，不提交就红。
3. **`[Files]` 现在内嵌四个文件**：`Install.ps1` / `_Common.ps1` / `Migrate.ps1` /
   `default-config.ps1`，全部装到 `{tmp}` 且 `deleteafterinstall`。
4. **安装器在静默模式下不弹任何框**（`WizardSilent` 判断）。
   交互模式下失败才弹 `MsgBox` 并 `Abort`。

#### 验证证据（实际跑过的命令与输出）
- `Run-Tests.ps1 -Filter Installer` → **21 条断言，0 失败**
- 全量 `Run-Tests.ps1` → **841 条断言，0 失败**
- Tray 32 / ConfigHost 48 / node 16 → 全绿
- 手工静默安装（重定向 APPDATA）实测日志：
  ```
  DSHSTATE=FRESH
  DSHINSTALLERCOPY=OK <app>\Install.exe
  DSHRUNRESULT=0
  ```
- 第二次从别处启动：
  ```
  DSHSTATE=REPAIR DSHROOT=C:\...\app
  DSHRUNRESULT=0
  ```
- 数据目录产物齐全：`install.json` / `DshLauncherDaemon_Config.ps1` /
  `DshLauncher.json` / `defaults.json`
- 安装根无 `scripts\` / `data\` / `confighost`（后者没勾）

---

## §3 B0–B2 完结状态（2026-12-07）

**11 个任务全部完成，704 + 32 + 48 + 16 断言全绿。**

| 任务 | 提交 | 关键产出 |
|---|---|---|
| T1 | `fb860e0` | `build/Check-Toolchain.ps1` |
| T2 | `95e4608` | 49 文件归位 `src/{launcher,confighost,daemon,tools}` |
| T3 | `65f5ddb` | `build/components.json` + `Build-Release.ps1` |
| T4 | `af9c8c8` | `TestFramework` 11 函数 + `Run-Tests.ps1` |
| T5 | `9a89524` | daemon `Resolve-DaemonPaths`（14 字段）+ `docs/path-rules.md` |
| T6 | `d193dc2` | `src/shared/PathResolver.cs` + `pathprobe` |
| T7 | `d2538ed` | `PathParity.Tests.ps1`（345 断言，零分歧） |
| T8 | `109e35b` | 托盘 `Paths` + `ShortcutSelfHeal` + R3 降级 |
| T9 | `f8c0333` | `AppEnv` 全量改指新布局 |
| T10 | `4655dca` | `Get-DataDir` / `Get-Layout`(22 字段) / `Merge-ConfigFromOld` |
| T11 | `d42259f` | `E2E.Tests.ps1`（83 断言） |

**lead 在核验中额外发现并修复的 5 处（均已提交）：**

| 问题 | 提交 | 影响 |
|---|---|---|
| `Join-Path` 在不存在盘符返回空，与 C# 分叉 | `9ef88f1` | 跨语言路径不一致 |
| T5 计划的 Interfaces 只列 10 字段（应 14） | `ae633db` | 后续子代理会漏 4 个字段 |
| `--selftest` 在无配置时崩溃（`KeyNotFoundException`） | `6b2dc0c` | 全新机器上自检直接崩 |
| `Fixed` / `Initialization` 缺 `-DataDir` → 改错配置文件且 exit 0 | `5f1a77c` | 完成标准 #10 静默失效 |

**B3 开工前的已知口径局限（子代理如实报告，未掩饰）：**
1. **#6「dev 跑完不碰真机 APPDATA」**：本机 `%APPDATA%\DshLauncher` 从未存在，靠哨兵文件 + 指纹探针成立，**未在真实已安装机器上验证**。
2. **#8「托盘自愈 4 个 .lnk」**：本机有一个真实托盘实例占用单实例互斥体，启动的托盘按设计 exit 0，**未在真实桌面会话观察自愈**。间接证据：`ShortcutSelfHealTests` 5 条 + E2E 的 4 个 `.lnk` 断言。
3. **测试顺序耦合**：`BuildRelease.Tests` 新增的 3 条断言只有在 dev 树存在 `launcher\*.lnk` 时才红，而 `.lnk` 由 E2E 创建。**CI 单跑 `-Filter BuildRelease` 需先跑一次 E2E。**

**B3 需要接手的两件事：**
- A2 要把 `Install.ps1` 里**内联**的 `install.json` 写入抽成 `Write-InstallJson`（§0.21）。
- A6 的 `[Run]` 调 `Install.ps1` 时**不要传 `-DataDir`**（§0.22），否则发行安装会写进安装根。
---

## §4 C1–C7 记录（优雅退出，2026-12-08）

计划：`docs/superpowers/plans/2026-12-08-graceful-exit.md`
基线：`scripts\tests\Run-Tests.ps1` = **841 / 0**（提交 `fd86ece` 修掉 Migrate 的假绿之后）

### C1 记录（事件名派生：C# + PS 双实现 + parity）

**提交**：`76f2c7d`（C1）

**为什么需要**：托盘是 `csc.exe` 编的 WinExe，守护进程是 PS2EXE 编的无控制台 exe，两者都没有输入通道，外部只能 `Kill`。`Kill` 让进程来不及写完日志，调用方也无法区分「正常退出」和「被杀」。

**机制**：命名 `EventWaitHandle`（`Local\` 前缀，per-session）。请求方 `OpenExisting` + `Set()`，接收方 `WaitOne`。

**契约（三处实现必须逐字节一致）**：

| 位置 | 函数 |
|---|---|
| `scripts/_Common.ps1` | `Get-ExitEventName -InstallRoot <string> -Component <'Tray'\|'Daemon'> -> [string]` |
| `src/shared/ExitSignalName.cs` | `LauncherPaths.ExitSignalName.For(string installRoot, string component) -> string` |
| `src/daemon/DshLauncherDaemon.ps1` | `Get-DaemonExitEventName -InstallRoot <string> -> [string]`（C4 加，内联一份） |

**算法**（逐字）：

```
s      = installRoot.TrimEnd('\').ToLowerInvariant()
digest = SHA256(UTF8(s))
suffix = digest[0..7] 各字节转两位小写十六进制，拼接     // 16 字符
result = "Local\DshLauncher." + component + ".Exit." + suffix
```

**样例**（实测，两侧一致）：

| 输入 | 结果 |
|---|---|
| `F:\Programs\DshLauncher` / `Tray` | `Local\DshLauncher.Tray.Exit.4aa0add73baa11bc` |
| `F:\Programs\DshLauncher\` / `Tray` | 同上（尾部 `\` 被规范化掉） |
| `f:\programs\dshlauncher` / `Tray` | 同上（大小写被规范化掉） |
| `F:\Programs\Other` / `Tray` | `Local\DshLauncher.Tray.Exit.9733cb89d0fbefa7` |
| `F:\Programs\DshLauncher` / `Daemon` | `Local\DshLauncher.Daemon.Exit.4aa0add73baa11bc` |

**踩过的坑**：

1. **不能用 `GetHashCode()`**：.NET 对字符串哈希做了随机化（`UseRandomizedStringHashAlgorithm`），同一字符串在两个进程里哈希不同。必须用 SHA256。
2. **`Local\` 而不是 `Global\`**：事件是 per-session 的。托盘、守护进程、卸载器都是同一登录会话里的 per-user 进程，前提成立；用 `Global\` 会让另一个登录会话里的同名安装互相干扰。
3. **FNV-1a 在 PS 5.1 里会溢出**：`[uint64]($h * $prime)` 抛 `Arithmetic operation resulted in an overflow`，因为 PS 先按 `double` 算再转 `uint64`。改用 SHA256 顺便绕开这个坑。

**`<Compile Include>` 的三处位置**（都紧跟已有的 `PathResolver.cs` 那一行）：

| 项目 | 行 |
|---|---|
| `src/launcher/tests/Tray.Tests.csproj` | `<Compile Include="..\..\shared\ExitSignalName.cs" Link="ExitSignalName.cs" />` |
| `src/confighost/tests/ConfigHost.Tests.csproj` | 同上 |
| `src/tools/pathprobe/pathprobe.csproj` | 同上 |

**为什么单独一个文件而不是塞进 `PathResolver.cs`**：`PathResolver.cs` 被 `ResolvedPaths_HasExactlyTheFourteenFieldsInOrder` 用反射逐字段断言 14 个路径属性。往里加非路径成员会让那条契约测试变味。

**新增测试**：`scripts/tests/ExitSignal.Tests.ps1`，**17 条断言**（PS 侧 6 + csc/源文件守卫 2 + 探针编译 1 + 跨语言 parity 8）。基线从 841 → 858。

**已验证**：`powershell -NoProfile -ExecutionPolicy Bypass -File scripts\tests\Run-Tests.ps1 -Filter ExitSignal` → `断言 17 条，失败 0 条`。
### C2 记录（托盘侧接收端）

**提交**：`40139f2`（C2）

**新增文件**：`src/launcher/Tray/ExitSignal.cs`（C# 5）

**接口**：

```csharp
internal sealed class ExitSignal : IDisposable
{
    internal ExitSignal(string eventName, Control marshalTarget, EventHandler onExitRequested);
    internal bool Start();   // false = 事件建不出来，托盘照常工作但不可被请退
    public void Dispose();
}
```

**`Program.cs` 的装配**：在 `NotifyIconHost` 的 `using` 内部、`Application.Run` 之前。

```
using (var marshal = new Form())          // 永不 Show()
{
    IntPtr marshalHandle = marshal.Handle;  // 强制建句柄，BeginInvoke 只需要这个
    string exitEventName = ResolveExitEventName();
    using (var exitSignal = new ExitSignal(exitEventName, marshal, OnGracefulExit))
    {
        exitSignal.Start();
        Application.Run(ctx);
    }
}
```

`ResolveExitEventName()` 用 `TrayConfig.Load().Paths.InstallRoot` 派生；任何异常都返回 `string.Empty`，`ExitSignal.Start()` 随即返回 `false`。**托盘不能因为建不出事件而不启动。**

**三个必须记住的点**：

1. **回调在线程池线程上**。`ThreadPool.RegisterWaitForSingleObject` 的 `WaitOrTimerCallback` 不在 UI 线程，直接 `Application.ExitThread()` 会抛跨线程异常或静默不生效。必须 `BeginInvoke` 回 UI 线程。
2. **marshaling 用的 `Form` 不需要 `Show()`**。读一次 `.Handle` 就建好句柄了。**不能 `Show()`**：托盘进程本来没有任何可见顶层窗口（`ContextMenuBuilder` 花了大量注释保证菜单不带任务栏按钮），`Show()` 会破坏这个前提。
3. **`RegisterWaitForSingleObject` 的 `executeOnlyOnce` 必须是 `false`**：`AutoReset` 事件可能被多次 Set（用户点了两次卸载），第一次就注销掉会让第二次落空。

**`build.cmd` 新增两行**（紧跟 `NotifyIconHost.cs`）：

```
  "%PROJDIR%\Tray\ExitSignal.cs" ^
  "%PROJDIR%\..\shared\ExitSignalName.cs" ^
```

**实测（dev 树）**：

| 项 | 值 |
|---|---|
| 事件名 | `Local\DshLauncher.Tray.Exit.705dd2d8812c6de2` |
| 托盘日志 | `exitEvent = ...` / `exitWait = True` / `marshal = 0x10F07B0` |
| 从外部 `Set()` 到进程消失 | **17 ms** |
| 退出时日志 | `graceful exit requested via named event` → `Application.Run returned` → `=== clean exit ===`（完整，无截断） |

**回归**：`dotnet test src\launcher\tests\Tray.Tests.csproj` → `失败: 0，通过: 32`。
### C3 记录（托盘菜单改走优雅退出）

**提交**：`92d0da8`（C3）

**`DaemonController` 的新接口**：

```csharp
public string StopDaemonGracefully(int waitMs);   // 只发信号，不杀
public string StopDaemon();                        // 先礼貌（5 秒），超时才杀
private string KillDaemonProcesses();              // 原 StopDaemon 的 Kill 主体，原样提取
```

**返回串前缀即契约**：`StopDaemon` 靠前缀判断要不要升级到强杀。

| 前缀 | 含义 | `StopDaemon` 的行为 |
|---|---|---|
| `已结束` | 礼貌退出成功 | 直接返回 |
| `守护进程未在运行` | 本来就没跑 | 直接返回 |
| `守护进程没有响应退出请求（未创建退出事件），可能是旧版本` | `OpenExisting` 抛 `WaitHandleCannotBeOpenedException` | 升级强杀 |
| `守护进程仍在运行（N 秒内未响应退出请求…）` | 超时 | 升级强杀 |
| `结束守护进程失败: …` | 异常 | 升级强杀 |

**`OpenExisting` 而不是 `new EventWaitHandle`**：后者会在请求方留下一个没人等待的 kernel 对象，而且会让"守护进程没在跑"看起来像"守护进程只是慢"。`OpenExisting` 抛 `WaitHandleCannotBeOpenedException` 才是准确的"没有这个事件"。

**`IsErrorResult` 补了两个关键词**：`未响应`、`仍在运行`。不加的话，一次失败的关闭会被 `OnStopAllKeepTray` 报成"已关闭 Daemon 及 dsh web"，正好骗过用户。

**`OnExitAll` 的顺序倒过来了**（原来是先 `StopDshWeb` 再 `StopDaemon`）：

```
改前：StopDshWeb() -> StopDaemon() -> RaiseExit()
改后：StopDaemon() -> StopDshWeb() -> RaiseExit()
```

原因：`StopDaemon` 现在最多等 5 秒。这 5 秒里守护进程还在按 `CONFIG_PORT_CHECK_INTERVAL`（默认 2 秒）轮询端口，会把刚被关掉的 node 重新拉起来 —— 留下一个孤儿。先让守护进程消失，这个窗口就不存在了。

`OnStopAllKeepTray` 的顺序本来就是 daemon 先，不用改，只更新了注释说明"礼貌退出让这个顺序更重要，而不是更不重要"。

### C4 记录（守护进程侧接收端）

**提交**：`92d0da8`（C4）

**新增函数**（`src/daemon/DshLauncherDaemon.ps1`，都放在 `function Write-Log` **之后**，因为要写日志）：

| 函数 | 作用 |
|---|---|
| `Get-DaemonExitEventName -InstallRoot <string>` | 内联一份事件名派生 |
| `Stop-DaemonNow -Why <string>` | 写 `=== exiting (<why>) ===`，关事件，`exit 0` |
| `Wait-ExitOrSleep -Seconds <int>` | `Start-Sleep` 的可中断替代 |

**8 处替换**（改前的行号）：

| 改前行 | 所在位置 |
|---|---|
| 505 | `Test-CanRestart` 宽限窗 |
| 512 | `Invoke-Launch` 退避 |
| 522 | `Invoke-Launch` 成功后 |
| 550 | 主循环 WAITING→ACTIVE |
| 558 | 主循环 宽限窗 |
| 564 | 主循环 硬超时后（条件内） |
| 569 | 主循环 WAITING 轮询 |
| 578 | 主循环 ACTIVE 空闲 |

改完脚本里**只剩 1 处裸 `Start-Sleep`**，就在 `Wait-ExitOrSleep` 函数体内部（没有事件对象时的退化路径）。

**为什么守护进程内联一份派生函数**：它刻意不 dot-source `scripts\_Common.ps1`（PS2EXE 产物是独立的，引入运行期依赖会破坏"组件缺失可降级"）。三份一致性由 C1 的跨语言 parity + C4 的静态断言共同钉住。

**`-PrintPaths` 短路必须保持在事件创建之前**：那是纯查询路径（`-PrintPaths` 时只输出 JSON 就 `exit 0`），不该建 kernel 对象。现在的顺序是：`-PrintPaths` 短路 → 配置加载 → `Resolve-DaemonPaths` → `Write-Log` 定义 → 事件创建 → 主循环。

**实测（dev 树）**：

| 项 | 值 |
|---|---|
| 守护进程日志 | `Exit event ready: Local\DshLauncher.Daemon.Exit.705dd2d8812c6de2` |
| PS 侧 `Get-ExitEventName` 算出 | `Local\DshLauncher.Daemon.Exit.705dd2d8812c6de2`（一致） |
| 从外部 `Set()` 到进程消失 | **30 ms**（ACTIVE 状态的轮询间隔是 15 秒，所以这是真信号，不是自然超时） |
| 退出时日志 | `=== exiting (graceful exit requested) ===`（完整） |

**新增断言**：`DaemonPaths.Tests.ps1` +5 条（4 条静态存在性 + 1 条"只剩 1 处裸 Start-Sleep"）。基线 858 → 863。
### C5 记录（卸载的进程检查按安装根过滤）

**提交**：`4ed899a`（C5）

**发现的真 bug**：`Get-DshRunning` 只按进程名匹配。实测 —— 对着一棵只放了 `uninstall.exe` 的假安装根 DryRun，它把 **dev 树里的 `DshLauncherDaemon`（PID 43776）也报了出来**。真卸载会因此白等，还往 `Problems` 里写一条假残留。

**修法**：签名改成 `Get-DshRunning -InstallRoot <string>`，返回元素从 `@{Name; Pids[]}` 变成 `@{Name; Pid; ExePath}`。归属判定：

```powershell
$prefix = $InstallRoot.TrimEnd('\') + '\'
$procs  = @(Get-CimInstance Win32_Process -Filter "Name='$pn.exe'" -ErrorAction SilentlyContinue)
foreach ($p in $procs) {
    $exe = $p.ExecutablePath
    if (-not $exe) { continue }                                              # 拿不到 -> 不算本安装
    if ($exe.IndexOf($prefix, [StringComparison]::OrdinalIgnoreCase) -ne 0) { continue }
    ...
}
```

**两个刻意的选择**：

1. **拿不到 `ExecutablePath` 时按「不属于本安装」处理**。宁可漏报，不可误拦 —— 误拦会让一次正常卸载卡住。
2. **用 `IndexOf(..., OrdinalIgnoreCase)` 而不是 `-like`**：路径里的 `[` `]` 在通配符里有特殊含义（A5 的 ARP 匹配也踩过同一个坑）。

**新增测试**：`scripts/tests/UninstallGraceful.Tests.ps1`，造两棵树各放一个改名 `timeout.exe`（`/T 99999`，合法范围内），断言 mine 的 PID 被报出、other 的 PID 不被报出。这条在改代码前是红的，改完是绿的。

### C6 记录（卸载走优雅退出 + `log\` 锁住的诚实报告）

**提交**：`4ed899a`（C6）

**`_Common.ps1` 新增**：

```powershell
function Request-GracefulExit {
    param(
        [Parameter(Mandatory=$true)][string] $InstallRoot,
        [Parameter(Mandatory=$true)][ValidateSet('Tray','Daemon')][string] $Component,
        [int] $WaitMs = 10000
    )
    # 返回 $true = 该组件已无进程在跑（含"本来就没跑"）
}
```

只发信号，不 Kill。`OpenExisting` 失败（旧版本没建事件）直接返回 `$false`，调用方决定是否升级强杀。

**卸载脚本的等待逻辑**（替换掉原来的"等用户手动关，最多 60 秒"）：

```
1. Request-GracefulExit -Component 'Daemon' -WaitMs 10000
2. Request-GracefulExit -Component 'Tray'   -WaitMs 10000
3. DshConfigHost: CloseMainWindow() + WaitForExit(5000)   ← 它是普通窗口程序，没有退出事件
4. 仍有残留 -> 默认 Stop-Process -Force；带 -NoKillRunning 则只报告
```

**顺序必须是守护进程先**：托盘存活不会拉起守护进程（已确认托盘无定时器），但守护进程存活会按 `CONFIG_PORT_CHECK_INTERVAL`（默认 2 秒）把 node 重新拉起来。

**开关方向的调整**：计划里写的是 `-KillRunning`（opt-in），实现改成 `-NoKillRunning`（opt-out）—— 用户在计划审查时明确选了**默认强杀**。

**`log\` 的诚实报告**（`$locked -contains 'log'` 时触发）：

```
   关于 log\：
     dsh web（node）正在运行，它持有 <安装根>\log\web_*.log 的文件句柄。
     本脚本不会结束 node 进程，所以 log\ 这次删不掉。
     要清干净：先在托盘菜单里点「关闭 dsh web」，再重新运行一次卸载。
```

**为什么这是真问题而不是理论问题**（实测三次）：

| 探针 | 结果 |
|---|---|
| `Start-Process node -RedirectStandardOutput <log>`，父进程退出后独占打开 log | **失败**（被 node 锁着） |
| 同上，`taskkill /F node` 后再独占打开 | **成功** |
| 真机配置 `CONFIG_GATEWAY_LOG_ENABLED = $true` | 确认开启，所以真机走的就是这条路径 |

**端到端实测（dev 树，真实托盘 + 真实守护进程）**：

| 场景 | 结果 |
|---|---|
| 两个进程都在跑，`-DryRun` | 只报出本树的 2 个 PID，无误报 |
| 两个进程都在跑，真实卸载（`-NoKillRunning`） | **2.9 秒**完成；打印「守护进程已退出」「托盘已退出」；两个进程都自行退出，**未强杀** |
| 假守护进程（`timeout.exe` 改名，无退出事件） | 打印「守护进程没有响应退出请求」→「已强制结束 DshLauncherDaemon (PID 43188)」→ 进程确认消失 |

**新增断言**：`UninstallGraceful.Tests.ps1` **14 条**（静态 5 + 归属行为 4 + 诚实报告 5）。基线 863 → 877。

**载体必须重建**：`Uninstall.ps1` 与 `_Common.ps1` 都是 `uninstall.exe` 的内嵌资源，`UninstallCarrier.Tests.ps1` 会逐字节比对内嵌副本与源文件。改完这两个脚本**必须**重新 `dotnet publish`，否则测试红。
### C7 记录（重建产物 + 端到端验证 + 两个连带缺陷）

**提交**：`b87cdb8`（C7）

**四条构建链**（全部跑通）：

```
cmd /c src\launcher\build.cmd            -> dist\dev-install\launcher\DshLauncher.exe
cmd /c src\daemon\build.cmd              -> dist\dev-install\daemon\DshLauncherDaemon.exe
cmd /c src\confighost\build.cmd          -> dist\dev-install\confighost\ (62.4 MB exe)
powershell -File build\Build-Release.ps1 -> dist\release\ + dist\installer\Install.exe (84.9 MB)
```

`-CheckIss` → `ISS OK`（生成的 `.iss` 与提交的逐字节一致）。

**端到端结果（安装到 `F:\Programs\DshLauncher`，真实托盘 + 真实守护进程）**：

| 步骤 | 结果 |
|---|---|
| 静默安装 `/VERYSILENT /DIR=F:\Programs\DshLauncher` | 成功，8 项：4 个组件目录 + 2 个 `.lnk` + `Install.exe` + `uninstall.exe` |
| 两棵树的事件名 | 生产 `Local\DshLauncher.Tray.Exit.4aa0add73baa11bc` / dev `…705dd2d8812c6de2` —— **不同**，安装根隔离成立 |
| 真实卸载（两进程都在跑） | **2.5 秒**；打印「守护进程已退出」「托盘已退出」；两者自行退出，未强杀 |
| 卸载后状态 | 安装根 **False** / 开始菜单组 **False** / ARP **0** / 残留进程 **0** / 数据目录 **True**（按设计保留） |

### 连带发现的缺陷一：开始菜单与桌面快捷方式从来没被清理

**现象**：卸载后开始菜单组 `DSH Web Launcher` 里留着 4 个 `.lnk`，`TargetPath` 全部指向已删除的 exe。

**根因**：这 4 个 `.lnk` 由 Inno 的 `[Icons]` 段创建，但本项目 `Uninstallable=no`（用自研 `uninstall.exe`），所以 **Inno 的卸载器根本不参与**；而 `scripts\Uninstall.ps1` 从来没有清理它们的代码。两边都不管。

**修法**：在 `[1/3]` 段里按 **`TargetPath` 是否落在本安装根下**收集快捷方式，逐个删；组目录空了再删组。**不按组名硬编码** —— 组名可能被用户在安装时改过，而"目标在本安装根下"才是"这个图标属于本安装"的定义。组里若还有别人的图标，保留并说一句。

**实测（修复后）**：

```
· 快捷方式 4 个（开始菜单 / 桌面，目标在本安装目录下）
  [OK] 已删除 快捷方式 卸载.lnk
  [OK] 已删除 快捷方式 启动托盘.lnk
  [OK] 已删除 快捷方式 守护进程.lnk
  [OK] 已删除 快捷方式 配置窗口.lnk
  [OK] 已删除空的开始菜单组
```

### 连带发现的缺陷二：ARP 键名多一个右括号（A6 遗留）

**现象**：`[Registry]` 段写出 `{D5A7E2C1-…}}_is1` —— 结尾多一个 `}`。

**根因**（实测确认）：Inno 里 `{{{#AppId}}}` 的展开是 `{{` → 字面量 `{`，`{#AppId}` → GUID，剩下的 `}}` **又变成一个字面量 `}`**。所以：

| 写法 | 实际结果 |
|---|---|
| `{{{#AppId}}}` | `{GUID}}` ← 多一个右括号 |
| `{{{#AppId}}` | `{GUID}` ← 正确 |

**为什么之前没暴露**：`UninstallString` 是单独一行写的（用 `"""` 转义，不走 AppId），所以「程序和功能」能正常卸载。坏的只有 `[Registry]` 子键名。

**同时发现的第三个问题**：`build\installer\code.iss` 用的是 `{#AppId}_is1`（**不带花括号**），那是**另一个键**。修复模式（REPAIR）写 `InstallLocation` 会写到一个没人读的地方。

**修法**：`Build-Release.ps1` 的 8 处 + `code.iss` 的 1 处统一成 `{{{#AppId}}_is1`。

**新增断言**（`InnoScript.Tests.ps1` +4 条）：

| 断言 | 内容 |
|---|---|
| 正确写法出现 ≥ 9 次 | `Uninstall\{{{#AppId}}_is1` |
| 错误写法出现 0 次 | `Uninstall\{{{#AppId}}}_is1` |
| 裸 GUID 出现 0 次 | `Uninstall\{#AppId}_is1` |
| 计数用字面量而非正则 | 路径里的 `\` 与 `{` 都是正则元字符；一个跨引号的正则实测匹配出了一大段 Pascal 代码 |

**实测（修复后）**：`[{D5A7E2C1-4B93-4F08-9E6D-3A1B7C5D8E24}_is1]` —— 标准格式，卸载时能正确删除。

### 最终测试基线

| 套件 | 结果 |
|---|---|
| `scripts\tests\Run-Tests.ps1` | **884 / 0**（起始 841，C1 +17、C4 +5、C5/C6 +14、C7 +7） |
| `dotnet test src\launcher\tests\Tray.Tests.csproj` | 32 / 0 |
| `dotnet test src\confighost\tests\ConfigHost.Tests.csproj` | 48 / 0 |
| `node --test src\tools\test-page-logic.mjs` | 16 / 0 |
---

## §5 版本号单一真相（2026-12-08）

**问题**：改一次版本号要动 4 处硬编码 + 5 条测试断言。漏任何一处就会出现
「安装包说 0.5.0，托盘文件属性说 0.4.0」这种自相矛盾。

**关键事实**（实测，决定了方案）：

| 事实 | 验证方式 | 结论 |
|---|---|---|
| 用户机器上没有 `build\` | `dist\release` 只有组件目录 + uninstall.exe | **运行时读 JSON 不可行**，只能构建期注入 |
| exe 的版本焊死在 PE 资源里 | 改 JSON 不重编译，exe 哈希与版本都不变 | 改版本必须重编译 |
| PS2EXE `-version` 确实写进 FileVersion | 编译 0.4.0 后读自己 = `0.4.0` | daemon 可以运行时读回自己的版本 |
| 以 `.ps1` 直跑时 `MainModule` 是 `powershell.exe` | 读出来是 `10.0.26100.5074` | 只考虑 exe，不处理直跑（用户明确要求） |
| `Install.exe` 不可复现 | 连编两次哈希不同 | **不能用安装包哈希校验发布物**；载荷本身可复现 |
| `uninstall.exe` 版本是 `1.0.0` | 与产品版本无关 | 改产品版本**不需要**重建载体 |

**方案**：拆成两份 JSON，职责分离。

| 文件 | 内容 | 什么时候改 |
|---|---|---|
| `build\version.json` | `version` / `appId` / `productName` / `publisher` | 发版时 |
| `build\components.json` | 4 个组件的 id / name / source / runtime | 增删组件时 |

版本号从 `components.json` **移出**，不再有两份。

**三处消费方式**：

| 组件 | 读法 | 位置 |
|---|---|---|
| 托盘 | `build.cmd` 读 JSON → csc `AssemblyVersion` | `src\launcher\build.cmd` |
| 配置窗口 | `build.cmd` 读 JSON → `dotnet /p:Version=` | `src\confighost\build.cmd`（本来就是这么做的，是模板） |
| 守护进程 | `build.cmd` 读 JSON → `PS2EXE -version`；**脚本运行时用 `FileVersionInfo` 读回** | `src\daemon\build.cmd` + `DshLauncherDaemon.ps1` |

**守护进程为什么改成运行时读**：`DAEMON_VERSION` 是个字面量，与 exe 的 PE 资源
必然可能不一致（`Build-Release.ps1` 以前只改发行树的**脚本副本**，从不重编译 exe，
自己都会打 WARN 承认这点）。改成读自己的 PE 资源后，日志里的版本**永远**等于
exe 的版本。

**新增 `build\Bump-Version.ps1`**：

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File build\Bump-Version.ps1 -Version 0.5.0 -Build
```

- 只改 `version.json`（用正则只换 version 的值，不重排整个文件）
- `-Build` 时依次跑三条组件构建链 + `Build-Release.ps1`
- 最后**回读四个产物**的 FileVersion 逐个核对，任一不符则 exit 1

**踩到的坑**：

1. **`Install.exe` 的 FileVersion 带尾部空格填充**（`"0.4.0               "`），
   直接比会永远不等。必须 `.Trim()`。
2. **`edit` 工具反复抹掉 BOM**，导致 `.ps1` 里的中文注释变乱码、
   `BuildRelease.Tests.ps1` 报 "Missing closing ')'"。每次改完 `.ps1` 都要补 BOM。
3. **`Build-Release.ps1` 的 7a/7b 段原本做字符串替换**（改 daemon 脚本里的
   `DAEMON_VERSION`、改托盘 `build.cmd` 里的 `set VERSION=`）。版本改成运行时读 /
   读 JSON 之后这两段替换会**破坏**源码，已改为：7a 原样复制 + 校验含
   `GetVersionInfo`；7b 只加文件头注释记录构建版本。

**测试**：`BuildRelease.Tests.ps1` 与 `InnoScript.Tests.ps1` 不再硬编码版本号，
改为从 `version.json` 读期望值。基线仍是 **884 / 0**（断言数没变，只是期望值来源变了）。
---

## §6 旧版日志归档（2026-12-08）

**问题**：`log\` 里堆了 v0.1.0 到 v0.3.0 的全部日志（339 个文件），加上旧安装目录
`F:\Users\Anicomig\Instructions\dsh-web-launcher-daemon\log` 里的 304 个。
用户要求归档，命名模板为 `Legacy_Logs_<版本区间>`。

**为什么必须放子目录、不能平铺**（这是本节唯一的硬约束）：

托盘靠扫 `web_*.log` 里 `dsh web: http://...?token=...` 那一行来拿**当前进程**
的令牌——token 每次 dsh 重启都轮换，旧 token 对已退出的进程一文不值。
`WebTokenReader.NewestLogs` 用的是：

```csharp
foreach (string path in Directory.GetFiles(logDirectory, "web_*.log"))
```

**不递归**。所以：
- 平铺 → 托盘把旧日志当候选，很可能返回失效 token；
- 子目录 → 一定扫不到。

**实测结果**：

| 项 | 值 |
|---|---|
| 归档目录 | `<安装根>\log\Legacy_Logs_0.1.0-0.3.0\` |
| 文件数 | 340（`dsh_daemon_*` 79 + `web_*` 259 + 2 个说明文件） |
| 总大小 | 0.84 MB |
| 时间跨度 | 2026-10-12 17:58 ~ 2026-12-08 18:04 |

**版本归属是实测的**，不是推的——守护日志里带 `Version:` 行：

| 版本 | 守护日志 | 时间范围 |
|---|---|---|
| v0.1.0 | 66 个（那一代还不记版本行） | 2026-10-12 ~ 2026-11-28 |
| v0.2.0 | 2 个 | 2026-11-29 16:43 ~ 16:58 |
| v0.3.0 | 11 个 | 2026-11-29 21:04 ~ 2026-12-08 11:49 |

三个分界与 git tag 完全对上（`v0.1.0`→2026-10-12、`v0.2.0`→2026-11-29 16:43、
`v0.3.0`→2026-11-29 21:04）。

**踩到的坑**：

1. **被 node 锁住的文件只能复制、不能移动。** `web_2026-12-08-11-49_04.log`
   的原件仍在旧安装目录：node 继承的 `-RedirectStandardOutput` 句柄在守护进程
   退出后**仍未释放**。按「node 一律不碰」的规矩没有结束任何 node 进程，
   只是把内容复制进归档目录，原件留着（node 退出后即可删）。
2. **`Set-Content -Encoding UTF8` 在 pwsh 7 不写 BOM，在 PS 5.1 写。**
   守护进程用 PS 5.1 生成 `日志说明.txt`（带 BOM），归档说明如果用 pwsh 7 写
   就会不带 BOM——两份同类文件编码不一致。用 .NET API 显式写 `UTF8Encoding($true)`。
3. **旧安装目录与新安装目录的日志会重叠**：v0.2.0 / v0.3.0 有两个来源
   （旧安装目录 `Instructions\...` 与现安装根 `F:\Programs\DshLauncher`），
   合并前要按文件名查重（本次只有 `日志说明.txt` 重名，内容逐字节相同）。

---

## §7 托盘左键点击（L1–L4，2026-12-12）

按 §2 模板记录 L1–L4。**签名**（下游只信这一份）：

- `DshLauncher.Tray.TrayClickAction`：`None` / `OpenWeb`
- `DshLauncher.Tray.TrayClickArbiter`：`TrayClickArbiter()` /
  `TrayClickArbiter(int thresholdMs)` /
  `TrayClickArbiter(Func<int> clock, int thresholdMs)` / `OnLeftMouseUp()`
- `DshLauncher.Tray.ContextMenuBuilder.OpenWebFromTray()`：左键入口，
  与菜单第一项共用 `DoOpenWeb()` 这**唯一实现**

**交互语义（用户选定）**：左键单击立即开网页；双击只开一次且**不再弹菜单**，
菜单只由右键唤出。

**基线**：托盘 32 → 37；其余三套不变（PS 884 / ConfigHost 48 / node 16）。

### L1 记录（纯逻辑去抖仲裁器）

状态：完成
提交：`7967cd8` feat(tray): add a pure-logic debounce arbiter for tray left clicks

#### 与主表一致的部分
- `DshLauncher.Tray.TrayClickAction`：`None = 0` / `OpenWeb = 1`，`internal enum`：一致
- `DshLauncher.Tray.TrayClickArbiter`（`internal sealed class`）三个构造函数
  `()` / `(int thresholdMs)` / `(Func<int> clock, int thresholdMs)`：一致
  （负阈值按 0 处理；时钟传 null 用 `Environment.TickCount`）
- `OnLeftMouseUp()` → 第一次立即返回 `OpenWeb`，落在去抖窗口内的再次抬起返回 `None`：一致
- 纯逻辑、不引用 WinForms：一致（托盘与测试工程都按 `<Compile Include>` 源文件副本编入，
  **没有 `InternalsVisibleTo`**——测试与产品代码同程序集，所以 `internal` 可见）

#### 与主表不一致的部分（必须逐条列出）
- **不存在** `HasPendingClick` 之类的公开状态成员。主表只认上方的签名清单；
  实例状态是私有的 `_hasOpened` / `_lastOpenTick`，下游不要假设有别的查询接口。
- 阈值默认值 500 ms 只是 `DefaultThresholdMs` 常量；**托盘实际用的是
  `SystemInformation.DoubleClickTime`**（见 L2），不是这个常量。

#### 主表未覆盖但下游可能需要知道的
- `internal const int DefaultThresholdMs = 500`。
- `TickCount` 回绕处理：有符号 int 减法靠补码保证跨回绕点的小间隔仍正确；
  真实间隔达到约 2^31 ms（约 24.8 天）时差值变负，按「不是双击」重新打开。
- 去抖窗口**从上一次「打开网页」滑起**，不是从第一次按下起：连续轻点会把
  窗口一直往后推，这是选定的语义（每次窗口外的点击都开网页）。
- 本类只在托盘 UI 线程上被调用，内部状态不加锁。

#### 验证证据（实际跑过的命令与输出）
- `dotnet test src\launcher\tests\Tray.Tests.csproj` → **37 通过 / 0 失败**
  （本次 L4 复跑实测；L1 落地时为 32 + 5）
- 5 条断言：首次点击立即开 / 双击只开一次 / 窗口内第二次不重开 /
  窗口外第二次重开 / 窗口从上一次打开滑起

### L2 记录（接线：左键开网页，菜单只归右键）

状态：完成
提交：`cf4b682` feat(tray): open the web UI on a left click, menu stays right-click only

#### 与主表一致的部分
- `ContextMenuBuilder.OpenWebFromTray()`（`public`，左键入口）与菜单第一项
  `OnOpenWeb` 共用 `private DoOpenWeb()` 这**唯一实现**：一致
  （`ContextMenuBuilder.cs` 第 681–706 行：`DoOpenWeb()` = 关菜单 + `Report(_daemon.OpenWeb())`）
- `NotifyIconHost` 以 `new TrayClickArbiter(SystemInformation.DoubleClickTime)` 构造
  （第 21–22 行），去抖窗口跟随系统双击间隔（默认 500 ms）：一致
- 左键路径：`MouseUp`（左键）→ `OnLeftMouseUp()` → `OpenWeb` 时
  `_menu.OpenWebFromTray()`；右键路径不变，仍走 `ShowAtCursor()`：一致

#### 与主表不一致的部分（必须逐条列出）
- 无。`NotifyIcon.DoubleClick` 订阅已随本任务删除（`OnTrayDoubleClick` 整个方法移除），
  「双击不再弹菜单」就是靠不订阅 DoubleClick + 时间去抖两件事共同成立的。

#### 主表未覆盖但下游可能需要知道的
- 菜单弹出是**手绘路径**（`MouseUp` 里手动 `ContextMenuBuilder.ShowAtCursor()`，
  不挂 `NotifyIcon.ContextMenuStrip`）——左键与右键在同一个 `MouseUp` 处理器里分派。
- `OpenWebFromTray()` 会先 `CloseMenu()` 再开网页，所以即使菜单开着，
  左键也会把它收掉。

#### 验证证据（实际跑过的命令与输出）
- 手工验收（L2 Step 5，0.4.0 dev 托盘；L3 后用 0.4.1 dev 托盘复验同三项）：
  本地 HTTP 探针（端口 3099）+ `tray_menu.log` 时间戳——
  左键单击 → 探针收到 `GET /`，出现标题「DSH tray probe」的 Edge 窗口；
  左键双击 → **恰好一次** `GET /` 且 `tray_menu.log` 无新增行（没弹菜单）；
  右键 → `tray_menu.log` 新增一行（菜单照常）；
  不重启托盘把 `openMode` 从 `browser` 切到 `app` → 下一次左键走网页应用分支。
- `dotnet test src\launcher\tests\Tray.Tests.csproj` → 37 / 0
- `git grep -n "DoubleClick" src/launcher/Tray/` → 仅剩注释里说明「为什么不听
  DoubleClick 事件」，无任何订阅

### L3 记录（版本 0.4.1 + 全链重建）

状态：完成
提交：`7cb0e0f` chore(release): version 0.4.1

#### 与主表一致的部分
- `build\version.json` 的 `version` = `0.4.1`，由 `Bump-Version.ps1 -Version 0.4.1 -Build`
  改写：一致
- 四条构建链跑完并回读四个产物的 FileVersion：一致——实测
  托盘 `0.4.1.0` / 守护 `0.4.1` / 配置窗口 `0.4.1.0` / `Install.exe` `0.4.1`（L4 复验）
- `build\installer\DshLauncher.iss` 重新生成并提交，`AppVersion "0.4.1"`：一致

#### 与主表不一致的部分（必须逐条列出）
- 无签名级不一致。两处**文档漂移**（L3 无权改文档，移交 L4 修复，本节记录）：
  根 `README.md` 组件版本表仍写 0.4.0.0 / 0.4.0 / 0.4.0.0；根 `README.md` 与
  `AGENTS.md` 的托盘套件数仍写 32。两处均已在 L4 修正。

#### 主表未覆盖但下游可能需要知道的
- `-CheckIss`（仓库 `.iss` 与生成器逐字节一致）在 L3 通过；L4 未重跑
  （本任务不改任何构建输入，`.iss` 无需再生成）。

#### 验证证据（实际跑过的命令与输出）
- L3 时：四条构建链逐条 OK；`Build-Release.ps1 -CheckIss` → `ISS OK`；
  四套测试 PS 884 / 托盘 37 / ConfigHost 48 / node 16 全部 0 失败；
  0.4.1 dev 托盘复验左键单击/双击/右键（同 L2 的探针方法）。
- L4 复验（本次）：`Select-String build\installer\DshLauncher.iss -Pattern 'AppVersion'`
  → `#define AppVersion "0.4.1"`；四个产物 FileVersion 如上表，全部 0.4.1 系；
  `build\version.json` → `0.4.1`。

### L4 记录（文档与主表记录，本节）

状态：完成
提交：docs: record the tray left-click behaviour（本记录随该提交入库，哈希以 `git log` 为准——与 T2 记录同一约定）

#### 与主表一致的部分
- §1.0 基线表托盘行 32 → **37**，并注明新增的 5 条点击去抖：一致
- `src\launcher\README.md`：功能节加左键说明段（菜单表之前）；
  文件职责表新增 `Tray\TrayClickArbiter.cs` 与 `tests\TrayClickArbiterTests.cs` 两行；
  `tests\Tray.Tests.csproj` 行改为「16 路径 + 8 TrayConfig + 5 ShortcutSelfHeal +
  3 组件存在性 + 5 点击去抖 = **37 条**」；「已验证」补左键实测记录：一致
- 根 `README.md`「打开方式」节表格后加左键单击段：一致
- 本节（§7）按 §2 模板追加，未改写既有章节：一致

#### 与主表不一致的部分（必须逐条列出）
- **主表（§1.0）PS 行此前写 841**，实测为 **884**（C 系任务只改了
  AGENTS.md 的基线行，主表漏更）。已顺手改正并逐文件对齐本次实测输出：
  DaemonPaths 54→59、ExitSignal 17（原行缺失）、InnoScript 33→36、
  UninstallGraceful 18（原行缺失）。**这不是数字抄错，是主表基线行长期未随任务更新**。
- §1.3 的「`version` 当前 = `0.4.0`」与 §1.4b 示例仍写 0.4.0：示例为快照示意，
  **版本唯一真相在 `build\version.json`（现为 0.4.1）**；本任务不改这两处
  （它们描述的是结构，不是当前值），在此记录以免下游误读。
- `AGENTS.md` 基线行「托盘 32 → 37」：属评审发现 #2 的两处之一，
  随本提交一并修正（见下）。

#### 主表未覆盖但下游可能需要知道的
- 无（新增公开面只有 §7 签名块列出的三个成员，主表已覆盖）。

#### 验证证据（实际跑过的命令与输出）
- 四套测试本次全部实测复跑：PS `Run-Tests.ps1` → **884 / 0**（退出码 0）；
  `dotnet test src\launcher\tests\Tray.Tests.csproj` → **37 / 0**；
  `dotnet test src\confighost\tests\ConfigHost.Tests.csproj` → **48 / 0**；
  `node --test src\tools\test-page-logic.mjs` → **16 / 0**。
- `build\version.json` → `0.4.1`；四个产物 FileVersion：托盘 `0.4.1.0` /
  守护 `0.4.1` / 配置窗口 `0.4.1.0` / `Install.exe` `0.4.1`。
- 手工验收证据沿用 L2/L3 的探针实测（见 L2 记录），L4 未重复点击验收。

### P1 记录（插件 dsh-get-token-url 适配 DSH 0.3.0）

状态：完成
提交：插件仓库 `d3221ce`（submodule `plugins/dsh-get-token-url`，分支
`feat/dsh-0.3.0-route-admission`）；本记录随主仓库提交入库，哈希以 `git log` 为准

#### 背景
DSH 0.3.0 引入两处破坏性变更，使 `dsh-get-token-url` 的桥接路由**恒返回 401**，
且插件自己的 handler 从未执行：

1. `dsh-host-webserver` 新增路由级准入策略。`authPolicy()` 在路由未声明 `auth`
   时默认 `"required"`（`dsh-host-webserver/src/index.ts:780`），宿主在 handler
   之前索要会话凭据——而这条路由服务的正是没有凭据的本机调用方。
2. `ctx.connection.authenticatedUrl()` 被删除（0.2.2-rc.5 的
   `dsh-client-connection` 尚有该方法，0.3.0 的 rc.1/rc.2 已无）。启动 token 改由
   `@deepseek-ai/dsh-host-authentication-token` 持有，通过 `webserver/entry-url`
   事件发布。

#### 改动（全部在插件仓库）
- 路由注册加 `auth: "anonymous"`。官方同款写法：`dsh-host-authentication-token`
  的 `/connect`、`dsh-client-remote-connection` 的 `/pairing/client.js`。
  **这不是绕过**：Connection 对 `anonymous` 策略同样先跑来源检查
  （`dsh-client-connection/src/rpc-host.ts:87-95`），非回环 `Host`、跨站
  `Origin`、`sec-fetch-site: cross-site` 一律 403。
- 新增 `mintUrl(ctx, base)`：按需 `ctx.emit(ctx.webServer, "webserver/entry-url",
  base, entries)` 并从 entries 里挑出**与调用方同 origin、同 pathname、且恰好带一个
  `token` 参数**的条目。与官方 `dsh-client-remote-connection` 取 token 的方式一致。
  `ctx.emit` 会聚合抛错，故用 try/catch 包裹，贡献者出错不会拖垮整条桥接。
- `inject` 从 `["connection","webServer"]` 收窄为 `["webServer"]`。
- `engines.dsh` 从 `>=0.1.5-rc.1` 收窄到 `>=0.3.0-rc.1`——`auth` 字段在
  DSH 0.2.2 上被忽略，放行那个版本会让路由失去准入保护。
  该范围对 rc.1/rc.2/0.3.0 全为真（DSH 内部用
  `semver.satisfies(..., {includePrerelease:true})`，`dsh-app-boot/lib/index.js:7988`），
  不会误伤预发布版。

#### 与主表一致的部分
- 桥接路由路径 `/local-bridge/auth`、密钥文件名 `local-bridge.secret`、
  响应体形状 `{ok, url, origin, secretPath}`：**一字未改**。托盘
  `src\launcher\Tray\BridgeClient.cs` 硬编码了这些值，属两者的既有线上协议，
  本次保持不变。

#### 主表未覆盖但下游可能需要知道的
- DSH 0.3.0 的路由准入是**每条路由**的属性，默认 `required`。任何自建
  `ctx.webServer.register()` 且期望未认证调用方可达的插件，都必须显式声明
  `auth: "anonymous"`，否则 401 且 handler 不执行。
- DSH 0.3.0 的启动 token 已从 `ctx.connection` 迁到
  `@deepseek-ai/dsh-host-authentication-token`，公开出口是 `webserver/entry-url`
  事件（**按需 re-emit 即得**，不必等启动时那一次）。这取代了被删的
  `ctx.connection.authenticatedUrl()`。
- 宿主与插件的 403 有别：宿主来源检查返回**纯文本** `forbidden`，插件自己的检查
  返回 **JSON** `{"ok":false,"error":"loopback-only"|"bad-secret"}`。排障时据此区分
  是哪一层拦下的。

#### 验证证据（实际跑过的命令与输出）
- `node --test`（插件仓库）→ **37 项：35 通过 / 2 跳过（POSIX 权限位）/ 0 失败**
  （改造前 30 项）。
- 三轮变异测试确认新断言有牙齿：删掉 `auth: "anonymous"` → **1 红**；回退到
  `ctx.connection.authenticatedUrl(base)` → **9 红**；放宽 token/origin 校验 →
  **2 红**。
- 真实实例（0.3.0-rc.1，web profile，端口 3080）：
  - `GET /local-bridge/auth` 带正确 secret → **200**，
    `{"ok":true,"url":"http://127.0.0.1:3080/?token=…"}`
  - 该 token URL 访问根路径 → **303**（凭据有效；裸 URL → **401**）
  - 错密钥 / 缺密钥 → **403** `{"ok":false,"error":"bad-secret"}`
  - 非回环 `Host`、跨站 `Origin`、`sec-fetch-site: cross-site` → **403** `forbidden`
    （宿主来源检查先于插件 handler）
  - `?secret=` 回退形式可用；连续两次铸造得到**同一** token（进程级稳定）
  - 按托盘 `BridgeClient.ReadUrl` 的三项校验复算（`ok:true` / 含 `token=` /
    以 `http` 开头）→ 全部通过

