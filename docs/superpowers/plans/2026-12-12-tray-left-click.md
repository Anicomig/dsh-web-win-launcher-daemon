# 托盘左键点击打开网页实施计划（L1–L4）

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 给托盘图标补上左键点击：**单击左键立即打开网页 / 网页应用**，效果与右键菜单第一项「打开网页 (端口)」/「打开网页应用 (端口)」**完全一致**，并**跟随实际设置**（`DshLauncher.json` 的 `openMode` / `edgeAppId`）决定开浏览器还是开 Edge 网页应用。双击不再弹菜单（菜单只由右键唤出），且双击也只开一次网页。

**Architecture:** 新增一个**不依赖 WinForms** 的纯逻辑类 `TrayClickArbiter`，用**时间去抖**识别「双击的第二次点击」：两次左键点击间隔小于系统的双击间隔（`SystemInformation.DoubleClickTime`，默认 500ms）时，第二次不重复开网页。这样不依赖 `DoubleClick` 事件的到达顺序（它在第二次 `MouseUp` 之前还是之后，各平台并不一致），也不依赖「双击到底报了几次 `MouseUp`」——两种情况下的结果都是「开一次网页」。真正的「打开网页」动作**只有一份实现**：菜单第一项与左键点击都调用 `ContextMenuBuilder` 的同一个方法 → `DaemonController.OpenWeb()`（按 `openMode` 二选一）。

**Tech Stack:** C# 5 / .NET Framework 4.0（托盘，`csc.exe` 编译）、xUnit（`src\launcher\tests`，net8.0-windows，**无 WinForms 引用**）、PowerShell 5.1（构建与版本脚本）、Inno Setup 6.7.4（安装包）。

**Spec:** 用户需求（2026-12-12）：「当前托盘没有左键点击事件。新增左键点击托盘事件：与托盘右键父菜单第一项效果（打开 3080 网页/网页应用）相同，跟随实际设置打开网页/网页应用。版本号 +0.0.1」＋ 用户选定的交互：**左键立即开网页，取消双击弹菜单**（菜单仍由右键唤出）。

**配套记录:** `docs\superpowers\plans\interfaces.md` —— 本计划每个任务完成后在 **§7** 追加自己的记录（L1–L4 编号），并更新 §1.0 的基线数字。

---

## Global Constraints

以下每一条都来自仓库既有约定（`AGENTS.md` + `interfaces.md` §0），**所有任务隐含包含本节**。

- **托盘语言级别 = C# 5 / .NET Framework 4.0**：`src\launcher\build.cmd` 用
  `C:\Windows\Microsoft.NET\Framework64\v4.0.30319\csc.exe` 编译。**不许**字符串插值、
  `?.`、表达式体成员、`nameof`、元组、只读自动属性。
- **测试工程没有 WinForms**：`src\launcher\tests\Tray.Tests.csproj` 是 `net8.0-windows` +
  `UseWindowsForms=false`，且只 `<Compile Include>` 纯逻辑文件。
  **新增的仲裁器不得引用 `System.Windows.Forms`**——双击间隔由托盘在构造时注入
  （`SystemInformation.DoubleClickTime`），仲裁器自己只认「毫秒数」。
- **时钟必须可注入**：仲裁器判定「这次点击是不是双击的第二次」靠时间，
  所以它**不能**直接用 `Environment.TickCount`——测试里那样就没法确定性地断言。
  仲裁器接受一个 `Func<int>` 时钟（传 null 用默认实现）与一个阈值毫秒数。
- **唯一实现原则**：左键与菜单第一项必须调用**同一个**方法。两处各写一遍「打开网页」，
  迟早分叉（左键开浏览器、菜单开网页应用）。
- **跟随实际设置**：`TrayConfig.Load()` 每次重新读盘，所以 `openMode` 改完**下一次左键即生效**，
  不需要重启托盘。左键路径**不得**缓存配置。
- **左键不负责启动 dsh web**：与菜单第一项一致——第一项只负责「打开」，不负责「启动」。
  `node.exe` 一律不结束、不按名字查（AGENTS.md 硬规则）。
- **测试基线不许回退**：`scripts\tests\Run-Tests.ps1` = **884 / 0**；
  `dotnet test src\launcher\tests\Tray.Tests.csproj` = **32 / 0**（本计划会涨到 **37 / 0**）；
  `dotnet test src\confighost\tests\ConfigHost.Tests.csproj` = 48 / 0；
  `node --test src\tools\test-page-logic.mjs` = 16 / 0。
