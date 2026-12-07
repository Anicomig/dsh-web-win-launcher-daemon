# scripts/tests/Scripts.Tests.ps1
# Task 10：脚本层改造（interfaces.md §1.3 T10 / §1.5 的 22 个字段）。
#
# 覆盖：
#   1. Get-DataDir 的 4 条优先级（§1.1）
#   2. Get-Layout 的 22 个字段逐字（§1.5）
#   3. Write-JsonConfig 写相对路径 + 保留 openMode / edgeAppId
#   4. Merge-ConfigFromOld 按键合并（Review Focus #4）
#   5. Test-InstallIntegrity 按已装组件判定（Review Focus #2 / R3）
#
# 约定：临时变量一律 __dsh 前缀（interfaces.md §0.12）；不得 Clear() 共享失败列表。
. (Join-Path $PSScriptRoot 'TestFramework.ps1')

$__dshRepo = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
$__dshCommon = Join-Path $__dshRepo 'scripts\_Common.ps1'

$__dshCommonExists = Test-Path -LiteralPath $__dshCommon
Assert-True $__dshCommonExists 'scripts\_Common.ps1 必须存在'
if (-not $__dshCommonExists) { return }

. $__dshCommon
# _Common.ps1 开了 StrictMode 2.0：测试里访问未定义变量会直接抛错中止文件，
# 后面的断言就全丢了（§0.5 的假绿）。这里关掉。
Set-StrictMode -Off

# §1.5 的 22 个字段，顺序逐字（下游 T11 / B3 消费这个集合）
$__dshLayoutFields = @(
    'Root', 'DataDir', 'DaemonExe', 'ConfigPs1', 'LogDir', 'TrayDir', 'TrayExe', 'Json',
    'LauncherShortcut', 'DaemonShortcut', 'AutostartDir', 'Vbs', 'Shortcut', 'TrayShortcut',
    'ConfigHostDir', 'ConfigHostExe', 'WwwRoot', 'Template', 'DefaultsJson', 'BackupDir',
    'InstallJson', 'PluginsDir'
)

