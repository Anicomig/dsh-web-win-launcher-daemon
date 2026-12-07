# scripts/tests/Run-Tests.ps1
# PowerShell 测试入口（零依赖，PS 5.1）。interfaces.md §1.3 T4。
#
# 用法：
#   powershell -NoProfile -ExecutionPolicy Bypass -File scripts\tests\Run-Tests.ps1
#   powershell -NoProfile -ExecutionPolicy Bypass -File scripts\tests\Run-Tests.ps1 -Filter Layout
#
# 行为：
#   - 跑本目录下所有 *.Tests.ps1（按文件名排序；TestFramework.ps1 不匹配该模式，
#     这里仍显式排除一次作为兜底）。
#   - 每个文件前打印 `── <文件名>`，文件后打印该文件的断言数与失败数。
#   - 结尾打印 `断言 N 条，失败 M 条`。
#   - 任一失败 → 退出码 1；全通过 → 退出码 0；没有匹配的测试文件 → 退出码 0。
#
# 作用域约定（重要）：
#   每个测试文件在 Invoke-TestFile 的**函数作用域**里 dot-source。dot-source 共享
#   作用域，所以测试文件里的变量会覆盖 runner 的同名局部变量 —— 实测
#   Framework.Tests.ps1 里的 `$assertionsBefore` 把 runner 的同名变量改了，
#   该文件的断言数被算成 15 而不是 40。因此：
#     (1) runner 的局部变量一律加 `__dsh` 前缀，避免与测试文件撞名；
#     (2) 每个文件放进函数作用域，测试文件之间互不可见；
#     (3) `$script:Assertions` / `$script:Failures` 仍跨文件累积（断言库用 script 作用域）。
#   测试文件不得自己 Clear() 这两个变量 —— 那会抹掉前面文件的真实失败（假绿）。

param(
    [string] $Filter = ''
)

$ErrorActionPreference = 'Stop'

$here = $PSScriptRoot
. (Join-Path $here 'TestFramework.ps1')

function Invoke-TestFile {
    param([System.IO.FileInfo] $TestFile)

    $__dshAssertionsBefore = $script:Assertions
    $__dshFailuresBefore = $script:Failures.Count
    $__dshThrew = $false

    try {
        . $TestFile.FullName
    } catch {
        # 测试文件本身抛出未捕获异常（断言库不会抛）必须记成失败，
        # 不能让它悄悄结束 —— 那正是 §0.5 说的假绿。
        $__dshThrew = $true
        Add-Failure ('测试文件抛出未捕获异常：' + $TestFile.Name + ' — ' + $_.Exception.Message)
    }

    return @{
        Assertions = $script:Assertions - $__dshAssertionsBefore
        Failures   = $script:Failures.Count - $__dshFailuresBefore
        Threw      = $__dshThrew
    }
}

# 找测试文件：只认 *.Tests.ps1，按文件名排序
$testFiles = @(Get-ChildItem -LiteralPath $here -Filter '*.Tests.ps1' -File |
    Where-Object { $_.Name -ne 'TestFramework.ps1' } |
    Sort-Object -Property Name)

if (-not [string]::IsNullOrWhiteSpace($Filter)) {
    $testFiles = @($testFiles | Where-Object { $_.Name -like ('*' + $Filter + '*') })
}

if ($testFiles.Count -eq 0) {
    Write-Host '（没有匹配的测试文件）'
    Write-Host ('断言 {0} 条，失败 {1} 条' -f $script:Assertions, $script:Failures.Count)
    exit 0
}

Write-Host ('测试目录：' + $here)
Write-Host ''

foreach ($testFile in $testFiles) {
    Write-Host ('── ' + $testFile.Name)
    $result = Invoke-TestFile -TestFile $testFile
    $suffix = if ($result.Threw) { '（异常中止）' } else { '' }
    Write-Host ('   断言 {0} 条，失败 {1} 条{2}' -f $result.Assertions, $result.Failures, $suffix)
    Write-Host ''
}

$total = Get-TestSummary
Write-Host ('断言 {0} 条，失败 {1} 条' -f $total.Assertions, $total.Failures)

if ($total.Failures -gt 0) { exit 1 }
exit 0
