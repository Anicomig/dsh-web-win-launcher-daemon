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
# 先 Test-Path 守卫再读：文件不存在时 ReadAllBytes 抛异常会中止循环且不记录失败（§0.5）
foreach ($p in @('scripts\Install.cmd', 'scripts\Fixed.cmd', 'scripts\Initialization.cmd', 'scripts\uninstall.cmd')) {
    $full = Join-Path $repo $p
    $exists = Test-Path -LiteralPath $full
    Assert-True $exists ($p + ' 必须存在（否则无法校验 ASCII）')
    if ($exists) {
        $bytes = [System.IO.File]::ReadAllBytes($full)
        $hasHigh = $false
        foreach ($b in $bytes) { if ($b -gt 127) { $hasHigh = $true; break } }
        Assert-True (-not $hasHigh) ($p + ' 必须保持纯 ASCII')
    }
}