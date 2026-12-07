# 项目结构重构实施计划（B0–B2）

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 把源码树归位成 `src/{launcher,confighost,daemon,tools}`，把用户数据从安装目录移到数据目录，让安装目录变成可搬运、可选择性安装的自包含单元，并让 dev 树与真机安装彻底隔离。

**Architecture:** 只有**一种安装布局**（`launcher\` / `confighost\` / `daemon\` / `plugins\` / `log\` + 根目录 2 个 `.lnk` + 2 个 exe）。用户数据（配置、token、defaults、install.json、备份）全部在**数据目录**：发行版是 `%APPDATA%\DshLauncher\`，dev 树是 `<installRoot>\data\`。数据目录由「`<installRoot>\data\` 目录是否存在」判定，**不依赖环境变量**。三条路径规则（§Global Constraints 的 R1/R2/R3）成文在 `docs/path-rules.md`，由 PS 与 C# 两套实现分别落地、分别测试，并由一个跨语言一致性测试锁住。

**Tech Stack:** PowerShell 5.1（脚本层、daemon 源码）、C# 5 / .NET Framework 4.0（托盘，`csc.exe` 编译）、C# / .NET 8（ConfigHost，`dotnet publish` 自包含单文件）、xUnit（.NET 8 测试项目）、PS2EXE 1.0.17（已注册为 PowerShell 模块，编译 daemon EXE）、Node `node --test`（页面纯逻辑测试）。

**Spec:** `docs/superpowers/specs/2026-12-04-layout-restructure-design.md`（v3）

**配套计划:** `docs/superpowers/plans/2026-12-04-installer.md`（B3–B4，安装器与收尾，由另一份计划承担）

**审查状态:** 本计划经独立审查（2026-12-04），6 个 Blocker / 11 个 Major 已全部修入正文。
关键实测结论已写进对应任务：
- **PS2EXE `-noConsole` 会把脚本输出变成 MessageBox** → daemon 的 `-PrintPaths` 必须写文件（Task 5）
- **PS2EXE 编译失败时 `powershell` 仍退出 0** → 构建脚本必须检查产物（Task 2）
- **`_Common.ps1` 有两处不经 `Get-Layout` 的硬编码模板路径** → B3 迁移会因此必然失败（Task 10 Step 3b）
- **`Uninstall.ps1` 从 `scripts\` 启动会把仓库根当安装根** → 必须有安全闸（Task 10 Step 8）

---

## Global Constraints

以下每一条都来自 spec，**所有任务隐含包含本节**。

- **R1 用户数据在数据目录**：配置 / token / defaults / 托盘 JSON / install.json / `_backup` 全部在数据目录。发行版数据目录 = `%APPDATA%\DshLauncher\`；dev 树数据目录 = `<installRoot>\data\`。**发行版的安装根下不得存在 `data\` 目录**（它就是"这是 dev 树"的标记）。
- **R2 安装位置靠相对推导，禁止绝对路径**：安装根 = 组件 exe 目录的**上一级**（三个组件都在根下一层，规则统一）；daemon = `<root>\daemon\`；confighost = `<root>\confighost\`；launcher = `<root>\launcher\`；日志 = `<root>\log\`；托盘 JSON 里的 `daemonExe` 是**相对安装根**的相对路径。**唯一例外是 `.lnk`**——Windows 快捷方式格式强制绝对路径，只能重建。
- **R3 组件缺失要降级，不能报错**：缺 confighost → 托盘隐藏「配置」项、体检记 INFO；缺 daemon → 托盘显示「守护进程未安装」而非反复重启。**组件存在与否一律按「组件入口文件是否存在」判定**（`File.Exists`），不读任何清单。
- **数据目录判定规则**（R1 的实现，PS 与 C# 必须逐字一致）：
  1. 显式 override 非空 → 用它；
  2. 否则 `DSH_LAUNCHER_DATA` 环境变量非空 → 用它；
  3. 否则 `<installRoot>\data\` **目录存在** → 用它；
  4. 否则 → `%APPDATA%\DshLauncher\`。
  规则 3 用**目录存在**而不是"`install.json` 存在"，是为了消除"先有鸡还是先有蛋"——dev 初始化第一步就是建这个目录。
- **单一布局**：程序只实现发行布局这一种。旧布局的兼容**只由 `Migrate.ps1` 负责**（B3 计划），不在二进制里保留第二套路径规则。
- **不产生第二份真相**：组件清单只在 `build/components.json`；卸载逻辑只在 `scripts/Uninstall.ps1`；dev 初始化复用 `scripts\Install.ps1`（不另写一套）。
- **`.cmd` 文件必须纯 ASCII**（批处理按控制台代码页解析中文，中文会依赖机器 locale）。新增 `.cmd` 一律如此。
- **不申请管理员权限**：全链路 per-user。
- **写文件编码**：JSON 写「无 BOM」（托盘解析器按无 BOM 读）；`DshLauncherDaemon_Config.ps1` 写「带 BOM」（Windows PowerShell 5.1 读中文必须带 BOM）。
- **版本号唯一来源**：`build/components.json` 的 `version` 字段。注入到 daemon 的 `$script:DAEMON_VERSION`、托盘 `build.cmd` 的 `set VERSION=`、`dotnet publish -p:Version=`。
- **改源码 ≠ 生效**：三个二进制分别由 PS2EXE / `csc.exe` / `dotnet publish` 产出。**每个涉及二进制的任务，验收必须以重新编译后的产物为准**。

---

## Review Focus

spec 是愿景文档，它没说的事不等于可以出错。以下 5 条最可能咬人，**每条都有一个测试钉在拥有该代码的任务里**（对应测试名见各任务）。

1. **安装目录被移动或改名后，程序仍可用** —— 用户会把整个文件夹拖到别处。快捷方式里的绝对路径必然失效，但**用户不应被要求跑任何修复脚本**；托盘重启时应自动重建 4 个 `.lnk`。
   → 测试：`ShortcutSelfHealTests`（Task 8）、`E2E 搬运 dev 树后仍可用`（Task 11）
2. **组件没装 / 装了一半** —— 用户可以只勾 `launcher`，或手删 `confighost\DshConfigHost.exe`。此时托盘与体检都必须**降级**（隐藏入口、记 INFO），不能抛异常、不能刷 FAIL。
   → 测试：`ComponentPresenceTests`（Task 8）、`Test-InstallIntegrity 按已装组件判定`（Task 10）
3. **dev 跑一次不能碰到真机 `%APPDATA%\DshLauncher\`** —— 否则真机的 `install.json` 被顶掉，`Install.exe` 的三态检测就乱。
   → 测试：`dev 树运行后真机 APPDATA 逐字节不变`（Task 11）、`F6 DSH_LAUNCHER_DATA 优先于 <root>\data`（Task 5）
4. **升级不能丢用户自定义配置** —— 旧 `DshLauncherDaemon_Config.ps1` 里的端口、DSH_HOME、打开方式必须迁移过去。现有 `New-ConfigFromTemplate` 是整体替换，**不满足**；需要按键合并。
   → 测试：`Merge-ConfigFromOld 按键合并`（Task 10，为 B3 的 Migrate.ps1 备好）
5. **托盘 JSON 里的 `daemonExe` 相对路径与旧版绝对路径都要能读** —— 用户手上可能还有 0.3.0 写下的绝对路径 JSON。
   → 测试：`daemonExe 相对路径解析`（Task 8）、`daemonExe 绝对路径兼容`（Task 8）

---

## 文件结构

**新建**

| 路径 | 职责 |
|---|---|
| `build/Check-Toolchain.ps1` | 检查 dotnet / csc / ps2exe 模块 / iscc 是否可用 |
| `build/components.json` | 组件清单（唯一真相） |
| `build/Build-Release.ps1` | 组装发行树 + 生成 `.iss` + 注入版本号 |
| `docs/path-rules.md` | R1/R2/R3 与数据目录规则的成文表述（PS 与 C# 两套实现的共同依据） |
| `scripts/tests/TestFramework.ps1` | 零依赖断言库 |
| `scripts/tests/Run-Tests.ps1` | PS 测试入口 |
| `scripts/tests/*.Tests.ps1` | PS 测试文件 |
| `src/shared/PathResolver.cs` | 共享 C# 路径解析（命名空间 `LauncherPaths`） |
| `src/launcher/tests/Tray.Tests.csproj` | 托盘 xUnit 测试项目 |
| `src/launcher/Tray/ShortcutSelfHeal.cs` | 托盘启动时的快捷方式自愈 |
| `src/tools/pathprobe/` | .NET 8 控制台：打印解析出的路径（供跨语言一致性测试） |

**移动（git mv，保留历史）**

| 从 | 到 |
|---|---|
| `DshLauncher/DshLauncher/*` | `src/launcher/*`（**拍平**，去掉双层嵌套） |
| `DshLauncher/build.cmd` `DshLauncher/DshLauncher.json` `DshLauncher/DshLauncher.sln` `DshLauncher/README.md` | `src/launcher/*` |
| `ConfigHost/src/*` | `src/confighost/*`（拍平） |
| `ConfigHost/wwwroot` `ConfigHost/default-config.ps1` `ConfigHost/build.cmd` `ConfigHost/README.md` | `src/confighost/*` |
| `ConfigHost/tests/*` | `src/confighost/tests/*` |
| `DshLauncherDaemon.ps1` | `src/daemon/DshLauncherDaemon.ps1` |
| `tools/test-page-logic.mjs` | `src/tools/test-page-logic.mjs` |
| `Install.cmd` `Fixed.cmd` `Initialization.cmd` `uninstall.cmd` | `scripts/*` |

**删除**（均为构建产物或陈旧副本，已在 `.gitignore` 内）

`DshLauncher/dist/`、`ConfigHost/DshConfigHost.exe`、`ConfigHost/*.dll`、`ConfigHost/defaults.json`、`ConfigHost/wwwroot/` 之外散落的 dll、`dsh-web-launcher-daemon/`（整棵发布副本树，B4 才正式退休，B2 先不动）。

**修改**

`.gitignore`、`src/launcher/build.cmd`、`src/confighost/build.cmd`、`src/launcher/DshLauncher.csproj`、`src/confighost/ConfigHost.csproj`、`src/confighost/tests/ConfigHost.Tests.csproj`、`src/tools/test-page-logic.mjs`、`scripts/_Common.ps1`、`scripts/Install.ps1`、`scripts/Fixed.ps1`、`scripts/Initialization.ps1`、`scripts/Uninstall.ps1`、`scripts/*.cmd`、`src/daemon/DshLauncherDaemon.ps1`、`src/launcher/Tray/*.cs`、`src/confighost/*.cs`。

---

### Task 1: 工具链检查器与 .gitignore

**Files:**
- Create: `build/Check-Toolchain.ps1`
- Modify: `.gitignore`

**Interfaces:**
- Consumes: 无
- Produces: `build/Check-Toolchain.ps1` 支持 `-RepoRoot <path>`（默认取脚本上级目录）与 `-Quiet`；退出码 0 = 全部就绪，1 = 有缺失。缺失时**每个**缺失项打印一行 `MISSING: <name> — <how to fix>`。

- [ ] **Step 1: 写失败的测试**

创建 `scripts/tests/TestFramework.ps1`（本任务只放最小骨架，Task 4 补全）：

```powershell
# scripts/tests/TestFramework.ps1
$script:Failures = New-Object System.Collections.ArrayList
$script:Assertions = 0

function Add-Failure {
    param([string] $Message)
    [void]$script:Failures.Add($Message)
    Write-Host ("  FAIL  " + $Message) -ForegroundColor Red
}

function Assert-True {
    param($Condition, [string] $Message)
    $script:Assertions++
    if (-not $Condition) { Add-Failure $Message }
}

function Assert-Equal {
    param($Expected, $Actual, [string] $Message)
    $script:Assertions++
    if ($Expected -ne $Actual) {
        Add-Failure ("{0}（期望 [{1}]，实际 [{2}]）" -f $Message, $Expected, $Actual)
    }
}

function Assert-Contains {
    param([string] $Haystack, [string] $Needle, [string] $Message)
    $script:Assertions++
    if ($Haystack -notlike ('*' + $Needle + '*')) {
        Add-Failure ("{0}（未找到 [{1}]）" -f $Message, $Needle)
    }
}
```

> **`Assert-Contains` 必须在骨架里**（T1 实测发现）：Task 1 自己的测试下一步就要用它，
> 若留到 Task 4 才定义，这条断言会**静默失效**（`Assert-Contains` 未定义 → 调用报错或空转），
> 测试看起来仍绿但什么都没验。

创建 `scripts/tests/Toolchain.Tests.ps1`：

```powershell
. (Join-Path $PSScriptRoot 'TestFramework.ps1')

$repo = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
$checker = Join-Path $repo 'build\Check-Toolchain.ps1'

# 注意：检查器探的是**机器全局**的 dotnet / csc / ps2exe —— 它们在任何开发机上都存在，
# 所以不能断言"MISSING: dotnet"。能稳定断言的是 iscc：它装在仓库内 tools\innosetup\，
# 一个空仓库必然没有。

# ⚠️ 必须先断言检查器存在，再调用它（T1 实测发现）：
# `& <不存在的脚本>` 抛 CommandNotFoundException，会**中断 try 块**却不记录任何失败，
# 于是 $script:Failures.Count 仍是 0，红阶段假绿（实际 exit 0）。
$exists = Test-Path -LiteralPath $checker
Assert-True $exists 'build\Check-Toolchain.ps1 必须存在'
if (-not $exists) { return }

$fake = Join-Path $env:TEMP ('dsh-fake-repo-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Force -Path $fake | Out-Null
try {
    $out = & $checker -RepoRoot $fake -Quiet 2>&1
    Assert-Equal 1 $LASTEXITCODE '空仓库缺 iscc，退出码必须是 1'
    Assert-Contains ($out -join "`n") 'MISSING: iscc' '必须报出 iscc 缺失'
    # 全局工具存在时不该被误报为缺失（本机实测 dotnet / csc / ps2exe 都在）
    if (Get-Command dotnet -ErrorAction SilentlyContinue) {
        Assert-True (($out -join "`n") -notmatch 'MISSING: dotnet') 'dotnet 存在时不得报缺失'
    }
} finally {
    Remove-Item -LiteralPath $fake -Recurse -Force -ErrorAction SilentlyContinue
}
```

- [ ] **Step 2: 运行测试，确认失败**

**Task 4 之前还没有 `Run-Tests.ps1`**，所以本任务用这条临时命令跑单文件：

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -Command ". .\scripts\tests\TestFramework.ps1; . .\scripts\tests\Toolchain.Tests.ps1; if($script:Failures.Count){exit 1}"
```

Expected: FAIL —— `build\Check-Toolchain.ps1` 不存在（脚本报错退出 1）

> 从 Task 4 起，所有任务统一用
> `powershell -NoProfile -ExecutionPolicy Bypass -File scripts\tests\Run-Tests.ps1 [-Filter <名字>]`。

- [ ] **Step 3: 实现 `build/Check-Toolchain.ps1`**

要点：
- 逐项检查并累积缺失项，**不提前退出**（一次报全）：
  - `dotnet`：`Get-Command dotnet` 或 `C:\Program Files\dotnet\dotnet.exe`；缺失提示 `MISSING: dotnet — install .NET 8+ SDK`
  - `csc`：`C:\Windows\Microsoft.NET\Framework64\v4.0.30319\csc.exe`；缺失提示 `MISSING: csc — install .NET Framework 4.x`
  - `ps2exe`：`Get-Module -ListAvailable ps2exe`；缺失提示 `MISSING: ps2exe — Install-Module ps2exe`
  - `iscc`：`<RepoRoot>\tools\innosetup\ISCC.exe`；缺失提示 `MISSING: iscc — run: build\Install-InnoSetup.ps1`（该脚本在 B3 计划里，本任务只留提示文字）
- `-Quiet` 时不打印 OK 行，只打印 MISSING 行。
- 结尾：有缺失则 `exit 1`，否则 `exit 0`。

- [ ] **Step 4: 运行测试，确认通过**

Run: 上面那条 `powershell -NoProfile -ExecutionPolicy Bypass -Command ". .\scripts\tests\TestFramework.ps1; . .\scripts\tests\Toolchain.Tests.ps1; if($script:Failures.Count){exit 1}"`
Expected: 退出码 0，无 FAIL 行

- [ ] **Step 5: 在真实仓库上跑一次，确认报告准确**

Run: `powershell -NoProfile -ExecutionPolicy Bypass -File build\Check-Toolchain.ps1`
Expected: 打印 dotnet / csc / ps2exe 三项 OK，一行 `MISSING: iscc — ...`，退出码 1

- [ ] **Step 6: 更新 `.gitignore`**

**追加**（新的构建产物路径）：

```
# 重构后的构建产物
dist/
tools/innosetup/
```

**改写**（旧路径已随 Task 2 失效的条目——留着会让新产物被误提交）：

| 旧条目 | 改成 |
|---|---|
| `DshLauncher/dist/` | `src/launcher/dist/` |
| `DshLauncher/DshLauncher.json` | `src/launcher/DshLauncher.json` |
| `ConfigHost/defaults.json` | `src/confighost/defaults.json` |
| `ConfigHost/DshConfigHost.exe` | `src/confighost/DshConfigHost.exe` |
| `ConfigHost/*.dll` | `src/confighost/*.dll` |
| `autostart/*.lnk` | `src/launcher/*.lnk` |

**新增**（新布局下会出现在仓库里的运行产物）：

```
# 新布局的运行产物
src/daemon/DshLauncherDaemon.exe
DshLauncherDaemon.lnk
DshLauncher.lnk
```

> `DshLauncherDaemon.lnk` 是根目录的 daemon 启动入口，`Install.ps1` 会创建它；
> `DshLauncher.lnk` 同理。两者都在仓库根（dev 树是 `dist\dev-install\`，
> 但脚本也允许直接在源码树跑一次 Install 做调试）。

> `bin/` 与 `obj/` 条目已存在且能覆盖 `src/**/bin|obj`，保持即可。
> `DshLauncherDaemon.exe`（仓库根）条目保持——Task 2 后它移到 `src/daemon/`，届时再加 `src/daemon/DshLauncherDaemon.exe`。

- [ ] **Step 7: Commit**

```bash
git add build/Check-Toolchain.ps1 scripts/tests/TestFramework.ps1 scripts/tests/Toolchain.Tests.ps1 .gitignore
git commit -m "build: add toolchain checker and PS test skeleton"
```

---

### Task 2: 目录归位与三条构建链输出到 dev 树

**Files:**
- Move: 见「文件结构 → 移动」表
- Create: `src/daemon/build.cmd`
- Modify: `src/launcher/build.cmd`、`src/confighost/build.cmd`、`src/launcher/DshLauncher.csproj`、`src/confighost/ConfigHost.csproj`、`src/tools/test-page-logic.mjs`、`scripts/*.cmd`

**Interfaces:**
- Consumes: Task 1 的 `build/Check-Toolchain.ps1`
- Produces:
  - `src/launcher/build.cmd` 输出 `<repo>\dist\dev-install\launcher\DshLauncher.exe`
  - `src/confighost/build.cmd` 输出 `<repo>\dist\dev-install\confighost\DshConfigHost.exe` + 6 个 dll
  - `src/daemon/build.cmd` 输出 `<repo>\dist\dev-install\daemon\DshLauncherDaemon.exe`
  - 三个 build.cmd 全部接受可选参数 `-Out <dir>`（默认 `..\..\dist\dev-install\<component>`），供发行组装复用

- [ ] **Step 1: 写失败的测试**

创建 `scripts/tests/Layout.Tests.ps1`：

```powershell
. (Join-Path $PSScriptRoot 'TestFramework.ps1')

$repo = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path

# 源码树归位后，这些路径必须存在
foreach ($p in @(
    'src\launcher\DshLauncher.csproj',
    'src\launcher\Program.cs',
    'src\launcher\Tray\TrayConfig.cs',
    'src\launcher\build.cmd',
    'src\confighost\ConfigHost.csproj',
    'src\confighost\AppEnv.cs',
    'src\confighost\wwwroot\app.js',
    'src\confighost\tests\ConfigHost.Tests.csproj',
    'src\daemon\DshLauncherDaemon.ps1',
    'src\daemon\build.cmd',
    'src\tools\test-page-logic.mjs',
    'scripts\Install.cmd',
    'scripts\Fixed.cmd',
    'scripts\Initialization.cmd',
    'scripts\uninstall.cmd'
)) {
    Assert-True (Test-Path -LiteralPath (Join-Path $repo $p)) ("源码树归位后必须存在 " + $p)
}

# 旧的顶层入口必须消失
foreach ($p in @('DshLauncher', 'ConfigHost', 'Install.cmd', 'Fixed.cmd', 'Initialization.cmd', 'uninstall.cmd', 'DshLauncherDaemon.ps1')) {
    Assert-True (-not (Test-Path -LiteralPath (Join-Path $repo $p))) ("旧路径必须不再存在: " + $p)
}

# .cmd 必须纯 ASCII（批处理按控制台代码页解析中文）
foreach ($p in @('scripts\Install.cmd', 'scripts\Fixed.cmd', 'scripts\Initialization.cmd', 'scripts\uninstall.cmd')) {
    $bytes = [System.IO.File]::ReadAllBytes((Join-Path $repo $p))
    $hasHigh = $false
    foreach ($b in $bytes) { if ($b -gt 127) { $hasHigh = $true; break } }
    Assert-True (-not $hasHigh) ($p + ' 必须保持纯 ASCII')
}
```

- [ ] **Step 2: 运行测试，确认失败**

Run: `powershell -NoProfile -ExecutionPolicy Bypass -Command ". .\scripts\tests\TestFramework.ps1; . .\scripts\tests\Layout.Tests.ps1; if($script:Failures.Count){exit 1}"`
Expected: FAIL —— 多个"必须存在"断言失败

- [ ] **Step 3: 用 git mv 归位目录**

```bash
mkdir -p src/launcher src/confighost src/daemon src/tools src/shared
git mv DshLauncher/DshLauncher/Program.cs        src/launcher/Program.cs
git mv DshLauncher/DshLauncher/Properties        src/launcher/Properties
git mv DshLauncher/DshLauncher/Tray              src/launcher/Tray
git mv DshLauncher/DshLauncher/DshLauncher.csproj src/launcher/DshLauncher.csproj
git mv DshLauncher/build.cmd                     src/launcher/build.cmd
git mv DshLauncher/DshLauncher.json              src/launcher/DshLauncher.json
git mv DshLauncher/DshLauncher.sln               src/launcher/DshLauncher.sln
git mv DshLauncher/README.md                     src/launcher/README.md

git mv ConfigHost/src/AppEnv.cs                  src/confighost/AppEnv.cs
git mv ConfigHost/src/ConfigEditor.cs            src/confighost/ConfigEditor.cs
git mv ConfigHost/src/ConfigHost.csproj          src/confighost/ConfigHost.csproj
git mv ConfigHost/src/DaemonController.cs        src/confighost/DaemonController.cs
git mv ConfigHost/src/EdgeAppDetector.cs         src/confighost/EdgeAppDetector.cs
git mv ConfigHost/src/FolderTarget.cs            src/confighost/FolderTarget.cs
git mv ConfigHost/src/HostBridge.cs              src/confighost/HostBridge.cs
git mv ConfigHost/src/HostWindow.cs              src/confighost/HostWindow.cs
git mv ConfigHost/src/PageTest.cs                src/confighost/PageTest.cs
git mv ConfigHost/src/Program.cs                 src/confighost/Program.cs
git mv ConfigHost/src/RestartFlow.cs             src/confighost/RestartFlow.cs
git mv ConfigHost/src/SelfTest.cs                src/confighost/SelfTest.cs
git mv ConfigHost/src/StartupManager.cs          src/confighost/StartupManager.cs
git mv ConfigHost/wwwroot                        src/confighost/wwwroot
git mv ConfigHost/tests                          src/confighost/tests
git mv ConfigHost/default-config.ps1             src/confighost/default-config.ps1
git mv ConfigHost/build.cmd                      src/confighost/build.cmd
git mv ConfigHost/README.md                      src/confighost/README.md

git mv DshLauncherDaemon.ps1                     src/daemon/DshLauncherDaemon.ps1
git mv tools/test-page-logic.mjs                 src/tools/test-page-logic.mjs
git mv autostart/LaunchDshLauncherDaemon.vbs     src/launcher/LaunchDshLauncherDaemon.vbs

git mv Install.cmd                               scripts/Install.cmd
git mv Fixed.cmd                                 scripts/Fixed.cmd
git mv Initialization.cmd                        scripts/Initialization.cmd
git mv uninstall.cmd                             scripts/uninstall.cmd
```

删除空的 `DshLauncher/`、`ConfigHost/` 残留目录（`git mv` 后应为空目录，git 不跟踪空目录，用 `rmdir` 清理）。

> **`DshLauncher/DshLauncher.json` 不搬**：它在 `.gitignore` 里（`DshLauncher/DshLauncher.json`），是本机运行时产物、从未入库。新布局里托盘 JSON 住在**数据目录**，由 `scripts/Install.ps1` 首次运行时创建。删掉工作区里那份本地文件即可（Step 6 会把 `.gitignore` 条目改成 `src/launcher/DshLauncher.json`）。

- [ ] **Step 4: 改 `src/launcher/build.cmd` 的路径与输出**

改这几处（其余不动）：

```bat
rem 原来：set ROOT=%~dp0  → 一级是 DshLauncher，两级是仓库根
rem 现在：src\launcher\build.cmd，上两级是仓库根
set ROOT=%~dp0
if "%ROOT:~-1%"=="\" set ROOT=%ROOT:~0,-1%
set REPO=%ROOT%\..\..
set ICO=%REPO%\assets\DshLauncher.ico
set ICO_LIGHT=%REPO%\assets\DshLauncher_light.ico
set PROJDIR=%ROOT%
rem 输出目录：默认 <repo>\dist\dev-install\launcher
set OUT=%ROOT%\..\..\dist\dev-install\launcher
```

- 把 `:26` 的 `if not exist "%ROOT%\dist" mkdir "%ROOT%\dist"` 改成 `if not exist "%OUT%" mkdir "%OUT%"`。
- 把 `:43` 的版本文件生成 `> "%ROOT%\dist\VersionInfo.cs"` 改成 `> "%OUT%\VersionInfo.cs"`。
- **把 `:79` 的 csc 源文件列表里的 `"%ROOT%\dist\VersionInfo.cs"` 改成 `"%OUT%\VersionInfo.cs"`**
  （**易漏**：`:43` 生成到哪里、`:79` 就必须从哪里读。只改 `:43` 不改 `:79`，
  csc 会报 `error CS2001: Source file '...\dist\VersionInfo.cs' could not be found`）。
- 把 `:65` 的 `/out:"%ROOT%\dist\DshLauncher.exe"` 改成 `/out:"%OUT%\DshLauncher.exe"`。
- 把 `:98` 的 `icacls "%ROOT%\dist\DshLauncher.exe"` 改成 `icacls "%OUT%\DshLauncher.exe"`。
- 把 `:100` 的 `echo Built %ROOT%\dist\DshLauncher.exe` 改成 `echo Built %OUT%\DshLauncher.exe`。
- **`%PROJDIR%` 下的源文件列表不变**（拍平后 `Program.cs`、`Tray\*.cs`、`Properties\Resources.Designer.cs` 相对 `%PROJDIR%` 的位置没变）。

> 验收方式：改完后 grep 一遍 `build.cmd` 里的 `dist`，**应当只剩 `%OUT%` 定义那一处**引用 `dist`。
> `Select-String -Path src\launcher\build.cmd -Pattern 'dist'` 的结果里不该有 `%ROOT%\dist`。

- [ ] **Step 5: 改 `src/launcher/DshLauncher.csproj` 的 OutputPath**

```xml
<OutputPath>..\..\dist\dev-install\launcher\</OutputPath>
```
（原来是 `..\dist\`）

> 该 csproj 只用于 IDE 浏览；真正的编译走 `build.cmd` 的 `csc.exe`。两处输出目录要一致。

- [ ] **Step 6: 改 `src/confighost/build.cmd`**

**不要把 `OUT`（publish 目录）和 staging 目录混成一个** —— 那会变成 `copy X X`
（"cannot be copied onto itself"），而且 `dotnet publish -o` 会把 `deps.json` / `runtimes\`
直接写进 dev 树。**两个变量分开**：

```bat
rem publish 中间产物目录（保持原样，别指向 dev 树）
set PUB=src\bin\Release\publish
rem 最终 staging 目录（dev 树）
set DEST=..\..\dist\dev-install\confighost
```

改动点：
- `:11` 的 `set OUT=src\bin\Release\publish` **改名为** `set PUB=src\bin\Release\publish`（值不变）。
- `dotnet publish ... -o "%OUT%"` → `-o "%PUB%"`（`:24-27` 那三行里的 `%OUT%` 全部换成 `%PUB%`）。
- `:14-21` 的"删陈旧 framework-dependent 输出"仍针对 `%PUB%`，不变。
- `:31-37` 的 8 行 staging：`copy /y "%OUT%\<file>" "<file>"` 改成
  `copy /y "%PUB%\<file>" "%DEST%\<file>"`（**目标必须是 `%DEST%`**）。
- `:42` 的字节数报告改为报 `%DEST%` 里的文件。
- 追加 `wwwroot` 与 `default-config.ps1` 的 staging（`wwwroot` 是发布源，不复制会缺页面）：

```bat
if not exist "%DEST%" mkdir "%DEST%"
xcopy /y /i /e "%ROOT%wwwroot" "%DEST%\wwwroot" >nul
copy /y "%ROOT%default-config.ps1" "%DEST%\default-config.ps1" >nul
```

> **`%ROOT%` 在这个文件里是什么要看清**：原文件用 `%~dp0` 推导，
> 拍平后 `build.cmd` 与源码同级（`src\confighost\`），所以 `%ROOT%` 就是 `src\confighost\`。
> 原文件里若没有定义 `%REPO%`，**不要凭空引用它** —— 用 `..\..` 相对路径即可。

- [ ] **Step 7: 新建 `src/daemon/build.cmd`**

纯 ASCII。用已注册的 PS2EXE 模块。

**必须处理两个失败模式**（都是审查实测出来的）：

1. **PS2EXE 编译失败时 `powershell -Command` 仍退出 0**：`Invoke-PS2EXE` 内部用
   `Write-Error -ErrorAction Continue` 报编译错误，所以进程退出码是 0，
   `if errorlevel 1` **永远不会触发** → 脚本会对着旧 EXE 打印 "Built"。
   **必须改成编译后检查产物是否存在且比源文件新**。
2. **必须带 `-noError`**：无窗口宿主里出现未处理错误会弹 MessageBox，
   开机自启时会卡住一个不可见的对话框。现有 README 的编译命令里就有 `-noError`。

```bat
@echo off
setlocal
set ROOT=%~dp0
if "%ROOT:~-1%"=="\" set ROOT=%ROOT:~0,-1%
set OUT=%ROOT%\..\..\dist\dev-install\daemon
set SRC=%ROOT%\DshLauncherDaemon.ps1
set EXE=%OUT%\DshLauncherDaemon.exe
set VERSION=0.3.0

if not exist "%OUT%" mkdir "%OUT%"
rem 删掉旧产物：否则编译失败时下面的存在性检查会对着旧文件通过
if exist "%EXE%" del /q "%EXE%"

powershell -NoProfile -ExecutionPolicy Bypass -Command ^
  "$ErrorActionPreference='Stop'; Import-Module ps2exe -ErrorAction Stop; Invoke-PS2EXE -inputFile '%SRC%' -outputFile '%EXE%' -noConsole -noError -version %VERSION%"

rem PS2EXE 的编译错误不会让 powershell 返回非 0，所以只能检查产物
if not exist "%EXE%" (
  echo BUILD FAILED - no output exe produced 1>&2
  exit /b 1
)

icacls "%EXE%" /setintegritylevel Medium >nul 2>&1
echo Built %EXE%
endlocal
```

> **`-noConsole` 的副作用（实测确认，影响 Task 5 的验证方式）**：
> PS2EXE 的 `-noConsole` 宿主把脚本的**每一个输出对象变成 MessageBox**
> （`ps2exe.ps1` 里 `colOutput.DataAdded` → `ui.WriteLine`）。
> 所以 daemon 的 `-PrintPaths` **绝不能写 stdout**——那会弹出对话框并挂住进程。
> 这就是 Task 5 里 `-PrintPaths` 必须支持 `-OutFile` 的原因。
> 另外：**不能用 `powershell -File <exe>` 调用 EXE**（`-File` 只接受 `.ps1`），
> 必须直接 `& <exe> -Args`。

> `icacls /setintegritylevel Medium` 是**必须的**：低完整性标签会让托盘图标静默注册失败（见 `src/launcher/build.cmd` 的注释）。daemon 由低完整性进程编译时同样会继承该标签。

- [ ] **Step 8: 改 4 个 `.cmd` 的脚本定位**

`scripts/Install.cmd`：`set "PS1=%~dp0scripts\Install.ps1"` → `set "PS1=%~dp0Install.ps1"`。
`scripts/Fixed.cmd`、`scripts/Initialization.cmd`、`scripts/uninstall.cmd` 同理。

同时更新各 `.cmd` 注释里"logic lives in scripts\X.ps1"的措辞为"logic lives in X.ps1 (next to this file)"。

- [ ] **Step 9: 改 `src/launcher/LaunchDshLauncherDaemon.vbs` 的相对路径**

VBS 用**相对于自身**的路径找 daemon，搬目录后仍然有效——但新布局下 daemon 在 `daemon\` 子目录：

```vbs
exePath   = fso.BuildPath(scriptDir, "..\daemon\DshLauncherDaemon.exe")
```

（原值是 `"..\DshLauncherDaemon.exe"`。）同时把文件头注释里的 `Resides in <project>\autostart\ and targets ..\DshLauncherDaemon.exe` 改成 `Resides in <install>\launcher\ and targets ..\daemon\DshLauncherDaemon.exe`。

- [ ] **Step 10: 修三个工程文件的相对路径**

拍平后目录层级变了，这三个文件里的相对路径会失效：

1. `src/confighost/ConfigHost.csproj`：
   `<Content Include="..\wwwroot\**" LinkBase="wwwroot" CopyToOutputDirectory="PreserveNewest" />`
   → `<Content Include="wwwroot\**" LinkBase="wwwroot" CopyToOutputDirectory="PreserveNewest" />`
   （`wwwroot` 现在与 csproj 同级。）
   同时**把 wwwroot 从默认 glob 里排除**，避免被当成 `None` 项重复收录：
   ```xml
   <ItemGroup>
     <None Remove="wwwroot\**" />
     <Content Remove="wwwroot\**" />
     <Content Include="wwwroot\**" LinkBase="wwwroot" CopyToOutputDirectory="PreserveNewest" />
   </ItemGroup>
   ```
2. `src/confighost/tests/ConfigHost.Tests.csproj`：
   `<Compile Include="..\src\ConfigEditor.cs" Link="ConfigEditor.cs" />` → `<Compile Include="..\ConfigEditor.cs" Link="ConfigEditor.cs" />`
   `<Compile Include="..\src\FolderTarget.cs" Link="FolderTarget.cs" />` → `<Compile Include="..\FolderTarget.cs" Link="FolderTarget.cs" />`
3. `src/launcher/DshLauncher.csproj`：
   - `Project(...) = "DshLauncher", "DshLauncher\DshLauncher.csproj", "{...}"`（在 `.sln` 里）→ `"DshLauncher.csproj"`
   - **`<None Include="..\DshLauncher.json">` 必须删掉**：它指向的文件从未入库（`.gitignore` 里有），
     拍平后更是指向不存在的位置。托盘 JSON 现在住数据目录，由 `Install.ps1` 运行时创建，
     不需要作为工程项存在。

> 漏改第 1 条的后果特别隐蔽：`dotnet publish` 不再把 `wwwroot` 带进产物，
> 而 `HostWindow.cs` / `PageTest.cs` 从 `AppContext.BaseDirectory` 找 `wwwroot\` ——
> 结果是配置窗口打开后页面全白，而编译**不报错**。

- [ ] **Step 11: 改 `src/tools/test-page-logic.mjs` 的 app.js 路径**

```js
const APP = path.join(ROOT, 'src', 'confighost', 'wwwroot', 'app.js');
```

- [ ] **Step 12: 运行测试，确认通过**

Run: `powershell -NoProfile -ExecutionPolicy Bypass -Command ". .\scripts\tests\TestFramework.ps1; . .\scripts\tests\Layout.Tests.ps1; if($script:Failures.Count){exit 1}"`
Expected: 退出码 0

- [ ] **Step 13: 三条构建链全绿，且产物落在 dev 树**

```bash
cd src/launcher   && build.cmd
cd ../confighost && build.cmd
cd ../daemon     && build.cmd
cd ../..
```

Expected:
- `dist\dev-install\launcher\DshLauncher.exe` 存在
- `dist\dev-install\confighost\DshConfigHost.exe` + `WebView2Loader.dll` 等 6 个 dll + `wwwroot\app.js` + `default-config.ps1` 存在
- `dist\dev-install\daemon\DshLauncherDaemon.exe` 存在
- `powershell -NoProfile -File dist\dev-install\daemon\DshLauncherDaemon.exe` 不报"找不到模块"（PS2EXE 模块可用性验证）
- **`dist\dev-install\confighost\wwwroot\index.html` 存在**（验证 Step 10 第 1 条改对了）

- [ ] **Step 14: 现有测试仍然通过**

```bash
node --test src/tools/test-page-logic.mjs
dotnet test src/confighost/tests/ConfigHost.Tests.csproj
```
Expected: 两边全绿（此时**尚未**改路径行为，只是搬了位置）

- [ ] **Step 15: Commit**

```bash
git add -A
git commit -m "refactor: flatten source tree into src/{launcher,confighost,daemon,tools}"
```

---

### Task 3: 组件清单与发行组装器

**Files:**
- Create: `build/components.json`
- Create: `build/Build-Release.ps1`
- Create: `scripts/tests/BuildRelease.Tests.ps1`

**Interfaces:**
- Consumes: Task 2 的新目录布局
- Produces:
  - `build/components.json` 结构：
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
  - `build/Build-Release.ps1` 支持 `-Out <dir>`（默认 `<repo>\dist\release`）、`-Version <v>`（默认取 manifest）、`-SkipPlugins`。
    **产物**：组装出与发行布局同构的目录树（`launcher\` `confighost\` `daemon\` `plugins\` `log\`），并把版本号注入到 4 处。

- [ ] **Step 1: 写失败的测试**

创建 `scripts/tests/BuildRelease.Tests.ps1`：

```powershell
. (Join-Path $PSScriptRoot 'TestFramework.ps1')

$repo = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
$out = Join-Path $env:TEMP ('dsh-rel-' + [guid]::NewGuid().ToString('N'))
try {
    # 前置：发行树是从 dev 树的构建产物组装的，所以先确保 dev 树存在。
    # 全新 clone / CI 上 dist\dev-install\ 是空的 —— 不先构建，这个测试永远红。
    foreach ($b in @('src\launcher\build.cmd', 'src\confighost\build.cmd', 'src\daemon\build.cmd')) {
        $cmd = Join-Path $repo $b
        Assert-True (Test-Path -LiteralPath $cmd) ('构建脚本必须存在: ' + $b)
        & cmd /c "`"$cmd`""
        Assert-Equal 0 $LASTEXITCODE ('构建失败: ' + $b)
    }

    & (Join-Path $repo 'build\Build-Release.ps1') -Out $out -SkipPlugins 2>&1 | Out-Null
    Assert-Equal 0 $LASTEXITCODE 'Build-Release.ps1 必须成功退出'

    # 发行树的结构
    foreach ($p in @('launcher\DshLauncher.exe', 'confighost\DshConfigHost.exe',
                     'daemon\DshLauncherDaemon.exe', 'log')) {
        Assert-True (Test-Path -LiteralPath (Join-Path $out $p)) ('发行树必须含 ' + $p)
    }
    # 发行树**不得**有 data\ 目录 —— 它的存在就是"这是 dev 树"的标记
    Assert-True (-not (Test-Path -LiteralPath (Join-Path $out 'data'))) '发行树不得含 data\ 目录'
    # 发行树不得有 scripts\ 目录
    Assert-True (-not (Test-Path -LiteralPath (Join-Path $out 'scripts'))) '发行树不得含 scripts\ 目录'
    # 发行树不得有 autostart\ 目录
    Assert-True (-not (Test-Path -LiteralPath (Join-Path $out 'autostart'))) '发行树不得含 autostart\ 目录'

    # 版本号注入：**发行树里的副本**必须带 manifest 的版本号
    # （不要断言源码树 —— 注入刻意不改源码树，那样断言等于什么都没测）
    $relDaemon = Join-Path $out 'daemon\DshLauncherDaemon.exe'
    Assert-True (Test-Path -LiteralPath $relDaemon) '发行树必须有 daemon exe'
    # exe 无法直接读版本字符串，改查构建元数据文件
    $verFile = Join-Path $out '..\release-meta\version.txt'
    Assert-True (Test-Path -LiteralPath $verFile) '必须产出 dist\release-meta\version.txt'
    Assert-Equal '0.3.0' (Get-Content -LiteralPath $verFile -Raw).Trim() 'version.txt 必须等于 manifest 版本'

    # 版本注入的可验证形式：发行树旁的 tray-build.cmd 里 VERSION 必须是 manifest 版本
    $trayBuild = Join-Path $out '..\release-meta\tray-build.cmd'
    Assert-True (Test-Path -LiteralPath $trayBuild) '必须产出 tray-build.cmd'
    Assert-Contains (Get-Content -LiteralPath $trayBuild -Raw) '0.3.0.0' 'tray-build.cmd 必须含 4 段版本号'
} finally {
    Remove-Item -LiteralPath $out -Recurse -Force -ErrorAction SilentlyContinue
}
```

- [ ] **Step 2: 运行测试，确认失败**

Run: `powershell -NoProfile -ExecutionPolicy Bypass -Command ". .\scripts\tests\TestFramework.ps1; . .\scripts\tests\BuildRelease.Tests.ps1; if($script:Failures.Count){exit 1}"`
Expected: FAIL —— `build\Build-Release.ps1` 不存在

- [ ] **Step 3: 写 `build/components.json`**

按上面 Interfaces 的结构写入。`appId` 用一个固定 GUID（**必须固定**，Inno 的 `AppId` 靠它识别"已安装"）。
`version` 填当前版本 `0.3.0`（B3 计划会把它提到 0.4.0）。

- [ ] **Step 4: 实现 `build/Build-Release.ps1`**

要点：
- 读 `build/components.json`（`Get-Content -Raw | ConvertFrom-Json`）。
- 组件的**运行物来源**：
  - `launcher` ← `dist\dev-install\launcher\`（Task 2 的构建产物）
  - `confighost` ← `dist\dev-install\confighost\`
  - `daemon` ← `dist\dev-install\daemon\`
  - `plugins` ← `plugins\dsh-get-token-url\`（submodule，未初始化则报 WARN 并跳过）
  - **即：Build-Release 把 dev 树的构建产物组装成发行树**。dev 树是构建中间态，发行树是交付态。
- 复制 `launcher\` 下的两个 `.lnk` 源文件与 VBS 到发行树的 `launcher\`。
- 建空的 `log\` 目录。
- **注入版本号**（4 处）：
  1. daemon：读 `src\daemon\DshLauncherDaemon.ps1`，正则把 `$script:DAEMON_VERSION = '...'` 改成 manifest 的版本，**写到发行树的 `daemon\` 副本**（不改源码树）。
  2. 托盘：读 `src\launcher\build.cmd`，把 `set VERSION=x.y.z.w` 改成 manifest 版本 + `.0`（4 段），写到发行树旁的一个 `build.cmd` 副本里（发行树不含 build.cmd，改为写到 `dist\release-meta\tray-build.cmd` 供复现）。
  3. ConfigHost：`dotnet publish src\confighost\ConfigHost.csproj -c Release -r win-x64 --self-contained true /p:PublishSingleFile=true /p:EnableCompressionInSingleFile=true /p:Version=<v>` —— **本任务不重新编译**，只检查已存在的 `dist\dev-install\confighost\DshConfigHost.exe`；版本注入留给 `src/confighost/build.cmd`（Task 2 已建立发布链，本任务改为在 `build.cmd` 里加 `/p:Version=%VERSION%`，版本号从 `components.json` 读）。
  4. 写 `dist\release-meta\version.txt`（给 B3 的 `.iss` 生成器读）。
- `-SkipPlugins` 时跳过 plugins 组件并在结尾打印一行 WARN（submodule 未初始化时也这样处理）。
- **绝不**在发行树里创建 `data\` 或 `scripts\`。
- **`uninstall.exe` 的产出**：B3 的 `.iss` 会把 `dist\release\uninstall.exe` 当 `[Files]` 的源，
  所以 `Build-Release.ps1` 必须在发行树根放一个占位实现，否则 iscc 编译直接失败。
  本任务的做法（**不引入卸载逻辑**，只保证文件存在且可执行）：
  ```powershell
  # uninstall.exe 的真实实现在 B3（.NET 8 载体 + 内嵌 Uninstall.ps1）。
  # B2 阶段只放一个占位，保证发行树结构完整、B3 的 .iss 能编译。
  # 占位体必须能被识别：运行时不做事，只打印一句提示并退出 1。
  $uninstSrc = Join-Path $repo 'src\uninstaller'
  if (Test-Path -LiteralPath $uninstSrc -PathType Container) {
      # B3 已建好载体项目：发布它
      & dotnet publish (Join-Path $uninstSrc 'Uninstaller.csproj') -c Release -r win-x64 `
          --self-contained true /p:PublishSingleFile=true `
          -o (Join-Path $Out '_uninst') | Out-Null
      Copy-Item -LiteralPath (Join-Path $Out '_uninst\uninstall.exe') -Destination (Join-Path $Out 'uninstall.exe') -Force
      Remove-Item -LiteralPath (Join-Path $Out '_uninst') -Recurse -Force -ErrorAction SilentlyContinue
  } else {
      # B2 阶段：写一个说明性占位（不是 .exe，而是让 .iss 的 Source 存在）
      Write-Warning '未找到 src\uninstaller，发行树里的 uninstall.exe 是占位（B3 会替换）'
      Set-Content -LiteralPath (Join-Path $Out 'uninstall.exe.placeholder') -Value 'B3 builds the real uninstall.exe' -Encoding ASCII
  }
  ```
  **B3 的 Task 4 必须在 `[Files]` 引用它之前把 `src/uninstaller/` 建好**，
  并把 `Build-Release.ps1` 的这段从"占位"切成"真实发布"（判据就是目录是否存在，
  不需要改脚本）。

  > 审查发现的原始问题：B3 计划里 `[Files]` 引用 `dist\release\uninstall.exe`、
  > Task 7 断言它存在，但 B0–B2 的 `Build-Release.ps1` 完全不知道它的存在，
  > 也没有任何任务负责产出它 —— iscc 会在 Source 缺失时报错。
  > 上面的判据式处理把责任划清楚：**B3 建项目，B2 的脚本自动接管**。

- [ ] **Step 5: 让 `src/confighost/build.cmd` 从 manifest 读版本号**

在 `src/confighost/build.cmd` 顶部加：

```bat
set MANIFEST=%ROOT%\..\..\build\components.json
for /f "usebackq delims=" %%v in (`powershell -NoProfile -Command "(Get-Content -Raw '%MANIFEST%' | ConvertFrom-Json).version"`) do set VERSION=%%v
```
并把 `dotnet publish` 命令加上 `/p:Version=%VERSION%`。

- [ ] **Step 6: 运行测试，确认通过**

Run: `powershell -NoProfile -ExecutionPolicy Bypass -Command ". .\scripts\tests\TestFramework.ps1; . .\scripts\tests\BuildRelease.Tests.ps1; if($script:Failures.Count){exit 1}"`
Expected: 退出码 0

- [ ] **Step 7: Commit**

```bash
git add build/components.json build/Build-Release.ps1 scripts/tests/BuildRelease.Tests.ps1 src/confighost/build.cmd
git commit -m "build: add component manifest and release assembler"
```

---

### Task 4: PowerShell 测试基座

**Files:**
- Create: `scripts/tests/TestFramework.ps1`（补全）
- Create: `scripts/tests/Run-Tests.ps1`
- Create: `scripts/tests/Framework.Tests.ps1`

**Interfaces:**
- Consumes: Task 1 的 `TestFramework.ps1` 骨架
- Produces:
  - `scripts/tests/TestFramework.ps1` 提供：`Assert-True`、`Assert-False`、`Assert-Equal`、`Assert-FileExists`、`Assert-FileNotExists`、`Assert-Contains`、`Assert-Throws`、`New-TestDir`、`Remove-TestDir`、`Get-TestSummary`
  - `scripts/tests/Run-Tests.ps1` 运行同目录下所有 `*.Tests.ps1`，打印每个文件的通过/失败数，**任一失败则退出码 1**；无测试文件时退出码 0。

- [ ] **Step 1: 写失败的测试**

创建 `scripts/tests/Framework.Tests.ps1`：

```powershell
. (Join-Path $PSScriptRoot 'TestFramework.ps1')

# 断言本身要能被发现"失败"，否则测试基座坏了也看不出来
$before = $script:Failures.Count
Assert-Equal 1 2 '故意失败：基座必须能记录失败'
Assert-Equal 1 $script:Failures.Count '必须恰好记录一条失败'
$script:Failures.Clear()

Assert-True $true 'true 必须通过'
Assert-False $false 'false 必须失败'
Assert-False $true 'Assert-False 对 true 必须失败'
$script:Failures.Clear()

Assert-Equal 'C:\a\b' 'c:\A\B' '字符串比较必须大小写不敏感（Windows 路径）'
Assert-Contains 'hello world' 'lo wo' 'Assert-Contains 必须命中子串'
$script:Failures.Clear()

$d = New-TestDir -Prefix 'dsh-fw'
Assert-True (Test-Path -LiteralPath $d) 'New-TestDir 必须建出目录'
Set-Content -LiteralPath (Join-Path $d 'x.txt') -Value 'hi' -Encoding UTF8
Assert-FileExists (Join-Path $d 'x.txt') 'Assert-FileExists 必须命中'
Assert-FileNotExists (Join-Path $d 'nope.txt') 'Assert-FileNotExists 必须命中'
Remove-TestDir $d
Assert-True (-not (Test-Path -LiteralPath $d)) 'Remove-TestDir 必须删掉目录'

$threw = $false
Assert-Throws { throw 'boom' } 'Assert-Throws 必须捕获异常'
```

- [ ] **Step 2: 运行测试，确认失败**

Run: `powershell -NoProfile -ExecutionPolicy Bypass -Command ". .\scripts\tests\TestFramework.ps1; . .\scripts\tests\Framework.Tests.ps1; if($script:Failures.Count){exit 1}"`
Expected: FAIL —— `Assert-False` / `Assert-Contains` / `Assert-Throws` / `New-TestDir` 未定义

- [ ] **Step 3: 补全 `scripts/tests/TestFramework.ps1`**

全部函数**不抛异常**，只记录失败并继续（一次运行报全部问题）。签名：

```powershell
function Assert-True     { param($Condition, [string] $Message) }
function Assert-False    { param($Condition, [string] $Message) }
function Assert-Equal    { param($Expected, $Actual, [string] $Message) }
function Assert-FileExists    { param([string] $Path, [string] $Message) }
function Assert-FileNotExists { param([string] $Path, [string] $Message) }
function Assert-Contains { param([string] $Haystack, [string] $Needle, [string] $Message) }
function Assert-Throws   { param([scriptblock] $Action, [string] $Message) }
function New-TestDir     { param([string] $Prefix = 'dsh-test') }   # 返回 %TEMP%\<prefix>-<guid>
function Remove-TestDir  { param([string] $Path) }
function Get-TestSummary { }   # 返回 @{ Failures = <int>; Assertions = <int> }
```

`Assert-Equal` 用 `-eq`（PowerShell 字符串比较大小写不敏感，适合路径）。
`Assert-Throws` 捕获到异常算通过，没抛算失败。

- [ ] **Step 4: 写 `scripts/tests/Run-Tests.ps1`**

```powershell
# 找到全部 *.Tests.ps1，逐个 dot-source，打印结果
```
要点：
- 先 dot-source `TestFramework.ps1`。
- 再按名字排序 dot-source 每个 `*.Tests.ps1`（**除了** `TestFramework.ps1` 本身）。
- 每个文件前打印 `── <文件名>`。
- 结尾打印 `断言 N 条，失败 M 条`；`$script:Failures.Count -gt 0` 则 `exit 1`，否则 `exit 0`。
- 支持 `-Filter <子串>` 只跑匹配的文件（调试用）。

- [ ] **Step 5: 运行测试，确认通过**

Run: `powershell -NoProfile -ExecutionPolicy Bypass -File scripts\tests\Run-Tests.ps1`
Expected: 退出码 0，打印每个文件的断言数与总计

- [ ] **Step 6: Commit**

```bash
git add scripts/tests/
git commit -m "test: add zero-dependency PowerShell test harness"
```

---

### Task 5: 路径规则成文与 daemon 侧实现

**Files:**
- Create: `docs/path-rules.md`
- Modify: `src/daemon/DshLauncherDaemon.ps1`

**Interfaces:**
- Consumes: Task 2 的 `src/daemon/DshLauncherDaemon.ps1`
- Produces:
  - `docs/path-rules.md` —— R1/R2/R3 + 数据目录规则的成文表述，含**规范用例表**（见下），PS 与 C# 两套实现的共同依据
  - `src/daemon/DshLauncherDaemon.ps1` 新增：
    - `function Resolve-DaemonPaths { param([string] $ExeDir, [string] $DataDirOverride) }` —— 返回 **[PSCustomObject]，14 个字段，逐个照抄 `interfaces.md` §1.2**：
      `InstallRoot` `DataDir` `LogDir` `LauncherDir` `DaemonDir` `ConfigHostDir`
      `DaemonExe` `TrayExe` `ConfigHostExe` `DaemonConfig` `TrayJson` `DefaultsJson`
      `InstallJson` `BackupDir`
      > **不要再按本节任意一段旧列表实现**。早期版本这里漏写了
      > `LauncherDir` / `ConfigHostDir` / `TrayExe` / `ConfigHostExe` 四个字段；
      > T7 的跨语言 parity 测试按 14 个比对，少一个就红。
      > **以 `interfaces.md` §1.2 为唯一准据。**
    - `param([switch] $PrintPaths, [string] $ExeDir, [string] $DataDir, [string] $OutFile)` —— 脚本级参数。`-PrintPaths` 时只解析并把一行 JSON 写到 `-OutFile`（未给则写 stdout）后 `exit 0`，**不读配置、不建日志目录、不进主循环**。`-OutFile` 是给 `-noConsole` 编译的 EXE 用的（它没有 stdout，写 stdout 会挂住）。
    - 环境变量 `DSH_LAUNCHER_DATA` 作为 override 的来源（`$DataDirOverride` 为空时读它）。
    - **override 值按原样使用**（不 `TrimEnd('\')`、不做绝对化），只有 `ExeDir` 会被规范化 ——
      C# 侧必须同样处理，否则 T7 在带尾斜杠 / 相对路径的用例上会不一致。

- [ ] **Step 1: 写 `docs/path-rules.md`**

必须包含这张**规范用例表**（PS 与 C# 的测试都照它写）：

| # | exeDir | override | installRoot | dataDir |
|---|---|---|---|---|
| F1 | `<t>\launcher` | 无 | `<t>` | `%APPDATA%\DshLauncher` |
| F2 | `<t>\launcher` | 无（且 `<t>\data\` **存在**） | `<t>` | `<t>\data` |
| F3 | `<t>\launcher` | `<t>\other` | `<t>` | `<t>\other` |
| F4 | `<t>\daemon` | 无（`<t>\data\` 存在） | `<t>` | `<t>\data` |
| F5 | `<t>\confighost` | 无 | `<t>` | `%APPDATA%\DshLauncher` |

以及规则文字：R1/R2/R3、数据目录 4 条优先级、`DSH_LAUNCHER_DATA` 的角色、"发行树不得含 `data\` 目录"这条硬约束。

- [ ] **Step 2: 写失败的测试**

创建 `scripts/tests/DaemonPaths.Tests.ps1`：

```powershell
. (Join-Path $PSScriptRoot 'TestFramework.ps1')

$repo = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
$daemon = Join-Path $repo 'src\daemon\DshLauncherDaemon.ps1'

$t = New-TestDir -Prefix 'dsh-paths'
try {
    $root = Join-Path $t 'root'
    $data = Join-Path $root 'data'
    New-Item -ItemType Directory -Force -Path (Join-Path $root 'launcher') | Out-Null
    New-Item -ItemType Directory -Force -Path (Join-Path $root 'daemon')   | Out-Null
    New-Item -ItemType Directory -Force -Path (Join-Path $root 'confighost')| Out-Null

    function Resolve-With {
        param([string]$ExeDir, [string]$Override)
        # 走 -OutFile 而不是 stdout：-noConsole 编译的 EXE 没有 stdout，写 stdout 会挂住。
        # 测试用的是 .ps1（不是 EXE），但保持与生产路径一致，避免"测试过、EXE 挂"。
        $tmp = Join-Path $t ('paths-' + [guid]::NewGuid().ToString('N') + '.json')
        $args = @('-NoProfile','-ExecutionPolicy','Bypass','-File',$daemon,'-PrintPaths',
                  '-ExeDir',$ExeDir,'-OutFile',$tmp)
        if ($Override) { $args += @('-DataDir',$Override) }
        & powershell @args | Out-Null
        if (-not (Test-Path -LiteralPath $tmp)) { return $null }
        $json = Get-Content -LiteralPath $tmp -Raw
        Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue
        return ($json | ConvertFrom-Json)
    }

    # F1：没有 <root>\data\ 目录 -> 走 APPDATA
    $r = Resolve-With (Join-Path $root 'launcher')
    Assert-Equal $root $r.InstallRoot 'F1 安装根 = exeDir 的上一级'
    Assert-Equal (Join-Path $env:APPDATA 'DshLauncher') $r.DataDir 'F1 数据目录 = APPDATA'

    # F2：<root>\data\ 存在 -> 用它
    New-Item -ItemType Directory -Force -Path $data | Out-Null
    $r = Resolve-With (Join-Path $root 'launcher')
    Assert-Equal $data $r.DataDir 'F2 数据目录 = <root>\data'

    # F3：显式 override 优先
    $other = Join-Path $t 'other'
    New-Item -ItemType Directory -Force -Path $other | Out-Null
    $r = Resolve-With (Join-Path $root 'launcher') $other
    Assert-Equal $other $r.DataDir 'F3 显式 override 优先于 <root>\data'

    # F4：daemon 组件位置
    $r = Resolve-With (Join-Path $root 'daemon')
    Assert-Equal $root $r.InstallRoot 'F4 安装根 = exeDir 的上一级'
    Assert-Equal (Join-Path $root 'daemon\DshLauncherDaemon.exe') $r.DaemonExe 'F4 daemon exe 路径'

    # F5：confighost 组件位置
    $r = Resolve-With (Join-Path $root 'confighost')
    Assert-Equal $root $r.InstallRoot 'F5 安装根 = exeDir 的上一级'

    # F6：DSH_LAUNCHER_DATA 环境变量优先于 <root>\data\
    #     （子进程继承环境变量，所以这里天然没有并行测试的竞态）
    $env:DSH_LAUNCHER_DATA = $other
    try {
        $r = Resolve-With (Join-Path $root 'launcher')
        Assert-Equal $other $r.DataDir 'F6 DSH_LAUNCHER_DATA 优先于 <root>\data'
    } finally {
        Remove-Item Env:\DSH_LAUNCHER_DATA -ErrorAction SilentlyContinue
    }
} finally {
    Remove-TestDir $t
}
```

- [ ] **Step 3: 运行测试，确认失败**

Run: `powershell -NoProfile -ExecutionPolicy Bypass -File scripts\tests\Run-Tests.ps1 -Filter DaemonPaths`
Expected: FAIL —— daemon 没有 `-PrintPaths`，输出不是 JSON

- [ ] **Step 4: 实现 daemon 侧路径解析**

在 `src/daemon/DshLauncherDaemon.ps1` 里：

**(a) 脚本顶部加 param 块**（必须在任何其它语句之前）：

```powershell
[CmdletBinding()]
param(
    # 只解析并打印路径后退出，不读配置、不建日志目录、不进主循环。
    # 用于诊断"程序认为自己的路径是什么"。
    [switch] $PrintPaths,
    # 覆盖 exe 所在目录。仅用于测试与诊断。
    [string]  $ExeDir,
    # 覆盖数据目录。仅用于测试与诊断；缺省时读 $env:DSH_LAUNCHER_DATA。
    [string]  $DataDir,
    # -PrintPaths 的输出写到这里（缺省写到 stdout）。
    # 给文件是为了在 -noConsole 编译的 EXE 上也能拿到结果 —— 见下面 (d) 的实测说明。
    [string]  $OutFile
)
```

> **实测结论（2026-12-04，本机 PS2EXE 1.0.17）**：
> PS2EXE 编译的 EXE **确实能正确接收 `param()` 参数**（带控制台编译时实测
> `{"PrintPaths":true,"ExeDir":"C:\\a\\b","DataDir":"D:\\data","PSScriptRoot":""}`，退出码 0）。
> 但 `-noConsole` 编译的 EXE **没有 stdout**，任何写 stdout 的代码都会让它挂住不退出
> （实测两次：直接 `&` 调用与 `cmd start /wait` 均卡死，只能强杀）。
> **所以 daemon 的 `-PrintPaths` 必须支持 `-OutFile`，验证时走文件而不是 stdout。**

**(b) 把 `APP_DIR` 的推导改成接受 `-ExeDir`**：

```powershell
$script:APP_DIR = if ($ExeDir) {
    $ExeDir
} elseif ($PSScriptRoot) {
    $PSScriptRoot
} elseif ($ScriptRoot) {
    $ScriptRoot
} else {
    try {
        Split-Path -Parent ([System.Diagnostics.Process]::GetCurrentProcess().MainModule.FileName)
    } catch {
        $PSScriptRoot
    }
}
```

**(c) 加 `Resolve-DaemonPaths` 函数**（放在 `APP_DIR` 推导之后、配置加载之前）：

```powershell
function Resolve-DaemonPaths {
    param(
        [Parameter(Mandatory=$true)][string] $ExeDir,
        [string] $DataDirOverride
    )

    $exeFull  = (Resolve-Path -LiteralPath $ExeDir).Path.TrimEnd('\')
    $root     = (Split-Path -Parent $exeFull).TrimEnd('\')

    $ov = $DataDirOverride
    if (-not $ov) { $ov = $env:DSH_LAUNCHER_DATA }
    if ($ov) {
        $data = $ov
    } elseif (Test-Path -LiteralPath (Join-Path $root 'data') -PathType Container) {
        $data = Join-Path $root 'data'
    } else {
        $data = Join-Path $env:APPDATA 'DshLauncher'
    }

    $daemonDir = Join-Path $root 'daemon'

    return [PSCustomObject]@{
        InstallRoot   = $root
        DataDir       = $data
        LogDir        = (Join-Path $root 'log')
        LauncherDir   = (Join-Path $root 'launcher')
        DaemonDir     = $daemonDir
        ConfigHostDir = (Join-Path $root 'confighost')
        DaemonExe     = (Join-Path $daemonDir 'DshLauncherDaemon.exe')
        TrayExe       = (Join-Path (Join-Path $root 'launcher') 'DshLauncher.exe')
        ConfigHostExe = (Join-Path (Join-Path $root 'confighost') 'DshConfigHost.exe')
        DaemonConfig  = (Join-Path $data 'DshLauncherDaemon_Config.ps1')
        TrayJson      = (Join-Path $data 'DshLauncher.json')
        DefaultsJson  = (Join-Path $data 'defaults.json')
        InstallJson   = (Join-Path $data 'install.json')
        BackupDir     = (Join-Path $data '_backup')
    }
}
```

> 字段名与 C# 侧 `ResolvedPaths` 的属性名**逐字一致**（`LauncherPaths.ResolvedPaths`）——
> Task 7 的跨语言一致性测试靠这个对齐。**两边字段集合必须完全相同**：
> `InstallRoot DataDir LogDir LauncherDir DaemonDir ConfigHostDir DaemonExe TrayExe
> ConfigHostExe DaemonConfig TrayJson DefaultsJson InstallJson BackupDir`（共 14 个）。

**(d) 加 `-PrintPaths` 短路**（紧跟 `Resolve-DaemonPaths` 定义之后，**在配置加载之前**）：

```powershell
if ($PrintPaths) {
    $p = Resolve-DaemonPaths -ExeDir $script:APP_DIR -DataDirOverride $DataDir
    $json = $p | ConvertTo-Json -Compress
    if ($OutFile) {
        # 写到文件：-noConsole 编译的 EXE 没有 stdout，写 stdout 会挂住不退出。
        [System.IO.File]::WriteAllText($OutFile, $json, (New-Object System.Text.UTF8Encoding($false)))
    } else {
        $json
    }
    exit 0
}
```

**(e) 把配置路径与日志路径改用 `Resolve-DaemonPaths`**：

- `:46` `$script:CONFIG_FILE = Join-Path $script:APP_DIR "DshLauncherDaemon_Config.ps1"` 改为
  `$script:PATHS = Resolve-DaemonPaths -ExeDir $script:APP_DIR -DataDirOverride $DataDir` 后取 `$script:PATHS.DaemonConfig`。
- `:102` `$script:LOG_DIR = Join-Path $script:APP_DIR "log"` 改为 `$script:PATHS.LogDir`。

- [ ] **Step 5: 运行测试，确认通过**

Run: `powershell -NoProfile -ExecutionPolicy Bypass -File scripts\tests\Run-Tests.ps1 -Filter DaemonPaths`
Expected: 退出码 0

- [ ] **Step 6: 编译 daemon 并验证 `-PrintPaths` 在 EXE 上也能用（走文件，不走 stdout）**

Run: `src\daemon\build.cmd`，然后：

```powershell
$out = Join-Path $env:TEMP 'dsh-daemon-paths.json'
& "<repo>\dist\dev-install\daemon\DshLauncherDaemon.exe" -PrintPaths `
    -ExeDir "<repo>\dist\dev-install\daemon" -OutFile $out
Get-Content $out -Raw
```

Expected: `$out` 里是一行 JSON，含 `InstallRoot` 与 `DataDir` 两个键；**进程在数秒内正常退出**。

> **这一步验证两件事**：① PS2EXE 编译后的宿主仍能正确解析 `-ExeDir` / `-PrintPaths`
> （已实测：带控制台编译时可正常传参，`$PSScriptRoot` 为空）；
> ② `-noConsole` 的 EXE 不会因为写 stdout 而挂住 —— **必须用 `-OutFile`**。
> 如果这里卡住不退出，说明某处仍在往 stdout 写东西，回去检查 `-PrintPaths` 分支。

- [ ] **Step 7: Commit**

```bash
git add docs/path-rules.md src/daemon/DshLauncherDaemon.ps1 scripts/tests/DaemonPaths.Tests.ps1
git commit -m "feat(daemon): resolve install root and data dir from own location"
```

---

### Task 6: 共享 C# 路径解析

**Files:**
- Create: `src/shared/PathResolver.cs`
- Create: `src/launcher/tests/Tray.Tests.csproj`
- Create: `src/launcher/tests/PathResolverTests.cs`
- Modify: `src/confighost/tests/ConfigHost.Tests.csproj`
- Create: `src/confighost/tests/PathResolverTests.cs`
- Create: `src/tools/pathprobe/pathprobe.csproj`
- Create: `src/tools/pathprobe/Program.cs`

**Interfaces:**
- Consumes: Task 5 的 `docs/path-rules.md` 规范用例表
- Produces:
  - `src/shared/PathResolver.cs`，命名空间 `LauncherPaths`，**C# 5 语法**（托盘是 .NET Framework 4.0，不能用 C# 6+）：
    ```csharp
    public sealed class ResolvedPaths
    {
        public string InstallRoot { get; }
        public string DataDir { get; }
        public string LogDir { get; }
        public string LauncherDir { get; }
        public string DaemonDir { get; }
        public string ConfigHostDir { get; }
        public string DaemonExe { get; }
        public string TrayExe { get; }
        public string ConfigHostExe { get; }
        public string DaemonConfig { get; }
        public string TrayJson { get; }
        public string DefaultsJson { get; }
        public string InstallJson { get; }
        public string BackupDir { get; }
    }

    public static class PathResolver
    {
        public const string DataDirEnvVar = "DSH_LAUNCHER_DATA";
        public static ResolvedPaths Resolve(string exeDir);
        public static ResolvedPaths Resolve(string exeDir, string dataDirOverride);
    }
    ```
    **`Resolve(exeDir, dataDirOverride)` 是纯函数**：不读环境变量。环境变量只在 `Resolve(exeDir)` 里读——这样测试不碰全局状态。
  - `src/tools/pathprobe`：`pathprobe <exeDir> [dataDirOverride]` → stdout 一行 JSON，字段名与 `ResolvedPaths` 的属性名一致（`InstallRoot` / `DataDir` / `LogDir` / …）。

- [ ] **Step 1: 写失败的测试**

创建 `src/launcher/tests/Tray.Tests.csproj`：

```xml
<Project Sdk="Microsoft.NET.Sdk">
  <PropertyGroup>
    <TargetFramework>net8.0-windows</TargetFramework>
    <UseWindowsForms>false</UseWindowsForms>
    <Nullable>disable</Nullable>
    <ImplicitUsings>disable</ImplicitUsings>
    <IsPackable>false</IsPackable>
    <LangVersion>latest</LangVersion>
    <AssemblyName>Tray.Tests</AssemblyName>
    <RootNamespace>Tray.Tests</RootNamespace>
  </PropertyGroup>
  <ItemGroup>
    <PackageReference Include="Microsoft.NET.Test.Sdk" Version="17.11.1" />
    <PackageReference Include="xunit" Version="2.9.2" />
    <PackageReference Include="xunit.runner.visualstudio" Version="2.8.2" />
  </ItemGroup>
  <ItemGroup>
    <!-- 只编纯逻辑文件，不引用托盘宿主项目（宿主是 WinExe + WinForms，引用会带来额外麻烦） -->
    <Compile Include="..\..\shared\PathResolver.cs" Link="PathResolver.cs" />
  </ItemGroup>
</Project>
```

创建 `src/launcher/tests/PathResolverTests.cs`（**照 `docs/path-rules.md` 的规范用例表写**）：

```csharp
using System;
using System.IO;
using Xunit;
using LauncherPaths;

namespace Tray.Tests
{
    public class PathResolverTests
    {
        private static string NewRoot()
        {
            string root = Path.Combine(Path.GetTempPath(), "dsh-pr-" + Guid.NewGuid().ToString("N"));
            Directory.CreateDirectory(Path.Combine(root, "launcher"));
            Directory.CreateDirectory(Path.Combine(root, "daemon"));
            Directory.CreateDirectory(Path.Combine(root, "confighost"));
            return root;
        }

        [Fact]  // F1
        public void F1_没有data目录时数据目录是AppData()
        {
            string root = NewRoot();
            var p = PathResolver.Resolve(Path.Combine(root, "launcher"));
            Assert.Equal(root, p.InstallRoot);
            Assert.Equal(Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), "DshLauncher"), p.DataDir);
        }

        [Fact]  // F2
        public void F2_有data目录时用它()
        {
            string root = NewRoot();
            Directory.CreateDirectory(Path.Combine(root, "data"));
            var p = PathResolver.Resolve(Path.Combine(root, "launcher"));
            Assert.Equal(Path.Combine(root, "data"), p.DataDir);
        }

        [Fact]  // F3
        public void F3_显式override优先()
        {
            string root = NewRoot();
            Directory.CreateDirectory(Path.Combine(root, "data"));
            string other = Path.Combine(root, "other");
            Directory.CreateDirectory(other);
            var p = PathResolver.Resolve(Path.Combine(root, "launcher"), other);
            Assert.Equal(other, p.DataDir);
        }

        [Fact]  // F4
        public void F4_daemon组件位置()
        {
            string root = NewRoot();
            Directory.CreateDirectory(Path.Combine(root, "data"));
            var p = PathResolver.Resolve(Path.Combine(root, "daemon"));
            Assert.Equal(root, p.InstallRoot);
            Assert.Equal(Path.Combine(root, "daemon", "DshLauncherDaemon.exe"), p.DaemonExe);
        }

        [Fact]  // F5
        public void F5_confighost组件位置()
        {
            string root = NewRoot();
            var p = PathResolver.Resolve(Path.Combine(root, "confighost"));
            Assert.Equal(root, p.InstallRoot);
            Assert.Equal(Path.Combine(root, "confighost", "DshConfigHost.exe"), p.ConfigHostExe);
        }
    }
}
```

> 中文测试名在 C# 标识符里合法，但 `csc`（托盘本体）不用这套测试项目；为了避开任何编码风险，**实际提交时把测试方法名改成 ASCII**（`F1_NoDataDir_UsesAppData` 等），注释保留中文。

在 `src/confighost/tests/ConfigHost.Tests.csproj` 的 `<ItemGroup>` 里加同样的 `<Compile Include="..\..\shared\PathResolver.cs" Link="PathResolver.cs" />`，并新建 `src/confighost/tests/PathResolverTests.cs`（同样 5 个用例，命名空间 `ConfigHost.Tests`）。

- [ ] **Step 2: 运行测试，确认失败**

Run: `dotnet test src/launcher/tests/Tray.Tests.csproj`
Expected: FAIL —— `PathResolver` 类型不存在（编译错误 `CS0246`）

- [ ] **Step 3: 实现 `src/shared/PathResolver.cs`**

C# 5 语法（无 `?.`、无字符串插值、无 `nameof`、无只读 auto-property 初始化器）：

```csharp
using System;
using System.IO;

namespace LauncherPaths
{
    public sealed class ResolvedPaths
    {
        public string InstallRoot { get; internal set; }
        // ... 其余属性同理（setter 必须是 internal，不是 private：
        // PathResolver 在同一个 assembly 里赋值，private set 会编译不过）
    }

    public static class PathResolver
    {
        public const string DataDirEnvVar = "DSH_LAUNCHER_DATA";

        public static ResolvedPaths Resolve(string exeDir)
        {
            string ov = null;
            try { ov = Environment.GetEnvironmentVariable(DataDirEnvVar); } catch { ov = null; }
            return Resolve(exeDir, ov);
        }

        public static ResolvedPaths Resolve(string exeDir, string dataDirOverride)
        {
            string exe = Normalize(exeDir);
            string root = Normalize(Path.GetDirectoryName(exe));

            string data;
            if (!string.IsNullOrEmpty(dataDirOverride))
            {
                data = Normalize(dataDirOverride);
            }
            else if (Directory.Exists(Path.Combine(root, "data")))
            {
                data = Normalize(Path.Combine(root, "data"));
            }
            else
            {
                data = Normalize(Path.Combine(
                    Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), "DshLauncher"));
            }

            string launcherDir = Path.Combine(root, "launcher");
            string daemonDir = Path.Combine(root, "daemon");
            string confighostDir = Path.Combine(root, "confighost");

            var p = new ResolvedPaths();
            p.InstallRoot = root;
            p.DataDir = data;
            p.LogDir = Path.Combine(root, "log");
            p.LauncherDir = launcherDir;
            p.DaemonDir = daemonDir;
            p.ConfigHostDir = confighostDir;
            p.DaemonExe = Path.Combine(daemonDir, "DshLauncherDaemon.exe");
            p.TrayExe = Path.Combine(launcherDir, "DshLauncher.exe");
            p.ConfigHostExe = Path.Combine(confighostDir, "DshConfigHost.exe");
            p.DaemonConfig = Path.Combine(data, "DshLauncherDaemon_Config.ps1");
            p.TrayJson = Path.Combine(data, "DshLauncher.json");
            p.DefaultsJson = Path.Combine(data, "defaults.json");
            p.InstallJson = Path.Combine(data, "install.json");
            p.BackupDir = Path.Combine(data, "_backup");
            return p;
        }

        private static string Normalize(string path)
        {
            if (string.IsNullOrEmpty(path)) return path;
            return path.TrimEnd('\\');
        }
    }
}
```

- [ ] **Step 4: 运行测试，确认通过**

Run: `dotnet test src/launcher/tests/Tray.Tests.csproj` 与 `dotnet test src/confighost/tests/ConfigHost.Tests.csproj`
Expected: 两个都 PASS，5 个新用例全绿

- [ ] **Step 5: 写 `src/tools/pathprobe`**

`pathprobe.csproj`：

```xml
<Project Sdk="Microsoft.NET.Sdk">
  <PropertyGroup>
    <OutputType>Exe</OutputType>
    <TargetFramework>net8.0-windows</TargetFramework>
    <Nullable>disable</Nullable>
    <ImplicitUsings>disable</ImplicitUsings>
    <AssemblyName>pathprobe</AssemblyName>
    <RootNamespace>PathProbe</RootNamespace>
  </PropertyGroup>
  <ItemGroup>
    <Compile Include="..\..\shared\PathResolver.cs" Link="PathResolver.cs" />
  </ItemGroup>
</Project>
```

`Program.cs`：

```csharp
using System;
using System.Text.Json;
using LauncherPaths;

namespace PathProbe
{
    internal static class Program
    {
        private static int Main(string[] args)
        {
            if (args.Length < 1)
            {
                Console.Error.WriteLine("usage: pathprobe <exeDir> [dataDirOverride]");
                return 2;
            }
            string ov = args.Length >= 2 ? args[1] : null;
            var p = PathResolver.Resolve(args[0], ov);
            Console.WriteLine(JsonSerializer.Serialize(new {
                p.InstallRoot, p.DataDir, p.LogDir, p.LauncherDir, p.DaemonDir,
                p.ConfigHostDir, p.DaemonExe, p.TrayExe, p.ConfigHostExe,
                p.DaemonConfig, p.TrayJson, p.DefaultsJson, p.InstallJson, p.BackupDir
            }));
            return 0;
        }
    }
}
```

- [ ] **Step 6: 编译 pathprobe 并人工核对输出**

Run: `dotnet publish src/tools/pathprobe/pathprobe.csproj -c Release -o dist/tools/pathprobe`
Expected: `dist\tools\pathprobe\pathprobe.exe` 存在

Run: `dist\tools\pathprobe\pathprobe.exe "C:\some\root\launcher"`
Expected: 一行 JSON，含 `"InstallRoot":"C:\\some\\root"` 与 `"DataDir":"C:\\Users\\...\\AppData\\Roaming\\DshLauncher"`

- [ ] **Step 7: Commit**

```bash
git add src/shared/PathResolver.cs src/launcher/tests/ src/confighost/tests/ src/tools/pathprobe/
git commit -m "feat: add shared C# path resolver with cross-project tests"
```

---

### Task 7: 跨语言路径一致性

**Files:**
- Create: `scripts/tests/PathParity.Tests.ps1`
- Modify: `src/tools/pathprobe/pathprobe.csproj`（确保能被发布到固定位置）

**Interfaces:**
- Consumes: Task 5 的 `Resolve-DaemonPaths`、Task 6 的 `pathprobe`
- Produces: 一个测试，保证 PS 与 C# 对**同一组 exeDir** 解析出**完全相同**的路径集合。这是"规则只写一遍"的执行保障。

- [ ] **Step 1: 写失败的测试**

创建 `scripts/tests/PathParity.Tests.ps1`：

```powershell
. (Join-Path $PSScriptRoot 'TestFramework.ps1')

$repo = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
$probe = Join-Path $repo 'dist\tools\pathprobe\pathprobe.exe'
$daemon = Join-Path $repo 'src\daemon\DshLauncherDaemon.ps1'

# pathprobe 没编译就先编译
if (-not (Test-Path -LiteralPath $probe)) {
    & dotnet publish (Join-Path $repo 'src\tools\pathprobe\pathprobe.csproj') -c Release -o (Join-Path $repo 'dist\tools\pathprobe') 2>&1 | Out-Null
}
Assert-True (Test-Path -LiteralPath $probe) 'pathprobe.exe 必须存在'

$t = New-TestDir -Prefix 'dsh-parity'
try {
    $root = Join-Path $t 'root'
    New-Item -ItemType Directory -Force -Path (Join-Path $root 'launcher')   | Out-Null
    New-Item -ItemType Directory -Force -Path (Join-Path $root 'daemon')     | Out-Null
    New-Item -ItemType Directory -Force -Path (Join-Path $root 'confighost') | Out-Null
    New-Item -ItemType Directory -Force -Path (Join-Path $root 'data')       | Out-Null

    $fields = @('InstallRoot','DataDir','LogDir','LauncherDir','DaemonDir','ConfigHostDir',
                'DaemonExe','TrayExe','ConfigHostExe',
                'DaemonConfig','TrayJson','DefaultsJson','InstallJson','BackupDir')

    foreach ($comp in @('launcher','daemon','confighost')) {
        $exeDir = Join-Path $root $comp

        $tmp = Join-Path $t ('parity-' + [guid]::NewGuid().ToString('N') + '.json')
        & powershell -NoProfile -ExecutionPolicy Bypass -File $daemon -PrintPaths -ExeDir $exeDir -OutFile $tmp | Out-Null
        $ps = Get-Content -LiteralPath $tmp -Raw | ConvertFrom-Json
        Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue
        $cs = (& $probe $exeDir) | ConvertFrom-Json

        foreach ($f in $fields) {
            Assert-Equal $ps.$f $cs.$f ("$comp 的 $f：PS 与 C# 必须一致")
        }
    }
} finally {
    Remove-TestDir $t
}
```

- [ ] **Step 2: 运行测试，确认失败或通过**

Run: `powershell -NoProfile -ExecutionPolicy Bypass -File scripts\tests\Run-Tests.ps1 -Filter PathParity`
Expected: **应当立即通过**（PS 与 C# 在 Task 5/6 里是照同一张表写的）。若失败，说明两边实现有偏差——**修实现，不要改测试**。

> 若字段名对不上（例如 PS 用 `DaemonConfig`、C# 用 `DaemonConfigFile`），**统一到 C# 的属性名**，因为 pathprobe 与 JSON 序列化都依赖它。

- [ ] **Step 3: Commit**

```bash
git add scripts/tests/PathParity.Tests.ps1
git commit -m "test: pin PS and C# path resolution to identical results"
```

---

### Task 8: 托盘改造与快捷方式自愈

**Files:**
- Modify: `src/launcher/Tray/TrayConfig.cs`
- Modify: `src/launcher/Tray/ConfigPageLauncher.cs`
- Modify: `src/launcher/Tray/ContextMenuBuilder.cs`
- Modify: `src/launcher/Tray/DshWebLauncher.cs`
- Modify: `src/launcher/Tray/DaemonController.cs`
- Modify: `src/launcher/Program.cs`
- Create: `src/launcher/Tray/ShortcutSelfHeal.cs`
- Modify: `src/launcher/build.cmd`（把新文件加进 csc 编译列表）
- Create: `src/launcher/tests/TrayConfigTests.cs`
- Create: `src/launcher/tests/ShortcutSelfHealTests.cs`

**Interfaces:**
- Consumes: Task 6 的 `LauncherPaths.PathResolver`
- Produces:
  - `TrayConfig` 新增 `public ResolvedPaths Paths { get; }`，`DaemonDirectory` 改为 `Paths.DaemonDir`，`LogDirectory` 改为 `Paths.LogDir`；`ConfigFilePath` 指向 `Paths.TrayJson`。
  - `TrayConfig` 新增**接受 `ResolvedPaths` 的加载重载**，供测试用（避免伪造 `AppDomain` 的 exe 位置）：
    ```csharp
    internal static TrayConfig Load(ResolvedPaths paths);
    internal static TrayConfig Load();   // = Load(PathResolver.Resolve(GetExeDirectory()))
    ```
  - `TrayConfig` 新增两个**组件存在性**布尔属性（R3 的唯一判据，全局复用）：
    `public bool CanOpenConfigHost { get; }`（= `File.Exists(Paths.ConfigHostExe)`）与
    `public bool HasDaemon { get; }`（= `File.Exists(Paths.DaemonExe)`）。
  - `TrayConfig.ResolveDaemonExe(string jsonValue)` —— `jsonValue` 为空 → `Paths.DaemonExe`；为相对路径 → `Path.Combine(Paths.InstallRoot, jsonValue)`；为绝对路径 → 原样返回（**兼容 0.3.0 写下的绝对路径**）。
  - `TrayConfig.BuildJson` 写出的 `daemonExe` 是**相对安装根**的相对路径。
  - `ShortcutSelfHeal.EnsureAll(LauncherPaths.ResolvedPaths paths)` —— 重建 4 个 `.lnk`；返回 `IList<string>` 记录被修复的快捷方式名（无则空表）。**参数只有一个 `ResolvedPaths`**（安装根、数据目录、各 exe 路径都在里面，不要再拆成多个 string 参数）。
  - `ConfigPageLauncher.OpenConfigPage(string installRoot, string trayExePath)` 的 `installRoot` 语义改为**真正的安装根**（不再传 daemon 目录）。

- [ ] **Step 1: 写失败的测试**

在 `src/launcher/tests/Tray.Tests.csproj` 的 `<ItemGroup>` 里追加：

```xml
<Compile Include="..\Tray\TrayConfig.cs" Link="TrayConfig.cs" />
<Compile Include="..\Tray\ShortcutSelfHeal.cs" Link="ShortcutSelfHeal.cs" />
```

创建 `src/launcher/tests/TrayConfigTests.cs`：

```csharp
using System;
using System.IO;
using Xunit;
using LauncherPaths;

namespace Tray.Tests
{
    public class TrayConfigTests
    {
        // Review Focus #5：相对路径与旧版绝对路径都要能读
        [Fact]
        public void RelativeDaemonExe_ResolvesAgainstInstallRoot()
        {
            string root = Path.Combine(Path.GetTempPath(), "dsh-tc-" + Guid.NewGuid().ToString("N"));
            Directory.CreateDirectory(Path.Combine(root, "launcher"));
            var paths = PathResolver.Resolve(Path.Combine(root, "launcher"));
            string resolved = TrayConfig.ResolveDaemonExe(paths, @"daemon\DshLauncherDaemon.exe");
            Assert.Equal(Path.Combine(root, "daemon", "DshLauncherDaemon.exe"), resolved);
        }

        [Fact]
        public void AbsoluteDaemonExe_IsKeptAsIs()
        {
            string root = Path.Combine(Path.GetTempPath(), "dsh-tc-" + Guid.NewGuid().ToString("N"));
            Directory.CreateDirectory(Path.Combine(root, "launcher"));
            var paths = PathResolver.Resolve(Path.Combine(root, "launcher"));
            string abs = @"D:\old\place\DshLauncherDaemon.exe";
            Assert.Equal(abs, TrayConfig.ResolveDaemonExe(paths, abs));
        }

        [Fact]
        public void EmptyDaemonExe_FallsBackToDefault()
        {
            string root = Path.Combine(Path.GetTempPath(), "dsh-tc-" + Guid.NewGuid().ToString("N"));
            Directory.CreateDirectory(Path.Combine(root, "launcher"));
            var paths = PathResolver.Resolve(Path.Combine(root, "launcher"));
            Assert.Equal(paths.DaemonExe, TrayConfig.ResolveDaemonExe(paths, ""));
        }
    }
}
```

> 测试方法名用 ASCII —— C# 标识符虽然允许中文，但源文件编码一旦被工具改写就可能编译失败，
> 而这类失败很难定位。注释里写中文。

> `TrayConfig` 是 `internal sealed class` —— 测试项目编译的是**源文件副本**，
> 所以 `internal` 可见（同程序集）。`ResolveDaemonExe` 必须是 `internal static` 或 `public static`。

创建 `src/launcher/tests/ShortcutSelfHealTests.cs`（Review Focus #1）：

```csharp
using System;
using System.IO;
using Xunit;
using LauncherPaths;

namespace Tray.Tests
{
    public class ShortcutSelfHealTests
    {
        // 读 .lnk 的 TargetPath（与生产实现同一套 COM late binding）
        private static string ReadTarget(string lnkPath)
        {
            Type t = Type.GetTypeFromProgID("WScript.Shell");
            object shell = Activator.CreateInstance(t);
            object lnk = t.InvokeMember("CreateShortcut", System.Reflection.BindingFlags.InvokeMethod,
                null, shell, new object[] { lnkPath });
            return (string)lnk.GetType().InvokeMember("TargetPath",
                System.Reflection.BindingFlags.GetProperty, null, lnk, null);
        }

        private static void Prepare(string root, out LauncherPaths.ResolvedPaths paths)
        {
            Directory.CreateDirectory(Path.Combine(root, "launcher"));
            Directory.CreateDirectory(Path.Combine(root, "daemon"));
            Directory.CreateDirectory(Path.Combine(root, "data"));
            paths = PathResolver.Resolve(Path.Combine(root, "launcher"));
            File.WriteAllText(paths.TrayExe, "x");
            File.WriteAllText(paths.DaemonExe, "x");
            File.WriteAllText(Path.Combine(paths.LauncherDir, "LaunchDshLauncherDaemon.vbs"), "x");
        }

        [Fact]
        public void MissingShortcuts_AreRecreatedWithCorrectTargets()
        {
            string root = Path.Combine(Path.GetTempPath(), "dsh-lnk-" + Guid.NewGuid().ToString("N"));
            LauncherPaths.ResolvedPaths paths;
            Prepare(root, out paths);
            try
            {
                var fixedList = ShortcutSelfHeal.EnsureAll(paths);
                Assert.NotEmpty(fixedList);

                // 不只看存在，还要看**指向对不对** —— 否则"建了但指错"能蒙混过关
                Assert.Equal(paths.TrayExe,
                    ReadTarget(Path.Combine(root, "DshLauncher.lnk")));
                Assert.Equal(paths.DaemonExe,
                    ReadTarget(Path.Combine(root, "DshLauncherDaemon.lnk")));
                Assert.Equal(paths.TrayExe,
                    ReadTarget(Path.Combine(paths.LauncherDir, "LaunchDshLauncher.lnk")));
                Assert.Equal(Path.Combine(paths.LauncherDir, "LaunchDshLauncherDaemon.vbs"),
                    ReadTarget(Path.Combine(paths.LauncherDir, "LaunchDshLauncherDaemon.lnk")));
            }
            finally
            {
                try { Directory.Delete(root, true); } catch { }
            }
        }

        [Fact]
        public void AlreadyCorrectShortcuts_AreNotRewritten()
        {
            string root = Path.Combine(Path.GetTempPath(), "dsh-lnk-" + Guid.NewGuid().ToString("N"));
            LauncherPaths.ResolvedPaths paths;
            Prepare(root, out paths);
            try
            {
                ShortcutSelfHeal.EnsureAll(paths);
                var second = ShortcutSelfHeal.EnsureAll(paths);
                Assert.Empty(second);   // 第二次没有任何东西需要修
            }
            finally
            {
                try { Directory.Delete(root, true); } catch { }
            }
        }

        [Fact]
        public void MovedInstall_RepairsStaleTargets()
        {
            // Review Focus #1 的核心场景：整个目录搬走后，旧 .lnk 指向老路径
            string root = Path.Combine(Path.GetTempPath(), "dsh-lnk-" + Guid.NewGuid().ToString("N"));
            LauncherPaths.ResolvedPaths paths;
            Prepare(root, out paths);
            try
            {
                ShortcutSelfHeal.EnsureAll(paths);

                // 伪造"搬走后残留的旧快捷方式"：把它指向一个不存在的老位置
                string lnk = Path.Combine(root, "DshLauncher.lnk");
                Type t = Type.GetTypeFromProgID("WScript.Shell");
                object shell = Activator.CreateInstance(t);
                object sc = t.InvokeMember("CreateShortcut", System.Reflection.BindingFlags.InvokeMethod,
                    null, shell, new object[] { lnk });
                sc.GetType().InvokeMember("TargetPath", System.Reflection.BindingFlags.SetProperty,
                    null, sc, new object[] { @"D:\old\gone\DshLauncher.exe" });
                sc.GetType().InvokeMember("Save", System.Reflection.BindingFlags.InvokeMethod, null, sc, null);

                var repaired = ShortcutSelfHeal.EnsureAll(paths);
                Assert.Contains("DshLauncher.lnk", repaired);
                Assert.Equal(paths.TrayExe, ReadTarget(lnk));
            }
            finally
            {
                try { Directory.Delete(root, true); } catch { }
            }
        }
    }
}
```

> **这个测试依赖 `WScript.Shell` COM**。它在交互式桌面会话里一定可用；
> 在服务会话 / 无桌面的 CI 里可能不可用 —— 那种情况下 `EnsureAll` 按设计**吞掉异常**
> （自愈失败不该让托盘起不来），测试会失败。**如果 CI 无桌面，把这组测试标记为
> `[Trait("Category","RequiresDesktop")]` 并在 CI 里排除**，不要为了让 CI 绿而删掉它。

创建 `src/launcher/tests/ComponentPresenceTests.cs`（**Review Focus #2：组件缺失必须降级**）：

> **这个测试必须测 `TrayConfig` 的那两个属性本身**，不能只断言 `File.Exists` ——
> 后者是空转的（文件是测试自己刚建的，当然存在），永远绿，什么都保护不了。

```csharp
using System;
using System.IO;
using Xunit;
using LauncherPaths;

namespace Tray.Tests
{
    public class ComponentPresenceTests
    {
        [Fact]
        public void NoConfigHostExe_CanOpenConfigHostIsFalse()
        {
            string root = Path.Combine(Path.GetTempPath(), "dsh-cp-" + Guid.NewGuid().ToString("N"));
            Directory.CreateDirectory(Path.Combine(root, "launcher"));
            Directory.CreateDirectory(Path.Combine(root, "data"));
            try
            {
                var paths = PathResolver.Resolve(Path.Combine(root, "launcher"));
                var cfg = TrayConfig.Load(paths);          // 见 Step 3 的重载

                Assert.False(cfg.CanOpenConfigHost);
                Assert.False(cfg.HasDaemon);
            }
            finally { try { Directory.Delete(root, true); } catch { } }
        }

        [Fact]
        public void PresentConfigHostAndDaemon_BothFlagsTrue()
        {
            string root = Path.Combine(Path.GetTempPath(), "dsh-cp-" + Guid.NewGuid().ToString("N"));
            Directory.CreateDirectory(Path.Combine(root, "launcher"));
            Directory.CreateDirectory(Path.Combine(root, "confighost"));
            Directory.CreateDirectory(Path.Combine(root, "daemon"));
            Directory.CreateDirectory(Path.Combine(root, "data"));
            try
            {
                var paths = PathResolver.Resolve(Path.Combine(root, "launcher"));
                File.WriteAllText(paths.ConfigHostExe, "x");
                File.WriteAllText(paths.DaemonExe, "x");

                var cfg = TrayConfig.Load(paths);

                Assert.True(cfg.CanOpenConfigHost);
                Assert.True(cfg.HasDaemon);
            }
            finally { try { Directory.Delete(root, true); } catch { } }
        }
    }
}
```

> 这要求 `TrayConfig` 有一个**接受 `ResolvedPaths` 的重载**：
> `internal static TrayConfig Load(ResolvedPaths paths)`，
> 原来的无参 `Load()` 改为 `Load(PathResolver.Resolve(GetExeDirectory()))`。
> 这样测试不用去伪造 `AppDomain` 的 exe 位置。

- [ ] **Step 2: 运行测试，确认失败**

Run: `dotnet test src/launcher/tests/Tray.Tests.csproj`
Expected: FAIL —— `TrayConfig.ResolveDaemonExe` 与 `ShortcutSelfHeal` 不存在

- [ ] **Step 3: 改 `TrayConfig.cs`**

**(a) 顶部加 `using LauncherPaths;`**

**(b) `Load()` 里改用 `PathResolver`**：

```csharp
string exeDirectory = GetExeDirectory();
ResolvedPaths paths = PathResolver.Resolve(exeDirectory);
```
后续所有 `GetDefaultDaemonDirectory(exeDirectory)` / `Path.Combine(directory, "log")` 换成 `paths.DaemonDir` / `paths.LogDir`。

**(c) `daemonExe` 解析**：新增

```csharp
internal static string ResolveDaemonExe(ResolvedPaths paths, string jsonValue)
{
    if (string.IsNullOrEmpty(jsonValue) || jsonValue.Trim().Length == 0)
        return paths.DaemonExe;

    string v = jsonValue.Trim();
    if (Path.IsPathRooted(v)) return v;          // 旧版的绝对路径，原样用
    return Path.Combine(paths.InstallRoot, v);    // 相对安装根
}
```

**(d) `BuildJson` 写相对路径，但 `_daemonExePath` 字段**必须保持绝对**

这是一个**容易搞错的地方**：`_daemonExePath` 有两个完全不同的消费者。

| 消费者 | 需要什么形式 | 位置 |
|---|---|---|
| `DaemonController` 启动进程 | **绝对路径**（`File.Exists` 判定、`si.FileName`） | `DaemonController.cs:222,233` |
| `BuildJson` 写回 JSON | **相对安装根**的相对路径（R2） | `TrayConfig.cs:303-304` |

所以：**字段存绝对，序列化时转相对**。不要反过来。

```csharp
// 字段：绝对路径，供启动进程用（保持现状不变）
public string DaemonExePath { get { return _daemonExePath; } }

// 序列化时转成相对安装根的相对路径
private static string ToRelativeDaemonExe(ResolvedPaths paths, string absDaemonExe)
{
    if (string.IsNullOrEmpty(absDaemonExe)) return string.Empty;
    string root = paths.InstallRoot;
    if (!string.IsNullOrEmpty(root)
        && absDaemonExe.StartsWith(root + "\\", StringComparison.OrdinalIgnoreCase))
    {
        return absDaemonExe.Substring(root.Length + 1);   // 形如 daemon\DshLauncherDaemon.exe
    }
    return absDaemonExe;   // 不在安装根下：只能写绝对值（旧布局/异常情况）
}
```

`BuildJson` 的调用点改成 `BuildJson(ToRelativeDaemonExe(paths, _daemonExePath), ...)`。
`RefreshPortFromDaemonConfig`（`:303-304`）**同样要走 `ToRelativeDaemonExe`** ——
它现在是 `BuildJson(_daemonExePath, ...)`，不改就会在刷新端口时把绝对路径写回去，
R2 与 E2E 的相对路径断言会随机失败。

**(e) `BuildCandidatePaths`（JSON 查找顺序）改为**：
1. `paths.TrayJson`（数据目录）
2. `Path.Combine(paths.LauncherDir, "DshLauncher.json")`（dev 树未初始化时）
3. `Path.Combine(exeDirectory, "DshLauncher.json")`（旧布局回退）

**(f) `RefreshPortFromDaemonConfig`（:248-315）**：配置 ps1 路径从 `_daemonDirectory` 改为 `paths.DaemonConfig`。

**(g) `DshHome`（:101-126）**：同上，改为 `paths.DaemonConfig`。

- [ ] **Step 4: 改 `DshWebLauncher.cs`**

`:63` `string configPs1 = Path.Combine(daemonDirectory, DaemonConfigFileName);` —— 把方法签名从
`public static string StartDshWeb(string daemonDirectory)` 改为
`public static string StartDshWeb(ResolvedPaths paths)`，内部用 `paths.DaemonConfig`；`:124` 的 `workDir = daemonDirectory` 改为 `workDir = paths.DaemonDir`。

- [ ] **Step 5: 改 `DaemonController.cs`**

- `:234` `si.WorkingDirectory = cfg.DaemonDirectory;` → `cfg.Paths.DaemonDir`
- `:432` `DshWebLauncher.StartDshWeb(cfg.DaemonDirectory)` → `DshWebLauncher.StartDshWeb(cfg.Paths)`

- [ ] **Step 6: 改 `ConfigPageLauncher.cs`**

- `private const string HostDirName = "ConfigHost";` → `"confighost"`
- 路径 `Path.Combine(installRoot, HostDirName, HostExeName)` 不变（`installRoot` 现在是真正的安装根）。
- **新增**：当 `DshConfigHost.exe` 不存在时返回一句**降级提示**而不是"请先运行 build.cmd"：
  `"未安装配置窗口组件（confighost）"`。

- [ ] **Step 7: 改 `ContextMenuBuilder.cs`**

- `:802` `Report(ConfigPageLauncher.OpenConfigPage(cfg.DaemonDirectory, trayExe));` →
  `Report(ConfigPageLauncher.OpenConfigPage(cfg.Paths.InstallRoot, trayExe));`
- **新增降级（R3）**：构建菜单时，若 `!cfg.CanOpenConfigHost` 则**不加入「配置」菜单项**。
  `CanOpenConfigHost` 是 `TrayConfig` 上的属性（判据只有一处）。

- [ ] **Step 7b: 改 `DaemonController.cs` 的「没装 daemon」降级**

守护进程的「启动 / 重启」动作在 daemon exe 不存在时，必须**直接返回一句提示**，
而不是反复尝试启动（那会变成一个空转的重启循环）：

```csharp
if (!cfg.HasDaemon)
    return "未安装守护进程组件（daemon）";
```

加在 `DaemonController` 里处理「启动 / 重启 daemon」的那个方法入口。

- [ ] **Step 8: 新建 `src/launcher/Tray/ShortcutSelfHeal.cs`**

C# 5 语法。COM late binding，不引入新引用（用 `Type.GetTypeFromProgID` + `InvokeMember`）：

```csharp
using System;
using System.Collections.Generic;
using System.IO;
using System.Reflection;

namespace DshLauncher.Tray
{
    /// <summary>
    /// 托盘启动时自愈 4 个快捷方式。
    /// .lnk 里存的是绝对路径（Windows 格式，无法相对化），搬动安装目录后必然失效。
    /// 用户不应被要求跑任何修复脚本 —— 托盘重启时顺手修好即可。
    /// </summary>
    internal static class ShortcutSelfHeal
    {
        internal static IList<string> EnsureAll(LauncherPaths.ResolvedPaths paths)
        {
            var fixedList = new List<string>();

            Ensure(paths, fixedList, Path.Combine(paths.InstallRoot, "DshLauncher.lnk"),
                   paths.TrayExe, paths.LauncherDir, paths.TrayExe, 1, "DSH Launcher（启动托盘）");
            Ensure(paths, fixedList, Path.Combine(paths.InstallRoot, "DshLauncherDaemon.lnk"),
                   paths.DaemonExe, paths.DaemonDir, paths.DaemonExe, 1, "DSH Web Launcher Daemon（启动守护进程）");
            Ensure(paths, fixedList, Path.Combine(paths.LauncherDir, "LaunchDshLauncher.lnk"),
                   paths.TrayExe, paths.LauncherDir, paths.TrayExe, 7, "DSH Launcher tray (autostart, no install)");
            Ensure(paths, fixedList, Path.Combine(paths.LauncherDir, "LaunchDshLauncherDaemon.lnk"),
                   Path.Combine(paths.LauncherDir, "LaunchDshLauncherDaemon.vbs"),
                   paths.InstallRoot, paths.DaemonExe, 7, "DSH Web Launcher Daemon (autostart, no install)");

            return fixedList;
        }

        // ... Ensure 的实现：读现有 .lnk 的 TargetPath；相等且文件存在则跳过，
        //     否则用 WScript.Shell 重建（COM late binding）。
    }
}
```

`Ensure` 的实现要点：
- 目标文件不存在 → **跳过**（不造指向不存在文件的快捷方式），记入 `fixedList` 之外的"跳过"日志。
- 读现有 `.lnk` 的 `TargetPath`：用 `Type.GetTypeFromProgID("WScript.Shell")` → `Activator.CreateInstance` → `InvokeMember("CreateShortcut", ...)` → 再 `InvokeMember("TargetPath", BindingFlags.GetProperty, ...)`。
- 比较时用 `StringComparison.OrdinalIgnoreCase`。
- 需要重建时：`CreateShortcut(path)` → 设置 `TargetPath` / `WorkingDirectory` / `IconLocation` / `WindowStyle` / `Description` → `InvokeMember("Save", ...)`。
- 任何异常都**吞掉**（自愈失败不该让托盘起不来）。

- [ ] **Step 9: 在 `Program.cs` 里调用自愈**

在 `Program.Main` 里 `TrayConfig.Load()` 之后、进入消息循环之前：

```csharp
try
{
    LauncherPaths.ResolvedPaths paths = LauncherPaths.PathResolver.Resolve(
        System.IO.Path.GetDirectoryName(Assembly.GetExecutingAssembly().Location));
    ShortcutSelfHeal.EnsureAll(paths);
}
catch { /* 自愈失败不影响托盘启动 */ }
```

> **`Program.cs` 顶部必须加 `using LauncherPaths;`**（或像上面这样写全限定名）。
> 漏了会是编译错误 `CS0246: The type or namespace name 'PathResolver' could not be found`。

- [ ] **Step 10: 把新文件加进 `src/launcher/build.cmd` 的 csc 编译列表**

在 `"%PROJDIR%\Tray\ShortcutSelfHeal.cs" \` 一行加进列表；同时加 `"%PROJDIR%\..\shared\PathResolver.cs" \`。

> **`csc` 的 C# 版本限制**：`csc.exe`（.NET Framework 4.0 的编译器）只支持 **C# 5**。`src/shared/PathResolver.cs` 必须保持 C# 5 语法（Task 6 已约束）。若编译报语法错，就是这里越界了。

- [ ] **Step 11: 运行测试，确认通过**

Run: `dotnet test src/launcher/tests/Tray.Tests.csproj`
Expected: PASS

- [ ] **Step 12: 编译托盘，确认 csc 接受新代码**

Run: `src\launcher\build.cmd`
Expected: `dist\dev-install\launcher\DshLauncher.exe` 生成成功，无 C# 版本语法错误

- [ ] **Step 13: Commit**

```bash
git add src/launcher/
git commit -m "feat(tray): resolve paths from install root and self-heal shortcuts"
```

---

### Task 9: ConfigHost 改造

**Files:**
- Modify: `src/confighost/AppEnv.cs`
- Modify: `src/confighost/HostBridge.cs`
- Modify: `src/confighost/Program.cs`
- Modify: `src/confighost/StartupManager.cs`
- Modify: `src/confighost/SelfTest.cs`
- Modify: `src/confighost/ConfigHost.csproj`
- Modify: `src/confighost/build.cmd`（编译列表加 `src\shared\PathResolver.cs`）
- Create: `src/confighost/tests/AppEnvTests.cs`

**Interfaces:**
- Consumes: Task 6 的 `LauncherPaths.PathResolver`
- Produces:
  - `AppEnv.Paths` —— `public static ResolvedPaths Paths { get; }`
  - `AppEnv.InstallRoot` → `Paths.InstallRoot`；`AppEnv.ConfigFile` → `Paths.DaemonConfig`；`AppEnv.DaemonExe` → `Paths.DaemonExe`；`AppEnv.AutostartSrcDir` → `Paths.LauncherDir`；`AppEnv.DefaultsPath` → `Paths.DefaultsJson`；新增 `AppEnv.BackupDir` → `Paths.BackupDir`；新增 `AppEnv.TrayJsonPath` → `Paths.TrayJson`。

- [ ] **Step 1: 写失败的测试**

创建 `src/confighost/tests/AppEnvTests.cs`：

```csharp
using System;
using System.IO;
using Xunit;
using LauncherPaths;

