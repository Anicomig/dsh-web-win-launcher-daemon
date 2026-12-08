# ========== DSH Launcher Daemon ==========
# DSH（DeepSeek Harness）Web 守护进程 - 自动监控、启动、崩溃重启 dsh web
#
# 守护目标：node.exe "<dsh>\lib\bin.js" web --host <host> --port <port> --no-open
# 健康判据：TCP 端口监听（主） + node 进程指纹（辅）

# ========== Script parameters ==========
#
# MUST be the first statement in this file (comments may precede it, code may not):
# PowerShell only accepts a param() block before any other executable statement, and
# PS2EXE-generated hosts bind these the same way an ordinary .ps1 does.
#
# -PrintPaths is a diagnostic short-circuit: resolve the paths, emit one line of JSON,
# exit 0. It deliberately runs BEFORE the config is read, before the log directory is
# created and before the daemon loop, so it is safe to call on a machine that has no
# config at all.
#
# -OutFile exists for the -noConsole build: that host has no stdout and turns every
# output object into a MessageBox, which hangs a windowless process forever. Always
# pass -OutFile when probing a compiled exe.
[CmdletBinding()]
param(
    # Only resolve the paths and print them, then exit. Does not read the config,
    # does not create the log directory, does not enter the daemon loop.
    [switch] $PrintPaths,

    # Override the directory the exe lives in. Diagnostics and tests only.
    [string] $ExeDir,

    # Override the data directory (priority 1 of the data-dir rule). When empty,
    # $env:DSH_LAUNCHER_DATA (priority 2) applies.
    [string] $DataDir,

    # Where -PrintPaths writes its single JSON line. When empty it goes to stdout,
    # which is ONLY safe for an un-compiled .ps1 run.
    [string] $OutFile
)

# Release version, read from this exe's own PE version resource.
#
# Why read it instead of hardcoding: the version is baked in at build time by
# src\daemon\build.cmd (PS2EXE -version, sourced from build\version.json). The
# PE resource is therefore already the truth, and a literal here would be a
# second copy that drifts the moment someone forgets to bump it.
#
# Reading it also removes a class of confusion: previously the exe's file
# properties and this log line could disagree, because Build-Release.ps1 only
# rewrites the *release tree copy* of this script and never recompiles the exe.
#
# Scope note: only the compiled exe matters. Running this .ps1 directly (source
# testing) would make MainModule.FileName point at powershell.exe and report
# PowerShell's own version; that case is deliberately not handled — the script
# is not meant to run standalone.
$script:DAEMON_VERSION = 'unknown'
try {
    $selfExe = [System.Diagnostics.Process]::GetCurrentProcess().MainModule.FileName
    if ($selfExe -and (Test-Path -LiteralPath $selfExe)) {
        $selfInfo = [System.Diagnostics.FileVersionInfo]::GetVersionInfo($selfExe)
        if ($selfInfo.FileVersion) { $script:DAEMON_VERSION = $selfInfo.FileVersion }
    }
} catch {
    # Never let a version lookup stop the daemon from starting.
}

# Resolve the application directory.
#
# Under PS2EXE-compiled hosts (verified with PS2EXE 1.0.18, -noConsole) BOTH
# $PSScriptRoot and $MyInvocation.MyCommand.Path are EMPTY; the module instead
# provides the predefined $ScriptRoot variable. The exe path is kept as a last
# resort so the script also works under unusual hosts.
# -ExeDir wins over every auto-detected value: it is how the path probe asks
# "what would you compute if you were installed here?".
$script:APP_DIR = if ($ExeDir) {
    $ExeDir
} elseif ($PSScriptRoot) {
    $PSScriptRoot
} elseif ($ScriptRoot) {
    $ScriptRoot
} else {
    try {
        Split-Path -Parent ([System.Diagnostics.Process]::GetCurrentProcess().MainModule.FileName)
    } catch {
        $PSScriptRoot
    }
}