- **`.ps1` 编码**：含中文的 `.ps1` 一律 UTF-8 带 BOM（`edit` 工具会抹掉 BOM，改完必须补，
  并用 `powershell -NoProfile -Command ". '<file>'"` 复验能点载）。`.cmd` 一律纯 ASCII。
- **版本号唯一真相**：`build\version.json`，只经 `build\Bump-Version.ps1` 改。
  版本是**构建时封进 PE 资源**的——改 JSON 不重编译，exe 版本不会变。
- **`build\installer\DshLauncher.iss` 是生成物但必须提交**：改完版本要 `-EmitIssOnly` 重新生成并提交，
  再用 `-CheckIss` 验证逐字节一致。
- **改了二进制源码 ≠ 生效**：验收一律以**重新编译后的产物**为准。
- **不申请管理员权限**：全链路 per-user，不写 HKLM、不 `runas`。

---

## Review Focus

这六条是需求里**没说、但一定会被人踩**的输入。每个都有对应的测试（见任务的 Review Focus 归属）。

1. **用户双击图标**：按用户选定的交互，应当**只开一次网页**，并且**不弹菜单**（菜单只由右键唤出）。
   → 归属 L1（`DoubleClick_OpensWebExactlyOnce`）。
2. **用户在双击间隔内快速连点两次**（不是想双击）：也只开一次网页，不能开两次。
   → 归属 L1（`SecondClickInsideThreshold_DoesNotOpenAgain`）。
3. **用户慢速点两次**（间隔 > 双击间隔）：应当开**两次**网页——去抖不能把正常操作也吃掉。
   → 归属 L1（`SecondClickAfterThreshold_OpensWebAgain`）。
4. **左键点击时 dsh web 没在跑**：必须与右键菜单第一项**完全一致**——照样打开浏览器
   （页面可能连不上），不能左键就「智能地」去启动 dsh web。→ 归属 L2（共用同一实现，天然一致）。
5. **配置读取失败**（`DshLauncher.json` 坏掉 / 找不到）：左键必须有**可见反馈**（MessageBox），
   不能静默无反应——静默的左键最容易被用户当成「功能坏了」。→ 归属 L2（复用菜单项的 `Report()`）。
6. **用户在配置窗口把「打开方式」从「浏览器」改成「Edge 网页应用」**：下一次左键就该开网页应用，
   **不需要重启托盘**。→ 归属 L2（左键路径每次 `TrayConfig.Load()`）。

---

## File Structure

**新建**

| 文件 | 职责 |
|---|---|
| `src/launcher/Tray/TrayClickArbiter.cs` | 纯逻辑：托盘左键点击的**时间去抖**判定（双击的第二次点击不再重复开网页）。**不引用 WinForms**，时钟可注入。 |
| `src/launcher/tests/TrayClickArbiterTests.cs` | xUnit：仲裁器的 5 条行为断言（把托盘测试从 32 条抬到 37 条）。 |

**修改**

| 文件 | 改动 |
|---|---|
| `src/launcher/Tray/NotifyIconHost.cs` | 左键 `MouseUp` → 仲裁器 → 打开网页；**删掉** `DoubleClick` 订阅与 `OnTrayDoubleClick`（双击不再弹菜单）。 |
| `src/launcher/Tray/ContextMenuBuilder.cs` | 抽出 `DoOpenWeb()`（私有，唯一实现）与 `OpenWebFromTray()`（公开，左键入口）。 |
| `src/launcher/build.cmd` | 编译列表加 `Tray\TrayClickArbiter.cs`。 |
| `src/launcher/tests/Tray.Tests.csproj` | `<Compile Include="..\Tray\TrayClickArbiter.cs" Link="TrayClickArbiter.cs" />`。 |
| `build/version.json` | `0.4.0` → `0.4.1`（由 `Bump-Version.ps1` 改，**不要手改**）。 |
| `build/installer/DshLauncher.iss` | 生成物：`Build-Release.ps1 -EmitIssOnly` 重新生成并提交。 |
| `AGENTS.md` / `README.md`（根） | 「当前版本」行由 `Bump-Version.ps1` 自动更新。 |
| `src/launcher/README.md` | 补左键行为、双击语义变化、文件职责表、新测试文件、测试条数。 |
| `README.md`（根） | 「打开方式」一节补一句左键。 |
| `docs/superpowers/plans/interfaces.md` | 新增 **§7**（L1–L4 记录）；更新 §1.0 基线表。 |