namespace ConfigHost.Tests
{
    public class AppEnvTests
    {
        [Fact]
        public void 安装根是exe目录的上一级()
        {
            string root = Path.Combine(Path.GetTempPath(), "dsh-env-" + Guid.NewGuid().ToString("N"));
            Directory.CreateDirectory(Path.Combine(root, "confighost"));
            var p = PathResolver.Resolve(Path.Combine(root, "confighost"));
            Assert.Equal(root, p.InstallRoot);
            Assert.Equal(Path.Combine(root, "confighost", "DshConfigHost.exe"), p.ConfigHostExe);
            Assert.Equal(Path.Combine(root, "daemon", "DshLauncherDaemon.exe"), p.DaemonExe);
            Assert.Equal(Path.Combine(root, "launcher"), p.LauncherDir);
        }
    }
}
```

在 `src/confighost/tests/ConfigHost.Tests.csproj` 的 `<ItemGroup>` 加
`<Compile Include="..\..\shared\PathResolver.cs" Link="PathResolver.cs" />`。

- [ ] **Step 2: 运行测试，确认失败或通过**

Run: `dotnet test src/confighost/tests/ConfigHost.Tests.csproj`
Expected: 通过（这条测的是 `PathResolver` 本身，Task 6 已实现）。**它的价值是回归保护**：Task 9 改 `AppEnv` 时若误用 `AppEnv.InstallRoot`，这里能发现。

- [ ] **Step 3: 改 `AppEnv.cs`**

```csharp
using LauncherPaths;

