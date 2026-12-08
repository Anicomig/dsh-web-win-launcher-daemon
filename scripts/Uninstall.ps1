#
#     Uninstall.ps1 - 卸载（三段式，逐项问，默认全部不动）
#
#     三段各自管什么
#     --------------
#     [1] 清理「安装数据」= 安装时写到安装目录**之外**的东西
#           · %LOCALAPPDATA%\DshConfigHost      （DshConfigHost 的 WebView2 缓存，可再生）
#           · 启动文件夹里的两个自启 .lnk        （只认这两个确切文件名）
#           · HKCU\Software\Classes\dshlauncher （老版本遗留的协议注册，新版根本不注册）
#         注意：不包含安装目录里的任何东西。
#
#     [2] 删除「安装目录」= 清空本文件夹的内容
#           · 保留：无（_backup 已随用户数据移到数据目录，安装根下没有要留的东西）
#           · 需要额外输入确认词
#           · 正在使用的文件可能删不掉，会列出来让你手动处理
#
#     [3] 清理「用户数据」= 你在本机产生的东西，**整个数据目录**
#           · DshLauncherDaemon_Config.ps1 / DshLauncher.json / defaults.json
#             / install.json / _backup\
#         如果第 [2] 步选了删除安装目录，这一步**自动跳过** —— 目录都没了，再清就没意义。
#
#     ⚠️ 安全闸（必须有）
#     -----------------
#     本脚本既可能从**安装根外的 scripts\** 启动（双击 uninstall.cmd 时
#     $PSScriptRoot 是仓库/发行包的 scripts\，推导出的"安装根"是它的上一级），
#     也可能由 uninstall.exe 传 -Root 启动。第 [2] 段会**删掉安装根下的所有内容**，
#     没有闸的话从 scripts\ 误启动一次就会把整个仓库删掉。
#     所以算出 $root 之后、任何删除之前，先检查「像不像一个安装根」：
#     有 daemon\DshLauncherDaemon.exe 或 launcher\DshLauncher.exe 或 uninstall.exe
#     才算。不像 -> 打印原因并 exit 2，一个文件都不动。
#
#     默认值一律是「不」。不申请管理员权限。
#
#     测试用开关（普通用户不需要）
#     --------------------------
#       -DryRun            只打印将要做什么，一个文件都不动
#       -Answer1/2/3 yes|no 预先给定答案，跳过提问
#       -Root <路径>       对指定目录操作（配合临时克隆做验证）
#       -DataDir <路径>    指定数据目录（默认走 Get-DataDir 规则）
#       -StartupDir <路径> 指定启动文件夹（默认真实位置）
#
#     用法
#     ----
#     双击 ..\scripts\uninstall.cmd，或者：
#         powershell -NoProfile -ExecutionPolicy Bypass -File scripts\Uninstall.ps1

[CmdletBinding()]
param(
    [string]  $Root,
    [string]  $DataDir,
    [switch]  $DryRun,
    # 以下两个仅供测试注入，默认走真实位置
    [string]  $StartupDir,
    [string]  $LocalAppDataDir,
    [string]  $Answer1,
    [string]  $Answer2,
    [string]  $Answer3,
    [switch]  $Yes,
    # 礼貌退出超时后是否**不**强制结束仍活着的托盘/守护进程。
    #
    # 默认（不带这个开关）= 强杀。理由：卸载的目就是把文件删干净，
    # 留一个卡住的进程只会让用户看到"卸载了但文件夹还在"。
    # 带 -NoKillRunning 时保持旧行为：只报告，不动手。
    #
    # 注意：**这个开关只管托盘与守护进程，不管 node**。
    # dsh web 的 node 进程一律不碰（用户明确要求），它在托盘菜单里有
    # 自己的开关项，由用户主动操作。
    [switch]  $NoKillRunning,
    # 供自动化/测试使用：跳过第 [2] 步的确认词输入。
    # 双击 uninstall.cmd 时不带这个参数，仍然必须手输确认词。
    [switch]  $ForceDeleteDir,
    # 遗留协议注册键。**只为让测试能指向一个假键**（避免误删真机上的那个），
    # 默认值就是历史版本注册的位置，行为不变。
    [string]  $LegacyProtocolRegKey = 'HKCU:\Software\Classes\dshlauncher'
)

