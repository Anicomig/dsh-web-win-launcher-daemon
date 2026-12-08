#requires -Version 5.1
<#
.SYNOPSIS
    改版本号，一条命令。

.DESCRIPTION
    版本号的唯一真相是 build\version.json。本脚本改那一个文件，
    然后（可选）依次跑四条构建链，把新版本封进所有产物。

    为什么要这个脚本：改版本号涉及 3 个 exe + 1 个安装包。漏掉任何一个，
    就会出现「安装包说 0.5.0，托盘文件属性说 0.4.0」这种自相矛盾。
    脚本把「必须重编译什么」固化下来，而不是靠记忆。

    **已构建的 exe 不会因为改 JSON 而变版本** —— 版本是构建时封进 PE 资源的。
    所以改完 JSON 必须重编译，这正是 -Build 做的事。

.PARAMETER Version
    新版本号。SemVer 风格的数字与点，1~4 段。例：0.5.0 / 1.0.0 / 0.5.0.1

.PARAMETER Build
    改完后立刻跑四条构建链。不加则只改 JSON 并打印需要跑什么。

.PARAMETER Force
    允许设成与当前相同的版本（默认会拒绝，因为那通常是笔误）。

.EXAMPLE
    powershell -NoProfile -ExecutionPolicy Bypass -File build\Bump-Version.ps1 -Version 0.5.0

    只改 build\version.json，打印后续要跑的命令。

.EXAMPLE
    powershell -NoProfile -ExecutionPolicy Bypass -File build\Bump-Version.ps1 -Version 0.5.0 -Build

    改 JSON 并立刻重编译三个 exe + 打安装包。
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true, Position = 0)]
    [string] $Version,

    [switch] $Build,

    [switch] $Force
)

$ErrorActionPreference = 'Stop'

if (-not $PSScriptRoot) {
    Write-Host 'ERROR: 无法定位脚本目录（PSScriptRoot 为空）' -ForegroundColor Red
    exit 1
}

$RepoRoot    = (Split-Path -Parent $PSScriptRoot).TrimEnd('\')
$VersionPath = Join-Path $PSScriptRoot 'version.json'

function Fail {
    param([string] $Message)
    Write-Host ('ERROR: ' + $Message) -ForegroundColor Red
    exit 1
}

# ---- 校验入参 ----
$newVer = $Version.Trim()
if ($newVer -notmatch '^\d+(\.\d+){0,3}$') {
    Fail ('版本号格式非法（只允许数字和点，1~4 段）: ' + $newVer)
}

if (-not (Test-Path -LiteralPath $VersionPath -PathType Leaf)) {
    Fail ('找不到版本文件: ' + $VersionPath)
}

$text = [System.IO.File]::ReadAllText($VersionPath, [System.Text.Encoding]::UTF8)
try {
    $meta = $text | ConvertFrom-Json
} catch {
    Fail ('版本文件不是合法 JSON: ' + $_.Exception.Message)
}

$oldVer = [string] $meta.version
if (-not $Force -and $oldVer -eq $newVer) {
    Fail ('版本号已经是 ' + $newVer + '。确实要重写请加 -Force')
}

# ---- 写回 ----
# 只替换 version 那一行的值，其余字段与排版原样保留：
# ConvertFrom-Json | ConvertTo-Json 会把整个文件重排，制造无意义的 diff。
$pattern = '("version"\s*:\s*")[^"]*(")'
if (-not [regex]::IsMatch($text, $pattern)) {
    Fail 'version.json 里找不到 version 字段（格式与预期不符）'
}
$updated = [regex]::Replace($text, $pattern, ('${1}' + $newVer + '${2}'), 1)

$bytes = [System.IO.File]::ReadAllBytes($VersionPath)
$hadBom = ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF)
[System.IO.File]::WriteAllText($VersionPath, $updated, (New-Object System.Text.UTF8Encoding($hadBom)))

# 回读确认：写坏了要立刻发现，而不是等到构建失败。
$check = ([System.IO.File]::ReadAllText($VersionPath, [System.Text.Encoding]::UTF8) | ConvertFrom-Json).version
if ([string]$check -ne $newVer) {
    Fail ('写回后回读不一致：期望 ' + $newVer + '，实际 ' + $check)
}

Write-Host ''
Write-Host ('版本号: ' + $oldVer + ' -> ' + $newVer) -ForegroundColor Green
Write-Host ('        ' + $VersionPath) -ForegroundColor DarkGray

# ---- 文档里那句「当前版本」也要跟上 ----
# 这两行是人读的入口，漏掉就会在 README 里看到旧版本号。
# 只改「当前版本」那一行，其余正文不动。
$docUpdates = @(
    @{ Path = (Join-Path $RepoRoot 'AGENTS.md');
       Pattern = '(\*\*当前版本\*\*：)[0-9.]+(（唯一来源是)';
       Replacement = '${1}' + $newVer + '${2}' }
    @{ Path = (Join-Path $RepoRoot 'README.md');
       Pattern = '(当前版本：\*\*v)[0-9.]+(\*\*，唯一来源是)';
       Replacement = '${1}' + $newVer + '${2}' }
)

