# scripts/tests/ExitSignal.Tests.ps1
# C1：事件名派生（PS 侧）+ 跨语言 parity（C# 侧）。
#
# 为什么这件事必须被测试钉住：托盘（C#）、守护进程（PS2EXE）、卸载脚本（PS）
# 三方各自独立算出同一个事件名。任何一处算法走偏，表现都是「信号发出去了，
# 对方没反应」—— 一个只在真机上偶发、日志里看不出原因的故障。
#
# 约定（interfaces.md §0）：脚本级临时变量一律 $__dsh 前缀；构造路径用
# [System.IO.Path]::Combine；断言前先 Test-Path + Assert-True 守卫。
. (Join-Path $PSScriptRoot 'TestFramework.ps1')

# 与其他测试文件一致的 repo 根约定（DaemonPaths / E2E / PathParity 都这么写）
$__dshRepo = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path

# ─────────────────────────────  PS 侧  ─────────────────────────────
$__dshCommon = [System.IO.Path]::Combine($__dshRepo, 'scripts\_Common.ps1')
Assert-FileExists $__dshCommon 'scripts\_Common.ps1 必须存在'
. $__dshCommon

# 规范化：尾部分隔符与大小写都不该改变结果
Assert-Equal (Get-ExitEventName -InstallRoot 'F:\Programs\DshLauncher'  -Component 'Tray') `
             (Get-ExitEventName -InstallRoot 'F:\Programs\DshLauncher\' -Component 'Tray') `
             '尾部分隔符不影响事件名'
Assert-Equal (Get-ExitEventName -InstallRoot 'F:\Programs\DshLauncher'  -Component 'Tray') `
             (Get-ExitEventName -InstallRoot 'f:\programs\dshlauncher'  -Component 'Tray') `
             '大小写不影响事件名'

# 不同的根 / 不同的组件必须得到不同的名字
Assert-True ((Get-ExitEventName -InstallRoot 'F:\A' -Component 'Tray') -ne `
             (Get-ExitEventName -InstallRoot 'F:\B' -Component 'Tray')) `
            '不同安装根必须得到不同事件名'
Assert-True ((Get-ExitEventName -InstallRoot 'F:\A' -Component 'Tray') -ne `
             (Get-ExitEventName -InstallRoot 'F:\A' -Component 'Daemon')) `
            '不同组件必须得到不同事件名'

# 形状
Assert-True ((Get-ExitEventName -InstallRoot 'F:\A' -Component 'Tray') -match `
             '^Local\\DshLauncher\.Tray\.Exit\.[0-9a-f]{16}$') `
            '事件名形状必须是 Local\DshLauncher.<C>.Exit.<16 位小写十六进制>'

# ─────────────────────  跨语言 parity（C# 侧）  ─────────────────────
# 用 csc.exe 现编一个小探针，让它调用 LauncherPaths.ExitSignalName.For，
# 与 PS 侧逐字比对。探针编在 dist\tmp\ 下，跑完删。
$__dshCsc = [System.IO.Path]::Combine($env:SystemRoot, 'Microsoft.NET\Framework64\v4.0.30319\csc.exe')
Assert-True (Test-Path -LiteralPath $__dshCsc) '必须找到 csc.exe（托盘构建用的那个）'

$__dshTmp = [System.IO.Path]::Combine($__dshRepo, 'dist\tmp\exitname-probe')
try {
    New-Item -ItemType Directory -Path $__dshTmp -Force | Out-Null

    $__dshSrc = [System.IO.Path]::Combine($__dshRepo, 'src\shared\ExitSignalName.cs')
    Assert-FileExists $__dshSrc 'src\shared\ExitSignalName.cs 必须存在'

    $__dshProbeSrc = [System.IO.Path]::Combine($__dshTmp, 'Probe.cs')
    $__dshCode = @"
using System;
internal static class Probe
{
    private static int Main(string[] args)
    {
        Console.WriteLine(LauncherPaths.ExitSignalName.For(args[0], args[1]));
        return 0;
    }
}
"@
    [System.IO.File]::WriteAllText($__dshProbeSrc, $__dshCode, (New-Object System.Text.UTF8Encoding($false)))

    $__dshExe = [System.IO.Path]::Combine($__dshTmp, 'probe.exe')
    $__dshCscOut = & $__dshCsc /nologo /target:exe /platform:anycpu "/out:$__dshExe" $__dshSrc $__dshProbeSrc 2>&1
    Assert-True (Test-Path -LiteralPath $__dshExe) ('探针必须编译成功（csc 输出：' + ($__dshCscOut -join ' | ') + '）')

    if (Test-Path -LiteralPath $__dshExe) {
        foreach ($__dshRoot in @('F:\Programs\DshLauncher', 'F:\Programs\DshLauncher\', 'f:\programs\dshlauncher', 'C:\A\B')) {
            foreach ($__dshComp in @('Tray', 'Daemon')) {
                $__dshPs = Get-ExitEventName -InstallRoot $__dshRoot -Component $__dshComp
                $__dshCs = (& $__dshExe $__dshRoot $__dshComp).Trim()
                Assert-Equal $__dshPs $__dshCs ('C# 与 PS 必须算出同一个事件名：' + $__dshRoot + ' / ' + $__dshComp)
            }
        }
    }
}
finally {
    if (Test-Path -LiteralPath $__dshTmp) {
        Remove-Item -LiteralPath $__dshTmp -Recurse -Force -ErrorAction SilentlyContinue
    }
}