internal static class AppEnv
{
    public const string ConfigFileName  = "DshLauncherDaemon_Config.ps1";
    public const string DaemonExeName   = "DshLauncherDaemon.exe";
    public const string DaemonProcName  = "DshLauncherDaemon";
    public const string DefaultsFile    = "defaults.json";

    public static string HostDir { get; } = AppContext.BaseDirectory.TrimEnd('\\');

    public static ResolvedPaths Paths { get; } =
        PathResolver.Resolve(AppContext.BaseDirectory.TrimEnd('\\'));

    public static string InstallRoot      { get { return Paths.InstallRoot; } }
    public static string ConfigFile       { get { return Paths.DaemonConfig; } }
    public static string DaemonExe        { get { return Paths.DaemonExe; } }
    public static string AutostartSrcDir  { get { return Paths.LauncherDir; } }
    public static string DefaultsPath     { get { return Paths.DefaultsJson; } }
    public static string BackupDir        { get { return Paths.BackupDir; } }
    public static string TrayJsonPath     { get { return Paths.TrayJson; } }
    public static bool   ConfigExists     { get { return File.Exists(ConfigFile); } }
}
```

> `HostDir` 保留（`HostWindow.cs` / `PageTest.cs` 用它找 `wwwroot`）。

- [ ] **Step 4: 改 `HostBridge.cs`**

- `:194` `var dir = Path.Combine(AppEnv.InstallRoot, "_backup", ...)` → `Path.Combine(AppEnv.BackupDir, ...)`
- `:371` `JsonConfigPath()` 返回 `Path.Combine(AppEnv.InstallRoot, "DshLauncher", "DshLauncher.json")` → 返回 `AppEnv.TrayJsonPath`
- `:427` `daemonExe = Path.Combine(AppEnv.InstallRoot, "DshLauncherDaemon.exe")` → `AppEnv.DaemonExe`
- `:423-437` `SetOpenMode` 写 JSON 时，`daemonExe` **写相对安装根的相对路径**：若旧值是绝对路径且以 `AppEnv.InstallRoot` 开头 → 截断前缀并去掉前导 `\`；若旧值是绝对路径但不在安装根下 → 保留绝对值（无法相对化）；若无旧值 → 写 `daemon\DshLauncherDaemon.exe`。
- `:578-606` `ReadPortFromConfig()` —— 删掉整个"向上找 ConfigHost 目录"的循环，改为直接读 `AppEnv.ConfigFile`。

- [ ] **Step 5: 改 `Program.cs`**

- `:236-256` `ReadPort()` —— 同上，改为直接读 `AppEnv.ConfigFile`。
- `:110-116` 的诊断输出：增加 `dataDir=` 一行。

- [ ] **Step 6: 改 `StartupManager.cs`**

`SourcePath` 用的 `AppEnv.AutostartSrcDir` 现在指向 `launcher\`，**源码无需改**。但 `SourceNames` 的两个 `.lnk` 名保持不变（`LaunchDshLauncherDaemon.lnk` / `LaunchDshLauncher.lnk`）。**无需改动**——在 Step 8 的提交里确认即可。

- [ ] **Step 7: 改 `SelfTest.cs`**

`:37` 的 `Directory.Exists(AppEnv.InstallRoot)` 断言仍然成立。`:131-132` 检查 `InstallRoot` 下没有 `*.tmp-*` 残留 —— 仍成立。**断言值不需要改**（路径含义变了但断言本身是相对的）。

> 若 `SelfTest` 有任何**绝对路径字面量**断言，改成基于 `AppEnv.Paths` 计算。

- [ ] **Step 8: 让编译包含 `PathResolver.cs`**

`src/confighost/ConfigHost.csproj` 加：

```xml
<ItemGroup>
  <Compile Include="..\shared\PathResolver.cs" Link="PathResolver.cs" />
