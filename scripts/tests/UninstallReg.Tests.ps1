#     UninstallReg.Tests.ps1 - 卸载时清掉「程序和功能」条目
#
#     验证：
#       1. UninstallString 指向本次安装根的 ARP 条目会被删
#       2. 遗留协议键（测试指定的那个）会被删，而**真机的那个不受影响**
#       3. 第 [1] 段答「否」时什么都不删
#       4. 第 [3] 段答「否」时用户数据原样留下
#
#     隔离：所有注册表键都用随机名字（DshLauncherTest-<guid>），
#     数据目录用 <临时目录>\app\data（数据目录规则第 3 条命中），
#     启动文件夹与 LOCALAPPDATA 都注入临时目录 —— 绝不碰真机。

. (Join-Path $PSScriptRoot 'TestFramework.ps1')

$__dshRepo      = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
$__dshUninstall = [System.IO.Path]::Combine($__dshRepo, 'scripts\Uninstall.ps1')

Assert-FileExists $__dshUninstall 'Uninstall.ps1 必须存在'

$__dshT = New-TestDir -Prefix 'dsh-unreg'
$__dshSuffix = [guid]::NewGuid().ToString('N')
$__dshArpKey = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\DshLauncherTest-$__dshSuffix"
$__dshLegKey = "HKCU:\Software\Classes\DshLauncherTest-$__dshSuffix"
$__dshRealLeg = 'HKCU:\Software\Classes\dshlauncher'

