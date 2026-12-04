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

# 一次报全：有任一缺失才以 1 退出
if ($missing.Count -gt 0) {
    exit 1
}
exit 0