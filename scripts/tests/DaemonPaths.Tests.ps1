# scripts/tests/DaemonPaths.Tests.ps1
# Task 5：daemon 侧路径解析。契约见 interfaces.md §1.1（F1–F6）与 §1.2（14 字段），
# 成文见 docs/path-rules.md。
#
# 所有探针都走 `-PrintPaths -OutFile <文件>`，**绝不依赖 stdout**：
# PS2EXE 的 -noConsole 宿主把每一个 stdout 输出对象变成 MessageBox，
# 而 MessageBox 会挂住无窗口进程（lead 已实测）。测试跑的是 .ps1 而不是 EXE，
# 但保持与生产路径一致，避免"测试过、EXE 挂"。
. (Join-Path $PSScriptRoot 'TestFramework.ps1')

$__dshRepo   = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
$__dshDaemon = Join-Path $__dshRepo 'src\daemon\DshLauncherDaemon.ps1'

# §1.2 的 14 个字段（顺序与主表一致；T6/T7 依赖这个集合逐字相同）
$__dshFieldNames = @(
    'InstallRoot', 'DataDir', 'LogDir', 'LauncherDir', 'DaemonDir', 'ConfigHostDir',
    'DaemonExe', 'TrayExe', 'ConfigHostExe', 'DaemonConfig', 'TrayJson',
    'DefaultsJson', 'InstallJson', 'BackupDir'
)

$__dshDaemonExists = Test-Path -LiteralPath $__dshDaemon
Assert-True $__dshDaemonExists 'src\daemon\DshLauncherDaemon.ps1 必须存在'
if (-not $__dshDaemonExists) { return }

