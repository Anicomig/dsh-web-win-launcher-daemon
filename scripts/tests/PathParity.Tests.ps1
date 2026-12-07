# scripts/tests/PathParity.Tests.ps1
# Task 7：跨语言路径一致性 —— 机械证明 PS 与 C# 两套**独立实现**对同一组输入
# 解析出**完全相同**的 14 个字段（interfaces.md §1.2 / docs/path-rules.md §4）。
#
# 两侧都是真实现，测试不自己算期望值来"自证"：
#   PS 侧：powershell -File src\daemon\DshLauncherDaemon.ps1 -PrintPaths -ExeDir <p> -OutFile <json>
#   C# 侧：dist\tools\pathprobe\pathprobe.exe <exeDir> [dataDirOverride]   （stdout 一行 JSON）
# 两侧的 JSON 都是各自实现算出来的，测试只负责逐字段比对。
#
# 约定（interfaces.md §0）：
#   * 探针一律走 -OutFile，不依赖 daemon 的 stdout（§0 的 noConsole MessageBox 陷阱）。
#   * 任何"先断言文件存在再调用"的地方都有显式 Test-Path + Assert-True 守卫（§0.5 红灯守卫）。
#   * 本文件所有脚本级临时变量一律 $__dsh 前缀（§0.12）；绝不调用 $script:Failures.Clear()。
#   * 构造假设路径一律用 [System.IO.Path]::Combine，不用 Join-Path（§0.14）。
. (Join-Path $PSScriptRoot 'TestFramework.ps1')

$__dshRepo    = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
$__dshDaemon  = [System.IO.Path]::Combine($__dshRepo, 'src\daemon\DshLauncherDaemon.ps1')
$__dshProbe   = [System.IO.Path]::Combine($__dshRepo, 'dist\tools\pathprobe\pathprobe.exe')
$__dshProject = [System.IO.Path]::Combine($__dshRepo, 'src\tools\pathprobe\pathprobe.csproj')
$__dshPwsh    = [System.IO.Path]::Combine($env:SystemRoot, 'System32\WindowsPowerShell\v1.0\powershell.exe')

# interfaces.md §1.2 的 14 个字段，顺序即契约
$__dshFields = @(
    'InstallRoot', 'DataDir', 'LogDir', 'LauncherDir', 'DaemonDir', 'ConfigHostDir',
    'DaemonExe', 'TrayExe', 'ConfigHostExe', 'DaemonConfig', 'TrayJson',
    'DefaultsJson', 'InstallJson', 'BackupDir'
)
$__dshFieldOrder = $__dshFields -join ','