# ========== Path resolution ==========
#
# Single source of truth for every path this process derives from its own location.
# The rules are written down in docs/path-rules.md (F1-F6 + the 14 field names); the
# C# side (LauncherPaths.PathResolver) implements exactly the same rules and
# scripts/tests/PathParity.Tests.ps1 locks the two together, so the field names below
# must stay byte-identical to §1.2 of docs/superpowers/plans/interfaces.md.
#
# Install root = the PARENT of the component exe directory. All three components sit
# one level below the root (launcher\, confighost\, daemon\), so one rule covers all.
function Resolve-DaemonPaths {
    param(
        [Parameter(Mandatory = $true)][string] $ExeDir,
        [string] $DataDirOverride
    )

    # Join-Path validates the drive and returns $null for a drive that does not exist
    # (Z:\nope -> Join-Path 'Z:\nope' '_backup' is empty), while System.IO.Path.Combine
    # just concatenates. The C# side (src/shared/PathResolver.cs) uses Path.Combine,
    # and T7 compares the two byte for byte, so use the same primitive here.
    # It also keeps the probe usable for hypothetical layouts on absent drives.
    function __Join([string] $base, [string] $leaf) {
        return [System.IO.Path]::Combine($base, $leaf)
    }

    $exeFull = $ExeDir
    try {
        $exeFull = (Resolve-Path -LiteralPath $ExeDir -ErrorAction Stop).Path
    } catch {
        # Keep the probe usable for a directory that does not exist yet (fresh install
        # probing, tests of hypothetical layouts) instead of throwing.
        $exeFull = [System.IO.Path]::GetFullPath($ExeDir)
    }
    $exeFull = $exeFull.TrimEnd('\')
    $root = (Split-Path -Parent $exeFull)
    if ($root) { $root = $root.TrimEnd('\') }
    if (-not $root) {
        # Degenerate input (e.g. a drive root): there is no parent to install under.
        # Fail loudly instead of building paths out of an empty string.
        throw "Cannot derive an install root from exeDir '$ExeDir' (no parent directory)."
    }

    # Data directory priority, verbatim from docs/path-rules.md:
    #   1. explicit override   2. DSH_LAUNCHER_DATA   3. <root>\data exists   4. APPDATA
    # Rule 3 tests for the DIRECTORY, not install.json, so a dev tree can create the
    # marker first and the config second (no chicken-and-egg).
    # Override values are used VERBATIM: no TrimEnd, no absolutization (C# matches).
    $override = $DataDirOverride
    if (-not $override) { $override = $env:DSH_LAUNCHER_DATA }
    if ($override) {
        $data = $override
    } elseif (Test-Path -LiteralPath (__Join $root 'data') -PathType Container) {
        $data = __Join $root 'data'
    } else {
        $data = __Join $env:APPDATA 'DshLauncher'
    }

    $launcherDir   = __Join $root 'launcher'
    $daemonDir     = __Join $root 'daemon'
    $configHostDir = __Join $root 'confighost'

    # The 14 fields, in the order fixed by interfaces.md §1.2.
    return [PSCustomObject]@{
        InstallRoot   = $root
        DataDir       = $data
        LogDir        = (__Join $root 'log')
        LauncherDir   = $launcherDir
        DaemonDir     = $daemonDir
        ConfigHostDir = $configHostDir
        DaemonExe     = (__Join $daemonDir 'DshLauncherDaemon.exe')
        TrayExe       = (__Join $launcherDir 'DshLauncher.exe')
        ConfigHostExe = (__Join $configHostDir 'DshConfigHost.exe')
        DaemonConfig  = (__Join $data 'DshLauncherDaemon_Config.ps1')
        TrayJson      = (__Join $data 'DshLauncher.json')
        DefaultsJson  = (__Join $data 'defaults.json')
        InstallJson   = (__Join $data 'install.json')
        BackupDir     = (__Join $data '_backup')
    }
}

# -PrintPaths short-circuit. It MUST stay above the config load and the log directory
# creation: the whole point is to answer "which paths would you use?" on a machine
# where the config may be missing or broken.
if ($PrintPaths) {
    $paths = Resolve-DaemonPaths -ExeDir $script:APP_DIR -DataDirOverride $DataDir
    $json = $paths | ConvertTo-Json -Compress
    if ($OutFile) {
        # UTF-8 without BOM, CRLF-free: a machine-readable one-liner.
        [System.IO.File]::WriteAllText($OutFile, $json, (New-Object System.Text.UTF8Encoding($false)))
    } else {
        # stdout is only safe for an un-compiled .ps1; the -noConsole exe turns this
        # write into a MessageBox and never returns. Pass -OutFile for the exe.
        $json
    }
    exit 0
}

# Config file loading.
#
# Two traps are handled here; both were verified by experiment on this machine.
#
# 1. Execution policy. Windows defaults to RemoteSigned, which REFUSES to
#    dot-source a local unsigned .ps1 ("未进行数字签名"). PS2EXE-compiled hosts do
#    not pass -ExecutionPolicy Bypass, so that refusal is the normal case rather
#    than an edge case, and a windowless host has no console to reveal it.
#    Parsing the file text into a ScriptBlock avoids the policy gateway.
#
# 2. Scope. A ScriptBlock invoked from INSIDE a function defines its variables in
#    that function's scope, so they disappear when it returns. Measured directly:
#    an inner probe read CONFIG_PORT=3099 while the enclosing script read $null,
#    which made every CONFIG_* value look missing and sent the daemon into an
#    unbounded launch loop. The load is therefore inlined at script top level and
#    deliberately NOT wrapped in a function.
# Every path below comes from Resolve-DaemonPaths: the data directory is no longer
# next to the exe (it is %APPDATA%\DshLauncher for a real install, <root>\data for a
# dev tree), so the config file and the log directory must not be derived from
# $script:APP_DIR any more.
$script:PATHS = Resolve-DaemonPaths -ExeDir $script:APP_DIR -DataDirOverride $DataDir

$script:CONFIG_FILE = $script:PATHS.DaemonConfig
$script:CONFIG_ERROR = $null
$script:CONFIG_RAW = $null

if (-not (Test-Path -LiteralPath $script:CONFIG_FILE)) {
    $script:CONFIG_ERROR = "missing file: $script:CONFIG_FILE"
} else {
    try {
        $script:CONFIG_RAW = Get-Content -LiteralPath $script:CONFIG_FILE -Raw -Encoding UTF8
    } catch {
        $script:CONFIG_ERROR = "unreadable: $($_.Exception.Message)"
    }

    if (-not $script:CONFIG_ERROR) {
        if (-not $script:CONFIG_RAW -or $script:CONFIG_RAW.Trim().Length -eq 0) {
            $script:CONFIG_ERROR = "empty file: $script:CONFIG_FILE"
        } else {
            try {
                . ([ScriptBlock]::Create($script:CONFIG_RAW))
            } catch {
                $script:CONFIG_ERROR = "evaluation error: $($_.Exception.Message)"
            }
            if (-not $script:CONFIG_ERROR) {
                $probe = Get-Variable -Name CONFIG_PORT -ValueOnly -ErrorAction SilentlyContinue
                if ($null -eq $probe) {
                    $script:CONFIG_ERROR = "text evaluated but defined no CONFIG_* variables"
                }
            }
        }
    }
}

# Guard against the empty-config failure mode: every path and port below would
# become $null, Start-Process would be called with an empty file name, and the
# main loop would spin without ever sleeping (observed: 1.2 MB log per minute).
function Test-ConfigComplete {
    $required = @(
        'CONFIG_NODE_EXE', 'CONFIG_DSH_CLI', 'CONFIG_DSH_HOME', 'CONFIG_DSH_PROFILE',
        'CONFIG_PORT', 'CONFIG_HOST',
        'CONFIG_PORT_CHECK_INTERVAL', 'CONFIG_PROC_CHECK_INTERVAL',
        'CONFIG_DAEMON_PORT_ONLY_INTERVAL', 'CONFIG_LAUNCH_GRACE_SEC',
        'CONFIG_STARTUP_TIMEOUT_SEC', 'CONFIG_RESTART_BACKOFF_MAX_SEC'
    )
    $bad = @()
    foreach ($name in $required) {
        $v = Get-Variable -Name $name -ValueOnly -ErrorAction SilentlyContinue
        if ($null -eq $v) { $bad += $name; continue }
        if ($v -is [string] -and $v.Trim().Length -eq 0) { $bad += $name }
        if ($v -is [int] -or $v -is [double] -or $v -is [long]) {
            if ($v -le 0) { $bad += "$name=$v" }
        }
    }
    return $bad
}

# Log Directory: <installRoot>\log (resolved above; NOT under the data directory)
$script:LOG_DIR = $script:PATHS.LogDir
if (-not (Test-Path $script:LOG_DIR)) {
    New-Item -Path $script:LOG_DIR -ItemType Directory -Force | Out-Null
}

# Create log info file (once, never overwritten)
$infoFile = Join-Path $script:LOG_DIR "日志说明.txt"
if (-not (Test-Path $infoFile)) {
    $info = @"
DSH 日志文件说明
====================

守护进程日志（实时追加）:
  文件: dsh_daemon_YYYY-MM-DD-HH-mm_ss.log
  说明: 记录守护状态切换、重启事件、退避与错误信息

dsh web 输出日志（进程退出后落盘）:
  文件: web_YYYY-MM-DD-HH-mm_ss.log
  说明: 捕获 dsh web 的标准输出
        就绪时会打印 "dsh web: http://127.0.0.1:3080/?token=..."（含一次性进程令牌）

DSH 结构化日志（实时写入）:
  路径: %DSH_HOME%\logs\
  说明: DSH 自身的会话与启动诊断日志，实时可用
"@
    Set-Content -Path $infoFile -Value $info -Encoding UTF8
}

# Process Identity
$script:PROCESS_NAME = "DshLauncherDaemon"
try { $Host.UI.RawUI.WindowTitle = $script:PROCESS_NAME } catch { }

# Log Function
$script:LOG_FILE = Join-Path $script:LOG_DIR ("dsh_daemon_{0}.log" -f (Get-Date -Format "yyyy-MM-dd-HH-mm_ss"))

function Write-Log {
    param([string]$Message)
    $ts = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
    $line = "[$ts] $Message"
    try {
        Add-Content -Path $script:LOG_FILE -Value $line -Encoding UTF8 -ErrorAction Stop
    } catch {
        # Never let logging failure kill the daemon
    }
}

# ---- 礼貌退出 -------------------------------------------------------------
#
# 为什么需要：这个进程是 PS2EXE 编译的无控制台 exe，主循环是 while ($true)，
# 没有任何输入通道。外部（托盘菜单、卸载脚本）只能 Kill —— 那样它来不及写完
# 日志，调用方也无法区分「正常退出」和「被杀」。
#
# 实现要点（均在本机实测）：
#   * 命名 EventWaitHandle 在 PS 5.1 与 PS2EXE 无控制台宿主里都可用。
#   * 把 Start-Sleep 换成 WaitOne：信号到达时立刻返回，不用等满一个轮询周期
#     （ACTIVE 状态的轮询间隔是 15 秒，否则用户会觉得「点了没反应」）。
#   * 在函数里 exit 能终止整个 PS2EXE 宿主（实测退出码 0，后续语句不执行）。
#   * 这段必须放在 Write-Log 定义之后：下面几处都要写日志。
#
# 事件名派生与 scripts\_Common.ps1 的 Get-ExitEventName、
# src\shared\ExitSignalName.cs 的 ExitSignalName.For 必须逐字节一致。
# 守护进程刻意不 dot-source _Common.ps1（它是独立产物，自带一份路径实现），
# 所以这里内联一份；三份一致性由 ExitSignal.Tests.ps1 的跨语言 parity 与
# DaemonPaths.Tests.ps1 的静态断言共同钉住。
function Get-DaemonExitEventName {
    param([string] $InstallRoot)

    $normalized = $InstallRoot.TrimEnd('\').ToLowerInvariant()
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try {
        $digest = $sha.ComputeHash([System.Text.Encoding]::UTF8.GetBytes($normalized))
    } finally {
        $sha.Dispose()
    }
    $suffix = -join ($digest[0..7] | ForEach-Object { $_.ToString('x2') })
    return ('Local\DshLauncher.Daemon.Exit.{0}' -f $suffix)
}

$script:EXIT_EVENT = $null
try {
    $exitEventName = Get-DaemonExitEventName -InstallRoot $script:PATHS.InstallRoot
    $script:EXIT_EVENT = New-Object System.Threading.EventWaitHandle(
        $false, [System.Threading.EventResetMode]::AutoReset, $exitEventName)
    Write-Log "Exit event ready: $exitEventName"
} catch {
    # 建不出来不致命：进程照常工作，只是不能被礼貌地请退。
    $script:EXIT_EVENT = $null
    Write-Log "Exit event unavailable: $($_.Exception.Message)"
}

function Stop-DaemonNow {
    param([string] $Why)

    Write-Log "=== exiting ($Why) ==="
    if ($script:EXIT_EVENT) {
        try { $script:EXIT_EVENT.Close() } catch { }
        $script:EXIT_EVENT = $null
    }
    exit 0
}

# Start-Sleep 的替代：可被退出信号打断。
# 没有事件对象时退化成普通 Start-Sleep，行为与改动前完全一致。
function Wait-ExitOrSleep {
    param([int] $Seconds)

    if (-not $script:EXIT_EVENT) {
        Start-Sleep -Seconds $Seconds
        return
    }
    if ($script:EXIT_EVENT.WaitOne($Seconds * 1000)) {
        Stop-DaemonNow 'graceful exit requested'
    }
}

# Config sanity gate. Never enter the daemon loop with an incomplete config:
# an empty config previously produced an unbounded launch loop.
$script:CONFIG_PROBLEMS = @(Test-ConfigComplete)

# These two checks read the values defensively: Test-ConfigComplete may already
# have flagged them, and referencing an undefined variable under Set-StrictMode or
# a future strict mode would raise instead of reporting.
$profileValue = Get-Variable -Name CONFIG_DSH_PROFILE -ValueOnly -ErrorAction SilentlyContinue
if ($profileValue -and $profileValue.ToString().ToLower() -eq "desktop") {
    $script:CONFIG_PROBLEMS += "CONFIG_DSH_PROFILE=desktop (reserved by the Electron app; dsh refuses to boot it)"
}

$extraArgs = Get-Variable -Name CONFIG_EXTRA_ARGS -ValueOnly -ErrorAction SilentlyContinue
if ($null -eq $extraArgs) {
    $CONFIG_EXTRA_ARGS = @()
} elseif ($extraArgs -isnot [array]) {
    # Keep it an array even when the config declares a bare string.
    $CONFIG_EXTRA_ARGS = @($extraArgs)
}

if ($script:CONFIG_PROBLEMS.Count -gt 0) {
    Write-Log "FATAL: configuration is incomplete, refusing to start"
    Write-Log "  Config file: $script:CONFIG_FILE"
    if ($script:CONFIG_ERROR) { Write-Log "  Load error : $script:CONFIG_ERROR" }
    Write-Log "  Missing/invalid: $($script:CONFIG_PROBLEMS -join ', ')"
    Write-Log "  Check that the file defines every CONFIG_* value (see DshLauncherDaemon_Config.ps1)."
    # Deliberately no dialog: this program must stay completely windowless.
    # The log line above is the durable record of the failure.
    exit 1
}

# Record the resolved configuration once, so a silent misconfiguration is
# always diagnosable from the log alone.
Write-Log ("Config loaded from {0} (error={1})" -f $script:CONFIG_FILE, [bool]$script:CONFIG_ERROR)

# Elevation is deliberately NOT requested.
#
# This daemon only probes a TCP port, starts node.exe, and writes its own log
# directory - none of which needs administrator rights. An earlier revision
# self-elevated with `Start-Process -Verb RunAs`, which had two bad effects:
#
#   1. A UAC prompt on every start, including at boot.
#   2. The running daemon became High-integrity, and Windows forbids a
#      Medium-integrity process from terminating a High-integrity one. The tray
#      companion therefore could never implement "stop daemon".
#
# The check below is now diagnostic only: it records whether we happen to be
# elevated, but never re-launches the process.
function Test-Admin {
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object Security.Principal.WindowsPrincipal($identity)
    return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

Write-Log ("Elevated: {0} (not requested; this daemon does not need it)" -f (Test-Admin))

# Single-instance check: exit if another instance is already running
$currentExePath = if ($MyInvocation.MyCommand.Path) {
    $MyInvocation.MyCommand.Path
} else {
    try {
        [System.Diagnostics.Process]::GetCurrentProcess().MainModule.FileName
    } catch {
        $null
    }
}
if ($currentExePath) {
    $currentExeName = [System.IO.Path]::GetFileNameWithoutExtension((Split-Path -Leaf $currentExePath))
    if ($currentExeName) {
        $existingProcs = Get-Process -Name $currentExeName -ErrorAction SilentlyContinue
        if ($existingProcs) {
            foreach ($p in $existingProcs) {
                if ($p.Id -ne $PID) {
                    Write-Log "Another instance already running (PID=$($p.Id)), exiting"
                    exit 0
                }
            }
        }
    }
}

$script:PROFILE_DIR = Join-Path (Join-Path $CONFIG_DSH_HOME "profiles") $CONFIG_DSH_PROFILE

Write-Log "=== DSH daemon started (PID=$PID, Name=$script:PROCESS_NAME) ==="
Write-Log "Version: $script:DAEMON_VERSION"
Write-Log "Host: AppDir=$script:APP_DIR, ExeHost=$($PSVersionTable.PSEdition), Compiled=$([string]::IsNullOrEmpty($PSScriptRoot))"
Write-Log "Config: Host=$CONFIG_HOST, Port=$CONFIG_PORT, Profile=$CONFIG_DSH_PROFILE"
Write-Log "Intervals: Short=$CONFIG_PORT_CHECK_INTERVAL/$CONFIG_PROC_CHECK_INTERVAL sec, Long=$CONFIG_DAEMON_PORT_ONLY_INTERVAL sec"
Write-Log "Grace: launch=$CONFIG_LAUNCH_GRACE_SEC sec, hardTimeout=$CONFIG_STARTUP_TIMEOUT_SEC sec, backoffMax=$CONFIG_RESTART_BACKOFF_MAX_SEC sec"
Write-Log "NodeExe: $CONFIG_NODE_EXE"
Write-Log "DshCli: $CONFIG_DSH_CLI"
Write-Log "DshHome: $CONFIG_DSH_HOME"
Write-Log "ProfileDir: $script:PROFILE_DIR"
Write-Log "WorkspaceDir: $CONFIG_WORKSPACE_DIR"
Write-Log "DshLogs: $(Join-Path $CONFIG_DSH_HOME 'logs')"

# Start dsh web
# Output is buffered; the file is written when the process exits (crash post-mortem).
# The readiness line "dsh web: http://.../?token=..." is captured here.
function Start-DshWeb {
    # Pre-flight validation: fail loudly instead of spinning silently
    $missing = @()
    if (-not (Test-Path $CONFIG_NODE_EXE)) { $missing += $CONFIG_NODE_EXE }
    if (-not (Test-Path $CONFIG_DSH_CLI))  { $missing += $CONFIG_DSH_CLI }
    if (-not (Test-Path $script:PROFILE_DIR)) { $missing += $script:PROFILE_DIR }

    if ($missing.Count -gt 0) {
        foreach ($m in $missing) { Write-Log "FATAL: required path missing: $m" }
        if (-not (Test-Path $script:PROFILE_DIR)) {
            Write-Log "HINT: profile '$CONFIG_DSH_PROFILE' is not initialized; run: dsh plugin --profile $CONFIG_DSH_PROFILE install"
        }
        return $false
    }

    # Pin the harness home explicitly (PS 5.1 has no Start-Process -Environment)
    $env:DSH_HOME = $CONFIG_DSH_HOME
    $env:DSH_PROFILE_DIR = $script:PROFILE_DIR

    $argList = @("`"$($CONFIG_DSH_CLI)`"", "web", "--host", $CONFIG_HOST, "--port", "$CONFIG_PORT")
    if ($CONFIG_NO_OPEN) { $argList += "--no-open" }
    if ($CONFIG_EXTRA_ARGS -and $CONFIG_EXTRA_ARGS.Count -gt 0) { $argList += $CONFIG_EXTRA_ARGS }
    $argString = $argList -join " "

    $workDir = if ($CONFIG_WORKSPACE_DIR -and (Test-Path $CONFIG_WORKSPACE_DIR)) { $CONFIG_WORKSPACE_DIR } else { $script:APP_DIR }

    if ($CONFIG_GATEWAY_LOG_ENABLED) {
        $ts = Get-Date -Format "yyyy-MM-dd-HH-mm_ss"
        $webLog = Join-Path $script:LOG_DIR ("web_{0}.log" -f $ts)
        Write-Log "Starting dsh web (output -> $webLog)"
        Write-Log "  node $argString  (cwd=$workDir)"
        $child = Start-Process -FilePath $CONFIG_NODE_EXE `
            -ArgumentList $argString `
            -WorkingDirectory $workDir `
            -WindowStyle Hidden `
            -RedirectStandardOutput $webLog `
            -PassThru
    } else {
        Write-Log "Starting dsh web (no log capture)"
        Write-Log "  node $argString  (cwd=$workDir)"
        $child = Start-Process -FilePath $CONFIG_NODE_EXE `
            -ArgumentList $argString `
            -WorkingDirectory $workDir `
            -WindowStyle Hidden `
            -PassThru
    }

    # Remember the child we spawned. PID liveness is reliable even where
    # Get-CimInstance Win32_Process is denied (verified: it returns nothing from an
    # elevated host), whereas command-line fingerprinting silently degrades to 0.
    if ($child) {
        $script:CHILD_PID = $child.Id
        Write-Log "  child PID = $($child.Id)"
    } else {
        $script:CHILD_PID = $null
    }
    return $true
}

# Port Detection
function Test-PortListening {
    try {
        $listeners = [System.Net.NetworkInformation.IPGlobalProperties]::GetIPGlobalProperties().GetActiveTcpListeners()
    } catch {
        Write-Log "WARN: port probe failed: $($_.Exception.Message)"
        return $false
    }
    foreach ($ep in $listeners) {
        if ($ep.Port -eq $CONFIG_PORT) { return $true }
    }
    return $false
}

# Process Detection.
#
# Primary signal is the PID we spawned ourselves: it needs no WMI and keeps
# working where CIM is denied. The command-line fingerprint remains as a
# best-effort fallback for hosts where process enumeration is permitted.
function Get-DshWebProcessCount {
    $matched = 0

    if ($script:CHILD_PID) {
        $alive = Get-Process -Id $script:CHILD_PID -ErrorAction SilentlyContinue
        if ($alive) { $matched++ }
    }

    try {
        $procs = Get-CimInstance Win32_Process -Filter "Name='node.exe'" -ErrorAction Stop
    } catch {
        # Denied from an elevated host; the PID check above still applies.
        return $matched
    }

    foreach ($p in $procs) {
        if ($script:CHILD_PID -and $p.ProcessId -eq $script:CHILD_PID) { continue }
        $cmdLine = if ($p.CommandLine) { $p.CommandLine } else { "" }
        $exePath = if ($p.ExecutablePath) { $p.ExecutablePath } else { "" }
        if (($cmdLine -imatch 'deepseek-ai') -and
            ($cmdLine -imatch 'bin\.js') -and
            ($cmdLine -imatch '\bweb\b') -and
            ($exePath -ieq $CONFIG_NODE_EXE)) {
            $matched++
        }
    }
    return $matched
}

# Restart Guard: launch grace window + exponential backoff
$script:lastLaunchAt   = $null
$script:consecFailures = 0
# PID of the child we spawned; the primary liveness signal.
$script:CHILD_PID      = $null

function Test-CanRestart {
    $now = Get-Date
    if ($script:lastLaunchAt) {
        $elapsed = ($now - $script:lastLaunchAt).TotalSeconds
        if ($elapsed -lt $CONFIG_LAUNCH_GRACE_SEC) {
            Write-Log "[GRACE] launched ${elapsed}s ago, holding until grace window ($CONFIG_LAUNCH_GRACE_SEC s) elapses"
            Wait-ExitOrSleep -Seconds $CONFIG_PORT_CHECK_INTERVAL
            return $false
        }
    }
    if ($script:consecFailures -gt 1) {
        $backoff = [Math]::Min([Math]::Pow(2, $script:consecFailures), $CONFIG_RESTART_BACKOFF_MAX_SEC)
        Write-Log "[BACKOFF] ${backoff}s after $($script:consecFailures) consecutive failed launches"
        Wait-ExitOrSleep -Seconds $backoff
    }
    return $true
}

function Invoke-Launch {
    if (-not (Test-CanRestart)) { return }
    $ok = Start-DshWeb
    $script:lastLaunchAt = Get-Date
    if ($ok) {
        Wait-ExitOrSleep -Seconds $CONFIG_PROC_CHECK_INTERVAL
    } else {
        $script:consecFailures++
    }
}

# Main Daemon Loop
$script:STATE_WAITING = 0
$script:STATE_ACTIVE = 1

$portListening = Test-PortListening
if ($portListening) {
    $currentState = $script:STATE_ACTIVE
    Write-Log "Initial state: ACTIVE (port $CONFIG_PORT already listening, no action needed)"
} else {
    $currentState = $script:STATE_WAITING
    Write-Log "Initial state: WAITING (port $CONFIG_PORT not listening, will start dsh web)"
    Invoke-Launch
}

while ($true) {
    $portListening = Test-PortListening

    if ($currentState -eq $script:STATE_WAITING) {
        if ($portListening) {
            $currentState = $script:STATE_ACTIVE
            $script:consecFailures = 0
            Write-Log "STATE: WAITING -> ACTIVE (port $CONFIG_PORT now listening)"
            Wait-ExitOrSleep -Seconds $CONFIG_DAEMON_PORT_ONLY_INTERVAL
            continue
        }

        # Not listening: respect the grace window before declaring failure
        if ($script:lastLaunchAt) {
            $since = ((Get-Date) - $script:lastLaunchAt).TotalSeconds
            if ($since -lt [double]$CONFIG_LAUNCH_GRACE_SEC) {
                Wait-ExitOrSleep -Seconds $CONFIG_PORT_CHECK_INTERVAL
                continue
            }
            if ($since -ge [double]$CONFIG_STARTUP_TIMEOUT_SEC) {
                Write-Log "[WAITING] startup hard timeout ($([Math]::Round($since,1))s), forcing a fresh launch"
                Invoke-Launch
                if (-not $portListening) { Wait-ExitOrSleep -Seconds $CONFIG_PORT_CHECK_INTERVAL }
                continue
            }
        }

        Wait-ExitOrSleep -Seconds $CONFIG_PORT_CHECK_INTERVAL
        $procCount = Get-DshWebProcessCount

        if ($procCount -eq 0) {
            Write-Log "[WAITING] No dsh web process, restarting..."
            Invoke-Launch
        }
    } else {
        if ($portListening) {
            Wait-ExitOrSleep -Seconds $CONFIG_DAEMON_PORT_ONLY_INTERVAL
        } else {
            $currentState = $script:STATE_WAITING
            Write-Log "STATE: ACTIVE -> WAITING (port $CONFIG_PORT no longer listening)"
            Write-Log "[WAITING] dsh web crashed or exited, will restart..."
            Invoke-Launch
        }
    }
}
