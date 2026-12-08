#     _Common.ps1 - Install / Initialization / uninstall / Fixed 共用的函数库
#
#     这个文件不直接运行，由同目录下四个脚本用 dot-source 载入。
#
#     职责边界（重要）：
#       - Install / Initialization 都**不修改** DshLauncherDaemon_Config.ps1。
#         改配置只有两条路：用户手改，或在 DshConfigHost 窗口里改。
#       - 只有 Fixed.cmd 会整体覆盖那个文件（先备份）。
#
#     设计要点
#     --------
#     1. 所有路径都从「脚本自身位置」推导（调用方传 $PSScriptRoot 进来），
#        因此整个文件夹可以随便移动或改名。
#     2. 写文件一律用 UTF-8：JSON 写「无 BOM」（托盘解析器按无 BOM 读），
#        Config.ps1 写「带 BOM」（Windows PowerShell 5.1 读中文必须带 BOM）。
#     3. 任何一步失败都不静默：收集到 $script:Problems 里，最后统一汇报。

Set-StrictMode -Version 2.0

# 文件名常量
$script:DaemonExeName = 'DshLauncherDaemon.exe'
$script:ConfigPs1Name = 'DshLauncherDaemon_Config.ps1'
$script:JsonName      = 'DshLauncher.json'
$script:ShortcutName  = 'LaunchDshLauncherDaemon.lnk'   # 守护进程自启（经 VBS 静默启动）
$script:TrayShortcutName = 'LaunchDshLauncher.lnk'      # 托盘自启（直接指 exe）
# 安装根目录里的「手动启动托盘」快捷方式，始终存在
$script:LauncherShortcutName = 'DshLauncher.lnk'
# 安装根目录里的「手动启动守护进程」快捷方式，始终存在
$script:DaemonShortcutName = 'DshLauncherDaemon.lnk'
$script:ConfigHostExeName = 'DshConfigHost.exe'
$script:VbsName       = 'LaunchDshLauncherDaemon.vbs'
$script:DefaultPort   = 3080

$script:Problems = New-Object System.Collections.ArrayList

function Add-Problem {
    param([string] $Message)
    [void]$script:Problems.Add($Message)
}

function Get-Problems {
    # 逗号运算符阻止 PowerShell 展平集合：空 ArrayList 直接 return 会变成 $null。
    return ,$script:Problems
}

function Clear-Problems {
    $script:Problems.Clear()
}

# --------------------------------------------------------------------------
# 路径推导
# --------------------------------------------------------------------------

