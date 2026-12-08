#     Installer.Tests.ps1 - Install.exe 的端到端静默安装测试
#
#     验证三件事：
#       1. 静默安装后**只落盘被勾选的组件**，且 install.json 的 components 与之一致
#       2. 安装根里有 Install.exe 与 uninstall.exe，**没有** scripts\、**没有** data\
#       3. 从**别处**再启动 Install.exe，能识别出既有安装（日志里出现 DSHSTATE=REPAIR）
#
#     隔离：把 %APPDATA% 与 %LOCALAPPDATA% 都重定向到临时目录，
#     所以安装器读写的"数据目录"落在临时目录里，真机 APPDATA 一个字节都不碰。
#     /TASKS="!startmenu,!desktopicon" 用来不建开始菜单/桌面快捷方式
#     （{group} 走 CSIDL，不受环境变量重定向影响）。

. (Join-Path $PSScriptRoot 'TestFramework.ps1')

$__dshRepo  = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
$__dshSetup = [System.IO.Path]::Combine($__dshRepo, 'dist\installer\Install.exe')

# 没编译过就先编（这会组装发行树 + iscc 编译，比较慢）
if (-not (Test-Path -LiteralPath $__dshSetup)) {
    & powershell -NoProfile -ExecutionPolicy Bypass -File ([System.IO.Path]::Combine($__dshRepo, 'build\Build-Release.ps1')) 2>&1 | Out-Null
}
Assert-FileExists $__dshSetup 'Install.exe 必须存在（先跑 build\Build-Release.ps1）'

$__dshT = New-TestDir -Prefix 'dsh-installer'
$__dshOldAppData = $env:APPDATA
$__dshOldLocal   = $env:LOCALAPPDATA
$__dshRealData   = [System.IO.Path]::Combine($env:APPDATA, 'DshLauncher')
$__dshRealBefore = if (Test-Path -LiteralPath $__dshRealData) {
    @(Get-ChildItem -LiteralPath $__dshRealData -Recurse -File -Force -ErrorAction SilentlyContinue).Count
} else { -1 }

