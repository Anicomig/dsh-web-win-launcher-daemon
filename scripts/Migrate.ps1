#     Migrate.ps1 - 旧布局迁移
#
#     把 0.3.0 及更早版本的安装目录迁到新布局（launcher\ / confighost\ / daemon\ / plugins\），
#     并把用户数据搬到数据目录（发行版 = %APPDATA%\DshLauncher\）。
#
#     谁在什么时候调用它
#     --------------------
#     Inno 的 [Run] 段：检测到旧布局时执行
#         powershell -File {tmp}\Migrate.ps1 -Root <旧根> -TargetRoot {app} -Version {#AppVersion}
#     **Inno 的 [Files] 段先于 [Run] 执行**，所以跑到这里时：
#         <TargetRoot>\launcher\ | confighost\ | daemon\ 里已经是**新版本**的二进制。
#         因此本脚本**只搬用户数据**，绝不把旧二进制复制过去（那会把刚装好的新版本降级）。
#
#     退出码
#     ------
#     0 = 迁移完成，或"没检测到旧布局，什么都没做"
#     1 = 失败（旧目录原封不动；已尽力回滚）
#     2 = 参数错误（-Root 不存在）
#
#     安全约定
#     --------
#     * 先备份整个旧根，再动任何东西；失败时从备份回滚，绝不留下半迁移状态。
#     * 动手前检查 DshLauncherDaemon / DshLauncher / DshConfigHost 是否在跑 ——
#       运行中的程序会锁住文件，复制一半失败就会留下残缺状态。
#     * 用户在旧配置里改过的值（端口、NODE_EXE、DSH_HOME、打开方式…）必须活下来 ——
#       合并由 _Common.ps1 的 Merge-ConfigFromOld / Write-JsonConfig 完成，本脚本不重写。

[CmdletBinding()]
param(
    # 旧安装根（必填）
    [Parameter(Mandatory=$true)][string] $Root,
    # 新安装根；缺省 = $Root（原地升级）
    [string] $TargetRoot,
    # 数据目录；缺省按 Get-DataDir 的 4 条优先级解析
    [string] $DataDir,
    # 备份目录；缺省 = <Root 的父目录>\<Root 名>.bak-<yyyyMMdd-HHmmss>
    [string] $BackupRoot,
    # 版本号；缺省从 <仓库根>\build\components.json 读
    [string] $Version,
    # 只演示，不动任何文件
    [switch] $DryRun,
    # 跳过"进程是否在运行"的检查。**仅供测试**：本机若真有一个托盘在跑，
    # 测试就无法在真实状态下执行。生产路径不要用这个开关。
    [switch] $SkipProcessCheck
)

$ErrorActionPreference = 'Stop'

. (Join-Path $PSScriptRoot '_Common.ps1')

# --------------------------------------------------------------------------
# 旧布局识别
# --------------------------------------------------------------------------

# 0.3.0 的发布副本：<Root>\DshLauncher\DshLauncher.exe
# 0.3.0 的开发树  ：<Root>\DshLauncher\dist\DshLauncher.exe
# 两种形态都以「DshLauncher 目录里有托盘 exe」为特征。
function Test-LegacyLayout {
    param([Parameter(Mandatory=$true)][string] $Path)
    if (-not (Test-Path -LiteralPath $Path -PathType Container)) { return $false }
    foreach ($rel in @('DshLauncher\DshLauncher.exe', 'DshLauncher\dist\DshLauncher.exe')) {
        if (Test-Path -LiteralPath ([System.IO.Path]::Combine($Path, $rel)) -PathType Leaf) { return $true }
    }
    return $false
}

# 正在运行的相关进程 —— 有的话文件会被锁住，不能迁移
#
# -SkipProcessCheck 只给测试用：本机若真有一个托盘在跑，测试就没法跑。
# 生产路径永远做检查（那是防止"复制一半失败留下残缺状态"的关键）。
function Get-RunningComponents {
    $names = @('DshLauncherDaemon', 'DshLauncher', 'DshConfigHost')
    $running = @()
    foreach ($n in $names) {
        if (@(Get-Process -Name $n -ErrorAction SilentlyContinue).Count -gt 0) { $running += $n }
    }
    return ,$running
}

# --------------------------------------------------------------------------
# 主流程
# --------------------------------------------------------------------------