$__dshTmp      = New-TestDir -Prefix 'dsh-paths'
$__dshSavedEnv = $env:DSH_LAUNCHER_DATA
try {
    $__dshRoot  = Join-Path $__dshTmp 'root'
    $__dshData  = Join-Path $__dshRoot 'data'
    $__dshOther = Join-Path $__dshTmp 'other'
    $__dshEnvD  = Join-Path $__dshTmp 'env'
    foreach ($__dshSub in @('launcher', 'daemon', 'confighost')) {
        New-Item -ItemType Directory -Force -Path (Join-Path $__dshRoot $__dshSub) | Out-Null
    }
    New-Item -ItemType Directory -Force -Path $__dshOther | Out-Null
    New-Item -ItemType Directory -Force -Path $__dshEnvD  | Out-Null

    # 绝对化：Resolve-Path 给出规范形式，避免 %TEMP% 短名/长名差异造成假红
    $__dshRootFull  = (Resolve-Path -LiteralPath $__dshRoot).Path.TrimEnd('\')
    $__dshDataFull  = Join-Path $__dshRootFull 'data'
    $__dshOtherFull = (Resolve-Path -LiteralPath $__dshOther).Path.TrimEnd('\')
    $__dshEnvFull   = (Resolve-Path -LiteralPath $__dshEnvD).Path.TrimEnd('\')
    $__dshAppData   = Join-Path $env:APPDATA 'DshLauncher'

    # F1/F2 要求"无环境变量"，先把可能残留的值清掉（F6 再设回来）
    Remove-Item Env:\DSH_LAUNCHER_DATA -ErrorAction SilentlyContinue

    # 探针：始终走 -OutFile，返回 @{ ExitCode; Json }
    function __Resolve-DshPathsProbe {
        param([string] $ExeDir, [string] $DataDirOverride)

        $__dshOutFile = Join-Path $__dshTmp ('paths-' + [guid]::NewGuid().ToString('N') + '.json')
        $__dshArgList = @(
            '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $__dshDaemon,
            '-PrintPaths', '-ExeDir', $ExeDir, '-OutFile', $__dshOutFile
        )
        if ($DataDirOverride) { $__dshArgList += @('-DataDir', $DataDirOverride) }
        & powershell @__dshArgList | Out-Null
        $__dshExitCode = $LASTEXITCODE

        $__dshJson = $null
        if (Test-Path -LiteralPath $__dshOutFile) {
            $__dshText = [System.IO.File]::ReadAllText($__dshOutFile)
            Remove-Item -LiteralPath $__dshOutFile -Force -ErrorAction SilentlyContinue
            try { $__dshJson = ($__dshText | ConvertFrom-Json) } catch { $__dshJson = $null }
        }
        return [PSCustomObject]@{ ExitCode = $__dshExitCode; Json = $__dshJson }
    }

    # ── F1：无 override、无环境变量、<root>\data 不存在 → %APPDATA%\DshLauncher
    $__dshP = __Resolve-DshPathsProbe -ExeDir (Join-Path $__dshRootFull 'launcher')
    Assert-Equal 0 $__dshP.ExitCode 'F1 -PrintPaths 必须以退出码 0 结束'
    Assert-True ($null -ne $__dshP.Json) 'F1 -PrintPaths 必须写出 JSON 文件（-OutFile）'
    Assert-Equal $__dshRootFull $__dshP.Json.InstallRoot 'F1 installRoot = exeDir 的上一级'
    Assert-Equal $__dshAppData  $__dshP.Json.DataDir     'F1 dataDir = %APPDATA%\DshLauncher'

    # ── F2：<root>\data 目录存在 → 用它（同时校验 §1.2 的 14 个字段）
    New-Item -ItemType Directory -Force -Path $__dshDataFull | Out-Null
    $__dshP = __Resolve-DshPathsProbe -ExeDir (Join-Path $__dshRootFull 'launcher')
    Assert-Equal 0 $__dshP.ExitCode 'F2 退出码 0'
    Assert-Equal $__dshDataFull $__dshP.Json.DataDir 'F2 dataDir = <root>\data'

    $__dshR           = $__dshP.Json
    $__dshActualNames = @($__dshR.PSObject.Properties.Name)
    Assert-Equal 14 $__dshActualNames.Count 'F2 JSON 必须恰好 14 个字段（§1.2）'
    foreach ($__dshName in $__dshFieldNames) {
        Assert-True ($__dshActualNames -contains $__dshName) ('F2 JSON 必须含字段 ' + $__dshName)
    }

    # 逐字段取值（root=<tmp>\root，data=<tmp>\root\data）
    $__dshLauncherDir = Join-Path $__dshRootFull 'launcher'
    $__dshDaemonDir   = Join-Path $__dshRootFull 'daemon'
    $__dshHostDir     = Join-Path $__dshRootFull 'confighost'
    Assert-Equal $__dshRootFull      $__dshR.InstallRoot   'F2 InstallRoot'
    Assert-Equal $__dshDataFull      $__dshR.DataDir       'F2 DataDir'
    Assert-Equal (Join-Path $__dshRootFull 'log') $__dshR.LogDir 'F2 LogDir = <root>\log'
    Assert-Equal $__dshLauncherDir   $__dshR.LauncherDir   'F2 LauncherDir'
    Assert-Equal $__dshDaemonDir     $__dshR.DaemonDir     'F2 DaemonDir'
    Assert-Equal $__dshHostDir       $__dshR.ConfigHostDir 'F2 ConfigHostDir'
    Assert-Equal (Join-Path $__dshDaemonDir   'DshLauncherDaemon.exe') $__dshR.DaemonExe     'F2 DaemonExe'
    Assert-Equal (Join-Path $__dshLauncherDir 'DshLauncher.exe')       $__dshR.TrayExe       'F2 TrayExe'
    Assert-Equal (Join-Path $__dshHostDir     'DshConfigHost.exe')     $__dshR.ConfigHostExe 'F2 ConfigHostExe'
    Assert-Equal (Join-Path $__dshDataFull 'DshLauncherDaemon_Config.ps1') $__dshR.DaemonConfig 'F2 DaemonConfig'
    Assert-Equal (Join-Path $__dshDataFull 'DshLauncher.json')             $__dshR.TrayJson     'F2 TrayJson'
    Assert-Equal (Join-Path $__dshDataFull 'defaults.json')                $__dshR.DefaultsJson 'F2 DefaultsJson'
    Assert-Equal (Join-Path $__dshDataFull 'install.json')                 $__dshR.InstallJson  'F2 InstallJson'
    Assert-Equal (Join-Path $__dshDataFull '_backup')                      $__dshR.BackupDir    'F2 BackupDir'

    # ── -PrintPaths 的副作用约束：不建日志目录、不读配置、不进主循环
    Assert-False (Test-Path -LiteralPath (Join-Path $__dshRootFull 'log')) '-PrintPaths 不得创建 <root>\log'

    $__dshSentinel   = Join-Path $__dshTmp 'config-was-executed.txt'
    $__dshConfigPath = Join-Path $__dshDataFull 'DshLauncherDaemon_Config.ps1'
    Set-Content -LiteralPath $__dshConfigPath -Encoding UTF8 `
        -Value ("Set-Content -LiteralPath '" + $__dshSentinel + "' -Value 'x'")
    $__dshP = __Resolve-DshPathsProbe -ExeDir (Join-Path $__dshRootFull 'launcher')
    Assert-Equal 0 $__dshP.ExitCode '-PrintPaths（配置文件存在时）退出码 0'
    Assert-False (Test-Path -LiteralPath $__dshSentinel) '-PrintPaths 不得读取/执行配置文件'

    # ── F3：显式 override 优先于 <root>\data（此时 <root>\data 存在）
    $__dshP = __Resolve-DshPathsProbe -ExeDir (Join-Path $__dshRootFull 'launcher') -DataDirOverride $__dshOtherFull
    Assert-Equal 0 $__dshP.ExitCode 'F3 退出码 0'
    Assert-Equal $__dshRootFull  $__dshP.Json.InstallRoot 'F3 installRoot 不受 override 影响'
    Assert-Equal $__dshOtherFull $__dshP.Json.DataDir     'F3 显式 override 优先于 <root>\data'

    # ── F4：exeDir=<root>\daemon
    $__dshP = __Resolve-DshPathsProbe -ExeDir $__dshDaemonDir
    Assert-Equal 0 $__dshP.ExitCode 'F4 退出码 0'
    Assert-Equal $__dshRootFull  $__dshP.Json.InstallRoot 'F4 installRoot = exeDir 的上一级'
    Assert-Equal $__dshDataFull  $__dshP.Json.DataDir     'F4 dataDir = <root>\data'
    Assert-Equal $__dshDaemonDir $__dshP.Json.DaemonDir   'F4 DaemonDir'
    Assert-Equal (Join-Path $__dshDaemonDir 'DshLauncherDaemon.exe') $__dshP.Json.DaemonExe 'F4 DaemonExe'

    # ── F5：exeDir=<root>\confighost
    $__dshP = __Resolve-DshPathsProbe -ExeDir $__dshHostDir
    Assert-Equal 0 $__dshP.ExitCode 'F5 退出码 0'
    Assert-Equal $__dshRootFull $__dshP.Json.InstallRoot   'F5 installRoot = exeDir 的上一级'
    Assert-Equal $__dshHostDir  $__dshP.Json.ConfigHostDir 'F5 ConfigHostDir'
    Assert-Equal (Join-Path $__dshHostDir 'DshConfigHost.exe') $__dshP.Json.ConfigHostExe 'F5 ConfigHostExe'

    # ── F6：DSH_LAUNCHER_DATA 优先于 <root>\data（子进程继承环境变量，无并行竞态）
    $env:DSH_LAUNCHER_DATA = $__dshEnvFull
    try {
        $__dshP = __Resolve-DshPathsProbe -ExeDir (Join-Path $__dshRootFull 'launcher')
        Assert-Equal 0 $__dshP.ExitCode 'F6 退出码 0'
        Assert-Equal $__dshEnvFull $__dshP.Json.DataDir 'F6 DSH_LAUNCHER_DATA 优先于 <root>\data'

        # 优先级 1 > 2：显式 override 仍胜过环境变量
        $__dshP = __Resolve-DshPathsProbe -ExeDir (Join-Path $__dshRootFull 'launcher') -DataDirOverride $__dshOtherFull
        Assert-Equal $__dshOtherFull $__dshP.Json.DataDir 'F6+ 显式 override 优先于 DSH_LAUNCHER_DATA'
    } finally {
        Remove-Item Env:\DSH_LAUNCHER_DATA -ErrorAction SilentlyContinue
    }
} finally {
    if ($null -ne $__dshSavedEnv) {
        $env:DSH_LAUNCHER_DATA = $__dshSavedEnv
    } else {
        Remove-Item Env:\DSH_LAUNCHER_DATA -ErrorAction SilentlyContinue
    }
    Remove-TestDir $__dshTmp
}
# ── 礼貌退出（C4）────────────────────────────────────────────────────────
# 这一组是静态断言：守护进程是 PS2EXE 编出来的独立产物，跑它需要真配置，
# 不适合在单测里起进程。真正的时间验证在计划 C4 Step 6 手工做过（30 ms）。
$__dshDaemonText = [System.IO.File]::ReadAllText($__dshDaemon, [System.Text.Encoding]::UTF8)

Assert-Contains $__dshDaemonText 'function Wait-ExitOrSleep' '守护进程必须提供 Wait-ExitOrSleep'
Assert-Contains $__dshDaemonText 'function Stop-DaemonNow'   '守护进程必须提供 Stop-DaemonNow'
Assert-Contains $__dshDaemonText 'Get-DaemonExitEventName'   '守护进程必须自己派生退出事件名'
Assert-Contains $__dshDaemonText 'DshLauncher.Daemon.Exit.'  '守护进程的事件名前缀必须与托盘侧一致'

# 主循环里不许再有裸 Start-Sleep —— 否则信号要等满一个轮询周期才生效
# （ACTIVE 状态是 15 秒，用户会觉得「点了没反应」）。
# 只允许 Wait-ExitOrSleep 函数体内部那一处退化用的 Start-Sleep。
$__dshBareSleeps = @([regex]::Matches($__dshDaemonText, '(?m)^\s*Start-Sleep\s'))
Assert-Equal 1 $__dshBareSleeps.Count '除 Wait-ExitOrSleep 内部外不得有裸 Start-Sleep'
