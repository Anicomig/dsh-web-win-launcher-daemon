#     InnoScript.Tests.ps1 - .iss 生成器
#
#     验证：
#       1. -EmitIssOnly 能只生成 .iss（不组装发行树、不调 iscc）
#       2. 生成的 .iss 段落齐全、关键约束都在
#       3. 生成的 .iss 里没有机器相关的绝对路径（否则 -CheckIss 会随机器而变）
#       4. -CheckIss 与仓库里提交的逐字节一致
#       5. 生成物是 components.json 的纯函数：改 manifest 的 version 会改变输出

. (Join-Path $PSScriptRoot 'TestFramework.ps1')

$__dshRepo    = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
$__dshBuild   = [System.IO.Path]::Combine($__dshRepo, 'build\Build-Release.ps1')
$__dshIss     = [System.IO.Path]::Combine($__dshRepo, 'build\installer\DshLauncher.iss')

Assert-FileExists $__dshBuild 'Build-Release.ps1 必须存在'

# ---- 1. -EmitIssOnly ----
& powershell -NoProfile -ExecutionPolicy Bypass -File $__dshBuild -EmitIssOnly 2>&1 | Out-Null
Assert-Equal 0 $LASTEXITCODE '-EmitIssOnly 必须成功退出'
Assert-FileExists $__dshIss '必须生成 build\installer\DshLauncher.iss'

$__dshTxt = Get-Content -LiteralPath $__dshIss -Raw -Encoding UTF8

# ---- 2. 段落齐全 ----
foreach ($__dshSec in @('[Setup]', '[Types]', '[Components]', '[Tasks]', '[Files]',
                        '[Icons]', '[Registry]', '[Run]', '[CustomMessages]', '[Code]')) {
    Assert-Contains $__dshTxt $__dshSec ('生成的 .iss 必须含段落 ' + $__dshSec)
}

# [Languages] 必须存在：zhName. 前缀只有在声明了 zhName 时才生效
Assert-Contains $__dshTxt '[Languages]' '必须有 [Languages] 段，否则 zhName. 前缀的自定义消息不生效'
Assert-Contains $__dshTxt 'ChineseSimplified.isl' '[Languages] 必须指向简体中文语言包'

# ---- 3. 关键约束 ----
Assert-Contains $__dshTxt 'PrivilegesRequired=lowest' '必须 per-user 安装'
Assert-Contains $__dshTxt 'Uninstallable=no' '必须关掉 Inno 自己的卸载器'
Assert-Contains $__dshTxt 'CreateUninstallRegKey=no' '「程序和功能」条目由我们自己写'
Assert-Contains $__dshTxt 'iscustom' '必须有 custom 类型，否则组件不可逐个勾选'
Assert-Contains $__dshTxt 'DefaultDirName={localappdata}\Programs\DshLauncher' '默认安装目录必须是 per-user 的'
Assert-Contains $__dshTxt 'deleteafterinstall' '内嵌脚本装完必须删掉'
Assert-Contains $__dshTxt 'Components: launcher' '组件文件必须按组件归属'
Assert-Contains $__dshTxt 'Components: plugins' '插件必须也是一个组件'

# GUID 花括号转义：AppId={{{#AppId}}}，Registry 子键 Uninstall\{{{#AppId}}}_is1
Assert-Contains $__dshTxt 'AppId={{{#AppId}}}' 'AppId 必须用三重花括号转义（{{ 是字面 {）'
Assert-Contains $__dshTxt 'Uninstall\{{{#AppId}}}_is1' 'Registry 子键里的 GUID 也必须转义'

# ARP 版本用 DisplayVersion（ARP 读这个，不读 VersionInfoVersion）
Assert-Contains $__dshTxt 'ValueName: "DisplayVersion"' 'ARP 版本必须写 DisplayVersion'

# [Run] 必须为空：初始化改由 [Code] 的 RunInitialization 执行（[Run] 吞退出码）
Assert-Contains $__dshTxt 'RunInitialization' '初始化必须由 [Code] 执行并检查退出码'

# ---- 4. 不得含机器相关绝对路径 ----
Assert-True ($__dshTxt -notmatch 'C:\\Users\\') '生成的 .iss 不得含本机用户目录'
Assert-True ($__dshTxt -notmatch 'F:\\Users\\') '生成的 .iss 不得含本机盘符路径'
Assert-True ($__dshTxt -notmatch 'DshWebLauncherDaemon\\dist') '生成的 .iss 不得含本机构建路径'

# ---- 5. -CheckIss 必须与仓库里提交的一致 ----
& powershell -NoProfile -ExecutionPolicy Bypass -File $__dshBuild -CheckIss 2>&1 | Out-Null
Assert-Equal 0 $LASTEXITCODE '-CheckIss 必须通过（生成的 .iss 与提交的不一致）'

# ---- 6. 生成物是 manifest 的纯函数 ----
# 临时改 manifest 的 version，生成的 AppVersion 必须跟着变。
$__dshManifestPath = [System.IO.Path]::Combine($__dshRepo, 'build\components.json')
$__dshManifestOrig = [System.IO.File]::ReadAllText($__dshManifestPath, [System.Text.Encoding]::UTF8)
try {
    $__dshChanged = $__dshManifestOrig -replace '("version"\s*:\s*")[^"]*(")', '${1}9.8.7${2}'
    [System.IO.File]::WriteAllText($__dshManifestPath, $__dshChanged, (New-Object System.Text.UTF8Encoding($false)))

    & powershell -NoProfile -ExecutionPolicy Bypass -File $__dshBuild -EmitIssOnly 2>&1 | Out-Null
    Assert-Equal 0 $LASTEXITCODE '改 version 后 -EmitIssOnly 仍必须成功'

    $__dshNewTxt = Get-Content -LiteralPath $__dshIss -Raw -Encoding UTF8
    Assert-Contains $__dshNewTxt '9.8.7' '生成的 .iss 必须反映 manifest 的新版本号'
}
finally {
    # 恢复 manifest 与 .iss
    [System.IO.File]::WriteAllText($__dshManifestPath, $__dshManifestOrig, (New-Object System.Text.UTF8Encoding($false)))
    & powershell -NoProfile -ExecutionPolicy Bypass -File $__dshBuild -EmitIssOnly 2>&1 | Out-Null
}