try {
    $__dshApp = [System.IO.Path]::Combine($__dshT, 'app')
    New-Item -ItemType Directory -Force -Path $__dshApp | Out-Null
    # 让这棵树**看起来像一个安装根** —— Uninstall.ps1 有安全闸（不像安装根就 exit 2），
    # 判据是 daemon\ / launcher\ / uninstall.exe 三者之一存在。
    New-Item -ItemType Directory -Force -Path ([System.IO.Path]::Combine($__dshApp, 'daemon')) | Out-Null
    [System.IO.File]::WriteAllText([System.IO.Path]::Combine($__dshApp, 'daemon\DshLauncherDaemon.exe'), 'x')
    [System.IO.File]::WriteAllText([System.IO.Path]::Combine($__dshApp, 'uninstall.exe'), 'x')

    # <安装根>\data\ 存在 -> 数据目录规则第 3 条命中，
    # 卸载脚本因此只碰这个临时目录，绝不去动真机 %APPDATA%\DshLauncher
    $__dshData = [System.IO.Path]::Combine($__dshApp, 'data')
    New-Item -ItemType Directory -Force -Path $__dshData | Out-Null
    [System.IO.File]::WriteAllText([System.IO.Path]::Combine($__dshData, 'DshLauncherDaemon_Config.ps1'), 'x')
    [System.IO.File]::WriteAllText([System.IO.Path]::Combine($__dshData, 'token.json'), '{}')

    # 造一个假的 ARP 条目，UninstallString 指向本次安装根
    New-Item -Path $__dshArpKey -Force | Out-Null
    New-ItemProperty -Path $__dshArpKey -Name 'UninstallString' -Value ("`"{0}\uninstall.exe`"" -f $__dshApp) -PropertyType String -Force | Out-Null
    New-ItemProperty -Path $__dshArpKey -Name 'DisplayName' -Value 'DSH 测试条目' -PropertyType String -Force | Out-Null

    # 造一个假的遗留协议键（测试用），并记录真机那个键的存在性
    New-Item -Path $__dshLegKey -Force | Out-Null
    $__dshRealExisted = Test-Path -LiteralPath $__dshRealLeg

    # ---- 1. 第 [1] 段答「是」：ARP 与遗留键都要删 ----
    & powershell -NoProfile -ExecutionPolicy Bypass -File $__dshUninstall `
        -Root $__dshApp `
        -StartupDir ([System.IO.Path]::Combine($__dshT, 'startup')) `
        -LocalAppDataDir ([System.IO.Path]::Combine($__dshT, 'lad')) `
        -Answer1 yes -Answer2 no -Answer3 no `
        -LegacyProtocolRegKey $__dshLegKey 2>&1 | Out-Null
    Assert-Equal 0 $LASTEXITCODE '卸载脚本必须成功退出'

    Assert-True (-not (Test-Path -LiteralPath $__dshArpKey)) 'ARP 条目必须被删掉'
    Assert-True (-not (Test-Path -LiteralPath $__dshLegKey)) '遗留协议键（测试指定的那个）必须被删掉'
    Assert-Equal $__dshRealExisted (Test-Path -LiteralPath $__dshRealLeg) '真机遗留协议键不得被删'

    # ---- 2. 第 [3] 段答「否」：用户数据必须原样留下 ----
    $__dshBefore = @(Get-ChildItem -LiteralPath $__dshData -File).Count
    & powershell -NoProfile -ExecutionPolicy Bypass -File $__dshUninstall `
        -Root $__dshApp `
        -StartupDir ([System.IO.Path]::Combine($__dshT, 'startup')) `
        -LocalAppDataDir ([System.IO.Path]::Combine($__dshT, 'lad')) `
        -Answer1 no -Answer2 no -Answer3 no `
        -LegacyProtocolRegKey $__dshLegKey 2>&1 | Out-Null
    $__dshAfter = @(Get-ChildItem -LiteralPath $__dshData -File).Count
    Assert-Equal $__dshBefore $__dshAfter '第 [3] 段答否时用户数据必须一个字节都不少'

    # ---- 3. 第 [1] 段答「否」：ARP 条目必须留下 ----
    # 重建 ARP 条目（上一轮已删）
    New-Item -Path $__dshArpKey -Force | Out-Null
    New-ItemProperty -Path $__dshArpKey -Name 'UninstallString' -Value ("`"{0}\uninstall.exe`"" -f $__dshApp) -PropertyType String -Force | Out-Null

    & powershell -NoProfile -ExecutionPolicy Bypass -File $__dshUninstall `
        -Root $__dshApp `
        -StartupDir ([System.IO.Path]::Combine($__dshT, 'startup')) `
        -LocalAppDataDir ([System.IO.Path]::Combine($__dshT, 'lad')) `
        -Answer1 no -Answer2 no -Answer3 no `
        -LegacyProtocolRegKey $__dshLegKey 2>&1 | Out-Null
    Assert-True (Test-Path -LiteralPath $__dshArpKey) '第 [1] 段答否时 ARP 条目必须留下'

    # ---- 4. 不指向本安装根的 ARP 条目不得被删 ----
    $__dshOtherArp = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\DshOther-$__dshSuffix"
    New-Item -Path $__dshOtherArp -Force | Out-Null
    New-ItemProperty -Path $__dshOtherArp -Name 'UninstallString' -Value '"C:\some\other\place\uninstall.exe"' -PropertyType String -Force | Out-Null

    & powershell -NoProfile -ExecutionPolicy Bypass -File $__dshUninstall `
        -Root $__dshApp `
        -StartupDir ([System.IO.Path]::Combine($__dshT, 'startup')) `
        -LocalAppDataDir ([System.IO.Path]::Combine($__dshT, 'lad')) `
        -Answer1 yes -Answer2 no -Answer3 no `
        -LegacyProtocolRegKey $__dshLegKey 2>&1 | Out-Null
    Assert-True (Test-Path -LiteralPath $__dshOtherArp) '不指向本安装根的 ARP 条目不得被删'
    Assert-True (-not (Test-Path -LiteralPath $__dshArpKey)) '指向本安装根的 ARP 条目必须被删'
}
finally {
    Remove-Item -LiteralPath $__dshArpKey -Recurse -Force -ErrorAction SilentlyContinue
    Remove-Item -LiteralPath $__dshLegKey -Recurse -Force -ErrorAction SilentlyContinue
    Remove-Item -LiteralPath "HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\DshOther-$__dshSuffix" -Recurse -Force -ErrorAction SilentlyContinue
    Remove-TestDir $__dshT
}
