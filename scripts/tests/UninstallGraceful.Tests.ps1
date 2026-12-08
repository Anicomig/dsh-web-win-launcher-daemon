# scripts/tests/UninstallGraceful.Tests.ps1
# C5/C6：卸载侧的进程归属过滤与礼貌退出。
#
# 为什么必须测「归属」：以前 Get-DshRunning 只按进程名匹配，结果是 ——
# 对着一棵假安装根 DryRun，它把另一棵树（dev 树 / 另一个安装）里的
# DshLauncherDaemon 也报了出来。真卸载会因此白等，还会往 Problems 里
# 写一条假的残留。
#
# 隔离：假安装根建在 dist\tmp\ 下（.NET 8 对 %TEMP% 写不进去，见 §0），
# 跑完删。假进程用改名后的 timeout.exe —— 它的 /T 合法范围是 -1..99999，
# 写 999999 会立刻退出（Migrate.Tests 踩过这个坑）。
. (Join-Path $PSScriptRoot 'TestFramework.ps1')

$__dshRepo = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
$__dshUninstall = [System.IO.Path]::Combine($__dshRepo, 'scripts\Uninstall.ps1')
Assert-FileExists $__dshUninstall 'scripts\Uninstall.ps1 必须存在'

$__dshText = [System.IO.File]::ReadAllText($__dshUninstall, [System.Text.Encoding]::UTF8)

# ── 静态：归属判定与优雅退出必须都在 ─────────────────────────────
Assert-Contains $__dshText 'ExecutablePath' '卸载的进程检查必须看进程 exe 路径，不能只看进程名'
Assert-Contains $__dshText 'Request-GracefulExit' '卸载必须走礼貌退出'

# 事件名派生住在 _Common.ps1（Get-ExitEventName），Uninstall.ps1 dot-source 它。
# 所以这条要在 _Common.ps1 里查，不是 Uninstall.ps1。
$__dshCommon = [System.IO.Path]::Combine($__dshRepo, 'scripts\_Common.ps1')
Assert-FileExists $__dshCommon 'scripts\_Common.ps1 必须存在'
$__dshCommonText = [System.IO.File]::ReadAllText($__dshCommon, [System.Text.Encoding]::UTF8)
Assert-Contains $__dshCommonText 'function Get-ExitEventName' '_Common.ps1 必须提供统一的退出事件名派生'
Assert-Contains $__dshCommonText 'function Request-GracefulExit' '_Common.ps1 必须提供礼貌退出请求函数'

# ── 行为：只认本安装根下的进程 ───────────────────────────────────
$__dshBase = [System.IO.Path]::Combine($__dshRepo, 'dist\tmp\uninstall-scope')
try {
    $__dshMine  = [System.IO.Path]::Combine($__dshBase, 'mine')
    $__dshOther = [System.IO.Path]::Combine($__dshBase, 'other')

    foreach ($__dshR in @($__dshMine, $__dshOther)) {
        foreach ($__dshSub in @('daemon', 'launcher')) {
            New-Item -ItemType Directory -Path ([System.IO.Path]::Combine($__dshR, $__dshSub)) -Force | Out-Null
        }
        Copy-Item -LiteralPath "$env:SystemRoot\System32\timeout.exe" `
                  -Destination ([System.IO.Path]::Combine($__dshR, 'daemon\DshLauncherDaemon.exe')) -Force
        Set-Content -LiteralPath ([System.IO.Path]::Combine($__dshR, 'launcher\DshLauncher.exe')) -Value 'x'
        Set-Content -LiteralPath ([System.IO.Path]::Combine($__dshR, 'uninstall.exe')) -Value 'x'
    }

    $__dshProcMine = Start-Process -FilePath ([System.IO.Path]::Combine($__dshMine, 'daemon\DshLauncherDaemon.exe')) `
                        -ArgumentList '/T','99999','/NOBREAK' -PassThru -WindowStyle Hidden
    $__dshProcOther = Start-Process -FilePath ([System.IO.Path]::Combine($__dshOther, 'daemon\DshLauncherDaemon.exe')) `
                        -ArgumentList '/T','99999','/NOBREAK' -PassThru -WindowStyle Hidden
    Start-Sleep -Milliseconds 800

    Assert-True (-not $__dshProcMine.HasExited)  '假进程 mine 必须活着（timeout /T 99999 是合法值）'
    Assert-True (-not $__dshProcOther.HasExited) '假进程 other 必须活着'

    # 对 mine 做 DryRun：它只应报自己那一个 PID
    $__dshOut = & powershell -NoProfile -ExecutionPolicy Bypass -File $__dshUninstall `
                    -Root $__dshMine -DryRun -Answer1 no -Answer2 no -Answer3 no 2>&1
    $__dshJoined = ($__dshOut -join "`n")

    Assert-True ($__dshJoined -match [string]$__dshProcMine.Id) `
        ('本安装根下的进程必须被报出来（PID=' + $__dshProcMine.Id + '）')
    Assert-False ($__dshJoined -match [string]$__dshProcOther.Id) `
        ('另一棵树里的同名进程不该被报出来（PID=' + $__dshProcOther.Id + '）')

    try { $__dshProcMine.Kill() } catch { }
    try { $__dshProcOther.Kill() } catch { }
}
finally {
    Get-Process -Name 'DshLauncherDaemon' -ErrorAction SilentlyContinue | ForEach-Object {
        try { $_.Kill() } catch { }
    }
    if (Test-Path -LiteralPath $__dshBase) {
        Remove-Item -LiteralPath $__dshBase -Recurse -Force -ErrorAction SilentlyContinue
    }
}

# ── 诚实报告（C6）───────────────────────────────────────────────
Assert-Contains $__dshText '关于 log\' '卸载必须单独解释 log\ 为什么删不掉'
Assert-Contains $__dshText '关闭 dsh web' '卸载必须告诉用户怎么释放 log\ 的句柄'

# 卸载不得自己结束 node —— 用户明确要求 node 一律不碰
Assert-False ($__dshText -match 'Stop-Process[^\n]*node') '卸载脚本不得结束 node 进程'
Assert-False ($__dshText -match "Get-Process[^\n]*'node'") '卸载脚本不得按名字查 node 进程'
# ── 开始菜单 / 桌面快捷方式必须被清掉（C7 发现的真缺陷）─────────────
# 这些 .lnk 由 Inno 的 [Icons] 段创建，但本项目 Uninstallable=no（用自研
# uninstall.exe），所以 Inno 的卸载器不管它们。以前我们也没管 —— 实测
# 安装到 F:\Programs\DshLauncher 后卸载，开始菜单组里留下 4 个 .lnk，
# TargetPath 全部指向已不存在的 exe。
Assert-Contains $__dshText 'Start Menu\Programs' '卸载必须处理开始菜单组'
Assert-Contains $__dshText 'CreateShortcut'      '卸载必须读快捷方式的 TargetPath 来判断归属'
Assert-Contains $__dshText 'Desktop'             '卸载必须处理桌面快捷方式'

# 归属判定：只删目标在本安装根下的图标，别人的图标不能碰
Assert-Contains $__dshText 'ownedShortcuts' '卸载必须按 TargetPath 归属收集快捷方式，不能按组名硬删'