try {
    # 把数据目录重定向到临时目录，绝不碰真机 APPDATA
    $env:APPDATA      = [System.IO.Path]::Combine($__dshT, 'AppData\Roaming')
    $env:LOCALAPPDATA = [System.IO.Path]::Combine($__dshT, 'AppData\Local')
    New-Item -ItemType Directory -Force -Path $env:APPDATA | Out-Null
    New-Item -ItemType Directory -Force -Path $env:LOCALAPPDATA | Out-Null

    $__dshApp = [System.IO.Path]::Combine($__dshT, 'app')
    $__dshLog = [System.IO.Path]::Combine($__dshT, 'install.log')

    # ---- 1. 静默安装：只勾 launcher + daemon ----
    $__dshProc = Start-Process -FilePath $__dshSetup -PassThru -Wait -ArgumentList @(
        '/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART',
        "/DIR=$__dshApp",
        '/COMPONENTS=launcher,daemon',
        '/TASKS=!startmenu,!desktopicon',
        "/LOG=$__dshLog"
    )
    Assert-Equal 0 $__dshProc.ExitCode '静默安装必须成功退出'

    # 只落盘被勾的组件
    Assert-FileExists ([System.IO.Path]::Combine($__dshApp, 'launcher\DshLauncher.exe')) 'launcher 必须装上'
    Assert-FileExists ([System.IO.Path]::Combine($__dshApp, 'daemon\DshLauncherDaemon.exe')) 'daemon 必须装上'
    Assert-True (-not (Test-Path -LiteralPath ([System.IO.Path]::Combine($__dshApp, 'confighost')))) '没勾的 confighost 不该出现'
    Assert-True (-not (Test-Path -LiteralPath ([System.IO.Path]::Combine($__dshApp, 'plugins')))) '没勾的 plugins 不该出现'

    # 安装根的构成
    Assert-FileExists ([System.IO.Path]::Combine($__dshApp, 'Install.exe')) '安装根里必须有 Install.exe'
    Assert-FileExists ([System.IO.Path]::Combine($__dshApp, 'uninstall.exe')) '安装根里必须有 uninstall.exe'
    Assert-True (-not (Test-Path -LiteralPath ([System.IO.Path]::Combine($__dshApp, 'scripts')))) '安装根里不得有 scripts\'
    Assert-True (-not (Test-Path -LiteralPath ([System.IO.Path]::Combine($__dshApp, 'data')))) '安装根里不得有 data\'

    # install.json 落在数据目录，components 与实际一致
    $__dshIj = [System.IO.Path]::Combine($env:APPDATA, 'DshLauncher\install.json')
    Assert-FileExists $__dshIj 'install.json 必须写在数据目录'
    if (Test-Path -LiteralPath $__dshIj) {
        $__dshJ = Get-Content -LiteralPath $__dshIj -Raw | ConvertFrom-Json
        Assert-Equal $__dshApp $__dshJ.installRoot 'installRoot 必须是本次安装目录'
        Assert-Equal 2 @($__dshJ.components).Count 'components 必须只有被勾的两个'
        $__dshComp = @($__dshJ.components) -join ','
        Assert-Contains $__dshComp 'launcher' 'components 必须含 launcher'
        Assert-Contains $__dshComp 'daemon' 'components 必须含 daemon'
        Assert-True ($__dshComp -notmatch 'confighost') 'components 不得含 confighost'
    }

    # ---- 2. 从别处再启动，必须识别出既有安装 ----
    $__dshElsewhere = [System.IO.Path]::Combine($__dshT, 'elsewhere')
    New-Item -ItemType Directory -Force -Path $__dshElsewhere | Out-Null
    Copy-Item -LiteralPath $__dshSetup -Destination ([System.IO.Path]::Combine($__dshElsewhere, 'Install.exe')) -Force

    $__dshLog2 = [System.IO.Path]::Combine($__dshT, 'repair.log')
    $__dshProc2 = Start-Process -FilePath ([System.IO.Path]::Combine($__dshElsewhere, 'Install.exe')) -PassThru -Wait -ArgumentList @(
        '/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART',
        "/DIR=$__dshApp",
        '/COMPONENTS=launcher,daemon',
        '/TASKS=!startmenu,!desktopicon',
        "/LOG=$__dshLog2"
    )
    Assert-Equal 0 $__dshProc2.ExitCode '第二次静默安装必须成功'

    Assert-FileExists $__dshLog2 '第二次安装必须产出日志'
    if (Test-Path -LiteralPath $__dshLog2) {
        $__dshLog2Txt = Get-Content -LiteralPath $__dshLog2 -Raw
        Assert-Contains $__dshLog2Txt 'DSHSTATE=REPAIR' '必须识别出既有安装（日志里要有 DSHSTATE=REPAIR）'
        Assert-Contains $__dshLog2Txt $__dshApp '日志里必须写出既有安装根'
    }

    # ---- 3. 真机 APPDATA 一个字节都不能被碰 ----
    $__dshRealAfter = if (Test-Path -LiteralPath $__dshRealData) {
        @(Get-ChildItem -LiteralPath $__dshRealData -Recurse -File -Force -ErrorAction SilentlyContinue).Count
    } else { -1 }
    Assert-Equal $__dshRealBefore $__dshRealAfter '真机 APPDATA 的文件数不得变化'
}
finally {
    $env:APPDATA      = $__dshOldAppData
    $env:LOCALAPPDATA = $__dshOldLocal

    # 清掉测试写进 HKCU 的「程序和功能」条目
    $__dshArk = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall'
    if (Test-Path -LiteralPath $__dshArk) {
        foreach ($__dshK in @(Get-ChildItem -LiteralPath $__dshArk -ErrorAction SilentlyContinue)) {
            $__dshUs = $null
            try {
                $__dshUs = (Get-ItemProperty -LiteralPath $__dshK.PSPath -Name 'UninstallString' -ErrorAction SilentlyContinue).UninstallString
            } catch { $__dshUs = $null }
            if ($__dshUs -and $__dshUs.IndexOf($__dshApp, [System.StringComparison]::OrdinalIgnoreCase) -ge 0) {
                Remove-Item -LiteralPath $__dshK.PSPath -Recurse -Force -ErrorAction SilentlyContinue
            }
        }
    }
    Remove-TestDir $__dshT
}
