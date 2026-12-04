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

## §1 主表（权威契约）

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
| **T1** | `build/Check-Toolchain.ps1` | `-RepoRoot <path>`（默认取脚本上级）、`-Quiet`。退出码 0=全就绪 / 1=有缺失。缺失时每项打印 `MISSING: <name> — <how to fix>`。检查项：`dotnet`、`csc`（`C:\Windows\Microsoft.NET\Framework64\v4.0.30319\csc.exe`）、`ps2exe`（`Get-Module -ListAvailable`）、`iscc`（`<RepoRoot>\tools\innosetup\ISCC.exe`） |
| | `scripts/tests/TestFramework.ps1` | `Add-Failure` `Assert-True` `Assert-Equal` `Assert-False` `Assert-FileExists` `Assert-FileNotExists` `Assert-Contains` `Assert-Throws` `New-TestDir` `Remove-TestDir` `Get-TestSummary`。全部**不抛异常**，只累积 `$script:Failures` |
| **T2** | `src/launcher/build.cmd` | 产出 `dist\dev-install\launcher\DshLauncher.exe`；接受可选 `-Out <dir>` |
| | `src/confighost/build.cmd` | 产出 `dist\dev-install\confighost\`（exe + 7 dll + `wwwroot\` + `default-config.ps1`）；接受可选 `-Out <dir>` |
| | `src/daemon/build.cmd` | 产出 `dist\dev-install\daemon\DshLauncherDaemon.exe`；接受可选 `-Out <dir>`。**必须带 `-noError`，且编译后检查产物存在性** |
| **T3** | `build/components.json` | 结构见 §1.4 |
| | `build/Build-Release.ps1` | `-Out <dir>`（默认 `dist\release`）、`-Version <v>`（默认取 manifest）、`-SkipPlugins`。产出：发行树（`launcher\` `confighost\` `daemon\` `plugins\` `log\`）+ `dist\release-meta\version.txt` + `dist\release-meta\tray-build.cmd`。**发行树不得含 `data\` / `scripts\` / `autostart\`** |
| **T4** | `scripts/tests/Run-Tests.ps1` | `-Filter <子串>`。跑同目录所有 `*.Tests.ps1`，打印断言数与失败数，任一失败 → 退出码 1 |
| **T5** | `src/daemon/DshLauncherDaemon.ps1` | 脚本级 `param()`：`-PrintPaths` `-ExeDir <p>` `-DataDir <p>` `-OutFile <p>`。函数 `Resolve-DaemonPaths -ExeDir <p> -DataDirOverride <p>` → 14 字段对象（§1.2）。`-PrintPaths` 写一行 JSON 到 `-OutFile`（无 `-OutFile` 才写 stdout），`exit 0`，**不读配置、不建日志目录、不进主循环** |
| | `docs/path-rules.md` | §1.1 + §1.2 的成文表述 |
| **T6** | `src/shared/PathResolver.cs` | 命名空间 `LauncherPaths`。**C# 5 语法**。`public static class PathResolver`：`const string DataDirEnvVar = "DSH_LAUNCHER_DATA"`、`ResolvedPaths Resolve(string exeDir)`、`ResolvedPaths Resolve(string exeDir, string dataDirOverride)`（后者**纯函数，不读环境变量**）。`public sealed class ResolvedPaths`：14 个 `public string` 属性，**setter 为 `internal set`** |
| | `src/tools/pathprobe/` | `pathprobe <exeDir> [dataDirOverride]` → stdout 一行 JSON，字段名 = §1.2 的 14 个 |
| **T7** | `scripts/tests/PathParity.Tests.ps1` | 对同一组 exeDir，断言 PS 与 C# 的 14 个字段逐一相等 |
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

```json
{
  "version": "0.3.0",
  "appId": "{D5A7E2C1-4B93-4F08-9E6D-3A1B7C5D8E24}",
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

> `appId` **必须固定**（Inno 靠它识别"已安装"）。字段名 `defaultSelected`（不是 `optional`）。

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

_（待填写）_

---

### T3 记录（组件清单与发行组装器）

_（待填写）_

---

### T4 记录（PowerShell 测试基座）

_（待填写）_

---

### T5 记录（路径规则成文与 daemon 侧实现）

_（待填写）_

---

### T6 记录（共享 C# 路径解析）

_（待填写）_

---

### T7 记录（跨语言路径一致性）

_（待填写）_

---

### T8 记录（托盘改造与快捷方式自愈）

_（待填写）_

---

### T9 记录（ConfigHost 改造）

_（待填写）_

---

### T10 记录（脚本层改造）

_（待填写）_

---

### T11 记录（端到端验收）

_（待填写）_

---

### A1–A11 记录（B3–B4）

_（B0–B2 全部完成后再启用）_
