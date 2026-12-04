# scripts/tests/Toolchain.Tests.ps1
. (Join-Path $PSScriptRoot 'TestFramework.ps1')

$repo = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
$checker = Join-Path $repo 'build\Check-Toolchain.ps1'

# 先断言被测对象存在：`& <不存在的脚本>` 抛 CommandNotFoundException，
# 它会中止 try 块且**不产生任何失败记录** —— 少了这条断言，检查器缺失时
# 本测试会"绿着"通过（$script:Failures.Count 仍是 0），TDD 的红灯就没了。
$checkerExists = Test-Path -LiteralPath $checker
Assert-True $checkerExists 'build\Check-Toolchain.ps1 必须存在'

if ($checkerExists) {
    # 注意：检查器探的是**机器全局**的 dotnet / csc / ps2exe —— 它们在任何开发机上都存在，
    # 所以不能断言"MISSING: dotnet"。能稳定断言的是 iscc：它装在仓库内 tools\innosetup\，
    # 一个空仓库必然没有。
    $fake = Join-Path $env:TEMP ('dsh-fake-repo-' + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Force -Path $fake | Out-Null
    try {
        $out = & $checker -RepoRoot $fake -Quiet 2>&1
        $text = $out -join "`n"
        Assert-Equal 1 $LASTEXITCODE '空仓库缺 iscc，退出码必须是 1'
        Assert-Contains $text 'MISSING: iscc' '必须报出 iscc 缺失'
        # -Quiet 只打印 MISSING 行，不打印 OK 行
        Assert-True ($text -notmatch '(?m)^OK:') '-Quiet 时不得打印 OK 行'
        # 全局工具存在时不该被误报为缺失（本机实测 dotnet / csc / ps2exe 都在）
        if (Get-Command dotnet -ErrorAction SilentlyContinue) {
            Assert-True ($text -notmatch 'MISSING: dotnet') 'dotnet 存在时不得报缺失'
        }
    } finally {
        Remove-Item -LiteralPath $fake -Recurse -Force -ErrorAction SilentlyContinue
    }
}