$ErrorActionPreference = 'Stop'

. (Join-Path $PSScriptRoot '_Common.ps1')

$CONFIRM_WORD = '确认删除安装目录'

function Ask-YesNo {
    param(
        [Parameter(Mandatory=$true)][string] $Question,
        [string] $Preset
    )
    if ($Preset) {
        $yes = ($Preset -match '^(y|yes)$')
        Write-Host ("   {0} {1}（预设）" -f $Question, $(if ($yes) { '是' } else { '否' })) -ForegroundColor Gray
        return $yes
    }
    $ans = Read-Host ("{0} [y/N]" -f $Question)
    return ($ans -match '^(y|Y|yes|YES)$')
}

function Describe-Targets {
    param([string[]] $Paths)
    foreach ($p in $Paths) {
        if (Test-Path -LiteralPath $p) {
            $it = Get-Item -LiteralPath $p
            if ($it.PSIsContainer) {
                $n = @(Get-ChildItem -LiteralPath $p -Recurse -File -Force -ErrorAction SilentlyContinue).Count
                Write-Host ("      · {0}   （目录，{1} 个文件）" -f $p, $n) -ForegroundColor DarkGray
            } else {
                Write-Host ("      · {0}   （{1:N0} B）" -f $p, $it.Length) -ForegroundColor DarkGray
            }
        } else {
            Write-Host ("      · {0}   （不存在，跳过）" -f $p) -ForegroundColor DarkGray
        }
    }
}

function Remove-Target {
    param([string] $Path, [string] $Label)
    if (-not (Test-Path -LiteralPath $Path)) { return }
    if ($DryRun) { Write-Host ("      [DryRun] 将删除 {0}" -f $Path) -ForegroundColor Magenta; return }
    try {
        Remove-Item -LiteralPath $Path -Recurse -Force
        Write-Host ("      [OK] 已删除 {0}" -f $Label) -ForegroundColor Green
    } catch {
        Write-Host ("      [跳过] {0} 删不掉：{1}" -f $Label, $_.Exception.Message) -ForegroundColor Yellow
        Add-Problem ("无法删除 " + $Path)
    }
}

