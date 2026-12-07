# scripts/tests/E2E.Tests.ps1
# Task 11：端到端验收（interfaces.md §1.3 T11 / 计划 Task 11 的五步）。
#
# 本文件证明计划要求的三件事：
#   1. dev 树能跑：三条构建链（检查退出码）+ Install.ps1 把 dist\dev-install 变成可用安装根
#   2. 整个 dev 树搬走之后仍可用（Review Focus #1）
#   3. dev 跑完，真机 %APPDATA%\DshLauncher 逐字节不变（Review Focus #3）
#
# 额外把「完成标准 #10」做成机械证据：Install / Initialization **不修改**
# DshLauncherDaemon_Config.ps1（字节哈希不变），只有 Fixed 会整体覆盖且先备份。
#
# 约定：
#   - 临时变量一律 __dsh 前缀（§0.12）；不得 Clear() 共享失败列表。
#   - 拼路径用 [System.IO.Path]::Combine（§0.14）。
#   - 任何「先断言存在再调用」的地方都有 Test-Path 守卫（§0.5），否则调用不存在的
#     文件抛异常会中止文件且不记录失败（假绿）。
#   - -StartupDir 一律指向临时目录：绝不让测试碰用户真实的启动文件夹。
. (Join-Path $PSScriptRoot 'TestFramework.ps1')

$__dshRepo = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path

# ---------------------------------------------------------------------------
# 跑一个原生进程，拿退出码与输出。
#
# 用 Start-Process 而不是 `& exe` 有两个理由：
#   1. daemon 是 PS2EXE -noConsole 的 Windows 子系统程序，`& exe` 不会等它结束；
#   2. Run-Tests.ps1 设了 $ErrorActionPreference='Stop'，`2>&1 |` 重定向原生 stderr
#      可能抛 NativeCommandError，把真实失败变成「测试文件抛出未捕获异常」。
# 输出按控制台默认代码页（本机 GBK）解码，仅用于失败诊断。
# ---------------------------------------------------------------------------
function Invoke-DshProcess {
    param([string] $FilePath, [string] $Arguments = '')

    $__pOut = [System.IO.Path]::Combine($env:TEMP, 'dsh-e2e-' + [guid]::NewGuid().ToString('N') + '.out')
    $__pErr = [System.IO.Path]::Combine($env:TEMP, 'dsh-e2e-' + [guid]::NewGuid().ToString('N') + '.err')
    try {
        $__proc = Start-Process -FilePath $FilePath -ArgumentList $Arguments -Wait -PassThru `
            -WindowStyle Hidden -RedirectStandardOutput $__pOut -RedirectStandardError $__pErr
        $__text = ''
        foreach ($__f in @($__pOut, $__pErr)) {
            if (Test-Path -LiteralPath $__f) {
                $__text += [System.IO.File]::ReadAllText($__f, [System.Text.Encoding]::Default)
            }
        }
        return [PSCustomObject]@{ ExitCode = $__proc.ExitCode; Text = $__text }
    } finally {
        foreach ($__f in @($__pOut, $__pErr)) { Remove-Item -LiteralPath $__f -Force -ErrorAction SilentlyContinue }
    }
}

# 文件戳：SHA256 + 字节数 + 最后写入时间（UTC ticks）。
#
# 只比哈希是不够的：`Write-Utf8Bom` 用同样内容重写一遍，哈希一模一样 ——
# 「没被碰过」与「被原样重写了一遍」在哈希上无法区分。计划 Task 11 Step 4 说
# 「只允许改实现，不许改断言」，而完成标准 #10 说的是「**不修改**」这个契约，
# 原样重写同样违反契约（会打断用户手改后的 mtime、触发编辑器/同步工具）。
# 所以这里连 mtime 一起比 —— 实测该断言能抓住「Install 无条件重建配置」这种变异。
function Get-DshFileStamp {
    param([string] $Path)
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return '<absent>' }
    $__item = Get-Item -LiteralPath $Path
    return ((Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash + '|' +
            $__item.Length + '|' + $__item.LastWriteTimeUtc.Ticks)
}

# 目录指纹：每个文件的相对路径 + SHA256，按路径排序。目录不存在返回 '<absent>'。
function Get-DshFingerprint {
    param([string] $Dir)
    if (-not (Test-Path -LiteralPath $Dir)) { return '<absent>' }
    $__sb = New-Object System.Text.StringBuilder
    Get-ChildItem -LiteralPath $Dir -Recurse -File -Force -ErrorAction SilentlyContinue |
        Sort-Object -Property FullName | ForEach-Object {
            [void]$__sb.Append($_.FullName.Substring($Dir.Length))
            [void]$__sb.Append('|')
            [void]$__sb.Append((Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256).Hash)
            [void]$__sb.Append("`n")
        }
    return $__sb.ToString()
}