> **为什么不把仲裁器塞进 `ContextMenuBuilder`**：那个文件是 WinForms 的（`ContextMenuStrip`），
> 测试工程编不了它；仲裁器要能被 xUnit 直接测，就必须是纯逻辑、无 WinForms 依赖的独立文件。

---

### Task L1: 点击去抖仲裁器（纯逻辑 + xUnit）

**Files:**
- Create: `src/launcher/Tray/TrayClickArbiter.cs`
- Create: `src/launcher/tests/TrayClickArbiterTests.cs`
- Modify: `src/launcher/tests/Tray.Tests.csproj`（加一行 `<Compile Include>`）

**Interfaces:**
- Consumes: 无
- Produces:
  - `DshLauncher.Tray.TrayClickAction`（enum，C# 5）：`None = 0` / `OpenWeb = 1`
  - `DshLauncher.Tray.TrayClickArbiter`（`internal sealed class`）：
    - `TrayClickArbiter()` —— 用默认时钟与默认阈值 500ms
    - `TrayClickArbiter(int thresholdMs)` —— 默认时钟 + 指定阈值（托盘用这个）
    - `TrayClickArbiter(Func<int> clock, int thresholdMs)` —— 测试用：注入时钟与阈值
    - `TrayClickAction OnLeftMouseUp()`
  - 语义：**第一次**左键抬起 → `OpenWeb`（**立即**，不等任何定时器）；
    距上一次 `OpenWeb` 不足 `thresholdMs` 的再次抬起 → `None`（不重复打开）。

- [ ] **Step 1: 写桩实现 + 失败的测试 + 把新文件挂进测试工程**

先建 `src/launcher/Tray/TrayClickArbiter.cs`，**此时只放一个恒返回 `None` 的桩**
（为了让红灯是「断言失败」而不是「文件不存在导致 MSBuild 报错」）：

```csharp
// src/launcher/Tray/TrayClickArbiter.cs
using System;

namespace DshLauncher.Tray
{
    internal enum TrayClickAction
    {
        None = 0,
        OpenWeb = 1
    }

    internal sealed class TrayClickArbiter
    {
        internal TrayClickArbiter() { }

        internal TrayClickArbiter(int thresholdMs) { }

        internal TrayClickArbiter(Func<int> clock, int thresholdMs) { }

        internal TrayClickAction OnLeftMouseUp() { return TrayClickAction.None; }
    }
}
```

再建 `src/launcher/tests/TrayClickArbiterTests.cs`（**5 个 `[Fact]`，方法名 ASCII，注释中文**）：

```csharp
// TrayClickArbiterTests.cs
// 托盘左键点击的去抖判定。纯逻辑，不碰 WinForms。
//
// 这里钉住的是用户选定的交互：**左键单击立即开网页；双击只开一次，
// 并且双击不再弹菜单**（菜单只由右键唤出）。
// 去抖靠「距上一次打开过了多久」，所以时钟必须可注入，断言才是确定性的。
using System;
using Xunit;
using DshLauncher.Tray;

namespace Tray.Tests
{
    public class TrayClickArbiterTests
    {
        /// <summary>可推进的假时钟。起始值不是 0，避免和「从未打开过」的哨兵值混淆。</summary>
        private sealed class FakeClock
        {
            private int _now = 100000;

            internal int Now { get { return _now; } }

            internal void Advance(int ms)
            {
                _now = _now + ms;
            }
        }

        private const int Threshold = 500;

        [Fact]
        public void FirstLeftClick_OpensWebImmediately()
        {
            var clock = new FakeClock();
            var a = new TrayClickArbiter(() => clock.Now, Threshold);

            Assert.Equal(TrayClickAction.OpenWeb, a.OnLeftMouseUp());
        }

        [Fact]
        public void DoubleClick_OpensWebExactlyOnce()
        {
            var clock = new FakeClock();
            var a = new TrayClickArbiter(() => clock.Now, Threshold);

            Assert.Equal(TrayClickAction.OpenWeb, a.OnLeftMouseUp());
            // 双击的第二次点击（几乎同一时刻）：不再开一次
            Assert.Equal(TrayClickAction.None, a.OnLeftMouseUp());
        }

        [Fact]
        public void SecondClickInsideThreshold_DoesNotOpenAgain()
        {
            var clock = new FakeClock();
            var a = new TrayClickArbiter(() => clock.Now, Threshold);

            Assert.Equal(TrayClickAction.OpenWeb, a.OnLeftMouseUp());
            clock.Advance(Threshold - 1);
            Assert.Equal(TrayClickAction.None, a.OnLeftMouseUp());
        }

        [Fact]
        public void SecondClickAfterThreshold_OpensWebAgain()
        {
            var clock = new FakeClock();
            var a = new TrayClickArbiter(() => clock.Now, Threshold);

            Assert.Equal(TrayClickAction.OpenWeb, a.OnLeftMouseUp());
            clock.Advance(Threshold);
            Assert.Equal(TrayClickAction.OpenWeb, a.OnLeftMouseUp());
        }

        [Fact]
        public void DebounceWindowSlidesFromTheLastOpen()
        {
            var clock = new FakeClock();
            var a = new TrayClickArbiter(() => clock.Now, Threshold);

            Assert.Equal(TrayClickAction.OpenWeb, a.OnLeftMouseUp());
            clock.Advance(Threshold - 1);
            Assert.Equal(TrayClickAction.None, a.OnLeftMouseUp());   // 被去抖吃掉
            clock.Advance(1);
            Assert.Equal(TrayClickAction.OpenWeb, a.OnLeftMouseUp()); // 窗口从「上一次打开」起算
        }
    }
}
```