</ItemGroup>
```

`src/confighost/build.cmd` 的 `dotnet publish` 会自动按 csproj 编入，无需改命令行。

- [ ] **Step 9: 运行测试，确认通过**

Run: `dotnet test src/confighost/tests/ConfigHost.Tests.csproj`
Expected: PASS

- [ ] **Step 10: 编译 ConfigHost**

Run: `src\confighost\build.cmd`
Expected: `dist\dev-install\confighost\DshConfigHost.exe` 生成成功

- [ ] **Step 11: Commit**

```bash
git add src/confighost/
git commit -m "feat(confighost): resolve config, data and daemon paths from install root"
```

---

### Task 10: 脚本层改造

**Files:**
- Modify: `scripts/_Common.ps1`
- Modify: `scripts/Install.ps1`
- Modify: `scripts/Fixed.ps1`
- Modify: `scripts/Initialization.ps1`
- Modify: `scripts/Uninstall.ps1`
- Create: `scripts/tests/Scripts.Tests.ps1`

**Interfaces:**
- Consumes: Task 5 的 `docs/path-rules.md`
- Produces:
  - `_Common.ps1` 新增 `function Get-DataDir { param([string] $InstallRoot, [string] $Override) }` —— 实现 4 条优先级规则。
  - `_Common.ps1` 的 `Get-Layout` 改为 `param([string] $Root, [string] $DataDir)`，返回对象字段：
    `Root, DataDir, DaemonExe, ConfigPs1, LogDir, TrayDir, TrayExe, Json, LauncherShortcut, DaemonShortcut, AutostartDir, Vbs, Shortcut, TrayShortcut, ConfigHostDir, ConfigHostExe, WwwRoot, Template, DefaultsJson, BackupDir, InstallJson, PluginsDir`
    其中 `AutostartDir` = `TrayDir`（保留字段名减少改动面），新增 `LauncherShortcut` = `<root>\DshLauncher.lnk`、`DaemonShortcut` = `<root>\DshLauncherDaemon.lnk`、`InstallJson` = `<dataDir>\install.json`、`PluginsDir` = `<root>\plugins`。
  - `Install.ps1` 新增参数 `[string] $DataDir`；不给 → `%APPDATA%\DshLauncher\`；给了 → 用它（**并创建它**）。**发行安装器调用时不传该参数**。
  - `Uninstall.ps1` 第 [3] 段改为清**数据目录**（可选，默认否）。
  - `_Common.ps1` 新增 `function Merge-ConfigFromOld { param([string] $OldConfigPath, [string] $TemplatePath) }` —— 返回 `{ Text; Merged; Undetected }`，供 B3 的 `Migrate.ps1` 使用。
  - `Write-JsonConfig` 的 `daemonExe` 改写**相对安装根**的相对路径；`openMode` / `edgeAppId` 仍必须原样保留。

- [ ] **Step 1: 写失败的测试**

创建 `scripts/tests/Scripts.Tests.ps1`：

```powershell
. (Join-Path $PSScriptRoot 'TestFramework.ps1')

