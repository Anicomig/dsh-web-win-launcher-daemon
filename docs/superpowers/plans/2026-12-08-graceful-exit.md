# 优雅退出实施计划（C1–C7）

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 给托盘与守护进程加上"礼貌退出"通道（命名事件），让托盘菜单的退出项和卸载脚本都先请求它们自行退出、只在超时后才强杀；同时把卸载的进程检查限制在"本安装根下的进程"，并把"dsh web 的 node 进程一律不碰"这条硬规则落实到代码与输出里。

**Architecture:** 两侧各建一个同名的命名 `EventWaitHandle`（`Local\DshLauncher.<Component>.Exit.<suffix>`，`suffix` = `SHA256(小写化的安装根)` 的前 8 字节十六进制）。托盘在 UI 线程外注册 `ThreadPool.RegisterWaitForSingleObject`，收到信号后 `BeginInvoke` 回 UI 线程 `ExitThread()`；守护进程把主循环里 7 处 `Start-Sleep` 全部换成 `Wait-ExitOrSleep`，收到信号就地 `exit 0`。请求方（托盘的 `DaemonController`、`scripts\Uninstall.ps1`）只做三件事：打开同名事件、`Set()`、等进程消失；超时才回退到 `Kill`。事件名由 `scripts\_Common.ps1`、`src/launcher/Tray/ExitSignal.cs`、`src/shared/ExitSignalName.cs` 三处按同一算法派生，用跨语言 parity 测试钉住。

**Tech Stack:** PowerShell 5.1（脚本层）、C# 5 / .NET Framework 4.0（托盘，`csc.exe`）、PS2EXE 1.0.17（守护进程）、零依赖 PowerShell 断言基座（`scripts\tests\Run-Tests.ps1`）、xUnit（`src\launcher\tests`）。

**Spec:** `docs/superpowers/specs/2026-12-04-layout-restructure-design.md`（v3，§5.6 / §7.3 / §10）

**配套记录:** `docs/superpowers/plans/interfaces.md` —— 本计划每个任务完成后必须在 §2 追加自己的记录（T→C 编号），并由 lead 汇总进主表。

---

## Global Constraints

以下每一条都来自 spec 或本机实测，**所有任务隐含包含本节**。

