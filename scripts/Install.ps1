<#
    Install.ps1 - 安装（发布版与 dev 树通用）

    做什么
    ------
      1. 定位安装根与数据目录（数据目录走 Get-DataDir 的四条优先级）
      2. 建数据目录
      3. 修正与「安装位置」相关的东西：DshLauncher.json 的 daemonExe（相对路径）、
         根目录 2 个 .lnk、launcher\ 下 2 个自启源 .lnk
      4. 启动文件夹里【已有】同名 .lnk 时，用新目录的版本覆盖它；
         没有就什么都不加（不会擅自往启动文件夹塞东西）
      5. 创建 log 目录
      6. 由 confighost\default-config.ps1 推导并写入 <data>\defaults.json
         （DshConfigHost 的「恢复默认」用它）
      7. 写 <data>\install.json（安装记录，Inno 的三态检测靠它）
      8. 做一次完整数据校验并报告

    不做什么
    --------
      - **不修改 DshLauncherDaemon_Config.ps1**（文件不存在时才从模板生成一次）。
        改配置只有两条路：用户直接编辑该文件，或在 DshConfigHost 窗口里改。
        整体重置是 Fixed.cmd 的职责。
      - 不注册任何协议、不写注册表（DshConfigHost 是本地程序，不需要）
      - 不申请管理员权限，不会弹 UAC

    参数
    ----
      -Root <p>        安装根。默认取本脚本所在 scripts\ 的上一级。
      -DataDir <p>     数据目录。默认走 Get-DataDir（发行版 = %APPDATA%\DshLauncher，
                       dev 树 = <root>\data）。**给了就创建它**。
                       发行安装器（Inno）调用时**不传**这个参数。
      -Version <v>     版本号，写进 install.json。发行安装器的 [Run] 段把
                       {#AppVersion} 传进来；dev 初始化不传，脚本自己从
                       build\components.json 读；都拿不到就写 0.0.0-unknown。
      -StartupDir <p>  启动文件夹。**仅供测试注入**：默认写真实的用户启动文件夹，
                       E2E 测试必须传一个临时目录，否则会往用户启动文件夹里塞 .lnk。

    用法
    ----
    双击 ..\scripts\Install.cmd，或者：
        powershell -NoProfile -ExecutionPolicy Bypass -File scripts\Install.ps1
        powershell ... -File scripts\Install.ps1 -Root "D:\App"
        powershell ... -File scripts\Install.ps1 -Root <dev树> -DataDir <dev树>\data -StartupDir <临时目录>
#>

[CmdletBinding()]
param(
    [string] $Root,
    [string] $DataDir,
    [string] $Version,
    [string] $StartupDir
)

$ErrorActionPreference = 'Stop'

. (Join-Path $PSScriptRoot '_Common.ps1')

try {
    Clear-Problems
    $root   = Get-InstallRoot -ScriptsDir $PSScriptRoot -Override $Root
    $data   = Get-DataDir -InstallRoot $root -Override $DataDir
    $layout = Get-Layout -Root $root -DataDir $data

    Write-Host ''
    Write-Host '=====================================================' -ForegroundColor White
    Write-Host '  DSH Web Launcher Daemon - 安装' -ForegroundColor White
    Write-Host '=====================================================' -ForegroundColor White
    Write-Host ("   安装根目录: {0}" -f $layout.Root)    -ForegroundColor DarkGray
    Write-Host ("   数据目录:   {0}" -f $layout.DataDir) -ForegroundColor DarkGray

    # 数据目录：发行版是 %APPDATA%\DshLauncher（可能还没建）；dev 树是 <root>\data
    # （Get-DataDir 的规则 3 要求它**已存在**才认，所以这里必须建出来）。
    if (-not (Test-Path -LiteralPath $data -PathType Container)) {
        New-Item -ItemType Directory -Force -Path $data | Out-Null
        Write-Host ("   已创建数据目录: {0}" -f $data) -ForegroundColor Green
    }

    Invoke-Initialization -Layout $layout -StartupDir $StartupDir

    # defaults.json：只依赖默认模板与本机探测，不碰运行时配置
    [void](Write-DefaultsJsonFromTemplate -Layout $layout)

    # ---- install.json：安装记录 ----
    #
    # 写的位置必须在体检之前 —— 体检报 FAIL 也要留下安装记录，
    # 否则「装了但没记录」，Inno 的三态检测会误判成「没装」。
    #
    # 版本号来源（按优先级）：
    #   1. -Version 参数（发行安装器走这条）
    #   2. <repo>\build\components.json 的 version（dev 初始化走这条）
    #   3. 0.0.0-unknown + WARN
    # build\components.json 只存在于源码树，用户机器上没有，所以 1 是发行版唯一来源。
    $ver = $Version
    if (-not $ver) {
        $manifest = [System.IO.Path]::Combine((Split-Path -Parent $PSScriptRoot), 'build\components.json')
        if (Test-Path -LiteralPath $manifest -PathType Leaf) {
            try { $ver = (Get-Content -LiteralPath $manifest -Raw -Encoding UTF8 | ConvertFrom-Json).version } catch { $ver = $null }
        }
    }
    if (-not $ver) {
        $ver = '0.0.0-unknown'
        Write-Host '   [WARN] 取不到版本号（无 -Version，且找不到 build\components.json）' -ForegroundColor Yellow
    }

    # components 按**实际存在**的组件入口文件判定，与 Test-InstallIntegrity 同一套判定
    # （R3：不读清单 —— 用户机器上没有清单）。
    $comps = @()
    if (Test-Path -LiteralPath $layout.TrayExe       -PathType Leaf) { $comps += 'launcher' }
    if (Test-Path -LiteralPath $layout.ConfigHostExe -PathType Leaf) { $comps += 'confighost' }
    if (Test-Path -LiteralPath $layout.DaemonExe     -PathType Leaf) { $comps += 'daemon' }
    if (Test-Path -LiteralPath ([System.IO.Path]::Combine($layout.PluginsDir, 'dsh-get-token-url')) -PathType Container) {
        $comps += 'plugins'
    }

    $installRecord = [ordered]@{
        installRoot = $layout.Root
        version     = $ver
        components  = @($comps)
        installedAt = (Get-Date).ToString('o')
    }
    Write-Utf8NoBom -Path $layout.InstallJson -Text ($installRecord | ConvertTo-Json -Depth 3)
    Write-Host ("   [安装记录] install.json ............... version={0}, components={1}" -f $ver, (($comps -join ', '))) -ForegroundColor Green

    Show-Summary -Layout $layout

    $r  = Show-Integrity -Layout $layout
    $nf = @($r | Where-Object { $_.Level -eq 'FAIL' }).Count

    Write-Host ''
    Write-Host '下一步:' -ForegroundColor White
    Write-Host ("   1. 双击启动托盘: {0}" -f $layout.LauncherShortcut) -ForegroundColor Gray
    Write-Host ("      （或者直接运行 {0}）" -f $layout.TrayExe) -ForegroundColor DarkGray
    Write-Host      '      托盘图标在通知区（可能在折叠的 ^ 里），右键就是菜单' -ForegroundColor DarkGray
    Write-Host      '   2. 改配置：托盘右键 →「配置」，打开 DshConfigHost 窗口' -ForegroundColor Gray
    Write-Host ("      也可以直接编辑 {0}（改完需重启守护进程）" -f $layout.ConfigPs1) -ForegroundColor DarkGray
    Write-Host      '   3. 需要开机自启：在配置窗口的「开机启动」里拨开关' -ForegroundColor Gray
    Write-Host      '      改坏了想恢复：运行 Fixed.cmd' -ForegroundColor Gray

    # 插件需要注册进 DSH 才生效，安装器不代劳（spec §7.2 第 5 步）
    $pluginDir = [System.IO.Path]::Combine($layout.PluginsDir, 'dsh-get-token-url')
    if (Test-Path -LiteralPath $pluginDir -PathType Container) {
        Write-Host ''
        Write-Host '   插件已就位，但需要注册进 DSH 才生效。执行：' -ForegroundColor White
        Write-Host ("      dsh plugin add `"{0}`"" -f $pluginDir) -ForegroundColor Gray
    }

    if ($script:Problems.Count -gt 0) {
        Write-Host ''
        Write-Host '注意：' -ForegroundColor Yellow
        foreach ($p in $script:Problems) { Write-Host ("   - {0}" -f $p) -ForegroundColor Yellow }
    }
    Write-Host ''

    if ($nf -gt 0) { exit 1 }
    exit 0
}
catch {
    Write-Host ''
    Write-Host '安装失败：' -ForegroundColor Red
    Write-Host ("   {0}" -f $_.Exception.Message) -ForegroundColor Red
    Write-Host ''
    exit 1
}
