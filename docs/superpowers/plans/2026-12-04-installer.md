# 安装器与收尾实施计划（B3–B4）

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 用 Inno Setup 6 做出一份可勾选组件、可重复安装、可迁移旧版本、可卸载且不误删用户数据的 `Install.exe`；用自研的 `uninstall.exe` 薄载体承载唯一一份卸载实现；最后退休手工同步清单与发布副本树，把仓库和文档收拾成与新布局一致的样子。

**Architecture:** 组件清单是唯一真相（`build/components.json`），`build/Build-Release.ps1` 据此**生成** `build/installer/DshLauncher.iss`，`.iss` 里只有 `[Code]` 与 `[CustomMessages]` 是手写的，其余段落全部由清单生成，并用 `-CheckIss` 保证"生成的 == 仓库里提交的"。安装器本体只做**三态检测**（读 `%APPDATA%\DshLauncher\install.json` 判定安装/修复/卸载），所有业务逻辑（探测 node.exe 与 dsh CLI、写配置、推导 defaults.json、建快捷方式、体检）都在 `scripts\*.ps1` 里，由 Inno 内嵌进 `{tmp}`、安装后执行、随即删除。卸载走 `scripts\Uninstall.ps1` 这**唯一一份**实现，`uninstall.exe` 只是个把它从 `%TEMP%` 跑起来的载体。

**Tech Stack:** Inno Setup 6.7.3（`iscc.exe`，装在工作区 `tools\innosetup\`）、PowerShell 5.1（脚本层）、C# / .NET 8（`uninstall.exe` 载体，`net8.0-windows` 自包含单文件）、KGet 1.8.0（下载）、零依赖 PowerShell 断言基座（`scripts\tests\Run-Tests.ps1`）。

**Spec:** `docs/superpowers/specs/2026-12-04-layout-restructure-design.md`（v3，§4.2 / §5.2 / §5.3 / §6 / §7 / §10）

**配套计划:** `docs/superpowers/plans/2026-12-04-layout-restructure.md`（B0–B2，由 lead 负责）。**本计划假设 B0–B2 已完成**，直接消费它们产出的 `build/components.json`、`build/Build-Release.ps1`、`build/Check-Toolchain.ps1`、`scripts/_Common.ps1`（含 `Get-DataDir` / `Get-Layout` / `Merge-ConfigFromOld`）、`scripts/Install.ps1`（含 `-DataDir` / `-Version` / `-StartupDir`）、`scripts/Uninstall.ps1`、`src/shared/PathResolver.cs`（`LauncherPaths` 命名空间）、`scripts/tests/Run-Tests.ps1`。

**审查状态:** 本计划经独立审查（2026-12-04），9 个 Blocker / 9 个 Major 已修入正文。
其中最关键的几条，实现时必须守住：
- **迁移只搬用户数据，不覆盖 Inno 刚装好的二进制**（`[Files]` 先于 `[Run]` 执行）
- **`.iss` 里 GUID 的花括号必须转义成 `{{…}}`**，否则 iscc 编译失败或写错 ARP 键
- **`[CustomMessages]` 需要同时生成 `[Languages]` 段**，换行用 `%n`、占位符用 `%1`
- **`uninstall.exe` 内嵌 `Uninstall.ps1` 时不能重复写 BOM**（源文件已带 BOM）
- **`[Run]` 必须带 `logoutput`**，否则 `Install.ps1` 失败会被 Inno 静默吞掉

---

## Global Constraints

以下每一条都来自 spec 或实测，**所有任务隐含包含本节**。

- **PowerShell 版本**：全部测试与脚本都跑在 **Windows PowerShell 5.1**（`powershell.exe`），
  不是 `pwsh` 7。因此：
  - **禁止** `-AsByteStream`（PS≥6 才有）、`-Encoding Byte` 也不可靠 ——
    读写字节一律用 .NET API：
    ```powershell
    [System.IO.File]::WriteAllBytes($path, [byte[]](0x78))          # 写一个字节
    [System.IO.File]::ReadAllBytes($path)[0..2]                     # 读前 3 字节
    [System.IO.File]::ReadAllText($path, [System.Text.Encoding]::UTF8)
    ```
  - 需要建"内容无关紧要的假文件"时用 `[System.IO.File]::WriteAllText($path, 'x')`，
    不要用 `-Encoding Byte`。

- **业务逻辑只在 PowerShell**：Inno 的 `[Code]` 段**只做三态检测**（读 `install.json` 决定进哪条路径）+ 两个纯机械动作（`[Run]` 的 `Check` 函数、安装器把自身复制进 `{app}`）。**禁止**在 Pascal 里探测 node.exe / dsh CLI、写配置、推导 defaults.json、建快捷方式、做体检。
- **不申请管理员权限**：全链路 per-user。`[Setup]` 必须 `PrivilegesRequired=lowest`，`PrivilegesRequiredOverridesAllowed=`（留空 = 不给"以管理员身份安装"的入口），任何地方都不许写 HKLM、不许 `runascurrentuser`。
- **卸载逻辑只有一份**：`scripts/Uninstall.ps1` 是唯一实现；`uninstall.exe` 是**薄载体**（复制自身到 `%TEMP%` → 释放两个 ps1 → 跑 ps1 → 删安装根），不得出现第二份卸载逻辑。
- **组件清单只有一份**：`build/components.json`。`.iss` 的 `[Components]` / `[Files]` / `[Run]` / `[Registry]` / `[Icons]` **全部由它生成**；`.iss` 里只有 `[Code]` 与 `[CustomMessages]` 是手写的（这两段是行为代码，不是清单数据）。CI 检查：生成的 `.iss` 必须与仓库里提交的**逐字节相同**，否则构建失败。
- **四个组件全部可勾选**：`launcher` / `confighost` / `daemon` 默认勾选，`plugins` 默认不勾。必须定义 `Types: Name: "custom"; Flags: iscustom`，否则 Inno 只允许选安装类型、不允许逐个勾选。
- **`install.json` 住在数据目录**：发行版 = `%APPDATA%\DshLauncher\install.json`；dev 树 = `dist\dev-install\data\install.json`。**真机安装绝不能被 dev 运行影响**。它的读写只有 `_Common.ps1` 里的一份实现。
- **数据目录的判定两边必须一致**：`<安装根>\data\` 目录存在 → 用它；否则 `%APPDATA%\DshLauncher\`。**Inno 的 `[Code]` 与 PowerShell 都必须用 `APPDATA` 环境变量**（不是 `{userappdata}` 这个 CSIDL 常量），否则两边的判断会分叉，而且测试无法重定向。
- **安装根目录里只应有**：4 个组件文件夹 + `log\` + 2 个 `.lnk` + `Install.exe` + `uninstall.exe`。**没有** `scripts\`、`data\`、`autostart\`、`_backup\`。
- **版本号唯一来源**：`build/components.json` 的 `version`。它经 `.iss` 生成器进 `AppVersion`，经 `Build-Release.ps1` 进 daemon 脚本、托盘 `build.cmd`、`dotnet publish -p:Version=`。
- **`.cmd` 纯 ASCII**：批处理按控制台代码页解析，中文会依赖机器 locale。新加的 `.cmd` 一律纯 ASCII。
- **`.ps1` 编码**：含中文的 `.ps1` 一律 **UTF-8 带 BOM**（Windows PowerShell 5.1 读无 BOM 的中文脚本会乱码）。仓库现有 `.ps1` 都是带 BOM 的（`EF BB BF`）。
- **下载必须用 kget**：`D:\Program Files (x86)\KGet\kget.exe`（可能不在 PATH 上，用全路径）。
- **不改源码 ≠ 生效**：三个二进制分别由 PS2EXE / `csc.exe` / `dotnet publish` 产出。本批次的验收一律以**重新编译后的产物**为准。
- **测试不许碰真机状态**：需要真实安装树的测试一律在 `%TEMP%` 下造一次性目录，且必须把 `%APPDATA%` / `%LOCALAPPDATA%` 重定向到临时目录再跑；跑完要清理 `HKCU` 下自己写的键。
- **组件存在与否只按入口文件判定**（`File.Exists`），不读清单、不看注册表。

---

## Review Focus

spec 是愿景文档，它没说的事不等于可以出错。以下 5 条最可能咬人，**每条都有一个测试钉在拥有该代码的任务里**（对应测试名见各任务）。

1. **用户只勾了部分组件** —— 他可能只勾 `launcher`，或装完手删 `confighost\DshConfigHost.exe`。此时安装必须**只落盘被勾的组件**、`install.json` 的 `components` 必须与之一致、托盘与体检必须**降级**（隐藏入口、记 INFO），不能抛异常、不能满屏 FAIL。
   → 测试：`Installer.Tests.ps1 :: 只勾一个组件时只落盘一个组件`（Task 7）、`InstallJson.Tests.ps1 :: components 按入口文件判定`（Task 2）
2. **dev 跑一次就把真机安装记录顶掉** —— 真机 `%APPDATA%\DshLauncher\install.json` 被覆盖后，`Install.exe` 的三态检测就会把"已安装"误判成"全新安装"。
   → 测试：`InstallJson.Tests.ps1 :: 写 dev 树不碰真机 APPDATA`（Task 2）、`Migrate.Tests.ps1 :: 不是旧布局时真机 APPDATA 逐字节不变`（Task 3）
3. **升级把用户自定义配置弄丢** —— 旧 `DshLauncherDaemon_Config.ps1` 里的端口、`NODE_EXE`、`DSH_HOME` 必须活下来；探测不到的机器相关值必须**保留 `__DETECT_*__` 占位符并报 WARN**，绝不能编一个假路径。
   → 测试：`Migrate.Tests.ps1 :: 旧配置里的自定义值必须活下来`（Task 3）
4. **卸载器删不掉自己所在的安装根** —— 载体若还住在 `{app}\uninstall.exe` 里，安装根就删不掉；且用户在第 [3] 段答"否"时，用户数据（配置 / token / defaults）必须**原样留下**。
   → 测试：`UninstallCarrier.Tests.ps1 :: 载体把自身搬出安装根并释放两个 ps1`（Task 4）、`UninstallReg.Tests.ps1 :: 答否时用户数据仍在`（Task 5）
5. **Inno 与 PowerShell 对"数据在哪"判断不一致** —— 一个用 `{userappdata}`（CSIDL）、另一个用 `%APPDATA%`（环境变量）时，安装器会修 A 处、却把安装记录写到 B 处。
   → 测试：`Installer.Tests.ps1 :: 从别处启动 Install.exe 能识别既有安装`（Task 7，断言日志里的 `DSHSTATE=REPAIR` 与 `DSHROOT=`）

---

## 文件结构

**新建**

| 路径 | 职责 |
|---|---|
| `build/Install-InnoSetup.ps1` | 用 kget 下载 + 校验 + 静默安装 Inno Setup 到 `tools\innosetup\`（不入 git） |
| `build/installer/code.iss` | 手写的 `[Code]` 段（三态检测 + 两个机械动作）—— 生成器原样拼进 `.iss` |
| `build/installer/messages.iss` | 手写的 `[CustomMessages]` 段（中文界面文案） |
| `build/installer/DshLauncher.iss` | **生成物**（提交进仓库）：`Build-Release.ps1` 产出，`-CheckIss` 校验 |
| `src/uninstaller/DshLauncherUninstaller.csproj` | `uninstall.exe` 载体工程（net8.0-windows 自包含单文件） |
| `src/uninstaller/Program.cs` | 载体的全部逻辑 |
| `scripts/Migrate.ps1` | 旧布局迁移 |
| `scripts/tests/InstallJson.Tests.ps1` | install.json 读写 |
| `scripts/tests/Migrate.Tests.ps1` | 迁移与按键合并 |
| `scripts/tests/UninstallCarrier.Tests.ps1` | 卸载载体 |
| `scripts/tests/UninstallReg.Tests.ps1` | 卸载时清 ARP 条目 |
| `scripts/tests/InnoScript.Tests.ps1` | `.iss` 生成器与 `-CheckIss` |
| `scripts/tests/Installer.Tests.ps1` | 端到端：静默安装 / 组件勾选 / 三态检测 |

**修改**

`scripts/_Common.ps1`、`scripts/Install.ps1`、`scripts/Uninstall.ps1`、`build/Build-Release.ps1`、`.gitignore`、`README.md`、`README.en.md`、`README_DSH.md`、`src/launcher/README.md`、`src/confighost/README.md`、`scripts/README.md`、`plugins/README.md`、`assets/README.md`、`docs/config-host.md`。

**删除**

`scripts/Sync-Release.ps1`、`同步到发布版.cmd`（仓库根）、本地未入库的 `dsh-web-launcher-daemon\` 发布副本树、仓库根的两个 `dsh-web-launcher-daemon-v0.*.0.zip`。

---

### Task 1: 把 Inno Setup 6.7.3 装进工作区（B3）

**Files:**
- Create: `build/Install-InnoSetup.ps1`（UTF-8 **带 BOM**）
- 产物（不入库）：`tools\innosetup\`（B0 的 Task 1 已把 `tools/innosetup/` 写进 `.gitignore`，本任务不重复改）

**Interfaces:**
- Consumes: 无（独立任务）。B0 的 `build/Check-Toolchain.ps1` 已经在缺 iscc 时提示 `MISSING: iscc — run: build\Install-InnoSetup.ps1`——本任务就是那个脚本。
- Produces: `build/Install-InnoSetup.ps1` 的命令行契约
  - `powershell -NoProfile -ExecutionPolicy Bypass -File build\Install-InnoSetup.ps1 [-RepoRoot <path>] [-Version <x.y.z>] [-Url <url>] [-SigUrl <url>]`
  - `-RepoRoot` 默认 = 脚本所在目录的上一级（仓库根）；`-Version` 默认 `6.7.3`
  - 安装目录**固定**为 `<RepoRoot>\tools\innosetup`（绝不装到系统目录、绝不申请管理员）
  - 成功时最后一行打印 `ISCC=<RepoRoot>\tools\innosetup\ISCC.exe`，退出码 `0`
  - 任一步失败 → 打印 `INSTALL-INNO FAILED: <原因>`，退出码 `1`

- [ ] **Step 1: 写 `build/Install-InnoSetup.ps1`**

脚本骨架（实现细节由实现者补齐，但**每一条约束都必须满足**）：

```powershell
[CmdletBinding()]
param(
    [string] $RepoRoot,
    [string] $Version = '6.7.3',
    [string] $Url,
    [string] $SigUrl
)

$ErrorActionPreference = 'Stop'
if (-not $RepoRoot) { $RepoRoot = (Split-Path -Parent $PSScriptRoot) }
$RepoRoot = (Resolve-Path -LiteralPath $RepoRoot).Path

$InstallDir = Join-Path $RepoRoot 'tools\innosetup'
$ExePath    = Join-Path $InstallDir ("innosetup-{0}.exe" -f $Version)
$IssigPath  = "$ExePath.issig"

if (-not $Url)    { $Url    = "https://files.jrsoftware.org/is/6/innosetup-$Version.exe" }
if (-not $SigUrl) { $SigUrl = "$Url.issig" }

