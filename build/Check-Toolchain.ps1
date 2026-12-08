<#
.SYNOPSIS
    检查构建本仓库所需的工具链是否齐备。

.DESCRIPTION
    逐项检查并累积缺失项，一次报全（不提前退出）。
    缺失时每项打印一行：MISSING: <name> — <how to fix>
    退出码：0 = 全部就绪；1 = 有缺失。

.PARAMETER RepoRoot
    仓库根目录。默认取本脚本所在目录的上一级（build\Check-Toolchain.ps1 -> <repo>）。

.PARAMETER Quiet
    只打印 MISSING 行，不打印 OK 行。
#>
[CmdletBinding()]
param(
    [string] $RepoRoot,
    [switch] $Quiet
)

$ErrorActionPreference = 'Stop'

if ([string]::IsNullOrWhiteSpace($RepoRoot)) {
    # 默认：脚本在 <repo>\build\ 下，上一级就是仓库根
    $RepoRoot = Split-Path -Parent $PSScriptRoot
}
$RepoRoot = [System.IO.Path]::GetFullPath($RepoRoot)

$missing = New-Object System.Collections.ArrayList

function Write-Ok {
    param([string] $Name, [string] $Detail)
    if (-not $Quiet) {
        Write-Output ("OK: {0} — {1}" -f $Name, $Detail)
    }
}

function Write-Missing {
    param([string] $Name, [string] $HowToFix)
    [void]$missing.Add($Name)
    Write-Output ("MISSING: {0} — {1}" -f $Name, $HowToFix)
}

# --- dotnet（.NET 8+ SDK，供 ConfigHost / pathprobe / xUnit 用） ---
$dotnetCmd = Get-Command dotnet -ErrorAction SilentlyContinue
$dotnetExe = Join-Path $env:ProgramFiles 'dotnet\dotnet.exe'
if ($dotnetCmd) {
    Write-Ok 'dotnet' $dotnetCmd.Source
} elseif (Test-Path -LiteralPath $dotnetExe) {
    Write-Ok 'dotnet' $dotnetExe
} else {
    Write-Missing 'dotnet' 'install .NET 8+ SDK'
}

# --- csc（.NET Framework 4.x 编译器，供托盘用） ---
$cscExe = 'C:\Windows\Microsoft.NET\Framework64\v4.0.30319\csc.exe'
if (Test-Path -LiteralPath $cscExe) {
    Write-Ok 'csc' $cscExe
} else {
    Write-Missing 'csc' 'install .NET Framework 4.x'
}

# --- ps2exe（PowerShell 模块，供 daemon 编译用） ---
$ps2exe = Get-Module -ListAvailable ps2exe | Select-Object -First 1
if ($ps2exe) {
    Write-Ok 'ps2exe' ("{0} {1} ({2})" -f $ps2exe.Name, $ps2exe.Version, $ps2exe.ModuleBase)
} else {
    Write-Missing 'ps2exe' 'Install-Module ps2exe'
}

# --- iscc（Inno Setup 编译器，随仓库安装在 tools\innosetup\） ---
$isccExe = Join-Path $RepoRoot 'tools\innosetup\ISCC.exe'
if (Test-Path -LiteralPath $isccExe) {
    Write-Ok 'iscc' $isccExe
} else {
    Write-Missing 'iscc' 'run: build\Install-InnoSetup.ps1'
}

# --- 仓库目录的完整性级别 ---
#
# 这不是可有可无的检查：仓库所在的父目录（F:\...\projectForDP）带 **Low** 标签，
# 而新建的子目录会**继承**它。Low 进程读不到 Medium 目录下的新子目录，于是
# .NET 的 Directory.Exists(<临时目录>\...\data) 返回 false —— 数据目录判定
# 回退到 APPDATA，PathParity 会出现 28 条**假失败**。
#
# 症状识别：同一份 dll，用 `xxx.exe` 启动与用 `dotnet xxx.dll` 启动结果不同。
#
# 修复：对仓库**递归**设一次（/T 会连子目录一起改，且以后新建的子目录会继承 Medium）：
#   icacls "<repo>" /setintegritylevel "(OI)(CI)Medium" /T /C
$repoLabel = $null
try {
    $acl = Get-Acl -LiteralPath $RepoRoot -ErrorAction Stop
    $sddl = $acl.Sddl
    if ($sddl -match 'D:AI\([A-Z]*\)\(OI\)\(CI\)') { $repoLabel = 'High' }
    elseif ($sddl -match 'D:AI\([A-Z]*\)\(OI\)\(CI\)') { $repoLabel = 'Medium' }
} catch { }

# 直接问系统：读标签比解析 SDDL 可靠
$label = $null
try {
    $out = & icacls $RepoRoot 2>&1 | Out-String
    if ($out -match 'Mandatory Label\\(\w+) Mandatory Level') { $label = $Matches[1] }
} catch { }

if ($label -and ($label -ne 'Medium') -and ($label -ne 'High')) {
    Write-Missing 'integrity' ("仓库完整性级别是 {0}，会让 .NET 的 Directory.Exists 在临时目录下失败（PathParity 假失败）。修复: icacls `"{1}`" /setintegritylevel `"(OI)(CI)Medium`" /T /C" -f $label, $RepoRoot)
} else {
    Write-Ok 'integrity' ("{0} ({1})" -f $(if ($label) { $label } else { 'unknown' }), $RepoRoot)
}

# --- uninstall.exe 是否过期 ---
#
# uninstall.exe 把 scripts\Uninstall.ps1 与 _Common.ps1 **内嵌**进二进制。
# 改了那两个脚本却忘记重编载体，装出来的卸载器跑的还是旧逻辑 ——
# 而且不会有任何报错（本项目已经踩过一次）。
# 判据：产物的修改时间早于任一被内嵌脚本的修改时间 -> 过期。
$uninstExe = Join-Path $RepoRoot 'dist\release\uninstall.exe'
$uninstSrc = @(
    (Join-Path $RepoRoot 'scripts\Uninstall.ps1'),
    (Join-Path $RepoRoot 'scripts\_Common.ps1')
)
if (Test-Path -LiteralPath $uninstExe) {
    $exeTime = (Get-Item -LiteralPath $uninstExe).LastWriteTimeUtc
    $stale = @()
    foreach ($s in $uninstSrc) {
        if ((Test-Path -LiteralPath $s) -and (Get-Item -LiteralPath $s).LastWriteTimeUtc -gt $exeTime) {
            $stale += (Split-Path -Leaf $s)
        }
    }
    if ($stale.Count -gt 0) {
        Write-Missing 'uninstall.exe' ("产物比内嵌脚本旧（{0} 已改），跑的是旧卸载逻辑。修复: dotnet publish src\uninstaller\DshLauncherUninstaller.csproj -c Release -o dist\release\_uninst_tmp 然后拷出 uninstall.exe" -f ($stale -join ', '))
    } else {
        Write-Ok 'uninstall.exe' ("{0:N1} MB，内嵌脚本是最新的" -f ((Get-Item -LiteralPath $uninstExe).Length / 1MB))
    }
} else {
    Write-Ok 'uninstall.exe' '尚未构建（B3 的 A4 会产出）'
}

# 一次报全：有任一缺失才以 1 退出
if ($missing.Count -gt 0) {
    exit 1
}
exit 0