- **PowerShell 版本**：全部脚本与测试跑在 **Windows PowerShell 5.1**（`powershell.exe`），不是 `pwsh` 7。读写字节一律用 .NET API，禁止 `-Encoding Byte`。
- **不申请管理员权限**：全链路 per-user，任何地方都不写 HKLM、不 `runas`。
- **`.ps1` 编码**：含中文的 `.ps1` 一律 **UTF-8 带 BOM**。`edit` 工具会抹掉 BOM —— 每次改完 `.ps1` 都要重新补 BOM 并复验。
- **`.cmd` 纯 ASCII**：新加的 `.cmd` 一律纯 ASCII。
- **不改源码 ≠ 生效**：三个二进制分别由 `csc.exe` / PS2EXE / `dotnet publish` 产出。验收一律以**重新编译后的产物**为准。
- **测试基线不许回退**：`scripts\tests\Run-Tests.ps1` 现在是 **841 条断言 / 0 失败**（`fd86ece` 之后）。`dotnet test src\launcher\tests\Tray.Tests.csproj` = 32，`dotnet test src\confighost\tests\ConfigHost.Tests.csproj` = 48，`node --test src\tools\test-page-logic.mjs` = 16。
- **测试不许碰真机状态**：需要真实安装树的测试一律在 `%TEMP%` 或 `dist\tmp\` 下造一次性目录，跑完清理。`HKCU` 只写随机名字的键并在 `finally` 里删。
- **本机路径陷阱**：`.NET 8` 的 `Directory.CreateDirectory` 对 `%LOCALAPPDATA%\Temp`、`%USERPROFILE%\Documents`、`%SystemRoot%\Temp` 会抛 `UnauthorizedAccessException`；需要临时目录的 .NET 测试用 `dist\tmp\...`。
- **`node` 进程一律不碰**（用户明确要求）：卸载脚本**不得**结束 `node.exe`；托盘菜单里已有的 node 操作项（`关闭/重启/启动 dsh web`）保持现状，那是用户主动点击的动作。
- **`<root>\log\web_*.log` 会被 node 锁住**（实测）：`CONFIG_GATEWAY_LOG_ENABLED = $true` 时守护进程用 `-RedirectStandardOutput` 把 node 的 stdout 写进该文件，句柄由 node 继承；**守护进程退出后句柄仍在 node 手里**，此时 `log\` 目录删不掉，只有 node 退出后才释放。卸载必须如实报告这一点，不许假装删干净。
- **信号必须在同一会话**：事件名用 `Local\` 前缀（per-session）。托盘、守护进程、卸载器都是同一登录会话里的 per-user 进程，满足前提。

---

## Review Focus

- **托盘正忙（菜单打开 / 通知气泡显示）时收到退出信号**：用户期望的是"点完就退"，最坏是等菜单收起后退。信号必须在 UI 线程上执行退出，不能在回调线程直接 `Application.ExitThread()`。
- **守护进程正处在 `Invoke-Launch` 中途收到信号**：它可能再拉起一个 node 才退出。用户期望的是"不再多起一个"，实际能做到的是"最多多起一个"。托盘侧因此必须**先请求守护进程退出并等它真的消失，再去处理 node**，否则会留下一个孤儿 node。
- **进程名相同但属于另一棵树**（dev 树 vs 真机安装）：用户期望卸载只影响自己那棵树。必须按 `ExecutablePath` 是否落在本安装根下过滤。
- **`log\` 被 node 锁住**：用户期望"卸载完了文件夹就没了"。实际会剩 `log\`，必须逐条说明原因与解法，不能只报一句"删不掉"。
- **卸载器被资源管理器双击启动**：用户期望看到能输入确认词的窗口。当前 `uninstall.exe` 是 CUI 子系统，会开一个控制台窗口（实测 conhost +1）——**本计划不改这一点**，但要验证礼貌退出不破坏这个交互。

---

## File Structure

**新建**

| 文件 | 职责 |
|---|---|
| `src/shared/ExitSignalName.cs` | 事件名派生算法的**唯一 C# 实现**（`namespace LauncherPaths`，C# 5）。被托盘、`Tray.Tests`、`ConfigHost.Tests`、`pathprobe` 各自 `<Compile Include>` |
| `src/launcher/Tray/ExitSignal.cs` | 托盘侧接收端：注册命名事件、跨线程回调、回 UI 线程 `ExitThread()` |
| `scripts/tests/ExitSignal.Tests.ps1` | 事件名派生（PS 侧）+ 跨语言 parity + 端到端信号投递 |

**修改**

| 文件 | 改动 |
|---|---|
| `scripts/_Common.ps1` | 加 `Get-ExitEventName`（PS 侧唯一实现）、`Request-GracefulExit`（发信号 + 等消失） |
| `src/daemon/DshLauncherDaemon.ps1` | 加 `Wait-ExitOrSleep` 与 `Stop-DaemonNow`；主循环 7 处 `Start-Sleep` 全部替换 |
| `src/launcher/Program.cs` | 启动时装配 `ExitSignal`，退出时释放 |
| `src/launcher/Tray/DaemonController.cs` | `StopDaemon()` 改为"先礼貌、超时才强杀"，新增 `StopDaemonGracefully(int)` |
| `src/launcher/Tray/ContextMenuBuilder.cs` | 4 个退出项改走 `StopDaemonGracefully`；`OnStopAllKeepTray` 调整顺序 |
| `src/launcher/build.cmd` | 编译列表加 `ExitSignal.cs` 与 `..\shared\ExitSignalName.cs` |
| `src/launcher/tests/Tray.Tests.csproj` | `<Compile Include>` 加 `ExitSignalName.cs` |
| `src/confighost/tests/ConfigHost.Tests.csproj` | 同上（保持三个项目都编同一份） |
| `src/tools/pathprobe/pathprobe.csproj` | 同上 |
| `scripts/Uninstall.ps1` | 进程检查按安装根过滤；新增 `-KillRunning`；走优雅退出；`log\` 锁住的诚实报告 |
| `scripts/tests/UninstallGraceful.Tests.ps1` | 卸载侧的进程归属过滤与优雅退出（新建，见下） |

> **为什么不把事件名派生放进 `PathResolver.cs`**：那个文件是 14 个路径字段的契约，被 `ResolvedPaths_HasExactlyTheFourteenFieldsInOrder` 用反射逐字段断言。往里加非路径成员会让那条测试变味。派生算法单独一个文件，同样被四处共享。

---

### Task C1: 事件名派生（C# + PS 双实现 + parity）

**Files:**
- Create: `src/shared/ExitSignalName.cs`
- Create: `scripts/tests/ExitSignal.Tests.ps1`
- Modify: `scripts/_Common.ps1`（在 `Show-Integrity` 之后追加 `Get-ExitEventName`）
- Modify: `src/launcher/tests/Tray.Tests.csproj`
- Modify: `src/confighost/tests/ConfigHost.Tests.csproj`
- Modify: `src/tools/pathprobe/pathprobe.csproj`

**Interfaces:**
- Consumes: 无
- Produces:
  - C#: `LauncherPaths.ExitSignalName.For(string installRoot, string component) -> string`，`component` 取 `"Tray"` 或 `"Daemon"`
  - PS: `Get-ExitEventName -InstallRoot <string> -Component <string> -> [string]`
  - 返回值形如 `Local\DshLauncher.Tray.Exit.4aa0add73baa11bc`

算法（两侧逐字一致）：

```
s      = installRoot.TrimEnd('\').ToLowerInvariant()
digest = SHA256(UTF8(s))
suffix = digest[0..7] 各字节转两位小写十六进制，拼接   // 16 个字符
result = "Local\DshLauncher." + component + ".Exit." + suffix
```

- [ ] **Step 1: 写 C# 实现**

`src/shared/ExitSignalName.cs`，C# 5 语法（不许用 `var` 之外的 C# 6+ 特性、不许用字符串插值）：

```csharp
// src/shared/ExitSignalName.cs
// 「礼貌退出」命名事件的名字派生 —— C# 侧唯一实现。
// 与 scripts\_Common.ps1 的 Get-ExitEventName 必须逐字节一致，
// 由 scripts\tests\ExitSignal.Tests.ps1 跨语言比对钉住。
using System;
using System.Security.Cryptography;
using System.Text;

namespace LauncherPaths
{
    internal static class ExitSignalName
    {
        internal static string For(string installRoot, string component)
        {
            // 与 PS 侧同一套规范化：去尾部分隔符 -> 转小写。
            string normalized = (installRoot ?? string.Empty).TrimEnd('\\').ToLowerInvariant();
            string suffix;
            using (SHA256 sha = SHA256.Create())
            {
                byte[] digest = sha.ComputeHash(Encoding.UTF8.GetBytes(normalized));
                StringBuilder sb = new StringBuilder(16);
                for (int i = 0; i < 8; i++) sb.Append(digest[i].ToString("x2"));
                suffix = sb.ToString();
            }
            return @"Local\DshLauncher." + component + ".Exit." + suffix;
        }
    }
}
```

- [ ] **Step 2: 写 PS 实现**

在 `scripts/_Common.ps1` 的 `Show-Integrity` 函数之后追加（**改完补 UTF-8 BOM**）：

```powershell
# 事件名派生 —— PS 侧唯一实现。
# 与 src\shared\ExitSignalName.cs 必须逐字节一致。
# 为什么不用 GetHashCode()：它跨进程不稳定（.NET 随机化字符串哈希），
# 而这里要求两个进程各自算出同一个名字。
function Get-ExitEventName {
    param(
        [Parameter(Mandatory=$true)][string] $InstallRoot,
        [Parameter(Mandatory=$true)][ValidateSet('Tray','Daemon')][string] $Component
    )

    $normalized = $InstallRoot.TrimEnd('\').ToLowerInvariant()
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try {
        $digest = $sha.ComputeHash([System.Text.Encoding]::UTF8.GetBytes($normalized))
    } finally {
        $sha.Dispose()
    }

    $suffix = -join ($digest[0..7] | ForEach-Object { $_.ToString('x2') })
    return ('Local\DshLauncher.{0}.Exit.{1}' -f $Component, $suffix)
}
```

- [ ] **Step 3: 把新文件加进三个项目的编译列表**

`src/launcher/tests/Tray.Tests.csproj`、`src/confighost/tests/ConfigHost.Tests.csproj`、`src/tools/pathprobe/pathprobe.csproj` 的 `<ItemGroup>` 里各加一行（与已有的 `PathResolver.cs` 并列）：

```xml
    <Compile Include="..\..\shared\ExitSignalName.cs" Link="ExitSignalName.cs" />
```

（`src/confighost/tests` 与 `src/tools/pathprobe` 的相对层级若不同，按各自已有 `PathResolver.cs` 那一行的层级照抄。）

- [ ] **Step 4: 写失败的测试**

`scripts/tests/ExitSignal.Tests.ps1`（**UTF-8 带 BOM**）：

```powershell
# scripts/tests/ExitSignal.Tests.ps1
# C1：事件名派生（PS 侧）+ 跨语言 parity（C# 侧）。
. (Join-Path $PSScriptRoot 'TestFramework.ps1')

# 与其他测试文件一致的 repo 根约定（DaemonPaths/E2E/PathParity 都这么写）
$__dshRepo = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path

$__dshCommon = [System.IO.Path]::Combine($__dshRepo, 'scripts\_Common.ps1')
Assert-True (Test-Path -LiteralPath $__dshCommon) 'scripts\_Common.ps1 必须存在'
. $__dshCommon

# 规范化：尾部分隔符与大小写都不该改变结果
Assert-Equal (Get-ExitEventName -InstallRoot 'F:\Programs\DshLauncher' -Component 'Tray') `
             (Get-ExitEventName -InstallRoot 'F:\Programs\DshLauncher\' -Component 'Tray') `
             '尾部分隔符不影响事件名'
Assert-Equal (Get-ExitEventName -InstallRoot 'F:\Programs\DshLauncher' -Component 'Tray') `
             (Get-ExitEventName -InstallRoot 'f:\programs\dshlauncher' -Component 'Tray') `
             '大小写不影响事件名'

# 不同的根 / 不同的组件必须得到不同的名字
Assert-True ((Get-ExitEventName -InstallRoot 'F:\A' -Component 'Tray') -ne `
             (Get-ExitEventName -InstallRoot 'F:\B' -Component 'Tray')) '不同安装根必须得到不同事件名'
Assert-True ((Get-ExitEventName -InstallRoot 'F:\A' -Component 'Tray') -ne `
             (Get-ExitEventName -InstallRoot 'F:\A' -Component 'Daemon')) '不同组件必须得到不同事件名'

# 形状
Assert-True ((Get-ExitEventName -InstallRoot 'F:\A' -Component 'Tray') -match `
             '^Local\\DshLauncher\.Tray\.Exit\.[0-9a-f]{16}$') '事件名形状必须是 Local\DshLauncher.<C>.Exit.<16 hex>'
```

- [ ] **Step 5: 跑测试确认它先红**

Run: `powershell -NoProfile -ExecutionPolicy Bypass -File scripts\tests\Run-Tests.ps1 -Filter ExitSignal`
Expected: 因为有 `Test-Path` + `Assert-True` 守卫，缺 `_Common.ps1` 会记 FAIL；补上 `_Common.ps1` 后若 `Get-ExitEventName` 未定义，`Assert-Equal` 收到 `$null` → FAIL。

- [ ] **Step 6: 跑测试确认它绿**

Run: `powershell -NoProfile -ExecutionPolicy Bypass -File scripts\tests\Run-Tests.ps1 -Filter ExitSignal`
Expected: `断言 6 条，失败 0 条`

- [ ] **Step 7: 加跨语言 parity 测试**

在 `scripts/tests/ExitSignal.Tests.ps1` 末尾追加。用 `src\tools\pathprobe` 旁边新建一个最小的 C# 探针太麻烦，改为**直接编译一个一次性探针**到 `dist\tmp\`：

```powershell
# ── 跨语言 parity ─────────────────────────────────────────────
# 用 csc.exe 现编一个小探针，让它调用 LauncherPaths.ExitSignalName.For，
# 与 PS 侧逐字比对。探针编在 dist\tmp\ 下，跑完删。
$__dshCsc = [System.IO.Path]::Combine($env:SystemRoot, 'Microsoft.NET\Framework64\v4.0.30319\csc.exe')
Assert-True (Test-Path -LiteralPath $__dshCsc) '必须找到 csc.exe（托盘构建用的那个）'

$__dshTmp = [System.IO.Path]::Combine($__dshRepo, 'dist\tmp\exitname-probe')
try {
    New-Item -ItemType Directory -Path $__dshTmp -Force | Out-Null
    $__dshProbeSrc = [System.IO.Path]::Combine($__dshTmp, 'Probe.cs')
    $__dshSrc = [System.IO.Path]::Combine($__dshRepo, 'src\shared\ExitSignalName.cs')
    Assert-FileExists $__dshSrc 'src\shared\ExitSignalName.cs 必须存在'
    $__dshCode = @"
using System;
internal static class Probe
{
    private static int Main(string[] args)
    {
        Console.WriteLine(LauncherPaths.ExitSignalName.For(args[0], args[1]));
        return 0;
    }
}
"@
    [System.IO.File]::WriteAllText($__dshProbeSrc, $__dshCode, (New-Object System.Text.UTF8Encoding($false)))

    $__dshExe = [System.IO.Path]::Combine($__dshTmp, 'probe.exe')
    $__dshOut = & $__dshCsc /nologo /target:exe /platform:anycpu /out:$__dshExe $__dshSrc $__dshProbeSrc 2>&1
    Assert-True (Test-Path -LiteralPath $__dshExe) ('探针必须编译成功（csc 输出：' + ($__dshOut -join ' | ') + '）')

    foreach ($__dshRoot in @('F:\Programs\DshLauncher', 'F:\Programs\DshLauncher\', 'f:\programs\dshlauncher', 'C:\A\B')) {
        foreach ($__dshComp in @('Tray', 'Daemon')) {
            $__dshPs  = Get-ExitEventName -InstallRoot $__dshRoot -Component $__dshComp
            $__dshCs  = (& $__dshExe $__dshRoot $__dshComp).Trim()
            Assert-Equal $__dshPs $__dshCs ('C# 与 PS 必须算出同一个事件名：' + $__dshRoot + ' / ' + $__dshComp)
        }
    }
}
finally {
    if (Test-Path -LiteralPath $__dshTmp) { Remove-Item -LiteralPath $__dshTmp -Recurse -Force -ErrorAction SilentlyContinue }
}
```

- [ ] **Step 8: 跑测试确认 parity 绿**

Run: `powershell -NoProfile -ExecutionPolicy Bypass -File scripts\tests\Run-Tests.ps1 -Filter ExitSignal`
Expected: `断言 14 条，失败 0 条`

- [ ] **Step 9: 记录并提交**

在 `docs/superpowers/plans/interfaces.md` §2 追加 `### C1 记录`，写清：`Get-ExitEventName` / `ExitSignalName.For` 的签名、规范化规则（去尾 `\` + 小写）、`Local\` 前缀的原因、四个 `<Compile Include>` 的位置、新增断言数。

```bash
git add src/shared/ExitSignalName.cs src/launcher/tests/Tray.Tests.csproj \
        src/confighost/tests/ConfigHost.Tests.csproj src/tools/pathprobe/pathprobe.csproj \
        scripts/_Common.ps1 scripts/tests/ExitSignal.Tests.ps1 docs/superpowers/plans/interfaces.md
git commit -m "feat(exit): derive the graceful-exit event name identically in C# and PowerShell"
```

---

### Task C2: 托盘侧接收端

**Files:**
- Create: `src/launcher/Tray/ExitSignal.cs`
- Modify: `src/launcher/Program.cs`（在 `RunTray` 里装配）
- Modify: `src/launcher/build.cmd`（编译列表）
- Test: `src/launcher/tests/Tray.Tests.csproj` 已由 C1 引入 `ExitSignalName.cs`

**Interfaces:**
- Consumes: `LauncherPaths.ExitSignalName.For(installRoot, "Tray")`
- Produces: `DshLauncher.Tray.ExitSignal` 类
  - `ExitSignal(string eventName, Control marshalTarget, EventHandler onExitRequested)`
  - `void Start()` / `void Dispose()`

- [ ] **Step 1: 写接收端**

`src/launcher/Tray/ExitSignal.cs`（C# 5，**不要**用 `async`、字符串插值、`nameof`）：

```csharp
// Tray\ExitSignal.cs - 接收「礼貌退出」信号。
//
// 为什么需要它：托盘没有窗口，也没有消息循环之外的任何输入通道，
// 外部（卸载脚本、另一个托盘菜单项）无法让它「自己退出」，只能 Kill。
// Kill 会让它来不及写完日志、也让卸载脚本无法区分「正常退出」和「被杀」。
//
// 实现要点（都实测过）：
//   * 命名 EventWaitHandle 跨进程可用（PS 5.1 与 .NET 4.0 都支持）。
//   * ThreadPool.RegisterWaitForSingleObject 的回调跑在线程池线程上，
//     绝不能在那里直接 Application.ExitThread()。必须 BeginInvoke 回 UI 线程。
//   * 用于 marshaling 的 Form 不需要 Show()：强制取一次 Handle 就够了，
//     托盘因此不需要任何可见窗口。
using System;
using System.Threading;
using System.Windows.Forms;

namespace DshLauncher.Tray
{
    internal sealed class ExitSignal : IDisposable
    {
        private readonly string _eventName;
        private readonly Control _marshalTarget;
        private readonly EventHandler _onExitRequested;

        private EventWaitHandle _handle;
        private RegisteredWaitHandle _registration;

        internal ExitSignal(string eventName, Control marshalTarget, EventHandler onExitRequested)
        {
            if (string.IsNullOrEmpty(eventName)) throw new ArgumentNullException("eventName");
            if (marshalTarget == null) throw new ArgumentNullException("marshalTarget");
            if (onExitRequested == null) throw new ArgumentNullException("onExitRequested");

            _eventName = eventName;
            _marshalTarget = marshalTarget;
            _onExitRequested = onExitRequested;
        }

        /// <summary>
        /// Creates the named event and starts waiting. Returns false (and stays
        /// inert) when the event cannot be created: a tray that cannot be asked
        /// to exit politely is still a working tray.
        /// </summary>
        internal bool Start()
        {
            try
            {
                _handle = new EventWaitHandle(
                    false, EventResetMode.AutoReset, _eventName);
            }
            catch
            {
                _handle = null;
                return false;
            }

            try
            {
                _registration = ThreadPool.RegisterWaitForSingleObject(
                    _handle, new WaitOrTimerCallback(OnSignalled), null,
                    Timeout.Infinite, false);
                return true;
            }
            catch
            {
                Dispose();
                return false;
            }
        }

        private void OnSignalled(object state, bool timedOut)
        {
            if (timedOut) return;

            // Pool thread: hop back to the UI thread before touching WinForms.
            try
            {
                _marshalTarget.BeginInvoke((MethodInvoker)delegate
                {
                    EventHandler handler = _onExitRequested;
                    if (handler != null) handler(this, EventArgs.Empty);
                });
            }
            catch
            {
                // The window is gone or shutting down: nothing left to ask.
            }
        }

        public void Dispose()
        {
            if (_registration != null)
            {
                try { _registration.Unregister(null); } catch { }
                _registration = null;
            }
            if (_handle != null)
            {
                try { _handle.Close(); } catch { }
                _handle = null;
            }
        }
    }
}
```

- [ ] **Step 2: 在 Program.cs 里装配**

`TrayApplicationContext` 加一个字段与构造参数。`RunTray` 里建一个只用来 marshaling 的 `Form`（不 `Show()`），装配 `ExitSignal`：

```csharp
// ---- 装配点：在 RunTray 的 using (var host = ...) 内部、Application.Run 之前 ----
//
// 这个 Form 只用来把线程池回调 marshaling 回 UI 线程，永不显示。
// 不 Show() 也能有 Handle —— 强制读一次 Handle 属性即可。
using (var marshal = new Form())
{
    IntPtr ignored = marshal.Handle;
    Log("marshal handle = 0x" + ignored.ToInt64().ToString("X"));

    string eventName = LauncherPaths.ExitSignalName.For(paths.InstallRoot, "Tray");
    using (var exitSignal = new ExitSignal(eventName, marshal, OnGracefulExit))
    {
        Log("exit event = " + eventName + " started=" + exitSignal.Start().ToString());
        Application.Run(ctx);
    }
}
```

`paths` 来自 `TrayConfig.Load().Paths`。`OnGracefulExit` 是一个静态方法，写日志后调用 `Application.ExitThread()`：

```csharp
private static void OnGracefulExit(object sender, EventArgs e)
{
    Log("graceful exit requested via named event");
    Application.ExitThread();
}
```

- [ ] **Step 3: 加进编译列表**

`src/launcher/build.cmd` 的 `csc` 参数里，在 `"%PROJDIR%\Tray\NotifyIconHost.cs" ^` 之后加两行：

```
  "%PROJDIR%\Tray\ExitSignal.cs" ^
  "%PROJDIR%\..\shared\ExitSignalName.cs" ^
```

- [ ] **Step 4: 重新编译托盘并确认能起**

Run: `cmd /c src\launcher\build.cmd`
Expected: 末行 `Built ...\dist\dev-install\launcher\DshLauncher.exe`，且 `icacls` 步骤没报错。

- [ ] **Step 5: 手工验证信号真的能让托盘退出**

```powershell
$root = (Resolve-Path 'dist\dev-install').Path
$exe  = "$root\launcher\DshLauncher.exe"
$p = Start-Process $exe -PassThru
Start-Sleep -Seconds 3
"活着=$(-not $p.HasExited)"
. .\scripts\_Common.ps1
$name = Get-ExitEventName -InstallRoot $root -Component 'Tray'
$ev = [System.Threading.EventWaitHandle]::OpenExisting($name)
$ev.Set(); $ev.Dispose()
"5 秒内退出=$($p.WaitForExit(5000))"
```

Expected: `活着=True` 然后 `5 秒内退出=True`。若托盘已在运行（单实例互斥体），先退出它再试。

- [ ] **Step 6: 跑托盘单测确认没回归**

Run: `dotnet test src\launcher\tests\Tray.Tests.csproj`
Expected: `Passed! - Failed: 0, Passed: 32`

- [ ] **Step 7: 记录并提交**

`interfaces.md` §2 追加 C2 记录：`ExitSignal` 的构造签名、`Start()` 返回 bool 的原因、marshaling Form 不 `Show()` 的事实、实测退出耗时。

```bash
git add src/launcher/Tray/ExitSignal.cs src/launcher/Program.cs src/launcher/build.cmd docs/superpowers/plans/interfaces.md
git commit -m "feat(tray): accept a graceful exit request over a named event"
```

---

### Task C3: 托盘菜单改走优雅退出

**Files:**
- Modify: `src/launcher/Tray/DaemonController.cs`（`StopDaemon` 改为超时才强杀；新增 `StopDaemonGracefully`）
- Modify: `src/launcher/Tray/ContextMenuBuilder.cs`（4 个退出项）

**Interfaces:**
- Consumes: `LauncherPaths.ExitSignalName.For(installRoot, "Daemon")`
- Produces: `DaemonController.StopDaemonGracefully(int waitMs) -> string`（人可读结果串，永不抛）
  - `StopDaemon()` 保留，语义改为「先请求礼貌退出，超时才 Kill」

- [ ] **Step 1: 写 `StopDaemonGracefully`**

在 `DaemonController` 里加。要点：

- 用 `cfg.Paths.InstallRoot` 派生事件名。
- `EventWaitHandle.OpenExisting` 打开（**不**创建）——如果守护进程还没起来，`OpenExisting` 抛 `WaitHandleCannotBeOpenedException`，此时直接返回"守护进程未在运行"。
- `Set()` 后轮询 `Process.GetProcessesByName`，每 100 ms 一次，直到全部消失或超时。
- 超时返回一句明确的"仍在运行，可能没有响应退出请求"。
- 全程 `try/catch`，只返回字符串。

```csharp
/// <summary>
/// Asks every daemon process to exit on its own, waiting up to waitMs for it
/// to actually disappear. Never kills: the caller decides whether to escalate.
/// </summary>
public string StopDaemonGracefully(int waitMs)
{
    try
    {
        Process[] procs = Process.GetProcessesByName(DaemonProcessName);
        if (procs == null || procs.Length == 0) return "守护进程未在运行";

        try
        {
            TrayConfig cfg = _configProvider();
            string eventName = LauncherPaths.ExitSignalName.For(cfg.Paths.InstallRoot, "Daemon");

            EventWaitHandle ev;
            try
            {
                ev = EventWaitHandle.OpenExisting(eventName);
            }
            catch (WaitHandleCannotBeOpenedException)
            {
                // The process exists but never created its exit event: it is
                // either an older build or still starting up. Report, do not kill.
                DisposeAll(procs);
                return "守护进程没有响应退出请求（未创建退出事件），可能需要升级版本";
            }

            using (ev)
            {
                ev.Set();
            }
        }
        finally
        {
            DisposeAll(procs);
        }

        int waited = 0;
        while (waited < waitMs)
        {
            Process[] left = Process.GetProcessesByName(DaemonProcessName);
            int n = left == null ? 0 : left.Length;
            DisposeAll(left);
            if (n == 0) return "已结束守护进程（礼貌退出）";

            Thread.Sleep(100);
            waited += 100;
        }

        return "守护进程仍在运行（" + (waitMs / 1000).ToString() + " 秒内未响应退出请求）";
    }
    catch (Exception ex)
    {
        return "结束守护进程失败: " + ex.Message;
    }
}
```

`DaemonController.cs` 需要 `using System.Threading;`（若尚无）。

- [ ] **Step 2: 把 `StopDaemon()` 改成「先礼貌、超时才强杀」**

`StopDaemon()` 的开头改成先调 `StopDaemonGracefully(5000)`；若返回值以"已结束"或"未在运行"开头就直接返回它，否则走原有的 Kill 逻辑并在结果串里说明是强杀：

```csharp
public string StopDaemon()
{
    string polite = StopDaemonGracefully(5000);
    if (polite.StartsWith("已结束") || polite.StartsWith("守护进程未在运行"))
    {
        return polite;
    }

    // Escalation: the daemon ignored (or could not receive) the request.
    string killed = KillDaemonProcesses();
    return polite + "；已改为强制结束：" + killed;
}
```

把原 `StopDaemon` 的 Kill 主体原样提取成 `private string KillDaemonProcesses()`，行为不变（含 `p.Kill()` / `WaitForExit(3000)` / 计数与失败提示）。

- [ ] **Step 3: 改托盘菜单的四个退出项**

`ContextMenuBuilder.cs`：

| 菜单项 | 改后 |
|---|---|
| `OnExitLauncher`（退出 Launcher） | 不变（只退托盘，不动守护进程） |
| `OnExitBoth`（退出 Daemon 及 Launcher） | `_daemon.StopDaemon()` → 已经变成礼貌优先，代码不变 |
| `OnExitAll`（关闭 dsh web，Daemon 及 Launcher） | 顺序改为：**先** `StopDaemon()`，**再** `StopDshWeb()`，最后 `RaiseExit()`。理由见下 |
| `OnStopAllKeepTray`（关闭 Daemon 及 dsh web） | 顺序已经是 daemon 先；保持，但把注释里的理由更新成"礼貌退出需要时间，先发信号再关 node 才不会被打断" |

`OnExitAll` 的现有实现是先 `StopDshWeb()` 再 `StopDaemon()`。**必须倒过来**：礼貌退出最多等 5 秒，这段时间里守护进程的轮询（`CONFIG_PORT_CHECK_INTERVAL` = 2 秒）会把刚被关掉的 node 重新拉起来。先让守护进程消失，再关 node，才不会留下一个刚被拉起的 node。

```csharp
// Full stop: daemon first (politely, so it cannot relaunch node), then
// dsh web, then this tray.
private void OnExitAll(object sender, EventArgs e)
{
    CloseMenu();
    _daemon.StopDaemon();
    _daemon.StopDshWeb();
    RaiseExit();
}
```

- [ ] **Step 4: 重新编译并手工验证三种退出**

Run: `cmd /c src\launcher\build.cmd`

然后启动 dev 树的托盘与守护进程，逐个点菜单项，确认：
1. 「退出 Launcher」只让托盘消失，守护进程仍在。
2. 「退出 Daemon 及 Launcher」两者都消失，**且守护进程不是被强杀的**（`<root>\log\dsh_daemon_*.log` 末尾没有异常截断）。
3. 「关闭 dsh web，Daemon 及 Launcher」三者都消失，`dsh web` 的 node 也没了。

- [ ] **Step 5: 跑托盘单测**

Run: `dotnet test src\launcher\tests\Tray.Tests.csproj`
Expected: `Failed: 0, Passed: 32`

- [ ] **Step 6: 记录并提交**

`interfaces.md` §2 追加 C3 记录：`StopDaemonGracefully(int)` 签名与返回串前缀约定（`已结束` / `守护进程未在运行` 视为成功）、`StopDaemon()` 的新语义、`OnExitAll` 顺序调整的原因。

```bash
git add src/launcher/Tray/DaemonController.cs src/launcher/Tray/ContextMenuBuilder.cs docs/superpowers/plans/interfaces.md
git commit -m "feat(tray): ask the daemon to exit before falling back to killing it"
```

---

### Task C4: 守护进程侧接收端

**Files:**
- Modify: `src/daemon/DshLauncherDaemon.ps1`（加两个函数 + 7 处 `Start-Sleep` 替换）
- Test: `scripts/tests/DaemonPaths.Tests.ps1`（追加静态断言）

**Interfaces:**
- Consumes: `Get-ExitEventName`（但守护进程**不** dot-source `_Common.ps1`，见下）
- Produces: 脚本内 `Wait-ExitOrSleep -Seconds <int>` 与 `Stop-DaemonNow -Why <string>`

> **为什么不 dot-source `_Common.ps1`**：守护进程是 PS2EXE 编译的独立产物，现在完全自带一份路径实现（`Resolve-DaemonPaths`），刻意不依赖 `scripts\`。引入 `_Common.ps1` 会让它多一个运行期依赖，破坏"组件缺失可降级"。因此**在守护进程里内联一份同样的派生函数**，由 C1 的 parity 测试 + 本任务的静态断言共同保证三份实现一致。

- [ ] **Step 1: 在 `-PrintPaths` 短路之后、配置加载之前插入接收端**

位置：`src/daemon/DshLauncherDaemon.ps1` 里 `if ($PrintPaths) { ... exit 0 }` 之后、`# Config file loading.` 注释之前。**必须在这个位置**：`-PrintPaths` 是纯查询，不该建事件对象；而事件必须在主循环之前就绪。

```powershell
# ---- 礼貌退出 ------------------------------------------------------------
#
# 为什么需要：这个进程是 PS2EXE 编译的无控制台 exe，主循环是 while ($true)，
# 没有任何输入通道。外部只能 Kill —— 那样它来不及写完日志，调用方也无法
# 区分「正常退出」和「被杀」。
#
# 实现要点（实测）：
#   * 命名 EventWaitHandle 在 PS 5.1 与 PS2EXE 无控制台宿主里都可用。
#   * 把 Start-Sleep 换成 WaitOne：信号到达时立刻返回，不用等满一个轮询周期
#     （ACTIVE 状态的轮询间隔是 15 秒，用户会觉得「点了没反应」）。
#   * 函数里 exit 能终止整个 PS2EXE 宿主（实测退出码 0）。
#
# 事件名派生与 scripts\_Common.ps1 的 Get-ExitEventName、
# src\shared\ExitSignalName.cs 的 ExitSignalName.For 必须逐字节一致。
function Get-DaemonExitEventName {
    param([string] $InstallRoot)

    $normalized = $InstallRoot.TrimEnd('\').ToLowerInvariant()
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try {
        $digest = $sha.ComputeHash([System.Text.Encoding]::UTF8.GetBytes($normalized))
    } finally {
        $sha.Dispose()
    }
    $suffix = -join ($digest[0..7] | ForEach-Object { $_.ToString('x2') })
    return ('Local\DshLauncher.Daemon.Exit.{0}' -f $suffix)
}

$script:EXIT_EVENT = $null
try {
    $exitEventName = Get-DaemonExitEventName -InstallRoot $script:PATHS.InstallRoot
    $script:EXIT_EVENT = New-Object System.Threading.EventWaitHandle(
        $false, [System.Threading.EventResetMode]::AutoReset, $exitEventName)
    Write-Log "Exit event ready: $exitEventName"
} catch {
    # 建不出来不致命：进程照常工作，只是不能被礼貌地请退。
    $script:EXIT_EVENT = $null
    Write-Log "Exit event unavailable: $($_.Exception.Message)"
}

function Stop-DaemonNow {
    param([string] $Why)

    Write-Log "=== exiting ($Why) ==="
    if ($script:EXIT_EVENT) { try { $script:EXIT_EVENT.Close() } catch { } }
    exit 0
}

# Start-Sleep 的替代：可被退出信号打断。
# 没有事件对象时退化成普通 Start-Sleep，行为与改动前一致。
function Wait-ExitOrSleep {
    param([int] $Seconds)

    if (-not $script:EXIT_EVENT) {
        Start-Sleep -Seconds $Seconds
        return
    }
    if ($script:EXIT_EVENT.WaitOne($Seconds * 1000)) {
        Stop-DaemonNow 'graceful exit requested'
    }
}
```

> `Write-Log` 的定义在脚本更后面。把这段放在 `Write-Log` 定义**之后**、主循环**之前**会更安全 —— 实现时用「`function Write-Log` 的定义行」作为锚点，插在它之后。

- [ ] **Step 2: 替换 7 处 `Start-Sleep`**

把主循环与 `Invoke-Launch` / `Test-CanRestart` 里的每一处 `Start-Sleep -Seconds X` 换成 `Wait-ExitOrSleep -Seconds X`：

| 行（改前） | 所在函数 | 替换后 |
|---|---|---|
| 505 | `Test-CanRestart` | `Wait-ExitOrSleep -Seconds $CONFIG_PORT_CHECK_INTERVAL` |
| 512 | `Invoke-Launch` 退避 | `Wait-ExitOrSleep -Seconds $backoff` |
| 522 | `Invoke-Launch` 成功后 | `Wait-ExitOrSleep -Seconds $CONFIG_PROC_CHECK_INTERVAL` |
| 550 | 主循环 WAITING→ACTIVE | `Wait-ExitOrSleep -Seconds $CONFIG_DAEMON_PORT_ONLY_INTERVAL` |
| 558 | 主循环 宽限窗 | `Wait-ExitOrSleep -Seconds $CONFIG_PORT_CHECK_INTERVAL` |
| 564 | 主循环 硬超时后 | `if (-not $portListening) { Wait-ExitOrSleep -Seconds $CONFIG_PORT_CHECK_INTERVAL }` |
| 569 | 主循环 WAITING 轮询 | `Wait-ExitOrSleep -Seconds $CONFIG_PORT_CHECK_INTERVAL` |
| 578 | 主循环 ACTIVE 空闲 | `Wait-ExitOrSleep -Seconds $CONFIG_DAEMON_PORT_ONLY_INTERVAL` |

（表里 8 行，其中 564 是条件内的，所以是 7 处独立 `Start-Sleep` 语句。）

替换后确认脚本里**不再有裸 `Start-Sleep`**：

Run: `Select-String -Path src\daemon\DshLauncherDaemon.ps1 -Pattern 'Start-Sleep'`
Expected: 只命中 `Wait-ExitOrSleep` 函数体内部那一处。

- [ ] **Step 3: 补 BOM**

`src/daemon/DshLauncherDaemon.ps1` 含中文，`edit` 之后必须补 UTF-8 BOM：

```powershell
$p = 'src\daemon\DshLauncherDaemon.ps1'
$t = [System.IO.File]::ReadAllText($p, [System.Text.Encoding]::UTF8)
[System.IO.File]::WriteAllText($p, $t, (New-Object System.Text.UTF8Encoding($true)))
```

- [ ] **Step 4: 加静态断言**

在 `scripts/tests/DaemonPaths.Tests.ps1` 末尾追加（沿用该文件已有的 `$__dshDaemon` 路径变量）：

```powershell
# ── 礼貌退出（C4）────────────────────────────────────────────
$__dshDaemonText = [System.IO.File]::ReadAllText($__dshDaemon, [System.Text.Encoding]::UTF8)
Assert-Contains $__dshDaemonText 'function Wait-ExitOrSleep' '守护进程必须提供 Wait-ExitOrSleep'
Assert-Contains $__dshDaemonText 'function Stop-DaemonNow'    '守护进程必须提供 Stop-DaemonNow'
Assert-Contains $__dshDaemonText 'Get-DaemonExitEventName'    '守护进程必须自己派生退出事件名'
Assert-Contains $__dshDaemonText 'DshLauncher.Daemon.Exit.'   '守护进程的事件名前缀必须与托盘侧一致'

# 主循环里不许再有裸 Start-Sleep —— 否则信号要等满一个轮询周期才生效
$__dshBareSleeps = @([regex]::Matches($__dshDaemonText, '(?m)^\s*Start-Sleep\s'))
Assert-Equal 1 $__dshBareSleeps.Count '除 Wait-ExitOrSleep 内部外不得有裸 Start-Sleep'
```

> `Assert-Equal` 的签名是 `($Expected, $Actual, [string] $Message)`，没有格式化参数 —— 断言消息里不要带 `-f`。

- [ ] **Step 5: 跑测试**

Run: `powershell -NoProfile -ExecutionPolicy Bypass -File scripts\tests\Run-Tests.ps1 -Filter DaemonPaths`
Expected: 全绿，断言数比改动前多 5 条。

- [ ] **Step 6: 重新编译守护进程并手工验证**

```powershell
cmd /c src\daemon\build.cmd
# 起一个真实的 dev 守护进程
$root = (Resolve-Path 'dist\dev-install').Path
$p = Start-Process "$root\daemon\DshLauncherDaemon.exe" -PassThru -WindowStyle Hidden
Start-Sleep -Seconds 3
. .\scripts\_Common.ps1
$name = Get-ExitEventName -InstallRoot $root -Component 'Daemon'
$sw = [System.Diagnostics.Stopwatch]::StartNew()
$ev = [System.Threading.EventWaitHandle]::OpenExisting($name); $ev.Set(); $ev.Dispose()
$ok = $p.WaitForExit(15000)
"退出=$ok 耗时=$($sw.ElapsedMilliseconds) ms"
```

Expected: `退出=True`，**耗时 < 1000 ms**（远小于 15 秒的空闲轮询间隔）。日志末尾有 `=== exiting (graceful exit requested) ===`。

- [ ] **Step 7: 记录并提交**

`interfaces.md` §2 追加 C4 记录：两个函数签名、为什么守护进程内联一份派生函数、8 处替换的行号对照、实测退出耗时、`-PrintPaths` 短路必须在事件创建之前。

```bash
git add src/daemon/DshLauncherDaemon.ps1 scripts/tests/DaemonPaths.Tests.ps1 docs/superpowers/plans/interfaces.md
git commit -m "feat(daemon): exit promptly on a named-event request instead of waiting out the poll interval"
```

---

### Task C5: 卸载的进程检查按安装根过滤

**Files:**
- Modify: `scripts/Uninstall.ps1`（`Get-DshRunning`）
- Create: `scripts/tests/UninstallGraceful.Tests.ps1`

**Interfaces:**
- Consumes: 无（纯 PowerShell）
- Produces: `Get-DshRunning` 的每个元素新增 `ExePath` 字段；函数签名不变

- [ ] **Step 1: 写失败的测试**

`scripts/tests/UninstallGraceful.Tests.ps1`（**UTF-8 带 BOM**）。这一条测的是"归属过滤"，用两个假安装根各放一个改名的 `timeout.exe`：

```powershell
# scripts/tests/UninstallGraceful.Tests.ps1
# C5/C6：卸载侧的进程归属过滤与礼貌退出。
# 隔离：假安装根建在 dist\tmp\ 下（.NET 8 对 %TEMP% 写不进去），跑完删。
. (Join-Path $PSScriptRoot 'TestFramework.ps1')

$__dshRepo = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
$__dshUninstall = [System.IO.Path]::Combine($__dshRepo, 'scripts\Uninstall.ps1')
Assert-FileExists $__dshUninstall 'scripts\Uninstall.ps1 必须存在'

$__dshText = [System.IO.File]::ReadAllText($__dshUninstall, [System.Text.Encoding]::UTF8)
Assert-Contains $__dshText 'ExecutablePath' '卸载的进程检查必须看进程 exe 路径，不能只看进程名'
Assert-Contains $__dshText 'KillRunning'    '卸载必须提供 -KillRunning 开关'
Assert-Contains $__dshText 'Get-ExitEventName' '卸载必须用统一的退出事件名派生'
```

第二条（真行为）：造两棵树，各起一个改名进程，验证只有本树的被算进"正在运行"：

```powershell
$__dshBase = [System.IO.Path]::Combine($__dshRepo, 'dist\tmp\uninstall-scope')
try {
    $__dshMine   = [System.IO.Path]::Combine($__dshBase, 'mine')
    $__dshOther  = [System.IO.Path]::Combine($__dshBase, 'other')
    foreach ($__dshR in @($__dshMine, $__dshOther)) {
        New-Item -ItemType Directory -Path ([System.IO.Path]::Combine($__dshR, 'daemon')) -Force | Out-Null
        New-Item -ItemType Directory -Path ([System.IO.Path]::Combine($__dshR, 'launcher')) -Force | Out-Null
        Copy-Item -LiteralPath "$env:SystemRoot\System32\timeout.exe" `
                  -Destination ([System.IO.Path]::Combine($__dshR, 'daemon\DshLauncherDaemon.exe')) -Force
        Set-Content -LiteralPath ([System.IO.Path]::Combine($__dshR, 'launcher\DshLauncher.exe')) -Value 'x'
        Set-Content -LiteralPath ([System.IO.Path]::Combine($__dshR, 'uninstall.exe')) -Value 'x'
    }

    $__dshProcMine  = Start-Process -FilePath ([System.IO.Path]::Combine($__dshMine,  'daemon\DshLauncherDaemon.exe')) `
                        -ArgumentList '/T','99999','/NOBREAK' -PassThru -WindowStyle Hidden
    $__dshProcOther = Start-Process -FilePath ([System.IO.Path]::Combine($__dshOther, 'daemon\DshLauncherDaemon.exe')) `
                        -ArgumentList '/T','99999','/NOBREAK' -PassThru -WindowStyle Hidden
    Start-Sleep -Milliseconds 700

    # 对 mine 做 DryRun：它只应报自己那一个 PID
    $__dshOut = & powershell -NoProfile -ExecutionPolicy Bypass -File $__dshUninstall `
                    -Root $__dshMine -DryRun -Answer1 no -Answer2 no -Answer3 no 2>&1
    $__dshJoined = ($__dshOut -join "`n")

    Assert-True ($__dshJoined -match [string]$__dshProcMine.Id) `
        ('本安装根下的进程必须被报出来（PID=' + $__dshProcMine.Id + '）')
    Assert-False ($__dshJoined -match [string]$__dshProcOther.Id) `
        ('另一棵树里的同名进程不该被报出来（PID=' + $__dshProcOther.Id + '）')

    try { $__dshProcMine.Kill() } catch { }
    try { $__dshProcOther.Kill() } catch { }
}
finally {
    Get-Process -Name 'DshLauncherDaemon' -ErrorAction SilentlyContinue | ForEach-Object {
        try { $_.Kill() } catch { }
    }
    if (Test-Path -LiteralPath $__dshBase) {
        Remove-Item -LiteralPath $__dshBase -Recurse -Force -ErrorAction SilentlyContinue
    }
}
```

- [ ] **Step 2: 跑测试确认先红**

Run: `powershell -NoProfile -ExecutionPolicy Bypass -File scripts\tests\Run-Tests.ps1 -Filter UninstallGraceful`
Expected: 3 条静态断言里 `ExecutablePath` / `KillRunning` / `Get-ExitEventName` 至少两条 FAIL；行为断言里"另一棵树不该被报出来"FAIL（现在的实现按进程名，两棵树都会被报）。

- [ ] **Step 3: 改 `Get-DshRunning`**

```powershell
# 正在运行的程序会锁住文件，导致卸载留下残骸。
#
# 关键：**只认本安装根下的进程**。以前只按进程名匹配，结果是：
# 对着一棵假安装根 DryRun，它把另一棵树里的 DshLauncherDaemon 也报了出来，
# 真卸载会因此白等 60 秒，还往 Problems 里写一条假的残留。
#
# 归属判定用 Win32_Process.ExecutablePath 是否以 <安装根>\ 开头（忽略大小写）。
# 拿不到 ExecutablePath（权限不足）时按「不属于本安装」处理：宁可漏报，
# 不可误拦 —— 误拦会让一次正常卸载卡住。
function Get-DshRunning {
    param([string] $InstallRoot)

    $prefix = $InstallRoot.TrimEnd('\') + '\'
    $found = @()

    foreach ($pn in @('DshConfigHost', 'DshLauncher', 'DshLauncherDaemon')) {
        $procs = @(Get-CimInstance Win32_Process -Filter "Name='$pn.exe'" -ErrorAction SilentlyContinue)
        foreach ($p in $procs) {
            $exe = $p.ExecutablePath
            if (-not $exe) { continue }
            if ($exe.IndexOf($prefix, [System.StringComparison]::OrdinalIgnoreCase) -ne 0) { continue }

            $found += [PSCustomObject]@{
                Name    = $pn
                Pid     = $p.ProcessId
                ExePath = $exe
            }
        }
    }
    return ,$found
}
```

- [ ] **Step 4: 更新调用点**

`$running = Get-DshRunning` 改成 `$running = Get-DshRunning -InstallRoot $root`；输出里把 `Pids` 换成 `Pid`（现在是每进程一条）。等待循环里的复查同样传 `-InstallRoot $root`。

- [ ] **Step 5: 跑测试确认绿**

Run: `powershell -NoProfile -ExecutionPolicy Bypass -File scripts\tests\Run-Tests.ps1 -Filter UninstallGraceful`
Expected: 静态 3 条 + 行为 2 条，共 5 条，失败 0。

- [ ] **Step 6: 补 BOM 并提交**

```bash
git add scripts/Uninstall.ps1 scripts/tests/UninstallGraceful.Tests.ps1 docs/superpowers/plans/interfaces.md
git commit -m "fix(uninstall): only treat processes under this install root as blockers"
```

---

### Task C6: 卸载走优雅退出 + `log\` 锁住的诚实报告

**Files:**
- Modify: `scripts/_Common.ps1`（加 `Request-GracefulExit`）
- Modify: `scripts/Uninstall.ps1`（新增 `-KillRunning`；退出等待改为发信号；`log\` 报告）
- Modify: `scripts/tests/UninstallGraceful.Tests.ps1`（追加断言）

**Interfaces:**
- Consumes: `Get-ExitEventName`（C1）
- Produces: `Request-GracefulExit -InstallRoot <string> -Component <string> -WaitMs <int> -> [bool]`
  - `$true` = 该组件的进程已全部消失（或本来就没在跑）
  - `$false` = 还有进程活着

- [ ] **Step 1: 加 `Request-GracefulExit`**

`scripts/_Common.ps1`，紧跟在 `Get-ExitEventName` 之后：

```powershell
# 请求某个组件礼貌退出，并等它真的消失。
# 返回 $true 表示「已经没有该组件的进程在跑」。
#
# 只发信号，不 Kill —— 是否升级到强杀由调用方决定（卸载里由 -KillRunning 决定）。
function Request-GracefulExit {
    param(
        [Parameter(Mandatory=$true)][string] $InstallRoot,
        [Parameter(Mandatory=$true)][ValidateSet('Tray','Daemon')][string] $Component,
        [int] $WaitMs = 10000
    )

    $procName = if ($Component -eq 'Tray') { 'DshLauncher' } else { 'DshLauncherDaemon' }

    $alive = @(Get-Process -Name $procName -ErrorAction SilentlyContinue)
    if ($alive.Count -eq 0) { return $true }

    $eventName = Get-ExitEventName -InstallRoot $InstallRoot -Component $Component
    try {
        $ev = [System.Threading.EventWaitHandle]::OpenExisting($eventName)
        try { [void]$ev.Set() } finally { $ev.Dispose() }
    } catch {
        # 进程在跑但没有退出事件：旧版本，或者还在启动过程中。
        return $false
    }

    $waited = 0
    while ($waited -lt $WaitMs) {
        $left = @(Get-Process -Name $procName -ErrorAction SilentlyContinue)
        if ($left.Count -eq 0) { return $true }
        Start-Sleep -Milliseconds 100
        $waited += 100
    }
    return (@(Get-Process -Name $procName -ErrorAction SilentlyContinue).Count -eq 0)
}
```

- [ ] **Step 2: 改卸载脚本的等待逻辑**

`scripts/Uninstall.ps1` 里"请现在退出它们"那段（现在最多等 60 秒、每秒复查）改成：

1. 先 `Request-GracefulExit -InstallRoot $root -Component 'Daemon' -WaitMs 10000`
2. 再 `Request-GracefulExit -InstallRoot $root -Component 'Tray' -WaitMs 10000`
3. 有 `-KillRunning` 时，对仍然活着的进程逐个 `Stop-Process -Force`，并打印"已强制结束 PID xxx"
4. 没有 `-KillRunning` 时，打印"已请求它们退出"并复查；仍未退出则明确列出"这次卸载会留下什么"

**顺序必须是守护进程先、托盘后**：托盘存活期间不会拉起守护进程（已确认托盘无定时器），但守护进程存活会拉起 node；先让守护进程消失，后面处理 node 相关文件才不会被打断。

- [ ] **Step 3: `log\` 锁住的诚实报告**

`[2/3] 删除安装目录的内容` 那段，在 `$locked` 收集之后追加对 `log\` 的特判：

```powershell
# log\ 里可能有 dsh web 的 stdout 日志（web_*.log）。
# CONFIG_GATEWAY_LOG_ENABLED = $true 时守护进程用 -RedirectStandardOutput 起 node，
# 句柄由 node 继承；**守护进程退出后句柄仍在 node 手里**（实测：独占打开失败，
# 杀掉 node 后才成功）。而本脚本按用户要求不碰 node，所以这里只能如实报告。
if ($locked -contains 'log') {
    Write-Host ''
    Write-Host '   关于 log\：' -ForegroundColor Yellow
    Write-Host '     dsh web（node）正在运行，它持有 <安装根>\log\web_*.log 的文件句柄。' -ForegroundColor Yellow
    Write-Host '     本脚本不会结束 node 进程，所以 log\ 这次删不掉。' -ForegroundColor Yellow
    Write-Host '     要清干净：先在托盘菜单里点「关闭 dsh web」，再重新运行一次卸载。' -ForegroundColor Gray
}
```

- [ ] **Step 4: 加 `-KillRunning` 参数**

`param()` 里加：

```powershell
    # 礼貌退出超时后，是否强制结束仍活着的托盘/守护进程。
    # 默认关闭：强制结束会让它们来不及写日志，用户也可能正有未保存的操作。
    # 卸载器（uninstall.exe）不传这个参数，保持交互式询问。
    [switch]  $KillRunning,
```

- [ ] **Step 5: 追加断言**

`scripts/tests/UninstallGraceful.Tests.ps1` 末尾：

```powershell
# ── 诚实报告（C6）────────────────────────────────────────────
Assert-Contains $__dshText '关于 log\' '卸载必须单独解释 log\ 为什么删不掉'
Assert-Contains $__dshText '关闭 dsh web' '卸载必须告诉用户怎么释放 log\ 的句柄'

# 卸载不得自己结束 node —— 用户明确要求 node 一律不碰
Assert-False ($__dshText -match 'Stop-Process[^\n]*node') '卸载脚本不得结束 node 进程'
Assert-False ($__dshText -match "Get-Process[^\n]*'node'") '卸载脚本不得按名字查 node 进程'
```

> `$__dshText` 是 C5 Step 1 里已经读入的 `Uninstall.ps1` 全文，本任务复用同一个变量，不要重复读。

- [ ] **Step 6: 跑测试**

Run: `powershell -NoProfile -ExecutionPolicy Bypass -File scripts\tests\Run-Tests.ps1 -Filter UninstallGraceful`
Expected: 9 条断言，失败 0。

- [ ] **Step 7: 补 BOM 并跑全套**

```powershell
foreach ($p in 'scripts\_Common.ps1','scripts\Uninstall.ps1') {
    $t = [System.IO.File]::ReadAllText($p, [System.Text.Encoding]::UTF8)
    [System.IO.File]::WriteAllText($p, $t, (New-Object System.Text.UTF8Encoding($true)))
}
```

Run: `powershell -NoProfile -ExecutionPolicy Bypass -File scripts\tests\Run-Tests.ps1`
Expected: `失败 0 条`（总数 = 841 + C1 的 14 + C4 的 5 + C5/C6 的 9 = 869，以实际跑出来的为准，**失败必须为 0**）。

- [ ] **Step 8: 记录并提交**

```bash
git add scripts/_Common.ps1 scripts/Uninstall.ps1 scripts/tests/UninstallGraceful.Tests.ps1 docs/superpowers/plans/interfaces.md
git commit -m "feat(uninstall): request a graceful exit and explain what node keeps locked"
```

---

### Task C7: 重建产物 + 端到端验证

**Files:**
- Modify: `dist\installer\Install.exe`、`dist\release\uninstall.exe`（重建产物，不入库）
- Modify: `docs/superpowers/plans/interfaces.md` §2（C7 记录）

- [ ] **Step 1: 重建全部产物**

```powershell
cmd /c src\launcher\build.cmd
cmd /c src\daemon\build.cmd
cmd /c src\confighost\build.cmd
powershell -NoProfile -ExecutionPolicy Bypass -File build\Build-Release.ps1
```

Expected: `Build-Release.ps1` 末行报告 `Install.exe` 已生成；`-CheckIss` 通过（生成的 `.iss` 与提交的一致）。

- [ ] **Step 2: 端到端：装 → 改 → 卸（正常路径）**

在 `F:\Programs\DshLauncher` 装一次，启动托盘与守护进程，然后从开始菜单点「卸载」，确认：

1. 卸载窗口是**控制台窗口**（黑底终端），不是图形向导 —— 这是现状，本计划不改。
2. 它先打印"下列程序正在运行"，然后**不需要用户手动去退托盘**，几秒内自己继续。
3. `[2/3]` 打印 `log\` 的那段解释（因为 dsh web 在跑）。
4. 安装根最终只剩 `log\`（被 node 锁住）。
5. 在托盘菜单点「关闭 dsh web」后重新跑卸载，`log\` 也消失，安装根整个消失。

- [ ] **Step 3: 端到端：守护进程不响应时回退强杀**

手工造一个"没有退出事件"的守护进程（用旧版 exe，或直接把 `$script:EXIT_EVENT` 强制置 null 的构建），然后卸载：

Expected: 打印"守护进程没有响应退出请求（未创建退出事件）"，随后**不**强杀（默认无 `-KillRunning`），并明确列出会留下什么。带 `-KillRunning` 时改为强杀并打印"已强制结束 PID xxx"。

- [ ] **Step 4: 记录并提交**

`interfaces.md` §2 追加 C7 记录：四条构建链的命令、两次端到端的结果（含 `log\` 残留与清理后的对比）、强杀回退的表现、产物大小变化。

```bash
git add docs/superpowers/plans/interfaces.md
git commit -m "docs: record the graceful-exit end-to-end results"
```

---

## 完成后的卸载流程（现状，本计划不改窗口形态）

**是终端窗口，不是桌面窗口。** `uninstall.exe` 的 `OutputType` 是 `Exe`（CUI 子系统，PE subsystem = 3），从资源管理器双击会开一个控制台窗口（实测 `conhost.exe` 数量 +1），`Read-Host` 的问答就在这个黑底窗口里进行。

```
用户在「程序和功能」或开始菜单点「卸载」
        │
        ▼
┌──────────────────────────────────────────────────────┐
│ 控制台窗口（黑底）                                    │
│                                                      │
│ DSH Web Launcher Daemon - 卸载                       │
│   安装根目录: F:\Programs\DshLauncher                │
│   数据目录:   C:\Users\<你>\AppData\Roaming\DshLauncher│
│                                                      │
│   下列程序正在运行：                                   │
│     · DshLauncherDaemon (PID 1234)                   │
│   正在请求它们退出…                                    │
│   已全部退出，继续。                                   │
│                                                      │
│ [1/3] 清理安装数据                                    │
│   要清理这些安装数据吗？ [y/N]  ← 你输入               │
│                                                      │
│ [2/3] 删除安装目录的内容                               │
│   要删除安装目录里的内容吗？ [y/N]  ← 你输入           │
│   这一步不可撤销。请输入「确认删除安装目录」确认：      │
│   确认词 ___            ← 你输入确认词                 │
│                                                      │
│ [3/3] 清理用户数据                                    │
│   要删除整个用户数据目录吗？ [y/N]  ← 你输入（默认否）  │
│                                                      │
│ 说明：dsh web 的 node 进程与开机自启开关不受本脚本影响 │
└──────────────────────────────────────────────────────┘
```

三个默认答案全是「否」。`node.exe` 全程不出现、也不被结束。

**如果 `dsh web` 还在跑**，`[2/3]` 之后会多一段：

```
   关于 log\：
     dsh web（node）正在运行，它持有 <安装根>\log\web_*.log 的文件句柄。
     本脚本不会结束 node 进程，所以 log\ 这次删不掉。
     要清干净：先在托盘菜单里点「关闭 dsh web」，再重新运行一次卸载。
```

**如果想改成桌面图形窗口**（可选，不在本计划里）：把 `src/uninstaller/DshLauncherUninstaller.csproj` 的 `OutputType` 从 `Exe` 改成 `WinExe`，控制台窗口就不会出现 —— 但 `Uninstall.ps1` 的三段式 `Read-Host` 会立刻失效（没有控制台可读），必须同时把问答搬到一个 WinForms 窗体里。那是另一次改动，且会让 841 条 PS 断言覆盖的交互逻辑分叉成两套。**建议保持现状。**

---

## 自检

**1. spec 覆盖**

| spec 要求 | 落在哪个任务 |
|---|---|
| §7.3 卸载逐项询问、默认全否 | C6（保持） |
| 用户新增：托盘/守护进程的礼貌退出通道 | C1（事件名）+ C2（托盘接收）+ C4（守护进程接收） |
| 用户新增：托盘菜单的退出项走礼貌退出 | C3 |
| 用户新增：node 一律不碰 | C6 Step 5 的负向断言 + Global Constraints |
| 用户新增：卸载只影响本安装根 | C5 |
| 用户新增：卸载窗口形态 | 本计划**不改**，在"完成后的卸载流程"里说明 |

**2. 步骤扫描**：每个步骤都是单一动作（写一个文件 / 改一处 / 跑一条命令 / 提交）。没有"处理边界情况"这类空话。

**3. 类型一致性**：`Get-ExitEventName`（PS）、`ExitSignalName.For`（C#）、`Get-DaemonExitEventName`（守护进程内联）三份实现都在 C1 的 parity 测试 + C4 的静态断言里被钉住；`Request-GracefulExit` 只在 C6 定义、C6 使用；`StopDaemonGracefully(int)` 在 C3 定义并在 C3 使用。

**4. Review Focus**：五条都在任务里有对应测试或手工验证步骤（C2 Step 5、C3 Step 4、C5 Step 1、C6 Step 3/Step 5、C7 Step 2）。

**5. 比例**：计划约 700 行，对应约 400 行代码改动 + 约 200 行测试。没有把实现代码整段抄进来 —— C3 的 `StopDaemonGracefully` 与 C4 的 `Wait-ExitOrSleep` 因为是新算法且细节（超时轮询、`OpenExisting` 的异常类型）不定，才给了完整实现。