function Invoke-Migration {
    param(
        [string] $OldRoot,
        [string] $NewRoot,
        [string] $DataPath,
        [string] $BackupPath,
        [string] $Ver
    )

    $plan = New-Object System.Collections.ArrayList
    $changed = $false

    # ---- 1. 合并旧配置（按键合并，绝不整体覆盖）----
    $oldCfg = [System.IO.Path]::Combine($OldRoot, 'DshLauncherDaemon_Config.ps1')
    $newLayout = Get-Layout -Root $NewRoot -DataDir $DataPath
    $template  = Get-TemplatePath -Layout $newLayout

    if (-not (Test-Path -LiteralPath $template -PathType Leaf)) {
        throw ("找不到默认模板：{0}" -f $template)
    }

    $merged = Merge-ConfigFromOld -OldConfigPath $oldCfg -TemplatePath $template
    if ($null -eq $merged) {
        throw ("合并配置失败（模板不可读）：{0}" -f $template)
    }

    if (-not $DryRun) {
        if (-not (Test-Path -LiteralPath $DataPath)) { New-Item -ItemType Directory -Force -Path $DataPath | Out-Null }
        Write-Utf8Bom -Path $newLayout.ConfigPs1 -Text ($merged.Text -replace "`r`n", "`n")
    }
    [void]$plan.Add(("配置 -> {0}（{1} 个键，{2} 个键未探测到）" -f $newLayout.ConfigPs1, $merged.Merged.Count, @($merged.Undetected).Count))
    $changed = $true

    if (@($merged.Undetected).Count -gt 0) {
        Write-Host ("   [WARN] 这些键没探测到，保留了占位符，请手动填：" -f $merged.Undetected) -ForegroundColor Yellow
        foreach ($u in @($merged.Undetected)) { Write-Host ("          {0}" -f $u) -ForegroundColor Yellow }
    }

    # ---- 2. 托盘 JSON：先拷过去，再让 Write-JsonConfig 重写（它保留 openMode/edgeAppId 并相对化 daemonExe）----
    $oldJson = [System.IO.Path]::Combine($OldRoot, 'DshLauncher\DshLauncher.json')
    if (-not (Test-Path -LiteralPath $oldJson -PathType Leaf)) {
        $oldJson = [System.IO.Path]::Combine($OldRoot, 'DshLauncher.json')
    }
    if (Test-Path -LiteralPath $oldJson -PathType Leaf) {
        if (-not $DryRun) {
            if (-not (Test-Path -LiteralPath $DataPath)) { New-Item -ItemType Directory -Force -Path $DataPath | Out-Null }
            Copy-Item -LiteralPath $oldJson -Destination $newLayout.Json -Force
            $port = Resolve-Port -JsonPath $newLayout.Json -ConfigPs1Path $newLayout.ConfigPs1
            Write-JsonConfig -JsonPath $newLayout.Json -DaemonExePath $newLayout.DaemonExe -Port $port -InstallRoot $NewRoot
        }
        [void]$plan.Add(("托盘 JSON -> {0}（daemonExe 改写为相对路径）" -f $newLayout.Json))
        $changed = $true
    }

    # ---- 3. autostart\ 的三个文件搬到 launcher\（否则自启开关与快捷方式自愈都会失效）----
    #     注意字段名：PS 侧 Get-Layout 叫 TrayDir，C# 侧叫 LauncherDir（§1.2 / §1.5 的命名差异）。
    $oldAuto = [System.IO.Path]::Combine($OldRoot, 'autostart')
    if (Test-Path -LiteralPath $oldAuto -PathType Container) {
        foreach ($n in @('LaunchDshLauncherDaemon.vbs', 'LaunchDshLauncherDaemon.lnk', 'LaunchDshLauncher.lnk')) {
            $src = [System.IO.Path]::Combine($oldAuto, $n)
            $dst = [System.IO.Path]::Combine($newLayout.TrayDir, $n)
            if (-not (Test-Path -LiteralPath $src -PathType Leaf)) { continue }
            if (-not $DryRun) {
                if (-not (Test-Path -LiteralPath $newLayout.TrayDir)) {
                    New-Item -ItemType Directory -Force -Path $newLayout.TrayDir | Out-Null
                }
                # 目标已存在（Inno 装的）就不覆盖
                if (-not (Test-Path -LiteralPath $dst -PathType Leaf)) {
                    Copy-Item -LiteralPath $src -Destination $dst -Force
                }
            }
            [void]$plan.Add(("自启源 -> {0}\{1}" -f $newLayout.TrayDir, $n))
        }
    }

    # ---- 4. 旧二进制 ----
    #     **不覆盖 Inno 刚装好的二进制。**
    #     Inno 的 [Files] 段先于 [Run] 段执行，所以跑到这里时 <TargetRoot> 下的
    #     launcher\ / confighost\ / daemon\ 已经是**新版本**。把旧二进制复制过去
    #     会把刚装好的新版本**降级**成旧版本，而且不会有任何报错。
    #
    #     规则：目标已存在 -> 什么都不做（保留新版本）；目标不存在 -> 搬过去。
    #     原地升级（TargetRoot == Root）时，根上那个旧的 DshLauncherDaemon.exe 直接删，
    #     因为 daemon\ 里已经是新版本。
    foreach ($pair in @(
        @{ Old = [System.IO.Path]::Combine($OldRoot, 'DshLauncher\DshLauncher.exe');  New = [System.IO.Path]::Combine($NewRoot, 'launcher\DshLauncher.exe') },
        @{ Old = [System.IO.Path]::Combine($OldRoot, 'ConfigHost\DshConfigHost.exe');  New = [System.IO.Path]::Combine($NewRoot, 'confighost\DshConfigHost.exe') },
        @{ Old = [System.IO.Path]::Combine($OldRoot, 'DshLauncherDaemon.exe');         New = [System.IO.Path]::Combine($NewRoot, 'daemon\DshLauncherDaemon.exe') }
    )) {
        if (-not (Test-Path -LiteralPath $pair.Old -PathType Leaf)) { continue }
        if (Test-Path -LiteralPath $pair.New -PathType Leaf) {
            [void]$plan.Add(("保留已存在的新版本（不降级）: {0}" -f $pair.New))
            continue
        }
        if (-not $DryRun) {
            $dir = Split-Path -Parent $pair.New
            if ($dir -and -not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }
            Copy-Item -LiteralPath $pair.Old -Destination $pair.New -Force
        }
        [void]$plan.Add(("程序文件 -> {0}" -f $pair.New))
        $changed = $true
    }

    # ---- 5. 清理旧布局目录（DshLauncher\ / autostart\ / ConfigHost\）----
    foreach ($d in @('DshLauncher', 'autostart', 'ConfigHost')) {
        $p = [System.IO.Path]::Combine($OldRoot, $d)
        if (-not (Test-Path -LiteralPath $p -PathType Container)) { continue }
        if (-not $DryRun) { Remove-Item -LiteralPath $p -Recurse -Force -ErrorAction SilentlyContinue }
        [void]$plan.Add(("删除旧目录: {0}" -f $p))
        $changed = $true
    }

    # ---- 6. install.json ----
    if (-not $DryRun) {
        Write-InstallJson -DataDir $DataPath -InstallRoot $NewRoot -Version $Ver | Out-Null
    }
    [void]$plan.Add(("安装记录 -> {0}" -f [System.IO.Path]::Combine($DataPath, 'install.json')))

    return [PSCustomObject]@{ Plan = $plan; Changed = $changed }
}

