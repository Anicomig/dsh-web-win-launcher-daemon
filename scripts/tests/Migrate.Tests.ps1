#     Migrate.Tests.ps1 - 旧布局迁移的端到端测试
#
#     覆盖：旧配置的值活下来、托盘 JSON 的打开方式活下来、daemonExe 改相对路径、
#     install.json 写对、程序文件按新布局摆好、旧目录清掉、备份留下；
#     以及三个边界：已是新布局（什么都不做）、-DryRun（不动文件）、-Root 不存在（exit 2）。

. (Join-Path $PSScriptRoot 'TestFramework.ps1')

$__dshRepo   = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
$__dshMigrate = [System.IO.Path]::Combine($__dshRepo, 'scripts\Migrate.ps1')

# 造一棵 0.3.0 发布副本形态的旧树
function New-LegacyTree {
    param([string] $Base)

    $old = [System.IO.Path]::Combine($Base, 'old')
    $new = [System.IO.Path]::Combine($Base, 'new')
    foreach ($d in @('DshLauncher', 'autostart', 'ConfigHost')) {
        New-Item -ItemType Directory -Force -Path ([System.IO.Path]::Combine($old, $d)) | Out-Null
    }
    New-Item -ItemType Directory -Force -Path ([System.IO.Path]::Combine($new, 'confighost')) | Out-Null

    [System.IO.File]::WriteAllText([System.IO.Path]::Combine($old, 'DshLauncher\DshLauncher.exe'), 'x')
    [System.IO.File]::WriteAllText([System.IO.Path]::Combine($old, 'DshLauncherDaemon.exe'), 'x')
    [System.IO.File]::WriteAllText([System.IO.Path]::Combine($old, 'ConfigHost\DshConfigHost.exe'), 'x')
    [System.IO.File]::WriteAllText([System.IO.Path]::Combine($old, 'autostart\LaunchDshLauncherDaemon.vbs'), 'x')

    $cfg = @'
$CONFIG_NODE_EXE    = "D:\my\node.exe"
$CONFIG_DSH_HOME    = "C:\Users\me\.dsh"
$CONFIG_PORT        = 9999
$CONFIG_HOST        = "127.0.0.1"
'@
    [System.IO.File]::WriteAllText([System.IO.Path]::Combine($old, 'DshLauncherDaemon_Config.ps1'), $cfg)

    $json = @'
{
  "daemonExe": "D:\old\DshLauncherDaemon.exe",
  "webPort": 3081,
  "openMode": "app",
  "edgeAppId": "abcdefghijklmnopabcdefghijklmnop"
}
'@
    [System.IO.File]::WriteAllText([System.IO.Path]::Combine($old, 'DshLauncher\DshLauncher.json'), $json)

    $tpl = @'
$CONFIG_NODE_EXE    = "__DETECT_NODE_EXE__"
$CONFIG_DSH_CLI     = "__DETECT_DSH_CLI__"
$CONFIG_DSH_HOME    = "__DETECT_DSH_HOME__"
$CONFIG_PORT        = 3080
$CONFIG_HOST        = "127.0.0.1"
'@
    [System.IO.File]::WriteAllText([System.IO.Path]::Combine($new, 'confighost\default-config.ps1'), $tpl)

    return [PSCustomObject]@{ Old = $old; New = $new }
}