在 `src\launcher\tests\Tray.Tests.csproj` 的 `<ItemGroup>` 里加一行（紧跟 `ShortcutSelfHeal.cs` 那行）：

```xml
    <Compile Include="..\Tray\TrayClickArbiter.cs" Link="TrayClickArbiter.cs" />
```

- [ ] **Step 2: 跑测试，确认红灯是「断言失败」而不是「编译不过」**

Run: `dotnet test src\launcher\tests\Tray.Tests.csproj --nologo -v q`
Expected: **失败 5 / 通过 32**（5 个新 `[Fact]` 全红，红在断言上，例如
`FirstLeftClick_OpensWebImmediately` 期望 `OpenWeb` 实得 `None`）。

> 若这里报的是「找不到文件 / 找不到类型」，说明 Step 1 的桩或 `<Compile Include>` 没写对，
> **先把红灯修成断言失败再往下走**（interfaces.md §0.5：编译错误会让红阶段变成假信号）。

- [ ] **Step 3: 实现仲裁器**

把 `src\launcher\Tray\TrayClickArbiter.cs` 整个替换成：

```csharp
// Tray\TrayClickArbiter.cs - 托盘左键点击的去抖判定。纯逻辑，不引用 WinForms
// （测试工程 src\launcher\tests 没有 WinForms 引用，只有纯逻辑文件才会被编进去）。
//
// 需求（用户选定）：**左键单击立即打开网页；双击只开一次，且双击不再弹菜单**
// （菜单只由右键唤出）。
//
// 做法：用「距上一次打开网页过了多久」识别双击的第二次点击——两次点击间隔
// 小于系统的双击间隔（DoubleClickTime，默认 500ms）就算一次双击，只开一次。
//
// 为什么不去听 DoubleClick 事件：那个事件的到达顺序在不同平台/版本上并不一致
// （可能在第二次 MouseUp 之前，也可能在之后），而且「一次双击到底报了几次
// MouseUp」也不该靠猜。按时间去抖对两种情况都成立：开一次网页，不弹菜单。
//
// 时钟可注入（Func<int>），所以测试是确定性的，不用真的等 500ms。
using System;

namespace DshLauncher.Tray
{
    internal enum TrayClickAction
    {
        None = 0,
        OpenWeb = 1
    }

    internal sealed class TrayClickArbiter
    {
        /// <summary>默认阈值：与 Windows 默认双击间隔一致。</summary>
        internal const int DefaultThresholdMs = 500;

        private readonly Func<int> _clock;
        private readonly int _thresholdMs;

        private bool _hasOpened;
        private int _lastOpenTick;

        internal TrayClickArbiter()
            : this(null, DefaultThresholdMs)
        {
        }

        /// <param name="thresholdMs">去抖窗口（毫秒）。</param>
        internal TrayClickArbiter(int thresholdMs)
            : this(null, thresholdMs)
        {
        }

        /// <param name="clock">毫秒时钟；传 null 用 <see cref="Environment.TickCount"/>。</param>
        /// <param name="thresholdMs">去抖窗口；小于 0 按 0 处理。</param>
        internal TrayClickArbiter(Func<int> clock, int thresholdMs)
        {
            _clock = clock ?? DefaultClock;
            _thresholdMs = thresholdMs < 0 ? 0 : thresholdMs;
        }

        private static int DefaultClock()
        {
            return Environment.TickCount;
        }

        /// <summary>
        /// 左键抬起。第一次立即返回 OpenWeb；落在去抖窗口内的再次抬起返回 None。
        /// </summary>
        internal TrayClickAction OnLeftMouseUp()
        {
            int now = _clock();

            if (_hasOpened)
            {
                // 不做溢出检查：TickCount 约 24.9 天回绕一次，而这里的差值
                // 永远是「小整数」，无符号差值在回绕点依然正确。
                int elapsed = now - _lastOpenTick;
                if (elapsed >= 0 && elapsed < _thresholdMs)
                {
                    return TrayClickAction.None;
                }
            }

            _hasOpened = true;
            _lastOpenTick = now;
            return TrayClickAction.OpenWeb;
        }
    }
}
```