# kget 定位：先找 PATH，找不到就用已知的全路径
$Kget = (Get-Command kget.exe -ErrorAction SilentlyContinue)
if ($Kget) { $KgetExe = $Kget.Source }
elseif (Test-Path -LiteralPath 'D:\Program Files (x86)\KGet\kget.exe') { $KgetExe = 'D:\Program Files (x86)\KGet\kget.exe' }
else { Write-Host 'INSTALL-INNO FAILED: 找不到 kget（用于可靠下载与校验）'; exit 1 }
```

后续七步，每步失败都必须 `Write-Host 'INSTALL-INNO FAILED: ...'; exit 1`：

1. **建目录**：`New-Item -ItemType Directory -Force -Path $InstallDir`。
2. **下载签名文件**：`& $KgetExe -a -q -O $IssigPath $SigUrl`；`$LASTEXITCODE -ne 0` → 失败（`kget` 的退出码可信：0 成功 / 1 出错）。
3. **从签名文件里取发布方的 SHA-256 与体积**：
   ```powershell
   $issig = Get-Content -LiteralPath $IssigPath -Raw
   $mHash = [regex]::Match($issig, 'file-hash\s+([0-9a-fA-F]{64})')
   $mSize = [regex]::Match($issig, 'file-size\s+(\d+)')
   if (-not $mHash.Success) {
       Write-Host 'INSTALL-INNO FAILED: 拿不到发布方的 SHA-256（.issig 里没有 file-hash），必须人工校验下载文件后再继续'
       exit 1
   }
   $ExpectedHash = $mHash.Groups[1].Value.ToLowerInvariant()
   $ExpectedSize = if ($mSize.Success) { [int]$mSize.Groups[1].Value } else { 0 }
   ```
   **校验值必须来自发布方的 `.issig`，不许自己编一个哈希。** 已知 6.7.3 的 `.issig` 里写着
   `file-hash 9c73c3bae7ed48d44112a0f48e66742c00090bdb5bef71d9d3c056c66e97b732` 与 `file-size 10592232`，
   脚本读到的值应与之一致（不一致说明下载的不是同一个文件，**必须失败**）。
4. **下载安装包并让 kget 校验**：`& $KgetExe -a -q --sha256 $ExpectedHash -O $ExePath $Url`；`$LASTEXITCODE -ne 0` → 失败。kget 在哈希不匹配时会**删掉目标文件**并返回 1，所以失败后不要假设文件还在。
5. **核对体积**：`$ExpectedSize -gt 0` 时 `(Get-Item -LiteralPath $ExePath).Length` 必须等于 `$ExpectedSize`，否则失败。
6. **验签（Authenticode）**：
   ```powershell
   $sig = Get-AuthenticodeSignature -FilePath $ExePath
   if ($sig.Status -eq 'Valid' -and $sig.SignerCertificate.Subject -like '*Pyrsys B.V.*') {
       Write-Host '签名有效: Pyrsys B.V.'
   } elseif ($sig.Status -eq 'UnknownError') {
       Write-Host 'WARN: Authenticode 无法验证（多半是本机离线）；已通过发布方 .issig 的 SHA-256 校验'
   } else {
       Write-Host ("INSTALL-INNO FAILED: 签名异常 status={0}" -f $sig.Status); exit 1
   }
   ```
7. **静默安装**：
   ```powershell
   $p = Start-Process -FilePath $ExePath -Wait -PassThru -ArgumentList @(
       '/SP-', '/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART', '/CURRENTUSER', "/DIR=$InstallDir")
   if ($p.ExitCode -ne 0) { Write-Host ("INSTALL-INNO FAILED: 安装程序退出码 {0}" -f $p.ExitCode); exit 1 }
   ```
8. **验证并报告**：`<InstallDir>\ISCC.exe` 必须存在，且 `(Get-Item $ISCC).VersionInfo.ProductVersion` 必须**包含** `$Version`（Inno 的版本资源形如 `6.7.3`）；然后打印 `ISCC=$ISCC` 并 `exit 0`。

> **备用下载源**（主源不可达时用 `-Url` / `-SigUrl` 覆盖，二者必须成对给出）：
> `https://github.com/jrsoftware/issrc/releases/download/is-6_7_3/innosetup-6.7.3.exe`
> 签名文件为同一路径加 `.issig`。
>
> **拿不到校验值就不许继续**（硬要求）：`.issig` 下载不下来时脚本必须失败退出，**不许**"先装了再说"。

- [ ] **Step 2: 运行安装脚本**

Run: `powershell -NoProfile -ExecutionPolicy Bypass -File build\Install-InnoSetup.ps1`

Expected: 打印下载 → 校验 → 安装的进度，最后一行 `ISCC=F:\Users\Anicomig\Documents\projectForDP\DshWebLauncherDaemon\.agents\worktrees\refactor-layout\tools\innosetup\ISCC.exe`，退出码 `0`。

- [ ] **Step 3: 工具链检查必须变绿**

Run: `powershell -NoProfile -ExecutionPolicy Bypass -File build\Check-Toolchain.ps1`

Expected: 没有任何 `MISSING:` 行，退出码 `0`。

- [ ] **Step 4: 用 `iscc` 编译一个最小安装包，证明它真能干活**

写 `dist\tmp\iss-smoke\Smoke.iss`（内容三行：`[Setup]` / `AppName=Smoke` / `AppVersion=1.0`），然后：

Run: `tools\innosetup\ISCC.exe dist\tmp\iss-smoke\Smoke.iss`

Expected: 退出码 `0`，且 `dist\tmp\iss-smoke\Smoke.exe` 存在。验完删掉 `dist\tmp\iss-smoke\`。

- [ ] **Step 5: Commit**

```bash
git add build/Install-InnoSetup.ps1
git commit -m "build: add Inno Setup bootstrap script (kget download + hash verify)"
```

---

### Task 2: `install.json` 的唯一读写实现（B3）

**Files:**
- Modify: `scripts/_Common.ps1`（新增 3 个函数；把 B2 里写在 `Install.ps1` 里的 install.json 写盘逻辑搬过来，**只留这一份实现**）
- Modify: `scripts/Install.ps1`（新增 `-Version` 参数；改用 `Write-InstallJson`）
- Create: `scripts/tests/InstallJson.Tests.ps1`

**Interfaces:**
- Consumes: B2 的 `Get-Layout -Root <root> [-DataDir <dir>]`（含 `InstallJson` 字段）、`Get-DataDir -InstallRoot <root> [-Override <dir>]`。
- Produces（`_Common.ps1` 新增，签名逐字如下）：

```powershell
function Get-InstallJsonPath {
    param([Parameter(Mandatory=$true)][string] $DataDir)
    # 返回 <DataDir>\install.json
}

function Read-InstallJson {
    param([Parameter(Mandatory=$true)][string] $DataDir)
    # 返回 $null | [PSCustomObject]@{
    #     installRoot = [string]
    #     version     = [string]
    #     components  = [string[]]
    #     installedAt = [string]
    # }
    # 文件不存在 / JSON 解析失败 / 顶层不是对象 -> 返回 $null，**不抛异常**
}

function Write-InstallJson {
    param(
        [Parameter(Mandatory=$true)][string]   $DataDir,
        [Parameter(Mandatory=$true)][string]   $InstallRoot,
        [Parameter(Mandatory=$true)][string]   $Version,
        [string[]] $Components = @(),
        [string]   $InstalledAt = ''
    )
    # 返回写出的文件路径 [<DataDir>\install.json]
    # 数据目录不存在则创建；UTF-8 **无 BOM**；
    # $InstalledAt 为空时用 (Get-Date).ToString('o')；
    # $Components 为空时按**入口文件是否存在**判定：
    #   launcher   -> <InstallRoot>\launcher\DshLauncher.exe
    #   confighost -> <InstallRoot>\confighost\DshConfigHost.exe
    #   daemon     -> <InstallRoot>\daemon\DshLauncherDaemon.exe
    #   plugins    -> <InstallRoot>\plugins\dsh-get-token-url   （目录）
    # 字段顺序固定：installRoot, version, components, installedAt
}
```

  - `Install.ps1` 新增参数 `[string] $Version`：给了就用它；不给就读 `<仓库根>\build\components.json` 的 `version`（仓库根 = 脚本所在目录的上一级）；读不到写 `0.0.0-unknown`（沿用 B2 的行为）。
  - `install.json` 的**字段集合**固定为上面四个。Inno 的 `[Code]` 按**名字**找 `installRoot`，不依赖顺序。

- [ ] **Step 1: 写失败的测试**

创建 `scripts/tests/InstallJson.Tests.ps1`：

```powershell
. (Join-Path $PSScriptRoot 'TestFramework.ps1')

$repo = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
. (Join-Path $repo 'scripts\_Common.ps1')

$t = New-TestDir -Prefix 'dsh-installjson'
try {
    $data = Join-Path $t 'data'
    $root = Join-Path $t 'root'
    New-Item -ItemType Directory -Force -Path (Join-Path $root 'launcher')   | Out-Null
    New-Item -ItemType Directory -Force -Path (Join-Path $root 'daemon')     | Out-Null
    New-Item -ItemType Directory -Force -Path (Join-Path $root 'confighost') | Out-Null
    New-Item -ItemType Directory -Force -Path (Join-Path $root 'plugins\dsh-get-token-url') | Out-Null
    Set-Content -LiteralPath (Join-Path $root 'launcher\DshLauncher.exe')   -Value 'x'
    Set-Content -LiteralPath (Join-Path $root 'daemon\DshLauncherDaemon.exe') -Value 'x'
    Set-Content -LiteralPath (Join-Path $root 'confighost\DshConfigHost.exe') -Value 'x'

    # 读不存在的文件 -> $null，不抛异常
    Assert-True ($null -eq (Read-InstallJson -DataDir $data)) '文件不存在时必须返回 $null'

    # 写 -> 读 的往返
    $path = Write-InstallJson -DataDir $data -InstallRoot $root -Version '9.9.9'
    Assert-FileExists $path 'Write-InstallJson 必须写出文件'
    $j = Read-InstallJson -DataDir $data
    Assert-True ($null -ne $j) '写完必须能读回来'
    Assert-Equal $root $j.installRoot 'installRoot 必须原样'
    Assert-Equal '9.9.9' $j.version 'version 必须原样'
    Assert-Equal 4 $j.components.Count '四个组件的入口文件都在，components 必须有 4 项'
    Assert-Contains ($j.components -join ',') 'launcher' 'components 必须含 launcher'
    Assert-Contains ($j.components -join ',') 'plugins' 'components 必须含 plugins'

    # 坏 JSON -> $null，不抛异常
    Set-Content -LiteralPath (Join-Path $data 'install.json') -Value '{ this is not json' -Encoding UTF8
    Assert-True ($null -eq (Read-InstallJson -DataDir $data)) '坏 JSON 必须返回 $null 而不是抛异常'

    # 无 BOM（JSON 一律无 BOM）
    Write-InstallJson -DataDir $data -InstallRoot $root -Version '9.9.9' | Out-Null
    $bytes = [System.IO.File]::ReadAllBytes((Join-Path $data 'install.json'))[0..2]
    Assert-True (-not ($bytes[0] -eq 239 -and $bytes[1] -eq 187 -and $bytes[2] -eq 191)) 'install.json 不得带 BOM'

    # Review Focus #2：写 dev 树的数据目录不得碰真机 APPDATA
    $real = Join-Path $env:APPDATA 'DshLauncher'
    $before = if (Test-Path -LiteralPath $real) { (Get-ChildItem -LiteralPath $real -Recurse -File -Force | Measure-Object).Count } else { -1 }
    $devData = Join-Path $t 'devdata'
    Write-InstallJson -DataDir $devData -InstallRoot $root -Version '9.9.9' | Out-Null
    $after = if (Test-Path -LiteralPath $real) { (Get-ChildItem -LiteralPath $real -Recurse -File -Force | Measure-Object).Count } else { -1 }
    Assert-Equal $before $after '写真机 APPDATA 之外的数据目录不得改变真机 APPDATA 的文件数'
} finally {
    Remove-TestDir $t
}
```

- [ ] **Step 2: 运行测试，确认失败**

Run: `powershell -NoProfile -ExecutionPolicy Bypass -File scripts\tests\Run-Tests.ps1 -Filter InstallJson`

Expected: FAIL —— `Read-InstallJson` / `Write-InstallJson` 未定义。

- [ ] **Step 3: 在 `_Common.ps1` 实现三个函数**

要点：
- `Get-InstallJsonPath`：`Join-Path $DataDir 'install.json'`。
- `Read-InstallJson`：`Test-Path` 不存在 → `$null`；否则 `Get-Content -Raw | ConvertFrom-Json`，用 `try { } catch { return $null }` 包住；解析结果不是 PSCustomObject → `$null`；`components` 用 `@($obj.components)` 强制成数组。
- `Write-InstallJson`：先建数据目录；用 `[ordered]@{ installRoot=...; version=...; components=@(...); installedAt=... }` + `ConvertTo-Json -Depth 3`，用 `Write-Utf8NoBom`（`_Common.ps1` 里已有）写盘；返回路径。
- 组件判定按 Interfaces 里那张表逐条 `Test-Path -PathType Leaf` / `Test-Path -PathType Container`。

- [ ] **Step 4: 改 `Install.ps1`**

- param 块加 `[string] $Version`。
- 原来内联写 install.json 的那段改成：
  ```powershell
  $ver = $Version
  if (-not $ver) {
      $manifest = Join-Path (Split-Path -Parent $PSScriptRoot) 'build\components.json'
      if (Test-Path -LiteralPath $manifest) {
          try { $ver = ((Get-Content -LiteralPath $manifest -Raw -Encoding UTF8 | ConvertFrom-Json).version) } catch { $ver = '' }
      }
  }
  if (-not $ver) { $ver = '0.0.0-unknown' }
  Write-InstallJson -DataDir $layout.DataDir -InstallRoot $layout.Root -Version $ver | Out-Null
  ```
- **写 install.json 的位置必须在体检之前**——体检报 FAIL 也要留下安装记录（否则"装了但没记录"，三态检测会误判）。
- **不要**在这里加 `-Components` 参数：组件按入口文件判定，与清单无关（spec §6）。
- **插件提示**（spec §7.2 第 5 步）：当 `<安装根>\plugins\dsh-get-token-url\` 存在时，脚本最后打印一行
  `要启用 DSH 插件，请执行: dsh plugin add "<安装根>\plugins\dsh-get-token-url"`（路径用 `$layout.PluginsDir` 拼）。
  插件需要注册进 DSH 才生效，**安装器不代劳**。

- [ ] **Step 5: 运行测试，确认通过**

Run: `powershell -NoProfile -ExecutionPolicy Bypass -File scripts\tests\Run-Tests.ps1 -Filter InstallJson`

Expected: 退出码 `0`，无 FAIL 行。

- [ ] **Step 6: 全部 PS 测试仍然通过**

Run: `powershell -NoProfile -ExecutionPolicy Bypass -File scripts\tests\Run-Tests.ps1`

Expected: 退出码 `0`（B2 的 `Scripts.Tests.ps1` 与 `E2E.Tests.ps1` 不受影响）。

- [ ] **Step 7: Commit**

```bash
git add scripts/_Common.ps1 scripts/Install.ps1 scripts/tests/InstallJson.Tests.ps1
git commit -m "feat(scripts): single implementation for install.json read/write"
```

---

### Task 3: `scripts/Migrate.ps1` —— 旧布局迁移（B3）

**Files:**
- Create: `scripts/Migrate.ps1`（UTF-8 **带 BOM**）
- Create: `scripts/tests/Migrate.Tests.ps1`

**Interfaces:**
- Consumes: B2 的 `_Common.ps1`：
  - `Merge-ConfigFromOld -OldConfigPath <string> -TemplatePath <string>` → `@{ Text = <string>; Merged = <hashtable>; Undetected = <string[]> }`（**已由 B2 实现，本任务只调用，不重写**）
  - `Get-Layout -Root <root> [-DataDir <dir>]`
  - `Write-JsonConfig -JsonPath <string> -DaemonExePath <string> -Port <int> -InstallRoot <string>`（B2 已改成写相对路径并保留 `openMode` / `edgeAppId`）
  - `Resolve-Port -JsonPath <string> -ConfigPs1Path <string>`
  - `Write-InstallJson`（Task 2）
  - `Get-TemplatePath -Root <root>`
- Produces: `scripts/Migrate.ps1` 的命令行契约
  ```
  powershell -NoProfile -ExecutionPolicy Bypass -File scripts\Migrate.ps1
      -Root <旧安装根>            # 必填
      [-TargetRoot <新安装根>]     # 默认 = $Root
      [-DataDir <数据目录>]         # 默认 = Get-DataDir -InstallRoot $TargetRoot
      [-BackupRoot <备份目录>]      # 默认 = <Root>\..\<Root 名>.bak-<yyyyMMdd-HHmmss>
      [-Version <版本>]             # 默认从 <仓库根>\build\components.json 读
      [-DryRun]
  ```
  退出码：`0` = 迁移完成**或**"没检测到旧布局，什么都没做"；`1` = 失败（**旧目录原封不动**）；`2` = 参数错误（`-Root` 不存在）。

- [ ] **Step 1: 写失败的测试**

创建 `scripts/tests/Migrate.Tests.ps1`：

```powershell
. (Join-Path $PSScriptRoot 'TestFramework.ps1')

