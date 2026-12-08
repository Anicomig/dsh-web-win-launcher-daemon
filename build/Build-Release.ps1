#requires -Version 5.1
<#
.SYNOPSIS
    把 dist\dev-install 的构建产物组装成发行树（交付态）。

.DESCRIPTION
    dev 树（dist\dev-install）是构建中间态，发行树（默认 dist\release）是交付态。
    本脚本只做「组装 + 版本注入」，**不重新编译任何组件**：

      - 运行物清单来自 build\components.json（唯一真相，见 interfaces.md §1.4）
      - 运行物来源 = dist\dev-install\<component>\；launcher 的 .vbs/.lnk 从 src\launcher\ 取
      - 版本号来源 = version.json 的 version，可用 -Version 覆盖

    产物：
      <Out>\launcher\  <Out>\confighost\  <Out>\daemon\  [<Out>\plugins\]  <Out>\log\
      <Out>\uninstall.exe.placeholder       （src\uninstaller 尚未建立时的占位）
      <Out>\daemon\DshLauncherDaemon.ps1    （注入了清单版本号的发行树副本，不改源码树）
      <Out>\..\release-meta\version.txt     （给 B3 的 .iss 生成器读）
      <Out>\..\release-meta\tray-build.cmd  （注入版本号的托盘 build.cmd 副本，供复现）

    硬约束（interfaces.md §1 R1）：发行树不得含 data\ / scripts\ / autostart\。
    data\ 的存在就是「这是 dev 树」的标记。

.PARAMETER Out
    发行树目录。默认 <repo>\dist\release。相对路径按仓库根解析。

.PARAMETER Version
    版本号，默认取 build\version.json 的 version。

.PARAMETER SkipPlugins
    跳过 plugins 组件。submodule 未初始化（目录空）时也会自动跳过并 WARN。
#>
[CmdletBinding()]
param(
    [string] $Out = '',
    [string] $Version = '',
    [switch] $SkipPlugins,
    # 只生成 build\installer\DshLauncher.iss 然后退出：
    # 不组装发行树、不调用 iscc。用来在改完生成规则后刷新并提交 .iss。
    [switch] $EmitIssOnly,
    # 生成到临时文件，与仓库里已提交的 .iss 逐字节比较。
    # 一致 -> 打印 ISS OK 并 exit 0；不一致 -> 打印第一处差异并 exit 1。
    [switch] $CheckIss
)

$ErrorActionPreference = 'Stop'