- [ ] **Step 4: 跑测试，确认绿灯**

Run: `dotnet test src\launcher\tests\Tray.Tests.csproj --nologo -v q`
Expected: **通过 37 / 失败 0**（32 原有 + 5 新增）。

- [ ] **Step 5: 回归另外三套**

Run:
```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File scripts\tests\Run-Tests.ps1
dotnet test src\confighost\tests\ConfigHost.Tests.csproj --nologo -v q
node --test src\tools\test-page-logic.mjs
```
Expected: PS **884 / 0**、ConfigHost **48 / 0**、node **16 / 0**。

> 本任务只加了纯逻辑文件与测试，PS / ConfigHost / node 三套**不应该有任何数字变化**。
> 变了就是回归，先查清楚再往下走。

- [ ] **Step 6: 提交**

```bash
git add src/launcher/Tray/TrayClickArbiter.cs src/launcher/tests/TrayClickArbiterTests.cs src/launcher/tests/Tray.Tests.csproj
git commit -m "feat(tray): add a pure-logic debounce arbiter for tray left clicks"
```

---

### Task L2: 托盘接线（左键 → 打开网页；双击不再弹菜单）

**Files:**
- Modify: `src\launcher\Tray\ContextMenuBuilder.cs`（`OnOpenWeb` 附近，约 681 行）
- Modify: `src\launcher\Tray\NotifyIconHost.cs`（字段区 / `Initialize()` / `OnTrayMouseUp` / 删 `OnTrayDoubleClick`）
- Modify: `src\launcher\build.cmd`（编译文件清单，约 83–99 行）

**Interfaces:**
- Consumes: `TrayClickArbiter` / `TrayClickAction`（L1 产出）
- Produces: `DshLauncher.Tray.ContextMenuBuilder.OpenWebFromTray()` — `public void`，无参无返回；
  效果与菜单第一项完全一致（成功走气泡提示，失败走 MessageBox）。

- [ ] **Step 1: 在 `ContextMenuBuilder` 里抽出「打开网页」的唯一实现**

把现有的 `OnOpenWeb` 改成下面这样（**其余菜单逻辑一行不动**）：

```csharp
        // The parent entry now owns a hover submenu. A real click on it fires both
        // this handler AND opens the submenu, so the menu is closed here first:
        // that keeps "click = open the web UI" intact instead of leaving a
        // submenu hanging over the window the user just opened.
        private void OnOpenWeb(object sender, EventArgs e)
        {
            DoOpenWeb();
        }

        /// <summary>
        /// 「打开网页 / 打开网页应用」的**唯一实现**。
        ///
        /// 菜单第一项与托盘左键点击都走这里。两处各写一遍的话，「跟随实际设置」
        /// 迟早分叉：左键开浏览器、菜单开网页应用，用户点哪边看到的东西不一样。
        /// </summary>
        private void DoOpenWeb()
        {
            CloseMenu();
            Report(_daemon.OpenWeb());
        }

        /// <summary>
        /// 托盘左键点击的入口。效果与右键菜单第一项完全相同：
        /// 跟随 DshLauncher.json 的 openMode —— browser 走默认浏览器，
        /// app 走 Edge 网页应用。
        /// </summary>
        public void OpenWebFromTray()
        {
            DoOpenWeb();
        }
```

