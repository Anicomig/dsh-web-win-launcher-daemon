# scripts/tests/BuildRelease.Tests.ps1
# Task 3：组件清单与发行组装器。
#
# 约定（interfaces.md §0.5）：任何「先断言某个文件存在再调用它」的地方都必须
# 显式 Test-Path + Assert-True 守卫，并用 if (...) { } 包住后续调用。
# 否则 `& <不存在的脚本>` 抛 CommandNotFoundException 会**中止 try 块却不记录失败**，
# 红灯假绿。

. (Join-Path $PSScriptRoot 'TestFramework.ps1')

$repo = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path

$assembler = Join-Path $repo 'build\Build-Release.ps1'
$manifest  = Join-Path $repo 'build\components.json'

# ---------------------------------------------------------------------------
# 守卫：发行组装器必须存在。不存在就直接停在这里（红灯必须来自断言失败，
# 不能来自「调用不存在的脚本」的异常）。
# ---------------------------------------------------------------------------
$assemblerExists = Test-Path -LiteralPath $assembler -PathType Leaf
Assert-True $assemblerExists 'build\Build-Release.ps1 必须存在'
if (-not $assemblerExists) { return }

# ---------------------------------------------------------------------------
# 组件清单 build\components.json —— 结构与字段名见 interfaces.md §1.4
# ---------------------------------------------------------------------------
$manifestExists = Test-Path -LiteralPath $manifest -PathType Leaf
Assert-True $manifestExists 'build\components.json 必须存在'
if (-not $manifestExists) { return }

$manifestRaw = Get-Content -LiteralPath $manifest -Raw
$m = $null
try { $m = $manifestRaw | ConvertFrom-Json } catch { }
Assert-True ($null -ne $m) 'components.json 必须是合法 JSON'
if ($null -eq $m) { return }

Assert-Equal '0.3.0' ([string]$m.version) '清单 version 必须是当前版本 0.3.0'
Assert-Equal '{D5A7E2C1-4B93-4F08-9E6D-3A1B7C5D8E24}' ([string]$m.appId) '清单 appId 必须是固定的 GUID（Inno 靠它识别已安装）'

$comps = @($m.components)
Assert-Equal 4 $comps.Count '清单必须有 4 个组件'
$compIds = @($comps | ForEach-Object { [string]$_.id })
foreach ($id in @('launcher', 'confighost', 'daemon', 'plugins')) {
    Assert-True ($compIds -contains $id) ('清单必须含组件 ' + $id)
}
# 字段名必须是 defaultSelected（不是 optional）
foreach ($c in $comps) {
    Assert-True ($null -ne $c.PSObject.Properties['defaultSelected']) ('组件 ' + $c.id + ' 必须有 defaultSelected 字段')
    Assert-True ($null -eq $c.PSObject.Properties['optional']) ('组件 ' + $c.id + ' 不得用 optional 字段')
    Assert-True ($null -ne $c.PSObject.Properties['runtime']) ('组件 ' + $c.id + ' 必须有 runtime 字段')
}
$confighostComp = @($comps | Where-Object { $_.id -eq 'confighost' })[0]
$confRuntime = @($confighostComp.runtime)
$confDlls = @($confRuntime | Where-Object { $_ -like '*.dll' })
# T2 实测：dev 树的 confighost 恰好 6 个 dll（§1.3 的「7」是笔误，§1.4 的名单是对的）
Assert-Equal 6 $confDlls.Count 'confighost.runtime 必须列 6 个 dll'
foreach ($d in @('WebView2Loader.dll', 'D3DCompiler_47_cor3.dll', 'PenImc_cor3.dll',
                 'PresentationNative_cor3.dll', 'vcruntime140_cor3.dll', 'wpfgfx_cor3.dll')) {
    Assert-True ($confDlls -contains $d) ('confighost.runtime 必须含 ' + $d)
}
Assert-True ($confRuntime -contains 'wwwroot/') 'confighost.runtime 必须含 wwwroot/'
Assert-True ($confRuntime -contains 'default-config.ps1') 'confighost.runtime 必须含 default-config.ps1'
# plugins 默认不勾选
$pluginsComp = @($comps | Where-Object { $_.id -eq 'plugins' })[0]
Assert-Equal $false ([bool]$pluginsComp.defaultSelected) 'plugins 组件的 defaultSelected 必须是 false'

