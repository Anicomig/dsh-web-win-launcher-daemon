<#
    Initialization.ps1 - 初始化（用于「安装文件夹被移动/复制之后」）

    目的
    ----
    把整个安装文件夹挪到新位置（或改了名）之后运行一次，让所有
    「写死了绝对路径」的东西重新指向新位置：

      1. 根目录 DshLauncher.lnk / DshLauncherDaemon.lnk（双击启动的入口）
      2. launcher\ 下两个自启源 .lnk（LaunchDshLauncher.lnk / LaunchDshLauncherDaemon.lnk）
      3. 启动文件夹里【已经存在】同名 .lnk 时，用新目录的版本覆盖；
         不存在就绝不新增 —— 是否开机自启由用户在配置窗口里决定
      4. 体检并报告

    **不再改 DshLauncher.json 的 daemonExe**：R2 之后它写的是相对安装根的相对路径，
    搬目录后自动跟随，不需要修（旧布局写绝对路径，才需要这一步）。

    不做什么
    --------
      - **不修改 DshLauncherDaemon_Config.ps1**。里面四项路径是
        「机器/用户相关」而不是「文件夹位置相关」，换机器请用 Install.cmd。
      - 不生成 defaults.json（它不含安装目录相关的路径，移动后仍然有效）
      - 不注册协议、不写注册表、不碰管理员权限

    参数
    ----
      -Root <p>        安装根。默认取本脚本所在 scripts\ 的上一级。
      -StartupDir <p>  启动文件夹。**仅供测试注入**。

    用法
    ----
    双击 ..\scripts\Initialization.cmd，或者：
        powershell -NoProfile -ExecutionPolicy Bypass -File scripts\Initialization.ps1
        powershell ... -File scripts\Initialization.ps1 -Root "D:\App"
#>

[CmdletBinding()]
param(
    [string] $Root,
    [string] $StartupDir,
    # 显式指定数据目录。不给则按 Get-DataDir 的 4 条优先级解析
    # （dev 树 <root>\data 存在时自动用它；发行版走 %APPDATA%\DshLauncher）。
    [string] $DataDir
)

$ErrorActionPreference = 'Stop'

. (Join-Path $PSScriptRoot '_Common.ps1')

try {
    Clear-Problems
    $root   = Get-InstallRoot -ScriptsDir $PSScriptRoot -Override $Root
    $layout = Get-Layout -Root $root -DataDir $DataDir

    Write-Host ''
    Write-Host '=====================================================' -ForegroundColor White
    Write-Host '  DSH Web Launcher Daemon - 初始化（移动目录后修复路径）' -ForegroundColor White
    Write-Host '=====================================================' -ForegroundColor White
    Write-Host ("   安装根目录: {0}" -f $layout.Root)    -ForegroundColor DarkGray
    Write-Host ("   数据目录:   {0}" -f $layout.DataDir) -ForegroundColor DarkGray

    Invoke-Initialization -Layout $layout -StartupDir $StartupDir

    Show-Summary -Layout $layout

    Write-Host ''
    Write-Host '提示：如果之后还要手动启动，直接运行:' -ForegroundColor DarkGray
    Write-Host ("   {0}" -f $layout.LauncherShortcut) -ForegroundColor DarkGray
    Write-Host '      改配置请托盘右键 →「配置」（DshConfigHost 窗口）' -ForegroundColor DarkGray
    Write-Host ''

    exit 0
}
catch {
    Write-Host ''
    Write-Host '初始化失败：' -ForegroundColor Red
    Write-Host ("   {0}" -f $_.Exception.Message) -ForegroundColor Red
    Write-Host ''
    exit 1
}
