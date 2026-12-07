#     UninstallCarrier.Tests.ps1 - uninstall.exe 载体的端到端测试
#
#     验证：
#       1. 产物在 dist\release\uninstall.exe（.iss 的 [Files] 引用它）
#       2. --self-test 打印 4 行 KEY=VALUE，退出 0，且路径都是**绝对路径**
#       3. 释放出来的 .ps1 与仓库里的**逐字节一致**（双 BOM 陷阱就在这里）
#       4. 未知参数 -> 退出 2
#       5. --temp-dir 能指定临时目录（两段之间靠它传递同一个目录）
#       6. 载体自删不了自己：临时目录在安装根**之外**（否则卸载删不干净）

. (Join-Path $PSScriptRoot 'TestFramework.ps1')

$__dshRepo = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
$__dshExe  = [System.IO.Path]::Combine($__dshRepo, 'dist\release\uninstall.exe')

# 产物不存在就编一个（自包含单文件，第一次编比较慢）
if (-not (Test-Path -LiteralPath $__dshExe)) {
    $__dshProj = [System.IO.Path]::Combine($__dshRepo, 'src\uninstaller\DshLauncherUninstaller.csproj')
    & dotnet publish $__dshProj -c Release -o ([System.IO.Path]::Combine($__dshRepo, 'dist\release\_uninst_tmp')) 2>&1 | Out-Null
    if (Test-Path -LiteralPath ([System.IO.Path]::Combine($__dshRepo, 'dist\release\_uninst_tmp\uninstall.exe'))) {
        Copy-Item -LiteralPath ([System.IO.Path]::Combine($__dshRepo, 'dist\release\_uninst_tmp\uninstall.exe')) -Destination $__dshExe -Force
        Remove-Item -LiteralPath ([System.IO.Path]::Combine($__dshRepo, 'dist\release\_uninst_tmp')) -Recurse -Force -ErrorAction SilentlyContinue
    }
}

Assert-FileExists $__dshExe 'uninstall.exe 必须落在 dist\release\（.iss 的 [Files] 引用它）'