$repo = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
$migrate = Join-Path $repo 'scripts\Migrate.ps1'

$t = New-TestDir -Prefix 'dsh-migrate'
try {
    # ---- 造一个"旧发布副本"形态的树 ----
    $old = Join-Path $t 'old'
    $new = Join-Path $t 'new'
    New-Item -ItemType Directory -Force -Path (Join-Path $old 'DshLauncher')   | Out-Null
    New-Item -ItemType Directory -Force -Path (Join-Path $old 'autostart')     | Out-Null
    New-Item -ItemType Directory -Force -Path (Join-Path $old 'ConfigHost')    | Out-Null
    New-Item -ItemType Directory -Force -Path (Join-Path $new 'confighost')    | Out-Null
    Set-Content -LiteralPath (Join-Path $old 'DshLauncher\DshLauncher.exe')    -Value 'x'
    Set-Content -LiteralPath (Join-Path $old 'DshLauncherDaemon.exe')           -Value 'x'
    Set-Content -LiteralPath (Join-Path $old 'ConfigHost\DshConfigHost.exe')    -Value 'x'
    Set-Content -LiteralPath (Join-Path $old 'DshLauncherDaemon_Config.ps1') -Encoding UTF8 -Value @'
$CONFIG_NODE_EXE    = "D:\my\node.exe"
$CONFIG_DSH_HOME    = "C:\Users\me\.dsh"
$CONFIG_PORT        = 9999
$CONFIG_HOST        = "127.0.0.1"
'@
    Set-Content -LiteralPath (Join-Path $old 'DshLauncher\DshLauncher.json') -Encoding UTF8 -Value @'
{
  "daemonExe": "D:\old\DshLauncherDaemon.exe",
  "webPort": 3081,
  "openMode": "app",
  "edgeAppId": "abcdefghijklmnopabcdefghijklmnop"
}
'@
    # 新布局的模板（合并的骨架）
    Set-Content -LiteralPath (Join-Path $new 'confighost\default-config.ps1') -Encoding UTF8 -Value @'
$CONFIG_NODE_EXE    = "__DETECT_NODE_EXE__"
$CONFIG_DSH_CLI     = "__DETECT_DSH_CLI__"
$CONFIG_DSH_HOME    = "__DETECT_DSH_HOME__"
$CONFIG_PORT        = 3080
$CONFIG_HOST        = "127.0.0.1"
'@

    $data = Join-Path $t 'data'
    & powershell -NoProfile -ExecutionPolicy Bypass -File $migrate `
        -Root $old -TargetRoot $new -DataDir $data 2>&1 | Out-Null
    Assert-Equal 0 $LASTEXITCODE '迁移必须成功'

    # Review Focus #3：旧配置里的自定义值必须活下来
    $merged = Join-Path $data 'DshLauncherDaemon_Config.ps1'
    Assert-FileExists $merged '合并后的配置必须写进数据目录'
    $txt = Get-Content -LiteralPath $merged -Raw
    Assert-Contains $txt '9999' '旧端口必须保留'
    Assert-Contains $txt 'D:\my\node.exe' '旧的 NODE_EXE 必须保留'
    Assert-Contains $txt 'C:\Users\me\.dsh' '旧的 DSH_HOME 必须保留'
    Assert-True ($txt -notmatch '__DETECT_NODE_EXE__') '旧文件有的键不得留占位符'

    # 托盘 JSON：保留用户的打开方式，daemonExe 改写成相对路径
    $json = Join-Path $data 'DshLauncher.json'
    Assert-FileExists $json '托盘 JSON 必须迁到数据目录'
    $jt = Get-Content -LiteralPath $json -Raw
    Assert-Contains $jt '"openMode": "app"' 'openMode 必须保留'
    Assert-Contains $jt 'abcdefghijklmnopabcdefghijklmnop' 'edgeAppId 必须保留'
    Assert-Contains $jt '"webPort": 3081' '旧端口必须保留'
    Assert-Contains $jt 'daemon\\DshLauncherDaemon.exe' 'daemonExe 必须改写成相对路径'

    # install.json
    $ij = Join-Path $data 'install.json'
    Assert-FileExists $ij '迁移后必须写 install.json'
    Assert-Contains (Get-Content -LiteralPath $ij -Raw) $new 'install.json 的 installRoot 必须是新根'

    # 程序文件按新布局摆好
    Assert-FileExists (Join-Path $new 'launcher\DshLauncher.exe') '托盘必须搬到 launcher\'
    Assert-FileExists (Join-Path $new 'daemon\DshLauncherDaemon.exe') 'daemon 必须搬到 daemon\'

    # 旧目录被清掉（内容已在备份里）
    Assert-True (-not (Test-Path -LiteralPath (Join-Path $old 'DshLauncher'))) '旧的 DshLauncher\ 必须清掉'

    # 备份留在旧根的旁边
    $bak = @(Get-ChildItem -LiteralPath $t -Directory -Filter 'old.bak-*')
    Assert-Equal 1 $bak.Count '必须留一个备份目录'
    Assert-FileExists (Join-Path $bak[0].FullName 'DshLauncherDaemon_Config.ps1') '备份里必须有旧配置'

    # ---- 不是旧布局时：什么都不做，且不碰真机 APPDATA ----
    $real = Join-Path $env:APPDATA 'DshLauncher'
    $before = if (Test-Path -LiteralPath $real) { (Get-ChildItem -LiteralPath $real -Recurse -File -Force | Measure-Object).Count } else { -1 }
    $notold = Join-Path $t 'notold'
    New-Item -ItemType Directory -Force -Path $notold | Out-Null
    & powershell -NoProfile -ExecutionPolicy Bypass -File $migrate -Root $notold -DataDir (Join-Path $t 'data2') 2>&1 | Out-Null
    Assert-Equal 0 $LASTEXITCODE '不是旧布局不算失败'
    Assert-True (-not (Test-Path -LiteralPath (Join-Path $t 'data2\install.json'))) '不是旧布局时不得写 install.json'
    $after = if (Test-Path -LiteralPath $real) { (Get-ChildItem -LiteralPath $real -Recurse -File -Force | Measure-Object).Count } else { -1 }
    Assert-Equal $before $after '迁移脚本不得碰真机 APPDATA'

    # ---- 根目录不存在 -> 退出码 2 ----
    & powershell -NoProfile -ExecutionPolicy Bypass -File $migrate -Root (Join-Path $t 'nope') 2>&1 | Out-Null
    Assert-Equal 2 $LASTEXITCODE '根目录不存在必须退出码 2'
} finally {
    Remove-TestDir $t
}
```

> 测试脚本里的 `$new` 在 `$old` 后面定义（`$new = Join-Path $t 'new'`）—— 抄的时候别漏。

- [ ] **Step 2: 运行测试，确认失败**

Run: `powershell -NoProfile -ExecutionPolicy Bypass -File scripts\tests\Run-Tests.ps1 -Filter Migrate`

Expected: FAIL —— `scripts\Migrate.ps1` 不存在（退出码非 0）。

- [ ] **Step 3: 实现 `scripts/Migrate.ps1`**

按下面的顺序实现，**每一步失败都必须立刻退出码 1 且不改动旧目录**：

1. **参数校验**：`-Root` 为空或目录不存在 → 打印错误，`exit 2`。
2. **判定旧布局**（两种形态，见 spec §7.5）：
   - 形态 A（旧发布副本）：`<Root>\DshLauncher\DshLauncher.exe` 存在；
   - 形态 B（旧开发树）：`<Root>\DshLauncher\dist\DshLauncher.exe` 存在。
   - 两者都不满足 → 打印 `未检测到旧布局，无需迁移`，`exit 0`（**此时不得创建数据目录、不得写任何文件**）。
3. **确定路径**：`$targetRoot` = `-TargetRoot` 或 `$Root`；`$data` = `-DataDir` 或 `Get-DataDir -InstallRoot $targetRoot`；`$backup` = `-BackupRoot` 或 `<Root 的父目录>\<Root 名>.bak-<yyyyMMdd-HHmmss>`。
4. **备份**：`Copy-Item -LiteralPath $Root -Destination $backup -Recurse -Force`。失败 → `exit 1`（**此时旧目录还没被动过**）。
5. **迁移用户数据**：
   - 旧运行时配置：`<Root>\DshLauncherDaemon_Config.ps1`（没有则 `<Root>\DshLauncher\DshLauncherDaemon_Config.ps1`）。
   - 旧托盘 JSON：`<Root>\DshLauncher\DshLauncher.json`。
   - 旧 token：`<Root>\token.json`（有就复制过去，没有就跳过）。
   - 目标：`$data`。
6. **按键合并配置**：
   ```powershell
   $tpl = Get-TemplatePath -Root $targetRoot        # <targetRoot>\confighost\default-config.ps1
   $m = Merge-ConfigFromOld -OldConfigPath $oldCfg -TemplatePath $tpl
   if ($null -eq $m) { 打印 '迁移失败：找不到默认模板'; exit 1 }
   Write-Utf8Bom -Path (Join-Path $data 'DshLauncherDaemon_Config.ps1') -Text $m.Text
   ```
   `$m.Undetected` 非空 → 每个键打印一行 `WARN: 未能探测 <键>，保留占位符，请到配置窗口手动填写`。
   （`Merge-ConfigFromOld` 自己会做本机探测，**不要**在 Migrate.ps1 里再实现一遍。）
7. **合并托盘 JSON**：先把旧 JSON 复制到 `<data>\DshLauncher.json`，然后用 B2 的 `Write-JsonConfig` 重写一遍：
   ```powershell
   $port = Resolve-Port -JsonPath (Join-Path $data 'DshLauncher.json') -ConfigPs1Path (Join-Path $data 'DshLauncherDaemon_Config.ps1')
   Write-JsonConfig -JsonPath (Join-Path $data 'DshLauncher.json') `
                   -DaemonExePath (Join-Path $targetRoot 'daemon\DshLauncherDaemon.exe') `
                   -Port $port -InstallRoot $targetRoot
   ```
   `Write-JsonConfig` 会**自动保留**旧文件里的 `openMode` / `edgeAppId`，并把 `daemonExe` 改写成相对路径 —— **不要另写一份 JSON 合并逻辑**。
8. **按新布局摆放程序文件 —— 只搬用户数据，绝不覆盖 Inno 刚装好的二进制**：

   > **这是本任务最容易搞错的地方**。Inno 的 `[Files]` 段**先于** `[Run]` 段执行，
   > 所以 `Migrate.ps1` 跑的时候，`<targetRoot>\launcher\` / `confighost\` / `daemon\`
   > 里已经是**新版本的二进制**了。如果迁移脚本把旧二进制复制过去，就是**把刚装的
   > 新版本降级成旧版本** —— 用户升级后反而拿到旧程序，而且不会有任何报错。

   - **`$targetRoot` ≠ `$Root`（异地迁移）**：只搬**用户数据**（配置、托盘 JSON、token）。
     二进制**不搬** —— `<targetRoot>` 里 Inno 已经放好了新的。
     旧目录里的二进制留在备份里，不删。
   - **`$targetRoot` = `$Root`（原地升级）**：同理，二进制不动（Inno 已覆盖）。
     只清理**新布局里不存在的旧目录**：`DshLauncher\`、`autostart\`、`ConfigHost\`。
     但清理前**先把 `autostart\` 里的 `LaunchDshLauncherDaemon.vbs` 与两个源 `.lnk`
     移到 `<Root>\launcher\`** —— 否则 `StartupManager` 的开关状态与快捷方式自愈都会失效。
     ```powershell
     $oldAuto = Join-Path $Root 'autostart'
     $newLauncher = Join-Path $Root 'launcher'
     if (Test-Path -LiteralPath $oldAuto) {
         if (-not (Test-Path -LiteralPath $newLauncher)) { New-Item -ItemType Directory -Force -Path $newLauncher | Out-Null }
         foreach ($n in @('LaunchDshLauncherDaemon.vbs','LaunchDshLauncherDaemon.lnk','LaunchDshLauncher.lnk')) {
             $src = Join-Path $oldAuto $n
             $dst = Join-Path $newLauncher $n
             if ((Test-Path -LiteralPath $src) -and -not (Test-Path -LiteralPath $dst)) {
                 Copy-Item -LiteralPath $src -Destination $dst -Force
             }
         }
     }
     ```
   - **`<Root>\DshLauncherDaemon.exe` 这个旧位置的 exe**：若 `<Root>\daemon\DshLauncherDaemon.exe`
     **已存在**（Inno 装的），不要用旧的覆盖它；只把旧的删掉（备份里已有）。
     若不存在（理论上不会），才复制过去。
9. **运行中的进程检查（在删除/移动任何文件之前）**：
   ```powershell
   $running = @()
   foreach ($pn in @('DshLauncherDaemon','DshLauncher','DshConfigHost')) {
       if (@(Get-Process -Name $pn -ErrorAction SilentlyContinue).Count) { $running += $pn }
   }
   if ($running.Count) {
       Write-Host ("请先退出这些程序再升级：{0}" -f ($running -join '、')) -ForegroundColor Red
       exit 1     # 让 Inno 的 [Run] 看到失败
   }
   ```
   > 没有这道检查，一个正在运行的 daemon 会让文件复制失败，
   > 留下**半迁移**的目录树 —— 违反 spec §7.5「失败时保留旧目录不动」。
10. **失败回滚**：整个迁移包在 `try/catch` 里；catch 中把备份目录里的内容恢复回原位，
    再 `exit 1`。**不允许留下半迁移状态**。
11. **写 install.json**：`Write-InstallJson -DataDir $data -InstallRoot $targetRoot -Version $ver`（`$ver` = `-Version` 或 manifest 的 version）。
12. **打印小结**（迁了哪些文件、备份在哪、哪些键没探测到），`exit 0`。

- [ ] **Step 4: 运行测试，确认通过**

Run: `powershell -NoProfile -ExecutionPolicy Bypass -File scripts\tests\Run-Tests.ps1 -Filter Migrate`

Expected: 退出码 `0`，无 FAIL 行。

- [ ] **Step 5: 全部 PS 测试仍然通过**

Run: `powershell -NoProfile -ExecutionPolicy Bypass -File scripts\tests\Run-Tests.ps1`

Expected: 退出码 `0`。

- [ ] **Step 6: Commit**

```bash
git add scripts/Migrate.ps1 scripts/tests/Migrate.Tests.ps1
git commit -m "feat(scripts): migrate legacy layout without losing user config"
```

---

### Task 4: `uninstall.exe` 载体（B3）

**Files:**
- Create: `src/uninstaller/DshLauncherUninstaller.csproj`
- Create: `src/uninstaller/Program.cs`
- Create: `scripts/tests/UninstallCarrier.Tests.ps1`

**Interfaces:**
- Consumes: `scripts/Uninstall.ps1` 与 `scripts/_Common.ps1`（作为**嵌入资源**，构建期从仓库里取，不是拷贝）
- Produces: `uninstall.exe` 的命令行契约
  - `uninstall.exe`（无参数）→ 完整卸载流程（见下）
  - `uninstall.exe --self-test` → 只做"准备"并把关键路径打印出来，**不删任何东西**：
    ```
    TEMP=<临时目录>
    UNINSTALL_PS1=<临时目录>\Uninstall.ps1
    COMMON_PS1=<临时目录>\_Common.ps1
    COMMAND=<将要执行的 powershell 命令行>
    ```
    退出码 `0`。
  - `uninstall.exe --install-root <路径> --parent-pid <pid>` → **内部重启模式**，由第一次调用拉起，不面向用户。
  - 其它参数 → 打印用法，退出码 `2`。
  - 退出码：正常卸载时**透传** `Uninstall.ps1` 的退出码；参数错误 `2`。

**载体的工作流程（必须逐条满足）**

1. 首次运行（无参数）：
   - `installRoot` = **自身 exe 所在目录**（`Path.GetDirectoryName(Environment.ProcessPath)`）。
   - `tempDir` = `Path.Combine(Path.GetTempPath(), "DshLauncherUninstall")`；先删掉旧的再建新的。
   - 把**自身**复制到 `tempDir\uninstall.exe`。
   - 用 `Process.Start` 拉起副本，参数 `--install-root "<installRoot>" --parent-pid <当前进程 id>`，**不等待**，然后**立刻退出（退出码 0）**。
   - 理由：卸载时要删掉安装根，而第一次运行的 exe 就在安装根里 —— 不先退出去，安装根就删不干净。
2. 副本运行（`--install-root` / `--parent-pid`）：
   - 轮询等待父进程退出（每 200 ms 一次，最多 30 秒）。
   - 把内嵌的 `Uninstall.ps1` 与 `_Common.ps1` 释放到 `tempDir`，**UTF-8 带 BOM**（PS 5.1 读中文脚本必须带 BOM），文件名与资源里的**逐字节一致**。
   - 执行：
     ```
     <SystemRoot>\System32\WindowsPowerShell\v1.0\powershell.exe -NoProfile -ExecutionPolicy Bypass -File "<tempDir>\Uninstall.ps1" -Root "<installRoot>"
     ```
     （`powershell.exe` 的路径用 `Environment.GetFolderPath(Environment.SpecialFolder.System)` 拼，不要硬编码 `C:\`。）
     **必须 `UseShellExecute = false` 且不重定向输出** —— 卸载有三段式问答，用户要看得见窗口。
   - 等 PS 结束，把它的退出码作为自己的退出码。
   - 清理临时目录：自己删不掉正在运行的 exe → 起一个脱离的 `cmd.exe /c "ping -n 3 127.0.0.1 >nul & rmdir /s /q \"<tempDir>\""`，然后退出。

**csproj 的关键内容**（`src/uninstaller/DshLauncherUninstaller.csproj`）

```xml
<Project Sdk="Microsoft.NET.Sdk">
  <PropertyGroup>
    <OutputType>Exe</OutputType>
    <TargetFramework>net8.0-windows</TargetFramework>
    <RuntimeIdentifier>win-x64</RuntimeIdentifier>
    <SelfContained>true</SelfContained>
    <PublishSingleFile>true</PublishSingleFile>
    <IncludeNativeLibrariesForSelfExtract>true</IncludeNativeLibrariesForSelfExtract>
    <EnableCompressionInSingleFile>true</EnableCompressionInSingleFile>
    <PublishTrimmed>false</PublishTrimmed>
    <AssemblyName>uninstall</AssemblyName>
    <RootNamespace>DshLauncher.Uninstaller</RootNamespace>
    <InvariantGlobalization>true</InvariantGlobalization>
    <Nullable>disable</Nullable>
    <ImplicitUsings>disable</ImplicitUsings>
  </PropertyGroup>
  <ItemGroup>
    <EmbeddedResource Include="..\..\scripts\Uninstall.ps1" LogicalName="DshLauncher.Uninstaller.Uninstall.ps1" />
    <EmbeddedResource Include="..\..\scripts\_Common.ps1"  LogicalName="DshLauncher.Uninstaller._Common.ps1" />
  </ItemGroup>
</Project>
```

**产物必须落到 `dist\release\uninstall.exe`（否则 `.iss` 编译失败）**

Task 6 的 `[Files]` 段引用 `dist\release\uninstall.exe`，Task 7 断言它存在，
而 `build/Build-Release.ps1` 只在 `src\uninstaller\` **目录存在时**才发布它
（B0–B2 计划 Task 3 Step 4 里已按这个判据写好）。所以本任务必须：

1. 建好 `src/uninstaller/`（上面两个文件）；
2. 发布到 `dist\release\uninstall.exe`：
   ```powershell
   dotnet publish src\uninstaller\DshLauncherUninstaller.csproj -c Release `
       -o dist\release\_uninst_tmp
   Copy-Item dist\release\_uninst_tmp\uninstall.exe dist\release\uninstall.exe -Force
   Remove-Item dist\release\_uninst_tmp -Recurse -Force
   ```
   > 用 `-o` 到临时目录再拷，是因为自包含单文件发布会在输出目录留 `uninstall.pdb` 等杂物，
   > 而 `dist\release\` 是要被 `.iss` 通配符扫的干净目录。

3. **顺序要求**：本任务必须在 Task 6（生成 `.iss`）**之前**完成，
   否则 iscc 会因为 `Source` 不存在而编译失败。
   **同理，本任务必须在 Task 5 之前或同时完成** —— Task 5 会修改
   `scripts/Uninstall.ps1`，而本任务把该脚本**内嵌进 exe**。若先编译载体再改脚本，
   发布出去的 `uninstall.exe` 里是旧版卸载逻辑。**在 Task 5 完成后重新编译一次载体**，
   并把这一步写进 Task 5 的验收（见 Task 5 Step 末尾）。

- [ ] **Step 1: 写失败的测试**

创建 `scripts/tests/UninstallCarrier.Tests.ps1`：

```powershell
. (Join-Path $PSScriptRoot 'TestFramework.ps1')

$repo = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
$exe = Join-Path $repo 'dist\uninstaller-test\uninstall.exe'

# 没编译过就编一份（自包含单文件，第一次编比较慢）
if (-not (Test-Path -LiteralPath $exe)) {
    & dotnet publish (Join-Path $repo 'src\uninstaller\DshLauncherUninstaller.csproj') `
        -c Release -r win-x64 --self-contained true `
        /p:PublishSingleFile=true /p:IncludeNativeLibrariesForSelfExtract=true `
        -o (Join-Path $repo 'dist\uninstaller-test') 2>&1 | Out-Null
}
Assert-FileExists $exe 'uninstall.exe 必须能编出来'

$out = & $exe --self-test 2>&1
Assert-Equal 0 $LASTEXITCODE '--self-test 必须成功退出'

$map = @{}
foreach ($line in $out) {
    if ($line -match '^([A-Z_]+)=(.*)$') { $map[$Matches[1]] = $Matches[2] }
}
Assert-True ($map.ContainsKey('TEMP')) '必须打印 TEMP='
Assert-True ($map.ContainsKey('UNINSTALL_PS1')) '必须打印 UNINSTALL_PS1='
Assert-True ($map.ContainsKey('COMMON_PS1')) '必须打印 COMMON_PS1='
Assert-True ($map.ContainsKey('COMMAND')) '必须打印 COMMAND='

# 释放出来的两个 ps1 必须与仓库里的**逐字节一致**（唯一实现）
Assert-FileExists $map['UNINSTALL_PS1'] '必须真的释放出 Uninstall.ps1'
Assert-FileExists $map['COMMON_PS1'] '必须真的释放出 _Common.ps1'
Assert-Equal (Get-FileHash (Join-Path $repo 'scripts\Uninstall.ps1') -Algorithm SHA256).Hash `
            (Get-FileHash $map['UNINSTALL_PS1'] -Algorithm SHA256).Hash `
            '释放出的 Uninstall.ps1 必须与仓库里的逐字节一致'
Assert-Equal (Get-FileHash (Join-Path $repo 'scripts\_Common.ps1') -Algorithm SHA256).Hash `
            (Get-FileHash $map['COMMON_PS1'] -Algorithm SHA256).Hash `
            '释放出的 _Common.ps1 必须与仓库里的逐字节一致'

# PS 5.1 读中文脚本必须带 BOM
$b = [System.IO.File]::ReadAllBytes($map['UNINSTALL_PS1'])[0..2]
Assert-True ($b[0] -eq 239 -and $b[1] -eq 187 -and $b[2] -eq 191) '释放出的 ps1 必须带 UTF-8 BOM'

# 命令行里必须带 -File 与 -Root
Assert-Contains $map['COMMAND'] '-File' 'COMMAND 里必须有 -File'
Assert-Contains $map['COMMAND'] '-Root' 'COMMAND 里必须有 -Root'

Remove-Item -LiteralPath $map['TEMP'] -Recurse -Force -ErrorAction SilentlyContinue
```

- [ ] **Step 2: 运行测试，确认失败**

Run: `powershell -NoProfile -ExecutionPolicy Bypass -File scripts\tests\Run-Tests.ps1 -Filter UninstallCarrier`

Expected: FAIL —— `src\uninstaller\DshLauncherUninstaller.csproj` 不存在。

- [ ] **Step 3: 建工程与 `Program.cs`**

`Program.cs` 按上面「载体的工作流程」实现。要点：
- `Main(string[] args)`：先解析 `--self-test` / `--install-root` / `--parent-pid`；其余参数打印用法并 `return 2`。
- 资源读取：`Assembly.GetExecutingAssembly().GetManifestResourceStream("DshLauncher.Uninstaller.Uninstall.ps1")`。
- 释放文件**按原字节写，不要重新编码**：
  ```csharp
  using (Stream s = asm.GetManifestResourceStream(resName))
  using (FileStream fs = new FileStream(destPath, FileMode.Create, FileAccess.Write))
      s.CopyTo(fs);
  ```
  > **不要用 `new UTF8Encoding(true)` 重新编码**（审查发现的 Blocker）：
  > 仓库里的 `.ps1` **本身已经是 UTF-8 带 BOM**（实测 `EF BB BF`）。
  > 再把文本用 `UTF8Encoding(true)` 写一遍，会得到 **双 BOM**（`EF BB BF EF BB BF`）——
  > Windows PowerShell 5.1 会把第二个 BOM 当成文件内容的一部分，
  > 于是第一行变成乱码字符，`$script:...` 之类的赋值可能失效；
  > 而且"内嵌资源与源文件逐字节一致"的哈希断言必然失败。
  > **直接复制字节流，一个字节都不要动。**
- 拉起副本：`new ProcessStartInfo(tempExe, $"--install-root \"{installRoot}\" --parent-pid {Environment.ProcessId}") { UseShellExecute = false }`。
- 跑 PS：`new ProcessStartInfo(psExe, args) { UseShellExecute = false }`（**不重定向**），`WaitForExit()` 后取 `ExitCode`。
- 临时目录清理：起一个脱离的 `cmd.exe` 做延迟删除。
- **不要**在载体里实现任何卸载逻辑（不删文件、不问问题、不改注册表）—— 那些全在 `Uninstall.ps1` 里。

- [ ] **Step 4: 运行测试，确认通过**

Run: `powershell -NoProfile -ExecutionPolicy Bypass -File scripts\tests\Run-Tests.ps1 -Filter UninstallCarrier`

Expected: 退出码 `0`，无 FAIL 行。

- [ ] **Step 5: Commit**

```bash
git add src/uninstaller/ scripts/tests/UninstallCarrier.Tests.ps1
git commit -m "feat(uninstaller): add thin carrier that runs Uninstall.ps1 from TEMP"
```

---

### Task 5: 卸载时清掉「程序和功能」里的条目（B3）

**Files:**
- Modify: `scripts/Uninstall.ps1`
- Create: `scripts/tests/UninstallReg.Tests.ps1`

**Interfaces:**
- Consumes: B2 改好的 `Uninstall.ps1`（第 [3] 段已改为清数据目录）。
- Produces:
  - `Uninstall.ps1` 新增参数 `[string] $LegacyProtocolRegKey = 'HKCU:\Software\Classes\dshlauncher'`（**只为测试可隔离**；默认行为不变）。
  - `Uninstall.ps1` 第 [1] 段「清理安装数据」新增一项：**删除所有 `UninstallString` 里含有本次安装根路径的「程序和功能」条目**（即 `HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*` 下匹配的那些子键）。
    - 匹配用 `IndexOf($root, [StringComparison]::OrdinalIgnoreCase) -ge 0`（**不要用 `-like`**，路径里的 `[` `]` 会被当通配符；PowerShell 5.1 也没有 `String.Contains(string, StringComparison)`）。
    - 这些条目要在第 [1] 段的 `Describe-Targets` 里列出来。
    - 用户对第 [1] 段答"否"时**不删**（与该段其它项目一致）。

- [ ] **Step 1: 写失败的测试**

创建 `scripts/tests/UninstallReg.Tests.ps1`：

```powershell
. (Join-Path $PSScriptRoot 'TestFramework.ps1')

$repo = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
$uninstall = Join-Path $repo 'scripts\Uninstall.ps1'

$t = New-TestDir -Prefix 'dsh-unreg'
$keyName = 'DshLauncherTest-' + ([guid]::NewGuid().ToString('N'))
$arpKey  = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\$keyName"
$legKey  = "HKCU:\Software\Classes\$keyName"
try {
    $app = Join-Path $t 'app'
    New-Item -ItemType Directory -Force -Path $app | Out-Null
    # 建 <安装根>\data\ —— 数据目录规则第 3 条命中，卸载脚本因此只碰这个临时目录，
    # **绝不会**去动真机的 %APPDATA%\DshLauncher
    $data = Join-Path $app 'data'
    New-Item -ItemType Directory -Force -Path $data | Out-Null
    Set-Content -LiteralPath (Join-Path $data 'DshLauncherDaemon_Config.ps1') -Value 'x'
    Set-Content -LiteralPath (Join-Path $data 'token.json') -Value '{}'

    # 造一个假的 ARP 条目，UninstallString 指向本次安装根
    New-Item -Path $arpKey -Force | Out-Null
    New-ItemProperty -Path $arpKey -Name 'UninstallString' -Value ("`"{0}\uninstall.exe`"" -f $app) -PropertyType String -Force | Out-Null
    New-ItemProperty -Path $arpKey -Name 'DisplayName' -Value 'DSH 测试条目' -PropertyType String -Force | Out-Null

    # 造一个假的遗留协议键，验证测试不会误删真键
    New-Item -Path $legKey -Force | Out-Null
    $realLeg = 'HKCU:\Software\Classes\dshlauncher'
    $realExisted = Test-Path -LiteralPath $realLeg

    & powershell -NoProfile -ExecutionPolicy Bypass -File $uninstall `
        -Root $app `
        -StartupDir (Join-Path $t 'startup') `
        -LocalAppDataDir (Join-Path $t 'lad') `
        -Answer1 yes -Answer2 no -Answer3 no `
        -LegacyProtocolRegKey $legKey 2>&1 | Out-Null
    Assert-Equal 0 $LASTEXITCODE '卸载脚本必须成功退出'

    Assert-True (-not (Test-Path -LiteralPath $arpKey)) 'ARP 条目必须被删掉'
    Assert-True (-not (Test-Path -LiteralPath $legKey)) '遗留协议键（测试指定的那个）必须被删掉'
    Assert-Equal $realExisted (Test-Path -LiteralPath $realLeg) '真机遗留协议键不得被删'

    # Review Focus #4：第 [3] 段答否时，用户数据必须原样留下
    $before = (Get-ChildItem -LiteralPath $data -File | Measure-Object).Count
    & powershell -NoProfile -ExecutionPolicy Bypass -File $uninstall `
        -Root $app -StartupDir (Join-Path $t 'startup') -LocalAppDataDir (Join-Path $t 'lad') `
        -Answer1 no -Answer2 no -Answer3 no -LegacyProtocolRegKey $legKey 2>&1 | Out-Null
    $after = (Get-ChildItem -LiteralPath $data -File | Measure-Object).Count
    Assert-Equal $before $after '答否时用户数据必须一个字节都不少'
} finally {
    Remove-Item -LiteralPath $arpKey -Recurse -Force -ErrorAction SilentlyContinue
    Remove-Item -LiteralPath $legKey -Recurse -Force -ErrorAction SilentlyContinue
    Remove-TestDir $t
}
```

- [ ] **Step 2: 运行测试，确认失败**

Run: `powershell -NoProfile -ExecutionPolicy Bypass -File scripts\tests\Run-Tests.ps1 -Filter UninstallReg`

Expected: FAIL —— ARP 条目没被删（`-LegacyProtocolRegKey` 参数还不存在）。

- [ ] **Step 3: 改 `Uninstall.ps1`**

- param 块加 `[string] $LegacyProtocolRegKey = 'HKCU:\Software\Classes\dshlauncher'`。
- 把原来硬编码的 `$regKey = 'HKCU:\Software\Classes\dshlauncher'` 改成 `$regKey = $LegacyProtocolRegKey`。
- 在第 [1] 段里加 ARP 条目的发现与删除：
  ```powershell
  $uninstallRoot = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall"
  $arpKeys = @()
  if (Test-Path -LiteralPath $uninstallRoot) {
      foreach ($k in @(Get-ChildItem -LiteralPath $uninstallRoot -ErrorAction SilentlyContinue)) {
          $us = (Get-ItemProperty -LiteralPath $k.PSPath -Name 'UninstallString' -ErrorAction SilentlyContinue).UninstallString
          if ($us -and $us.IndexOf($root, [StringComparison]::OrdinalIgnoreCase) -ge 0) { $arpKeys += $k }
      }
  }
  ```
  把这些键加进 `Describe-Targets` 的列表；用户答"是"时逐个 `Remove-Item -LiteralPath $k.PSPath -Recurse -Force`。
- **不要**在这里删真机的 `HKCU\Software\Classes\dshlauncher` 以外的东西。

- [ ] **Step 4: 运行测试，确认通过**

Run: `powershell -NoProfile -ExecutionPolicy Bypass -File scripts\tests\Run-Tests.ps1 -Filter UninstallReg`

Expected: 退出码 `0`，无 FAIL 行。

- [ ] **Step 5: 全部 PS 测试仍然通过**

Run: `powershell -NoProfile -ExecutionPolicy Bypass -File scripts\tests\Run-Tests.ps1`

Expected: 退出码 `0`。

- [ ] **Step 6: Commit**

```bash
git add scripts/Uninstall.ps1 scripts/tests/UninstallReg.Tests.ps1
git commit -m "feat(uninstall): remove the Add/Remove Programs entry for our install root"
```

---

### Task 6: `.iss` 生成器 + `[Code]` 三态检测（B3）

**Files:**
- Modify: `build/Build-Release.ps1`（新增 `.iss` 生成、`-EmitIssOnly`、`-CheckIss`、以及调用 `iscc`）
- Create: `build/installer/code.iss`（手写 `[Code]` 段）
- Create: `build/installer/messages.iss`（手写 `[CustomMessages]` 段）
- Create: `build/installer/DshLauncher.iss`（**生成物**，提交进仓库）
- Create: `scripts/tests/InnoScript.Tests.ps1`

**Interfaces:**
- Consumes: B0 的 `build/components.json`（`version` / `appId` / `components[].id` / `components[].name` / `components[].defaultSelected`）与 `build/Build-Release.ps1`（`-Out` / `-Version` / `-SkipPlugins`）。
- Produces:
  - `build/Build-Release.ps1` 新增两个开关（**与 B0 已有的开关并存**）：
    - `-EmitIssOnly`：只生成 `build\installer\DshLauncher.iss` 然后退出（**不**组装发行树、**不**调用 iscc）。
    - `-CheckIss`：生成到临时文件，与仓库里已提交的 `build\installer\DshLauncher.iss` **逐字节比较**（比较前把换行统一成 CRLF）；一致 → 打印 `ISS OK` 并 `exit 0`；不一致 → 打印第一处差异（行号 + 两侧内容）并 `exit 1`。
  - **生成的 `.iss` 是 `build/components.json` 的纯函数**（加上两个手写片段文件）。因此：里面**不得**出现任何与本机路径、payload 大小、插件是否已 clone 有关的字面量。
  - `.iss` 的段落顺序固定为：`[Setup]` → `[Types]` → `[Components]` → `[Tasks]` → `[Files]` → `[Icons]` → `[Registry]` → `[Run]` → `[CustomMessages]` → `[Code]`。

**生成规则的逐条约定（实现者照此写）**

- 文件头 5 行注释：标明"本文件是生成物，勿手改"、生成命令、校验命令。
- `#define` 四条：`AppName`（`DSH Web Launcher`）、`AppVersion`（manifest 的 `version`）、`AppId`（manifest 的 `appId`，**去掉花括号**）、`PayloadRoot`（`..\..\dist\release`，相对 `build\installer\`）。

  > **花括号必须去掉（否则 iscc 编译失败或写错注册表键）**：
  > manifest 里的 `appId` 形如 `{D5A7E2C1-...}`，而 Inno 的 `{` 是**常量起始符**
  > （`{app}`、`{tmp}` …）。直接写 `AppId={#AppId}` 会让 Inno 把 `{#AppId}` 展开成
  > `{D5A7...}`，再把这个 `{` 当成常量开头 → 编译报错或写出错误的键名。
  > **生成器必须在写入 `#define AppId` 时剥掉首尾花括号**，`[Setup]` 里写 `AppId={{{#AppId}}}`，
  > 即 Inno 的转义写法（`{{` 表示一个字面 `{`）。
  > 同理，`[Registry]` 里的 `Uninstall\{#AppId}_is1` 也必须写成 `Uninstall\{{{#AppId}}}_is1`。
- `[Setup]` 固定包含：
  `AppName` / `AppVersion` / `AppId={{{#AppId}}}` / `DefaultDirName={localappdata}\Programs\DshLauncher` / `DefaultGroupName={#AppName}` /
  `PrivilegesRequired=lowest` / `PrivilegesRequiredOverridesAllowed=` / `Uninstallable=no` / `CreateUninstallRegKey=no` /
  `OutputBaseFilename=Install` / `OutputDir=..\..\dist\installer` / `Compression=lzma2` / `SolidCompression=no` /
  `WizardStyle=modern` / `ArchitecturesAllowed=x64compatible` / `CloseApplications=yes` /
  `VersionInfoVersion={#AppVersion}` / `VersionInfoProductVersion={#AppVersion}` / `VersionInfoDescription={#AppName} 安装程序`。
  > `Uninstallable=no` + `CreateUninstallRegKey=no` 是**成对**的：Inno 不生成自己的卸载器，也就不许由 Inno 写「程序和功能」条目 —— 那一条由我们的 `[Registry]` 段自己写，指向我们自己的 `uninstall.exe`。
  > 注意 `AppId={{{#AppId}}}` 的三重花括号：`{{` 是字面 `{`，`{#AppId}` 是预处理宏展开，`}}` 是字面 `}`。
- `[Types]` 三条：
  ```
  Name: "standard"; Description: "标准安装（启动托盘 + 配置窗口 + 守护进程）"
  Name: "full";     Description: "完整安装（额外包含 DSH 插件）"
  Name: "custom";   Description: "自定义"; Flags: iscustom
  ```
  第一个类型是默认类型 → `standard` 里的组件默认勾选。
- `[Components]`：manifest 里每个组件一条，**按 manifest 里的顺序**：
  ```
  Name: "<id>"; Description: "<name>"; Types: standard full
  ```
  `defaultSelected` 为 `false` 的组件（plugins）用 `Types: full`（只出现在"完整安装"里，默认不勾）。
  **不要**加 `Flags: fixed`（四个组件都要能手动勾选/取消）。
- `[Tasks]` 两条：
  ```
  Name: "startmenu";   Description: "创建开始菜单快捷方式"; GroupDescription: "附加图标:"
  Name: "desktopicon"; Description: "创建桌面快捷方式";   GroupDescription: "附加图标:"; Flags: unchecked
  ```
- `[Files]`：
  - 每个组件一条：`Source: "{#PayloadRoot}\<id>\*"; DestDir: "{app}\<id>"; Components: <id>; Flags: ignoreversion recursesubdirs createallsubdirs`
  - 卸载器载体一条：`Source: "{#PayloadRoot}\uninstall.exe"; DestDir: "{app}"; Flags: ignoreversion`
  - 内嵌脚本三条（装到 `{tmp}`，装完自动删）：
    ```
    Source: "..\..\scripts\Install.ps1";  DestDir: "{tmp}"; Flags: ignoreversion deleteafterinstall
    Source: "..\..\scripts\_Common.ps1"; DestDir: "{tmp}"; Flags: ignoreversion deleteafterinstall
    Source: "..\..\scripts\Migrate.ps1";  DestDir: "{tmp}"; Flags: ignoreversion deleteafterinstall
    ```
  > `deleteafterinstall` 的官方说明就是"为 `[Run]` 段要执行的程序准备的临时数据"——装完即删，安装根里不留 `scripts\`。
  > `Source` 的相对路径是相对**`.iss` 所在目录**（即 `build\installer\`）解析的，所以 `..\..\dist\release` 与 `..\..\scripts\*.ps1` 都对得上。
- `[Icons]` 五条（**只建开始菜单与桌面，不碰安装根里的 `.lnk`** —— 根目录那两个 `.lnk` 与 `launcher\` 下两个自启源由 `Install.ps1` 建）：
  ```
  Name: "{group}\启动托盘";   Filename: "{app}\launcher\DshLauncher.exe";     WorkingDir: "{app}"; Components: launcher;   Tasks: startmenu
  Name: "{group}\配置窗口";   Filename: "{app}\confighost\DshConfigHost.exe"; WorkingDir: "{app}"; Components: confighost; Tasks: startmenu
  Name: "{group}\守护进程";   Filename: "{app}\daemon\DshLauncherDaemon.exe"; WorkingDir: "{app}"; Components: daemon;     Tasks: startmenu
  Name: "{group}\卸载";       Filename: "{app}\uninstall.exe";                WorkingDir: "{app}";                       Tasks: startmenu
  Name: "{autodesktop}\DSH Web Launcher"; Filename: "{app}\launcher\DshLauncher.exe"; WorkingDir: "{app}"; Components: launcher; Tasks: desktopicon
  ```
- `[Registry]`（我们自己的「程序和功能」条目，全部 `Root: HKCU`）：
  子键 `Software\Microsoft\Windows\CurrentVersion\Uninstall\{{{#AppId}}}_is1`，值：
  `DisplayName` = `{#AppName}`、`DisplayIcon` = `{app}\uninstall.exe`（**永远存在**，不像 launcher 那样可能没装）、
  `InstallLocation` = `{app}`、`Publisher` = `DSH`、**`DisplayVersion`** = `{#AppVersion}`、
  `UninstallString` = `"{app}\uninstall.exe"`（含引号，Windows 的标准写法）、
  `NoModify` = dword 1、`NoRepair` = dword 1。
  > **子键名必须写 `{{{#AppId}}}_is1`**：manifest 的 appId 带花括号，Inno 会把裸 `{` 当常量起始符。
  > **版本值用 `DisplayVersion`**（ARP 显示的列），不是 `VersionInfoVersion`（那是 PE 文件版本属性，ARP 不读）。
  **不要**写 `EstimatedSize`（它依赖 payload 大小，会让 `.iss` 变成机器相关）。
  **不要**加 `Flags: uninsdeletekey`（`Uninstallable=no` 时没有 Inno 卸载器去执行它；这条键由 `Uninstall.ps1` 删，见 Task 5）。
- `[Run]` 两条：
  ```
  Filename: "{sys}\powershell.exe"; Parameters: "-NoProfile -ExecutionPolicy Bypass -File ""{tmp}\Migrate.ps1"" -Root ""{code:DetectedOldRoot}"" -TargetRoot ""{app}"" -Version ""{#AppVersion}"""; WorkingDir: "{app}"; StatusMsg: "{cm:Migrating}"; Flags: runhidden waituntilterminated logoutput; Check: ShouldMigrate
  Filename: "{sys}\powershell.exe"; Parameters: "-NoProfile -ExecutionPolicy Bypass -File ""{tmp}\Install.ps1"" -Root ""{app}"" -Version ""{#AppVersion}"""; WorkingDir: "{app}"; StatusMsg: "{cm:Initializing}"; Flags: runhidden waituntilterminated logoutput; Check: not ShouldMigrate
  ```
  > `Check:` 是 Inno 的通用参数（可用 `[Code]` 里的函数或布尔表达式），因此"要不要迁移"由 `[Code]` 决定、**执行**由 PS 决定。
  > `Install.ps1` 那边**不传** `-Components` —— 组件按入口文件是否存在判定（spec §6），不需要清单参与。

  > **`logoutput` 是必须的（审查发现的 Blocker）**：Inno 的 `[Run]` **忽略被调用程序的退出码**，
  > 所以 `Install.ps1` 失败（`exit 1`）时安装器**仍然报告成功**。加了 `logoutput` 之后，
  > PS 的输出会进 Inno 的安装日志（`/LOG=` 指定的文件），失败原因可追溯。
  > **更强的做法**（建议实现者做）：在 `[Code]` 的 `CurStepChanged(ssPostInstall)` 里
  > 用 `Exec()` 自己跑这两个脚本，检查返回码，失败时 `MsgBox` 报错并 `Abort`：
  > ```pascal
  > if not Exec(ExpandConstant('{sys}\powershell.exe'),
  >             '-NoProfile -ExecutionPolicy Bypass -File "' + ExpandConstant('{tmp}') + '\Install.ps1" -Root "' + ExpandConstant('{app}') + '" -Version {#AppVersion}',
  >             ExpandConstant('{app}'), SW_HIDE, ewWaitUntilTerminated, ResultCode) or (ResultCode <> 0) then
  > begin
  >   MsgBox('初始化失败，请查看安装日志。', mbError, MB_OK);
  >   Abort;
  > end;
  > ```
  > 这条路径比 `[Run]` 可靠（能拿到退出码），但需要在 `.iss` 生成器里额外生成一段 `[Code]`。
  > **二选一，但必须选一个**：不能既不检查退出码、又不写日志。
- `[CustomMessages]`（`build/installer/messages.iss`，手写）：至少包含
  `zhName.Migrating=正在从旧版本迁移…`、`zhName.Initializing=正在初始化…`、`zhName.RepairTitle=检测到既有安装`、
  `zhName.RepairMsg=检测到已安装的 DSH Web Launcher：%n%1%n%n是(Y)=修复并重新安装到该目录%n否(N)=全新安装向导%n取消=卸载`。

  > **两条硬规则**（审查发现）：
  > ① `zhName.` 前缀只有在生成器**同时产出 `[Languages]` 段**时才生效 ——
  >    必须生成 `Name: "zhName"; MessagesFile: "compiler:Languages\ChineseSimplified.isl"`，
  >    否则 `{cm:Migrating}` 是未知消息、iscc 编译报错。
  > ② 换行是 **`%n`**、占位符是 **`%1`**，不是 `\n` / `{1}`。

**`build/installer/code.iss`（手写 `[Code]`）的契约**

必须实现的函数（名字与签名逐字如下，Pascal Script）：

```pascal
function ReadInstallRootFromJson(const JsonPath: String): String;
function IsOldLayout(const Root: String): Boolean;
function DetectState: String;
function ShouldMigrate: Boolean;
function DetectedOldRoot: String;
function InitializeSetup: Boolean;
procedure CurStepChanged(CurStep: TSetupStep);
```

全局变量：`DshState: String`（`'FRESH'` 或 `'REPAIR'`）、`DshRoot: String`、`DshOldRoot: String`、`MigrateNeeded: Boolean`。

判定表（`DetectState`）：

| 序 | 判据 | 结果 |
|---|---|---|
| ① | `<APPDATA>\DshLauncher\install.json` 存在，解析出的 `installRoot` 非空且该目录存在 | `DshState='REPAIR'`，`DshRoot=<installRoot>` |
| ② | ① 不成立，但**自身目录**下同时存在 `launcher\` 与 `daemon\` | `DshState='REPAIR'`，`DshRoot=<自身目录>` |
| ③ | 都不成立 | `DshState='FRESH'`，`DshRoot=''` |

> ① 与 ② 的关系：① 优先；② 只是"install.json 丢了"的兜底。spec §7.1 的表格列了 ②，而同段的文字又说"判定只依赖 install.json"——这两句互相矛盾。本计划取**并集**：主判据是 install.json，② 只在 ① 不成立时生效，绝不覆盖 ①。

- `<APPDATA>` 用 **`GetEnvironmentVariable('APPDATA')`**，**不用** `{userappdata}`（CSIDL 常量）。理由：PowerShell 侧的 `Get-DataDir` 用的是 `$env:APPDATA`，两边必须一致；而且测试要能把数据目录重定向到临时目录。
- `ReadInstallRootFromJson` **不是通用 JSON 解析器**，只认 `Write-InstallJson` 写出的固定形状：从文本里找 `"installRoot"`，取冒号后第一个引号到下一个引号之间的内容，再把 `\\` 还原成 `\`。找不到 / 文件不存在 / 解析不出 → 返回 `''`。
  参考实现（`Delete`/`Copy`/`Pos` 都是 Inno Pascal Script 的内建函数）：
  ```pascal
  function ReadInstallRootFromJson(const JsonPath: String): String;
  var
    T: String;
    P, Q, R: Integer;
  begin
    Result := '';
    if not FileExists(JsonPath) then Exit;
    if not LoadStringFromFile(JsonPath, T) then Exit;
    P := Pos('"installRoot"', T);
    if P = 0 then Exit;
    Delete(T, P, 13);                       { 去掉键名（含两侧引号，共 13 个字符） }
    P := Pos(':', T);
    if P = 0 then Exit;
    Delete(T, P, 1);                        { 去掉冒号 }
    Q := Pos('"', T);
    if Q = 0 then Exit;
    Delete(T, Q, 1);                        { 去掉开引号 }
    R := Pos('"', T);
    if R = 0 then Exit;
    Result := Copy(T, 1, R - 1);
    Result := StringChangeEx(Result, '\\', '\', True);   { 反斜杠去转义 }
  end;
  ```

  > **`Delete` 的长度是 13，不是 11**：`"installRoot"` 含两侧引号共 **13** 个字符
  > （1 + 11 + 1）。写 11 会留下 `t"`，随后 `Pos('"')` 命中的是键名自己的收尾引号，
  > `Result` 变成 `t` 之类的垃圾 → 从外部目录启动时检测不到既有安装 →
  > Task 7 的 `DSHSTATE=REPAIR` 断言失败。**这一处必须逐字符数清楚。**
- `IsOldLayout(Root)`：`<Root>\DshLauncher\DshLauncher.exe` 或 `<Root>\DshLauncher\dist\DshLauncher.exe` 存在即为真（spec §7.5 的两种旧形态）。
- `DetectState` 判定完以后：若 `DshRoot <> ''` 且 `IsOldLayout(DshRoot)` → `MigrateNeeded := True; DshOldRoot := DshRoot`。
- `InitializeSetup` 的行为：
  - `DshState='FRESH'` → 直接 `Result := True`。
  - `DshState='REPAIR'`：
    - `WizardSilent` 为真（`/VERYSILENT`）→ `Result := True`（静默模式按"修复"处理，安装目录由 `/DIR=` 指定）。
    - 否则弹一个 `MsgBox`（`mbConfirmation` + `MB_YESNOCANCEL`），正文用 `{cm:RepairMsg}` 拼上 `DshRoot`：
      - `IDYES` → 预置安装目录：把 `HKCU\Software\{#AppId}_is1` 的 `InstallLocation` 写成 `DshRoot`（Inno 用它作为目录页的默认值），`Result := True`。
      - `IDNO` → 不预置目录（走全新安装向导），`Result := True`。
      - `IDCANCEL` → 若 `<DshRoot>\uninstall.exe` 存在则启动它，然后 `Result := False`（中止本次安装）。
  - **必须**用 `Log()` 打出这些标记（`/LOG=` 的日志文件里要能看到）：
    - `DSHSTATE=FRESH`
    - `DSHSTATE=REPAIR DSHROOT=<root>`
    - `DSMIGRATE=1 DSMIGRATEROOT=<root>`（需要迁移时）
- `CurStepChanged`：在 `ssPostInstall` 时把**安装器自身**复制到 `{app}\Install.exe`（§5.2 要求安装根里有 `Install.exe`，用户从那儿就能再次运行"修复/卸载"）：
  ```pascal
  procedure CurStepChanged(CurStep: TSetupStep);
  var
    SrcExe, DstExe: String;
  begin
    if CurStep <> ssPostInstall then Exit;
    SrcExe := ParamStr(0);                       { 0 = 正在运行的程序自身 }
    DstExe := ExpandConstant('{app}\Install.exe');
    if (SrcExe = '') or (CompareText(SrcExe, DstExe) = 0) then Exit;
    if FileCopy(SrcExe, DstExe, True) then
      Log('DSHINSTALLERCOPY=OK ' + DstExe)
    else
      Log('DSHINSTALLERCOPY=FAILED ' + DstExe);
  end;
  ```
  这是 `[Code]` 里除三态检测外的**唯一**额外动作，且是纯机械的（不探测、不写配置）。

- [ ] **Step 1: 写失败的测试**

创建 `scripts/tests/InnoScript.Tests.ps1`：

```powershell
. (Join-Path $PSScriptRoot 'TestFramework.ps1')

$repo = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
$iss  = Join-Path $repo 'build\installer\DshLauncher.iss'

# 生成器必须能只生成 .iss
& (Join-Path $repo 'build\Build-Release.ps1') -EmitIssOnly 2>&1 | Out-Null
Assert-Equal 0 $LASTEXITCODE '-EmitIssOnly 必须成功退出'
Assert-FileExists $iss '必须生成 build\installer\DshLauncher.iss'

$txt = Get-Content -LiteralPath $iss -Raw

# 段落齐全
foreach ($sec in @('[Setup]','[Types]','[Components]','[Tasks]','[Files]','[Icons]','[Registry]','[Run]','[CustomMessages]','[Code]')) {
    Assert-Contains $txt $sec ('生成的 .iss 必须含段落 ' + $sec)
}

# 关键约束
Assert-Contains $txt 'PrivilegesRequired=lowest' '必须 per-user 安装'
Assert-Contains $txt 'Uninstallable=no' '必须关掉 Inno 自己的卸载器'
Assert-Contains $txt 'CreateUninstallRegKey=no' '「程序和功能」条目由我们自己写'
Assert-Contains $txt 'iscustom' '必须有 custom 类型，否则组件不可逐个勾选'
Assert-Contains $txt 'DefaultDirName={localappdata}\Programs\DshLauncher' '默认安装目录必须是 per-user 的'
Assert-Contains $txt 'deleteafterinstall' '内嵌脚本装完必须删掉'
Assert-Contains $txt 'Components: launcher' '组件文件必须按组件归属'
Assert-Contains $txt 'Components: plugins' '插件必须也是一个组件'

# 生成的 .iss 里不得出现机器相关的绝对路径
Assert-True ($txt -notmatch 'C:\\Users\\') '生成的 .iss 不得含本机绝对路径'
Assert-True ($txt -notmatch 'D:\\') '生成的 .iss 不得含本机绝对路径'

# 校验模式：生成的必须与提交的逐字节一致
& (Join-Path $repo 'build\Build-Release.ps1') -CheckIss 2>&1 | Out-Null
Assert-Equal 0 $LASTEXITCODE '-CheckIss 必须通过（生成的 .iss 与提交的不一致）'
```

- [ ] **Step 2: 运行测试，确认失败**

Run: `powershell -NoProfile -ExecutionPolicy Bypass -File scripts\tests\Run-Tests.ps1 -Filter InnoScript`

Expected: FAIL —— `build\Build-Release.ps1` 不认识 `-EmitIssOnly`（退出码非 0）。

- [ ] **Step 3: 写 `build/installer/messages.iss` 与 `build/installer/code.iss`**

按上面的契约写。`code.iss` 里的**内容**（不含 `[Code]` 段头尾）就是那些函数；`messages.iss` 的内容就是那些 `[CustomMessages]` 行。**这两个文件是手写的，生成器原样拼进去。**

- [ ] **Step 4: 在 `Build-Release.ps1` 里实现生成器**

- 新增 `function New-InnoScript { param($Manifest, [string] $OutFile) }`：按上面的"生成规则"逐段拼字符串并写文件（**写 UTF-8 带 BOM、CRLF 换行**）。
- 段落顺序严格按上面列的顺序；`[CustomMessages]` 与 `[Code]` 的正文直接来自 `build\installer\messages.iss` / `build\installer\code.iss`（用 `Get-Content -Raw` 读进来）。
- `-EmitIssOnly`：调用 `New-InnoScript` 后 `exit 0`。
- `-CheckIss`：把生成结果写到临时文件 → 与已提交的 `build\installer\DshLauncher.iss` 逐字节比较（先统一换行为 CRLF）→ 不一致时打印第一处不同的行号与两侧内容并 `exit 1`；一致时打印 `ISS OK` 并 `exit 0`。
- **正常构建路径**（不带 `-EmitIssOnly` / `-CheckIss`）里也要做同样的事：生成 → 写 `build\installer\DshLauncher.iss` → 调用 `iscc`：
  ```powershell
  & (Join-Path $RepoRoot 'tools\innosetup\ISCC.exe') $issPath
  if ($LASTEXITCODE -ne 0) { throw "iscc 编译失败（退出码 $LASTEXITCODE）" }
  ```
  产物落在 `dist\installer\Install.exe`（`[Setup]` 的 `OutputDir` 指定）。
- **发行树里必须有 `plugins\` 目录**（哪怕插件 submodule 没初始化也要有内容），否则 `[Files]` 的 `plugins\*` 会匹配不到任何文件而编译失败：Build-Release 在 `plugins\dsh-get-token-url\` 不存在时，写一个 `dist\release\plugins\README.txt`，内容一句话说明"插件需要在源码树里初始化 submodule 后重新构建"。

- [ ] **Step 5: 生成并提交 `.iss`**

Run: `powershell -NoProfile -ExecutionPolicy Bypass -File build\Build-Release.ps1 -EmitIssOnly`

Expected: `build\installer\DshLauncher.iss` 被生成。

Run: `powershell -NoProfile -ExecutionPolicy Bypass -File build\Build-Release.ps1 -CheckIss`

Expected: 打印 `ISS OK`，退出码 `0`。

- [ ] **Step 6: 运行测试，确认通过**

Run: `powershell -NoProfile -ExecutionPolicy Bypass -File scripts\tests\Run-Tests.ps1 -Filter InnoScript`

Expected: 退出码 `0`，无 FAIL 行。

- [ ] **Step 7: 确认 `iscc` 能编译这份 `.iss`**

Run: `powershell -NoProfile -ExecutionPolicy Bypass -File build\Build-Release.ps1`

Expected: 退出码 `0`，`dist\installer\Install.exe` 存在，`dist\release\uninstall.exe` 存在。

> 若 `iscc` 报「找不到源文件」，说明 `dist\release\` 里少了对应组件目录 —— 那是 payload 组装的问题，不是 `.iss` 的问题。

- [ ] **Step 8: Commit**

```bash
git add build/Build-Release.ps1 build/installer/ scripts/tests/InnoScript.Tests.ps1
git commit -m "build: generate the Inno script from the component manifest"
```

---

### Task 7: 端到端 —— 编译 `Install.exe` 并做静默安装冒烟（B3）

**Files:**
- Create: `scripts/tests/Installer.Tests.ps1`

**Interfaces:**
- Consumes: Task 6 的 `dist\installer\Install.exe`、Task 2 的 `install.json`、Task 3 的 `Migrate.ps1`。
- Produces: 一个端到端测试，证明三件事：
  1. 静默安装后**只落盘被勾选的组件**，且 `install.json` 的 `components` 与之一致；
  2. 安装根里有 `Install.exe` 与 `uninstall.exe`，**没有** `scripts\`、**没有** `data\`；
  3. **从别处**再启动 `Install.exe`，能识别出既有安装（日志里出现 `DSHSTATE=REPAIR` 与 `DSHROOT=`）。

- [ ] **Step 1: 写失败的测试**

创建 `scripts/tests/Installer.Tests.ps1`：

```powershell
. (Join-Path $PSScriptRoot 'TestFramework.ps1')

$repo = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
$setup = Join-Path $repo 'dist\installer\Install.exe'

if (-not (Test-Path -LiteralPath $setup)) {
    & (Join-Path $repo 'build\Build-Release.ps1') 2>&1 | Out-Null
}
Assert-FileExists $setup 'Install.exe 必须存在（先跑 build\Build-Release.ps1）'

$t = New-TestDir -Prefix 'dsh-installer'
$oldAppData = $env:APPDATA
$oldLocal   = $env:LOCALAPPDATA
$realData   = Join-Path $env:APPDATA 'DshLauncher'
$realBefore = if (Test-Path -LiteralPath $realData) { @(Get-ChildItem -LiteralPath $realData -Recurse -File -Force).Count } else { -1 }
try {
    # 把数据目录重定向到临时目录，绝不碰真机 APPDATA
    $env:APPDATA     = Join-Path $t 'AppData\Roaming'
    $env:LOCALAPPDATA = Join-Path $t 'AppData\Local'
    New-Item -ItemType Directory -Force -Path $env:APPDATA | Out-Null
    New-Item -ItemType Directory -Force -Path $env:LOCALAPPDATA | Out-Null

    $app  = Join-Path $t 'app'
    $log  = Join-Path $t 'install.log'
    # /TASKS="!startmenu" 用来**不建开始菜单快捷方式**（{group} 走 CSIDL，不受 APPDATA 重定向影响）
    & $setup /VERYSILENT /SUPPRESSMSGBOXES /NORESTART "/DIR=$app" `
            /COMPONENTS="launcher,daemon" /TASKS="!startmenu,!desktopicon" "/LOG=$log" 2>&1 | Out-Null
    Assert-Equal 0 $LASTEXITCODE '静默安装必须成功'

    # 只落盘被勾的组件
    Assert-FileExists (Join-Path $app 'launcher\DshLauncher.exe') 'launcher 必须装上'
    Assert-FileExists (Join-Path $app 'daemon\DshLauncherDaemon.exe') 'daemon 必须装上'
    Assert-True (-not (Test-Path -LiteralPath (Join-Path $app 'confighost'))) '没勾的 confighost 不该出现'
    Assert-True (-not (Test-Path -LiteralPath (Join-Path $app 'plugins'))) '没勾的 plugins 不该出现'

    # 安装根的构成
    Assert-FileExists (Join-Path $app 'Install.exe') '安装根里必须有 Install.exe'
    Assert-FileExists (Join-Path $app 'uninstall.exe') '安装根里必须有 uninstall.exe'
    Assert-True (-not (Test-Path -LiteralPath (Join-Path $app 'scripts'))) '安装根里不得有 scripts\'
    Assert-True (-not (Test-Path -LiteralPath (Join-Path $app 'data'))) '安装根里不得有 data\'

    # install.json 落在数据目录，components 与实际一致
    $ij = Join-Path $env:APPDATA 'DshLauncher\install.json'
    Assert-FileExists $ij 'install.json 必须写在数据目录'
    $j = Get-Content -LiteralPath $ij -Raw | ConvertFrom-Json
    Assert-Equal $app $j.installRoot 'installRoot 必须是本次安装目录'
    Assert-Equal 2 @($j.components).Count 'components 必须只有被勾的两个'
    Assert-Contains (@($j.components) -join ',') 'launcher' 'components 必须含 launcher'
    Assert-Contains (@($j.components) -join ',') 'daemon' 'components 必须含 daemon'
    Assert-True ((@($j.components) -join ',') -notmatch 'confighost') 'components 不得含 confighost'

    # Review Focus #5：从别处启动必须识别出既有安装
    $elsewhere = Join-Path $t 'elsewhere'
    New-Item -ItemType Directory -Force -Path $elsewhere | Out-Null
    Copy-Item -LiteralPath $setup -Destination (Join-Path $elsewhere 'Install.exe') -Force
    $log2 = Join-Path $t 'repair.log'
    & (Join-Path $elsewhere 'Install.exe') /VERYSILENT /SUPPRESSMSGBOXES /NORESTART "/DIR=$app" "/LOG=$log2" 2>&1 | Out-Null
    Assert-Equal 0 $LASTEXITCODE '第二次静默安装必须成功'
    $log2txt = Get-Content -LiteralPath $log2 -Raw
    Assert-Contains $log2txt 'DSHSTATE=REPAIR' '必须识别出既有安装'
    Assert-Contains $log2txt $app '日志里必须写出既有安装根'

    # 真机 APPDATA 一个字节都不能被碰
    $realAfter = if (Test-Path -LiteralPath $realData) { @(Get-ChildItem -LiteralPath $realData -Recurse -File -Force).Count } else { -1 }
    Assert-Equal $realBefore $realAfter '真机 APPDATA 的文件数不得变化'
} finally {
    $env:APPDATA = $oldAppData
    $env:LOCALAPPDATA = $oldLocal
    # 清掉测试写进 HKCU 的「程序和功能」条目
    $ark = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall'
    if (Test-Path -LiteralPath $ark) {
        foreach ($k in @(Get-ChildItem -LiteralPath $ark -ErrorAction SilentlyContinue)) {
            $us = (Get-ItemProperty -LiteralPath $k.PSPath -Name 'UninstallString' -ErrorAction SilentlyContinue).UninstallString
            if ($us -and $us.IndexOf($app, [StringComparison]::OrdinalIgnoreCase) -ge 0) {
                Remove-Item -LiteralPath $k.PSPath -Recurse -Force -ErrorAction SilentlyContinue
            }
        }
    }
    Remove-TestDir $t
}
```

- [ ] **Step 2: 运行测试，确认失败**

Run: `powershell -NoProfile -ExecutionProfile Bypass -File scripts\tests\Run-Tests.ps1 -Filter Installer`

Expected: 第一次 FAIL（`Install.exe` 还没编译出来，或安装后布局不对）。把失败信息当作要修的实现问题。

- [ ] **Step 3: 修到通过**

按测试报错逐项修。**只允许改实现，不许改这个测试的断言**（除断言与 spec 明确冲突时，在提交信息里写明）。

需要重点检查的三处：
1. `[Files]` 的组件归属对不对（没勾的组件不能落盘）。
2. `install.json` 的数据目录是不是 `%APPDATA%\DshLauncher\`（**不是** `{app}\data\`）。
3. `[Code]` 的 `CurStepChanged` 有没有把 `Install.exe` 复制进 `{app}`。

- [ ] **Step 4: 全部测试通过**

Run: `powershell -NoProfile -ExecutionPolicy Bypass -File scripts\tests\Run-Tests.ps1`

Expected: 退出码 `0`。

- [ ] **Step 5: 人工验收清单（spec §10 的 B3 验收项）**

在**一台没装过本项目的机器**上（或先把真机 `%APPDATA%\DshLauncher` 备份好）逐条做，每条都要留下截图/日志：

| # | 动作 | 期望 |
|---|---|---|
| 1 | 双击 `Install.exe` → 全新安装 | 目录页默认 `%LOCALAPPDATA%\Programs\DshLauncher`；组件页四个组件，**前三个勾上、plugins 没勾** |
| 2 | 勾上 `plugins` 再装 | `<安装根>\plugins\dsh-get-token-url\` 出现；提示用户执行 `dsh plugin add "<安装根>\plugins\dsh-get-token-url"` |
| 3 | 装完打开配置窗口 | 配置能读写 `%APPDATA%\DshLauncher\DshLauncherDaemon_Config.ps1`；`defaults.json` 已生成 |
| 4 | 从**别处**（例如下载目录）再双击 `Install.exe` | 识别出既有安装并给出修复 / 卸载 / 重新安装三选一；**不新建第二份安装记录** |
| 5 | 选「卸载」 | 载体从 `%TEMP%` 跑 `Uninstall.ps1`；三段式问答照旧；答"否"时 `%APPDATA%\DshLauncher\` 原样留下 |
| 6 | 答"是"清用户数据 | `%APPDATA%\DshLauncher\` 被删干净 |
| 7 | 「程序和功能」里 | 条目在，指向 `<安装根>\uninstall.exe`；卸载后条目消失 |

- [ ] **Step 6: Commit**

```bash
git add scripts/tests/Installer.Tests.ps1
git commit -m "test: end-to-end coverage for the installer (components, layout, three-state)"
```

---

### Task 8: 退休手工同步清单与发布副本树（B4）

**Files:**
- Delete: `scripts/Sync-Release.ps1`
- Delete: `同步到发布版.cmd`（仓库根；它只调用上面那个脚本）
- 本地清理（**不入 git**）：`<仓库根>\dsh-web-launcher-daemon\`、`<仓库根>\dsh-web-launcher-daemon-v0.2.0.zip`、`<仓库根>\dsh-web-launcher-daemon-v0.3.0.zip`

**Interfaces:**
- Consumes: 无
- Produces: 仓库里**不再有**任何"手工同步清单"；发行物只由 `build/Build-Release.ps1` + Inno 生成。

- [ ] **Step 1: 确认没有别的东西还引用 `Sync-Release`**

Run: `git grep -n "Sync-Release\|同步到发布版\|dsh-web-launcher-daemon" -- . ':!docs/superpowers'`

Expected: 命中只剩 `plugins/README.md`（Task 11 会改）与 `.gitignore`（Task 9 会改）。**如果还有别的脚本引用它，一并处理掉再继续。**

- [ ] **Step 2: 删掉脚本与包装器**

```bash
git rm scripts/Sync-Release.ps1
git rm "同步到发布版.cmd"
```

- [ ] **Step 3: 删掉本地的发布副本树与两个 61 MB 的 zip**

**这些文件都在 `.gitignore` 里（`dsh-web-launcher-daemon/` 与 `*.zip`），不入 git，所以这是本机清理。** 删之前必须先核对路径，别删错：

```powershell
# 不要硬编码检出路径：本任务可能在 worktree 里执行，硬编码主检出会让下面的删除变成静默 no-op，
# 而"路径已不存在"的检查又会假通过。
$repo = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
foreach ($p in @("$repo\dsh-web-launcher-daemon",
                 "$repo\dsh-web-launcher-daemon-v0.2.0.zip",
                 "$repo\dsh-web-launcher-daemon-v0.3.0.zip")) {
    if (Test-Path -LiteralPath $p) {
        $item = Get-Item -LiteralPath $p
        $sizeMB = if ($item.PSIsContainer) { 0 } else { $item.Length / 1MB }
        Write-Output ("将删除: {0}  ({1:N1} MB)" -f $item.FullName, $sizeMB)
    } else {
        Write-Output ("不存在（跳过）: {0}" -f $p)
    }
}
```

> **必须验证 `$repo` 是预期的那个根**：先 `Write-Output $repo` 看一眼。
> 在 worktree 里跑时它指向 `.agents\worktrees\refactor-layout`，
> 而那三个本地产物在**主检出**里 —— 所以 worktree 里这条清理是 no-op 属正常，
> 但**不能因此报告"已清理"**。执行后把"实际删除了什么"如实打印出来。

确认打印出来的三个路径**都在仓库根**、且前两个是 zip 之后，再执行：

```powershell
Remove-Item -LiteralPath "$repo\dsh-web-launcher-daemon" -Recurse -Force -ErrorAction SilentlyContinue
Remove-Item -LiteralPath "$repo\dsh-web-launcher-daemon-v0.2.0.zip" -Force -ErrorAction SilentlyContinue
Remove-Item -LiteralPath "$repo\dsh-web-launcher-daemon-v0.3.0.zip" -Force -ErrorAction SilentlyContinue
```

Expected: 三个路径都不再存在；仓库根腾出约 122 MB。

- [ ] **Step 4: 确认仓库里已经没有发布副本**

Run: `git ls-files | Select-String 'dsh-web-launcher-daemon'`

Expected: 无输出（发布副本从来没入过 git，这一步只是确认）。

- [ ] **Step 5: Commit**

```bash
git commit -m "refactor: retire the hand-written release sync script and its wrapper"
```

---

### Task 9: `.gitignore` 收尾（B4）

**Files:**
- Modify: `.gitignore`

**Interfaces:**
- Consumes: B0 的 Task 1 已经把 `dist/` 与 `tools/innosetup/` 加进 `.gitignore`，并把旧路径条目改成了新布局。
- Produces: 一份与新布局一致的 `.gitignore`。

- [ ] **Step 1: 读一遍当前的 `.gitignore`**

Run: `Get-Content .gitignore`

Expected: 能看到 B0 留下的 `dist/`、`tools/innosetup/`、`src/launcher/dist/`、`src/confighost/defaults.json` 等条目。

- [ ] **Step 2: 删掉已经退休的条目**

删掉这两行：

```
_ps2exe_dl/
dsh-web-launcher-daemon/
```

> `_ps2exe_dl/` 退休的理由：本机装的是**已注册的 PowerShell 模块** `ps2exe` 1.0.17（`Import-Module ps2exe` 即可用），不再需要把第三方源码包塞进仓库（spec §3.1）。
> `dsh-web-launcher-daemon/` 退休的理由：发布副本树不再存在（Task 8）。

- [ ] **Step 3: 核对剩下的条目与新布局一致**

逐条确认（不一致就改）：

| 条目 | 期望 |
|---|---|
| `dist/` | 保留（覆盖 `dist\dev-install\` / `dist\release\` / `dist\installer\` / `dist\staging\`） |
| `tools/innosetup/` | 保留（Inno Setup 不入 git） |
| `DshLauncher/dist/` | 应为 `src/launcher/dist/` |
| `DshLauncher/DshLauncher.json` | 应为 `src/launcher/DshLauncher.json` |
| `ConfigHost/defaults.json` | 应为 `src/confighost/defaults.json` |
| `ConfigHost/DshConfigHost.exe` | 应为 `src/confighost/DshConfigHost.exe` |
| `ConfigHost/*.dll` | 应为 `src/confighost/*.dll` |
| `autostart/*.lnk` | 应为 `src/launcher/*.lnk` |
| `DshLauncherDaemon.exe`（仓库根） | 改为 `src/daemon/DshLauncherDaemon.exe` |
| `DshLauncher.lnk` | 保留（根目录的运行时快捷方式） |
| `_backup/` | 保留 |
| `*.zip` | 保留（防止误提交大包） |

- [ ] **Step 4: 验证没有产物会被误提交**

Run: `git status --porcelain --ignored | Select-String 'dist/|tools/innosetup|src/launcher/dist|src/confighost/DshConfigHost.exe' | Select-Object -First 5`

Expected: 输出里这些路径都带 `!!`（ignored）标记。

Run: `git status --porcelain`

Expected: 只有 `.gitignore` 本身是待提交状态。

- [ ] **Step 5: Commit**

```bash
git add .gitignore
git commit -m "chore: align .gitignore with the new layout and drop retired entries"
```

---

### Task 10: 更新三份根 README（B4）

**Files:**
- Modify: `README.md`（中文）
- Modify: `README.en.md`（英文）
- Modify: `README_DSH.md`（中文，给 DSH 用户看的）

**Interfaces:**
- Consumes: 新布局的事实（本计划 + B0–B2 计划）。
- Produces: 三份 README 里**不再出现**旧布局的任何字样。

- [ ] **Step 1: 列出必须被改掉的旧字样**

这些字符串在新布局下全是错的（逐个替换）：

| 旧字样 | 新字样 |
|---|---|
| `DshLauncher\`（作为组件目录） | `launcher\` |
| `ConfigHost\`（作为组件目录） | `confighost\` |
| `autostart\` | `launcher\`（自启源 `.lnk` 与 `.vbs` 都在这儿） |
| `DshLauncherDaemon_Config.ps1`（说它在安装根） | 它在**数据目录** `%APPDATA%\DshLauncher\` |
| `DshLauncher\DshLauncher.json` | `%APPDATA%\DshLauncher\DshLauncher.json` |
| `ConfigHost\defaults.json` | `%APPDATA%\DshLauncher\defaults.json` |
| `dsh-web-launcher-daemon-v0.3.0.zip` | `Install.exe` |
| `解压 … 到任意位置` | `运行 Install.exe`（安装向导选目录） |
| `dsh-web-launcher-daemon\` | `<安装根>\` |
| `同步到发布版.cmd` | `build\Build-Release.ps1` |
| `_ps2exe_dl` | `Import-Module ps2exe`（已注册的模块） |
| `Install.cmd` / `Fixed.cmd` / `Initialization.cmd` / `uninstall.cmd` | 它们在 `scripts\` 下；发行版里改由 `Install.exe` / `uninstall.exe` 承担 |

- [ ] **Step 2: 改 `README.md`**

必须改到的章节（对照现有小节标题）：

- **「安装与首次使用」**：改成「运行 `Install.exe` → 选目录 → 勾组件 → 安装」。写清默认目录 `%LOCALAPPDATA%\Programs\DshLauncher`、**per-user 免管理员**、四个组件的勾选与默认状态、装完数据落在 `%APPDATA%\DshLauncher\`。
- **「四个入口脚本各管什么」**：改成「发行版只有 `Install.exe` 与 `uninstall.exe`；源码树里是 `scripts\*.cmd`」。
- **「源码布局」**：改成新的目录树（`src\launcher\` / `src\confighost\` / `src\daemon\` / `src\shared\` / `src\tools\` / `scripts\` / `build\` / `plugins\` / `assets\` / `dist\`（产物，不入库）/ `tools\innosetup\`（产物，不入库））。
- **「从源码重新编译」**：三套链的路径改成 `src\launcher\build.cmd` / `src\confighost\build.cmd` / `src\daemon\build.cmd`，产物落在 `dist\dev-install\`；daemon 那段改成 `Import-Module ps2exe` + `Invoke-PS2EXE`（**删掉 `_ps2exe_dl` 的说法**）。
- **「卸载」**：改成「运行 `<安装根>\uninstall.exe`（或在「程序和功能」里卸载）；三段式问答不变；第 [3] 段现在清的是**数据目录**」。
- **「诊断开关」**：路径改成 `confighost\DshConfigHost.exe --selftest` 等。
- **「版本」**：写明版本号的唯一来源是 `build\components.json`。

- [ ] **Step 3: 改 `README.en.md`**

与 `README.md` **逐节对应**，英文改写。保持两个 README 的章节顺序一致（便于对照维护）。

- [ ] **Step 4: 改 `README_DSH.md`**

这份是给 DSH 用户看的，重点是「怎么把插件挂上去」与「目录里各是什么」：
- 目录表改成新布局（`src\launcher\` / `src\confighost\` / `src\daemon\` / `scripts\` / `build\` / `plugins\`）。
- 插件安装一节：装完 `Install.exe` 后执行 `dsh plugin add "<安装根>\plugins\dsh-get-token-url"`。
- 不入库产物一节：改成 `dist\`、`tools\innosetup\`、`log\`、`_backup\`、`src\launcher\dist\` 等。
- daemon 编译一节：`_ps2exe_dl` → `Import-Module ps2exe`。
- 自启快捷方式一节：`autostart\*.lnk` → `launcher\*.lnk`。

- [ ] **Step 5: 验证没有残留的旧字样**

Run:
```powershell
Select-String -Path README.md,README.en.md,README_DSH.md `
    -Pattern 'ConfigHost\\','DshLauncher\\','autostart\\','dsh-web-launcher-daemon','_ps2exe_dl','Sync-Release'
```

Expected: **无任何输出**。（`DshLauncherDaemon_Config.ps1` 与 `DshLauncher.json` 这两个**文件名**本身不变，只是它们所在的目录变了 —— 上面这条正则不匹配它们，安全。）

- [ ] **Step 6: Commit**

```bash
git add README.md README.en.md README_DSH.md
git commit -m "docs: update root READMEs for the new layout and installer"
```

---

### Task 11: 更新子 README 与 `docs/config-host.md`（B4）

**Files:**
- Modify: `src/launcher/README.md`
- Modify: `src/confighost/README.md`
- Modify: `scripts/README.md`
- Modify: `plugins/README.md`
- Modify: `assets/README.md`
- Modify: `docs/config-host.md`

> **关于"4 份子 README"**：实际盘下来是 **5 份**（`src/launcher`、`src/confighost`、`scripts`、`plugins`、`assets`），外加 `docs/config-host.md`。本任务把 6 份一起改完 —— 少改任何一份，README 就仍然与实际布局不符。

**Interfaces:**
- Consumes: 新布局的事实。
- Produces: 6 份文档里**不再出现**旧布局的任何字样。

- [ ] **Step 1: 改 `src/launcher/README.md`**

- 路径表：`ConfigHost\DshConfigHost.exe` → `..\confighost\DshConfigHost.exe`（相对 `src\launcher\`）。
- JSON 位置：`DshWebLauncherDaemon\DshLauncher\DshLauncher.json` → 数据目录 `%APPDATA%\DshLauncher\DshLauncher.json`；把「三个候选位置」那段改成「数据目录优先 + 旧布局回退」。
- 编译一节：`DshLauncher\build.cmd` → `src\launcher\build.cmd`；图标路径 `..\assets\` → `..\..\assets\`。
- 快捷方式：说明 4 个 `.lnk` 现在分别在哪（根目录 2 个 + `launcher\` 下 2 个自启源），以及**托盘启动时会自愈**。
- 「三个必须知道的实现约束」那节：路径示例同步改成新布局。

- [ ] **Step 2: 改 `src/confighost/README.md`**

- 明确 `DshConfigHost.exe` 必须待在 `<安装根>\confighost\`（程序靠自身位置反推安装根）。
- `defaults.json` 的位置：`<安装根>\confighost\defaults.json` → 数据目录 `%APPDATA%\DshLauncher\defaults.json`。
- `wwwroot` 与 `default-config.ps1` 的复制规则同步更新。
- 编译一节：`ConfigHost\build.cmd` → `src\confighost\build.cmd`。

- [ ] **Step 3: 改 `scripts/README.md`**

- 目录表：`autostart\` → `launcher\`；`ConfigHost\default-config.ps1` → `confighost\default-config.ps1`。
- 快捷方式表：`autostart\` 那两行改成 `launcher\`。
- 加一节说明这 6 个 ps1 谁在什么时候跑：`Install.ps1`（安装 / dev 初始化）、`Fixed.ps1`（整体重置，唯一会覆盖配置且先备份）、`Initialization.ps1`（搬动目录后重建 `.lnk` + 体检）、`Uninstall.ps1`（三段式卸载，**唯一实现**）、`Migrate.ps1`（旧布局迁移）、`_Common.ps1`（共享函数）。
- 写明：**发行安装包里没有 `scripts\`** —— 它们被 Inno 内嵌，装完从临时目录执行完即删。

- [ ] **Step 4: 改 `plugins/README.md`**

- 「未初始化 submodule 时目录为空，发布包会缺插件」那一行：改成 `build\Build-Release.ps1` 的行为（submodule 未初始化 → 发行树的 `plugins\` 里只有一份说明文件，并打一行 WARN）。
- 补一句：发行版里插件位于 `<安装根>\plugins\dsh-get-token-url\`，装完要 `dsh plugin add "<安装根>\plugins\dsh-get-token-url"` 才生效。

- [ ] **Step 5: 改 `assets/README.md`**

- `DshLauncher\build.cmd` → `src\launcher\build.cmd`；`DshLauncher\DshLauncher\DshLauncher.csproj` → `src\launcher\DshLauncher.csproj`；图标相对路径 `..\..\assets\` 保持。

- [ ] **Step 6: 改 `docs/config-host.md`**

- 「直接双击 `ConfigHost\DshConfigHost.exe`」 → `<安装根>\confighost\DshConfigHost.exe`。
- 「配置写在 `DshLauncher\DshLauncher.json`」 → `%APPDATA%\DshLauncher\DshLauncher.json`。
- 快捷方式表：`autostart\` → `launcher\`。
- 重建一节：`ConfigHost\build.cmd` → `src\confighost\build.cmd`。
- 「找不到安装目录」那条提示：改成「exe 被从 `confighost\` 里挪走了」。

- [ ] **Step 7: 验证没有残留的旧字样**

Run:
```powershell
Select-String -Path src\launcher\README.md,src\confighost\README.md,scripts\README.md,plugins\README.md,assets\README.md,docs\config-host.md `
    -Pattern 'ConfigHost\\','DshLauncher\\','autostart\\','dsh-web-launcher-daemon','_ps2exe_dl','Sync-Release'
```

Expected: **无任何输出**。

- [ ] **Step 8: 确认仓库里不再有任何"手工同步"的痕迹**

Run: `git grep -n "Sync-Release\|同步到发布版\|dsh-web-launcher-daemon\|_ps2exe_dl" -- . ':!docs/superpowers'`

Expected: 无输出（`docs/superpowers\` 下的 spec 与两份计划是历史记录，保留）。

- [ ] **Step 9: Commit**

```bash
git add src/launcher/README.md src/confighost/README.md scripts/README.md plugins/README.md assets/README.md docs/config-host.md
git commit -m "docs: align component READMEs and config-host guide with the new layout"
```

---

## 完成标准

B3–B4 完成时，下列每一条都必须**实际验证过**，不是"应该成立"：

1. `tools\innosetup\ISCC.exe` 存在且能编译；`build\Check-Toolchain.ps1` 不再报 `MISSING: iscc`。
2. `build\installer\DshLauncher.iss` 是**生成物**，`build\Build-Release.ps1 -CheckIss` 通过；手改这个文件会让检查失败。
3. `.iss` 里只有 `[Code]` 与 `[CustomMessages]` 是手写的；`[Components]` / `[Files]` / `[Icons]` / `[Registry]` / `[Run]` 全部由 `build/components.json` 生成。
4. 四个组件都能勾选；前三个默认勾选、`plugins` 默认不勾；没勾的组件在安装根里**完全不落盘**，`install.json` 的 `components` 与之一致。
5. 安装根里只有：4 个组件文件夹（按勾选）+ `log\` + 2 个 `.lnk` + `Install.exe` + `uninstall.exe`。**没有** `scripts\`、`data\`、`autostart\`、`_backup\`。
6. `install.json` 落在 `%APPDATA%\DshLauncher\`；dev 树的那份落在 `dist\dev-install\data\`；**dev 跑完真机 APPDATA 逐字节不变**。
7. 从任意位置启动 `Install.exe` 都能识别既有安装（日志里有 `DSHSTATE=REPAIR` + `DSHROOT=`），并提供安装 / 修复 / 卸载三选一。
8. 迁移旧布局时，旧配置里的自定义值（端口、`NODE_EXE`、`DSH_HOME`、打开方式）**全部活下来**；探测不到的键保留 `__DETECT_*__` 占位符并报 WARN；旧目录在失败时原封不动。
9. `uninstall.exe` 跑的是 `scripts\Uninstall.ps1` 这**唯一一份**实现（载体里内嵌的 ps1 与仓库里的逐字节一致）；卸载器能删掉自己所在的安装根；用户在第 [3] 段答"否"时用户数据原样留下；「程序和功能」里的条目在卸载后消失。
10. 全链路 per-user：安装与卸载都不弹 UAC、不写 HKLM。
11. 仓库里没有 `Sync-Release.ps1`、没有 `同步到发布版.cmd`、没有发布副本树、没有两个 61 MB 的 zip、没有 `_ps2exe_dl`。
12. `.gitignore` 与新布局一致；`dist/` 与 `tools/innosetup/` 都不会被误提交。
13. 三份根 README + 五份子 README + `docs/config-host.md` 里**没有**旧布局的字样（用 Task 10 / Task 11 的 `Select-String` 命令验证为空）。
14. 全部测试通过：
    ```bash
    powershell -NoProfile -ExecutionPolicy Bypass -File scripts/tests/Run-Tests.ps1
    dotnet test src/launcher/tests/Tray.Tests.csproj
    dotnet test src/confighost/tests/ConfigHost.Tests.csproj
    node --test src/tools/test-page-logic.mjs
    ```