# ---- 1. 主路径：旧布局 -> 新布局 ----
$__dshT = New-TestDir -Prefix 'dsh-migrate'
try {
    $__dshTree = New-LegacyTree -Base $__dshT
    $__dshData = [System.IO.Path]::Combine($__dshT, 'data')

    & powershell -NoProfile -ExecutionPolicy Bypass -File $__dshMigrate `
        -Root $__dshTree.Old -TargetRoot $__dshTree.New -DataDir $__dshData -SkipProcessCheck 2>&1 | Out-Null
    Assert-Equal 0 $LASTEXITCODE '迁移必须成功'

    # Review Focus #3：旧配置里的自定义值必须活下来
    $__dshMerged = [System.IO.Path]::Combine($__dshData, 'DshLauncherDaemon_Config.ps1')
    Assert-FileExists $__dshMerged '合并后的配置必须写进数据目录'
    $__dshTxt = Get-Content -LiteralPath $__dshMerged -Raw
    Assert-Contains $__dshTxt '9999' '旧端口必须保留'
    Assert-Contains $__dshTxt 'D:\my\node.exe' '旧的 NODE_EXE 必须保留'
    Assert-Contains $__dshTxt 'C:\Users\me\.dsh' '旧的 DSH_HOME 必须保留'
    Assert-True ($__dshTxt -notmatch '__DETECT_NODE_EXE__') '旧文件有的键不得留占位符'

    # 托盘 JSON：打开方式活下来，daemonExe 改相对路径
    $__dshJson = [System.IO.Path]::Combine($__dshData, 'DshLauncher.json')
    Assert-FileExists $__dshJson '托盘 JSON 必须迁到数据目录'
    $__dshJt = Get-Content -LiteralPath $__dshJson -Raw
    Assert-Contains $__dshJt '"openMode": "app"' 'openMode 必须保留'
    Assert-Contains $__dshJt 'abcdefghijklmnopabcdefghijklmnop' 'edgeAppId 必须保留'
    Assert-Contains $__dshJt '"webPort": 3081' '旧端口必须保留'
    Assert-Contains $__dshJt 'daemon\\DshLauncherDaemon.exe' 'daemonExe 必须改写成相对路径'

    # install.json
    $__dshIj = [System.IO.Path]::Combine($__dshData, 'install.json')
    Assert-FileExists $__dshIj '迁移后必须写 install.json'
    # install.json 里是 JSON 转义后的路径（反斜杠变成两个），
    # 所以要按**字面**替换，不是正则替换 —— 正则 '\\' 会多转一层。
    $__dshIjText = Get-Content -LiteralPath $__dshIj -Raw
    Assert-Contains $__dshIjText ($__dshTree.New.Replace('\', '\\')) 'install.json 的 installRoot 必须是新根'

    # 程序文件按新布局摆好
    Assert-FileExists ([System.IO.Path]::Combine($__dshTree.New, 'launcher\DshLauncher.exe')) '托盘必须搬到 launcher\'
    Assert-FileExists ([System.IO.Path]::Combine($__dshTree.New, 'daemon\DshLauncherDaemon.exe')) 'daemon 必须搬到 daemon\'
    # 审查修正 #1：目标已存在时**不覆盖**（那会把刚装好的新版本降级）。
    # 本测试的新根是空的，所以是"搬过去"；"不覆盖"由下一段单独验证。
    Assert-FileExists ([System.IO.Path]::Combine($__dshTree.New, 'confighost\DshConfigHost.exe')) '配置窗口必须搬到 confighost\'

    # 审查修正 #2：autostart 的三个文件搬到 launcher\
    Assert-FileExists ([System.IO.Path]::Combine($__dshTree.New, 'launcher\LaunchDshLauncherDaemon.vbs')) 'VBS 必须搬到 launcher\'

    # 旧目录被清掉（内容已在备份里）
    Assert-True (-not (Test-Path -LiteralPath ([System.IO.Path]::Combine($__dshTree.Old, 'DshLauncher')))) '旧的 DshLauncher\ 必须清掉'
    Assert-True (-not (Test-Path -LiteralPath ([System.IO.Path]::Combine($__dshTree.Old, 'autostart')))) '旧的 autostart\ 必须清掉'

    # 备份留在旧根的旁边
    $__dshBak = @(Get-ChildItem -LiteralPath $__dshT -Directory -Filter 'old.bak-*')
    Assert-Equal 1 $__dshBak.Count '必须留一个备份目录'
}
finally {
    Remove-TestDir $__dshT
}

# ---- 2. 已经是新布局 -> 什么都不做，exit 0，无备份 ----
$__dshT = New-TestDir -Prefix 'dsh-migrate-new'
try {
    $__dshRoot = [System.IO.Path]::Combine($__dshT, 'root')
    New-Item -ItemType Directory -Force -Path ([System.IO.Path]::Combine($__dshRoot, 'launcher')) | Out-Null
    [System.IO.File]::WriteAllText([System.IO.Path]::Combine($__dshRoot, 'launcher\DshLauncher.exe'), 'x')

    & powershell -NoProfile -ExecutionPolicy Bypass -File $__dshMigrate -Root $__dshRoot 2>&1 | Out-Null
    Assert-Equal 0 $LASTEXITCODE '已是新布局时必须 exit 0'

    $__dshBak = @(Get-ChildItem -LiteralPath $__dshT -Directory -Filter '*.bak-*')
    Assert-Equal 0 $__dshBak.Count '没有旧布局就不该建备份目录'
}
finally {
    Remove-TestDir $__dshT
}

# ---- 3. -DryRun：不动任何文件 ----
$__dshT = New-TestDir -Prefix 'dsh-migrate-dry'
try {
    $__dshTree = New-LegacyTree -Base $__dshT
    $__dshData = [System.IO.Path]::Combine($__dshT, 'data')

    & powershell -NoProfile -ExecutionPolicy Bypass -File $__dshMigrate `
        -Root $__dshTree.Old -TargetRoot $__dshTree.New -DataDir $__dshData -DryRun -SkipProcessCheck 2>&1 | Out-Null
    Assert-Equal 0 $LASTEXITCODE 'DryRun 必须 exit 0'

    Assert-True (Test-Path -LiteralPath ([System.IO.Path]::Combine($__dshTree.Old, 'DshLauncher'))) 'DryRun 不得删除旧目录'
    Assert-True (-not (Test-Path -LiteralPath $__dshData)) 'DryRun 不得创建数据目录'
    $__dshBak = @(Get-ChildItem -LiteralPath $__dshT -Directory -Filter '*.bak-*')
    Assert-Equal 0 $__dshBak.Count 'DryRun 不得建备份目录'
}
finally {
    Remove-TestDir $__dshT
}

