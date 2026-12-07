# scripts/tests/TestFramework.ps1
# 零依赖断言库（PowerShell 5.1）。11 个函数，签名见 interfaces.md §1.3 T4。
# 约定：所有断言函数**不抛异常**，只把失败累积进 $script:Failures，
#       同时 $script:Assertions 计数，一次运行报全部问题。
#
# 初始化是**幂等**的：Run-Tests.ps1 会先 dot-source 本文件，各测试文件开头也会
# dot-source 一次。若不幂等，第二个文件会把前面累积的断言/失败清空。
if ($null -eq $script:Failures) { $script:Failures = New-Object System.Collections.ArrayList }
if ($null -eq $script:Assertions) { $script:Assertions = 0 }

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

function Assert-False {
    param($Condition, [string] $Message)
    $script:Assertions++
    if ($Condition) { Add-Failure $Message }
}

function Assert-Equal {
    param($Expected, $Actual, [string] $Message)
    $script:Assertions++
    # 用 -eq：PowerShell 的字符串比较大小写不敏感，正合 Windows 路径
    if (-not ($Expected -eq $Actual)) {
        Add-Failure ("{0}（期望 [{1}]，实际 [{2}]）" -f $Message, $Expected, $Actual)
    }
}

function Assert-FileExists {
    param([string] $Path, [string] $Message)
    $script:Assertions++
    $exists = $false
    try { $exists = [bool](Test-Path -LiteralPath $Path -PathType Leaf -ErrorAction Stop) } catch { $exists = $false }
    if (-not $exists) { Add-Failure ("{0}（文件不存在：[{1}]）" -f $Message, $Path) }
}

function Assert-FileNotExists {
    param([string] $Path, [string] $Message)
    $script:Assertions++
    $exists = $false
    try { $exists = [bool](Test-Path -LiteralPath $Path -PathType Leaf -ErrorAction Stop) } catch { $exists = $false }
    if ($exists) { Add-Failure ("{0}（文件不该存在：[{1}]）" -f $Message, $Path) }
}

function Assert-Contains {
    param([string] $Haystack, [string] $Needle, [string] $Message)
    $script:Assertions++
    $hay = [string]$Haystack
    $needle = [string]$Needle
    # 字面量子串、大小写不敏感（不用 -like：needle 里的 [ ] * ? 会被当通配符）
    if ($hay.IndexOf($needle, [System.StringComparison]::OrdinalIgnoreCase) -lt 0) { Add-Failure $Message }
}

function Assert-Throws {
    param([scriptblock] $Action, [string] $Message)
    $script:Assertions++
    $threw = $false
    # 显式钉住 Continue：Run-Tests.ps1 在脚本作用域设了 $ErrorActionPreference='Stop'，
    # 而计划里的单文件手动命令没有 —— 不钉住的话同一条断言在两种入口下结果会不同。
    # 钉住后语义与 Pester 的 Should -Throw 一致：只认**终止性**错误；
    # 需要捕获非终止错误请在脚本块里自己写 -ErrorAction Stop。
    $ErrorActionPreference = 'Continue'
    try {
        if ($null -ne $Action) { & $Action 2>&1 | Out-Null }
    } catch {
        $threw = $true
    }
    if (-not $threw) { Add-Failure $Message }
}

function New-TestDir {
    param([string] $Prefix = 'dsh-test')
    if ([string]::IsNullOrWhiteSpace($Prefix)) { $Prefix = 'dsh-test' }
    # 目录名里不能有非法字符，前缀来自调用方，做一次清洗
    $Prefix = [regex]::Replace($Prefix, '[^\w\-]', '_')
    $dir = Join-Path ([System.IO.Path]::GetTempPath()) ($Prefix + '-' + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Force -Path $dir | Out-Null
    return $dir
}

function Remove-TestDir {
    param([string] $Path)
    if ([string]::IsNullOrWhiteSpace($Path)) { return }
    try {
        if (Test-Path -LiteralPath $Path) {
            Remove-Item -LiteralPath $Path -Recurse -Force -ErrorAction SilentlyContinue
        }
    } catch { }
}

function Get-TestSummary {
    return @{ Failures = $script:Failures.Count; Assertions = $script:Assertions }
}