$repo = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
$common = Join-Path $repo 'scripts\_Common.ps1'
. $common
Set-StrictMode -Off    # _Common.ps1 开了 StrictMode 2.0，会让测试里访问未定义变量直接抛错

$t = New-TestDir -Prefix 'dsh-scripts'
try {
    $root = Join-Path $t 'root'
    New-Item -ItemType Directory -Force -Path (Join-Path $root 'launcher')   | Out-Null
    New-Item -ItemType Directory -Force -Path (Join-Path $root 'daemon')     | Out-Null
    New-Item -ItemType Directory -Force -Path (Join-Path $root 'confighost') | Out-Null

    # Get-DataDir 的 4 条优先级
    $data = Join-Path $root 'data'
    Assert-Equal (Join-Path $env:APPDATA 'DshLauncher') (Get-DataDir -InstallRoot $root) '没有 data 目录时用 APPDATA'
    New-Item -ItemType Directory -Force -Path $data | Out-Null
    Assert-Equal $data (Get-DataDir -InstallRoot $root) '有 data 目录时用它'
    $other = Join-Path $t 'other'
    Assert-Equal $other (Get-DataDir -InstallRoot $root -Override $other) '显式 override 优先'

    # Get-Layout 的新路径
    $layout = Get-Layout -Root $root -DataDir $data
    Assert-Equal (Join-Path $root 'daemon\DshLauncherDaemon.exe') $layout.DaemonExe 'daemon exe 路径'
    Assert-Equal (Join-Path $root 'launcher\DshLauncher.exe') $layout.TrayExe '托盘 exe 路径'
    Assert-Equal (Join-Path $root 'confighost\DshConfigHost.exe') $layout.ConfigHostExe '配置窗口 exe 路径'
    Assert-Equal (Join-Path $root 'log') $layout.LogDir '日志目录'
    Assert-Equal (Join-Path $data 'DshLauncherDaemon_Config.ps1') $layout.ConfigPs1 '配置文件在数据目录'
    Assert-Equal (Join-Path $data 'DshLauncher.json') $layout.Json '托盘 JSON 在数据目录'
    Assert-Equal (Join-Path $root 'DshLauncher.lnk') $layout.LauncherShortcut '根目录托盘快捷方式'
    Assert-Equal (Join-Path $root 'DshLauncherDaemon.lnk') $layout.DaemonShortcut '根目录 daemon 快捷方式'
    Assert-Equal (Join-Path $root 'launcher\LaunchDshLauncherDaemon.vbs') $layout.Vbs 'VBS 在 launcher 下'

    # Write-JsonConfig 写相对路径，且保留 openMode / edgeAppId
    $json = Join-Path $data 'DshLauncher.json'
    [System.IO.File]::WriteAllText($json, "{`r`n  `"daemonExe`": `"C:\old\DshLauncherDaemon.exe`",`r`n  `"webPort`": 3080,`r`n  `"openMode`": `"app`",`r`n  `"edgeAppId`": `"abcdefghijklmnopabcdefghijklmnop`"`r`n}")
    Write-JsonConfig -JsonPath $json -DaemonExePath $layout.DaemonExe -Port 3080 -InstallRoot $root
    $out = [System.IO.File]::ReadAllText($json)
    Assert-True ($out -match '"daemonExe": "daemon\\\\DshLauncherDaemon.exe"') 'daemonExe 必须写成相对路径'
    Assert-True ($out -match '"openMode": "app"') 'openMode 必须保留'
    Assert-True ($out -match '"edgeAppId": "abcdefghijklmnopabcdefghijklmnop"') 'edgeAppId 必须保留'

    # Review Focus #4：升级不能丢用户自定义配置（按键合并，不是整体覆盖）
    $tpl = Join-Path $root 'default-config.ps1'
    @'
$CONFIG_NODE_EXE    = "__DETECT_NODE_EXE__"
$CONFIG_DSH_CLI     = "__DETECT_DSH_CLI__"
$CONFIG_DSH_HOME    = "__DETECT_DSH_HOME__"
$CONFIG_PORT        = 3080
$CONFIG_HOST        = "127.0.0.1"
$CONFIG_FAKE_MACHINE = "__DETECT_FAKE_MACHINE__"
'@ | Set-Content -LiteralPath $tpl -Encoding UTF8

    $old = Join-Path $root 'old-config.ps1'
    @'
$CONFIG_NODE_EXE    = "D:\my\node.exe"
$CONFIG_DSH_HOME    = "C:\Users\me\.dsh"
$CONFIG_PORT        = 9999
$CONFIG_HOST        = "127.0.0.1"
'@ | Set-Content -LiteralPath $old -Encoding UTF8

    $m = Merge-ConfigFromOld -OldConfigPath $old -TemplatePath $tpl
    Assert-True ($null -ne $m) 'Merge-ConfigFromOld 必须返回结果'
    Assert-Equal 'D:\my\node.exe' $m.Merged['NODE_EXE'] '旧配置里的值必须保留'
    Assert-Equal 9999 $m.Merged['PORT'] '旧配置里的端口必须保留'
    Assert-True ($m.Text -match [regex]::Escape('D:\my\node.exe')) '合并结果文本里必须含旧值'
    Assert-True ($m.Text -notmatch '__DETECT_NODE_EXE__') '旧文件有的键不该留占位符'
    # 旧文件没有、机器上也探测不到的键 -> 保留占位符并报出来
    # （用一个虚构的键名，避免依赖本机到底装没装 node / dsh —— 那会让测试结果随机器而变）
    Assert-True ($m.Undetected -contains 'FAKE_MACHINE') '探测不到又旧文件没有的键必须报出来'
    Assert-True ($m.Text -match '__DETECT_FAKE_MACHINE__') '探测不到的键必须保留占位符'

    # ---- Review Focus #2：Test-InstallIntegrity 必须按已装组件判定 ----
    # 只装 daemon、不装 confighost 的安装根：confighost 相关项必须是 INFO，不能是 FAIL
    $partial = Join-Path $t 'partial'
    New-Item -ItemType Directory -Force -Path (Join-Path $partial 'daemon') | Out-Null
    New-Item -ItemType Directory -Force -Path (Join-Path $partial 'log')    | Out-Null
    Set-Content -LiteralPath (Join-Path $partial 'daemon\DshLauncherDaemon.exe') -Value 'x'
    $pdata = Join-Path $partial 'data'
    New-Item -ItemType Directory -Force -Path $pdata | Out-Null
    Copy-Item -LiteralPath $tpl -Destination (Join-Path $partial 'confighost\default-config.ps1') -Force -ErrorAction SilentlyContinue
    # 写一份能被解析的最小配置
    Set-Content -LiteralPath (Join-Path $pdata 'DshLauncherDaemon_Config.ps1') -Encoding UTF8 -Value @'
$CONFIG_NODE_EXE    = "D:\my\node.exe"
$CONFIG_DSH_CLI     = "C:\x\bin.js"
$CONFIG_DSH_HOME    = "C:\Users\me\.dsh"
$CONFIG_DSH_PROFILE = "web"
$CONFIG_WORKSPACE_DIR = "C:\ws"
$CONFIG_PORT        = 3080
$CONFIG_HOST        = "127.0.0.1"
$CONFIG_NO_OPEN     = $true
$CONFIG_PORT_CHECK_INTERVAL = 2
$CONFIG_PROC_CHECK_INTERVAL = 3
$CONFIG_DAEMON_PORT_ONLY_INTERVAL = 15
$CONFIG_LAUNCH_GRACE_SEC = 120
$CONFIG_STARTUP_TIMEOUT_SEC = 180
$CONFIG_RESTART_BACKOFF_MAX_SEC = 300
$CONFIG_GATEWAY_LOG_ENABLED = $true
'@
    $playout = Get-Layout -Root $partial -DataDir $pdata
    $res = Test-InstallIntegrity -Layout $playout
    $confighostFails = @($res | Where-Object {
        $_.Level -eq 'FAIL' -and ($_.Item -like '*DshConfigHost*' -or $_.Item -like '*index.html*')
    })
    Assert-Equal 0 $confighostFails.Count '没装 confighost 时，它的检查项不得判 FAIL（R3）'
    $trayFails = @($res | Where-Object { $_.Level -eq 'FAIL' -and $_.Item -like '*托盘*' })
    Assert-Equal 0 $trayFails.Count '没装 launcher 时，托盘检查项不得判 FAIL（R3）'
} finally {
    Remove-TestDir $t
}
```

- [ ] **Step 2: 运行测试，确认失败**

Run: `powershell -NoProfile -ExecutionPolicy Bypass -File scripts\tests\Run-Tests.ps1 -Filter Scripts`
Expected: FAIL —— `Get-DataDir` 不存在、`Get-Layout` 参数不匹配

- [ ] **Step 3: 在 `_Common.ps1` 实现 `Get-DataDir` 与新的 `Get-Layout`**

```powershell
# 数据目录的定位规则（与 docs/path-rules.md 一字不差，C# 侧同规则）
#   1. 显式 override 非空 -> 用它
#   2. $env:DSH_LAUNCHER_DATA 非空 -> 用它
#   3. <InstallRoot>\data\ 目录存在 -> 用它      （dev 树的标记）
#   4. 否则 -> %APPDATA%\DshLauncher\
function Get-DataDir {
    param(
        [Parameter(Mandatory=$true)][string] $InstallRoot,
        [string] $Override
    )

    if ($Override) { return $Override.TrimEnd('\') }
    if ($env:DSH_LAUNCHER_DATA) { return $env:DSH_LAUNCHER_DATA.TrimEnd('\') }

    $local = Join-Path $InstallRoot 'data'
    if (Test-Path -LiteralPath $local -PathType Container) { return $local.TrimEnd('\') }

    return (Join-Path $env:APPDATA 'DshLauncher').TrimEnd('\')
}
```

`Get-Layout` 改为：

```powershell
function Get-Layout {
    param(
        [Parameter(Mandatory=$true)][string] $Root,
        [string] $DataDir
    )

    $root = $Root.TrimEnd('\')
    if (-not $DataDir) { $DataDir = Get-DataDir -InstallRoot $root }

    $trayDir    = Join-Path $root 'launcher'
    $daemonDir  = Join-Path $root 'daemon'
    $hostDir    = Join-Path $root 'confighost'
    $data       = $DataDir.TrimEnd('\')

    return [PSCustomObject]@{
        Root             = $root
        DataDir          = $data
        DaemonExe        = Join-Path $daemonDir $script:DaemonExeName
        ConfigPs1        = Join-Path $data $script:ConfigPs1Name
        LogDir           = Join-Path $root 'log'
        TrayDir          = $trayDir
        TrayExe          = (Resolve-TrayExe -TrayDir $trayDir)
        Json             = Join-Path $data $script:JsonName
        LauncherShortcut = Join-Path $root $script:LauncherShortcutName
        DaemonShortcut   = Join-Path $root 'DshLauncherDaemon.lnk'
        AutostartDir     = $trayDir
        Vbs              = Join-Path $trayDir $script:VbsName
        Shortcut         = Join-Path $trayDir $script:ShortcutName
        TrayShortcut     = Join-Path $trayDir $script:TrayShortcutName
        ConfigHostDir    = $hostDir
        ConfigHostExe    = Join-Path $hostDir $script:ConfigHostExeName
        WwwRoot          = Join-Path $hostDir 'wwwroot'
        Template         = Join-Path $hostDir 'default-config.ps1'
        DefaultsJson     = Join-Path $data 'defaults.json'
        BackupDir        = Join-Path $data '_backup'
        InstallJson      = Join-Path $data 'install.json'
        PluginsDir       = Join-Path $root 'plugins'
    }
}
```

> `Resolve-TrayExe` 的 `dist\` 回退**删掉**——新布局里托盘 exe 恒在 `<root>\launcher\DshLauncher.exe`。但源码树里托盘 exe 在 `src\launcher\dist\`（Task 2 的 build.cmd 已改为直接输出到 dev 树），所以不需要回退。

- [ ] **Step 3b: 修 `_Common.ps1` 里两处硬编码的模板相对路径（否则 B3 的迁移必然失败）**

`_Common.ps1` 顶部（约 `:426`）有两行**不经过 `Get-Layout`** 的硬编码相对路径：

```powershell
$script:TemplateRelPath  = 'ConfigHost\default-config.ps1'
$script:DefaultsJsonRel  = 'ConfigHost\defaults.json'
```

新布局下模板在 `confighost\`、defaults.json 在数据目录。改成：

```powershell
$script:TemplateRelPath  = 'confighost\default-config.ps1'   # 相对安装根
$script:DefaultsJsonRel  = 'defaults.json'                    # 相对数据目录（不再相对安装根）
```

同时把用到它们的两处函数改为**从 `$Layout` 取**，不再自己拼：

- `Get-TemplatePath -Root` → 改为 `Get-TemplatePath -Layout`，返回 `$Layout.Template`。
- `Write-DefaultsJsonFromTemplate -Root` → 改为 `-Layout`，输出到 `$Layout.DefaultsJson`。

> **为什么这是阻塞项**：`Write-DefaultsJsonFromTemplate` 现在判断
> `Test-Path (Join-Path $Root $script:DefaultsJsonRel)` 并把结果写到
> `<Root>\ConfigHost\defaults.json` —— 新布局下这个目录不存在，函数会走
> `Write-Host '   [页面] 没有 ConfigHost 目录，跳过 defaults.json'` 然后**静默返回 $false**。
> 于是 `defaults.json` 永远不会生成，配置窗口的「恢复默认」按钮失效，
> 而 `Install.ps1` 的体检不会报错（它只记 WARN）。B3 的 `Migrate.ps1` 调用
> `Merge-ConfigFromOld -TemplatePath (Get-TemplatePath -Root ...)` 时更会拿到不存在的路径 →
> 返回 `$null` → 迁移直接失败退出 1。

- [ ] **Step 4: 改 `Write-JsonConfig`（`_Common.ps1:200-226`）**

签名改为：

```powershell
function Write-JsonConfig {
    param(
        [string] $JsonPath,
        [string] $DaemonExePath,
        [int]    $Port,
        [string] $InstallRoot
    )
```

`daemonExe` 写**相对安装根**的相对路径：
- 若 `$DaemonExePath` 以 `$InstallRoot` 开头 → 截掉前缀（含分隔符），写剩下的相对部分，并把 `\` 换成 `/`（或保持 `\` 并按 JSON 规则转义 —— **保持 `\` 并转义**，与现有风格一致）。
- 否则（不在安装根下）→ 写绝对路径。

`openMode` / `edgeAppId` 的读取与保留逻辑**一字不改**。

- [ ] **Step 5: 改 `Test-InstallIntegrity`（`_Common.ps1:669-854`）**

R3：按**已装组件**决定检查项。

```powershell
$components = @()
if (Test-Path -LiteralPath $Layout.DaemonExe  -PathType Leaf) { $components += 'daemon' }
if (Test-Path -LiteralPath $Layout.TrayExe    -PathType Leaf) { $components += 'launcher' }
if (Test-Path -LiteralPath $Layout.ConfigHostExe -PathType Leaf) { $components += 'confighost' }
```

- `daemon` 缺失 → 该项记 **INFO**（新增一个 INFO 级别的展示），不是 FAIL。
- `launcher` 缺失 → 同上。
- `confighost` 缺失 → 同上（**不再**额外报"运行 ConfigHost\build.cmd"）。
- 已装的组件 → 保持现有的 OK/FAIL 判定。
- 快捷方式检查：`DshLauncher.lnk` 与 `DshLauncherDaemon.lnk` 都改为**按组件存在性判定**——`launcher` 没装就不检查 `DshLauncher.lnk`；`daemon` 没装就不检查 `DshLauncherDaemon.lnk`。

`Show-Integrity` 的级别集合扩展为 `OK / INFO / WARN / FAIL`，INFO 用深灰色显示。

**必须同时改 `daemonExe` 的比较方式（否则体检永远 FAIL）**：
`_Common.ps1:763-771` 现在把 JSON 里的 `daemonExe` 与**绝对路径** `$Layout.DaemonExe` 比较。
R2 之后 JSON 里写的是**相对路径**，直接比会永远不等 → `Install.ps1:56-74` 退出 1 → Task 11 E2E 红。

改成"两种形式都接受"：

```powershell
$deRaw = ([regex]::Match($jt, '"daemonExe"\s*:\s*"((?:\\.|[^"\\])*)"')).Groups[1].Value
$deVal = ($deRaw -replace '\\\\','\')
# 相对路径按安装根解析；绝对路径原样用（兼容 0.3.0 写下的旧 JSON）
$deAbs = if ($deVal -and -not [System.IO.Path]::IsPathRooted($deVal)) {
    Join-Path $Layout.Root $deVal
} else {
    $deVal
}
if ($deAbs -and ($deAbs.TrimEnd('\') -ieq $Layout.DaemonExe.TrimEnd('\'))) {
    $r += [PSCustomObject]@{ Level='OK'; Item='DshLauncher.json daemonExe'; Detail='指向本目录' }
} else {
    $r += [PSCustomObject]@{ Level='FAIL'; Item='DshLauncher.json daemonExe'; Detail="指向别处：$deVal（应为相对路径 daemon\DshLauncherDaemon.exe）→ 运行 Initialization.cmd" }
}
```

**两处调用点必须补上 `-InstallRoot`**（否则写出来还是绝对路径，R2 与 E2E 都不成立）：

| 位置 | 改成 |
|---|---|
| `_Common.ps1:339`（`Invoke-Initialization` 第 2 步） | `Write-JsonConfig -JsonPath $Layout.Json -DaemonExePath $Layout.DaemonExe -Port $port -InstallRoot $Layout.Root` |
| `Fixed.ps1:111`（`Fix-TrayJson`） | 同上，传 `-InstallRoot $Layout.Root` |

- [ ] **Step 6: 改 `Install.ps1`**

- 新增参数 `[string] $DataDir`、`[string] $Version`、`[string] $StartupDir`。

  > **`-StartupDir` 是测试隔离所必需的**：`Invoke-Initialization` 会调用
  > `Sync-StartupShortcuts`，它默认写**真实的用户启动文件夹**
  > （`[Environment]::GetFolderPath(Startup)`，见 `_Common.ps1:638`）。
  > E2E 跑一次就会往用户的启动文件夹里塞/改两个 `.lnk` —— 不可接受的副作用。
  > `Sync-StartupShortcuts` 本来就有 `-StartupDir` 注入参数（`_Common.ps1:630-637`），
  > 只是 `Invoke-Initialization` 没透传出来。**本任务把它一路透传到 `Install.ps1`**，
  > E2E 测试传一个临时目录。默认不传时行为不变（写真实启动文件夹）。
- `$root = Get-InstallRoot -ScriptsDir $PSScriptRoot -Override $Root`（保持）。
- `$data = Get-DataDir -InstallRoot $root -Override $DataDir`。
- `$layout = Get-Layout -Root $root -DataDir $data`。
- **建数据目录**：`if (-not (Test-Path -LiteralPath $data)) { New-Item -ItemType Directory -Force -Path $data }`。
- 写 `install.json`（新文件）：
  ```json
  { "installRoot": "<root>", "version": "<version>", "components": ["launcher","confighost","daemon"], "installedAt": "<ISO8601>" }
  ```
  `components` 按**实际存在**的组件入口文件判定（与 `Test-InstallIntegrity` 同一套判定）。
  编码：UTF-8 **无 BOM**。

  **版本号从哪来（重要）**：`build/components.json` 只存在于**源码树**，用户机器上没有。
  所以 `Install.ps1` 取版本的顺序是：
  1. `-Version` 参数（**发行安装器**走这条：Inno 的 `[Run]` 把 `{#AppVersion}` 传进来）；
  2. 否则读 `<repo>\build\components.json` 的 `version`（**dev 初始化**走这条）；
  3. 都拿不到 → 写 `0.0.0-unknown` 并打印一行 WARN。

  ```powershell
  $ver = $Version
  if (-not $ver) {
      $manifest = Join-Path (Split-Path -Parent $PSScriptRoot) 'build\components.json'
      if (Test-Path -LiteralPath $manifest) {
          try { $ver = (Get-Content -LiteralPath $manifest -Raw | ConvertFrom-Json).version } catch { $ver = $null }
      }
  }
  if (-not $ver) {
      $ver = '0.0.0-unknown'
      Write-Host '   [WARN] 取不到版本号（无 -Version，且找不到 build\components.json）' -ForegroundColor Yellow
  }
  ```

  > 这条是 B3 的硬前置：B3 的 `[Run]` 必须传 `-Version {#AppVersion}`，
  > 否则装出来的 `install.json` 里版本号是 `0.0.0-unknown`。
- **新建根目录的 `DshLauncherDaemon.lnk`**（新文件，指向 `<root>\daemon\DshLauncherDaemon.exe`）。
- **把 `launcher\` 下的两个自启源 `.lnk` 与 `LaunchDshLauncherDaemon.vbs` 建出来**（`Write-AllAutostartShortcuts` 已存在，改路径即可）。
- **`Write-JsonConfig` 改传 `-InstallRoot $root`**。
- `Invoke-Initialization` 的第 [5] 步（生成配置）改为**写到数据目录**。
- 结尾提示语里的路径改为新布局。

- [ ] **Step 7: 改 `Fixed.ps1` / `Initialization.ps1`**

两者都用 `Get-Layout -Root $root`（不带 `-DataDir`，让它按规则解析）。
`Fixed.ps1` 的备份目录改为 `$Layout.BackupDir`（数据目录下的 `_backup`）。
`Initialization.ps1` 收敛为「重建 4 个 `.lnk` + 体检」，不再改 JSON 的 `daemonExe`（它已经是相对路径，搬目录后不用改）。

> **⚠️ 两个脚本都必须新增 `-DataDir` 参数并传给 `Get-Layout`**（2026-12-07 lead 实测补正）：
> 原文写的"不带 `-DataDir`，让它按规则解析"在**发行版**上是对的（走 APPDATA），
> 但在 **dev 树 / 测试树**上是错的 —— 那棵树的数据目录是 `<root>\data`，
> 而 `Get-Layout` 的自动解析依赖"`<root>\data` 目录**已经存在**"。
> 当它不存在时（例如安装到全新目录、或测试用 `-DataDir` 指到别处），
> `Fixed` 会跑去改 `%APPDATA%\DshLauncher\` 那份配置，
> 而用户/dev 树那份**根本没被修**——且退出码是 0，看起来"修好了"。
>
> 改法：
> ```powershell
> param( ..., [string] $DataDir )          # 与 Install.ps1 / Uninstall.ps1 同名同义
> ...
> $layout = Get-Layout -Root $root -DataDir $DataDir
> ```
> 验收：`Fixed.ps1 -Root <树> -DataDir <数据>` 跑 `-Fix 1` 时，
> **必须改的是 `<数据>` 里那份配置**，并且 `_backup` 也落在 `<数据>\` 下。

- [ ] **Step 8: 改 `Uninstall.ps1`**

第 [3] 段「用户数据」的目标从 `$layout.LogDir` + `$layout.ConfigPs1` 改为**整个数据目录** `$layout.DataDir`：

```powershell
Describe-Targets @($layout.DataDir)
$do3 = Ask-YesNo -Question ('   要删除用户数据目录（配置、token、defaults）吗？' ) -Preset $Answer3
if ($do3) {
    Remove-Target -Path $layout.DataDir -Label '用户数据目录'
}
```

第 [2] 段「删除安装目录内容」：`_backup` 已移出安装根，`$keep = @('_backup')` 改为 `$keep = @()`。

> **但 `$keep = @()` 有一个严重前提必须同时满足**（审查发现）：
> `Uninstall.ps1:103` 用 `Get-InstallRoot -ScriptsDir $PSScriptRoot` 推导安装根。
> 从 `scripts\uninstall.cmd` 启动时，`$PSScriptRoot` 是**仓库的 `scripts\`**，
> 推导出的"安装根"是**仓库根** —— 第 [2] 段会把整个仓库删掉。
> 原布局靠 `$keep=@('_backup')` + "scripts 最后删"侥幸没炸，新布局下这个保护没了。
>
> **必须在 `Uninstall.ps1` 里加一道硬闸**（放在算出 `$root` 之后、任何删除之前）：
>
> ```powershell
> # 安全闸：本脚本既可能从安装根外的 scripts\ 启动，也可能由 uninstall.exe 传 -Root 启动。
> # 只有"看起来真的像一个安装根"时才允许删它。
> $looksLikeInstall = (Test-Path -LiteralPath (Join-Path $root 'daemon\DshLauncherDaemon.exe')) -or
>                     (Test-Path -LiteralPath (Join-Path $root 'launcher\DshLauncher.exe')) -or
>                     (Test-Path -LiteralPath (Join-Path $root 'uninstall.exe'))
> if (-not $looksLikeInstall) {
>     Write-Host ''
>     Write-Host ("拒绝删除：{0} 不像一个安装根（缺 daemon\ / launcher\ / uninstall.exe）。" -f $root) -ForegroundColor Red
>     Write-Host '  如果安装目录在别处，请用 -Root <路径> 明确指定。' -ForegroundColor Yellow
>     exit 2
> }
> ```
>
> 这道闸同时覆盖三种情况：① 从 `scripts\uninstall.cmd` 误启动（仓库根没有 `daemon\` → 拒绝）；
> ② 由 `uninstall.exe` 传 `-Root` 正常卸载（有 `uninstall.exe` → 通过）；
> ③ 用户手工 `-Root` 指到错误目录（不像安装根 → 拒绝）。

- [ ] **Step 9: 实现 `Merge-ConfigFromOld`（`_Common.ps1`）**

```powershell
# 按键合并旧配置与默认模板：旧文件有的键保留旧值，
# 旧文件没有的键用模板值，模板里的 __DETECT_*__ 占位符用本机探测结果补齐。
# 绝不用模板整体覆盖用户的配置。
function Merge-ConfigFromOld {
    param(
        [Parameter(Mandatory=$true)][string] $OldConfigPath,
        [Parameter(Mandatory=$true)][string] $TemplatePath
    )

    $tpl = Get-TemplateRuntimeText -TemplatePath $TemplatePath
    if ($null -eq $tpl) { return $null }

    $oldText = $null
    if (Test-Path -LiteralPath $OldConfigPath -PathType Leaf) {
        $oldText = [System.IO.File]::ReadAllText($OldConfigPath, [System.Text.Encoding]::UTF8)
    }

    $oldVals = @{}
    if ($oldText) { $oldVals = Get-ConfigValuesFromText -Text $oldText }

    $det = Get-DetectedMachineValues
    $merged = @{}
    $undetected = @()

    foreach ($m in [regex]::Matches($tpl, '__DETECT_([A-Z0-9_]+)__')) {
        $key = $m.Groups[1].Value
        if ($oldVals.ContainsKey($key)) {
            $merged[$key] = $oldVals[$key]
        } elseif ($det.ContainsKey($key)) {
            $merged[$key] = $det[$key]
        } else {
            $undetected += $key
        }
    }

    # 非占位符的键：旧文件有就保留旧的，没有就用模板的
    $tplVals = Get-ConfigValuesFromText -Text $tpl -SkipPlaceholders
    foreach ($k in $tplVals.Keys) {
        if (-not $merged.ContainsKey($k)) {
            if ($oldVals.ContainsKey($k)) { $merged[$k] = $oldVals[$k] }
            else { $merged[$k] = $tplVals[$k] }
        }
    }

    # 把合并结果写回模板文本（保持模板的注释与顺序）
    # 用 MatchEvaluator 而不是字符串替换：路径里可能含 '$'，
    # 交给 .NET 的替换解析器会被当成 $1 / $name 之类的组引用而吃掉。
    $text = $tpl
    foreach ($k in $merged.Keys) {
        $v = $merged[$k]
        $rendered = if ($v -is [bool]) { if ($v) { '$true' } else { '$false' } }
                    elseif ($v -is [int]) { [string]$v }
                    else { '"' + ([string]$v).Replace('"','\"') + '"' }
        $rx = '(?m)^(\s*\$CONFIG_' + [regex]::Escape($k) + '\s*=\s*).*$'
        $text = [regex]::Replace($text, $rx, [System.Text.RegularExpressions.MatchEvaluator]{
            param($m)
            $m.Groups[1].Value + $rendered
        })
    }

    return @{ Text = $text; Merged = $merged; Undetected = $undetected }
}
```

> 若 `$rendered` 在委托里取不到值（PowerShell 的脚本块→委托转换在个别版本上作用域行为不同），
> 改成 `$text = [regex]::Replace($text, $rx, ([scriptblock]{ param($m) $m.Groups[1].Value + $rendered }).GetNewClosure())`。
> **不要退回字符串替换**——路径里的 `$` 会被 .NET 的替换解析器吃掉。

> 替换正则要**逐键**替换，且只替换模板里已存在的行（模板是骨架）。

- [ ] **Step 10: 运行测试，确认通过**

Run: `powershell -NoProfile -ExecutionPolicy Bypass -File scripts\tests\Run-Tests.ps1 -Filter Scripts`
Expected: 退出码 0

- [ ] **Step 11: 全部 PS 测试通过**

Run: `powershell -NoProfile -ExecutionPolicy Bypass -File scripts\tests\Run-Tests.ps1`
Expected: 退出码 0

- [ ] **Step 12: Commit**

```bash
git add scripts/
git commit -m "feat(scripts): move user data to data dir and adopt new layout"
```

---

### Task 11: 端到端验收

**Files:**
- Create: `scripts/tests/E2E.Tests.ps1`

**Interfaces:**
- Consumes: Task 2/5/8/9/10 的全部产出
- Produces: 一个端到端测试，证明三件事：dev 树能跑、搬走还能跑、**真机 APPDATA 一个字节都没被碰**。

- [ ] **Step 1: 写失败的测试**

创建 `scripts/tests/E2E.Tests.ps1`：

```powershell
. (Join-Path $PSScriptRoot 'TestFramework.ps1')

$repo = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path

# ---- 准备：编译 dev 树 ----
# 必须检查退出码：静默丢弃构建失败会让"用旧二进制跑测试"通过，这是最危险的一种假绿。
foreach ($b in @('src\launcher\build.cmd', 'src\confighost\build.cmd', 'src\daemon\build.cmd')) {
    $cmd = Join-Path $repo $b
    & cmd /c "`"$cmd`""
    Assert-Equal 0 $LASTEXITCODE ('构建必须成功: ' + $b)
}

$dev = Join-Path $repo 'dist\dev-install'
Assert-True (Test-Path (Join-Path $dev 'launcher\DshLauncher.exe'))   'dev 树缺托盘'
Assert-True (Test-Path (Join-Path $dev 'confighost\DshConfigHost.exe')) 'dev 树缺配置窗口'
Assert-True (Test-Path (Join-Path $dev 'daemon\DshLauncherDaemon.exe')) 'dev 树缺 daemon'

# ---- 真机 APPDATA 的指纹（跑之前）----
$realData = Join-Path $env:APPDATA 'DshLauncher'
function Get-Fingerprint {
    param([string]$Dir)
    if (-not (Test-Path -LiteralPath $Dir)) { return '<absent>' }
    $sb = New-Object System.Text.StringBuilder
    Get-ChildItem -LiteralPath $Dir -Recurse -File -Force -ErrorAction SilentlyContinue |
        Sort-Object FullName | ForEach-Object {
            [void]$sb.Append($_.FullName.Substring($Dir.Length))
            [void]$sb.Append('|')
            [void]$sb.Append((Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256).Hash)
            [void]$sb.Append("`n")
        }
    return $sb.ToString()
}
$before = Get-Fingerprint $realData

# Review Focus #3 的前提：真机数据目录**存在且非空**，否则"没变"是空转的（<absent> == <absent>）。
# 本机可能确实还没装过；那就放一个哨兵文件，让"是否被改动"变成可观测的。
$sentinel = Join-Path $realData 'test-sentinel-do-not-delete.txt'
$sentinelCreated = $false
if (-not (Test-Path -LiteralPath $realData)) {
    New-Item -ItemType Directory -Force -Path $realData | Out-Null
    $sentinelCreated = $true
}
if (-not (Test-Path -LiteralPath $sentinel)) {
    [System.IO.File]::WriteAllText($sentinel, 'sentinel-' + [guid]::NewGuid().ToString('N'))
    $sentinelCreated = $true
}
$before = Get-Fingerprint $realData
Assert-True ($before.Length -gt 0) '真机数据目录指纹不能为空，否则这条测试是空转的'

# ---- dev 初始化（复用安装脚本本身）----
$devData = Join-Path $dev 'data'
# -StartupDir 指向临时目录：绝不能让测试改动用户真实的启动文件夹
$fakeStartup = Join-Path $env:TEMP ('dsh-startup-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Force -Path $fakeStartup | Out-Null
try {
    & powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $repo 'scripts\Install.ps1') `
        -Root $dev -DataDir $devData -StartupDir $fakeStartup 2>&1 | Out-Null
    Assert-Equal 0 $LASTEXITCODE 'dev 初始化必须成功'
} finally {
    Remove-Item -LiteralPath $fakeStartup -Recurse -Force -ErrorAction SilentlyContinue
}

Assert-True (Test-Path (Join-Path $devData 'install.json')) 'dev 树必须有 install.json'
Assert-True (Test-Path (Join-Path $devData 'DshLauncherDaemon_Config.ps1')) 'dev 树必须生成配置'
Assert-True (Test-Path (Join-Path $dev 'DshLauncher.lnk')) 'dev 树必须有根目录托盘快捷方式'
Assert-True (Test-Path (Join-Path $dev 'DshLauncherDaemon.lnk')) 'dev 树必须有根目录 daemon 快捷方式'

# ---- Review Focus #3：真机 APPDATA 一个字节都没变 ----
$after = Get-Fingerprint $realData
Assert-Equal $before $after 'dev 运行不得改动真机 %APPDATA%\DshLauncher 的任何文件'

# 清理哨兵（只在本次测试自己建的时候删，不碰用户真实数据）
if ($sentinelCreated) {
    Remove-Item -LiteralPath $sentinel -Force -ErrorAction SilentlyContinue
    # 如果目录是本次建的且已空，一并删掉
    if (@(Get-ChildItem -LiteralPath $realData -Force -ErrorAction SilentlyContinue).Count -eq 0) {
        Remove-Item -LiteralPath $realData -Force -ErrorAction SilentlyContinue
    }
}

# ---- Review Focus #1：整个 dev 树搬到别处后仍可用 ----
$moved = Join-Path $env:TEMP ('dsh-moved-' + [guid]::NewGuid().ToString('N'))
Copy-Item -LiteralPath $dev -Destination $moved -Recurse -Force
try {
    $outJson = Join-Path $env:TEMP ('dsh-moved-' + [guid]::NewGuid().ToString('N') + '.json')
    & (Join-Path $moved 'daemon\DshLauncherDaemon.exe') -PrintPaths -OutFile $outJson
    $j = (Get-Content -LiteralPath $outJson -Raw | ConvertFrom-Json)
    Remove-Item -LiteralPath $outJson -Force -ErrorAction SilentlyContinue
    Assert-Equal $moved $j.InstallRoot '搬走后的安装根必须跟着走'
    Assert-Equal (Join-Path $moved 'data') $j.DataDir '搬走后的数据目录必须跟着走'

    # 托盘 JSON 里写的是相对路径，搬到别处后仍应解析到新位置
    $json = Get-Content (Join-Path $moved 'data\DshLauncher.json') -Raw
    Assert-True ($json -match '"daemonExe": "daemon\\\\DshLauncherDaemon.exe"') '托盘 JSON 必须写相对路径'
} finally {
    Remove-Item -LiteralPath $moved -Recurse -Force -ErrorAction SilentlyContinue
}
```

- [ ] **Step 2: 运行测试，确认失败（红阶段）**

Run: `powershell -NoProfile -ExecutionPolicy Bypass -File scripts\tests\Run-Tests.ps1 -Filter E2E`
Expected: FAIL，且**失败原因必须是"功能没实现"**，不是"测试写错"：
- `Install.ps1` 没有 `-StartupDir` / `-DataDir` 参数 → 报参数绑定错误；或
- `dist\dev-install\data\install.json` 不存在；或
- `DshLauncherDaemon.exe -PrintPaths -OutFile` 不产出文件。

> **这一步不能跳过**。E2E 是最后一道闸，如果它一写出来就绿，说明它什么都没测。
> 若它立即通过，检查是不是读了上一轮遗留的 `dist\dev-install\` 产物 ——
> 先 `Remove-Item dist\dev-install -Recurse -Force` 再跑。

- [ ] **Step 3: 修到通过**

按测试报错逐项修。**只允许改实现，不许改这个测试的断言**（除了当断言与 spec 明确冲突时，此时在提交信息里说明）。

- [ ] **Step 4: 全部测试通过**

```bash
powershell -NoProfile -ExecutionPolicy Bypass -File scripts/tests/Run-Tests.ps1
dotnet test src/launcher/tests/Tray.Tests.csproj
dotnet test src/confighost/tests/ConfigHost.Tests.csproj
node --test src/tools/test-page-logic.mjs
```
Expected: 四项全绿

- [ ] **Step 5: Commit**

```bash
git add scripts/tests/E2E.Tests.ps1
git commit -m "test: end-to-end coverage for dev tree, relocation and APPDATA isolation"
```

---

## 完成标准

B0–B2 完成时，下列每一条都必须**实际验证过**，不是"应该成立"：

1. `src/{launcher,confighost,daemon,tools}` 布局就位，仓库根不再有散落的 `.cmd` 与 `DshLauncherDaemon.ps1`。
2. 三条构建链各自产出可运行文件，且落在 `dist\dev-install\` 的正确位置。
3. `dist\dev-install\` 与发行布局同构；发行树**不含** `data\`、`scripts\`、`autostart\`。
4. 用户数据全部在数据目录；发行版在 `%APPDATA%\DshLauncher\`，dev 树在 `dist\dev-install\data\`。
5. 整个 dev 树复制到别处后，daemon、托盘、配置窗口都能正确定位自己的路径。
6. dev 跑完，真机 `%APPDATA%\DshLauncher\` 逐字节不变。
7. 组件缺失时降级而非报错。
8. 托盘启动时自愈 4 个 `.lnk`。
9. PS 与 C# 的路径解析结果逐字段一致。
10. 旧的 `Install` / `Initialization` 不修改 `DshLauncherDaemon_Config.ps1` 的契约保持不变；只有 `Fixed` 会整体覆盖，且先备份。

## 与 B3 计划的衔接

B3（`docs/superpowers/plans/2026-12-04-installer.md`）依赖本计划产出的：

- `build/components.json`（组件清单、版本号、`appId`）
- `build/Build-Release.ps1`（组装发行树）
- `_Common.ps1` 的 `Get-DataDir` / `Get-Layout` / `Merge-ConfigFromOld` / `Write-JsonConfig`
- `scripts/Install.ps1` 的 `-DataDir` 参数与 `install.json` 写入
- `scripts/Uninstall.ps1` 的三段式（数据目录成为第 [3] 段的目标）
- `src/shared/PathResolver.cs`（供 `uninstall.exe` 载体引用）
- `dist/dev-install/` 的布局约定