# 安装根目录 = scripts 文件夹的上一级。
#
# 调用方必须把 scripts 目录传进来（用 $PSScriptRoot）：在函数内部
# $MyInvocation.MyCommand 指向的是「函数」而不是「脚本」，拿不到 .Path。
function Get-InstallRoot {
    param(
        [Parameter(Mandatory=$true)][string] $ScriptsDir,
        [string] $Override
    )

    if ($Override) {
        if (-not (Test-Path -LiteralPath $Override)) {
            throw "指定的根目录不存在: $Override"
        }
        return (Resolve-Path -LiteralPath $Override).Path.TrimEnd('\')
    }

    if (-not (Test-Path -LiteralPath $ScriptsDir)) {
        throw "找不到 scripts 目录: $ScriptsDir"
    }

    $scriptsFull = (Resolve-Path -LiteralPath $ScriptsDir).Path.TrimEnd('\')
    return (Split-Path -Parent $scriptsFull).TrimEnd('\')
}

# 托盘 EXE 恒在 <root>\launcher\DshLauncher.exe。
#
# 旧版本这里还有一条「dist\ 回退」分支（源码树 <Root>\DshLauncher\dist\），
# 新布局下源码树不再假装自己是安装目录：三条 build.cmd 一律把产物放进
# dist\dev-install\<组件>\，而 dist\dev-install\ 本身就是与发行树同构的安装根。
# 双形态分支正是本次重构要消灭的东西（spec §5.5），所以回退已删除。
function Resolve-TrayExe {
    param([Parameter(Mandatory=$true)][string] $TrayDir)

    return [System.IO.Path]::Combine($TrayDir, 'DshLauncher.exe')
}


# 写 ConfigHost\defaults.json —— 给配置窗口的「恢复默认」按钮用。
#
# 页面点了「恢复默认」后，会把这里给出的**建议默认配置**填进表单，
# 由用户确认后再点「保存」写盘 —— 绝不直接覆盖 Config.ps1。
#
# 值与「Install.cmd」用的是同一套探测逻辑（Find-NodeExe / Find-DshCli、
# 用户目录下的 .dsh 与 Documents\workspace、默认端口），保证两边一致。
#
# 与 paths.js 一样：这个文件是**机器相关**的，同步到发布副本时会被跳过，
# 由目标机自己的初始化脚本生成。
# 生成 ConfigHost\defaults.json —— 供 DshConfigHost 的「恢复默认」读取。
#
# 与旧的 Write-DefaultsJs 是同一份数据源（Find-NodeExe / Find-DshCli /
# $script:DefaultPort），只是输出格式从 JS 常量改成纯 JSON：
# DshConfigHost 是原生进程，读 JSON 比解析 JS 干净得多。
# 刻意用 ConvertTo-Json 生成，反斜杠转义交给它，不手工拼字符串。

# 数据目录的定位规则（与 docs/path-rules.md 一字不差，C# 侧 PathResolver 同规则）：
#   1. 显式 override 非空        -> 用它
#   2. $env:DSH_LAUNCHER_DATA    -> 用它
#   3. <InstallRoot>\data\ **目录存在** -> 用它   （dev 树的标记）
#   4. 否则                      -> %APPDATA%\DshLauncher\
#
# 规则 3 用「目录存在」而不是「install.json 存在」，是为了消除「先有鸡还是先有蛋」：
# dev 初始化的第一步就是建这个目录。
#
# override / 环境变量的值按原样使用（不 TrimEnd、不做绝对化）—— C# 侧
# PathResolver.Resolve(exeDir, dataDirOverride) 明确这么做，PathParity 测试锁住了
# 两边逐字段相等。这里唯一被规范化的是 $InstallRoot 自身（去掉尾部分隔符）。
#
# 拼路径一律用 [System.IO.Path]::Combine 而不是 Join-Path：Join-Path 在盘符不存在时
# 返回空（非终止错误），而 C# 的 Path.Combine 正常拼接，同一份规则会有两套行为
# （interfaces.md §0.14）。
function Get-DataDir {
    param(
        [Parameter(Mandatory=$true)][string] $InstallRoot,
        [string] $Override
    )

    if ($Override) { return $Override }
    if ($env:DSH_LAUNCHER_DATA) { return $env:DSH_LAUNCHER_DATA }

    $root = $InstallRoot.TrimEnd('\')
    $local = [System.IO.Path]::Combine($root, 'data')
    if (Test-Path -LiteralPath $local -PathType Container) { return $local }

    return [System.IO.Path]::Combine($env:APPDATA, 'DshLauncher')
}

# 返回安装内的标准路径集合。字段集合 = interfaces.md §1.5 的 22 个，逐字一致。
#
# 与 §1.2 的 14 个 C# 路径字段的关系：这里多出的 8 个（TrayDir / AutostartDir /
# Shortcut / TrayShortcut / Vbs / LauncherShortcut / DaemonShortcut / Root）都是
# **脚本层专有的**——.lnk 与 VBS 只由 PowerShell 安装脚本创建，二进制里不需要它们。
# 反过来 §1.2 的 LauncherDir / DaemonDir 在这里叫 TrayDir / （无），
# 因为脚本层的历史命名已经渗进 4 个脚本，保留旧名能减少改动面（主表 §1.5 明确如此）。
function Get-Layout {
    param(
        [Parameter(Mandatory=$true)][string] $Root,
        [string] $DataDir
    )

    $root = $Root.TrimEnd('\')
    if (-not $DataDir) { $DataDir = Get-DataDir -InstallRoot $root }
    $data = $DataDir.TrimEnd('\')

    $trayDir = [System.IO.Path]::Combine($root, 'launcher')
    $daemonDir = [System.IO.Path]::Combine($root, 'daemon')
    $hostDir = [System.IO.Path]::Combine($root, 'confighost')

    return [PSCustomObject]@{
        Root             = $root
        DataDir          = $data
        DaemonExe        = [System.IO.Path]::Combine($daemonDir, $script:DaemonExeName)
        ConfigPs1        = [System.IO.Path]::Combine($data, $script:ConfigPs1Name)
        LogDir           = [System.IO.Path]::Combine($root, 'log')
        TrayDir          = $trayDir
        TrayExe          = (Resolve-TrayExe -TrayDir $trayDir)
        Json             = [System.IO.Path]::Combine($data, $script:JsonName)
        LauncherShortcut = [System.IO.Path]::Combine($root, $script:LauncherShortcutName)
        DaemonShortcut   = [System.IO.Path]::Combine($root, $script:DaemonShortcutName)
        AutostartDir     = $trayDir
        Vbs              = [System.IO.Path]::Combine($trayDir, $script:VbsName)
        Shortcut         = [System.IO.Path]::Combine($trayDir, $script:ShortcutName)
        TrayShortcut     = [System.IO.Path]::Combine($trayDir, $script:TrayShortcutName)
        ConfigHostDir    = $hostDir
        ConfigHostExe    = [System.IO.Path]::Combine($hostDir, $script:ConfigHostExeName)
        WwwRoot          = [System.IO.Path]::Combine($hostDir, 'wwwroot')
        Template         = [System.IO.Path]::Combine($hostDir, 'default-config.ps1')
        DefaultsJson     = [System.IO.Path]::Combine($data, 'defaults.json')
        BackupDir        = [System.IO.Path]::Combine($data, '_backup')
        InstallJson      = [System.IO.Path]::Combine($data, 'install.json')
        PluginsDir       = [System.IO.Path]::Combine($root, 'plugins')
    }
}

# --------------------------------------------------------------------------
# install.json —— 安装记录（唯一读写实现）
# --------------------------------------------------------------------------
#
# 谁在用：Inno 的 [Code] 三态检测（按**名字**读 installRoot 判断装没装）、
# scripts\Install.ps1（写）、A3 的 Migrate.ps1（读写）、A6 的 .iss 生成器（只读契约）。
#
# 为什么只留这一份：interfaces.md §0.21。B2 曾把写盘逻辑内联在 Install.ps1 里，
# 两份实现迟早会在字段名/编码/组件判定上分叉，而 Inno 靠这份文件判定"已安装"。
#
# 约定：
#   - 文件住在**数据目录**（发行版 = %APPDATA%\DshLauncher，dev 树 = <root>\data）。
#     真机安装绝不能被 dev 运行影响 —— 路径完全由调用方传入的 $DataDir 决定。
#   - UTF-8 **无 BOM**（与 DshLauncher.json 一致；托盘/Inno 按无 BOM 读）。
#   - 字段集合固定四个、顺序固定：installRoot, version, components, installedAt。
#   - 组件按**入口文件是否存在**判定，不读清单（用户机器上没有 build\components.json，
#     spec §6 / R3）。plugins 的判据是**目录**，不是文件。
#   - 拼路径一律 [System.IO.Path]::Combine（§0.14），不要用 Join-Path。

function Get-InstallJsonPath {
    param([Parameter(Mandatory=$true)][string] $DataDir)

    return [System.IO.Path]::Combine($DataDir, 'install.json')
}

# 读安装记录。**任何异常都返回 $null，绝不抛** —— 调用方是 Inno 的三态检测与
# Migrate，它们必须能在"文件坏了"的机器上继续走"全新安装"分支。
function Read-InstallJson {
    param([Parameter(Mandatory=$true)][string] $DataDir)

    $path = Get-InstallJsonPath -DataDir $DataDir
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { return $null }

    $obj = $null
    try {
        $text = [System.IO.File]::ReadAllText($path, [System.Text.Encoding]::UTF8)
        if ([string]::IsNullOrWhiteSpace($text)) { return $null }

        # 顶层必须是**对象**。不能只靠 ConvertFrom-Json 的返回类型判断：
        # PS 5.1 会把顶层单元素数组 `[{...}]` 展开成那个元素本身（管道展开），
        # 类型看起来仍是 PSCustomObject。JSON 对象必以 '{' 开头，先按词法卡住。
        if (-not $text.TrimStart().StartsWith('{')) { return $null }

        $obj = ConvertFrom-Json -InputObject $text
    } catch {
        return $null
    }

    if ($null -eq $obj) { return $null }
    if ($obj -isnot [System.Management.Automation.PSCustomObject]) { return $null }

    # 逐字段取值一律走 PSObject.Properties：本文件开了 StrictMode 2.0，
    # 直接访问不存在的属性会抛；而旧版本 / 手工编辑过的 install.json 可能缺字段。
    $vRoot  = ''
    $vVer   = ''
    $vStamp = ''
    $comps  = @()

    $p = $obj.PSObject.Properties['installRoot']
    if ($p -and $null -ne $p.Value) { $vRoot = [string]$p.Value }
    $p = $obj.PSObject.Properties['version']
    if ($p -and $null -ne $p.Value) { $vVer = [string]$p.Value }
    $p = $obj.PSObject.Properties['installedAt']
    if ($p -and $null -ne $p.Value) { $vStamp = [string]$p.Value }
    $p = $obj.PSObject.Properties['components']
    if ($p -and $null -ne $p.Value) {
        # 强制成数组：单个字符串也必须变成 1 元素数组（调用方可以无条件 .Count）
        $comps = @($p.Value | Where-Object { $null -ne $_ } | ForEach-Object { [string]$_ })
    }

    return [PSCustomObject]@{
        installRoot = $vRoot
        version     = $vVer
        components  = @($comps)
        installedAt = $vStamp
    }
}

# 写安装记录，返回写出的文件路径。
#
# -Components 为空时按**入口文件是否存在**判定（不读清单）：
#   launcher   -> <InstallRoot>\launcher\DshLauncher.exe      （文件）
#   confighost -> <InstallRoot>\confighost\DshConfigHost.exe  （文件）
#   daemon     -> <InstallRoot>\daemon\DshLauncherDaemon.exe  （文件）
#   plugins    -> <InstallRoot>\plugins\dsh-get-token-url     （目录）
# 顺序固定为上面这个顺序（与组件清单 §1.4 一致），只列实际存在的。
function Write-InstallJson {
    param(
        [Parameter(Mandatory=$true)][string]   $DataDir,
        [Parameter(Mandatory=$true)][string]   $InstallRoot,
        [Parameter(Mandatory=$true)][string]   $Version,
        [string[]] $Components = @(),
        [string]   $InstalledAt = ''
    )

    if (-not (Test-Path -LiteralPath $DataDir -PathType Container)) {
        New-Item -ItemType Directory -Force -Path $DataDir | Out-Null
    }

    $comps = @()
    foreach ($c in @($Components)) {
        if ($null -eq $c) { continue }
        $s = ([string]$c).Trim()
        if ($s) { $comps += $s }
    }

    if ($comps.Count -eq 0) {
        $root = $InstallRoot.TrimEnd('\')
        if (Test-Path -LiteralPath ([System.IO.Path]::Combine($root, 'launcher\DshLauncher.exe')) -PathType Leaf) {
            $comps += 'launcher'
        }
        if (Test-Path -LiteralPath ([System.IO.Path]::Combine($root, 'confighost\DshConfigHost.exe')) -PathType Leaf) {
            $comps += 'confighost'
        }
        if (Test-Path -LiteralPath ([System.IO.Path]::Combine($root, 'daemon\DshLauncherDaemon.exe')) -PathType Leaf) {
            $comps += 'daemon'
        }
        if (Test-Path -LiteralPath ([System.IO.Path]::Combine($root, 'plugins\dsh-get-token-url')) -PathType Container) {
            $comps += 'plugins'
        }
    }

    $stamp = $InstalledAt
    if (-not $stamp) { $stamp = (Get-Date).ToString('o') }

    $record = [ordered]@{
        installRoot = $InstallRoot
        version     = $Version
        components  = @($comps)
        installedAt = $stamp
    }

    $path = Get-InstallJsonPath -DataDir $DataDir
    Write-Utf8NoBom -Path $path -Text ($record | ConvertTo-Json -Depth 3)
    return $path
}

# --------------------------------------------------------------------------
# 端口 / 配置读取
# --------------------------------------------------------------------------

# 从 Config.ps1 里正则取 $CONFIG_PORT，取不到返回 $null。不执行该脚本。
function Read-PortFromConfigPs1 {
    param([string] $ConfigPs1Path)

    if (-not (Test-Path -LiteralPath $ConfigPs1Path)) { return $null }

    $text = Get-Content -LiteralPath $ConfigPs1Path -Raw -Encoding UTF8 -ErrorAction SilentlyContinue
    if (-not $text) { return $null }

    $m = [regex]::Match($text, '\$CONFIG_PORT\s*=\s*(\d+)')
    if ($m.Success) { return [int]$m.Groups[1].Value }
    return $null
}

# 决定写进 JSON 的端口：现有 JSON > Config.ps1 > 默认值。
function Resolve-Port {
    param(
        [string] $JsonPath,
        [string] $ConfigPs1Path
    )

    if (Test-Path -LiteralPath $JsonPath) {
        try {
            $raw = Get-Content -LiteralPath $JsonPath -Raw -Encoding UTF8
            $m = [regex]::Match($raw, '"webPort"\s*:\s*(\d+)')
            if ($m.Success) { return [int]$m.Groups[1].Value }
        } catch { }
    }

    $fromPs1 = Read-PortFromConfigPs1 -ConfigPs1Path $ConfigPs1Path
    if ($fromPs1) { return $fromPs1 }

    return $script:DefaultPort
}

# --------------------------------------------------------------------------
# 写文件
# --------------------------------------------------------------------------

function Write-Utf8NoBom {
    param([string] $Path, [string] $Text)
    $dir = Split-Path -Parent $Path
    if ($dir -and -not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }
    $enc = New-Object System.Text.UTF8Encoding($false)
    [System.IO.File]::WriteAllText($Path, $Text, $enc)
}

function Write-Utf8Bom {
    param([string] $Path, [string] $Text)
    $dir = Split-Path -Parent $Path
    if ($dir -and -not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }
    $enc = New-Object System.Text.UTF8Encoding($true)
    [System.IO.File]::WriteAllText($Path, $Text, $enc)
}

# 写 DshLauncher.json。路径按 Windows 习惯书写，反斜杠转义为 \\。
#
# 注意：这份 JSON 里除了 daemonExe/webPort，还有「打开方式」的 openMode 与
# edgeAppId（由 DshConfigHost 写入）。这两个键不属于本函数的职责，但**必须原样
# 保留** —— 否则 Install / Initialization 跑一次就会把用户的打开方式重置掉。
#
# R2（安装位置靠相对推导）：daemonExe 写成**相对安装根**的相对路径，
# 整个安装文件夹搬走/改名后这份 JSON 仍然有效。规则与 C# 侧
# TrayConfig.ToRelativeDaemonExe / AppEnv.ToRelativeDaemonExe 逐条一致：
#   - 绝对路径且在安装根之下 -> 截掉安装根前缀（含分隔符），保留相对部分
#   - 绝对路径且在安装根之外 -> 保留绝对路径（用户手工改过就尊重它）
#   - 已经是相对路径         -> 原样保留
#   - 空 / $null             -> 空串
# 分隔符保持反斜杠（与 0.3.0 写下的 JSON 同风格），由 JSON 转义负责表达。
function Write-JsonConfig {
    param(
        [string] $JsonPath,
        [string] $DaemonExePath,
        [int]    $Port,
        [string] $InstallRoot
    )

    $de = $DaemonExePath
    if ($null -eq $de) { $de = '' }
    if ($de -and -not [System.IO.Path]::IsPathRooted($de)) {
        # 已经是相对路径：原样写
        $rel = $de
    } elseif ($de -and $InstallRoot) {
        $rootFull = $InstallRoot.TrimEnd('\')
        $deFull = $de.TrimEnd('\')
        # 前缀比较要带分隔符边界，否则 <root>=D:\App 会把 D:\App2\x 也当成「根下」
        if ($deFull -ieq $rootFull) {
            $rel = ''
        } elseif ($deFull.StartsWith($rootFull + '\', [System.StringComparison]::OrdinalIgnoreCase)) {
            $rel = $deFull.Substring($rootFull.Length + 1)
        } else {
            $rel = $deFull
        }
    } else {
        $rel = $de
    }
    $escaped = $rel.Replace('\', '\\')

    $extra = ''

    # 读旧文件，尽量保住 openMode / edgeAppId
    $openMode = 'browser'
    $edgeAppId = ''
    if (Test-Path -LiteralPath $JsonPath) {
        try {
            $old = [System.IO.File]::ReadAllText($JsonPath, [System.Text.Encoding]::UTF8)
            $m = [regex]::Match($old, '"openMode"\s*:\s*"([^"]*)"')
            if ($m.Success -and $m.Groups[1].Value -in @('browser','app')) { $openMode = $m.Groups[1].Value }
            $a = [regex]::Match($old, '"edgeAppId"\s*:\s*"([^"]*)"')
            if ($a.Success -and $a.Groups[1].Value -match '^[a-p]{32}$') { $edgeAppId = $a.Groups[1].Value }
        } catch { }
    }
    $extra = ",`r`n  `"openMode`": `"$openMode`",`r`n  `"edgeAppId`": `"$edgeAppId`""

    $json = "{`r`n  `"daemonExe`": `"$escaped`",`r`n  `"webPort`": $Port$extra`r`n}`r`n"
    Write-Utf8NoBom -Path $JsonPath -Text $json
}

# 重建开机自启快捷方式，指向同目录下的 VBS。
function Write-AutostartShortcut {
    param(
        [string] $ShortcutPath,
        [string] $TargetPath,
        [string] $WorkingDirectory,
        [string] $IconPath,
        [string] $Description = 'DSH Web Launcher Daemon (autostart, no install)',
        # 7 = 最小化（自启时配合 VBS 完全无感）；根目录那个用户手动双击的入口用 1（正常）
        [int]    $WindowStyle = 7
    )

    $dir = Split-Path -Parent $ShortcutPath
    if ($dir -and -not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }

    $shell = New-Object -ComObject WScript.Shell
    $lnk = $shell.CreateShortcut($ShortcutPath)
    $lnk.TargetPath       = $TargetPath
    $lnk.Arguments        = ''
    $lnk.WorkingDirectory = $WorkingDirectory
    $lnk.IconLocation     = "$IconPath,0"
    $lnk.WindowStyle      = $WindowStyle
    $lnk.Description      = $Description
    $lnk.Save()
}

# --------------------------------------------------------------------------
# 自动探测（Install.cmd 与 Fixed.cmd 用）
# --------------------------------------------------------------------------

# 找 node.exe：先 PATH，再常见安装位置。
function Find-NodeExe {
    try {
        $cmd = Get-Command node.exe -ErrorAction SilentlyContinue
        if ($cmd -and $cmd.Source -and (Test-Path -LiteralPath $cmd.Source)) { return $cmd.Source }
    } catch { }

    $candidates = @(
        (Join-Path $env:ProgramFiles 'nodejs\node.exe'),
        (Join-Path ${env:ProgramFiles(x86)} 'nodejs\node.exe'),
        (Join-Path $env:LOCALAPPDATA 'Programs\nodejs\node.exe'),
        'D:\Program Files\nodejs\node.exe',
        'C:\Program Files\nodejs\node.exe'
    )
    foreach ($c in $candidates) {
        if ($c -and (Test-Path -LiteralPath $c)) { return $c }
    }
    return $null
}

# 找 dsh CLI 的 bin.js：先 AppData 惯例位置，再 npm 全局根。
function Find-DshCli {
    $candidates = New-Object System.Collections.ArrayList
    if ($env:APPDATA) {
        [void]$candidates.Add((Join-Path $env:APPDATA 'npm\node_modules\@deepseek-ai\dsh\lib\bin.js'))
    }

    try {
        $npmRoot = & npm root -g 2>$null
        if ($LASTEXITCODE -eq 0 -and $npmRoot) {
            [void]$candidates.Add((Join-Path ($npmRoot.Trim()) '@deepseek-ai\dsh\lib\bin.js'))
        }
    } catch { }

    foreach ($c in $candidates) {
        if ($c -and (Test-Path -LiteralPath $c)) { return $c }
    }
    return $null
}

# 生成 Config.ps1 的默认内容。

function Backup-File {
    param([string] $Path, [string] $BackupRoot)

    if (-not (Test-Path -LiteralPath $Path)) { return $null }

    if (-not (Test-Path -LiteralPath $BackupRoot)) {
        New-Item -ItemType Directory -Force -Path $BackupRoot | Out-Null
    }

    $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
    $dest = Join-Path $BackupRoot ("{0}.{1}.bak" -f (Split-Path -Leaf $Path), $stamp)
    Copy-Item -LiteralPath $Path -Destination $dest -Force
    return $dest
}

# --------------------------------------------------------------------------
# 迁移：修正所有依赖「文件夹在哪」的设置
# --------------------------------------------------------------------------

function Invoke-Initialization {
    param(
        [Parameter(Mandatory=$true)] $Layout,
        [string] $StartupDir      # 测试可注入；默认真实启动文件夹
    )

    Write-Host ''
    Write-Host '── 初始化（修正与安装位置相关的东西）──────────────────────────────────────────' -ForegroundColor Cyan
    Write-Host ("   安装根目录: {0}" -f $Layout.Root)

    # 1) daemon 本体
    if (Test-Path -LiteralPath $Layout.DaemonExe) {
        Write-Host '   [1/5] DshLauncherDaemon.exe .......... 存在' -ForegroundColor Green
    } else {
        Write-Host '   [1/5] DshLauncherDaemon.exe .......... 缺失' -ForegroundColor Red
        Add-Problem ("缺少 {0}" -f $Layout.DaemonExe)
    }

    # 2) JSON：把 daemonExe 指向新位置（写成相对安装根的相对路径，R2）
    $port = Resolve-Port -JsonPath $Layout.Json -ConfigPs1Path $Layout.ConfigPs1
    Write-JsonConfig -JsonPath $Layout.Json -DaemonExePath $Layout.DaemonExe -Port $port -InstallRoot $Layout.Root
    Write-Host ("   [2/5] DshLauncher.json ............... daemonExe 指向新位置, webPort={0}" -f $port) -ForegroundColor Green

    # 3) 四个快捷方式：TargetPath / WorkingDirectory / IconLocation 全是绝对路径
    #    根目录 2 个（用户手动双击的入口）+ launcher\ 下 2 个（开机自启的源文件）
    Write-Host '   [3/5] 快捷方式 .......................' -ForegroundColor Green
    # 根目录的用户入口（双击启动托盘 / 双击启动守护进程），始终存在
    Write-LauncherShortcut -Layout $Layout
    Write-DaemonShortcut   -Layout $Layout
    # launcher\ 下的两个自启源文件
    Write-AllAutostartShortcuts -Layout $Layout

    # 4) 启动文件夹：已有同名 .lnk 才覆盖，没有就不新增
    Sync-StartupShortcuts -Layout $Layout -StartupDir $StartupDir

    # 5) Config.ps1
    #    存在：只检查端口读得出来。
    #    不存在：从默认模板生成（探测本机四项路径）—— 全新装一台机器时
    #    应当立即可用，而不是再要用户去跑 Fixed.cmd。
    #    这只是「首次安装」的一次性创建；之后 Installation 跑过再跑，
    #    因为有文件了所以走 else 分支，行为不变。
    if (Test-Path -LiteralPath $Layout.ConfigPs1) {
        $p = Read-PortFromConfigPs1 -ConfigPs1Path $Layout.ConfigPs1
        $shown = if ($p) { $p } else { '未读到' }
        Write-Host ("   [5/5] {0} .. 存在 (端口 {1})" -f $script:ConfigPs1Name, $shown) -ForegroundColor Green
    } else {
        $r = New-ConfigFromTemplate -TemplatePath (Get-TemplatePath -Layout $Layout)
        if ($null -eq $r) {
            Write-Host ("   [5/5] {0} .. 缺失且默认模板不可用，请跑 Fixed.cmd" -f $script:ConfigPs1Name) -ForegroundColor Red
            Add-Problem ("缺少 {0}；默认模板也不可读" -f $script:ConfigPs1Name)
        } else {
            Write-Utf8Bom -Path $Layout.ConfigPs1 -Text ($r.Text -replace "`r`n", "`n")
            $det = @('NODE_EXE','DSH_CLI','DSH_HOME','WORKSPACE_DIR') | Where-Object { $r.Undetected -notcontains $_ }
            $undet = $r.Undetected
            $shownDet = if ($det) { '已探测: ' + ($det -join ', ') } else { '' }
            $shownUndet = if ($undet) { '; 未探测: ' + ($undet -join ', ') } else { '' }
            Write-Host ("   [5/5] {0} .. 缺失，已按默认模板生成 ({1}{2})" -f $script:ConfigPs1Name, $shownDet, $shownUndet) -ForegroundColor Green
            if ($undet) {
                Add-Problem ("首次生成 {0} 时未探测到: {1}；请在配置窗口里手动填好后点「保存」" -f $script:ConfigPs1Name, ($undet -join ', '))
            }
        }
    }

    # log 目录
    if (-not (Test-Path -LiteralPath $Layout.LogDir)) {
        New-Item -ItemType Directory -Force -Path $Layout.LogDir | Out-Null
        Write-Host '         已创建日志目录 log\' -ForegroundColor Green
    }
}

# --------------------------------------------------------------------------
# 安装：恢复默认配置
# --------------------------------------------------------------------------

# --------------------------------------------------------------------------
# 汇报
# --------------------------------------------------------------------------

function Show-Summary {
    param([Parameter(Mandatory=$true)] $Layout)

    Write-Host ''
    $problems = $script:Problems
    if ($problems.Count -eq 0) {
        Write-Host '完成，没有问题。' -ForegroundColor Green
    } else {
        Write-Host '完成，但有需要注意的问题：' -ForegroundColor Yellow
        foreach ($p in $problems) { Write-Host ("   - {0}" -f $p) -ForegroundColor Yellow }
    }

    Write-Host ''
    Write-Host '当前布局:' -ForegroundColor DarkGray
    Write-Host ("   daemon        {0}" -f $Layout.DaemonExe) -ForegroundColor DarkGray
    Write-Host ("   托盘          {0}" -f $Layout.TrayExe)   -ForegroundColor DarkGray
    Write-Host ("   配置文件      {0}" -f $Layout.ConfigPs1) -ForegroundColor DarkGray
    Write-Host ("   端口配置      {0}" -f $Layout.Json)      -ForegroundColor DarkGray
    Write-Host ("   自启快捷方式  {0}" -f $Layout.Shortcut)  -ForegroundColor DarkGray
}

# ==========================================================================
# 默认模板（唯一的默认值来源）
# ==========================================================================
#
# ConfigHost\default-config.ps1 是所有「默认值」的唯一出处：
#   - Fixed.cmd 的彻底重置 = 读模板 + 替换机器相关占位符 + 写盘
#   - defaults.json        = 读模板 + 替换 + 解析出 15 个值
# 以前这两处各自维护一份字段清单，加字段必然漂移，现在不会了。

# 默认模板与 defaults.json 的位置。
#
# ⚠️ 这两处曾经是**硬编码相对路径**（'ConfigHost\default-config.ps1' 等），
# 不经 Get-Layout 自己拼 —— 新布局下 ConfigHost\ 不存在，于是
# Write-DefaultsJsonFromTemplate 会走「没有 ConfigHost 目录，跳过」分支**静默返回
# $false**：defaults.json 永远不生成、配置窗口的「恢复默认」失效，而 Install 的体检
# 只记 WARN 不报错。B3 的 Migrate.ps1 调 Merge-ConfigFromOld -TemplatePath 时更会拿到
# 不存在的路径 → 迁移直接失败。所以这两个常量只是**相对名**，真正拼路径必须过 $Layout。
$script:TemplateRelPath  = 'confighost\default-config.ps1'   # 相对安装根
$script:DefaultsJsonRel  = 'defaults.json'                    # 相对数据目录（不再相对安装根）
$script:TokenPattern     = '__DETECT_([A-Z_]+)_'
$script:MachineKeys      = @('NODE_EXE','DSH_CLI','DSH_HOME','WORKSPACE_DIR')

# 模板路径。**只接受 -Layout**：传 -Root 会在新布局下拼错（见上面的警告）。
function Get-TemplatePath {
    param([Parameter(Mandatory=$true)] $Layout)
    # 正常情况：模板在 confighost 组件里。
    if (Test-Path -LiteralPath $Layout.Template -PathType Leaf) { return $Layout.Template }

    # 但用户可以不勾 confighost 组件 —— 那时安装根里根本没有模板，
    # 而"生成配置"和"生成 defaults.json"都依赖它。
    # 安装器会把模板内嵌一份到 {tmp}（见 build\Build-Release.ps1 的 [Files]），
    # 这里按几个候选顺序找：
    #   ① 脚本自己所在目录（{tmp} 场景：Install.ps1 与模板都被装到同一处）
    #   ② <安装根>\confighost\（正常情况，上面已判）
    $here = $PSScriptRoot
    if ($here) {
        $candidate = [System.IO.Path]::Combine($here, 'default-config.ps1')
        if (Test-Path -LiteralPath $candidate -PathType Leaf) { return $candidate }
    }
    return $Layout.Template
}

# 读模板并去掉「只属于模板」的说明块；返回 $null 表示模板不存在
function Get-TemplateRuntimeText {
    param([Parameter(Mandatory=$true)][string] $TemplatePath)

    if (-not (Test-Path -LiteralPath $TemplatePath -PathType Leaf)) { return $null }

    $t = [System.IO.File]::ReadAllText($TemplatePath, [System.Text.Encoding]::UTF8)
    # 整段（含首尾两行标记）删掉；用非贪婪匹配，只删这一处
    $t = [regex]::Replace($t, '(?ms)^.*TEMPLATE-ONLY-BEGIN.*?TEMPLATE-ONLY-END\r?\n?', '')
    return ($t -replace "`r`n", "`n")
}

# 探测本机四项；探测不到的键不出现在结果里（宁可留占位符也不写假路径）
function Get-DetectedMachineValues {
    $h = @{}
    $node = Find-NodeExe
    $cli  = Find-DshCli
    if ($node) { $h['NODE_EXE']     = $node }
    if ($cli)  { $h['DSH_CLI']      = $cli }
    $h['DSH_HOME']     = Join-Path $env:USERPROFILE '.dsh'
    $h['WORKSPACE_DIR'] = Join-Path $env:USERPROFILE 'Documents\workspace'
    return $h
}

# 占位符 -> 探测值。返回 @{ Text=内容; Undetected=@(未探测到的键) }
function New-ConfigFromTemplate {
    param([Parameter(Mandatory=$true)][string] $TemplatePath)

    $t = Get-TemplateRuntimeText -TemplatePath $TemplatePath
    if ($null -eq $t) { return $null }

    $det = Get-DetectedMachineValues
    $undetected = @()

    foreach ($m in [regex]::Matches($t, '__DETECT_([A-Z0-9_]+)__')) {
        $key = $m.Groups[1].Value
        if ($det.ContainsKey($key)) {
            $t = $t.Replace($m.Value, $det[$key])
        } else {
            if ($undetected -notcontains $key) { $undetected += $key }
        }
    }
    return @{ Text = $t; Undetected = $undetected }
}

# 从模板解析出 defaults.json 需要的值表（带类型：int / bool / string）
# EXTRA_ARGS 是数组，DshConfigHost 的「恢复默认」不支持，跳过。
function Get-TemplateConfigValues {
    param([Parameter(Mandatory=$true)][string] $TemplatePath)

    $r = New-ConfigFromTemplate -TemplatePath $TemplatePath
    if ($null -eq $r) { return $null }

    return (Get-ConfigValuesFromText -Text $r.Text -SkipPlaceholders)
}

# 从任意配置文本里解析 $CONFIG_X = 值（带类型）。
# 模板解析和运行时配置校验共用这一份，规则不会两边漂。
function Get-ConfigValuesFromText {
    param(
        [Parameter(Mandatory=$true)][string] $Text,
        [switch] $SkipPlaceholders
    )

    $out = [ordered]@{}
    foreach ($line in ($Text -split "`n")) {
        $m = [regex]::Match($line.TrimEnd(), '^\$CONFIG_([A-Z0-9_]+)[ \t]*=[ \t]*(.+?)[ \t]*(?:#.*)?$')
        if (-not $m.Success) { continue }

        $name = $m.Groups[1].Value
        $raw  = $m.Groups[2].Value.Trim()

        if ($name -eq 'EXTRA_ARGS') { continue }        # 数组，恢复默认不支持
        if ($SkipPlaceholders -and $raw -match '__DETECT_') { continue }

        if     ($raw -eq '$true')       { $out[$name] = $true }
        elseif ($raw -eq '$false')      { $out[$name] = $false }
        elseif ($raw -match '^-?\d+$')  { $out[$name] = [int] $raw }
        elseif ($raw -match '^"(.*)"$') { $out[$name] = $Matches[1] }
        elseif ($raw -match "^'(.*)'$") { $out[$name] = $Matches[1] }
        else { $out[$name] = $raw }
    }
    return $out
}

# 按键合并旧配置与默认模板（Review Focus #4：升级不能丢用户自定义配置）。
#
# 规则：
#   · 旧文件里有的键 -> **保留旧值**（端口、DSH_HOME、打开方式等用户改过的）
#   · 旧文件没有、模板里是 __DETECT_*__ 的键 -> 用本机探测结果
#   · 都拿不到的键 -> 保留占位符，并把键名放进 $Undetected 报给调用方
#   · 模板里的非占位符键（端口默认值、间隔等）-> 旧文件有就用旧的，否则用模板的
#
# **绝不整体覆盖**：现有 New-ConfigFromTemplate 是整体替换，会把用户改过的端口
# 和路径冲掉，所以 B3 的 Migrate.ps1 必须用这个函数。
#
# 返回 @{ Text = <string>; Merged = <hashtable>; Undetected = <string[]> }；
# 模板读不到时返回 $null（调用方据此 exit 1）。
function Merge-ConfigFromOld {
    param(
        [Parameter(Mandatory=$true)][string] $OldConfigPath,
        [Parameter(Mandatory=$true)][string] $TemplatePath
    )

    $tpl = Get-TemplateRuntimeText -TemplatePath $TemplatePath
    if ($null -eq $tpl) { return $null }

    $oldText = $null
    if (Test-Path -LiteralPath $OldConfigPath -PathType Leaf) {
        $oldText = [System.IO.File]::ReadAllText($OldConfigPath, [System.Text.Encoding]::UTF8)
    }

    $oldVals = @{}
    if ($oldText) {
        # Get-ConfigValuesFromText 返回 [ordered]@{}（OrderedDictionary），它**没有**
        # ContainsKey（只有 .Contains）；转成普通 hashtable 让后面的分支统一用 ContainsKey。
        $parsed = Get-ConfigValuesFromText -Text $oldText
        foreach ($k in $parsed.Keys) { $oldVals[$k] = $parsed[$k] }
    }

    $det = Get-DetectedMachineValues
    $merged = @{}
    $undetected = @()

    # 1) 模板里的 __DETECT_*__ 占位符：旧值 > 本机探测 > 保留占位符
    foreach ($m in [regex]::Matches($tpl, '__DETECT_([A-Z0-9_]+)__')) {
        $key = $m.Groups[1].Value
        if ($oldVals.ContainsKey($key)) {
            $merged[$key] = $oldVals[$key]
        } elseif ($det.ContainsKey($key)) {
            $merged[$key] = $det[$key]
        } else {
            if ($undetected -notcontains $key) { $undetected += $key }
        }
    }

    # 2) 非占位符的键：旧文件有就保留旧的，没有就用模板的
    $tplVals = Get-ConfigValuesFromText -Text $tpl -SkipPlaceholders
    foreach ($k in $tplVals.Keys) {
        if (-not $merged.ContainsKey($k)) {
            if ($oldVals.ContainsKey($k)) { $merged[$k] = $oldVals[$k] }
            else { $merged[$k] = $tplVals[$k] }
        }
    }

    # 3) 把合并结果写回模板文本（保持模板的注释、顺序与未涉及的键）
    #
    # 用 MatchEvaluator 而不是 [regex]::Replace($text, $rx, $replacementString)：
    # 替换字符串会被 .NET 的替换解析器解释，值里的 '$'（例如路径含 $ 或
    # $true/$false 字面量）会被当成 $1 / $name 之类的组引用而吃掉。
    # 委托返回的是**字面量**，不经解析器，所以安全。
    $text = $tpl
    foreach ($k in $merged.Keys) {
        $v = $merged[$k]
        if ($v -is [bool]) {
            $rendered = if ($v) { '$true' } else { '$false' }
        } elseif ($v -is [int]) {
            $rendered = [string] $v
        } else {
            # 目标文件是 **PowerShell 配置**（不是 JSON）：反斜杠原样写，
            # 只需要转义双引号。多转一层反斜杠会让 C:\a\node.exe 变成 C:\\a\\node.exe。
            $rendered = '"' + ([string]$v).Replace('"','\"') + '"'
        }
        $rx = '(?m)^([ \t]*\$CONFIG_' + [regex]::Escape($k) + '[ \t]*=[ \t]*).*$'
        # GetNewClosure 把 $rendered 绑进委托：PowerShell 的 scriptblock -> 委托
        # 转换在个别版本上作用域行为不同，不闭包会取到空值。
        $evaluator = { param($mm) $mm.Groups[1].Value + $rendered }.GetNewClosure()
        $text = [regex]::Replace($text, $rx, [System.Text.RegularExpressions.MatchEvaluator] $evaluator)
    }

    return @{ Text = $text; Merged = $merged; Undetected = $undetected }
}

# 写 <data>\defaults.json —— 给配置窗口的「恢复默认」按钮用。
#
# 页面点了「恢复默认」后，会把这里给出的**建议默认配置**填进表单，
# 由用户确认后再点「保存」写盘 —— 绝不直接覆盖 Config.ps1。
#
# 值与 Install.cmd 用的是同一套探测逻辑（Find-NodeExe / Find-DshCli、
# 用户目录下的 .dsh 与 Documents\workspace、默认端口），保证两边一致。
#
# **必须走 -Layout**：输出位置是数据目录（$Layout.DefaultsJson），模板在
# confighost\（$Layout.Template）。旧实现按 <Root>\ConfigHost\ 拼，新布局下目录不存在，
# 会静默返回 $false 让 defaults.json 永不生成（Step 3b 的阻塞项）。
function Write-DefaultsJsonFromTemplate {
    param([Parameter(Mandatory=$true)] $Layout)

    $tpl = Get-TemplatePath -Layout $Layout
    $outPath = $Layout.DefaultsJson
    $dir = Split-Path -Parent $outPath
    if (-not (Test-Path -LiteralPath $dir -PathType Container)) {
        # 数据目录是安装第一步就建的；走到这里说明调用方给的 Layout 不对。
        Write-Host ("   [页面] 数据目录不存在（{0}），跳过 defaults.json" -f $dir) -ForegroundColor DarkGray
        return $false
    }
    if (-not (Test-Path -LiteralPath $tpl -PathType Leaf)) {
        $tplForMsg = Get-TemplatePath -Layout $Layout
        Write-Host ("   [页面] 缺少默认模板 {0}，无法生成 defaults.json" -f $tplForMsg) -ForegroundColor Red
        Add-Problem ("缺少默认模板 " + $tplForMsg)
        return $false
    }

    $vals = Get-TemplateConfigValues -TemplatePath $tpl
    if ($null -eq $vals -or $vals.Count -eq 0) {
        Write-Host '   [页面] 模板里没解析出任何 CONFIG_* 值' -ForegroundColor Red
        Add-Problem 'defaults.json 生成失败：模板解析为空'
        return $false
    }

    $json = $vals | ConvertTo-Json -Depth 3
    [System.IO.File]::WriteAllText($outPath, $json,
        (New-Object System.Text.UTF8Encoding($false)))
    Write-Host ("   [页面] defaults.json 已按模板生成（{0} 项）-> {1}" -f $vals.Count, $outPath) -ForegroundColor Green
    return $true
}

# ==========================================================================
# 开机自启快捷方式：两个都要生成，启动文件夹「已存在才覆盖」
# ==========================================================================

# 返回两个 (名称, 源文件, 目标可执行, 工作目录, 说明) 的表
function Get-AutostartShortcuts {
    param([Parameter(Mandatory=$true)] $Layout)

    $list = @()
    $list += [PSCustomObject]@{
        Name    = $script:ShortcutName
        Src     = $Layout.Shortcut
        Target  = $Layout.Vbs
        WorkDir = $Layout.Root
        Icon    = $Layout.DaemonExe
        Desc    = 'DSH Web Launcher Daemon (autostart, no install)'
    }
    $list += [PSCustomObject]@{
        Name    = $script:TrayShortcutName
        Src     = $Layout.TrayShortcut
        Target  = $Layout.TrayExe
        WorkDir = (Split-Path -Parent $Layout.TrayExe)
        Icon    = $Layout.TrayExe
        Desc    = 'DSH Launcher tray (autostart, no install)'
    }
    return $list
}

# ==========================================================================
# 根目录的启动快捷方式 DshLauncher.lnk
# ==========================================================================
#
# 它是给用户双击启动托盘的入口。与 autostart\ 里那两个不同：
#   - 那两个是「开机自启的源文件」，装不装进启动文件夹由用户决定；
#   - 这个就放在安装根目录，**始终存在**（安装时建、移动后重建）。
# 它指向托盘 EXE，不是 VBS —— 用户手动双击时不该有任何隐藏行为。

function Get-LauncherShortcutPath {
    param([Parameter(Mandatory=$true)] $Layout)
    return $Layout.LauncherShortcut
}

# 建立/修复根目录的 DshLauncher.lnk。目标就是托盘 EXE。
function Write-LauncherShortcut {
    param([Parameter(Mandatory=$true)] $Layout)

    $target = $Layout.TrayExe
    if (-not (Test-Path -LiteralPath $target -PathType Leaf)) {
        Write-Host ("   {0,-30} 跳过（托盘 EXE 不存在：{1}）" -f $script:LauncherShortcutName, $target) -ForegroundColor Yellow
        Add-Problem ("快捷方式目标不存在: " + $target)
        return
    }

    $path = Get-LauncherShortcutPath -Layout $Layout
    Write-AutostartShortcut -ShortcutPath $path -TargetPath $target `
        -WorkingDirectory (Split-Path -Parent $target) -IconPath $target `
        -Description 'DSH Launcher（启动托盘）' -WindowStyle 1

    if (Test-Path -LiteralPath $path) {
        Write-Host ("   {0,-30} 已就绪，指向托盘 EXE" -f $script:LauncherShortcutName) -ForegroundColor Green
    }
}

# 建立/修复根目录的 DshLauncherDaemon.lnk。目标就是 daemon EXE。
#
# 与 launcher\ 下的「自启源文件」不同：这是根目录里给用户手动双击的入口，
# 窗口样式 1（正常），且**不经过 VBS** —— 用户主动启动时应该看得见窗口。
function Write-DaemonShortcut {
    param([Parameter(Mandatory=$true)] $Layout)

    $target = $Layout.DaemonExe
    if (-not (Test-Path -LiteralPath $target -PathType Leaf)) {
        Write-Host ("   {0,-30} 跳过（daemon EXE 不存在：{1}）" -f $script:DaemonShortcutName, $target) -ForegroundColor Yellow
        Add-Problem ("快捷方式目标不存在: " + $target)
        return
    }

    Write-AutostartShortcut -ShortcutPath $Layout.DaemonShortcut -TargetPath $target `
        -WorkingDirectory (Split-Path -Parent $target) -IconPath $target `
        -Description 'DSH Web Launcher Daemon（启动守护进程）' -WindowStyle 1

    if (Test-Path -LiteralPath $Layout.DaemonShortcut) {
        Write-Host ("   {0,-30} 已就绪，指向 daemon EXE" -f $script:DaemonShortcutName) -ForegroundColor Green
    }
}

# 重建 autostart\ 下的两个源快捷方式（绝对路径全部指向当前安装目录）
function Write-AllAutostartShortcuts {
    param([Parameter(Mandatory=$true)] $Layout)

    foreach ($sc in (Get-AutostartShortcuts -Layout $Layout)) {
        if (-not (Test-Path -LiteralPath $sc.Target -PathType Leaf)) {
            Write-Host ("   {0,-30} 跳过（目标不存在：{1}）" -f $sc.Name, $sc.Target) -ForegroundColor Yellow
            Add-Problem ("快捷方式目标不存在: " + $sc.Target)
            continue
        }
        Write-AutostartShortcut -ShortcutPath $sc.Src -TargetPath $sc.Target `
            -WorkingDirectory $sc.WorkDir -IconPath $sc.Icon -Description $sc.Desc
        Write-Host ("   {0,-30} 已重建，指向当前目录" -f $sc.Name) -ForegroundColor Green
    }
}

# 启动文件夹里【已有】同名 .lnk 才覆盖；没有就不新增（用户明确要求）
function Sync-StartupShortcuts {
    param(
        [Parameter(Mandatory=$true)] $Layout,
        # 默认用真实启动文件夹；测试时可注入别处，避免动到用户机器
        [string] $StartupDir
    )

    $sd = $StartupDir
    if (-not $sd) { $sd = [Environment]::GetFolderPath([Environment+SpecialFolder]::Startup) }
    # GetFolderPath 在某些宿主下（受限进程 / 单文件宿主）会返回空串。
    # 空串会让下面 Join-Path 抛 "Cannot bind argument to parameter 'Path'"，
    # 整个安装以退出码 1 结束 —— 而"同步启动文件夹"本来就是个可选动作，
    # 不该因为拿不到路径就让安装失败。所以退到环境变量，再拿不到就跳过。
    if (-not $sd) {
        $appData = $env:APPDATA
        if ($appData) {
            $sd = [System.IO.Path]::Combine($appData, 'Microsoft\Windows\Start Menu\Programs\Startup')
        }
    }
    if (-not $sd) {
        Write-Host "   [4/5] 启动文件夹同步 ................ 跳过（拿不到启动文件夹路径）" -ForegroundColor Yellow
        return
    }
    Write-Host "   [4/5] 启动文件夹同步 ................" -ForegroundColor Green
    Write-Host ("         位置: {0}" -f $sd) -ForegroundColor DarkGray

    foreach ($sc in (Get-AutostartShortcuts -Layout $Layout)) {
        $dst = Join-Path $sd $sc.Name
        if (-not (Test-Path -LiteralPath $dst -PathType Leaf)) {
            Write-Host ("   {0,-30} 启动文件夹里没有，按约定不新增" -f $sc.Name) -ForegroundColor DarkGray
            continue
        }
        if (-not (Test-Path -LiteralPath $sc.Src -PathType Leaf)) {
            Write-Host ("   {0,-30} 启动文件夹里有，但源缺失，未覆盖" -f $sc.Name) -ForegroundColor Red
            Add-Problem ("启动文件夹有 " + $sc.Name + " 但 autostart 源缺失，未覆盖")
            continue
        }
        try {
            Copy-Item -LiteralPath $sc.Src -Destination $dst -Force
            Write-Host ("   {0,-30} 已用新目录的版本覆盖" -f $sc.Name) -ForegroundColor Green
        } catch {
            Write-Host ("   {0,-30} 覆盖失败: {1}" -f $sc.Name, $_.Exception.Message) -ForegroundColor Red
            Add-Problem ("覆盖启动文件夹 " + $sc.Name + " 失败")
        }
    }
}

# ==========================================================================
# 安装体检：Install 收尾调用，Fixed 也可单独调用
# ==========================================================================
# 只读，不修任何东西。返回 Level/Item/Detail 列表，由调用方决定怎么显示。
# Level: OK / INFO / WARN / FAIL
#
# R3（组件缺失要降级，不能报错）：**先判定哪些组件真的装了**，再按组件决定检查项。
# 判定标准一律是「组件入口文件是否存在」（Test-Path -PathType Leaf），不读任何清单
# —— 清单只在源码树里有，用户机器上没有。
#   · 组件没装  -> 该组件的所有检查项记 INFO（信息，不参与失败计数）
#   · 组件装了  -> 保持原来的 OK / WARN / FAIL 判定
# 这样「只勾了 launcher」或「手删了 confighost\DshConfigHost.exe」都不会刷 FAIL，
# 而真装坏了的组件仍然会 FAIL。

function Test-InstallIntegrity {
    param([Parameter(Mandatory=$true)] $Layout)

    $r = @()

    # --- 已装组件 ---
    $hasDaemon     = Test-Path -LiteralPath $Layout.DaemonExe     -PathType Leaf
    $hasLauncher   = Test-Path -LiteralPath $Layout.TrayExe       -PathType Leaf
    $hasConfigHost = Test-Path -LiteralPath $Layout.ConfigHostExe -PathType Leaf
    $installed = @()
    if ($hasLauncher)   { $installed += 'launcher' }
    if ($hasConfigHost) { $installed += 'confighost' }
    if ($hasDaemon)     { $installed += 'daemon' }

    # --- 关键文件在位（按组件归属）---
    # Comp = 该文件属于哪个组件；组件没装就记 INFO 而不是 FAIL。
    $need = @(
        @{ N='守护进程 DshLauncherDaemon.exe'; P=$Layout.DaemonExe;     Comp='daemon';     Miss='FAIL' },
        @{ N='托盘 DshLauncher.exe';           P=$Layout.TrayExe;       Comp='launcher';   Miss='FAIL' },
        @{ N='DshConfigHost.exe';              P=$Layout.ConfigHostExe; Comp='confighost'; Miss='FAIL' },
        @{ N='页面 index.html';                P=[System.IO.Path]::Combine($Layout.WwwRoot, 'index.html'); Comp='confighost'; Miss='FAIL' },
        @{ N='页面 app.js';                    P=[System.IO.Path]::Combine($Layout.WwwRoot, 'app.js');     Comp='confighost'; Miss='FAIL' },
        @{ N='默认模板 default-config.ps1';    P=$Layout.Template;      Comp='confighost'; Miss='FAIL' },
        @{ N='defaults.json';                  P=$Layout.DefaultsJson;  Comp='';           Miss='WARN' }
    )
    foreach ($it in $need) {
        $present = ($it.P -and (Test-Path -LiteralPath $it.P -PathType Leaf))
        if ($present) {
            $sz = (Get-Item -LiteralPath $it.P).Length
            $r += [PSCustomObject]@{ Level='OK'; Item=$it.N; Detail=('{0:N0} B' -f $sz) }
            continue
        }
        $compMissing = $false
        if ($it.Comp -eq 'daemon')     { $compMissing = -not $hasDaemon }
        if ($it.Comp -eq 'launcher')   { $compMissing = -not $hasLauncher }
        if ($it.Comp -eq 'confighost') { $compMissing = -not $hasConfigHost }
        if ($compMissing) {
            $r += [PSCustomObject]@{ Level='INFO'; Item=$it.N
                Detail=("未安装 {0} 组件，跳过（缺失：{1}）" -f $it.Comp, $it.P) }
        } else {
            $r += [PSCustomObject]@{ Level=$it.Miss; Item=$it.N; Detail='缺失：' + $it.P }
        }
    }

    # --- 运行时配置 ---
    # 配置是用户数据，与组件无关：缺了就是缺了（安装/初始化负责生成）。
    if (-not (Test-Path -LiteralPath $Layout.ConfigPs1 -PathType Leaf)) {
        $r += [PSCustomObject]@{ Level='FAIL'; Item='DshLauncherDaemon_Config.ps1'; Detail='缺失' }
        return $r
    }
    $bytes = [System.IO.File]::ReadAllBytes($Layout.ConfigPs1)
    $hasBom = ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF)
    $txt = [System.IO.File]::ReadAllText($Layout.ConfigPs1, [System.Text.Encoding]::UTF8)
    $r += [PSCustomObject]@{
        Level  = $(if ($hasBom) { 'OK' } else { 'WARN' })
        Item   = '配置编码'
        Detail = $(if ($hasBom) { 'UTF-8 带 BOM' } else { '缺 BOM —— Windows PowerShell 5.1 读中文会乱码，可用 Fixed.cmd 修' })
    }
    $cr = ([regex]::Matches($txt, "`r")).Count
    if ($cr -gt 0) {
        $r += [PSCustomObject]@{ Level='WARN'; Item='配置换行'; Detail="含 $cr 个 CR（运行时文件约定纯 LF），可用 Fixed.cmd 归一" }
    }

    $vals = Get-ConfigValuesFromText -Text $txt
    $r += [PSCustomObject]@{ Level='OK'; Item='配置可解析'; Detail=("$($vals.Count) 个 CONFIG_* 值") }

    # 与模板比对字段齐全度（模板属于 confighost 组件；没装就没有可比对的骨架）
    $tplVals = $null
    $tplResolved = Get-TemplatePath -Layout $Layout
    if (Test-Path -LiteralPath $tplResolved -PathType Leaf) {
        $tplVals = Get-TemplateConfigValues -TemplatePath $tplResolved
    }
    if ($null -ne $tplVals) {
        $missing = @()
        foreach ($k in $tplVals.Keys) { if (-not $vals.Contains($k)) { $missing += $k } }
        if ($missing.Count) {
            $r += [PSCustomObject]@{ Level='FAIL'; Item='配置缺字段'; Detail=($missing -join ', ') }
        } else {
            $r += [PSCustomObject]@{ Level='OK'; Item='配置字段齐全'; Detail='与模板一致' }
        }
    }
    if ($txt -match '__DETECT_') {
        # 未替换的占位符 = 本机没探测到那个路径（典型：没装 dsh CLI）。
        # 这不是"装坏了"，而是"这台机器上那项需要用户自己填" ——
        # 判 FAIL 会让安装以退出码 1 结束，而实际上托盘/守护进程都能正常装。
        # 所以降为 WARN：安装成功，但提醒用户去配置窗口把那项填上。
        $r += [PSCustomObject]@{ Level='WARN'; Item='配置含未替换占位符'; Detail='这些项本机没探测到，请在配置窗口里手动填写真实路径' }
    }

    # 数值合法性（与 DshConfigHost 页面里的规则保持一致）
    $port = $vals['PORT']
    if ($port -is [int] -and ($port -lt 1 -or $port -gt 65535)) {
        $r += [PSCustomObject]@{ Level='FAIL'; Item='端口'; Detail="$port 不在 1-65535" }
    } elseif ($port) {
        $r += [PSCustomObject]@{ Level='OK'; Item='端口'; Detail="$port" }
    }
    $grace = $vals['LAUNCH_GRACE_SEC']; $hard = $vals['STARTUP_TIMEOUT_SEC']
    if ($grace -is [int] -and $hard -is [int] -and $grace -ge $hard) {
        $r += [PSCustomObject]@{ Level='WARN'; Item='宽限期/硬超时'; Detail="宽限期 $grace 须小于硬超时 $hard，否则端口永远等不到判死" }
    }
    foreach ($iv in @('PORT_CHECK_INTERVAL','PROC_CHECK_INTERVAL','DAEMON_PORT_ONLY_INTERVAL')) {
        if ($vals[$iv] -is [int] -and $vals[$iv] -eq 0) {
            $r += [PSCustomObject]@{ Level='FAIL'; Item="间隔 $iv"; Detail='为 0 会让主循环空转（实测日志 1 分钟涨 1.2 MB）' }
        }
    }

    # 四个路径是否指向真实存在的东西
    foreach ($k in @('NODE_EXE','DSH_CLI','DSH_HOME','WORKSPACE_DIR')) {
        $v = [string] $vals[$k]
        if (-not $v) { $r += [PSCustomObject]@{ Level='WARN'; Item="路径 $k"; Detail='为空' }; continue }
        if (Test-Path -LiteralPath $v) {
            $r += [PSCustomObject]@{ Level='OK'; Item="路径 $k"; Detail='存在' }
        } else {
            $r += [PSCustomObject]@{ Level='WARN'; Item="路径 $k"; Detail="不存在：$v" }
        }
    }

    # --- 托盘 JSON ---
    # R2 之后 daemonExe 是**相对安装根**的相对路径，但用户手上可能还有 0.3.0
    # 写下的绝对路径 JSON。所以两种形式都必须接受：相对路径按安装根解析成绝对
    # 路径后再比，绝对路径原样比。只比一种形式的话这里会永远 FAIL。
    if (Test-Path -LiteralPath $Layout.Json -PathType Leaf) {
        $jt = [System.IO.File]::ReadAllText($Layout.Json, [System.Text.Encoding]::UTF8)
        $deRaw = ([regex]::Match($jt, '"daemonExe"\s*:\s*"((?:\\.|[^"\\])*)"')).Groups[1].Value
        $deVal = ($deRaw -replace '\\\\','\')
        $deAbs = $deVal
        if ($deVal -and -not [System.IO.Path]::IsPathRooted($deVal)) {
            $deAbs = [System.IO.Path]::Combine($Layout.Root, $deVal)
        }
        if ($deAbs -and ($deAbs.TrimEnd('\') -ieq $Layout.DaemonExe.TrimEnd('\'))) {
            $r += [PSCustomObject]@{ Level='OK'; Item='DshLauncher.json daemonExe'; Detail='指向本目录' }
        } else {
            $r += [PSCustomObject]@{ Level='FAIL'; Item='DshLauncher.json daemonExe'
                Detail="指向别处：$deVal（应为相对路径 daemon\DshLauncherDaemon.exe）→ 运行 Initialization.cmd" }
        }
        $wp = ([regex]::Match($jt, '"webPort"\s*:\s*(\d+)')).Groups[1].Value
        if ($wp -and $port -and ([int]$wp -ne [int]$port)) {
            $r += [PSCustomObject]@{ Level='WARN'; Item='端口不一致'; Detail="托盘 webPort=$wp 而配置 CONFIG_PORT=$port" }
        }
    } else {
        $r += [PSCustomObject]@{ Level='FAIL'; Item='DshLauncher.json'; Detail='缺失' }
    }

    # --- 快捷方式：目标必须落在本安装目录内 ---
    # 全部按组件存在性判定：launcher 没装就不检查托盘那两个，daemon 没装就不检查
    # 守护进程那两个（R3 —— 没装不等于装坏）。
    try {
        $shell = New-Object -ComObject WScript.Shell

        # 根目录「双击启动托盘」的入口
        if (-not $hasLauncher) {
            $r += [PSCustomObject]@{ Level='INFO'; Item=$script:LauncherShortcutName
                Detail='未安装 launcher 组件，跳过' }
        } elseif (-not (Test-Path -LiteralPath $Layout.LauncherShortcut -PathType Leaf)) {
            $r += [PSCustomObject]@{ Level='FAIL'; Item=$script:LauncherShortcutName
                Detail='缺失（双击启动托盘的入口）→ 运行 Initialization.cmd' }
        } else {
            $lt = $shell.CreateShortcut($Layout.LauncherShortcut).TargetPath
            if (-not $lt -or -not (Test-Path -LiteralPath $lt)) {
                $r += [PSCustomObject]@{ Level='FAIL'; Item=$script:LauncherShortcutName
                    Detail="目标不存在：$lt → 运行 Initialization.cmd" }
            } elseif ($lt -ne $Layout.TrayExe) {
                $r += [PSCustomObject]@{ Level='WARN'; Item=$script:LauncherShortcutName
                    Detail="指向 $lt（期望托盘 EXE）→ 运行 Initialization.cmd 校正" }
            } else {
                $r += [PSCustomObject]@{ Level='OK'; Item=$script:LauncherShortcutName; Detail='指向托盘 EXE' }
            }
        }

        # 根目录「双击启动守护进程」的入口
        if (-not $hasDaemon) {
            $r += [PSCustomObject]@{ Level='INFO'; Item=$script:DaemonShortcutName
                Detail='未安装 daemon 组件，跳过' }
        } elseif (-not (Test-Path -LiteralPath $Layout.DaemonShortcut -PathType Leaf)) {
            $r += [PSCustomObject]@{ Level='FAIL'; Item=$script:DaemonShortcutName
                Detail='缺失（双击启动守护进程的入口）→ 运行 Initialization.cmd' }
        } else {
            $dt = $shell.CreateShortcut($Layout.DaemonShortcut).TargetPath
            if (-not $dt -or -not (Test-Path -LiteralPath $dt)) {
                $r += [PSCustomObject]@{ Level='FAIL'; Item=$script:DaemonShortcutName
                    Detail="目标不存在：$dt → 运行 Initialization.cmd" }
            } elseif ($dt -ne $Layout.DaemonExe) {
                $r += [PSCustomObject]@{ Level='WARN'; Item=$script:DaemonShortcutName
                    Detail="指向 $dt（期望 daemon EXE）→ 运行 Initialization.cmd 校正" }
            } else {
                $r += [PSCustomObject]@{ Level='OK'; Item=$script:DaemonShortcutName; Detail='指向 daemon EXE' }
            }
        }

        # launcher\ 下的两个自启源文件（Target 是 VBS 或托盘 EXE）
        foreach ($sc in (Get-AutostartShortcuts -Layout $Layout)) {
            # 按目标组件判定：目标落在 daemon\ 就归 daemon，否则归 launcher
            $owner = 'launcher'
            if ($sc.Target -and $sc.Target.StartsWith($Layout.Root + '\daemon', [StringComparison]::OrdinalIgnoreCase)) {
                $owner = 'daemon'
            }
            if ($owner -eq 'daemon' -and -not $hasDaemon) {
                $r += [PSCustomObject]@{ Level='INFO'; Item=$sc.Name; Detail='未安装 daemon 组件，跳过' }
                continue
            }
            if ($owner -eq 'launcher' -and -not $hasLauncher) {
                $r += [PSCustomObject]@{ Level='INFO'; Item=$sc.Name; Detail='未安装 launcher 组件，跳过' }
                continue
            }
            if (-not (Test-Path -LiteralPath $sc.Src -PathType Leaf)) {
                $r += [PSCustomObject]@{ Level='FAIL'; Item=$sc.Name; Detail='源文件缺失 → 运行 Initialization.cmd' }
                continue
            }
            $tp = $shell.CreateShortcut($sc.Src).TargetPath
            if (-not $tp -or -not (Test-Path -LiteralPath $tp)) {
                $r += [PSCustomObject]@{ Level='FAIL'; Item=$sc.Name; Detail="目标不存在：$tp → 运行 Initialization.cmd" }
            } elseif (-not $tp.StartsWith($Layout.Root, [StringComparison]::OrdinalIgnoreCase)) {
                $r += [PSCustomObject]@{ Level='FAIL'; Item=$sc.Name; Detail="指向安装目录之外：$tp → 运行 Initialization.cmd" }
            } else {
                $r += [PSCustomObject]@{ Level='OK'; Item=$sc.Name; Detail='目标在本目录内' }
            }
        }
    } catch {
        $r += [PSCustomObject]@{ Level='WARN'; Item='快捷方式检查'; Detail='读不了 .lnk（' + $_.Exception.Message + '）' }
    }

    # --- WebView2 Runtime：DshConfigHost 的前置（只有装了 confighost 才有意义）---
    # 先查文件系统（能拿到版本号，也不依赖 GUID 有没有变），再退回注册表。
    # 实测本机：EdgeWebView\Application\154.0.4258.62\msedgewebview2.exe
    #           注册表 HKLM:\SOFTWARE\WOW6432Node\Microsoft\EdgeUpdate\Clients
    #             \{F3017226-FE2A-4295-8BDF-00C3A9A7E4C5} 的 pv 同值
    if (-not $hasConfigHost) {
        $r += [PSCustomObject]@{ Level='INFO'; Item='WebView2 Runtime'; Detail='未安装 confighost 组件，跳过' }
    } else {
        $ver = $null
        foreach ($dir in @("${env:ProgramFiles(x86)}\Microsoft\EdgeWebView\Application",
                           "$env:ProgramFiles\Microsoft\EdgeWebView\Application")) {
            if (-not $dir -or -not (Test-Path -LiteralPath $dir)) { continue }
            foreach ($v in (Get-ChildItem -LiteralPath $dir -Directory -ErrorAction SilentlyContinue)) {
                if (Test-Path -LiteralPath ([System.IO.Path]::Combine($v.FullName, 'msedgewebview2.exe')) -PathType Leaf) {
                    $ver = $v.Name; break
                }
            }
            if ($ver) { break }
        }
        if (-not $ver) {
            foreach ($rk in ('HKLM:\SOFTWARE\WOW6432Node\Microsoft\EdgeUpdate\Clients\{F3017226-FE2A-4295-8BDF-00C3A9A7E4C5}',
                             'HKLM:\SOFTWARE\Microsoft\EdgeUpdate\Clients\{F3017226-FE2A-4295-8BDF-00C3A9A7E4C5}',
                             'HKCU:\Software\Microsoft\EdgeUpdate\Clients\{F3017226-FE2A-4295-8BDF-00C3A9A7E4C5}')) {
                if (Test-Path $rk) {
                    $pv = (Get-ItemProperty -Path $rk -Name pv -ErrorAction SilentlyContinue).pv
                    if ($pv) { $ver = $pv; break }
                }
            }
        }
        if ($ver) { $r += [PSCustomObject]@{ Level='OK'; Item='WebView2 Runtime'; Detail="已安装 $ver" } }
        else { $r += [PSCustomObject]@{ Level='WARN'; Item='WebView2 Runtime'; Detail='没找到，DshConfigHost 可能打不开（Win11 自带，Win10 随 Edge 安装）' } }
    }

    # --- 遗留协议注册（信息性）---
    if (Test-Path 'HKCU:\Software\Classes\dshlauncher') {
        $r += [PSCustomObject]@{ Level='WARN'; Item='遗留协议注册'; Detail='HKCU\Software\Classes\dshlauncher 仍在，可用 uninstall.cmd 清理' }
    }
    return $r
}

# 把体检结果按级别打印并计数。四级：OK / INFO / WARN / FAIL。
# INFO 用深灰色（信息，不是问题，不参与失败计数）。
function Show-Integrity {
    param([Parameter(Mandatory=$true)] $Layout)

    Write-Host ''
    Write-Host '── 数据校验 ────────────────────────────────────────────' -ForegroundColor Cyan
    $r = Test-InstallIntegrity -Layout $Layout
    foreach ($x in $r) {
        $col = switch ($x.Level) {
            'OK'   { 'Green' }
            'INFO' { 'DarkGray' }
            'WARN' { 'Yellow' }
            default { 'Red' }
        }
        $mark = switch ($x.Level) {
            'OK'   { '  ok ' }
            'INFO' { 'INFO' }
            'WARN' { 'WARN' }
            default { 'FAIL' }
        }
        Write-Host ("   [{0}] {1,-30} {2}" -f $mark, $x.Item, $x.Detail) -ForegroundColor $col
    }
    $nf = @($r | Where-Object { $_.Level -eq 'FAIL' }).Count
    $nw = @($r | Where-Object { $_.Level -eq 'WARN' }).Count
    $ni = @($r | Where-Object { $_.Level -eq 'INFO' }).Count
    Write-Host ''
    if ($nf -gt 0) {
        Write-Host ("   有 $nf 项不通过。多数可用 Fixed.cmd 修复；缺 DshConfigHost.exe 请先运行 src\confighost\build.cmd。") -ForegroundColor Red
    } elseif ($nw -gt 0) {
        Write-Host ("   全部关键项通过，$nw 项提醒。") -ForegroundColor Yellow
    } elseif ($ni -gt 0) {
        Write-Host ("   全部关键项通过，$ni 项因组件未安装而跳过（INFO）。") -ForegroundColor Green
    } else {
        Write-Host '   全部通过。' -ForegroundColor Green
    }
    return $r
}
# ============================================================================
#  「礼貌退出」命名事件的名字派生
# ============================================================================
#
#  托盘（C#）与守护进程（PS2EXE）各自建一个同名事件，外部（另一个托盘菜单项、
#  卸载脚本）Set 一下就请它自己退出。三方必须算出**逐字节相同**的名字，否则
#  谁也叫不动谁。
#
#  为什么不用 GetHashCode()：.NET 的字符串哈希跨进程随机化，两个进程算出来
#  不一样。必须用稳定的摘要算法。
#
#  为什么带 Local\ 前缀：事件是 per-session 的。托盘、守护进程、卸载器都是
#  同一登录会话里的 per-user 进程，这个前提成立；用 Global\ 反而会让
#  「另一个登录会话里的同名安装」互相干扰。
#
#  规范化只做两件事：去尾部分隔符、转小写。路径比较在 Windows 上本来就
#  大小写不敏感，而同一棵树可能以 F:\X 和 F:\X\ 两种形式被引用。
#
#  C# 侧唯一实现在 src\shared\ExitSignalName.cs，守护进程内联了一份
#  （它刻意不依赖 scripts\），三份一致性由 scripts\tests\ExitSignal.Tests.ps1
#  的跨语言 parity 与 DaemonPaths.Tests.ps1 的静态断言共同钉住。
function Get-ExitEventName {
    param(
        [Parameter(Mandatory=$true)][string] $InstallRoot,
        [Parameter(Mandatory=$true)][ValidateSet('Tray','Daemon')][string] $Component
    )

    $normalized = $InstallRoot.TrimEnd('\').ToLowerInvariant()
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try {
        $digest = $sha.ComputeHash([System.Text.Encoding]::UTF8.GetBytes($normalized))
    } finally {
        $sha.Dispose()
    }

    $suffix = -join ($digest[0..7] | ForEach-Object { $_.ToString('x2') })
    return ('Local\DshLauncher.{0}.Exit.{1}' -f $Component, $suffix)
}
# 请求某个组件礼貌退出，并等它真的消失。
# 返回 $true 表示「已经没有该组件的进程在跑」。
#
# 只发信号，不 Kill —— 是否升级到强杀由调用方决定（卸载里默认强杀，
# 用 -NoKillRunning 关掉）。
#
# 为什么按组件分开等而不是一起发：守护进程活着会拉起 node，托盘活着不会。
# 卸载里必须先请走守护进程，再处理托盘，顺序在调用方保证。
function Request-GracefulExit {
    param(
        [Parameter(Mandatory=$true)][string] $InstallRoot,
        [Parameter(Mandatory=$true)][ValidateSet('Tray','Daemon')][string] $Component,
        [int] $WaitMs = 10000
    )

    $procName = if ($Component -eq 'Tray') { 'DshLauncher' } else { 'DshLauncherDaemon' }

    $alive = @(Get-Process -Name $procName -ErrorAction SilentlyContinue)
    if ($alive.Count -eq 0) { return $true }

    $eventName = Get-ExitEventName -InstallRoot $InstallRoot -Component $Component
    try {
        $ev = [System.Threading.EventWaitHandle]::OpenExisting($eventName)
        try { [void]$ev.Set() } finally { $ev.Dispose() }
    } catch {
        # 进程在跑但没有退出事件：旧版本，或者还在启动过程中。
        # 不抛：调用方会走强杀路径。
        return $false
    }

    $waited = 0
    while ($waited -lt $WaitMs) {
        $left = @(Get-Process -Name $procName -ErrorAction SilentlyContinue)
        if ($left.Count -eq 0) { return $true }
        Start-Sleep -Milliseconds 100
        $waited += 100
    }
    return (@(Get-Process -Name $procName -ErrorAction SilentlyContinue).Count -eq 0)
}