# $PSScriptRoot 是本文件所在的 build\ 目录，上一级是仓库根。
if (-not $PSScriptRoot) { Write-Host 'ERROR: 无法定位脚本目录（PSScriptRoot 为空）' -ForegroundColor Red; exit 1 }
$RepoRoot = (Split-Path -Parent $PSScriptRoot).TrimEnd('\')
$ManifestPath = Join-Path $PSScriptRoot 'components.json'
# 版本/产品元数据的唯一真相。与组件清单分开：加组件不碰版本文件，发版不碰组件清单。
$VersionPath  = Join-Path $PSScriptRoot 'version.json'

# 安装时由 Install.ps1 生成的 .lnk —— 源码树里本来就没有，缺失不算错误。
$InstallTimeShortcuts = @('LaunchDshLauncher.lnk', 'LaunchDshLauncherDaemon.lnk')

function Fail {
    param([string] $Message)
    Write-Host ('ERROR: ' + $Message) -ForegroundColor Red
    exit 1
}

function Write-Step {
    param([string] $Message)
    Write-Host ('==> ' + $Message)
}

function Write-Ok {
    param([string] $Message)
    Write-Host ('  OK   ' + $Message) -ForegroundColor Green
}

function Write-Skip {
    param([string] $Message)
    Write-Host ('  WARN ' + $Message) -ForegroundColor Yellow
}

function Resolve-RepoRelative {
    param([string] $Path)
    if ([System.IO.Path]::IsPathRooted($Path)) { return [System.IO.Path]::GetFullPath($Path) }
    return [System.IO.Path]::GetFullPath((Join-Path $RepoRoot $Path))
}

# ---------------------------------------------------------------------------
# Inno 脚本生成器
#
# 生成的 .iss 是 build\components.json 的**纯函数**（加上两个手写片段文件）。
# 所以里面不得出现任何与本机路径、payload 大小、插件是否已 clone 有关的字面量 ——
# 否则 -CheckIss 的逐字节比较会随机器而变。
#
# 段落顺序固定：
#   [Setup] [Types] [Components] [Tasks] [Files] [Icons] [Registry] [Run]
#   [Languages] [CustomMessages] [Code]
# ---------------------------------------------------------------------------
function New-InnoScript {
    param(
        [Parameter(Mandatory=$true)] $Manifest,
        [Parameter(Mandatory=$true)][string] $OutFile
    )

    $nl = "`r`n"
    $sb = New-Object System.Text.StringBuilder

    function Add([string] $s) { [void]$sb.Append($s + $script:__nl) }

    $script:__nl = $nl

    # appId 的花括号必须剥掉：#define 里存裸 GUID，[Setup] 里用 {{{#AppId}}} 转义。
    $appIdRaw = [string] $verMeta.appId
    $appId = $appIdRaw.Trim()
    if ($appId.StartsWith('{')) { $appId = $appId.Substring(1) }
    if ($appId.EndsWith('}')) { $appId = $appId.Substring(0, $appId.Length - 1) }
    $appVer = [string] $verMeta.version

    # --- 文件头 ---
    Add '; ============================================================================'
    Add ';  DshLauncher.iss —— 本文件是**生成物，勿手改**'
    Add ';'
    Add ';  生成: powershell -NoProfile -ExecutionPolicy Bypass -File build\Build-Release.ps1 -EmitIssOnly'
    Add ';  校验: powershell -NoProfile -ExecutionPolicy Bypass -File build\Build-Release.ps1 -CheckIss'
    Add ';'
    Add ';  唯一真相是 build\components.json；两个手写片段是'
    Add ';  build\installer\messages.iss 与 build\installer\code.iss。'
    Add '; ============================================================================'
    Add ''
    Add ('#define AppName "DSH Web Launcher"')
    Add ('#define AppVersion "' + $appVer + '"')
    Add ('#define AppId "' + $appId + '"')
    Add '#define PayloadRoot "..\..\dist\release"'
    Add ''

    # --- [Setup] ---
    Add '[Setup]'
    Add 'AppName={#AppName}'
    Add 'AppVersion={#AppVersion}'
    Add 'AppId={{{#AppId}}}'
    Add 'DefaultDirName={localappdata}\Programs\DshLauncher'
    Add 'DefaultGroupName={#AppName}'
    Add 'PrivilegesRequired=lowest'
    Add 'Uninstallable=no'
    Add 'CreateUninstallRegKey=no'
    Add 'OutputBaseFilename=Install'
    Add 'OutputDir=..\..\dist\installer'
    Add 'Compression=lzma2'
    Add 'SolidCompression=no'
    Add 'WizardStyle=modern'
    Add 'ArchitecturesAllowed=x64compatible'
    Add 'CloseApplications=yes'
    Add 'VersionInfoVersion={#AppVersion}'
    Add 'VersionInfoProductVersion={#AppVersion}'
    Add 'VersionInfoDescription={#AppName} 安装程序'
    Add ''

    # --- [Languages]（必须在 [CustomMessages] 之前；zhName 前缀靠它生效）---
    Add '[Languages]'
    Add 'Name: "zhName"; MessagesFile: "compiler:Languages\ChineseSimplified.isl"'
    Add ''

    # --- [Types] ---
    Add '[Types]'
    Add 'Name: "standard"; Description: "标准安装（启动托盘 + 配置窗口 + 守护进程）"'
    Add 'Name: "full"; Description: "完整安装（额外包含 DSH 插件）"'
    Add 'Name: "custom"; Description: "自定义"; Flags: iscustom'
    Add ''

    # --- [Components]：按 manifest 顺序，一个组件一条 ---
    Add '[Components]'
    foreach ($c in @($Manifest.components)) {
        $id = [string] $c.id
        $name = [string] $c.name
        # defaultSelected=true -> standard + full；false -> 只在 full 里（默认不勾）
        $types = if ($c.defaultSelected) { 'standard full' } else { 'full' }
        Add ('Name: "' + $id + '"; Description: "' + $name + '"; Types: ' + $types)
    }
    Add ''

    # --- [Tasks] ---
    Add '[Tasks]'
    Add 'Name: "startmenu";   Description: "创建开始菜单快捷方式"; GroupDescription: "附加图标:"'
    Add 'Name: "desktopicon"; Description: "创建桌面快捷方式";   GroupDescription: "附加图标:"; Flags: unchecked'
    Add ''

    # --- [Files] ---
    Add '[Files]'
    foreach ($c in @($Manifest.components)) {
        $id = [string] $c.id
        Add ('Source: "{#PayloadRoot}\' + $id + '\*"; DestDir: "{app}\' + $id + '"; Components: ' + $id + '; Flags: ignoreversion recursesubdirs createallsubdirs')
    }
    Add 'Source: "{#PayloadRoot}\uninstall.exe"; DestDir: "{app}"; Flags: ignoreversion'
    Add '; 内嵌脚本：装到 {tmp} 供 [Run] 执行，装完即删 —— 安装根里不留 scripts\'
    Add 'Source: "..\..\scripts\Install.ps1";  DestDir: "{tmp}"; Flags: ignoreversion deleteafterinstall'
    Add 'Source: "..\..\scripts\_Common.ps1"; DestDir: "{tmp}"; Flags: ignoreversion deleteafterinstall'
    Add 'Source: "..\..\scripts\Migrate.ps1";  DestDir: "{tmp}"; Flags: ignoreversion deleteafterinstall'
    Add '; 配置模板也内嵌一份：它原本只住在 confighost 组件里，而用户可以不勾那个组件 ——'
    Add '; 那时 Install.ps1 就找不到模板，生成不出配置，安装以退出码 1 结束。'
    Add 'Source: "..\..\src\confighost\default-config.ps1"; DestDir: "{tmp}"; Flags: ignoreversion deleteafterinstall'
    Add ''

    # --- [Icons]：只建开始菜单与桌面；安装根里的 .lnk 由 Install.ps1 建 ---
    Add '[Icons]'
    Add 'Name: "{group}\启动托盘";   Filename: "{app}\launcher\DshLauncher.exe";     WorkingDir: "{app}"; Components: launcher;   Tasks: startmenu'
    Add 'Name: "{group}\配置窗口";   Filename: "{app}\confighost\DshConfigHost.exe"; WorkingDir: "{app}"; Components: confighost; Tasks: startmenu'
    Add 'Name: "{group}\守护进程";   Filename: "{app}\daemon\DshLauncherDaemon.exe"; WorkingDir: "{app}"; Components: daemon;     Tasks: startmenu'
    Add 'Name: "{group}\卸载";       Filename: "{app}\uninstall.exe";                WorkingDir: "{app}";                       Tasks: startmenu'
    Add 'Name: "{autodesktop}\DSH Web Launcher"; Filename: "{app}\launcher\DshLauncher.exe"; WorkingDir: "{app}"; Components: launcher; Tasks: desktopicon'
    Add ''

    # --- [Registry]：我们自己的「程序和功能」条目 ---
    Add '[Registry]'
    Add 'Root: HKCU; Subkey: "Software\Microsoft\Windows\CurrentVersion\Uninstall\{{{#AppId}}_is1"; ValueType: string; ValueName: "DisplayName"; ValueData: "{#AppName}"; Flags: uninsdeletekeyifempty'
    Add 'Root: HKCU; Subkey: "Software\Microsoft\Windows\CurrentVersion\Uninstall\{{{#AppId}}_is1"; ValueType: string; ValueName: "DisplayIcon"; ValueData: "{app}\uninstall.exe"; Flags: uninsdeletekeyifempty'
    Add 'Root: HKCU; Subkey: "Software\Microsoft\Windows\CurrentVersion\Uninstall\{{{#AppId}}_is1"; ValueType: string; ValueName: "InstallLocation"; ValueData: "{app}"; Flags: uninsdeletekeyifempty'
    Add 'Root: HKCU; Subkey: "Software\Microsoft\Windows\CurrentVersion\Uninstall\{{{#AppId}}_is1"; ValueType: string; ValueName: "Publisher"; ValueData: "DSH"; Flags: uninsdeletekeyifempty'
    Add 'Root: HKCU; Subkey: "Software\Microsoft\Windows\CurrentVersion\Uninstall\{{{#AppId}}_is1"; ValueType: string; ValueName: "DisplayVersion"; ValueData: "{#AppVersion}"; Flags: uninsdeletekeyifempty'
    Add 'Root: HKCU; Subkey: "Software\Microsoft\Windows\CurrentVersion\Uninstall\{{{#AppId}}_is1"; ValueType: string; ValueName: "UninstallString"; ValueData: """{app}\uninstall.exe"""; Flags: uninsdeletekeyifempty'
    Add 'Root: HKCU; Subkey: "Software\Microsoft\Windows\CurrentVersion\Uninstall\{{{#AppId}}_is1"; ValueType: dword;  ValueName: "NoModify"; ValueData: "1"; Flags: uninsdeletekeyifempty'
    Add 'Root: HKCU; Subkey: "Software\Microsoft\Windows\CurrentVersion\Uninstall\{{{#AppId}}_is1"; ValueType: dword;  ValueName: "NoRepair"; ValueData: "1"; Flags: uninsdeletekeyifempty'
    Add ''

    # --- [Run] ---
    # 注意：这里**不用** [Run]，改用 [Code] 的 CurStepChanged 里 Exec()，
    # 因为 Inno 的 [Run] 忽略被调程序的退出码 —— 初始化失败会被静默吞掉。
    # 见 code.iss 末尾的 RunInitialization。
    Add '; 初始化由 [Code] 的 RunInitialization 执行（[Run] 拿不到退出码，会静默吞掉失败）'
    Add ''

    # --- [CustomMessages]（手写片段）---
    $msgPath = Join-Path $PSScriptRoot 'installer\messages.iss'
    if (-not (Test-Path -LiteralPath $msgPath -PathType Leaf)) { Fail ('找不到手写片段: ' + $msgPath) }
    Add '[CustomMessages]'
    Add ([System.IO.File]::ReadAllText($msgPath, [System.Text.Encoding]::UTF8).TrimEnd())
    Add ''

    # --- [Code]（手写片段）---
    $codePath = Join-Path $PSScriptRoot 'installer\code.iss'
    if (-not (Test-Path -LiteralPath $codePath -PathType Leaf)) { Fail ('找不到手写片段: ' + $codePath) }
    Add '[Code]'
    Add ([System.IO.File]::ReadAllText($codePath, [System.Text.Encoding]::UTF8).TrimEnd())
    Add ''

    # 写 UTF-8 带 BOM + CRLF（Inno 的编译器接受 BOM；中文注释必须有 BOM 才不会乱码）
    $text = $sb.ToString()
    $dir = Split-Path -Parent $OutFile
    if ($dir -and -not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }
    [System.IO.File]::WriteAllText($OutFile, $text, (New-Object System.Text.UTF8Encoding($true)))
    return $OutFile
}

# 从一组候选根目录里找条目并复制到 $DestDir。目录条目（以 / 结尾）按递归复制处理。
# 返回 @{ Copied = <bool>; Count = <int> }；目录为空视为「没有」（submodule 未初始化）。
function Copy-ComponentItem {
    param(
        [string]   $Entry,
        [string[]] $Roots,
        [string]   $DestDir
    )
    $isDir = $Entry.EndsWith('/')
    $rel = $Entry.TrimEnd('/').Replace('/', '\')
    $dest = Join-Path $DestDir $rel

    foreach ($root in $Roots) {
        $src = Join-Path $root $rel
        if ($isDir) {
            if (Test-Path -LiteralPath $src -PathType Container) {
                $files = @(Get-ChildItem -LiteralPath $src -Recurse -File -Force -ErrorAction SilentlyContinue)
                if ($files.Count -eq 0) { continue }
                New-Item -ItemType Directory -Force -Path (Split-Path -Parent $dest) | Out-Null
                Copy-Item -LiteralPath $src -Destination $dest -Recurse -Force
                return @{ Copied = $true; Count = $files.Count }
            }
        } else {
            if (Test-Path -LiteralPath $src -PathType Leaf) {
                New-Item -ItemType Directory -Force -Path $DestDir | Out-Null
                Copy-Item -LiteralPath $src -Destination $dest -Force
                return @{ Copied = $true; Count = 1 }
            }
        }
    }
    return @{ Copied = $false; Count = 0 }
}

# ---------------------------------------------------------------------------
# 1. 读组件清单（唯一真相）
# ---------------------------------------------------------------------------
if (-not (Test-Path -LiteralPath $ManifestPath -PathType Leaf)) {
    Fail ('找不到组件清单: ' + $ManifestPath)
}
$manifestText = [System.IO.File]::ReadAllText($ManifestPath, [System.Text.Encoding]::UTF8)
try {
    $manifest = $manifestText | ConvertFrom-Json
} catch {
    Fail ('组件清单不是合法 JSON: ' + $_.Exception.Message)
}
if (-not $manifest.components) { Fail '组件清单缺少 components 数组' }
$components = @($manifest.components)
Write-Ok ('组件清单: ' + $ManifestPath + '（' + $components.Count + ' 个组件）')

# 版本/产品元数据的唯一真相（与组件清单分开）。
if (-not (Test-Path -LiteralPath $VersionPath -PathType Leaf)) {
    Fail ('找不到版本文件: ' + $VersionPath)
}
$versionText = [System.IO.File]::ReadAllText($VersionPath, [System.Text.Encoding]::UTF8)
try {
    $verMeta = $versionText | ConvertFrom-Json
} catch {
    Fail ('版本文件不是合法 JSON: ' + $_.Exception.Message)
}
if (-not $verMeta.version) { Fail ('版本文件缺少 version 字段: ' + $VersionPath) }
if (-not $verMeta.appId)   { Fail ('版本文件缺少 appId 字段: ' + $VersionPath) }
Write-Ok ('版本文件: ' + $VersionPath + '（' + $verMeta.version + '）')

# ---------------------------------------------------------------------------
# 2. 版本号：-Version 优先，否则取清单
# ---------------------------------------------------------------------------
$ver = if ($Version) { $Version.Trim() } else { [string]$verMeta.version }
if (-not $ver) { Fail '无法确定版本号：version.json 没有 version 字段，也没传 -Version' }
if ($ver -notmatch '^\d+(\.\d+){0,3}$') { Fail ('版本号格式非法（只允许数字和点）: ' + $ver) }
# 托盘的 csc 版本资源要 4 段：不足补 .0
$verParts = @($ver.Split('.'))
while ($verParts.Count -lt 4) { $verParts += '0' }
$fourPart = ($verParts[0..3] -join '.')
Write-Ok ('版本号: ' + $ver + '（托盘用 4 段: ' + $fourPart + '）')

# ---------------------------------------------------------------------------
# 2b. -EmitIssOnly / -CheckIss：只碰 .iss，不组装发行树、不调用 iscc
# ---------------------------------------------------------------------------
$issPath = Join-Path $PSScriptRoot 'installer\DshLauncher.iss'

if ($EmitIssOnly) {
    Write-Step '只生成 .iss'
    $written = New-InnoScript -Manifest $manifest -OutFile $issPath
    Write-Ok ('已生成: ' + $written)
    exit 0
}

if ($CheckIss) {
    Write-Step '校验 .iss 与仓库里的一致'
    if (-not (Test-Path -LiteralPath $issPath -PathType Leaf)) {
        Fail ('仓库里没有 .iss 可比较: ' + $issPath + '（先跑 -EmitIssOnly 生成并提交）')
    }
    $tmpIss = Join-Path ([System.IO.Path]::GetTempPath()) ('dsh-iss-check-' + [guid]::NewGuid().ToString('N') + '.iss')
    try {
        [void](New-InnoScript -Manifest $manifest -OutFile $tmpIss)

        # 比较前把两侧换行统一成 CRLF，避免行尾差异造成假红。
        function Read-Normalized([string] $p) {
            $t = [System.IO.File]::ReadAllText($p, [System.Text.Encoding]::UTF8)
            return ($t -replace "`r`n", "`n") -replace "`n", "`r`n"
        }
        $gen = Read-Normalized $tmpIss
        $cur = Read-Normalized $issPath

        if ($gen -ceq $cur) {
            Write-Ok 'ISS OK'
            exit 0
        }

        $gl = $gen -split "`r`n"
        $cl = $cur -split "`r`n"
        $max = [Math]::Max($gl.Count, $cl.Count)
        for ($i = 0; $i -lt $max; $i++) {
            $g = if ($i -lt $gl.Count) { $gl[$i] } else { '<无此行>' }
            $c = if ($i -lt $cl.Count) { $cl[$i] } else { '<无此行>' }
            if ($g -cne $c) {
                Write-Host ''
                Write-Host ('第一处差异在第 {0} 行：' -f ($i + 1)) -ForegroundColor Red
                Write-Host ('  生成: ' + $g) -ForegroundColor Yellow
                Write-Host ('  仓库: ' + $c) -ForegroundColor Yellow
                Write-Host ''
                Write-Host '生成的 .iss 与提交的不一致 —— 跑 -EmitIssOnly 重新生成并提交。' -ForegroundColor Red
                exit 1
            }
        }
        Write-Host '生成的 .iss 与提交的不一致（行数相同但内容不同）' -ForegroundColor Red
        exit 1
    }
    finally {
        if (Test-Path -LiteralPath $tmpIss) { Remove-Item -LiteralPath $tmpIss -Force -ErrorAction SilentlyContinue }
    }
}

# ---------------------------------------------------------------------------
# 3. 目标目录：解析 + 安全闸 + 清空
# ---------------------------------------------------------------------------
$outArg = if ($Out) { $Out } else { 'dist\release' }
$OutDir = (Resolve-RepoRelative $outArg).TrimEnd('\')
$metaDir = Join-Path (Split-Path -Parent $OutDir) 'release-meta'

# 安全闸：拒绝把仓库根、仓库的祖先、或仓库里的源码目录当发行树（下面会整个删掉）。
if ($OutDir -ieq $RepoRoot) { Fail '发行树不能是仓库根' }
if ($RepoRoot.StartsWith($OutDir + '\', [System.StringComparison]::OrdinalIgnoreCase)) {
    Fail ('发行树不能是仓库的祖先目录: ' + $OutDir)
}
foreach ($protected in @('src', 'scripts', 'build', 'docs', 'assets', 'plugins', 'tools', '.git')) {
    if ($OutDir -ieq (Join-Path $RepoRoot $protected)) {
        Fail ('发行树不能是仓库里的源码目录: ' + $OutDir)
    }
}
if ($metaDir -ieq $OutDir) { Fail 'release-meta 目录不能与发行树相同' }

Write-Step ('清理目标目录 ' + $OutDir)
if (Test-Path -LiteralPath $OutDir) {
    # 旧发行树里有 data\ 之类残留时，不清掉就会违反 R1。
    Remove-Item -LiteralPath $OutDir -Recurse -Force
}
New-Item -ItemType Directory -Force -Path $OutDir | Out-Null
New-Item -ItemType Directory -Force -Path $metaDir | Out-Null

# ---------------------------------------------------------------------------
# 4. 按清单组装各组件（来源 = dev 树）
# ---------------------------------------------------------------------------
$devTree = Join-Path $RepoRoot 'dist\dev-install'
$sourceRoots = @{
    launcher   = @((Join-Path $devTree 'launcher'), (Join-Path $RepoRoot 'src\launcher'))
    confighost = @((Join-Path $devTree 'confighost'))
    daemon     = @((Join-Path $devTree 'daemon'))
    plugins    = @((Join-Path $RepoRoot 'plugins'))
}

$assembled = New-Object System.Collections.ArrayList
foreach ($comp in $components) {
    $id = [string]$comp.id
    if (-not $id) { Fail '组件清单里有组件缺少 id' }

    if ($id -eq 'plugins' -and $SkipPlugins) {
        Write-Skip 'plugins: 已按 -SkipPlugins 跳过'
        continue
    }
    if (-not $sourceRoots.ContainsKey($id)) {
        Write-Skip ('未知组件，跳过: ' + $id)
        continue
    }

    Write-Step ('组装组件 ' + $id + '（' + $comp.name + '）')
    $destDir = Join-Path $OutDir $id
    $copiedCount = 0
    $missing = New-Object System.Collections.ArrayList
    foreach ($entry in @($comp.runtime)) {
        $roots = $sourceRoots[$id]
        if ($id -eq 'launcher' -and ($InstallTimeShortcuts -contains [string]$entry)) {
            # 这两个 .lnk 是 Install.ps1 在安装期生成的，**不是**发行物：
            # 它们内部是绝对路径（Windows 快捷方式格式强制），而且指向生成它的那棵树。
            # 开发机跑过一次 Install/E2E 之后，dev 树的 launcher\ 里就会存在这两份
            # 指向本机 dist\dev-install 的 .lnk；若按「先 dev 树后源码树」的普通顺序
            # 复制，发行树会带上指向开发者机器的快捷方式（装到用户机器上就是死链）。
            # 所以这两项**只从源码树找**（那里永远没有 → 走下面的 InstallTimeShortcuts
            # 分支记 WARN 跳过），绝不从 dev 树取。
            $roots = @(Join-Path $RepoRoot 'src\launcher')
        }
        $r = Copy-ComponentItem -Entry ([string]$entry) -Roots $roots -DestDir $destDir
        if ($r.Copied) { $copiedCount += $r.Count } else { [void]$missing.Add([string]$entry) }
    }

    $skippedEntries = New-Object System.Collections.ArrayList
    foreach ($m in $missing) {
        if ($id -eq 'launcher' -and ($InstallTimeShortcuts -contains $m)) {
            Write-Skip ('launcher\' + $m + ': 安装时生成，源码树里没有，本次组装跳过（非错误）')
            [void]$skippedEntries.Add($m)
        } elseif ($id -eq 'plugins') {
            Write-Skip ('plugins\' + $m + ': 不存在或为空（submodule 未初始化），跳过')
            [void]$skippedEntries.Add($m)
        } else {
            Fail ('缺少运行物 ' + $id + '\' + $m + ' —— 请先跑 src\' + $id + '\build.cmd')
        }
    }

    if ($copiedCount -gt 0) {
        Write-Ok ($id + ': 复制 ' + $copiedCount + ' 个文件到 ' + $destDir)
        [void]$assembled.Add($id)
    } else {
        Write-Skip ($id + ': 没有可复制的运行物')
    }
}

# ---------------------------------------------------------------------------
# 5. 空 log\ 目录（运行期日志落在安装根的 log\）
# ---------------------------------------------------------------------------
New-Item -ItemType Directory -Force -Path (Join-Path $OutDir 'log') | Out-Null
Write-Ok 'log\: 已创建空目录'

# ---------------------------------------------------------------------------
# 6. uninstall.exe：src\uninstaller 存在就发布，否则写占位标记
#    真实卸载实现由 B3 的 A4 提供；本任务只保证发行树结构完整（B3 的 .iss 需要它）。
# ---------------------------------------------------------------------------
$uninstSrc = Join-Path $RepoRoot 'src\uninstaller'
if (Test-Path -LiteralPath $uninstSrc -PathType Container) {
    Write-Step '发布 uninstall.exe'
    $proj = @(Get-ChildItem -LiteralPath $uninstSrc -Filter '*.csproj' -File -ErrorAction SilentlyContinue) | Select-Object -First 1
    if (-not $proj) { Fail ('src\uninstaller 存在但没有 .csproj: ' + $uninstSrc) }
    $stage = Join-Path $OutDir '_uninst'
    & dotnet publish $proj.FullName -c Release -r win-x64 --self-contained true /p:PublishSingleFile=true -o $stage
    if ($LASTEXITCODE -ne 0) { Fail 'uninstaller 发布失败（dotnet publish 非 0 退出）' }
    $built = Join-Path $stage 'uninstall.exe'
    if (-not (Test-Path -LiteralPath $built -PathType Leaf)) { Fail ('发布产物缺失: ' + $built) }
    Copy-Item -LiteralPath $built -Destination (Join-Path $OutDir 'uninstall.exe') -Force
    Remove-Item -LiteralPath $stage -Recurse -Force -ErrorAction SilentlyContinue
    Write-Ok 'uninstall.exe: 已发布'
} else {
    Write-Skip '未找到 src\uninstaller：uninstall.exe 以 uninstall.exe.placeholder 占位（B3/A4 会替换）'
    $placeholder = Join-Path $OutDir 'uninstall.exe.placeholder'
    Set-Content -LiteralPath $placeholder -Value 'B3/A4 builds the real uninstall.exe' -Encoding ASCII
    Write-Ok ('占位标记: ' + $placeholder)
}

# ---------------------------------------------------------------------------
# 7. 版本注入（不碰源码树）
# ---------------------------------------------------------------------------
Write-Step '注入版本号'

# 7a. daemon：把源码脚本原样复制到发行树。
#     版本**不再做字符串替换** —— 版本现在由 exe 自身的 PE 资源提供
#     （src\daemon\build.cmd 用 PS2EXE -version 在构建时写入，源头是
#     build\version.json），脚本运行时用 FileVersionInfo 读回来。
#     所以这里既不需要、也不应该改写任何一行。
$srcDaemonPs1 = Join-Path $RepoRoot 'src\daemon\DshLauncherDaemon.ps1'
if (-not (Test-Path -LiteralPath $srcDaemonPs1 -PathType Leaf)) {
    Fail ('找不到 daemon 脚本: ' + $srcDaemonPs1)
}
$daemonText = [System.IO.File]::ReadAllText($srcDaemonPs1, [System.Text.Encoding]::UTF8)
if ($daemonText -notmatch 'GetVersionInfo') {
    Fail ('src\daemon\DshLauncherDaemon.ps1 必须从 exe 自身读版本（找不到 GetVersionInfo）')
}
$destDaemonDir = Join-Path $OutDir 'daemon'
if (-not (Test-Path -LiteralPath $destDaemonDir -PathType Container)) {
    New-Item -ItemType Directory -Force -Path $destDaemonDir | Out-Null
}
$destDaemonPs1 = Join-Path $destDaemonDir 'DshLauncherDaemon.ps1'
# .ps1 必须 UTF-8 带 BOM（PowerShell 5.1 读中文必须有 BOM）；行尾沿用源码的 CRLF。
[System.IO.File]::WriteAllText($destDaemonPs1, $daemonText, (New-Object System.Text.UTF8Encoding($true)))
Write-Ok ('daemon 脚本副本: ' + $destDaemonPs1 + '（版本由 exe 自身提供）')

# 7b. 托盘：把 src\launcher\build.cmd 复制到 release-meta，并记下本次构建用的版本。
#
#     版本号**不再替换进脚本**：build.cmd 自己会从 build\version.json 读，
#     替换会把它那几行读 JSON 的代码弄坏。release-meta 里这份副本的用途是
#     「事后能看出这次发布是用哪个版本构建的」，所以版本写进文件头注释即可。
$srcTrayCmd = Join-Path $RepoRoot 'src\launcher\build.cmd'
if (-not (Test-Path -LiteralPath $srcTrayCmd -PathType Leaf)) {
    Fail ('找不到托盘构建脚本: ' + $srcTrayCmd)
}
$trayText = [System.IO.File]::ReadAllText($srcTrayCmd, [System.Text.Encoding]::UTF8)
if ($trayText -notmatch 'version\.json') {
    Fail 'src\launcher\build.cmd 必须从 build\version.json 读版本（找不到 version.json 引用）'
}
$trayHeader = 'rem Generated by build\Build-Release.ps1 -- built as version ' + $fourPart +
              ' from build\version.json.' + "`r`n" +
              'rem This is a record of the build, not the build script: run src\launcher\build.cmd to rebuild.' + "`r`n"
$trayOut = Join-Path $metaDir 'tray-build.cmd'
# .cmd 必须纯 ASCII、CRLF；UTF8Encoding($false) 不写 BOM。
[System.IO.File]::WriteAllText($trayOut, ($trayHeader + $trayText), (New-Object System.Text.UTF8Encoding($false)))
$trayBytes = [System.IO.File]::ReadAllBytes($trayOut)
foreach ($b in $trayBytes) {
    if ($b -gt 127) { Fail ('release-meta\tray-build.cmd 必须纯 ASCII（发现字节 ' + $b + '）') }
}
Write-Ok ('托盘构建副本: ' + $trayOut + '（构建版本 ' + $fourPart + '）')

# 7c. version.txt：给 B3 的 .iss 生成器读，内容就是清单版本（3 段）。
$versionTxt = Join-Path $metaDir 'version.txt'
[System.IO.File]::WriteAllText($versionTxt, ($ver + "`r`n"), (New-Object System.Text.UTF8Encoding($false)))
Write-Ok ('版本文件: ' + $versionTxt + ' -> ' + $ver)

# ---------------------------------------------------------------------------
# 8. 强制 Medium 完整性标签（interfaces.md §0.7）
#    低完整性的 exe 会静默注册不上托盘图标；复制可能丢掉标签，这里补一次。
# ---------------------------------------------------------------------------
$exes = @(Get-ChildItem -LiteralPath $OutDir -Recurse -File -Filter '*.exe' -ErrorAction SilentlyContinue)
foreach ($exe in $exes) {
    & icacls $exe.FullName /setintegritylevel Medium 2>&1 | Out-Null
}

# ---------------------------------------------------------------------------
# 9. 收尾校验：R1 硬约束 —— 发行树不得含 data\ / scripts\ / autostart\
# ---------------------------------------------------------------------------
foreach ($forbidden in @('data', 'scripts', 'autostart')) {
    $p = Join-Path $OutDir $forbidden
    if (Test-Path -LiteralPath $p) {
        Fail ('发行树不得含 ' + $forbidden + '\ 目录（interfaces.md §1 R1）: ' + $p)
    }
}

# ---------------------------------------------------------------------------
# 9b. plugins\ 目录必须存在且有内容
#     [Files] 里有一条 plugins\* 通配；submodule 未初始化时那个目录是空的，
#     iscc 会因为匹配不到任何文件而编译失败。
#
#     但 -SkipPlugins 时**不该有** plugins\（那是"这次构建不含插件"的语义），
#     所以那时也不该让 .iss 引用它 —— 由下面 9c 传给 New-InnoScript 的
#     $issManifest 去掉 plugins 组件来处理。
# ---------------------------------------------------------------------------
$pluginsOut = Join-Path $OutDir 'plugins'
if (-not $SkipPlugins) {
    if (-not (Test-Path -LiteralPath $pluginsOut -PathType Container) -or
        @(Get-ChildItem -LiteralPath $pluginsOut -Recurse -File -Force -ErrorAction SilentlyContinue).Count -eq 0) {
        New-Item -ItemType Directory -Force -Path $pluginsOut | Out-Null
        $note = '插件未随本次构建分发（git submodule 未初始化）。' + "`r`n" +
                '要包含插件，请在源码树里执行 git submodule update --init --recursive 后重新构建。' + "`r`n"
        [System.IO.File]::WriteAllText((Join-Path $pluginsOut 'README.txt'), $note, (New-Object System.Text.UTF8Encoding($false)))
        Write-Skip 'plugins: submodule 未初始化，已放 README.txt 占位（否则 iscc 的 plugins\* 匹配不到文件）'
    }
}

# ---------------------------------------------------------------------------
# 9c. 生成 .iss 并调用 iscc 编译 Install.exe
# ---------------------------------------------------------------------------
Write-Step '生成 Inno 脚本'
# -SkipPlugins 时从清单里去掉 plugins 组件，让 .iss 也不引用它。
$issManifest = $manifest
if ($SkipPlugins) {
    $kept = @($manifest.components | Where-Object { [string]$_.id -ne 'plugins' })
    $issManifest = [PSCustomObject]@{
        version    = $verMeta.version
        appId      = $verMeta.appId
        components = $kept
    }
}
[void](New-InnoScript -Manifest $issManifest -OutFile $issPath)
Write-Ok ('已生成: ' + $issPath)

$iscc = Join-Path $RepoRoot 'tools\innosetup\ISCC.exe'
if (-not (Test-Path -LiteralPath $iscc -PathType Leaf)) {
    Fail ('找不到 iscc: ' + $iscc + '（跑 build\Install-InnoSetup.ps1 或看 Check-Toolchain.ps1）')
}

Write-Step '编译 Install.exe'
& $iscc $issPath
if ($LASTEXITCODE -ne 0) {
    Fail ('iscc 编译失败（退出码 ' + $LASTEXITCODE + '）')
}
$installer = Join-Path $RepoRoot 'dist\installer\Install.exe'
if (-not (Test-Path -LiteralPath $installer -PathType Leaf)) {
    Fail ('iscc 报告成功但没产出 ' + $installer)
}
Write-Ok ('安装包: ' + $installer + '  (' + [math]::Round((Get-Item -LiteralPath $installer).Length / 1MB, 1) + ' MB)')

# ---------------------------------------------------------------------------
# 10. 结果
# ---------------------------------------------------------------------------
Write-Step '发行树'
Get-ChildItem -LiteralPath $OutDir -Force | Sort-Object Name | ForEach-Object {
    $suffix = ''
    if ($_.PSIsContainer) {
        $suffix = '  (' + @(Get-ChildItem -LiteralPath $_.FullName -Recurse -File -Force -ErrorAction SilentlyContinue).Count + ' files)'
    }
    Write-Host ('       ' + $_.Name + $suffix)
}
Write-Host ''
Write-Host ('发行树:        ' + $OutDir)
Write-Host ('release-meta:  ' + $metaDir)
Write-Host ('版本:          ' + $ver)
Write-Host ('已组装组件:    ' + (@($assembled) -join ', '))
exit 0