foreach ($d in $docUpdates) {
    if (-not (Test-Path -LiteralPath $d.Path -PathType Leaf)) { continue }
    $docBytes = [System.IO.File]::ReadAllBytes($d.Path)
    $docBom = ($docBytes.Length -ge 3 -and $docBytes[0] -eq 0xEF -and $docBytes[1] -eq 0xBB -and $docBytes[2] -eq 0xBF)
    $docText = [System.IO.File]::ReadAllText($d.Path, [System.Text.Encoding]::UTF8)
    if (-not [regex]::IsMatch($docText, $d.Pattern)) {
        Write-Host ('    跳过（找不到「当前版本」行）: ' + (Split-Path $d.Path -Leaf)) -ForegroundColor DarkGray
        continue
    }
    $updated = [regex]::Replace($docText, $d.Pattern, $d.Replacement)
    [System.IO.File]::WriteAllText($d.Path, $updated, (New-Object System.Text.UTF8Encoding($docBom)))
    Write-Host ('    更新文档: ' + (Split-Path $d.Path -Leaf)) -ForegroundColor DarkGray
}

# ---- 后续动作 ----
$steps = @(
    @{ Name = '托盘 exe';       Cmd = 'cmd /c src\launcher\build.cmd' }
    @{ Name = '守护进程 exe';   Cmd = 'cmd /c src\daemon\build.cmd' }
    @{ Name = '配置窗口 exe';   Cmd = 'cmd /c src\confighost\build.cmd' }
    @{ Name = '发行树 + 安装包'; Cmd = 'powershell -NoProfile -ExecutionPolicy Bypass -File build\Build-Release.ps1' }
)

if (-not $Build) {
    Write-Host ''
    Write-Host '版本是构建时封进 PE 资源的，所以已构建的 exe 不会自己变。' -ForegroundColor Yellow
    Write-Host '要让新版本生效，按顺序跑：' -ForegroundColor Yellow
    Write-Host ''
    foreach ($s in $steps) {
        Write-Host ('  ' + $s.Cmd)
    }
    Write-Host ''
    Write-Host '或者重跑本脚本并加 -Build。' -ForegroundColor DarkGray
    Write-Host ('   powershell -NoProfile -ExecutionPolicy Bypass -File build\Bump-Version.ps1 -Version ' + $newVer + ' -Build -Force') -ForegroundColor DarkGray
    exit 0
}

Write-Host ''
foreach ($s in $steps) {
    Write-Host ('==> ' + $s.Name)
    # 用 cmd /c 跑 .cmd，用 powershell 跑 .ps1 —— 每条都是独立进程，
    # 与手工执行完全一致（不依赖当前会话的 $LASTEXITCODE 传播）。
    $out = & cmd /c ($s.Cmd + ' 2>&1')
    $code = $LASTEXITCODE
    $out | Select-Object -Last 3 | ForEach-Object { Write-Host ('    ' + $_) -ForegroundColor DarkGray }
    if ($code -ne 0) {
        Fail ($s.Name + ' 构建失败（退出码 ' + $code + '）')
    }
    Write-Host ('    OK') -ForegroundColor Green
}

# ---- 事后校验：三个 exe 的版本必须都等于新版本 ----
Write-Host ''
Write-Host '==> 校验产物版本'

$artifacts = @(
    @{ Name = '托盘';     Path = (Join-Path $RepoRoot 'dist\release\launcher\DshLauncher.exe') }
    @{ Name = '守护进程'; Path = (Join-Path $RepoRoot 'dist\release\daemon\DshLauncherDaemon.exe') }
    @{ Name = '配置窗口'; Path = (Join-Path $RepoRoot 'dist\release\confighost\DshConfigHost.exe') }
    @{ Name = '安装包';   Path = (Join-Path $RepoRoot 'dist\installer\Install.exe') }
)

$bad = @()
foreach ($a in $artifacts) {
    if (-not (Test-Path -LiteralPath $a.Path -PathType Leaf)) {
        $bad += ($a.Name + '（文件不存在）')
        Write-Host ('    MISS ' + $a.Name + ' — 文件不存在') -ForegroundColor Red
        continue
    }
    # Inno 写进 PE 的 FileVersion 会带尾部空格填充（"0.4.0               "），
    # 直接比会永远不等。Trim() 是必需的，不是保险。
    $fv = ([System.Diagnostics.FileVersionInfo]::GetVersionInfo($a.Path).FileVersion).Trim()
    # 托盘/配置是 4 段（0.5.0.0），守护/安装包是 3 段（0.5.0）—— 都算对。
    if ($fv -eq $newVer -or $fv -eq ($newVer + '.0')) {
        Write-Host ('    OK   ' + $a.Name + ' — ' + $fv) -ForegroundColor Green
    } else {
        $bad += ($a.Name + '（' + $fv + '）')
        Write-Host ('    FAIL ' + $a.Name + ' — ' + $fv + '，期望 ' + $newVer) -ForegroundColor Red
    }
}

Write-Host ''
if ($bad.Count -gt 0) {
    Write-Host ('以下产物的版本不对: ' + ($bad -join '、')) -ForegroundColor Red
    exit 1
}
Write-Host ('完成：所有产物都是 ' + $newVer) -ForegroundColor Green
exit 0