> `DaemonController.OpenWeb()` 每次都重新 `_configProvider()`（= `TrayConfig.Load()`），
> 所以左键**每次点击**都读最新的 `openMode` / `edgeAppId` —— Review Focus #6 天然满足。

- [ ] **Step 2: 在 `NotifyIconHost` 里接线**

改 `src\launcher\Tray\NotifyIconHost.cs`：

a) 字段区加一行（在 `_initialized` 之后）：

```csharp
        // 左键点击的去抖判定。双击间隔由系统决定（默认 500ms）：两次点击间隔
        // 小于它就算一次双击，只打开一次网页。
        private readonly TrayClickArbiter _arbiter =
            new TrayClickArbiter(SystemInformation.DoubleClickTime);
```

b) `Initialize()` 里**删掉**这一行：

```csharp
            _notifyIcon.DoubleClick += new EventHandler(OnTrayDoubleClick);
```

   （双击不再弹菜单：菜单只由右键唤出。左键单击立即开网页，双击的第二次点击
   由 `TrayClickArbiter` 去抖，不会开第二次。）

c) `OnTrayMouseUp` 改成：

```csharp
        private void OnTrayMouseUp(object sender, MouseEventArgs e)
        {
            if (e.Button == MouseButtons.Left)
            {
                // 左键：立即打开网页（与右键菜单第一项同一实现）。
                // 双击的第二次点击会被 TrayClickArbiter 去抖掉，不会开第二次。
                ApplyClickAction(_arbiter.OnLeftMouseUp());
                return;
            }

            if (e.Button != MouseButtons.Right)
            {
                return;
            }

            if (_menu != null)
            {
                _menu.ShowAtCursor();
            }
        }
```

d) **删掉** `OnTrayDoubleClick` 方法（原注释是「Double-click is reserved for a future
   "open GUI" action; for now it opens the same menu」——现在双击不再弹菜单）。

e) 新增一个私有方法（放在 `OnTrayMouseUp` 之后）：

```csharp
        private void ApplyClickAction(TrayClickAction action)
        {
            if (action == TrayClickAction.OpenWeb)
            {
                if (_menu != null) _menu.OpenWebFromTray();
            }
        }
```

> 注意：`SystemInformation` 来自 `System.Windows.Forms`，该文件顶部已经有
> `using System.Windows.Forms;`，不需要加 using。

- [ ] **Step 3: 把新文件加进托盘的编译清单**

`src\launcher\build.cmd` 的 csc 文件列表里，在 `"%PROJDIR%\Tray\TrayConfig.cs" ^` 后面加一行：

```cmd
  "%PROJDIR%\Tray\TrayClickArbiter.cs" ^
```

> 漏了这一步的症状很隐蔽：托盘 exe 编译**成功**，但运行起来左键没反应
> （`TrayClickArbiter` 类型不存在，编译器却没报错——因为 build.cmd 只列了文件，
> 没列的 .cs 根本不参与编译）。所以 Step 4 必须**用新产物**验证，不能只看编译退出码。

- [ ] **Step 4: 编译 + 跑测试**

Run:
```cmd
cmd /c src\launcher\build.cmd
```
Expected: 退出码 0，`dist\dev-install\launcher\DshLauncher.exe` 存在且时间戳是刚才。

Run: `dotnet test src\launcher\tests\Tray.Tests.csproj --nologo -v q`
Expected: **通过 37 / 失败 0**。

- [ ] **Step 5: 手工验收（必须真点，不能只看代码）**

前置：托盘是**单实例**（互斥量 `Local\DshLauncher.SingleInstance`）。若已有旧实例在跑，
新进程会立刻退出——先从旧实例的菜单里「退出 Launcher」。

1. `dist\dev-install\launcher\DshLauncher.exe` 双击启动 → 通知区出现图标。
2. **左键单击图标** → 默认浏览器打开 `http://127.0.0.1:3080/`，托盘弹气泡「已打开 http://127.0.0.1:3080/」。
3. **左键双击图标** → **只开一个**浏览器窗口（不是两个），且**不弹菜单**（Review Focus #1）。
4. **右键图标** → 菜单照旧，第一项是「打开网页 (3080)」。
5. 把 `dist\dev-install\data\DshLauncher.json` 改成：

   ```json
   {
     "daemonExe": "daemon\\DshLauncherDaemon.exe",
     "webPort": 3080,
     "openMode": "app",
     "edgeAppId": "abcdefghijklmnopabcdefghijklmnop"
   }
   ```

   （`edgeAppId` 必须是 32 个 `a`–`p` 字符，否则被当作空。）
   **左键单击** → 走网页应用分支：气泡是「已打开网页应用 abcdefgh...」或
   「未找到 msedge.exe，已用默认浏览器打开 http://127.0.0.1:3080/」。
   **两者都证明走的是 app 分支**；且**不需要重启托盘**（Review Focus #6）。
   验完把 JSON 改回 `"openMode": "browser"`、`"edgeAppId": ""`。
