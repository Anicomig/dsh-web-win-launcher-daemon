#requires -Version 5.1
<#
.SYNOPSIS
    把 dist\dev-install 的构建产物组装成发行树（交付态）。

.DESCRIPTION
    dev 树（dist\dev-install）是构建中间态，发行树（默认 dist\release）是交付态。
    本脚本只做「组装 + 版本注入」，**不重新编译任何组件**：

      - 运行物清单来自 build\components.json（唯一真相，见 interfaces.md §1.4）
      - 运行物来源 = dist\dev-install\<component>\；launcher 的 .vbs/.lnk 从 src\launcher\ 取
      - 版本号来源 = components.json 的 version，可用 -Version 覆盖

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
    版本号，默认取 build\components.json 的 version。

.PARAMETER SkipPlugins
    跳过 plugins 组件。submodule 未初始化（目录空）时也会自动跳过并 WARN。
#>
[CmdletBinding()]
param(
    [string] $Out = '',
    [string] $Version = '',
    [switch] $SkipPlugins
)

$ErrorActionPreference = 'Stop'

# $PSScriptRoot 是本文件所在的 build\ 目录，上一级是仓库根。
if (-not $PSScriptRoot) { Write-Host 'ERROR: 无法定位脚本目录（PSScriptRoot 为空）' -ForegroundColor Red; exit 1 }
$RepoRoot = (Split-Path -Parent $PSScriptRoot).TrimEnd('\')
$ManifestPath = Join-Path $PSScriptRoot 'components.json'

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

# ---------------------------------------------------------------------------
# 2. 版本号：-Version 优先，否则取清单
# ---------------------------------------------------------------------------
$ver = if ($Version) { $Version.Trim() } else { [string]$manifest.version }
if (-not $ver) { Fail '无法确定版本号：清单没有 version 字段，也没传 -Version' }
if ($ver -notmatch '^\d+(\.\d+){0,3}$') { Fail ('版本号格式非法（只允许数字和点）: ' + $ver) }
# 托盘的 csc 版本资源要 4 段：不足补 .0
$verParts = @($ver.Split('.'))
while ($verParts.Count -lt 4) { $verParts += '0' }
$fourPart = ($verParts[0..3] -join '.')
Write-Ok ('版本号: ' + $ver + '（托盘用 4 段: ' + $fourPart + '）')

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

# 7a. daemon：把源码脚本里的 $script:DAEMON_VERSION 改成清单版本，写到**发行树的副本**。
#     ps2exe 编译的 exe 无法事后改字符串，所以这里只保证发行树里的脚本副本一致；
#     若源码版本与清单版本不同，说明 dev 树的 exe 是旧版本编译的，明确 WARN 出来。
$srcDaemonPs1 = Join-Path $RepoRoot 'src\daemon\DshLauncherDaemon.ps1'
if (-not (Test-Path -LiteralPath $srcDaemonPs1 -PathType Leaf)) {
    Fail ('找不到 daemon 脚本: ' + $srcDaemonPs1)
}
$daemonText = [System.IO.File]::ReadAllText($srcDaemonPs1, [System.Text.Encoding]::UTF8)
$verPattern = '(?m)^\$script:DAEMON_VERSION\s*=\s*''([^'']*)'''
$verMatch = [regex]::Match($daemonText, $verPattern)
if (-not $verMatch.Success) {
    Fail ('src\daemon\DshLauncherDaemon.ps1 里找不到 $script:DAEMON_VERSION 赋值')
}
$sourceDaemonVersion = $verMatch.Groups[1].Value
# 替换串里 $$ 是 .NET 的转义写法，代表一个字面 $
$verReplacement = '$$script:DAEMON_VERSION = ' + [char]39 + $ver + [char]39
$daemonInjected = [regex]::Replace($daemonText, $verPattern, $verReplacement)
$expectedLine = '$script:DAEMON_VERSION = ' + [char]39 + $ver + [char]39
if (-not $daemonInjected.Contains($expectedLine)) {
    Fail '版本注入失败：替换后的 daemon 脚本里没有预期的版本赋值'
}
$destDaemonDir = Join-Path $OutDir 'daemon'
if (-not (Test-Path -LiteralPath $destDaemonDir -PathType Container)) {
    New-Item -ItemType Directory -Force -Path $destDaemonDir | Out-Null
}
$destDaemonPs1 = Join-Path $destDaemonDir 'DshLauncherDaemon.ps1'
# .ps1 必须 UTF-8 带 BOM（PowerShell 5.1 读中文必须有 BOM）；行尾沿用源码的 CRLF。
[System.IO.File]::WriteAllText($destDaemonPs1, $daemonInjected, (New-Object System.Text.UTF8Encoding($true)))
Write-Ok ('daemon 脚本副本: ' + $destDaemonPs1 + ' -> ' + $ver)
if ($sourceDaemonVersion -ne $ver) {
    Write-Skip ('daemon exe 内嵌的是源码版本 ' + $sourceDaemonVersion + '，与清单版本 ' + $ver + ' 不同；' +
                '本脚本不重编译，要更新 exe 请重跑 src\daemon\build.cmd')
}

# 7b. 托盘：复制 src\launcher\build.cmd 到 release-meta，替换其中的 set VERSION=（4 段）。
$srcTrayCmd = Join-Path $RepoRoot 'src\launcher\build.cmd'
if (-not (Test-Path -LiteralPath $srcTrayCmd -PathType Leaf)) {
    Fail ('找不到托盘构建脚本: ' + $srcTrayCmd)
}
$trayText = [System.IO.File]::ReadAllText($srcTrayCmd, [System.Text.Encoding]::UTF8)
$trayPattern = '(?m)^set VERSION=.*$'
if ([regex]::Matches($trayText, $trayPattern).Count -ne 1) {
    Fail 'src\launcher\build.cmd 里应当恰好有一行 set VERSION='
}
$trayInjected = [regex]::Replace($trayText, $trayPattern, ('set VERSION=' + $fourPart))
$trayHeader = 'rem Generated by build\Build-Release.ps1 -- version injected from build\components.json.' + "`r`n" +
              'rem To rebuild the tray with this version, run src\launcher\build.cmd after syncing its set VERSION line.' + "`r`n"
$trayOut = Join-Path $metaDir 'tray-build.cmd'
# .cmd 必须纯 ASCII、CRLF；UTF8Encoding($false) 不写 BOM。
[System.IO.File]::WriteAllText($trayOut, ($trayHeader + $trayInjected), (New-Object System.Text.UTF8Encoding($false)))
$trayBytes = [System.IO.File]::ReadAllBytes($trayOut)
foreach ($b in $trayBytes) {
    if ($b -gt 127) { Fail ('release-meta\tray-build.cmd 必须纯 ASCII（发现字节 ' + $b + '）') }
}
Write-Ok ('托盘构建副本: ' + $trayOut + ' -> VERSION=' + $fourPart)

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