# ---------------------------------------------------------------------------
# 组装：临时根目录下放 release\ 与 release-meta\ 两棵（保持 <Out>\..\release-meta 的语义）。
# 注意不能直接用 %TEMP%\<guid> 当 -Out：那样 release-meta 会落到共享的 %TEMP%\release-meta，
# 既不隔离也不清理。
# ---------------------------------------------------------------------------
$tmpRoot = Join-Path $env:TEMP ('dsh-rel-' + [guid]::NewGuid().ToString('N'))
$out = Join-Path $tmpRoot 'release'
$metaDir = Join-Path $tmpRoot 'release-meta'
New-Item -ItemType Directory -Force -Path $tmpRoot | Out-Null

try {
    # 前置：发行树是从 dev 树的构建产物组装的，所以先确保 dev 树存在。
    # 全新 clone / CI 上 dist\dev-install\ 是空的 —— 不先构建，这个测试永远红。
    foreach ($b in @('src\launcher\build.cmd', 'src\confighost\build.cmd', 'src\daemon\build.cmd')) {
        $cmd = Join-Path $repo $b
        $cmdExists = Test-Path -LiteralPath $cmd -PathType Leaf
        Assert-True $cmdExists ('构建脚本必须存在: ' + $b)
        if (-not $cmdExists) { continue }
        & cmd /c "`"$cmd`""
        Assert-Equal 0 $LASTEXITCODE ('构建失败: ' + $b)
    }

    # dev 树的三个产物必须在（组装器直接从这里取）
    foreach ($p in @('dist\dev-install\launcher\DshLauncher.exe',
                     'dist\dev-install\confighost\DshConfigHost.exe',
                     'dist\dev-install\daemon\DshLauncherDaemon.exe')) {
        Assert-True (Test-Path -LiteralPath (Join-Path $repo $p)) ('dev 树必须含 ' + $p)
    }

    # -----------------------------------------------------------------------
    # 组装（默认版本 + -SkipPlugins）
    # -----------------------------------------------------------------------
    & $assembler -Out $out -SkipPlugins *>&1 | Out-Null
    Assert-Equal 0 $LASTEXITCODE 'Build-Release.ps1 必须成功退出'

    # 发行树的结构
    foreach ($p in @('launcher\DshLauncher.exe',
                     'launcher\LaunchDshLauncherDaemon.vbs',
                     'confighost\DshConfigHost.exe',
                     'confighost\wwwroot\index.html',
                     'confighost\default-config.ps1',
                     'confighost\WebView2Loader.dll',
                     'daemon\DshLauncherDaemon.exe',
                     'daemon\DshLauncherDaemon.ps1',
                     'log')) {
        Assert-True (Test-Path -LiteralPath (Join-Path $out $p)) ('发行树必须含 ' + $p)
    }
    # -SkipPlugins 时不得有 plugins\
    Assert-True (-not (Test-Path -LiteralPath (Join-Path $out 'plugins'))) '-SkipPlugins 时发行树不得含 plugins\'

    # 安装期生成的 .lnk **不得**进发行树（interfaces.md §0.9）。
    # 开发机跑过一次 Install / E2E 之后，dev 树的 launcher\ 里就会有这两个 .lnk，
    # 且它们内部是绝对路径（Windows 快捷方式格式强制）。组装器若照「先 dev 树后源码树」
    # 的普通顺序复制，发行树会带上指向开发者机器的死链 —— 装到用户机器上必然打不开。
    # 所以 launcher\ 里只允许 exe + vbs。
    foreach ($m in @('LaunchDshLauncher.lnk', 'LaunchDshLauncherDaemon.lnk')) {
        Assert-FileNotExists (Join-Path $out ('launcher\' + $m)) ('发行树不得含安装期生成的 launcher\' + $m + '（§0.9）')
    }
    $relLauncherFiles = @(Get-ChildItem -LiteralPath (Join-Path $out 'launcher') -File -Force -ErrorAction SilentlyContinue |
        ForEach-Object { $_.Name } | Sort-Object)
    Assert-Equal 'DshLauncher.exe,LaunchDshLauncherDaemon.vbs' ($relLauncherFiles -join ',') `
        '发行树的 launcher\ 必须恰好是 exe + vbs（§0.9：两个自启 .lnk 是安装期生成的）'

    # 硬约束 R1：发行树**不得**有 data\ 目录 —— 它的存在就是「这是 dev 树」的标记
    Assert-True (-not (Test-Path -LiteralPath (Join-Path $out 'data'))) '发行树不得含 data\ 目录'
    Assert-True (-not (Test-Path -LiteralPath (Join-Path $out 'scripts'))) '发行树不得含 scripts\ 目录'
    Assert-True (-not (Test-Path -LiteralPath (Join-Path $out 'autostart'))) '发行树不得含 autostart\ 目录'

    # uninstall.exe：src\uninstaller 尚未建立（A4 才建）→ 必须有占位标记
    $uninstSrc = Join-Path $repo 'src\uninstaller'
    if (Test-Path -LiteralPath $uninstSrc -PathType Container) {
        Assert-True (Test-Path -LiteralPath (Join-Path $out 'uninstall.exe')) 'src\uninstaller 存在时必须产出 uninstall.exe'
    } else {
        Assert-True (Test-Path -LiteralPath (Join-Path $out 'uninstall.exe.placeholder')) 'src\uninstaller 缺失时必须写 uninstall.exe.placeholder'
    }

    # 版本注入的可验证形式：release-meta\version.txt + tray-build.cmd
    $verFile = Join-Path $metaDir 'version.txt'
    Assert-True (Test-Path -LiteralPath $verFile) '必须产出 release-meta\version.txt'
    if (Test-Path -LiteralPath $verFile) {
        Assert-Equal '0.3.0' (Get-Content -LiteralPath $verFile -Raw).Trim() 'version.txt 必须等于 manifest 版本'
    }
    $trayBuild = Join-Path $metaDir 'tray-build.cmd'
    Assert-True (Test-Path -LiteralPath $trayBuild) '必须产出 release-meta\tray-build.cmd'
    if (Test-Path -LiteralPath $trayBuild) {
        $trayRaw = Get-Content -LiteralPath $trayBuild -Raw
        Assert-Contains $trayRaw 'set VERSION=0.3.0.0' 'tray-build.cmd 必须含 4 段版本号'
        # .cmd 必须纯 ASCII（Global Constraints）
        $trayBytes = [System.IO.File]::ReadAllBytes($trayBuild)
        $hasHigh = $false
        foreach ($b in $trayBytes) { if ($b -gt 127) { $hasHigh = $true; break } }
        Assert-True (-not $hasHigh) 'release-meta\tray-build.cmd 必须保持纯 ASCII'
    }

    # daemon 版本注入：发行树里的脚本副本必须带清单版本
    $relDaemonPs1 = Join-Path $out 'daemon\DshLauncherDaemon.ps1'
    if (Test-Path -LiteralPath $relDaemonPs1) {
        Assert-Contains (Get-Content -LiteralPath $relDaemonPs1 -Raw) "`$script:DAEMON_VERSION = '0.3.0'" `
            '发行树的 daemon 脚本副本必须带 manifest 版本'
    }

    # -----------------------------------------------------------------------
    # 版本注入不得改源码树：用 -Version 9.9.9 再组装一次，源码树必须仍是 0.3.0
    # -----------------------------------------------------------------------
    # 单独的父目录，否则两棵树的 release-meta 会互相覆盖
    $out2 = Join-Path $tmpRoot 'v2\release'
    & $assembler -Out $out2 -SkipPlugins -Version '9.9.9' *>&1 | Out-Null
    Assert-Equal 0 $LASTEXITCODE 'Build-Release.ps1 -Version 9.9.9 必须成功退出'
    $relDaemonPs1V2 = Join-Path $out2 'daemon\DshLauncherDaemon.ps1'
    Assert-True (Test-Path -LiteralPath $relDaemonPs1V2) '第二个发行树必须有 daemon 脚本副本'
    if (Test-Path -LiteralPath $relDaemonPs1V2) {
        Assert-Contains (Get-Content -LiteralPath $relDaemonPs1V2 -Raw) "`$script:DAEMON_VERSION = '9.9.9'" `
            '-Version 必须注入到发行树副本'
    }
    $trayBuildV2 = Join-Path $tmpRoot 'v2\release-meta\tray-build.cmd'
    Assert-True (Test-Path -LiteralPath $trayBuildV2) '-Version 时也必须产出 release-meta\tray-build.cmd'
    if (Test-Path -LiteralPath $trayBuildV2) {
        Assert-Contains (Get-Content -LiteralPath $trayBuildV2 -Raw) 'set VERSION=9.9.9.0' '-Version 必须注入托盘 4 段版本号'
    }
    $srcDaemonPs1 = Join-Path $repo 'src\daemon\DshLauncherDaemon.ps1'
    Assert-Contains (Get-Content -LiteralPath $srcDaemonPs1 -Raw) "`$script:DAEMON_VERSION = '0.3.0'" `
        '版本注入不得改动源码树的 daemon 脚本'
} finally {
    Remove-Item -LiteralPath $tmpRoot -Recurse -Force -ErrorAction SilentlyContinue
}
