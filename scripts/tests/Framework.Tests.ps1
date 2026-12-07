# scripts/tests/Framework.Tests.ps1
# Task 4：测试基座自测 —— 断言库自己坏了，测试必须能发现。
#
# 做法：对每个断言函数故意制造一次失败，确认它**真的被记录**进 $script:Failures，
# 然后只移除这条"故意"的记录（不是 Clear() —— 见下方 Invoke-FailureProbe 的注释）。
# 整轮跑完不得遗留失败，否则 Run-Tests.ps1 会报红。
#
# 约定（interfaces.md §0.5 / §1.3 T4）：断言只累积失败，**绝不抛异常**。

. (Join-Path $PSScriptRoot 'TestFramework.ps1')

# --- 守卫：11 个函数必须都在（interfaces.md §0.5 / §1.3 T4）-----------------
# 直接调用不存在的函数只会抛非终止的 CommandNotFoundException：它既不中止脚本、
# 也不写入 $script:Failures —— 红灯会假绿（§0.5 的同类陷阱）。
# 所以先逐个 Get-Command 显式断言，缺函数时本文件立刻 return，让红灯来自断言失败。
$requiredFunctions = @(
    'Add-Failure',
    'Assert-True',
    'Assert-False',
    'Assert-Equal',
    'Assert-FileExists',
    'Assert-FileNotExists',
    'Assert-Contains',
    'Assert-Throws',
    'New-TestDir',
    'Remove-TestDir',
    'Get-TestSummary'
)
$missingFunctions = @()
foreach ($fn in $requiredFunctions) {
    if (-not (Get-Command -Name $fn -ErrorAction SilentlyContinue)) { $missingFunctions += $fn }
}
Assert-True ($missingFunctions.Count -eq 0) ('TestFramework.ps1 必须提供 11 个函数，缺少：' + ($missingFunctions -join ', '))
if ($missingFunctions.Count -gt 0) { return }

# --- 探针：故意制造失败，确认被记录，再只撤掉这一条 ------------------------
# 为什么不用计划正文里的 $script:Failures.Clear()：
# Run-Tests.ps1 把所有 *.Tests.ps1 dot-source 进**同一个**作用域，失败列表是共享的。
# Framework.Tests.ps1 按字母序排在 Layout/Toolchain 之前、BuildRelease 之后，
# 一次 Clear() 会把前面文件（例如 BuildRelease.Tests.ps1）的真实失败一起抹掉 → 假绿。
# 所以这里按"前后差值"只移除探针自己新增的条目，其他文件的失败原样保留。
function Invoke-FailureProbe {
    param(
        [scriptblock] $Probe,
        [string] $What,
        [int] $ExpectedDelta = 1
    )
    $before = $script:Failures.Count
    & $Probe 6>$null | Out-Null
    $delta = $script:Failures.Count - $before
    for ($i = 0; $i -lt $delta; $i++) { $script:Failures.RemoveAt($script:Failures.Count - 1) }
    if ($delta -ne $ExpectedDelta) {
        Add-Failure ("基座自检：{0}（期望记录 {1} 条失败，实际记录 {2} 条）" -f $What, $ExpectedDelta, $delta)
    }
}

# Add-Failure 本身
Invoke-FailureProbe { Add-Failure '探针' } 'Add-Failure 必须把失败记进 $script:Failures'

# Assert-True
Invoke-FailureProbe { Assert-True $false '探针' } 'Assert-True 对 $false 必须记录失败'
Invoke-FailureProbe { Assert-True $null '探针' } 'Assert-True 对 $null 必须记录失败'

# Assert-False
Invoke-FailureProbe { Assert-False $true '探针' } 'Assert-False 对 $true 必须记录失败'
Invoke-FailureProbe { Assert-False 'x' '探针' } 'Assert-False 对非空字符串必须记录失败'

# Assert-Equal
Invoke-FailureProbe { Assert-Equal 1 2 '探针' } 'Assert-Equal 不等时必须记录失败'
Invoke-FailureProbe { Assert-Equal 'a' 'b' '探针' } 'Assert-Equal 字符串不等时必须记录失败'

# Assert-Contains
Invoke-FailureProbe { Assert-Contains 'hello world' 'nope' '探针' } 'Assert-Contains 未命中时必须记录失败'

# Assert-FileExists / Assert-FileNotExists
$probeDir = New-TestDir -Prefix 'dsh-fw-probe'
try {
    $probeFile = Join-Path $probeDir 'exists.txt'
    Set-Content -LiteralPath $probeFile -Value 'x' -Encoding UTF8
    Invoke-FailureProbe { Assert-FileExists (Join-Path $probeDir 'nope.txt') '探针' } 'Assert-FileExists 对缺失文件必须记录失败'
    Invoke-FailureProbe { Assert-FileNotExists $probeFile '探针' } 'Assert-FileNotExists 对已存在文件必须记录失败'
} finally {
    Remove-TestDir $probeDir
}