# ─────────────────────────────── 原生进程调用 ───────────────────────────────
# 用 ProcessStartInfo + MSVC 命令行引号规则显式拼参数，而不是依赖 PowerShell 5.1
# 的 native argument 拼接：后者对"带空格的路径 + 尾部反斜杠"会吃掉收尾引号，
# 而尾部反斜杠正是本测试必须覆盖的用例之一。
function ConvertTo-DshNativeArg {
    param([string] $Value)

    $v = [string]$Value
    if ($v.Length -gt 0 -and $v -notmatch '[\s"]') { return $v }

    $sb = New-Object System.Text.StringBuilder
    [void]$sb.Append('"')
    $__dshBackslashes = 0
    foreach ($__dshCh in $v.ToCharArray()) {
        if ($__dshCh -eq '\') {
            $__dshBackslashes++
            continue
        }
        if ($__dshCh -eq '"') {
            [void]$sb.Append(('\' * (2 * $__dshBackslashes + 1)))
            [void]$sb.Append('"')
            $__dshBackslashes = 0
            continue
        }
        if ($__dshBackslashes -gt 0) {
            [void]$sb.Append(('\' * $__dshBackslashes))
            $__dshBackslashes = 0
        }
        [void]$sb.Append($__dshCh)
    }
    if ($__dshBackslashes -gt 0) { [void]$sb.Append(('\' * (2 * $__dshBackslashes))) }
    [void]$sb.Append('"')
    return $sb.ToString()
}

function Invoke-DshNative {
    param(
        [string] $FilePath,
        [string[]] $Arguments,
        [string] $WorkingDirectory,
        [switch] $Utf8Output
    )

    $__dshPsi = New-Object System.Diagnostics.ProcessStartInfo
    $__dshPsi.FileName = $FilePath
    $__dshPsi.Arguments = (@($Arguments) | ForEach-Object { ConvertTo-DshNativeArg $_ }) -join ' '
    $__dshPsi.UseShellExecute = $false
    $__dshPsi.CreateNoWindow = $true
    $__dshPsi.RedirectStandardOutput = $true
    $__dshPsi.RedirectStandardError = $true
    if ($WorkingDirectory) { $__dshPsi.WorkingDirectory = $WorkingDirectory }
    if ($Utf8Output) {
        $__dshPsi.StandardOutputEncoding = New-Object System.Text.UTF8Encoding($false)
        $__dshPsi.StandardErrorEncoding = New-Object System.Text.UTF8Encoding($false)
    }

    $__dshProc = [System.Diagnostics.Process]::Start($__dshPsi)

    # 两路管道必须**同时**读：先读完 stdout 再读 stderr 会死锁 ——
    # 子进程往 stderr 写满 64 KB 管道缓冲后就阻塞，而父进程正卡在 stdout 的
    # ReadToEnd() 上等子进程退出。红灯阶段 PS 侧会喷大量错误，实测必挂。
    $__dshOutTask = $__dshProc.StandardOutput.ReadToEndAsync()
    $__dshErrTask = $__dshProc.StandardError.ReadToEndAsync()

    # 兜底超时：-noConsole 的 MessageBox 陷阱会挂住子进程，
    # 测试宁可红也不许整个套件卡死。
    $__dshExited = $__dshProc.WaitForExit(120000)
    if (-not $__dshExited) {
        try { $__dshProc.Kill() } catch { }
        try { [void]$__dshProc.WaitForExit(5000) } catch { }
        Add-Failure ('子进程 120s 未退出，已强杀：{0} {1}' -f $FilePath, $__dshPsi.Arguments)
    }

    $__dshStdOut = ''
    $__dshStdErr = ''
    try { $__dshStdOut = $__dshOutTask.Result } catch { }
    try { $__dshStdErr = $__dshErrTask.Result } catch { }

    $__dshExitCode = -1
    if ($__dshExited) { $__dshExitCode = $__dshProc.ExitCode }

    return [PSCustomObject]@{
        ExitCode    = $__dshExitCode
        StdOut      = $__dshStdOut
        StdErr      = $__dshStdErr
        CommandLine = $__dshPsi.Arguments
        TimedOut    = (-not $__dshExited)
    }
}

# ─────────────────────────────── 两侧探针 ───────────────────────────────
# PS 侧：daemon 的 -PrintPaths 短路。JSON 必须来自 -OutFile。
function Get-DshPsProbe {
    param([string] $ExeDir, [string] $Override, [string] $Cwd, [string] $OutFile)

    $__dshArgv = @(
        '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $__dshDaemon,
        '-PrintPaths', '-ExeDir', $ExeDir, '-OutFile', $OutFile
    )
    if ($Override) { $__dshArgv += @('-DataDir', $Override) }

    $__dshRun = Invoke-DshNative -FilePath $__dshPwsh -Arguments $__dshArgv -WorkingDirectory $Cwd

    $__dshText = $null
    $__dshJson = $null
    if (Test-Path -LiteralPath $OutFile -PathType Leaf) {
        $__dshText = [System.IO.File]::ReadAllText($OutFile)
        Remove-Item -LiteralPath $OutFile -Force -ErrorAction SilentlyContinue
        try { $__dshJson = $__dshText | ConvertFrom-Json } catch { $__dshJson = $null }
    }
    return [PSCustomObject]@{
        ExitCode    = $__dshRun.ExitCode
        StdOut      = $__dshRun.StdOut
        StdErr      = $__dshRun.StdErr
        Json        = $__dshJson
        Text        = $__dshText
        CommandLine = $__dshRun.CommandLine
    }
}

# C# 侧：pathprobe 输出一行 JSON 到 stdout（它是控制台程序，没有 MessageBox 问题）。
function Get-DshCsProbe {
    param([string] $ExeDir, [string] $Override, [string] $Cwd)

    $__dshArgv = @($ExeDir)
    if ($Override) { $__dshArgv += $Override }

    $__dshRun = Invoke-DshNative -FilePath $__dshProbe -Arguments $__dshArgv -WorkingDirectory $Cwd -Utf8Output

    $__dshJson = $null
    $__dshText = $__dshRun.StdOut
    if (-not [string]::IsNullOrWhiteSpace($__dshText)) {
        try { $__dshJson = $__dshText | ConvertFrom-Json } catch { $__dshJson = $null }
    }
    return [PSCustomObject]@{
        ExitCode    = $__dshRun.ExitCode
        StdOut      = $__dshRun.StdOut
        StdErr      = $__dshRun.StdErr
        Json        = $__dshJson
        Text        = $__dshText
        CommandLine = $__dshRun.CommandLine
    }
}

# ─────────────────────────────── 逐字段比对 ───────────────────────────────
function Assert-DshPathParity {
    param([string] $CaseName, $PsResult, $CsResult)

    Assert-Equal $PsResult.ExitCode $CsResult.ExitCode (
        '{0}：PS 与 C# 的退出码必须一致（PS 命令行=[{1}]，C# 命令行=[{2}]）' -f
        $CaseName, $PsResult.CommandLine, $CsResult.CommandLine)

    $__dshPsOk = $null -ne $PsResult.Json
    $__dshCsOk = $null -ne $CsResult.Json
    Assert-True $__dshPsOk ('{0}：daemon -PrintPaths -OutFile 必须写出可解析的 JSON（stderr=[{1}]）' -f
        $CaseName, ([string]$PsResult.StdErr).Trim())
    Assert-True $__dshCsOk ('{0}：pathprobe 必须写出可解析的 JSON（stderr=[{1}]）' -f
        $CaseName, ([string]$CsResult.StdErr).Trim())
    if (-not $__dshPsOk -or -not $__dshCsOk) {
        Add-Failure ('{0}：一侧没有 JSON，无法逐字段比对（PS stdout=[{1}]，C# stdout=[{2}]）' -f
            $CaseName, ([string]$PsResult.StdOut).Trim(), ([string]$CsResult.StdOut).Trim())
        return
    }

    # 键集合与顺序：多一个/少一个/拼错都算不一致
    Assert-Equal $__dshFieldOrder (@($PsResult.Json.PSObject.Properties.Name) -join ',') (
        '{0}：PS JSON 的键必须恰好是 §1.2 的 14 个字段且顺序一致' -f $CaseName)
    Assert-Equal $__dshFieldOrder (@($CsResult.Json.PSObject.Properties.Name) -join ',') (
        '{0}：C# JSON 的键必须恰好是 §1.2 的 14 个字段且顺序一致' -f $CaseName)

    # 14 个字段逐一比对：PS 的值是"期望"，C# 的值是"实际"，失败信息里两者都在。
    foreach ($__dshField in $__dshFields) {
        $__dshPsValue = $PsResult.Json.$__dshField
        $__dshCsValue = $CsResult.Json.$__dshField
        Assert-Equal $__dshPsValue $__dshCsValue (
            '{0}：字段 {1} 的 PS 与 C# 值必须逐字相同' -f $CaseName, $__dshField)
    }
}

# ─────────────────────────────── 红灯守卫（§0.5） ───────────────────────────────
$__dshDaemonExists = Test-Path -LiteralPath $__dshDaemon -PathType Leaf
Assert-True $__dshDaemonExists 'src\daemon\DshLauncherDaemon.ps1 必须存在（PS 侧实现）'
$__dshPwshExists = Test-Path -LiteralPath $__dshPwsh -PathType Leaf
Assert-True $__dshPwshExists ('powershell.exe 必须存在：' + $__dshPwsh)
if (-not $__dshDaemonExists -or -not $__dshPwshExists) { return }

# ─────────────────────────────── 按需编译 pathprobe ───────────────────────────────
# 计划 Task 7 Step 1：dist\tools\pathprobe\pathprobe.exe 缺失就先 publish。
#
# 光判断"文件存在"不够，光比较 mtime 也不够 —— 本任务实测踩到两个坑：
#   * `dotnet publish` 是**增量**的：源文件改过而产物没重编时，测试会拿**旧二进制**
#     去比对一个新实现（假绿/假红都出现过）；
#   * mtime 不可靠：`git checkout` / 还原备份会把源文件 mtime 变旧，MSBuild 便
#     认为产物是最新的，连 `-t:Rebuild` 都不重编（实测）。
# 因此用**内容指纹**：把参与编译的源文件的 SHA-256 写进 dist 下的 stamp 文件，
# 指纹对不上就删掉 obj/bin/产物后全量重编（实测约 4s）。
$__dshProbeSources = @(
    [System.IO.Path]::Combine($__dshRepo, 'src\tools\pathprobe\Program.cs'),
    [System.IO.Path]::Combine($__dshRepo, 'src\shared\PathResolver.cs'),
    [System.IO.Path]::Combine($__dshRepo, 'src\tools\pathprobe\pathprobe.csproj')
)
$__dshPublishDir  = [System.IO.Path]::Combine($__dshRepo, 'dist\tools\pathprobe')
$__dshStampPath   = [System.IO.Path]::Combine($__dshPublishDir, '.source-stamp.txt')

$__dshSourcesOk = $true
foreach ($__dshSrc in $__dshProbeSources) {
    if (-not (Test-Path -LiteralPath $__dshSrc -PathType Leaf)) {
        Add-Failure ('pathprobe 的源文件必须存在：' + $__dshSrc)
        $__dshSourcesOk = $false
    }
}

$__dshStampNow = ''
if ($__dshSourcesOk) {
    $__dshStampLines = @()
    foreach ($__dshSrc in $__dshProbeSources) {
        $__dshSha = [System.Security.Cryptography.SHA256]::Create()
        try {
            $__dshHash = $__dshSha.ComputeHash([System.IO.File]::ReadAllBytes($__dshSrc))
        } finally {
            $__dshSha.Dispose()
        }
        $__dshStampLines += ((Split-Path -Leaf $__dshSrc) + '=' + (($__dshHash | ForEach-Object { $_.ToString('x2') }) -join ''))
    }
    $__dshStampNow = $__dshStampLines -join "`n"
}

$__dshProbeExists = Test-Path -LiteralPath $__dshProbe -PathType Leaf
$__dshStampOld = ''
if (Test-Path -LiteralPath $__dshStampPath -PathType Leaf) {
    $__dshStampOld = [System.IO.File]::ReadAllText($__dshStampPath)
}
$__dshNeedsBuild = $__dshSourcesOk -and ((-not $__dshProbeExists) -or ($__dshStampOld -ne $__dshStampNow))

if ($__dshNeedsBuild) {
    $__dshDotnet = $null
    $__dshDotnetCmd = Get-Command dotnet -ErrorAction SilentlyContinue
    if ($null -ne $__dshDotnetCmd) { $__dshDotnet = $__dshDotnetCmd.Source }
    Assert-True ($null -ne $__dshDotnet) '必须能找到 dotnet（pathprobe 缺失或源文件变化时要编译）'

    if ($null -ne $__dshDotnet) {
        # 全量重编：增量机制在这里不可信（见上），直接清干净。
        foreach ($__dshStaleDir in @(
            $__dshPublishDir,
            [System.IO.Path]::Combine($__dshRepo, 'src\tools\pathprobe\bin'),
            [System.IO.Path]::Combine($__dshRepo, 'src\tools\pathprobe\obj')
        )) {
            if (Test-Path -LiteralPath $__dshStaleDir) {
                Remove-Item -LiteralPath $__dshStaleDir -Recurse -Force -ErrorAction SilentlyContinue
            }
        }

        $__dshPublish = Invoke-DshNative -FilePath $__dshDotnet `
            -Arguments @('publish', $__dshProject, '-c', 'Release', '-o', $__dshPublishDir, '--nologo') `
            -WorkingDirectory $__dshRepo
        Assert-Equal 0 $__dshPublish.ExitCode (
            'pathprobe 编译必须成功（stdout=[{0}] stderr=[{1}]）' -f
            ([string]$__dshPublish.StdOut).Trim(), ([string]$__dshPublish.StdErr).Trim())

        if (Test-Path -LiteralPath $__dshProbe -PathType Leaf) {
            [System.IO.File]::WriteAllText($__dshStampPath, $__dshStampNow,
                (New-Object System.Text.UTF8Encoding($false)))
        }
    }
    $__dshProbeExists = Test-Path -LiteralPath $__dshProbe -PathType Leaf
}
Assert-True $__dshProbeExists ('dist\tools\pathprobe\pathprobe.exe 必须存在（C# 侧探针）：' + $__dshProbe)
if (-not $__dshProbeExists) { return }

# 产物必须对应**当前**源码：指纹写不进去就说明这次编译没真正发生。
Assert-True (Test-Path -LiteralPath $__dshStampPath -PathType Leaf) (
    'pathprobe 必须带源码指纹文件（证明二进制与当前源文件对应）：' + $__dshStampPath)
if (Test-Path -LiteralPath $__dshStampPath -PathType Leaf) {
    Assert-Equal $__dshStampNow ([System.IO.File]::ReadAllText($__dshStampPath)) (
        'pathprobe 二进制的源码指纹必须与当前源文件一致（否则比对的是旧实现）')
}

# ─────────────────────────────── 用例矩阵 ───────────────────────────────
$__dshTmp       = New-TestDir -Prefix 'dsh-parity'
$__dshSavedEnv  = $env:DSH_LAUNCHER_DATA
try {
    $__dshTmpFull = (Resolve-Path -LiteralPath $__dshTmp).Path.TrimEnd('\')

    # 布局：每个用例一个独立安装根，避免用例之间互相污染。
    $__dshRoots = @{}
    foreach ($__dshRootName in @('f1', 'f2', 'f4', 'f5', 'f6')) {
        $__dshRootPath = [System.IO.Path]::Combine($__dshTmpFull, $__dshRootName)
        foreach ($__dshComp in @('launcher', 'daemon', 'confighost')) {
            New-Item -ItemType Directory -Force -Path ([System.IO.Path]::Combine($__dshRootPath, $__dshComp)) | Out-Null
        }
        $__dshRoots[$__dshRootName] = $__dshRootPath
    }
    # 只有 f2 / f4 / f6 有 <root>\data（规则 3 的标记）；f1 / f5 刻意没有。
    foreach ($__dshRootName in @('f2', 'f4', 'f6')) {
        New-Item -ItemType Directory -Force -Path ([System.IO.Path]::Combine($__dshRoots[$__dshRootName], 'data')) | Out-Null
    }
    $__dshOverrideDir = [System.IO.Path]::Combine($__dshTmpFull, 'f3data')
    $__dshEnvDir      = [System.IO.Path]::Combine($__dshTmpFull, 'f6env')
    New-Item -ItemType Directory -Force -Path $__dshOverrideDir | Out-Null
    New-Item -ItemType Directory -Force -Path $__dshEnvDir      | Out-Null
    # 带空格的安装根（%TEMP% 在某些机器上本身就有空格，这里显式压一遍）
    New-Item -ItemType Directory -Force -Path ([System.IO.Path]::Combine($__dshTmpFull, 'sp ace\launcher')) | Out-Null

    $__dshAppData = [System.IO.Path]::Combine($env:APPDATA, 'DshLauncher')

    # "不存在的盘符"用例：从 Z 往前找一个本机确实没挂载的盘符。
    # 这是 §0.14 那条 Join-Path/Path.Combine 分歧的回归用例（lead 已修 PS 侧）。
    $__dshAbsentDrive = $null
    foreach ($__dshLetter in @('Z', 'Y', 'X', 'W', 'V', 'U', 'T', 'S', 'R', 'Q', 'P', 'O', 'N', 'M', 'L', 'K', 'J')) {
        if (-not (Test-Path -LiteralPath ($__dshLetter + ':\') -PathType Container)) {
            $__dshAbsentDrive = $__dshLetter
            break
        }
    }
    Assert-True ($null -ne $__dshAbsentDrive) '必须能找到一个本机未挂载的盘符（用于"不存在的盘符"用例）'
    if ($null -ne $__dshAbsentDrive) {
        $__dshAbsentExeDir  = $__dshAbsentDrive + ':\nope\launcher'
        $__dshAbsentDataDir = $__dshAbsentDrive + ':\nope'
    }

    $__dshF2Launcher = [System.IO.Path]::Combine($__dshRoots['f2'], 'launcher')

    # 每个用例：ExeDir / Override / Env / Cwd + 可选的规范期望值。
    # 期望值断言是"两侧各自对照规范"，与"两侧互相相等"是两件独立的事 ——
    # 只有两边都跟规范一致，才能排除"两套实现一起错成一样"。
    $__dshCases = @(
        @{ Name = 'F1'; ExeDir = [System.IO.Path]::Combine($__dshRoots['f1'], 'launcher');
           Override = $null; Env = $null; Cwd = $__dshTmpFull;
           ExpectInstallRoot = $__dshRoots['f1']; ExpectDataDir = $__dshAppData },

        @{ Name = 'F2'; ExeDir = $__dshF2Launcher;
           Override = $null; Env = $null; Cwd = $__dshTmpFull;
           ExpectInstallRoot = $__dshRoots['f2'];
           ExpectDataDir = [System.IO.Path]::Combine($__dshRoots['f2'], 'data') },

        @{ Name = 'F3'; ExeDir = $__dshF2Launcher;
           Override = $__dshOverrideDir; Env = $null; Cwd = $__dshTmpFull;
           ExpectInstallRoot = $__dshRoots['f2']; ExpectDataDir = $__dshOverrideDir },

        # F3+：override 逐字使用，尾反斜杠必须保留（不 TrimEnd、不重复分隔符）
        @{ Name = 'F3+override-trailing-backslash'; ExeDir = $__dshF2Launcher;
           Override = ($__dshOverrideDir + '\'); Env = $null; Cwd = $__dshTmpFull;
           ExpectDataDir = ($__dshOverrideDir + '\') },

        @{ Name = 'F4'; ExeDir = [System.IO.Path]::Combine($__dshRoots['f4'], 'daemon');
           Override = $null; Env = $null; Cwd = $__dshTmpFull;
           ExpectInstallRoot = $__dshRoots['f4'];
           ExpectDataDir = [System.IO.Path]::Combine($__dshRoots['f4'], 'data') },

        @{ Name = 'F5'; ExeDir = [System.IO.Path]::Combine($__dshRoots['f5'], 'confighost');
           Override = $null; Env = $null; Cwd = $__dshTmpFull;
           ExpectInstallRoot = $__dshRoots['f5']; ExpectDataDir = $__dshAppData },

        @{ Name = 'F6'; ExeDir = [System.IO.Path]::Combine($__dshRoots['f6'], 'launcher');
           Override = $null; Env = $__dshEnvDir; Cwd = $__dshTmpFull;
           ExpectInstallRoot = $__dshRoots['f6']; ExpectDataDir = $__dshEnvDir },

        # F6+：优先级 1（override）必须赢过优先级 2（环境变量）
        @{ Name = 'F6+override-beats-env'; ExeDir = [System.IO.Path]::Combine($__dshRoots['f6'], 'launcher');
           Override = $__dshOverrideDir; Env = $__dshEnvDir; Cwd = $__dshTmpFull;
           ExpectDataDir = $__dshOverrideDir },

        # E1：exeDir 带尾反斜杠
        @{ Name = 'E1-exeDir-trailing-backslash'; ExeDir = ($__dshF2Launcher + '\');
           Override = $null; Env = $null; Cwd = $__dshTmpFull;
           ExpectInstallRoot = $__dshRoots['f2'];
           ExpectDataDir = [System.IO.Path]::Combine($__dshRoots['f2'], 'data') },

        # E2：嵌套且尚不存在的 exeDir（全新安装探测；父目录也不存在）
        @{ Name = 'E2-exeDir-nested-missing'; ExeDir = [System.IO.Path]::Combine($__dshTmpFull, 'nested\deeper\launcher');
           Override = $null; Env = $null; Cwd = $__dshTmpFull;
           ExpectInstallRoot = [System.IO.Path]::Combine($__dshTmpFull, 'nested\deeper');
           ExpectDataDir = $__dshAppData },

        # E3：相对 exeDir（相对子进程的工作目录解析）
        @{ Name = 'E3-exeDir-relative'; ExeDir = 'f2\launcher';
           Override = $null; Env = $null; Cwd = $__dshTmpFull;
           ExpectInstallRoot = $__dshRoots['f2'];
           ExpectDataDir = [System.IO.Path]::Combine($__dshRoots['f2'], 'data') },

        # E4：override 落在不存在的盘符上 —— §0.14 分歧的回归用例。
        # 修复前 PS 的 Join-Path 会返回 $null，5 个 data 派生字段变空，C# 正常拼接。
        @{ Name = 'E4-override-on-absent-drive'; ExeDir = $__dshF2Launcher;
           Override = $__dshAbsentDataDir; Env = $null; Cwd = $__dshTmpFull;
           ExpectInstallRoot = $__dshRoots['f2']; ExpectDataDir = $__dshAbsentDataDir },

        # E5：exeDir 落在不存在的盘符上（安装根也不存在）
        @{ Name = 'E5-exeDir-on-absent-drive'; ExeDir = $__dshAbsentExeDir;
           Override = $null; Env = $null; Cwd = $__dshTmpFull;
           ExpectInstallRoot = $__dshAbsentDrive + ':\nope'; ExpectDataDir = $__dshAppData },

        # E6：带空格 + 尾反斜杠的 exeDir（命令行引号最容易翻车的形状）
        @{ Name = 'E6-exeDir-space-and-trailing-backslash';
           ExeDir = ([System.IO.Path]::Combine($__dshTmpFull, 'sp ace\launcher') + '\');
           Override = $null; Env = $null; Cwd = $__dshTmpFull;
           ExpectInstallRoot = [System.IO.Path]::Combine($__dshTmpFull, 'sp ace');
           ExpectDataDir = $__dshAppData },

        # E7：相对路径的 override —— 必须逐字使用（不做绝对化）
        @{ Name = 'E7-override-relative'; ExeDir = $__dshF2Launcher;
           Override = 'rel\data'; Env = $null; Cwd = $__dshTmpFull;
           ExpectDataDir = 'rel\data' }
    )

    foreach ($__dshCase in $__dshCases) {
        # 环境变量按用例设置：子进程继承父进程环境
        if ($null -ne $__dshCase.Env) {
            $env:DSH_LAUNCHER_DATA = $__dshCase.Env
        } else {
            Remove-Item Env:\DSH_LAUNCHER_DATA -ErrorAction SilentlyContinue
        }

        $__dshPsOut = [System.IO.Path]::Combine($__dshTmpFull, ('ps-' + [guid]::NewGuid().ToString('N') + '.json'))
        $__dshPsResult = Get-DshPsProbe -ExeDir $__dshCase.ExeDir -Override $__dshCase.Override `
            -Cwd $__dshCase.Cwd -OutFile $__dshPsOut
        $__dshCsResult = Get-DshCsProbe -ExeDir $__dshCase.ExeDir -Override $__dshCase.Override `
            -Cwd $__dshCase.Cwd

        Assert-DshPathParity -CaseName $__dshCase.Name -PsResult $__dshPsResult -CsResult $__dshCsResult

        # 两侧各自对照规范值（不是互相比对）
        if ($__dshCase.ContainsKey('ExpectInstallRoot')) {
            Assert-Equal $__dshCase.ExpectInstallRoot $__dshPsResult.Json.InstallRoot (
                '{0}：PS 的 InstallRoot 必须等于规范值' -f $__dshCase.Name)
            Assert-Equal $__dshCase.ExpectInstallRoot $__dshCsResult.Json.InstallRoot (
                '{0}：C# 的 InstallRoot 必须等于规范值' -f $__dshCase.Name)
        }
        if ($__dshCase.ContainsKey('ExpectDataDir')) {
            Assert-Equal $__dshCase.ExpectDataDir $__dshPsResult.Json.DataDir (
                '{0}：PS 的 DataDir 必须等于规范值' -f $__dshCase.Name)
            Assert-Equal $__dshCase.ExpectDataDir $__dshCsResult.Json.DataDir (
                '{0}：C# 的 DataDir 必须等于规范值' -f $__dshCase.Name)
        }
    }
} finally {
    if ($null -ne $__dshSavedEnv) {
        $env:DSH_LAUNCHER_DATA = $__dshSavedEnv
    } else {
        Remove-Item Env:\DSH_LAUNCHER_DATA -ErrorAction SilentlyContinue
    }
    Remove-TestDir $__dshTmp
}