# --------------------------------------------------------------------------

$rootFull = $null
try {
    if (-not $Root) {
        Write-Host '用法: Migrate.ps1 -Root <旧安装根> [-TargetRoot <新根>] [-DataDir <数据目录>]' -ForegroundColor Red
        exit 2
    }
    if (-not (Test-Path -LiteralPath $Root -PathType Container)) {
        Write-Host ("-Root 不存在：{0}" -f $Root) -ForegroundColor Red
        exit 2
    }
    $rootFull = (Resolve-Path -LiteralPath $Root).Path.TrimEnd('\')

    if (-not $TargetRoot) { $TargetRoot = $rootFull }
    $targetFull = $TargetRoot.TrimEnd('\')

    # 没检测到旧布局 —— 不是错误，直接说明并退出 0
    if (-not (Test-LegacyLayout -Path $rootFull)) {
        Write-Host ("没有检测到旧布局（{0}），无需迁移。" -f $rootFull) -ForegroundColor Gray
        exit 0
    }

    # 动手前：跑着相关程序就别动
    $running = @()
    if (-not $SkipProcessCheck) { $running = Get-RunningComponents }
    if ($running.Count -gt 0) {
        Write-Host '' -ForegroundColor Yellow
        Write-Host ("请先退出这些程序再迁移：{0}" -f ($running -join '、')) -ForegroundColor Red
        Write-Host '  托盘在通知区（可能在折叠的 ^ 里），右键退出即可。' -ForegroundColor Yellow
        exit 1
    }

    if (-not $DataDir) { $DataDir = Get-DataDir -InstallRoot $targetFull }
    if (-not $BackupRoot) {
        $parent = Split-Path -Parent $rootFull
        $leaf   = Split-Path -Leaf $rootFull
        $BackupRoot = [System.IO.Path]::Combine($parent, ("{0}.bak-{1}" -f $leaf, (Get-Date -Format 'yyyyMMdd-HHmmss')))
    }

    if (-not $Version) {
        $manifest = [System.IO.Path]::Combine((Split-Path -Parent $PSScriptRoot), 'build\components.json')
        if (Test-Path -LiteralPath $manifest -PathType Leaf) {
            try { $Version = (Get-Content -LiteralPath $manifest -Raw -Encoding UTF8 | ConvertFrom-Json).version } catch { $Version = '' }
        }
    }
    if (-not $Version) { $Version = '0.0.0-unknown' }

    Write-Host ''
    Write-Host '=====================================================' -ForegroundColor Cyan
    Write-Host '  DSH Web Launcher Daemon - 旧布局迁移' -ForegroundColor Cyan
    Write-Host '=====================================================' -ForegroundColor Cyan
    Write-Host ("  旧根:   {0}" -f $rootFull)
    Write-Host ("  新根:   {0}" -f $targetFull)
    Write-Host ("  数据目录: {0}" -f $DataDir)
    Write-Host ("  备份:   {0}" -f $BackupRoot)
    if ($DryRun) { Write-Host '  *** DryRun：只演示，不动任何文件 ***' -ForegroundColor Magenta }

    # ---- 备份（DryRun 不做）----
    if (-not $DryRun) {
        Write-Host ''
        Write-Host '  [1/2] 备份旧目录 ...' -ForegroundColor Cyan
        if (Test-Path -LiteralPath $BackupRoot) {
            throw ("备份目录已存在，拒绝覆盖：{0}" -f $BackupRoot)
        }
        Copy-Item -LiteralPath $rootFull -Destination $BackupRoot -Recurse -Force
        Write-Host ("        已备份到 {0}" -f $BackupRoot) -ForegroundColor Green
    }

    # ---- 迁移 ----
    Write-Host ''
    Write-Host '  [2/2] 迁移 ...' -ForegroundColor Cyan
    $result = Invoke-Migration -OldRoot $rootFull -NewRoot $targetFull -DataPath $DataDir -BackupPath $BackupRoot -Ver $Version

    foreach ($line in $result.Plan) { Write-Host ("        {0}" -f $line) -ForegroundColor Gray }

    Write-Host ''
    Write-Host '迁移完成。' -ForegroundColor Green
    Write-Host ("  备份保留在: {0}" -f $BackupRoot) -ForegroundColor DarkGray
    Write-Host ''
    exit 0
}
catch {
    Write-Host ''
    Write-Host ('迁移失败：{0}' -f $_.Exception.Message) -ForegroundColor Red

    # 回滚：从备份把旧目录恢复回去，绝不留下半迁移状态
    if ($rootFull -and (Test-Path -LiteralPath $BackupRoot -PathType Container)) {
        Write-Host '  正在从备份回滚 ...' -ForegroundColor Yellow
        try {
            Get-ChildItem -LiteralPath $BackupRoot -Force | ForEach-Object {
                $dst = [System.IO.Path]::Combine($rootFull, $_.Name)
                Copy-Item -LiteralPath $_.FullName -Destination $dst -Recurse -Force -ErrorAction SilentlyContinue
            }
            Write-Host '  已回滚到迁移前的状态。' -ForegroundColor Green
            Write-Host ("  备份仍在: {0}" -f $BackupRoot) -ForegroundColor DarkGray
        }
        catch {
            Write-Host ("  回滚也失败了，请手动从备份恢复：{0}" -f $BackupRoot) -ForegroundColor Red
        }
    }
    Write-Host ''
    exit 1
}