try {
    Clear-Problems
    $root   = Get-InstallRoot -ScriptsDir $PSScriptRoot -Override $Root

    # ---- 安全闸：不像安装根就拒绝，一个文件都不动 ----
    # 覆盖三种情况：
    #   ① 从 scripts\uninstall.cmd 误启动（仓库根没有 daemon\ / launcher\ / uninstall.exe）→ 拒绝
    #   ② 由 uninstall.exe 传 -Root 正常卸载（根下有 uninstall.exe）→ 通过
    #   ③ 用户手工 -Root 指到错误目录（不像安装根）→ 拒绝
    $looksLikeInstall = (Test-Path -LiteralPath ([System.IO.Path]::Combine($root, 'daemon\DshLauncherDaemon.exe')) -PathType Leaf) -or
                        (Test-Path -LiteralPath ([System.IO.Path]::Combine($root, 'launcher\DshLauncher.exe')) -PathType Leaf) -or
                        (Test-Path -LiteralPath ([System.IO.Path]::Combine($root, 'uninstall.exe')) -PathType Leaf)
    if (-not $looksLikeInstall) {
        Write-Host ''
        Write-Host ("拒绝删除：{0} 不像一个安装根（缺 daemon\DshLauncherDaemon.exe、launcher\DshLauncher.exe 与 uninstall.exe）。" -f $root) -ForegroundColor Red
        Write-Host '  如果安装目录在别处，请用 -Root <路径> 明确指定。' -ForegroundColor Yellow
        Write-Host '  本脚本没有改动任何文件。' -ForegroundColor Yellow
        Write-Host ''
        exit 2
    }

    $data   = Get-DataDir -InstallRoot $root -Override $DataDir
    $layout = Get-Layout -Root $root -DataDir $data
    $startup = $StartupDir
    if (-not $startup) { $startup = [Environment]::GetFolderPath([Environment+SpecialFolder]::Startup) }
    $lad = $LocalAppDataDir
    if (-not $lad) { $lad = $env:LOCALAPPDATA }
    $udf = [System.IO.Path]::Combine($lad, 'DshConfigHost')
    $regKey  = $LegacyProtocolRegKey

    # ---- 「程序和功能」里属于本次安装根的那些条目 ----
    #
    # 我们自己的安装器在 [Registry] 段写了一条 HKCU\...\Uninstall\{AppId}_is1，
    # 它的 UninstallString 指向 <安装根>\uninstall.exe。卸载时要把这条也清掉，
    # 否则用户会在「程序和功能」里留一个指向已删除目录的死条目。
    #
    # 匹配方式：拿每个条目的 UninstallString 找本次安装根。
    # 用 IndexOf(..., OrdinalIgnoreCase) 而不是 -like —— 路径里的 [ ] 在
    # 通配符里有特殊含义，-like 会误匹配或漏匹配；PowerShell 5.1 也没有
    # String.Contains(string, StringComparison) 这个重载。
    $arpRoot = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall'
    $arpKeys = @()
    if (Test-Path -LiteralPath $arpRoot) {
        foreach ($k in @(Get-ChildItem -LiteralPath $arpRoot -ErrorAction SilentlyContinue)) {
            $us = $null
            try {
                $us = (Get-ItemProperty -LiteralPath $k.PSPath -Name 'UninstallString' -ErrorAction SilentlyContinue).UninstallString
            } catch { $us = $null }
            if ($us -and $us.IndexOf($root, [System.StringComparison]::OrdinalIgnoreCase) -ge 0) {
                $arpKeys += $k
            }
        }
    }

    Write-Host ''
    Write-Host '=====================================================' -ForegroundColor Yellow
    Write-Host '  DSH Web Launcher Daemon - 卸载' -ForegroundColor Yellow
    Write-Host '=====================================================' -ForegroundColor Yellow
    Write-Host ("   安装根目录: {0}" -f $layout.Root)    -ForegroundColor DarkGray
    Write-Host ("   数据目录:   {0}" -f $layout.DataDir) -ForegroundColor DarkGray
    if ($DryRun) {
        Write-Host '  *** DryRun 模式：只演示，不会改动任何东西 ***' -ForegroundColor Magenta
    }

    # 正在运行的程序会锁住文件，导致卸载留下残骸。
    #
    # 两条硬规则：
    #
    # ① **只认本安装根下的进程**。以前只按进程名匹配，结果是：对着一棵假安装根
    #    DryRun，它把另一棵树（dev 树 / 另一个安装）里的 DshLauncherDaemon 也报
    #    了出来（实测 PID 43776）。真卸载会因此白等，还往 Problems 里写假残留。
    #    归属判定用 Win32_Process.ExecutablePath 是否以 <安装根>\ 开头。
    #    拿不到 ExecutablePath（权限不足）时按「不属于本安装」处理 —— 宁可漏报，
    #    不可误拦：误拦会让一次正常卸载卡住。
    #
    # ② **先礼貌退出，超时才强杀**。托盘与守护进程都建了命名退出事件
    #    （Local\DshLauncher.<组件>.Exit.<sha256 前 8 字节>），Set 一下它们就
    #    自己退，日志也写得完整。强杀是兜底：旧版本没有退出事件，或者进程卡死。
    #    默认就强杀（用户选定），用 -NoKillRunning 关掉。
    function Get-DshRunning {
        param([string] $InstallRoot)

        $prefix = $InstallRoot.TrimEnd('\') + '\'
        $found = @()

        foreach ($pn in @('DshConfigHost', 'DshLauncher', 'DshLauncherDaemon')) {
            $procs = @(Get-CimInstance Win32_Process -Filter "Name='$pn.exe'" -ErrorAction SilentlyContinue)
            foreach ($p in $procs) {
                $exe = $p.ExecutablePath
                if (-not $exe) { continue }
                if ($exe.IndexOf($prefix, [System.StringComparison]::OrdinalIgnoreCase) -ne 0) { continue }

                $found += [PSCustomObject]@{
                    Name    = $pn
                    Pid     = $p.ProcessId
                    ExePath = $exe
                }
            }
        }
        return ,$found
    }

    $running = Get-DshRunning -InstallRoot $root
    if ($running.Count -gt 0) {
        Write-Host ''
        Write-Host '   下列程序正在运行，它们锁着要删的文件：' -ForegroundColor Yellow
        foreach ($r in $running) {
            Write-Host ('     · {0} (PID {1})' -f $r.Name, $r.Pid) -ForegroundColor Yellow
        }
        Write-Host ''

        if ($DryRun) {
            Write-Host '   [DryRun] 跳过等待（真实卸载会在这里请它们退出）' -ForegroundColor Magenta
        }
        else {
            # 守护进程先请走：它活着会按 CONFIG_PORT_CHECK_INTERVAL（默认 2 秒）
            # 轮询端口，把 node 重新拉起来。托盘先走反而会留下孤儿。
            Write-Host '   正在请求它们退出（礼貌退出，不是强杀）…' -ForegroundColor White

            $daemonOk = Request-GracefulExit -InstallRoot $root -Component 'Daemon' -WaitMs 10000
            if ($daemonOk) { Write-Host '     · 守护进程已退出' -ForegroundColor Green }
            else { Write-Host '     · 守护进程没有响应退出请求' -ForegroundColor Yellow }

            $trayOk = Request-GracefulExit -InstallRoot $root -Component 'Tray' -WaitMs 10000
            if ($trayOk) { Write-Host '     · 托盘已退出' -ForegroundColor Green }
            else { Write-Host '     · 托盘没有响应退出请求' -ForegroundColor Yellow }

            # 配置窗口没有退出事件（它是普通窗口程序），只能 CloseMainWindow。
            foreach ($w in @(Get-Process -Name 'DshConfigHost' -ErrorAction SilentlyContinue)) {
                try {
                    $exe = $null
                    try { $exe = $w.MainModule.FileName } catch { $exe = $null }
                    if (-not $exe) { continue }
                    if ($exe.IndexOf($root.TrimEnd('\') + '\', [System.StringComparison]::OrdinalIgnoreCase) -ne 0) { continue }
                    if ($w.CloseMainWindow()) {
                        [void]$w.WaitForExit(5000)
                        Write-Host '     · 配置窗口已关闭' -ForegroundColor Green
                    }
                } catch { }
            }

            # 兜底：礼貌退出失败就强杀（默认行为，-NoKillRunning 可关）。
            $still = Get-DshRunning -InstallRoot $root
            if ($still.Count -gt 0) {
                if ($NoKillRunning) {
                    Write-Host ''
                    Write-Host '   仍在运行：' -ForegroundColor Red
                    foreach ($s in $still) {
                        Write-Host ('     · {0} (PID {1})' -f $s.Name, $s.Pid) -ForegroundColor Red
                    }
                    Write-Host '   带了 -NoKillRunning，不会强制结束它们。' -ForegroundColor Yellow
                    Write-Host '   继续卸载会留下删不掉的文件。' -ForegroundColor Yellow
                    Add-Problem ('卸载时这些程序仍在运行，相关文件会残留: ' +
                                 (($still | ForEach-Object { $_.Name }) -join '、'))
                }
                else {
                    foreach ($s in $still) {
                        try {
                            Stop-Process -Id $s.Pid -Force -ErrorAction Stop
                            Write-Host ('     · 已强制结束 {0} (PID {1})' -f $s.Name, $s.Pid) -ForegroundColor Yellow
                        } catch {
                            Write-Host ('     · 强制结束 {0} (PID {1}) 失败：{2}' -f $s.Name, $s.Pid, $_.Exception.Message) -ForegroundColor Red
                        }
                    }
                    Start-Sleep -Milliseconds 500
                }
            }

            $left = Get-DshRunning -InstallRoot $root
            if ($left.Count -eq 0) {
                Write-Host '   已全部退出，继续。' -ForegroundColor Green
            } else {
                $names = ($left | ForEach-Object { $_.Name }) -join '、'
                Write-Host ''
                Write-Host ("   仍然在运行：{0}" -f $names) -ForegroundColor Red
                Write-Host '   继续卸载会留下删不掉的文件。' -ForegroundColor Red
                Add-Problem ("卸载时这些程序仍在运行，相关文件会残留: " + $names)
            }
        }
    }

    # ---------- [1] 安装数据 ----------
    Write-Host ''
    Write-Host '[1/3] 清理安装数据（写在安装目录之外的东西）' -ForegroundColor White
    Write-Host '        · DshConfigHost 的 WebView2 缓存（可再生，不含你的配置）' -ForegroundColor Gray
    Write-Host '        · 启动文件夹里的两个自启 .lnk（只认这两个确切文件名）' -ForegroundColor Gray
    Write-Host '        · 开始菜单与桌面上的快捷方式（指向本安装目录的那些）' -ForegroundColor Gray
    Write-Host '        · 老版本遗留的 dshlauncher:// 协议注册（新版根本不注册）' -ForegroundColor Gray
    Write-Host '        · 「程序和功能」里指向本安装目录的条目' -ForegroundColor Gray
    Describe-Targets @($udf, (Join-Path $startup 'LaunchDshLauncherDaemon.lnk'),
                          (Join-Path $startup 'LaunchDshLauncher.lnk'))

    # 开始菜单组与桌面快捷方式：它们由 Inno 的 [Icons] 段创建，但本项目
    # Uninstallable=no（用自研 uninstall.exe），所以 Inno 的卸载器不会管它们，
    # 我们以前也没管 —— 结果是卸载后开始菜单里留下 4 个指向已删目录的死图标
    # （实测：安装到 F:\Programs\DshLauncher 后卸载，组里 4 个 .lnk 的
    # TargetPath 全部指向已不存在的 exe）。
    #
    # 清理方式：**按 TargetPath 是否落在本安装根下判定**，而不是按组名硬编码。
    # 组名可能被用户在安装时改过；而"目标在本安装根下"才是"这个图标属于本安装"
    # 的定义。逐个删 .lnk，组空了再删组目录 —— 组里若还有别人的图标，保留。
    $startMenuGroup = Join-Path (Join-Path $env:APPDATA 'Microsoft\Windows\Start Menu\Programs') 'DSH Web Launcher'
    $desktopDir = [Environment]::GetFolderPath([Environment+SpecialFolder]::Desktop)
    if (-not $desktopDir) { $desktopDir = Join-Path $env:USERPROFILE 'Desktop' }

    $ownedShortcuts = @()
    $rootPrefix = $root.TrimEnd('\') + '\'
    foreach ($dir in @($startMenuGroup, $desktopDir)) {
        if (-not (Test-Path -LiteralPath $dir)) { continue }
        foreach ($lnk in @(Get-ChildItem -LiteralPath $dir -Filter '*.lnk' -File -Force -ErrorAction SilentlyContinue)) {
            $target = $null
            try {
                $sh = New-Object -ComObject WScript.Shell
                $target = $sh.CreateShortcut($lnk.FullName).TargetPath
            } catch { $target = $null }
            if (-not $target) { continue }
            if ($target.IndexOf($rootPrefix, [System.StringComparison]::OrdinalIgnoreCase) -eq 0) {
                $ownedShortcuts += $lnk
            }
        }
    }

    if ($ownedShortcuts.Count -gt 0) {
        Write-Host ('        · 快捷方式 {0} 个（开始菜单 / 桌面，目标在本安装目录下）' -f $ownedShortcuts.Count) -ForegroundColor DarkGray
    } else {
        Write-Host '        · 快捷方式 （没有指向本安装目录的图标）' -ForegroundColor DarkGray
    }

    Write-Host ("        · 注册表 {0}  存在 = {1}" -f $regKey, (Test-Path $regKey)) -ForegroundColor DarkGray
    if ($arpKeys.Count -gt 0) {
        foreach ($k in $arpKeys) {
            $dn = $null
            try { $dn = (Get-ItemProperty -LiteralPath $k.PSPath -Name 'DisplayName' -ErrorAction SilentlyContinue).DisplayName } catch { $dn = $null }
            Write-Host ("        · 程序条目 {0}   （{1}）" -f $k.PSChildName, $(if ($dn) { $dn } else { '无 DisplayName' })) -ForegroundColor DarkGray
        }
    } else {
        Write-Host '        · 程序条目 （没有指向本安装目录的条目）' -ForegroundColor DarkGray
    }

    $do1 = Ask-YesNo -Question '   要清理这些安装数据吗？' -Preset $(if ($Yes) { 'y' } else { $Answer1 })
    if ($do1) {
        Remove-Target -Path $udf -Label 'WebView2 缓存目录'
        foreach ($n in @('LaunchDshLauncherDaemon.lnk','LaunchDshLauncher.lnk')) {
            Remove-Target -Path (Join-Path $startup $n) -Label "启动项 $n"
        }
        foreach ($lnk in $ownedShortcuts) {
            Remove-Target -Path $lnk.FullName -Label ("快捷方式 " + $lnk.Name)
        }
        # 组里如果已经空了（只剩我们自己删掉的那些），连组目录一起删；
        # 还有别人的图标就留着，并说一句，避免"我删了别人的东西"。
        if (Test-Path -LiteralPath $startMenuGroup) {
            $leftInGroup = @(Get-ChildItem -LiteralPath $startMenuGroup -Force -ErrorAction SilentlyContinue)
            if ($leftInGroup.Count -eq 0) {
                if ($DryRun) { Write-Host "      [DryRun] 将删除空组目录 $startMenuGroup" -ForegroundColor Magenta }
                else {
                    try {
                        Remove-Item -LiteralPath $startMenuGroup -Force -ErrorAction Stop
                        Write-Host '      [OK] 已删除空的开始菜单组' -ForegroundColor Green
                    } catch {
                        Write-Host ("      [提示] 开始菜单组目录删不掉：{0}" -f $_.Exception.Message) -ForegroundColor DarkGray
                    }
                }
            } else {
                Write-Host ('      [保留] 开始菜单组里还有 {0} 项不属于本安装，未删除' -f $leftInGroup.Count) -ForegroundColor DarkGray
            }
        }
        if (Test-Path $regKey) {
            if ($DryRun) { Write-Host "      [DryRun] 将删除注册表 $regKey" -ForegroundColor Magenta }
            else {
                Remove-Item -Path $regKey -Recurse -Force
                Write-Host '      [OK] 已删除遗留协议注册' -ForegroundColor Green
            }
        }
        foreach ($k in $arpKeys) {
            if ($DryRun) { Write-Host ("      [DryRun] 将删除程序条目 {0}" -f $k.PSChildName) -ForegroundColor Magenta }
            else {
                try {
                    Remove-Item -LiteralPath $k.PSPath -Recurse -Force
                    Write-Host ("      [OK] 已删除程序条目 {0}" -f $k.PSChildName) -ForegroundColor Green
                } catch {
                    Write-Host ("      [跳过] 程序条目 {0} 删不掉：{1}" -f $k.PSChildName, $_.Exception.Message) -ForegroundColor Yellow
                    Add-Problem ("无法删除程序条目 " + $k.PSPath)
                }
            }
        }
    } else {
        Write-Host '      未清理安装数据' -ForegroundColor DarkGray
    }

    # ---------- [2] 安装目录 ----------
    Write-Host ''
    Write-Host '[2/3] 删除安装目录的内容' -ForegroundColor White
    Write-Host ("      位置：{0}" -f $root) -ForegroundColor DarkGray
    # 根目录两个快捷方式在安装目录里，随它一起删；单独点出来是为了让用户知道
    # 「双击入口也会消失」，而不是以为只剩一个空壳。
    Write-Host ('        · 含 {0} 与 {1}（双击启动的入口）' -f $script:LauncherShortcutName, $script:DaemonShortcutName) -ForegroundColor Gray
    # _backup 已随用户数据移到数据目录，安装根下没有要保留的东西
    $keep = @()
    Write-Host '        · 不保留任何条目（用户数据在数据目录，由第 [3] 段负责）' -ForegroundColor DarkGray
    $do2 = $false
    if (-not (Ask-YesNo -Question '   要删除安装目录里的内容吗？' -Preset $(if ($Yes) { 'y' } else { $Answer2 }))) {
        Write-Host '      未删除安装目录' -ForegroundColor DarkGray
    } else {
        if ($DryRun) {
            $do2 = $true
            Write-Host '      [DryRun] 跳过确认词输入，仅演示' -ForegroundColor Magenta
        } elseif ($ForceDeleteDir) {
            $do2 = $true
            Write-Host '      （带了 -ForceDeleteDir，跳过确认词）' -ForegroundColor Yellow
        } else {
            Write-Host ''
            Write-Host ('   这一步不可撤销。请输入「{0}」确认：' -f $CONFIRM_WORD) -ForegroundColor Red
            $ans = Read-Host '   确认词'
            if ($ans -ne $CONFIRM_WORD) {
                Write-Host '   确认词不匹配，跳过删除安装目录。' -ForegroundColor DarkGray
            } else { $do2 = $true }
        }
    }

    if ($do2) {
        # 删除要**重试**：刚退出的进程可能还有句柄没释放完（尤其是托盘写完
        # tray_*.log 之后的一两秒）。删一次就放弃会留下残骸 —— 实测就是这样：
        # launcher\ 与 daemon\ 两个目录连同里面的 exe 一起留在了安装根。
        function Remove-TreeWithRetry {
            param([string] $Path, [int] $Attempts = 4)

            for ($i = 1; $i -le $Attempts; $i++) {
                try {
                    if (-not (Test-Path -LiteralPath $Path)) { return $true }
                    Remove-Item -LiteralPath $Path -Recurse -Force -ErrorAction Stop
                    return $true
                } catch {
                    if ($i -lt $Attempts) { Start-Sleep -Milliseconds (300 * $i) }
                }
            }
            return (-not (Test-Path -LiteralPath $Path))
        }

        $locked = @()
        # scripts\ 排到最后删：本脚本自己就住在这里，先删它会让后半程失去依托
        $children = @(Get-ChildItem -LiteralPath $root -Force |
                      Sort-Object { if ($_.Name -eq 'scripts') { 1 } else { 0 } })
        foreach ($child in $children) {
            if ($keep -contains $child.Name) { continue }
            if ($DryRun) { Write-Host ("      [DryRun] 将删除 {0}" -f $child.FullName) -ForegroundColor Magenta; continue }
            if (Remove-TreeWithRetry -Path $child.FullName) {
                Write-Host ("      [OK] 已删除 {0}" -f $child.Name) -ForegroundColor Green
            } else {
                $locked += $child.Name
                Write-Host ("      [占用] {0} 删不掉（文件被占用）" -f $child.Name) -ForegroundColor Yellow
            }
        }

        # 子项都删干净后，安装根本身也要删 —— 否则会留下一个空壳目录，
        # 用户看到"卸载了但文件夹还在"。这一步失败不影响结论（可能是用户在里面）。
        if (-not $DryRun) {
            $remaining = @(Get-ChildItem -LiteralPath $root -Force -ErrorAction SilentlyContinue |
                           Where-Object { $keep -notcontains $_.Name })
            if ($remaining.Count -eq 0) {
                try {
                    Remove-Item -LiteralPath $root -Force -ErrorAction Stop
                    Write-Host ("      [OK] 已删除安装根目录本身 {0}" -f $root) -ForegroundColor Green
                } catch {
                    Write-Host ("      [提示] 安装根目录删不掉（可能被资源管理器占用）：{0}" -f $root) -ForegroundColor DarkGray
                }
            } else {
                Write-Host ''
                Write-Host ('   安装根里还剩 {0} 项没删掉：' -f $remaining.Count) -ForegroundColor Yellow
                foreach ($r in $remaining) { Write-Host ("     · {0}" -f $r.Name) -ForegroundColor Yellow }
            }
        }

        if ($locked.Count) {
            Write-Host ''
            Write-Host ('   这些删不掉（多半还在运行）：{0}' -f ($locked -join '、')) -ForegroundColor Yellow
            Write-Host '   退出相关程序后重新运行一次本脚本即可清干净。' -ForegroundColor DarkGray
            Add-Problem ('部分条目未能删除: ' + ($locked -join '、'))
        }

        # log\ 单独解释。这是唯一一个「本脚本故意不去解决」的占用：
        # CONFIG_GATEWAY_LOG_ENABLED = $true 时守护进程用 -RedirectStandardOutput
        # 把 dsh web 的 stdout 写进 <安装根>\log\web_*.log，句柄由 node 继承。
        # 守护进程退出后**句柄仍在 node 手里**（实测：独占打开失败；杀掉 node
        # 后才成功）。而本脚本按用户要求不碰 node，所以只能如实报告。
        if ($locked -contains 'log') {
            Write-Host ''
            Write-Host '   关于 log\：' -ForegroundColor Yellow
            Write-Host '     dsh web（node）正在运行，它持有 <安装根>\log\web_*.log 的文件句柄。' -ForegroundColor Yellow
            Write-Host '     本脚本不会结束 node 进程，所以 log\ 这次删不掉。' -ForegroundColor Yellow
            Write-Host '     要清干净：先在托盘菜单里点「关闭 dsh web」，再重新运行一次卸载。' -ForegroundColor Gray
        }
    }

    # ---------- [3] 用户数据 ----------
    Write-Host ''
    Write-Host '[3/3] 清理用户数据（你在本机产生的东西）' -ForegroundColor White
    if ($do2) {
        Write-Host '      安装目录已在上一步清空，这一步没有意义，自动跳过。' -ForegroundColor DarkGray
    } else {
        # 目标 = 整个数据目录（配置 / 托盘 JSON / defaults / install.json / _backup）
        Describe-Targets @($layout.DataDir)
        $do3 = Ask-YesNo -Question '   要删除整个用户数据目录（配置、token、defaults、备份）吗？' -Preset $Answer3
        if ($do3) {
            Remove-Target -Path $layout.DataDir -Label '用户数据目录'
        } else {
            Write-Host '      未清理用户数据' -ForegroundColor DarkGray
        }
    }

    Write-Host ''
    Write-Host '说明：dsh web 的 node 进程与开机自启的开关状态不受本脚本影响；' -ForegroundColor DarkGray
    Write-Host '      要停服务请在托盘菜单里操作。' -ForegroundColor DarkGray
    Write-Host ''
    Show-Summary -Layout $layout
    Write-Host ''
    exit 0
}
catch {
    Write-Host ''
    Write-Host '卸载失败：' -ForegroundColor Red
    Write-Host ("   {0}" -f $_.Exception.Message) -ForegroundColor Red
    Write-Host ''
    exit 1
}