$__dshT = New-TestDir -Prefix 'dsh-scripts'
$__dshSavedEnv = $env:DSH_LAUNCHER_DATA
try {
    $__dshRoot = Join-Path $__dshT 'root'
    foreach ($__dshSub in @('launcher', 'daemon', 'confighost')) {
        New-Item -ItemType Directory -Force -Path (Join-Path $__dshRoot $__dshSub) | Out-Null
    }
    $__dshRootFull = (Resolve-Path -LiteralPath $__dshRoot).Path.TrimEnd('\')
    $__dshAppData = Join-Path $env:APPDATA 'DshLauncher'

    # ---------------- Get-DataDir 的 4 条优先级 ----------------
    # 先把环境变量清掉：残留值会让「规则 3/4」的断言失真
    Remove-Item Env:\DSH_LAUNCHER_DATA -ErrorAction SilentlyContinue

    # 规则 4：没有 <root>\data\ -> APPDATA
    Assert-Equal $__dshAppData (Get-DataDir -InstallRoot $__dshRootFull) '规则4：没有 data 目录时用 %APPDATA%\DshLauncher'

    # 规则 3：<root>\data\ 存在 -> 用它
    $__dshData = Join-Path $__dshRootFull 'data'
    New-Item -ItemType Directory -Force -Path $__dshData | Out-Null
    Assert-Equal $__dshData (Get-DataDir -InstallRoot $__dshRootFull) '规则3：<root>\data 目录存在时用它'

    # 规则 2：DSH_LAUNCHER_DATA 环境变量优先于规则 3
    $__dshEnvD = Join-Path $__dshT 'env'
    New-Item -ItemType Directory -Force -Path $__dshEnvD | Out-Null
    $__dshEnvDFull = (Resolve-Path -LiteralPath $__dshEnvD).Path.TrimEnd('\')
    $env:DSH_LAUNCHER_DATA = $__dshEnvDFull
    Assert-Equal $__dshEnvDFull (Get-DataDir -InstallRoot $__dshRootFull) '规则2：DSH_LAUNCHER_DATA 优先于 <root>\data'

    # 规则 1：显式 override 优先于环境变量
    $__dshOther = Join-Path $__dshT 'other'
    New-Item -ItemType Directory -Force -Path $__dshOther | Out-Null
    $__dshOtherFull = (Resolve-Path -LiteralPath $__dshOther).Path.TrimEnd('\')
    Assert-Equal $__dshOtherFull (Get-DataDir -InstallRoot $__dshRootFull -Override $__dshOtherFull) '规则1：显式 override 优先于环境变量'
    Remove-Item Env:\DSH_LAUNCHER_DATA -ErrorAction SilentlyContinue

    # ---------------- Get-Layout：22 个字段逐字 ----------------
    $__dshLayout = Get-Layout -Root $__dshRootFull -DataDir $__dshData

    $__dshActualFields = @($__dshLayout.PSObject.Properties.Name)
    Assert-Equal 22 $__dshActualFields.Count 'Get-Layout 必须恰好返回 22 个字段（§1.5）'
    Assert-Equal ($__dshLayoutFields -join ',') ($__dshActualFields -join ',') 'Get-Layout 字段名与顺序必须逐字符合 §1.5'

    Assert-Equal $__dshRootFull $__dshLayout.Root 'Root = 安装根'
    Assert-Equal $__dshData     $__dshLayout.DataDir 'DataDir = 传入的数据目录'
    Assert-Equal (Join-Path $__dshRootFull 'daemon\DshLauncherDaemon.exe')        $__dshLayout.DaemonExe        'DaemonExe = <root>\daemon\'
    Assert-Equal (Join-Path $__dshData 'DshLauncherDaemon_Config.ps1')            $__dshLayout.ConfigPs1        'ConfigPs1 在数据目录'
    Assert-Equal (Join-Path $__dshRootFull 'log')                                 $__dshLayout.LogDir           'LogDir = <root>\log'
    Assert-Equal (Join-Path $__dshRootFull 'launcher')                            $__dshLayout.TrayDir          'TrayDir = <root>\launcher'
    Assert-Equal (Join-Path $__dshRootFull 'launcher\DshLauncher.exe')            $__dshLayout.TrayExe          'TrayExe = <root>\launcher\DshLauncher.exe'
    Assert-Equal (Join-Path $__dshData 'DshLauncher.json')                        $__dshLayout.Json             'Json 在数据目录'
    Assert-Equal (Join-Path $__dshRootFull 'DshLauncher.lnk')                     $__dshLayout.LauncherShortcut 'LauncherShortcut = <root>\DshLauncher.lnk'
    Assert-Equal (Join-Path $__dshRootFull 'DshLauncherDaemon.lnk')               $__dshLayout.DaemonShortcut   'DaemonShortcut = <root>\DshLauncherDaemon.lnk'
    Assert-Equal $__dshLayout.TrayDir                                             $__dshLayout.AutostartDir     'AutostartDir 必须 = TrayDir（保留旧名）'
    Assert-Equal (Join-Path $__dshRootFull 'launcher\LaunchDshLauncherDaemon.vbs') $__dshLayout.Vbs             'Vbs = <root>\launcher\*.vbs'
    Assert-Equal (Join-Path $__dshRootFull 'launcher\LaunchDshLauncherDaemon.lnk') $__dshLayout.Shortcut        'Shortcut = launcher\ 下的 daemon 自启源'
    Assert-Equal (Join-Path $__dshRootFull 'launcher\LaunchDshLauncher.lnk')       $__dshLayout.TrayShortcut     'TrayShortcut = launcher\ 下的托盘自启源'
    Assert-Equal (Join-Path $__dshRootFull 'confighost')                          $__dshLayout.ConfigHostDir    'ConfigHostDir = <root>\confighost'
    Assert-Equal (Join-Path $__dshRootFull 'confighost\DshConfigHost.exe')        $__dshLayout.ConfigHostExe    'ConfigHostExe'
    Assert-Equal (Join-Path $__dshRootFull 'confighost\wwwroot')                  $__dshLayout.WwwRoot          'WwwRoot'
    Assert-Equal (Join-Path $__dshRootFull 'confighost\default-config.ps1')       $__dshLayout.Template         'Template = <root>\confighost\default-config.ps1'
    Assert-Equal (Join-Path $__dshData 'defaults.json')                           $__dshLayout.DefaultsJson     'DefaultsJson 在数据目录'
    Assert-Equal (Join-Path $__dshData '_backup')                                 $__dshLayout.BackupDir        'BackupDir = <data>\_backup'
    Assert-Equal (Join-Path $__dshData 'install.json')                            $__dshLayout.InstallJson      'InstallJson 在数据目录'
    Assert-Equal (Join-Path $__dshRootFull 'plugins')                             $__dshLayout.PluginsDir       'PluginsDir = <root>\plugins'

    # 不带 -DataDir 时必须按 Get-DataDir 的规则解析（不是空、不是 <root>）
    $__dshLayoutAuto = Get-Layout -Root $__dshRootFull
    Assert-Equal $__dshData $__dshLayoutAuto.DataDir 'Get-Layout 不给 -DataDir 时必须走 Get-DataDir 规则'

    # ---------------- Write-JsonConfig：相对路径 + 保留两个键 ----------------
    $__dshJson = Join-Path $__dshData 'DshLauncher.json'
    $__dshOldJson = "{`r`n  `"daemonExe`": `"C:\\old\\DshLauncherDaemon.exe`",`r`n  `"webPort`": 3080,`r`n  `"openMode`": `"app`",`r`n  `"edgeAppId`": `"abcdefghijklmnopabcdefghijklmnop`"`r`n}`r`n"
    [System.IO.File]::WriteAllText($__dshJson, $__dshOldJson, (New-Object System.Text.UTF8Encoding($false)))

    Write-JsonConfig -JsonPath $__dshJson -DaemonExePath $__dshLayout.DaemonExe -Port 3080 -InstallRoot $__dshRootFull
    $__dshOut = [System.IO.File]::ReadAllText($__dshJson, [System.Text.Encoding]::UTF8)
    Assert-True ($__dshOut -match '"daemonExe": "daemon\\\\DshLauncherDaemon\.exe"') 'daemonExe 必须写成相对安装根的相对路径'
    Assert-True ($__dshOut -notmatch 'C:\\\\old') '旧的绝对 daemonExe 不得残留'
    Assert-True ($__dshOut -match '"openMode": "app"') 'openMode 必须原样保留'
    Assert-True ($__dshOut -match '"edgeAppId": "abcdefghijklmnopabcdefghijklmnop"') 'edgeAppId 必须原样保留'
    Assert-True ($__dshOut -match '"webPort": 3080') 'webPort 必须写入'

    # 安装根之外的绝对路径 -> 保留绝对路径（用户手工改过就尊重它）
    [System.IO.File]::WriteAllText($__dshJson, $__dshOldJson, (New-Object System.Text.UTF8Encoding($false)))
    Write-JsonConfig -JsonPath $__dshJson -DaemonExePath 'C:\elsewhere\DshLauncherDaemon.exe' -Port 3080 -InstallRoot $__dshRootFull
    $__dshOut2 = [System.IO.File]::ReadAllText($__dshJson, [System.Text.Encoding]::UTF8)
    Assert-True ($__dshOut2 -match '"daemonExe": "C:\\\\elsewhere\\\\DshLauncherDaemon\.exe"') '安装根之外的绝对路径必须原样保留'

    # 已经是相对路径 -> 原样保留
    [System.IO.File]::WriteAllText($__dshJson, $__dshOldJson, (New-Object System.Text.UTF8Encoding($false)))
    Write-JsonConfig -JsonPath $__dshJson -DaemonExePath 'daemon\DshLauncherDaemon.exe' -Port 3080 -InstallRoot $__dshRootFull
    $__dshOut3 = [System.IO.File]::ReadAllText($__dshJson, [System.Text.Encoding]::UTF8)
    Assert-True ($__dshOut3 -match '"daemonExe": "daemon\\\\DshLauncherDaemon\.exe"') '已相对的 daemonExe 必须原样保留'

    # ---------------- Merge-ConfigFromOld：按键合并 ----------------
    # 模板：4 个 __DETECT_*__ 占位符 + 1 个非占位符键（PORT 有默认值）
    # 特意加一个虚构的占位符 FAKE_MACHINE：机器上永远探测不到，
    # 让「探测不到又旧文件没有 -> 保留占位符并报出来」这条断言不随机器而变。
    $__dshTpl = Join-Path $__dshRootFull 'confighost\default-config.ps1'
    $__dshTplText = @'
$CONFIG_NODE_EXE    = "__DETECT_NODE_EXE__"
$CONFIG_DSH_CLI     = "__DETECT_DSH_CLI__"
$CONFIG_DSH_HOME    = "__DETECT_DSH_HOME__"
$CONFIG_WORKSPACE_DIR = "__DETECT_WORKSPACE_DIR__"
$CONFIG_FAKE_MACHINE = "__DETECT_FAKE_MACHINE__"
$CONFIG_PORT        = 3080
$CONFIG_HOST        = "127.0.0.1"
'@
    [System.IO.File]::WriteAllText($__dshTpl, $__dshTplText, (New-Object System.Text.UTF8Encoding($true)))

    # 旧配置：改了 NODE_EXE / DSH_HOME / PORT，其余与模板一致
    $__dshOld = Join-Path $__dshT 'old-config.ps1'
    $__dshOldText = @'
$CONFIG_NODE_EXE    = "D:\my\node.exe"
$CONFIG_DSH_CLI     = "C:\x\bin.js"
$CONFIG_DSH_HOME    = "C:\Users\me\.dsh"
$CONFIG_PORT        = 9999
$CONFIG_HOST        = "127.0.0.1"
'@
    [System.IO.File]::WriteAllText($__dshOld, $__dshOldText, (New-Object System.Text.UTF8Encoding($true)))

    $__dshM = Merge-ConfigFromOld -OldConfigPath $__dshOld -TemplatePath $__dshTpl
    Assert-True ($null -ne $__dshM) 'Merge-ConfigFromOld 必须返回结果'
    if ($null -ne $__dshM) {
        Assert-Equal 'D:\my\node.exe' $__dshM.Merged['NODE_EXE'] '旧配置里的 NODE_EXE 必须保留'
        Assert-Equal 'C:\Users\me\.dsh' $__dshM.Merged['DSH_HOME'] '旧配置里的 DSH_HOME 必须保留'
        Assert-Equal 9999 $__dshM.Merged['PORT'] '旧配置里的 PORT 必须保留（不能被模板的 3080 覆盖）'
        Assert-True ($__dshM.Text -match [regex]::Escape('D:\my\node.exe')) '合并文本里必须含旧的 NODE_EXE'
        Assert-True ($__dshM.Text -match '(?m)^\$CONFIG_PORT\s*=\s*9999') '合并文本里 PORT 必须是 9999'
        Assert-True ($__dshM.Text -notmatch '__DETECT_NODE_EXE__') '旧文件有的键不得留占位符'
        # 旧文件没有、机器上探测得到的键 -> 用探测值（DSH_HOME 一定探测得到，见 Get-DetectedMachineValues）
        Assert-True ($__dshM.Text -notmatch '__DETECT_DSH_HOME__') '旧文件没有但探测得到的键必须替换成探测值'
        # 旧文件没有、机器上也探测不到 -> 保留占位符并报出来
        Assert-True ($__dshM.Undetected -contains 'FAKE_MACHINE') '探测不到又旧文件没有的键必须放进 Undetected'
        Assert-True ($__dshM.Text -match '__DETECT_FAKE_MACHINE__') '探测不到的键必须保留占位符'
        # 非占位符键：旧文件没有就用模板默认值
        Assert-Equal '127.0.0.1' $__dshM.Merged['HOST'] '非占位符键在旧文件缺失时用模板值'
        # 返回值必须是三个键（下游 B3 的 Migrate.ps1 按名取）
        Assert-True ($__dshM.ContainsKey('Text'))     '返回值必须含 Text'
        Assert-True ($__dshM.ContainsKey('Merged'))   '返回值必须含 Merged'
        Assert-True ($__dshM.ContainsKey('Undetected')) '返回值必须含 Undetected'
    }

    # 路径里含 '$' 时不能被 .NET 的替换解析器吃掉（MatchEvaluator 而非字符串替换）。
    # 用单引号 here-string 写字面量：双引号里 `$CONFIG_...` 会被 PowerShell 自己插值。
    $__dshDollarTpl = Join-Path $__dshT 'dollar-tpl.ps1'
    [System.IO.File]::WriteAllText($__dshDollarTpl, @'
$CONFIG_NODE_EXE = "__DETECT_NODE_EXE__"
'@, (New-Object System.Text.UTF8Encoding($true)))
    $__dshDollarOld = Join-Path $__dshT 'dollar-old.ps1'
    [System.IO.File]::WriteAllText($__dshDollarOld, @'
$CONFIG_NODE_EXE = "C:\a$b\node.exe"
'@, (New-Object System.Text.UTF8Encoding($true)))
    $__dshM2 = Merge-ConfigFromOld -OldConfigPath $__dshDollarOld -TemplatePath $__dshDollarTpl
    Assert-True ($null -ne $__dshM2) '含 $ 的路径也要能合并'
    if ($null -ne $__dshM2) {
        Assert-True ($__dshM2.Text -match [regex]::Escape('C:\a$b\node.exe')) '路径里的 $ 不得被替换解析器吃掉'
    }

    # 旧文件不存在 -> 不抛异常，退回纯探测结果
    $__dshM3 = Merge-ConfigFromOld -OldConfigPath (Join-Path $__dshT 'nope.ps1') -TemplatePath $__dshTpl
    Assert-True ($null -ne $__dshM3) '旧配置不存在时必须返回结果而不是抛异常'
    # 模板不存在 -> $null（调用方据此报错退出）
    $__dshM4 = Merge-ConfigFromOld -OldConfigPath $__dshOld -TemplatePath (Join-Path $__dshT 'no-tpl.ps1')
    Assert-True ($null -eq $__dshM4) '模板不存在时必须返回 $null'

    # ---------------- Review Focus #2：Test-InstallIntegrity 按已装组件判定 ----------------
    # 只装 daemon 的安装根：confighost / launcher 相关项必须是 INFO，不能是 FAIL。
    $__dshPartial = Join-Path $__dshT 'partial'
    New-Item -ItemType Directory -Force -Path (Join-Path $__dshPartial 'daemon') | Out-Null
    New-Item -ItemType Directory -Force -Path (Join-Path $__dshPartial 'log')    | Out-Null
    Set-Content -LiteralPath (Join-Path $__dshPartial 'daemon\DshLauncherDaemon.exe') -Value 'x'
    $__dshPData = Join-Path $__dshPartial 'data'
    New-Item -ItemType Directory -Force -Path $__dshPData | Out-Null
    # 写一份能被解析、字段齐全的最小配置（LF + BOM，与真实安装产物同形）
    $__dshCfg = @'
$CONFIG_NODE_EXE    = "D:\my\node.exe"
$CONFIG_DSH_CLI     = "C:\x\bin.js"
$CONFIG_DSH_HOME    = "C:\Users\me\.dsh"
$CONFIG_DSH_PROFILE = "web"
$CONFIG_WORKSPACE_DIR = "C:\ws"
$CONFIG_PORT        = 3080
$CONFIG_HOST        = "127.0.0.1"
$CONFIG_NO_OPEN     = $true
$CONFIG_PORT_CHECK_INTERVAL = 2
$CONFIG_PROC_CHECK_INTERVAL = 3
$CONFIG_DAEMON_PORT_ONLY_INTERVAL = 15
$CONFIG_LAUNCH_GRACE_SEC = 120
$CONFIG_STARTUP_TIMEOUT_SEC = 180
$CONFIG_RESTART_BACKOFF_MAX_SEC = 300
$CONFIG_GATEWAY_LOG_ENABLED = $true
'@
    $__dshCfgText = ($__dshCfg -replace "`r`n", "`n")
    $__dshCfgEnc = New-Object System.Text.UTF8Encoding($true)
    [System.IO.File]::WriteAllBytes((Join-Path $__dshPData 'DshLauncherDaemon_Config.ps1'),
        ($__dshCfgEnc.GetPreamble() + $__dshCfgEnc.GetBytes($__dshCfgText)))

    $__dshPLayout = Get-Layout -Root $__dshPartial -DataDir $__dshPData
    $__dshRes = Test-InstallIntegrity -Layout $__dshPLayout

    # 组件缺失必须是 INFO，不能是 FAIL —— 这是 R3 / Review Focus #2 的核心断言
    $__dshConfFails = @($__dshRes | Where-Object {
        $_.Level -eq 'FAIL' -and ($_.Item -like '*DshConfigHost*' -or $_.Item -like '*index.html*' -or $_.Item -like '*app.js*' -or $_.Item -like '*default-config*')
    })
    Assert-Equal 0 $__dshConfFails.Count '没装 confighost 时它的检查项不得判 FAIL（R3）'
    $__dshTrayFails = @($__dshRes | Where-Object { $_.Level -eq 'FAIL' -and ($_.Item -like '*托盘*' -or $_.Item -like '*DshLauncher.lnk*') })
    Assert-Equal 0 $__dshTrayFails.Count '没装 launcher 时托盘检查项不得判 FAIL（R3）'

    # 而且必须真的出现 INFO 级别（不是靠「什么都不报」蒙过去）
    $__dshInfos = @($__dshRes | Where-Object { $_.Level -eq 'INFO' })
    Assert-True ($__dshInfos.Count -gt 0) '组件缺失时必须产出 INFO 级别条目（四级制）'

    # 已装的 daemon 缺失文件才是 FAIL 的判据：把它删掉 -> 不再是「没装」，而是装坏了
    # （这里用装了 launcher 但 exe 不在的形态验证「装了才判 FAIL」这一侧）
    $__dshBroken = Join-Path $__dshT 'broken'
    New-Item -ItemType Directory -Force -Path (Join-Path $__dshBroken 'launcher') | Out-Null
    # launcher 目录存在但 DshLauncher.exe 不在 -> 组件判定为「没装」，记 INFO
    $__dshBData = Join-Path $__dshBroken 'data'
    New-Item -ItemType Directory -Force -Path $__dshBData | Out-Null
    [System.IO.File]::WriteAllBytes((Join-Path $__dshBData 'DshLauncherDaemon_Config.ps1'),
        ($__dshCfgEnc.GetPreamble() + $__dshCfgEnc.GetBytes($__dshCfgText)))
    $__dshBLayout = Get-Layout -Root $__dshBroken -DataDir $__dshBData
    $__dshBRes = Test-InstallIntegrity -Layout $__dshBLayout
    $__dshBTray = @($__dshBRes | Where-Object { $_.Item -eq '托盘 DshLauncher.exe' })
    Assert-Equal 1 $__dshBTray.Count '托盘检查项必须恰好一条'
    if ($__dshBTray.Count -eq 1) {
        Assert-Equal 'INFO' $__dshBTray[0].Level 'launcher 未装时托盘检查项必须是 INFO 而不是 FAIL'
    }

    # 配置缺失是用户数据问题，与组件无关 -> 必须仍然 FAIL
    $__dshNoCfg = Join-Path $__dshT 'nocfg'
    New-Item -ItemType Directory -Force -Path (Join-Path $__dshNoCfg 'data') | Out-Null
    $__dshNLayout = Get-Layout -Root $__dshNoCfg -DataDir (Join-Path $__dshNoCfg 'data')
    $__dshNRes = Test-InstallIntegrity -Layout $__dshNLayout
    $__dshCfgFail = @($__dshNRes | Where-Object { $_.Level -eq 'FAIL' -and $_.Item -like '*Config.ps1*' })
    Assert-True ($__dshCfgFail.Count -ge 1) '配置文件缺失必须仍然判 FAIL（用户数据问题与组件无关）'

    # daemonExe 的两种形式都必须接受（相对路径 + 0.3.0 的绝对路径）
    # 相对路径：partial 的 JSON 写成相对，必须 OK
    $__dshPJson = Join-Path $__dshPData 'DshLauncher.json'
    [System.IO.File]::WriteAllText($__dshPJson,
        "{`n  `"daemonExe`": `"daemon\\DshLauncherDaemon.exe`",`n  `"webPort`": 3080`n}`n",
        (New-Object System.Text.UTF8Encoding($false)))
    $__dshResRel = Test-InstallIntegrity -Layout $__dshPLayout
    $__dshRelItem = @($__dshResRel | Where-Object { $_.Item -eq 'DshLauncher.json daemonExe' })
    Assert-Equal 1 $__dshRelItem.Count 'daemonExe 检查项必须恰好一条（相对路径场景）'
    if ($__dshRelItem.Count -eq 1) {
        Assert-Equal 'OK' $__dshRelItem[0].Level '相对路径的 daemonExe 必须判 OK'
    }
    # 绝对路径（0.3.0 写下的旧 JSON）：必须同样判 OK。
    # 用 ConvertTo-Json 生成转义，别手写反斜杠（手写容易多转一层，变成假红）。
    $__dshAbsJson = [ordered]@{ daemonExe = $__dshPLayout.DaemonExe; webPort = 3080 } | ConvertTo-Json -Depth 3
    [System.IO.File]::WriteAllText($__dshPJson, $__dshAbsJson, (New-Object System.Text.UTF8Encoding($false)))
    $__dshResAbs = Test-InstallIntegrity -Layout $__dshPLayout
    $__dshAbsItem = @($__dshResAbs | Where-Object { $_.Item -eq 'DshLauncher.json daemonExe' })
    Assert-Equal 1 $__dshAbsItem.Count 'daemonExe 检查项必须恰好一条（绝对路径场景）'
    if ($__dshAbsItem.Count -eq 1) {
        Assert-Equal 'OK' $__dshAbsItem[0].Level '绝对路径的 daemonExe 也必须判 OK（兼容 0.3.0 的 JSON）'
    }
    # 指向别处必须 FAIL
    [System.IO.File]::WriteAllText($__dshPJson,
        "{`n  `"daemonExe`": `"C:\\other\\DshLauncherDaemon.exe`",`n  `"webPort`": 3080`n}`n",
        (New-Object System.Text.UTF8Encoding($false)))
    $__dshResBad = Test-InstallIntegrity -Layout $__dshPLayout
    $__dshBadItem = @($__dshResBad | Where-Object { $_.Item -eq 'DshLauncher.json daemonExe' })
    if ($__dshBadItem.Count -eq 1) {
        Assert-Equal 'FAIL' $__dshBadItem[0].Level '指向别处的 daemonExe 必须判 FAIL'
    } else {
        Assert-True $false 'daemonExe 检查项必须恰好一条（指向别处场景）'
    }

    # ---------------- Show-Integrity 必须支持四级（不崩、能计数） ----------------
    # 6>$null 吞掉 Write-Host 的展示输出（PS 5.1 起 Write-Host 走 information 流），
    # 否则整个体检表会刷进测试日志。返回值仍要保留用于断言。
    $__dshShown = Show-Integrity -Layout $__dshPLayout 6>$null
    Assert-True ($null -ne $__dshShown) 'Show-Integrity 必须返回结果列表'
    $__dshLevels = @($__dshShown | ForEach-Object { $_.Level } | Sort-Object -Unique)
    foreach ($__dshLv in $__dshLevels) {
        Assert-True (@('OK', 'INFO', 'WARN', 'FAIL') -contains $__dshLv) ('Show-Integrity 出现了非法级别：' + $__dshLv)
    }

    # ---------------- Step 3b：模板路径必须走 Layout ----------------
    # 旧实现按 <Root>\ConfigHost\ 拼，新布局下必然失败。这里断言函数只认 -Layout
    # 且产出落在数据目录（否则 defaults.json 永不生成、B3 迁移必挂）。
    $__dshTplLayout = Get-Layout -Root $__dshPartial -DataDir $__dshPData
    Assert-Equal (Join-Path $__dshPartial 'confighost\default-config.ps1') (Get-TemplatePath -Layout $__dshTplLayout) 'Get-TemplatePath 必须返回 $Layout.Template'
    Assert-Equal $__dshTplLayout.Template (Get-TemplatePath -Layout $__dshTplLayout) 'Get-TemplatePath 必须只认 -Layout（不再有 -Root）'

    # 装上模板后 Write-DefaultsJsonFromTemplate 必须真的写出 <data>\defaults.json
    New-Item -ItemType Directory -Force -Path (Join-Path $__dshPartial 'confighost') | Out-Null
    Copy-Item -LiteralPath $__dshTpl -Destination (Join-Path $__dshPartial 'confighost\default-config.ps1') -Force
    Clear-Problems
    $__dshWrote = Write-DefaultsJsonFromTemplate -Layout $__dshTplLayout
    Assert-True $__dshWrote 'Write-DefaultsJsonFromTemplate 必须成功（Step 3b：不能静默跳过）'
    Assert-FileExists $__dshPData\defaults.json 'defaults.json 必须生成在数据目录'
    # 模板在 confighost\ 而 defaults.json 在数据目录：这两处不能混
    Assert-FileNotExists (Join-Path $__dshPartial 'confighost\defaults.json') 'defaults.json 不得再写到 confighost\ 下'
} finally {
    if ($null -ne $__dshSavedEnv) { $env:DSH_LAUNCHER_DATA = $__dshSavedEnv }
    else { Remove-Item Env:\DSH_LAUNCHER_DATA -ErrorAction SilentlyContinue }
    Remove-TestDir $__dshT
}