# ---- 1. --self-test：打印 4 行，退出 0 ----
# 临时目录放在**仓库内**而不是 %TEMP%：本机 .NET 8 的 Directory.CreateDirectory
# 在 %LOCALAPPDATA% 与 %USERPROFILE%\Documents 下会抛 UnauthorizedAccessException
# （它会向上遍历并访问祖先目录的属性，而那些目录的 ACL 禁止枚举）——
# 实测只有仓库所在的目录树可以建。测试目录因此放在 dist\ 下。
$__dshT = [System.IO.Path]::Combine($__dshRepo, 'dist\tmp\carrier-test-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Force -Path $__dshT | Out-Null
try {
    $__dshOut = & $__dshExe --self-test --temp-dir ([System.IO.Path]::Combine($__dshT, 'temp')) 2>&1
    Assert-Equal 0 $LASTEXITCODE '--self-test 必须退出 0'

    $__dshText = ($__dshOut | Out-String)
    foreach ($k in @('TEMP=', 'UNINSTALL_PS1=', 'COMMON_PS1=', 'COMMAND=')) {
        Assert-Contains $__dshText $k ("--self-test 必须打印 {0}" -f $k)
    }

    # 解析出四个值。键名含数字（UNINSTALL_PS1），所以正则要允许数字。
    $__dshKv = @{}
    foreach ($line in @($__dshOut)) {
        if ($line -match '^([A-Z0-9_]+)=(.*)$') { $__dshKv[$Matches[1]] = $Matches[2] }
    }
    Assert-True $__dshKv.ContainsKey('TEMP') '必须能解析出 TEMP'
    Assert-True $__dshKv.ContainsKey('COMMAND') '必须能解析出 COMMAND'

    # 路径必须是**绝对路径**：相对路径的临时目录会建在当前工作目录里，卸载时清不掉
    Assert-True ([System.IO.Path]::IsPathRooted($__dshKv['TEMP'])) 'TEMP 必须是绝对路径'
    Assert-True ([System.IO.Path]::IsPathRooted($__dshKv['UNINSTALL_PS1'])) 'UNINSTALL_PS1 必须是绝对路径'
    Assert-True ([System.IO.Path]::IsPathRooted($__dshKv['COMMON_PS1'])) 'COMMON_PS1 必须是绝对路径'

    # powershell 路径必须来自 %SystemRoot%，不能硬编码 C:\
    Assert-Contains $__dshKv['COMMAND'] 'powershell.exe' 'COMMAND 必须调 powershell.exe'
    Assert-Contains $__dshKv['COMMAND'] 'WindowsPowerShell' 'COMMAND 必须用 WindowsPowerShell\v1.0'
    Assert-Contains $__dshKv['COMMAND'] '-ExecutionPolicy Bypass' 'COMMAND 必须带 -ExecutionPolicy Bypass'
    Assert-Contains $__dshKv['COMMAND'] '-NoProfile' 'COMMAND 必须带 -NoProfile'

    # ---- 2. 释放出来的 .ps1 与仓库里的逐字节一致（双 BOM 陷阱）----
    foreach ($pair in @(
        @{ Name = 'Uninstall.ps1'; Src = [System.IO.Path]::Combine($__dshRepo, 'scripts\Uninstall.ps1') },
        @{ Name = '_Common.ps1';  Src = [System.IO.Path]::Combine($__dshRepo, 'scripts\_Common.ps1') }
    )) {
        $__dshExtracted = [System.IO.Path]::Combine($__dshKv['TEMP'], $pair.Name)
        Assert-FileExists $__dshExtracted ("{0} 必须被释放出来" -f $pair.Name)
        if (-not (Test-Path -LiteralPath $__dshExtracted)) { continue }

        $__dshH1 = (Get-FileHash -LiteralPath $__dshExtracted -Algorithm SHA256).Hash
        $__dshH2 = (Get-FileHash -LiteralPath $pair.Src -Algorithm SHA256).Hash
        Assert-Equal $__dshH2 $__dshH1 ("{0} 必须与源文件逐字节一致" -f $pair.Name)

        # 双 BOM 检查：EF BB BF EF BB BF
        $__dshBytes = [System.IO.File]::ReadAllBytes($__dshExtracted)
        $__dshDouble = ($__dshBytes.Length -ge 6 -and
            $__dshBytes[0] -eq 239 -and $__dshBytes[1] -eq 187 -and $__dshBytes[2] -eq 191 -and
            $__dshBytes[3] -eq 239 -and $__dshBytes[4] -eq 187 -and $__dshBytes[5] -eq 191)
        Assert-True (-not $__dshDouble) ("{0} 不得有双 BOM" -f $pair.Name)
    }
}
finally {
    Remove-Item -LiteralPath $__dshT -Recurse -Force -ErrorAction SilentlyContinue
}

# ---- 3. 未知参数 -> 退出 2 ----
# 用 cmd /c 调：直接 `&` 一个退出码非零的 exe 时，PowerShell 会把 stderr 当错误抛出
# （NativeCommandError），在 Run-Tests.ps1 的 ErrorActionPreference=Stop 下会中断整个测试文件。
$__dshOut2 = cmd /c "`"$__dshExe`" --no-such-flag 2>&1"
$__dshRc = $LASTEXITCODE
Assert-Equal 2 $__dshRc '未知参数必须退出 2'
Assert-Contains ($__dshOut2 | Out-String) 'usage:' '参数错误必须打印用法'

# ---- 4. --temp-dir 缺失路径参数 -> 退出 2 ----
cmd /c "`"$__dshExe`" --temp-dir 2>&1" | Out-Null
Assert-Equal 2 $LASTEXITCODE '--temp-dir 缺少路径参数必须退出 2'

# ---- 5. 临时目录不能在安装根**里面** ----
# 卸载要删掉整个安装根；载体自己也在临时目录里。临时目录若落在安装根内，
# 卸载就永远删不干净（自己的 exe 锁着目录）。
$__dshSrc = Get-Content -LiteralPath ([System.IO.Path]::Combine($__dshRepo, 'src\uninstaller\Program.cs')) -Raw
Assert-Contains $__dshSrc 'TempDirBesideInstallRoot' '临时目录必须放在安装根旁边（父目录），不是安装根里面'
Assert-Contains $__dshSrc 'Path.GetDirectoryName(Path.GetFullPath(installRoot))' '临时目录的位置必须由安装根的**父目录**推导'