# Assert-Throws
Invoke-FailureProbe { Assert-Throws { } '探针' } 'Assert-Throws 对未抛异常的脚本块必须记录失败'
Invoke-FailureProbe { Assert-Throws { $null = 1 } '探针' } 'Assert-Throws 对无异常脚本块必须记录失败'

# Get-TestSummary 必须反映已记录的失败
Invoke-FailureProbe {
    $n = $script:Failures.Count
    Add-Failure '探针'
    if ((Get-TestSummary).Failures -ne ($n + 1)) { Add-Failure 'Get-TestSummary.Failures 未反映新增失败' }
} 'Get-TestSummary 必须反映已记录的失败'

# --- 正向：断言对正确输入必须通过 -----------------------------------------
Assert-True $true 'Assert-True 对 $true 必须通过'
Assert-True 1 'Assert-True 对非零值必须通过'
Assert-False $false 'Assert-False 对 $false 必须通过'
Assert-False $null 'Assert-False 对 $null 必须通过'
Assert-False 0 'Assert-False 对 0 必须通过'

# 大小写不敏感（Windows 路径）
Assert-Equal 'C:\a\b' 'c:\A\B' 'Assert-Equal 必须大小写不敏感（Windows 路径）'
Assert-Equal $null $null 'Assert-Equal 对 $null 必须通过'
Assert-Equal 42 42 'Assert-Equal 对相等数字必须通过'

Assert-Contains 'hello world' 'lo wo' 'Assert-Contains 必须命中子串'
Assert-Contains 'hello world' 'HELLO' 'Assert-Contains 必须大小写不敏感'
Assert-Contains 'a[b]c' '[b]' 'Assert-Contains 必须按字面量匹配（不得把 [ ] 当通配符）'

# Assert-Throws 必须捕获两类错误
Assert-Throws { throw 'boom' } 'Assert-Throws 必须捕获 throw'
Assert-Throws { Get-Item -LiteralPath 'Z:\dsh-no-such-path' -ErrorAction Stop } 'Assert-Throws 必须捕获 cmdlet 终止错误'

# 断言计数必须递增
$assertionsBefore = $script:Assertions
Assert-True $true '计数探针'
Assert-Equal ($assertionsBefore + 1) $script:Assertions '每条断言都必须让 $script:Assertions 加一'

# --- New-TestDir / Remove-TestDir -----------------------------------------
$d = New-TestDir -Prefix 'dsh-fw'
Assert-True (Test-Path -LiteralPath $d -PathType Container) 'New-TestDir 必须建出目录'
Assert-True ($d -like (Join-Path ([System.IO.Path]::GetTempPath()) 'dsh-fw-*')) 'New-TestDir 必须返回 %TEMP%\<prefix>-<guid>'

Set-Content -LiteralPath (Join-Path $d 'x.txt') -Value 'hi' -Encoding UTF8
Assert-FileExists (Join-Path $d 'x.txt') 'Assert-FileExists 必须命中已存在的文件'
Assert-FileNotExists (Join-Path $d 'nope.txt') 'Assert-FileNotExists 必须命中缺失文件'

Remove-TestDir $d
Assert-True (-not (Test-Path -LiteralPath $d)) 'Remove-TestDir 必须删掉目录'
# 重复删除、删除不存在的目录都必须静默（不抛异常、不记失败）
Remove-TestDir $d
Remove-TestDir (Join-Path ([System.IO.Path]::GetTempPath()) ('dsh-fw-missing-' + [guid]::NewGuid().ToString('N')))
Remove-TestDir $null
Remove-TestDir ''
Assert-Equal 0 $script:Failures.Count 'Remove-TestDir 对不存在的路径 / $null / 空串必须静默'

# --- Get-TestSummary ------------------------------------------------------
$beforeSummary = $script:Assertions
$summary = Get-TestSummary
Assert-True ($summary -is [hashtable]) 'Get-TestSummary 必须返回 hashtable'
Assert-True ($summary.ContainsKey('Failures')) 'Get-TestSummary 必须含 Failures 字段'
Assert-True ($summary.ContainsKey('Assertions')) 'Get-TestSummary 必须含 Assertions 字段'
Assert-Equal $beforeSummary $summary.Assertions 'Get-TestSummary.Assertions 必须等于调用时的断言计数'
Assert-Equal $script:Failures.Count $summary.Failures 'Get-TestSummary.Failures 必须等于当前失败数'
Assert-Equal 2 $summary.Keys.Count 'Get-TestSummary 必须恰好返回 Failures / Assertions 两个字段'

# --- 收尾：本文件不得遗留失败 ---------------------------------------------
Assert-Equal 0 $script:Failures.Count 'Framework.Tests.ps1 结束时不得遗留失败（否则 Run-Tests 会红）'
