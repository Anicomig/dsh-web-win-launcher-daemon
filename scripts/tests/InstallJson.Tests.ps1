# scripts/tests/InstallJson.Tests.ps1
# Task A2（B3 Task 2）：install.json 的唯一读写实现。
# 契约见 docs/superpowers/plans/interfaces.md §1.3 A2 行 + 2026-12-04-installer.md Task 2 Step 1。
#
# 覆盖：
#   1. 文件不存在 -> Read-InstallJson 返回 $null（不抛异常）
#   2. Write -> Read 往返（installRoot / version / components）
#   3. 坏 JSON -> $null（不抛异常）
#   4. install.json 不得带 BOM
#   5. 写 dev 数据目录不得改变真机 APPDATA 的文件数（Review Focus #2）
#
# 约定（interfaces.md §0.12）：临时变量一律 __dsh 前缀；不得 Clear() 共享失败列表。
# 说明：计划 Step 1 的示例用裸名（$t / $data / $root ...），与 §0.12 冲突；
#       这里按 §0.12 加前缀，断言内容与计划逐条一致（见 §2 的 A2 记录）。
. (Join-Path $PSScriptRoot 'TestFramework.ps1')

$__dshRepo = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
$__dshCommon = Join-Path $__dshRepo 'scripts\_Common.ps1'

# §0.5：先断言实现函数存在再调用 —— 直接调用未定义函数会中止文件（$ErrorActionPreference='Stop'），
# 红阶段就只剩「异常中止」一条，看不到真正缺什么。
$__dshCommonExists = Test-Path -LiteralPath $__dshCommon
Assert-True $__dshCommonExists 'scripts\_Common.ps1 必须存在'
if (-not $__dshCommonExists) { return }

. $__dshCommon
# _Common.ps1 开了 StrictMode 2.0；测试里读 $__dshJ.components 之类的可选字段会抛错中止文件，
# 后面的断言就全丢了（§0.5 的假绿）。与 Scripts.Tests.ps1 同样在这里关掉。
Set-StrictMode -Off

$__dshMissing = @()
foreach ($__dshFn in @('Get-InstallJsonPath', 'Read-InstallJson', 'Write-InstallJson')) {
    if (-not (Get-Command -Name $__dshFn -ErrorAction SilentlyContinue)) { $__dshMissing += $__dshFn }
}
Assert-True ($__dshMissing.Count -eq 0) ('_Common.ps1 必须提供 3 个函数，缺少：' + ($__dshMissing -join ', '))
if ($__dshMissing.Count -gt 0) { return }

$__dshT = New-TestDir -Prefix 'dsh-installjson'
try {
    $__dshData = Join-Path $__dshT 'data'
    $__dshRoot = Join-Path $__dshT 'root'
    New-Item -ItemType Directory -Force -Path (Join-Path $__dshRoot 'launcher')   | Out-Null
    New-Item -ItemType Directory -Force -Path (Join-Path $__dshRoot 'daemon')     | Out-Null
    New-Item -ItemType Directory -Force -Path (Join-Path $__dshRoot 'confighost') | Out-Null
    New-Item -ItemType Directory -Force -Path (Join-Path $__dshRoot 'plugins\dsh-get-token-url') | Out-Null
    Set-Content -LiteralPath (Join-Path $__dshRoot 'launcher\DshLauncher.exe')   -Value 'x'
    Set-Content -LiteralPath (Join-Path $__dshRoot 'daemon\DshLauncherDaemon.exe') -Value 'x'
    Set-Content -LiteralPath (Join-Path $__dshRoot 'confighost\DshConfigHost.exe') -Value 'x'

    # 读不存在的文件 -> $null，不抛异常
    Assert-True ($null -eq (Read-InstallJson -DataDir $__dshData)) '文件不存在时必须返回 $null'

    # 写 -> 读 的往返
    $__dshPath = Write-InstallJson -DataDir $__dshData -InstallRoot $__dshRoot -Version '9.9.9'
    Assert-FileExists $__dshPath 'Write-InstallJson 必须写出文件'
    $__dshJ = Read-InstallJson -DataDir $__dshData
    Assert-True ($null -ne $__dshJ) '写完必须能读回来'
    Assert-Equal $__dshRoot $__dshJ.installRoot 'installRoot 必须原样'
    Assert-Equal '9.9.9' $__dshJ.version 'version 必须原样'
    Assert-Equal 4 $__dshJ.components.Count '四个组件的入口文件都在，components 必须有 4 项'
    Assert-Contains ($__dshJ.components -join ',') 'launcher' 'components 必须含 launcher'
    Assert-Contains ($__dshJ.components -join ',') 'plugins' 'components 必须含 plugins'

    # 坏 JSON -> $null，不抛异常
    Set-Content -LiteralPath (Join-Path $__dshData 'install.json') -Value '{ this is not json' -Encoding UTF8
    Assert-True ($null -eq (Read-InstallJson -DataDir $__dshData)) '坏 JSON 必须返回 $null 而不是抛异常'

    # 无 BOM（JSON 一律无 BOM）
    Write-InstallJson -DataDir $__dshData -InstallRoot $__dshRoot -Version '9.9.9' | Out-Null
    $__dshBytes = [System.IO.File]::ReadAllBytes((Join-Path $__dshData 'install.json'))[0..2]
    Assert-True (-not ($__dshBytes[0] -eq 239 -and $__dshBytes[1] -eq 187 -and $__dshBytes[2] -eq 191)) 'install.json 不得带 BOM'

    # Review Focus #2：写 dev 树的数据目录不得碰真机 APPDATA
    $__dshReal = Join-Path $env:APPDATA 'DshLauncher'
    $__dshBefore = if (Test-Path -LiteralPath $__dshReal) { (Get-ChildItem -LiteralPath $__dshReal -Recurse -File -Force | Measure-Object).Count } else { -1 }
    $__dshDevData = Join-Path $__dshT 'devdata'
    Write-InstallJson -DataDir $__dshDevData -InstallRoot $__dshRoot -Version '9.9.9' | Out-Null
    $__dshAfter = if (Test-Path -LiteralPath $__dshReal) { (Get-ChildItem -LiteralPath $__dshReal -Recurse -File -Force | Measure-Object).Count } else { -1 }
    Assert-Equal $__dshBefore $__dshAfter '写真机 APPDATA 之外的数据目录不得改变真机 APPDATA 的文件数'
} finally {
    Remove-TestDir $__dshT
}