$__dshTemp = New-Object System.Collections.ArrayList
$__dshRealData = [System.IO.Path]::Combine($env:APPDATA, 'DshLauncher')
$__dshSentinel = $null
$__dshSentinelCreated = $false
$__dshDataDirCreated = $false
$__dshSavedEnv = $env:DSH_LAUNCHER_DATA

try {
    # 环境变量会让 Get-DataDir 走规则 2，把 Install / Initialization / Fixed 引到别处。
    # 本测试要验证的是「dev 树的 <root>\data」这条路径，所以先清掉（finally 恢复）。
    Remove-Item Env:\DSH_LAUNCHER_DATA -ErrorAction SilentlyContinue

    # =======================================================================
    # 1. 三条构建链 —— 必须检查退出码
    # =======================================================================
    # 静默丢弃构建失败会让「用旧二进制跑测试」通过，这是最危险的一种假绿。
    $__dshBuilds = @(
        [PSCustomObject]@{ Rel = 'src\launcher\build.cmd';   Out = 'launcher\DshLauncher.exe';     Name = '托盘' },
        [PSCustomObject]@{ Rel = 'src\confighost\build.cmd'; Out = 'confighost\DshConfigHost.exe'; Name = '配置窗口' },
        [PSCustomObject]@{ Rel = 'src\daemon\build.cmd';     Out = 'daemon\DshLauncherDaemon.exe'; Name = '守护进程' }
    )
    $__dshDev = [System.IO.Path]::Combine($__dshRepo, 'dist\dev-install')

    foreach ($__b in $__dshBuilds) {
        $__cmd = [System.IO.Path]::Combine($__dshRepo, $__b.Rel)
        $__cmdExists = Test-Path -LiteralPath $__cmd -PathType Leaf
        Assert-True $__cmdExists ('构建脚本必须存在: ' + $__b.Rel)
        if (-not $__cmdExists) { continue }

        $__r = Invoke-DshProcess -FilePath 'cmd.exe' -Arguments ('/c "' + $__cmd + '"')
        $__msg = '构建必须成功（退出码 0）: ' + $__b.Rel
        if ($__r.ExitCode -ne 0) {
            $__tail = @($__r.Text -split "`r?`n" | Where-Object { $_.Trim() } | Select-Object -Last 5) -join ' / '
            $__msg += ' — 输出尾部: ' + $__tail
        }
        Assert-Equal 0 $__r.ExitCode $__msg
    }

    # 三条链的产物必须落在 dev 树的正确位置（完成标准 #2）
    foreach ($__b in $__dshBuilds) {
        Assert-FileExists ([System.IO.Path]::Combine($__dshDev, $__b.Out)) ('dev 树必须含 ' + $__b.Out + '（' + $__b.Name + '）')
    }

    # dev 树与发行树同构（完成标准 #3）：launcher\ 里必须有自启 VBS。
    # 它是 launcher\LaunchDshLauncherDaemon.lnk 的 TargetPath —— 少了它，安装只能建出
    # 4 个 .lnk 里的 3 个，且 Install.ps1 的体检会判 FAIL（退出码 1）。
    Assert-FileExists ([System.IO.Path]::Combine($__dshDev, 'launcher\LaunchDshLauncherDaemon.vbs')) `
        'dev 树的 launcher\ 必须含 LaunchDshLauncherDaemon.vbs（与发行树同构，否则 launcher\ 只能建出 1 个自启 .lnk）'

    # confighost\ 必须是完整运行物：exe + 恰好 6 个原生 dll + wwwroot + 模板（§1.4 的 runtime）。
    # 这条不是「文件存在」的形式主义：`dotnet publish` 是增量的，%PUB% 里缺 dll 时
    # MSBuild 认为输出已是最新、不会补回，旧版 build.cmd 只查 exe 就打印 "staged" 并
    # exit 0 —— dev 树静默丢掉 6 个 dll，DshConfigHost.exe 直接起不来（E2E 实测复现）。
    $__dshHostDir = [System.IO.Path]::Combine($__dshDev, 'confighost')
    $__dshRuntimeDlls = @('WebView2Loader.dll', 'D3DCompiler_47_cor3.dll', 'PenImc_cor3.dll',
                          'PresentationNative_cor3.dll', 'vcruntime140_cor3.dll', 'wpfgfx_cor3.dll')
    foreach ($__dll in $__dshRuntimeDlls) {
        Assert-FileExists ([System.IO.Path]::Combine($__dshHostDir, $__dll)) ('dev 树的 confighost\ 必须含 ' + $__dll)
    }
    $__dshStagedDlls = @(Get-ChildItem -LiteralPath $__dshHostDir -File -Filter '*.dll' -Force -ErrorAction SilentlyContinue)
    Assert-Equal 6 $__dshStagedDlls.Count 'dev 树的 confighost\ 必须恰好 6 个 dll（§1.4 的 runtime 名单）'
    Assert-FileExists ([System.IO.Path]::Combine($__dshHostDir, 'wwwroot\index.html')) 'dev 树的 confighost\ 必须含 wwwroot\index.html'
    Assert-FileExists ([System.IO.Path]::Combine($__dshHostDir, 'default-config.ps1')) 'dev 树的 confighost\ 必须含 default-config.ps1'

    # 配置窗口必须真的能起来（不是「exe 文件在」就算数）：--print-env 是纯控制台路径。
    # 缺任何一个原生 dll 时它会以非 0 退出，这条断言就是「六个 dll 真的被用上了」的证据。
    $__dshHostExe = [System.IO.Path]::Combine($__dshHostDir, 'DshConfigHost.exe')
    if (Test-Path -LiteralPath $__dshHostExe -PathType Leaf) {
        $__env = Invoke-DshProcess -FilePath $__dshHostExe -Arguments '--print-env'
        $__msg = 'dev 树的 DshConfigHost.exe --print-env 必须成功（缺原生 dll 时会失败）'
        if ($__env.ExitCode -ne 0) {
            $__tail = @($__env.Text -split "`r?`n" | Where-Object { $_.Trim() } | Select-Object -Last 5) -join ' / '
            $__msg += ' — 输出尾部: ' + $__tail
        }
        Assert-Equal 0 $__env.ExitCode $__msg
        Assert-Contains $__env.Text ('installRoot=' + $__dshDev) 'dev 树配置窗口的 installRoot 必须是 dev 树'
        Assert-Contains $__env.Text ('dataDir=' + $__dshDevData) 'dev 树配置窗口的 dataDir 必须是 <dev>\data'
    } else {
        Add-Failure 'dev 树的 confighost\DshConfigHost.exe 必须存在'
    }

    # =======================================================================
    # 2. 真机 APPDATA 指纹（在 dev 跑任何东西之前）
    # =======================================================================
    # Review Focus #3 的前提：真机数据目录**存在且非空**，否则「没变」是空转
    # （<absent> == <absent>）。本机可能没装过，那就放一个哨兵文件让变化可观测。
    if (-not (Test-Path -LiteralPath $__dshRealData)) {
        New-Item -ItemType Directory -Force -Path $__dshRealData | Out-Null
        $__dshDataDirCreated = $true
    }
    $__dshSentinel = [System.IO.Path]::Combine($__dshRealData, 'test-sentinel-do-not-delete.txt')
    if (-not (Test-Path -LiteralPath $__dshSentinel)) {
        [System.IO.File]::WriteAllText($__dshSentinel, 'sentinel-' + [guid]::NewGuid().ToString('N'))
        $__dshSentinelCreated = $true
    }
    $__dshBefore = Get-DshFingerprint $__dshRealData
    Assert-True ($__dshBefore.Length -gt 0) '真机数据目录指纹不能为空，否则 Review Focus #3 这条断言是空转的'
    # 指纹必须真的能反映内容变化 —— 否则「没变」可能是 Get-FileHash/枚举全空导致的恒真。
    # 探针：临时加一个文件，指纹必须变，再删掉，指纹必须复原。全程不碰真实数据文件。
    $__dshProbe = [System.IO.Path]::Combine($__dshRealData, 'e2e-fingerprint-probe.tmp')
    [System.IO.File]::WriteAllText($__dshProbe, 'probe')
    try {
        Assert-True ((Get-DshFingerprint $__dshRealData) -ne $__dshBefore) '指纹探针：新增一个文件后指纹必须改变（否则「没变」这条断言是假绿）'
    } finally {
        Remove-Item -LiteralPath $__dshProbe -Force -ErrorAction SilentlyContinue
    }
    Assert-Equal $__dshBefore (Get-DshFingerprint $__dshRealData) '指纹探针：删掉探针文件后指纹必须复原'

    # =======================================================================
    # 3. dev 初始化：复用安装脚本本身
    # =======================================================================
    $__dshInstall = [System.IO.Path]::Combine($__dshRepo, 'scripts\Install.ps1')
    $__dshInstallExists = Test-Path -LiteralPath $__dshInstall -PathType Leaf
    Assert-True $__dshInstallExists 'scripts\Install.ps1 必须存在'
    if (-not $__dshInstallExists) {
        # 后面的断言都会因缺少安装产物而失败，但先让它们跑完以报全问题（不提前 return）。
        Add-Failure 'scripts\Install.ps1 缺失，dev 树无法初始化'
    }

    $__dshDevData = [System.IO.Path]::Combine($__dshDev, 'data')
    $__dshFakeStartup = [System.IO.Path]::Combine($env:TEMP, 'dsh-e2e-startup-' + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Force -Path $__dshFakeStartup | Out-Null
    [void]$__dshTemp.Add($__dshFakeStartup)

    if ($__dshInstallExists) {
        $__args = '-NoProfile -ExecutionPolicy Bypass -File "' + $__dshInstall + '"' +
                  ' -Root "' + $__dshDev + '" -DataDir "' + $__dshDevData + '"' +
                  ' -StartupDir "' + $__dshFakeStartup + '" -Version "9.9.9-e2e"'
        $__inst = Invoke-DshProcess -FilePath 'powershell.exe' -Arguments $__args
        $__msg = 'dev 初始化必须成功（Install.ps1 退出码 0）'
        if ($__inst.ExitCode -ne 0) {
            $__tail = @($__inst.Text -split "`r?`n" | Where-Object { $_.Trim() } | Select-Object -Last 8) -join ' / '
            $__msg += ' — 输出尾部: ' + $__tail
        }
        Assert-Equal 0 $__inst.ExitCode $__msg
    }

    # ---- 安装产物 ----
    $__dshInstallJson = [System.IO.Path]::Combine($__dshDevData, 'install.json')
    $__dshConfigPs1 = [System.IO.Path]::Combine($__dshDevData, 'DshLauncherDaemon_Config.ps1')
    $__dshTrayJson = [System.IO.Path]::Combine($__dshDevData, 'DshLauncher.json')

    Assert-FileExists $__dshInstallJson 'dev 树必须有 install.json'
    Assert-FileExists $__dshConfigPs1 'dev 树必须生成 DshLauncherDaemon_Config.ps1'
    # 四个 .lnk：根目录 2 个（手动入口）+ launcher\ 下 2 个（自启源）
    foreach ($__lnk in @('DshLauncher.lnk', 'DshLauncherDaemon.lnk',
                         'launcher\LaunchDshLauncher.lnk', 'launcher\LaunchDshLauncherDaemon.lnk')) {
        Assert-FileExists ([System.IO.Path]::Combine($__dshDev, $__lnk)) ('安装必须生成 ' + $__lnk)
    }

    # install.json 的内容（B3 的三态检测靠它，字段名见 A2 契约）
    if (Test-Path -LiteralPath $__dshInstallJson) {
        $__ij = $null
        try { $__ij = Get-Content -LiteralPath $__dshInstallJson -Raw -Encoding UTF8 | ConvertFrom-Json } catch { }
        Assert-True ($null -ne $__ij) 'install.json 必须是合法 JSON'
        if ($null -ne $__ij) {
            Assert-Equal '9.9.9-e2e' ([string]$__ij.version) 'install.json 必须记录 -Version 传入的版本'
            Assert-Equal $__dshDev ([string]$__ij.installRoot) 'install.json 的 installRoot 必须是 dev 树'
            $__comps = @($__ij.components)
            foreach ($__c in @('launcher', 'confighost', 'daemon')) {
                Assert-True ($__comps -contains $__c) ('install.json 的 components 必须含 ' + $__c)
            }
        }
    }

    # 安装生成的配置形状：UTF-8 带 BOM + 纯 LF（§0.19；自检的 LF 断言依赖它）
    if (Test-Path -LiteralPath $__dshConfigPs1) {
        $__cfgBytes = [System.IO.File]::ReadAllBytes($__dshConfigPs1)
        $__cfgBom = ($__cfgBytes.Length -ge 3 -and $__cfgBytes[0] -eq 0xEF -and $__cfgBytes[1] -eq 0xBB -and $__cfgBytes[2] -eq 0xBF)
        Assert-True $__cfgBom '安装生成的配置必须是 UTF-8 带 BOM（PowerShell 5.1 读中文必须有 BOM）'
        $__cfgText = [System.Text.Encoding]::UTF8.GetString($__cfgBytes)
        Assert-Equal 0 ([regex]::Matches($__cfgText, "`r")).Count '安装生成的配置必须是纯 LF（§0.19 的归一化）'
    }

    # 托盘 JSON 写相对路径（R2：搬走仍有效）
    if (Test-Path -LiteralPath $__dshTrayJson) {
        $__trayText = [System.IO.File]::ReadAllText($__dshTrayJson, [System.Text.Encoding]::UTF8)
        Assert-True ($__trayText -match '"daemonExe"\s*:\s*"daemon\\\\DshLauncherDaemon\.exe"') `
            'DshLauncher.json 的 daemonExe 必须写成相对安装根的相对路径'
    } else {
        Assert-FileExists $__dshTrayJson '安装必须生成 DshLauncher.json'
    }

    # =======================================================================
    # 4. 完成标准 #10：Install / Initialization 不碰配置，只有 Fixed 会覆盖
    # =======================================================================
    $__dshCfgAfterInstall = ''
    if (Test-Path -LiteralPath $__dshConfigPs1) {
        $__dshCfgAfterInstall = Get-DshFileStamp $__dshConfigPs1
    }

    # 4a) 再跑一次 Install（换版本号）：配置必须逐字节不变
    if ($__dshInstallExists) {
        $__args2 = '-NoProfile -ExecutionPolicy Bypass -File "' + $__dshInstall + '"' +
                   ' -Root "' + $__dshDev + '" -DataDir "' + $__dshDevData + '"' +
                   ' -StartupDir "' + $__dshFakeStartup + '" -Version "0.0.0-e2e-2"'
        $__inst2 = Invoke-DshProcess -FilePath 'powershell.exe' -Arguments $__args2
        Assert-Equal 0 $__inst2.ExitCode '重复安装必须成功（幂等）'
        if (Test-Path -LiteralPath $__dshConfigPs1) {
            Assert-Equal $__dshCfgAfterInstall (Get-DshFileStamp $__dshConfigPs1) `
                'Install 不得修改已有的 DshLauncherDaemon_Config.ps1（完成标准 #10：哈希 + 大小 + mtime 全不变）'
        }
    }

    # 4b) Initialization（搬目录后修复）：配置同样必须逐字节不变
    $__dshInit = [System.IO.Path]::Combine($__dshRepo, 'scripts\Initialization.ps1')
    $__dshInitExists = Test-Path -LiteralPath $__dshInit -PathType Leaf
    Assert-True $__dshInitExists 'scripts\Initialization.ps1 必须存在'
    if ($__dshInitExists) {
        $__iargs = '-NoProfile -ExecutionPolicy Bypass -File "' + $__dshInit + '"' +
                   ' -Root "' + $__dshDev + '" -StartupDir "' + $__dshFakeStartup + '"'
        $__init = Invoke-DshProcess -FilePath 'powershell.exe' -Arguments $__iargs
        $__msg = 'Initialization 必须成功（退出码 0）'
        if ($__init.ExitCode -ne 0) {
            $__tail = @($__init.Text -split "`r?`n" | Where-Object { $_.Trim() } | Select-Object -Last 6) -join ' / '
            $__msg += ' — 输出尾部: ' + $__tail
        }
        Assert-Equal 0 $__init.ExitCode $__msg
        if (Test-Path -LiteralPath $__dshConfigPs1) {
            Assert-Equal $__dshCfgAfterInstall (Get-DshFileStamp $__dshConfigPs1) `
                'Initialization 不得修改已有的 DshLauncherDaemon_Config.ps1（完成标准 #10：哈希 + 大小 + mtime 全不变）'
        }
    }

    # 4c) Fixed 是唯一会整体覆盖配置的入口，且必须先备份。
    # 先故意改坏一个值（PORT -> 3999），跑 Fixed -Fix 1，必须被模板值覆盖 + 留下 .bak。
    $__dshFixed = [System.IO.Path]::Combine($__dshRepo, 'scripts\Fixed.ps1')
    $__dshFixedExists = Test-Path -LiteralPath $__dshFixed -PathType Leaf
    Assert-True $__dshFixedExists 'scripts\Fixed.ps1 必须存在'
    if ($__dshFixedExists -and (Test-Path -LiteralPath $__dshConfigPs1)) {
        $__cfgText2 = [System.IO.File]::ReadAllText($__dshConfigPs1, [System.Text.Encoding]::UTF8)
        $__tampered = [regex]::Replace($__cfgText2, '(\$CONFIG_PORT\s*=\s*)3080', '${1}3999')
        $__enc = New-Object System.Text.UTF8Encoding($true)
        $__tamperedBytes = $__enc.GetPreamble() + $__enc.GetBytes(($__tampered -replace "`r`n", "`n"))
        [System.IO.File]::WriteAllBytes($__dshConfigPs1, $__tamperedBytes)
        $__tamperedHash = (Get-FileHash -LiteralPath $__dshConfigPs1 -Algorithm SHA256).Hash
        Assert-True ($__tamperedHash -ne $__dshCfgAfterInstall.Split('|')[0]) '夹具自检：改坏后的配置哈希必须与原值不同（否则 Fixed 的断言无意义）'

        $__fargs = '-NoProfile -ExecutionPolicy Bypass -File "' + $__dshFixed + '" -Fix 1 -Root "' + $__dshDev + '"'
        $__fixedRun = Invoke-DshProcess -FilePath 'powershell.exe' -Arguments $__fargs
        $__msg = 'Fixed -Fix 1 必须成功（退出码 0）'
        if ($__fixedRun.ExitCode -ne 0) {
            $__tail = @($__fixedRun.Text -split "`r?`n" | Where-Object { $_.Trim() } | Select-Object -Last 6) -join ' / '
            $__msg += ' — 输出尾部: ' + $__tail
        }
        Assert-Equal 0 $__fixedRun.ExitCode $__msg

        $__fixedText = [System.IO.File]::ReadAllText($__dshConfigPs1, [System.Text.Encoding]::UTF8)
        Assert-True ($__fixedText -match '\$CONFIG_PORT\s*=\s*3080') 'Fixed 必须用默认模板整体覆盖配置（完成标准 #10：只有 Fixed 会覆盖）'
        Assert-True (-not ($__fixedText -match '\$CONFIG_PORT\s*=\s*3999')) 'Fixed 覆盖后不得残留被改坏的值'

        $__backupRoot = [System.IO.Path]::Combine($__dshDevData, '_backup')
        $__backups = @(Get-ChildItem -LiteralPath $__backupRoot -Recurse -File -Force -ErrorAction SilentlyContinue |
            Where-Object { $_.Name -like 'DshLauncherDaemon_Config.ps1.*.bak' })
        Assert-True ($__backups.Count -ge 1) 'Fixed 覆盖配置前必须备份到 <data>\_backup（完成标准 #10：先备份）'
    }

    # =======================================================================
    # 5. Review Focus #3：dev 跑完，真机 APPDATA 一个字节都没变
    # =======================================================================
    $__dshAfter = Get-DshFingerprint $__dshRealData
    Assert-Equal $__dshBefore $__dshAfter 'dev 运行（构建 / Install / Initialization / Fixed）不得改动真机 %APPDATA%\DshLauncher 的任何文件'

    # =======================================================================
    # 6. Review Focus #1：整个 dev 树搬到别处后仍可用
    # =======================================================================
    $__dshDaemonExe = [System.IO.Path]::Combine($__dshDev, 'daemon\DshLauncherDaemon.exe')
    $__dshDaemonExists = Test-Path -LiteralPath $__dshDaemonExe -PathType Leaf
    Assert-True $__dshDaemonExists 'dev 树的 daemon exe 必须存在（搬运测试需要它）'
    if ($__dshDaemonExists) {
        $__dshMoved = [System.IO.Path]::Combine($env:TEMP, 'dsh-e2e-moved-' + [guid]::NewGuid().ToString('N'))
        Copy-Item -LiteralPath $__dshDev -Destination $__dshMoved -Recurse -Force
        [void]$__dshTemp.Add($__dshMoved)

        # 6a) daemon 的 -PrintPaths：14 个字段必须全部指向新位置
        $__outJson = [System.IO.Path]::Combine($env:TEMP, 'dsh-e2e-paths-' + [guid]::NewGuid().ToString('N') + '.json')
        [void]$__dshTemp.Add($__outJson)
        $__movedDaemon = [System.IO.Path]::Combine($__dshMoved, 'daemon\DshLauncherDaemon.exe')
        $__mp = Invoke-DshProcess -FilePath $__movedDaemon -Arguments ('-PrintPaths -OutFile "' + $__outJson + '"')
        Assert-Equal 0 $__mp.ExitCode '搬走后的 daemon -PrintPaths 必须成功退出'
        Assert-FileExists $__outJson '搬走后的 daemon 必须按 -OutFile 产出 JSON'
        if (Test-Path -LiteralPath $__outJson) {
            $__pj = $null
            try { $__pj = Get-Content -LiteralPath $__outJson -Raw -Encoding UTF8 | ConvertFrom-Json } catch { }
            Assert-True ($null -ne $__pj) '搬走后 -PrintPaths 的输出必须是合法 JSON'
            if ($null -ne $__pj) {
                $__actualFields = @($__pj.PSObject.Properties.Name)
                Assert-Equal 14 $__actualFields.Count '搬走后 -PrintPaths 必须恰好 14 个字段（§1.2）'
                foreach ($__f in @('InstallRoot', 'DataDir', 'LogDir', 'LauncherDir', 'DaemonDir', 'ConfigHostDir',
                                   'DaemonExe', 'TrayExe', 'ConfigHostExe', 'DaemonConfig', 'TrayJson',
                                   'DefaultsJson', 'InstallJson', 'BackupDir')) {
                    Assert-True ($__actualFields -contains $__f) ('搬走后 -PrintPaths 缺字段 ' + $__f)
                }
                Assert-Equal $__dshMoved ([string]$__pj.InstallRoot) '搬走后 InstallRoot 必须跟着走'
                # 防恒真：新根必须真的不等于原 dev 根，否则上面的断言等于拿同一个值跟自己比
                Assert-True (([string]$__pj.InstallRoot) -ne $__dshDev) '防恒真：搬走后 InstallRoot 不得仍是原 dev 根'
                Assert-Equal ([System.IO.Path]::Combine($__dshMoved, 'data')) ([string]$__pj.DataDir) '搬走后 DataDir 必须跟着走（<新根>\data）'
                Assert-Equal ([System.IO.Path]::Combine($__dshMoved, 'daemon')) ([string]$__pj.DaemonDir) '搬走后 DaemonDir 必须跟着走'
            }
        }

        # 6b) 托盘 JSON 里是相对路径：搬到别处后仍解析到新位置
        $__movedJson = [System.IO.Path]::Combine($__dshMoved, 'data\DshLauncher.json')
        Assert-FileExists $__movedJson '搬走的树里必须有 DshLauncher.json'
        if (Test-Path -LiteralPath $__movedJson) {
            $__movedJsonText = [System.IO.File]::ReadAllText($__movedJson, [System.Text.Encoding]::UTF8)
            Assert-True ($__movedJsonText -match '"daemonExe"\s*:\s*"daemon\\\\DshLauncherDaemon\.exe"') `
                '托盘 JSON 必须写相对安装根的相对路径（搬走仍有效）'
        }

        # 6c) 配置窗口也跟得上（完成标准 #5 要求 daemon / 托盘 / 配置窗口三者）
        $__movedHost = [System.IO.Path]::Combine($__dshMoved, 'confighost\DshConfigHost.exe')
        $__movedHostExists = Test-Path -LiteralPath $__movedHost -PathType Leaf
        Assert-True $__movedHostExists '搬走的树里必须有 confighost\DshConfigHost.exe'
        if ($__movedHostExists) {
            $__hp = Invoke-DshProcess -FilePath $__movedHost -Arguments '--print-env'
            Assert-Equal 0 $__hp.ExitCode '搬走后的 DshConfigHost --print-env 必须成功退出'
            Assert-Contains $__hp.Text ('installRoot=' + $__dshMoved) '搬走后配置窗口的 installRoot 必须跟着走'
            Assert-Contains $__hp.Text ('dataDir=' + [System.IO.Path]::Combine($__dshMoved, 'data')) '搬走后配置窗口的 dataDir 必须跟着走'
        }
    }
} finally {
    # 只删本测试自己建的东西；真机数据目录里有真实文件时绝不碰。
    if ($__dshSentinelCreated -and $__dshSentinel -and (Test-Path -LiteralPath $__dshSentinel)) {
        Remove-Item -LiteralPath $__dshSentinel -Force -ErrorAction SilentlyContinue
    }
    # 目录只在「本次测试自己创建的、且现在已空」时才删 —— 用户原本就有的空目录不动。
    if ($__dshDataDirCreated -and (Test-Path -LiteralPath $__dshRealData) -and
        (@(Get-ChildItem -LiteralPath $__dshRealData -Force -ErrorAction SilentlyContinue).Count -eq 0)) {
        Remove-Item -LiteralPath $__dshRealData -Force -ErrorAction SilentlyContinue
    }
    if ($null -ne $__dshSavedEnv) { $env:DSH_LAUNCHER_DATA = $__dshSavedEnv }
    else { Remove-Item Env:\DSH_LAUNCHER_DATA -ErrorAction SilentlyContinue }
    foreach ($__d in $__dshTemp) { Remove-TestDir $__d }
}