# ---- 4. -Root 不存在 -> exit 2 ----
& powershell -NoProfile -ExecutionPolicy Bypass -File $__dshMigrate `
    -Root ([System.IO.Path]::Combine($env:TEMP, 'dsh-no-such-root-xyz')) 2>&1 | Out-Null
Assert-Equal 2 $LASTEXITCODE '-Root 不存在时必须 exit 2'

# ---- 5. 审查修正 #1：绝不覆盖 Inno 刚装好的新版本二进制 ----
#     这是本任务最关键的正确性保证：Inno 的 [Files] 先于 [Run] 执行，
#     跑到 Migrate 时新根下已经是新版本二进制。若迁移把旧二进制复制过去，
#     用户就"升级成了旧版本"，而且没有任何报错。
$__dshT = New-TestDir -Prefix 'dsh-migrate-nooverwrite'
try {
    $__dshTree = New-LegacyTree -Base $__dshT
    $__dshData = [System.IO.Path]::Combine($__dshT, 'data')

    # 在新根下摆好"新版本"的二进制，内容与旧的不同
    $__dshNewLauncher = [System.IO.Path]::Combine($__dshTree.New, 'launcher\DshLauncher.exe')
    $__dshNewDaemon   = [System.IO.Path]::Combine($__dshTree.New, 'daemon\DshLauncherDaemon.exe')
    New-Item -ItemType Directory -Force -Path (Split-Path -Parent $__dshNewLauncher) | Out-Null
    New-Item -ItemType Directory -Force -Path (Split-Path -Parent $__dshNewDaemon)   | Out-Null
    [System.IO.File]::WriteAllText($__dshNewLauncher, 'NEW-VERSION')
    [System.IO.File]::WriteAllText($__dshNewDaemon,   'NEW-VERSION')

    & powershell -NoProfile -ExecutionPolicy Bypass -File $__dshMigrate `
        -Root $__dshTree.Old -TargetRoot $__dshTree.New -DataDir $__dshData -SkipProcessCheck 2>&1 | Out-Null
    Assert-Equal 0 $LASTEXITCODE '迁移必须成功'

    Assert-Equal 'NEW-VERSION' (Get-Content -LiteralPath $__dshNewLauncher -Raw).Trim() '托盘 exe 必须保持新版本，不能被旧版覆盖'
    Assert-Equal 'NEW-VERSION' (Get-Content -LiteralPath $__dshNewDaemon -Raw).Trim() 'daemon exe 必须保持新版本，不能被旧版覆盖'
}
finally {
    Remove-TestDir $__dshT
}

