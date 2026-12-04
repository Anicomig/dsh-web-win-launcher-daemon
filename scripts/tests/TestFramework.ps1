# scripts/tests/TestFramework.ps1
# 零依赖断言库。本文件在 Task 1 只放最小骨架，Task 4 会补全其余断言。
# 约定：所有断言函数**不抛异常**，只把失败累积进 $script:Failures，一次运行报全部问题。
$script:Failures = New-Object System.Collections.ArrayList
$script:Assertions = 0

function Add-Failure {
    param([string] $Message)
    [void]$script:Failures.Add($Message)
    Write-Host ("  FAIL  " + $Message) -ForegroundColor Red
}

function Assert-True {
    param($Condition, [string] $Message)
    $script:Assertions++
    if (-not $Condition) { Add-Failure $Message }
}

function Assert-Equal {
    param($Expected, $Actual, [string] $Message)
    $script:Assertions++
    if ($Expected -ne $Actual) {
        Add-Failure ("{0}（期望 [{1}]，实际 [{2}]）" -f $Message, $Expected, $Actual)
    }
}

# 骨架里额外的唯一一个断言：Task 1 的 Toolchain.Tests.ps1 需要它，
# 否则「必须报出 iscc 缺失」这条断言会因为函数不存在而静默失效。
function Assert-Contains {
    param([string] $Haystack, [string] $Needle, [string] $Message)
    $script:Assertions++
    if ($Haystack -notlike ('*' + $Needle + '*')) { Add-Failure $Message }
}