6. 右键菜单 → 「退出 Launcher」→ 托盘退出（确认没有残留进程）。

> 浏览器是否真的打开，取决于本机默认浏览器；只要**新窗口/新标签出现了**即可。
> 若 3080 上没有 dsh web，浏览器会显示连接失败——这是预期的，与菜单第一项行为一致。

- [ ] **Step 6: 提交**

```bash
git add src/launcher/Tray/NotifyIconHost.cs src/launcher/Tray/ContextMenuBuilder.cs src/launcher/build.cmd
git commit -m "feat(tray): open the web UI on a left click, menu stays right-click only"
```

---

### Task L3: 版本号 0.4.1 + 全链重建 + 安装包

**Files:**
- Modify: `build/version.json`（由脚本改）
- Modify: `build/installer/DshLauncher.iss`（生成物）
- Modify: `AGENTS.md`、`README.md`（根）的「当前版本」行（由脚本改）

**Interfaces:**
- Consumes: L2 的源码改动（**必须先有功能，再改版本**——版本是发版号，不是开发号）
- Produces: 版本 `0.4.1` 的三个 exe + 安装包，`.iss` 与生成器逐字节一致

- [ ] **Step 1: 改版本号并跑完四条构建链**

Run:
```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File build\Bump-Version.ps1 -Version 0.4.1 -Build
```
Expected:
- 打印「版本号: 0.4.0 -> 0.4.1」，并更新 `AGENTS.md` / `README.md` 的「当前版本」行
- 四条构建链（托盘 / 守护进程 / 配置窗口 / 发行树+安装包）逐条 `OK`
- 最后回读四个产物的 FileVersion：托盘 `0.4.1.0`、守护 `0.4.1`、配置窗口 `0.4.1.0`、安装包 `0.4.1`（带尾部空格，脚本已 Trim）
- 退出码 0

- [ ] **Step 2: 重新生成并校验 `.iss`**

Run:
```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File build\Build-Release.ps1 -EmitIssOnly
powershell -NoProfile -ExecutionPolicy Bypass -File build\Build-Release.ps1 -CheckIss
```
Expected: `已生成: …\build\installer\DshLauncher.iss`，然后 `ISS OK`，两个命令退出码都是 0。

Run: `Select-String -Path build\installer\DshLauncher.iss -Pattern 'AppVersion'`
Expected: 第 12 行是 `#define AppVersion "0.4.1"`。

> Step 1 的发行构建其实已经重新生成过 `.iss`；Step 2 是**幂等复验**，确保提交的那份与生成器一致。
> `.iss` 是生成物但**必须提交**（AGENTS.md 硬规则）。

- [ ] **Step 3: 四套测试全绿**

Run:
```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File scripts\tests\Run-Tests.ps1
dotnet test src\launcher\tests\Tray.Tests.csproj --nologo -v q
dotnet test src\confighost\tests\ConfigHost.Tests.csproj --nologo -v q
node --test src\tools\test-page-logic.mjs
```
Expected: PS **884 / 0**、托盘 **37 / 0**、ConfigHost **48 / 0**、node **16 / 0**。

> `BuildRelease.Tests.ps1` / `InnoScript.Tests.ps1` 从 `version.json` 读期望值，
> 所以版本变了它们**不会**红——但它们会验证 `.iss` 与版本一致，这一层不能省。

- [ ] **Step 4: 用新产物再验一次左键**

重新跑 Task L2 Step 5 的第 1、2、3 步（`dist\dev-install\launcher\DshLauncher.exe` 已是 0.4.1），
确认左键仍然打开网页、双击只开一次且不弹菜单。

- [ ] **Step 5: 提交**

```bash
git add build/version.json build/installer/DshLauncher.iss AGENTS.md README.md
git commit -m "chore(release): version 0.4.1"
```