# ---- 6. 审查修正 #3：进程在跑时必须拒绝迁移 ----
#     做法：启动一个**真的**名叫 DshConfigHost 的进程（拿一个 exe 改名），
#     迁移必须被拒绝并退出 1，且旧目录原封不动。
#     不用 SkipProcessCheck —— 这里要验的就是真实拦截。
$__dshT = New-TestDir -Prefix 'dsh-migrate-proc'
try {
    $__dshTree = New-LegacyTree -Base $__dshT
    $__dshData = [System.IO.Path]::Combine($__dshT, 'data')

    # 造一个叫 DshConfigHost.exe 的进程并让它活着
    $__dshFake = [System.IO.Path]::Combine($__dshT, 'DshConfigHost.exe')
    Copy-Item -LiteralPath "$env:SystemRoot\System32\timeout.exe" -Destination $__dshFake -Force
    $__dshProc = Start-Process -FilePath $__dshFake -ArgumentList '/T','999999','/NOBREAK' -PassThru -WindowStyle Hidden
    Start-Sleep -Milliseconds 400

    & powershell -NoProfile -ExecutionPolicy Bypass -File $__dshMigrate `
        -Root $__dshTree.Old -TargetRoot $__dshTree.New -DataDir $__dshData 2>&1 | Out-Null
    Assert-Equal 1 $LASTEXITCODE '有进程在跑时必须拒绝迁移并退出 1'
    Assert-True (Test-Path -LiteralPath ([System.IO.Path]::Combine($__dshTree.Old, 'DshLauncher'))) '拒绝迁移时旧目录必须原封不动'

    # 收尾：杀掉假进程
    try { $__dshProc.Kill() } catch { }
}
finally {
    Get-Process -Name 'DshConfigHost' -ErrorAction SilentlyContinue | ForEach-Object {
        try { $_.Kill() } catch { }
    }
    Remove-TestDir $__dshT
}

# ---- 7. Migrate.ps1 必须提供进程检查开关（仅测试用）----
$__dshMigrateText = [System.IO.File]::ReadAllText($__dshMigrate, [System.Text.Encoding]::UTF8)
Assert-Contains $__dshMigrateText 'SkipProcessCheck' 'Migrate.ps1 必须提供 SkipProcessCheck 开关（仅测试用）'
Assert-Contains $__dshMigrateText 'Get-RunningComponents' 'Migrate.ps1 必须做进程检查'

# ---- 8. 真机 APPDATA 不受影响 ----
$__dshReal = [System.IO.Path]::Combine($env:APPDATA, 'DshLauncher')
$__dshBefore = if (Test-Path -LiteralPath $__dshReal) {
    @(Get-ChildItem -LiteralPath $__dshReal -Recurse -File -Force -ErrorAction SilentlyContinue).Count
} else { -1 }
$__dshT = New-TestDir -Prefix 'dsh-migrate-iso'
try {
    $__dshTree = New-LegacyTree -Base $__dshT
    $__dshData = [System.IO.Path]::Combine($__dshT, 'data')
    & powershell -NoProfile -ExecutionPolicy Bypass -File $__dshMigrate `
        -Root $__dshTree.Old -TargetRoot $__dshTree.New -DataDir $__dshData -SkipProcessCheck 2>&1 | Out-Null
}
finally {
    Remove-TestDir $__dshT
}
$__dshAfter = if (Test-Path -LiteralPath $__dshReal) {
    @(Get-ChildItem -LiteralPath $__dshReal -Recurse -File -Force -ErrorAction SilentlyContinue).Count
} else { -1 }
Assert-Equal $__dshBefore $__dshAfter '迁移不得改动真机 APPDATA 的文件数'