---

### Task L4: 文档与主表记录

**Files:**
- Modify: `src/launcher\README.md`
- Modify: `README.md`（根，「打开方式」一节）
- Modify: `docs\superpowers\plans\interfaces.md`（新增 §7；更新 §1.0 基线表）

**Interfaces:**
- Consumes: L1–L3 的实际产出（签名、实测值、踩到的坑）
- Produces: 文档与主表记录

- [ ] **Step 1: 更新 `src\launcher\README.md`**

三处：

1. 「功能（已实现）」一节加一段左键说明（放在菜单表格之前）：

   ```markdown
   **左键单击图标 = 打开网页 / 网页应用**，与右键菜单第一项完全一样，
   跟随 `openMode` 设置（默认浏览器 / Edge 网页应用）。**单击立即生效**。
   双击不会开第二次网页，也**不再弹菜单**——菜单只由右键唤出。
   ```

2. 「文件职责」表新增两行：

   | 文件 | 负责 | 不负责 |
   |---|---|---|
   | `Tray\TrayClickArbiter.cs` | 托盘左键点击的**时间去抖**判定（双击的第二次点击不重复开网页）。纯逻辑、时钟可注入 | 真正的动作、UI |
   | `tests\TrayClickArbiterTests.cs` | xUnit：仲裁器的 5 条行为断言 | — |

   并把 `tests\Tray.Tests.csproj` 那行的说明改成
   「xUnit：16 路径 + 8 TrayConfig + 5 ShortcutSelfHeal + 3 组件存在性 + 5 点击去抖 = **37 条**」。

3. 「已验证」小节补一条实测记录（把 Task L2 Step 5 的实际结果写进去，别抄计划）。

- [ ] **Step 2: 更新根 `README.md`**

在「## 打开方式：网页 / Edge 网页应用」一节的表格后面加一段：

```markdown
托盘图标**左键单击**就是这个动作（与右键菜单第一项完全一样）：
`browser` 开默认浏览器，`app` 开 Edge 网页应用。单击立即生效，
切换打开方式后下一次左键即生效，不需要重启托盘。
```

- [ ] **Step 3: 更新 `docs\superpowers\plans\interfaces.md`**

a) §1.0 基线表里托盘那一行改成 **37**（32 + 5 点击去抖），并在其下加一行说明本次新增的 5 条。

b) 文件末尾新增 **§7**：

```markdown
## §7 托盘左键点击（L1–L4，2026-12-12）

（按 §2 的模板写 L1–L4 四条记录：状态 / 提交 / 与主表一致的部分 /
不一致的部分 / 主表未覆盖但下游可能知道的 / 验证证据）

**签名**（下游只信这一份）：
- `DshLauncher.Tray.TrayClickAction`：`None` / `OpenWeb`
- `DshLauncher.Tray.TrayClickArbiter`：`TrayClickArbiter()` /
  `TrayClickArbiter(int thresholdMs)` /
  `TrayClickArbiter(Func<int> clock, int thresholdMs)` / `OnLeftMouseUp()`
- `DshLauncher.Tray.ContextMenuBuilder.OpenWebFromTray()`：左键入口，
  与菜单第一项共用 `DoOpenWeb()` 这**唯一实现**

**交互语义（用户选定）**：左键单击立即开网页；双击只开一次且**不再弹菜单**，
菜单只由右键唤出。

**基线**：托盘 32 → 37；其余三套不变（PS 884 / ConfigHost 48 / node 16）。
```

- [ ] **Step 4: 提交**

```bash
git add src/launcher/README.md README.md docs/superpowers/plans/interfaces.md
git commit -m "docs: record the tray left-click behaviour"
```

---

## 完结判据

- [ ] 托盘 xUnit **37 / 0**；PS **884 / 0**；ConfigHost **48 / 0**；node **16 / 0**
- [ ] `build\version.json` = `0.4.1`；三个 exe 与 `Install.exe` 的 FileVersion 全部对上
- [ ] `build\installer\DshLauncher.iss` 的 `AppVersion` = `0.4.1`，且 `-CheckIss` 通过
- [ ] 手工验收：左键单击开网页（browser / app 两种）、左键双击只开一次且不弹菜单、右键菜单照旧
- [ ] `src\launcher\README.md`、根 `README.md`、`interfaces.md` §7 都已更新
- [ ] 工作区无残留托盘进程（`Get-Process DshLauncher` 为空）
