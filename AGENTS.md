# AGENTS.md

给在本仓库里干活的 AI 代理与人的操作手册。**先读完这一页再动手**——这里的每一条
都是踩过的坑，不是理论。

---

## 这个项目是什么

Windows 上的「DSH Web Launcher」：一个托盘程序 + 一个守护进程 + 一个配置窗口，
用来在本地跑 `dsh web`（一个 node 服务）。带一个 Inno Setup 打包的安装器。

**当前版本**：0.4.1（唯一来源是 `build/version.json` 的 `version`）

---

## 环境（不要假设，这些是实测值）

| 项 | 值 |
|---|---|
| PowerShell | **5.1**（`powershell.exe`，**不是** `pwsh` 7） |
| 托盘编译器 | `C:\Windows\Microsoft.NET\Framework64\v4.0.30319\csc.exe`（**C# 5 / .NET Framework 4.0**） |
| ConfigHost / 卸载器 | `dotnet publish`（**.NET 8**，自包含单文件） |
| 守护进程 | PS2EXE 1.0.17（`Documents\WindowsPowerShell\Modules\ps2exe`） |
| 安装器 | Inno Setup 6.7.4，`tools\innosetup\ISCC.exe`（gitignored） |
| 页面逻辑测试 | `node --test` |

**三个二进制、三条独立构建链。改了源码不等于生效，必须重新编译并验证产物。**

---

## 干活前：先跑一遍基线

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File scripts\tests\Run-Tests.ps1
dotnet test src\launcher\tests\Tray.Tests.csproj
dotnet test src\confighost\tests\ConfigHost.Tests.csproj
node --test src\tools\test-page-logic.mjs
```

**当前基线：PS 884 / 托盘 37 / ConfigHost 48 / node 16，全部 0 失败。**

任何一条变红，先修它，不要往上叠新功能。**基线红了还说"已完成"是这里最严重的问题。**

---

## 构建

```cmd
cmd /c src\launcher\build.cmd          :: -> dist\dev-install\launcher\DshLauncher.exe
cmd /c src\daemon\build.cmd            :: -> dist\dev-install\daemon\DshLauncherDaemon.exe
cmd /c src\confighost\build.cmd        :: -> dist\dev-install\confighost\
```

```powershell
# 发行树 + 安装包（-> dist\release\ 与 dist\installer\Install.exe）
powershell -NoProfile -ExecutionPolicy Bypass -File build\Build-Release.ps1

# 校验生成的 .iss 与仓库里提交的逐字节一致
powershell -NoProfile -ExecutionPolicy Bypass -File build\Build-Release.ps1 -CheckIss

# 工具链体检（dotnet / csc / ps2exe / iscc / 完整性标签 / uninstall.exe 是否过期）
powershell -NoProfile -ExecutionPolicy Bypass -File build\Check-Toolchain.ps1

# 改版本号（唯一入口）：只改 version.json；加 -Build 则连四条构建链一起跑
powershell -NoProfile -ExecutionPolicy Bypass -File build\Bump-Version.ps1 -Version 0.5.0 -Build
```

**`build\installer\DshLauncher.iss` 是生成物但必须提交。** 两个手写片段是
`messages.iss` 与 `code.iss`。改了组件清单、版本文件或片段 →
重新 `-EmitIssOnly` → 提交生成的 `.iss`。

**两份 JSON，职责不同**：

| 文件 | 内容 | 什么时候改 |
|---|---|---|
| `build\version.json` | `version` / `appId` / `productName` / `publisher` | 发版时（用 `Bump-Version.ps1`） |
| `build\components.json` | 4 个组件的 id / name / source / runtime 清单 | 增删组件时 |

版本号**不在** `components.json` 里。分开是为了：加组件不碰版本文件，发版不碰组件清单。

---

## 硬规则（违反会静默出错）

### 编码

- **含中文的 `.ps1` 必须 UTF-8 带 BOM。** 无 BOM 的会被 PS 5.1 读成乱码。
  `edit` 工具会**抹掉 BOM**——每次改完 `.ps1` 都要补：
  ```powershell
  $p = 'scripts\_Common.ps1'
  $t = [System.IO.File]::ReadAllText($p, [System.Text.Encoding]::UTF8)
  [System.IO.File]::WriteAllText($p, $t, (New-Object System.Text.UTF8Encoding($true)))
  ```
- **`.cmd` 一律纯 ASCII。** 批处理按控制台代码页解析，中文依赖机器 locale。
- 读写字节一律用 .NET API。**禁止** `-Encoding Byte`（PS 5.1 不可靠）、
  `-AsByteStream`（PS≥6 才有）。

### 路径

- **不用 `Join-Path` 构造"可能不存在的盘符"的路径。** 它对 `Z:\nope` 返回空字符串，
  而 C# 的 `Path.Combine` 不会——这会让两侧分叉。用 `[System.IO.Path]::Combine`。
- 路径比较用 `IndexOf(..., [StringComparison]::OrdinalIgnoreCase)`，
  **不要用 `-like`**：路径里的 `[` `]` 在通配符里有特殊含义。
- 安装根 = 组件 exe 目录的上一级。日志在 `<安装根>\log\`。
  用户数据在 `%APPDATA%\DshLauncher\`（dev 树是 `<根>\data\`，靠**目录存在**判定，
  不是环境变量）。详见 `docs\path-rules.md`。
- **`<安装根>\log\` 根下只放当前版本的日志。** 旧版日志归档到
  `<安装根>\log\Legacy_Logs_<版本区间>\` 子目录（如 `Legacy_Logs_0.1.0-0.3.0\`），
  **不要平铺回 `log\` 根**——托盘靠扫 `web_*.log` 里 `dsh web: ...?token=...`
  那一行拿当前进程令牌，而 `WebTokenReader.NewestLogs` 用
  `Directory.GetFiles(logDir, "web_*.log")`，**不递归**。平铺会让托盘把旧日志
  当候选，拿到一个早已失效的 token（token 每次 dsh 重启都轮换）。

### Inno Setup / Pascal Script（踩过一圈）

- **`[Code]` 段里 `;` 不是注释**，用 `//` 或 `{ }`。
- **`{ }` 注释里不能再出现花括号**——`{app}` 之类会把注释提前闭合。
- **行首的 `[` 会被当成段落标签**，数组字面量不能这样起行。
- **不支持 `forward` 声明**：被调用的函数必须定义在调用者**之前**。
- Inno 6 是 Unicode 版：`LoadStringFromFile` 第二个参数是 `AnsiString`；
  `StringChangeEx` **原地修改**并返回 Boolean；环境变量函数是 **`GetEnv`**
  不是 `GetEnvironmentVariable`。
- **花括号转义**（实测）：

  | 写法 | 展开结果 |
  |---|---|
  | `{{{#AppId}}}` | `{GUID}}` ← **多一个右括号** |
  | `{{{#AppId}}` | `{GUID}` ← 正确 |

- **`/SUPPRESSMSGBOXES` 对 `[Code]` 的 `MsgBox` 无效。** 要么用
  `SuppressibleMsgBox`，要么自己判 `WizardSilent`。**静默安装时弹框会让无人值守挂死。**
- **`[Run]` 段会吞掉退出码。** 需要按退出码失败就必须在 `[Code]` 里
  `CurStepChanged(ssPostInstall)` + `Exec(...)` + 检查 `ResultCode`。
- `powershell.exe` 在 `{sys}\WindowsPowerShell\v1.0\`，**不在** `{sys}\` 根。

### 进程与退出

- **托盘与守护进程都没有输入通道**（WinExe / `-noConsole` 宿主），
  想让它们退出只能 `Kill` —— 除非用**命名事件**。现在两边都监听：
  ```
  Local\DshLauncher.<Tray|Daemon>.Exit.<sha256(小写化的安装根) 的前 8 字节>
  ```
  派生算法在**三处**必须逐字节一致（`_Common.ps1` 的 `Get-ExitEventName`、
  `src\shared\ExitSignalName.cs`、守护进程内联的 `Get-DaemonExitEventName`），
  由 `scripts\tests\ExitSignal.Tests.ps1` 的跨语言 parity 钉住。
  **不要用 `GetHashCode()`**——.NET 的字符串哈希跨进程随机化。
- **托盘的 UI 回调必须 `BeginInvoke` 回 UI 线程。** `ThreadPool` 回调里直接
  `Application.ExitThread()` 会静默失效或抛跨线程异常。
- **marshaling 用的 `Form` 不要 `Show()`。** 读一次 `.Handle` 就够；`Show()`
  会给托盘一个它本来没有的顶层窗口，破坏菜单的任务栏按钮处理。
- **`node.exe` 一律不碰。** dsh web 的启停是托盘菜单里的事，由用户主动操作。
  卸载脚本不得结束 node，也不得按名字查它。
- **`<安装根>\log\web_*.log` 会被 node 锁住**：守护进程用
  `-RedirectStandardOutput` 起 node，句柄由 node 继承，**守护进程退出后仍在 node 手里**。
  只有 node 退出才释放。这是"卸载后 log\ 还在"的唯一原因，不要试图绕过。

### 测试

- **测试不许碰真机状态。** 需要真实安装树的一律在 `%TEMP%` 或 `dist\tmp\` 下造
  一次性目录，跑完删；`HKCU` 只写随机名字的键并在 `finally` 里删。
- **`.NET 8` 的 `Directory.CreateDirectory` 对 `%LOCALAPPDATA%\Temp`、
  `%USERPROFILE%\Documents`、`%SystemRoot%\Temp` 会抛 `UnauthorizedAccessException`。**
  需要临时目录的 .NET 测试用 `dist\tmp\...`。
- **"先断言文件存在再调用"必须有 `Test-Path` + `Assert-True` 守卫。** 否则脚本
  不存在时 `& <missing>` 抛异常、`try` 直接中止、一条失败都不记 —— 假绿。
- **`timeout.exe /T` 的合法范围是 `-1..99999`。** 写 `999999` 会立刻退出
  （`Migrate.Tests.ps1` 踩过，靠一个游离 daemon 掩盖了很久）。
- **`Assert-Equal` 签名是 `($Expected, $Actual, [string] $Message)`，没有格式化参数。**
  消息里带 `{` `}` 时**不要用 `-f`**，用字符串拼接。
- **测试文件里 `$script:Failures.Clear()` 是禁忌**——会抹掉前面文件的真实失败。
  脚本级临时变量一律 `$__dsh` 前缀。

### 低完整性标签

本机若在低完整性进程里构建，产物会继承 **Low** mandatory label，导致：
`dotnet test` 报 `Win32Exception (5)`、`.NET` 的 `Directory.Exists` 对
`%TEMP%` 下的路径失败（表现为一堆幻觉般的测试失败）。

修（**`/T` 必需**，否则子目录仍继承 Low）：

```cmd
icacls <路径> /setintegritylevel "(OI)(CI)Medium" /T /C
```

`src\launcher\build.cmd` 与 `src\daemon\build.cmd` 已对产物自动执行这一步。

### 卸载器载体

`uninstall.exe` 内嵌 `scripts\Uninstall.ps1` + `scripts\_Common.ps1`（原字节）。
**改了这两个脚本就必须重新发布载体**，否则 `UninstallCarrier.Tests.ps1`
会因"内嵌副本与源文件不一致"报红：

```powershell
$out = Join-Path (Get-Location) 'dist\tmp\_uninst'
New-Item -ItemType Directory -Path $out -Force | Out-Null
dotnet publish src\uninstaller\DshLauncherUninstaller.csproj -c Release -r win-x64 `
  --self-contained true /p:PublishSingleFile=true -o $out
Copy-Item "$out\uninstall.exe" 'dist\release\uninstall.exe' -Force
Remove-Item $out -Recurse -Force
```

---

## 目录职责

```
src\launcher\     托盘（C# 5，csc.exe 编译）：Program.cs、Tray\、Properties\、build.cmd、tests\
src\confighost\   配置窗口（.NET 8，WebView2）：*.cs、wwwroot\、default-config.ps1、tests\
src\daemon\       守护进程（PS2EXE）：DshLauncherDaemon.ps1、build.cmd
src\shared\       PathResolver.cs（14 个路径字段的唯一 C# 实现）
                  ExitSignalName.cs（礼貌退出事件名）
src\tools\        pathprobe\（跨语言路径探针）、test-page-logic.mjs
src\uninstaller\  uninstall.exe 的薄载体（不承担业务逻辑）
scripts\          Install / Fixed / Initialization / Uninstall / Migrate / _Common.ps1 + 4 个 .cmd + tests\
build\            version.json（版本真相）、components.json（组件清单）、Build-Release.ps1、
                  Bump-Version.ps1、Check-Toolchain.ps1、installer\
docs\             使用文档与计划（superpowers\plans\interfaces.md 是接口主表）
dist\             构建产物（gitignored）
tools\            第三方工具链（gitignored，注意 .gitignore 里锚定成 /tools/）
```

**安装根里只应有**：4 个组件文件夹 + `log\` + 2 个 `.lnk` + `Install.exe` + `uninstall.exe`。
**没有** `scripts\`、`data\`、`autostart\`、`_backup\`。

---

## 设计原则

| | 原则 | 含义 |
|---|---|---|
| **R1** | 用户数据在数据目录 | `%APPDATA%\DshLauncher\`（dev 树 `<根>\data\`） |
| **R2** | 安装路径靠相对推导 | 除 `.lnk`（Windows 格式强制绝对路径）外不写绝对路径 |
| **R3** | 组件缺失要降级，不要报错 | 托盘/配置窗口缺组件时隐藏或提示，不崩 |

**业务逻辑只在 PowerShell。** Inno 的 `[Code]` 只做三态检测（读 `install.json`
判断安装/修复/卸载）与两个纯机械动作，不重写任何业务。

**唯一实现原则**：卸载逻辑只有 `scripts\Uninstall.ps1` 一份，`uninstall.exe`
是载体不是第二份实现；组件清单只有 `build\components.json` 一份，版本号只有
`build\version.json` 一份。

---

## 提交前

1. 四条测试套件全绿（数字要对得上上面的基线，或你在记录里说清了为什么变了）
2. 改了二进制源码 → 重新编译并**用新产物验证**
3. 改了 `_Common.ps1` / `Uninstall.ps1` → 重建 `uninstall.exe`
4. 改了 `components.json` / `version.json` / `installer\*.iss` 片段 → `-EmitIssOnly` 并提交生成的 `.iss`
5. 改完 `.ps1` → 检查 BOM
6. 在 `docs\superpowers\plans\interfaces.md` §2 补一条记录（签名、实测值、踩到的坑）
7. **推送远程 / 发布包之前 → 先判定 README 要不要一起改**（见下节）

**不要在没跑测试的情况下说"已完成"。** 这个仓库的历史里有好几次"841 全绿"
其实是被一个游离进程掩盖的假绿。

---

## 推远程 / 发包前：README 检查

**规则：每次 `git push` 到远程、或 `npm publish` 发布包之前，必须先判定
README 是否需要同步更新，并把这个判定写进提交说明或 PR 描述里。**

判定不是「要不要改」而是「**需不需要改**」——结论可以是「不需要」，但必须想过。

### 什么时候必须改

| 改动 | README 要同步的地方 |
|---|---|
| 安装方式 / 包地址变了 | 安装章节的**首选**装法（npm 优先还是 GitHub 源）、命令行写法、GUI 输入框内容 |
| 版本号变了 | 版本表格里的那一行 |
| 依赖的宿主版本变了 | 「需要什么版本的 DSH」这类前置条件段落 |
| 测试数量变了 | README 里写的测试通过数 |
| 路由 / 协议 / 配置文件名变了 | 排障表里对应的状态码含义、路径与文件名 |
| 行为或默认值变了 | 「已知限制」「注意事项」段落 |
| 插件页面显示名 / 图标变了 | 插件列表里的显示名说明 |

### 判定要覆盖到哪些文件

**主仓库**：`README.md`、`README.en.md`、`plugins\README.md`、`src\launcher\README.md`。

**插件 submodule**（`plugins/dsh-get-token-url\`）：它有**自己的** `README.md`、
`docs\how-it-works.md`、`docs\troubleshooting.md`、`docs\security.md`、
`docs\packaging.md`。改插件的代码或 `package.json` 时，这些同样要过一遍。

> 插件的 README 与主仓库的 README 是**两份**。只改主仓库那份，插件独立仓库
> 的读者（`npm` 上看到的、GitHub 上打开的）拿到的仍是旧说明。

### 发布包时的额外一条

`npm publish` 出去的 README 是**包页面上的说明**，不是仓库里的附件。所以：

- 发布前确认 `package.json` 的 `files` 里有 `README.md`（本插件有）；
- 改了 README 就要**重新发版**才能让包页面上体现出来——只提交不改版本号，
  npm 上的包页面不会变；
- 如果改的只是 README 且不涉及运行时，可以选择**不重发**（npm 上旧包的
  `README.md` 仍是发布时的快照），但要在 PR 里说明这个取舍。

### 一句话检查法

推之前问自己：**「这次改动会让一个第一次看到这个项目的人做错事吗？」**
如果会——他按 README 装不上、装完不工作、或者拿到过时的版本号——那 README
必须跟着改。

---

## 计划文档

`docs\superpowers\plans\` 下：

| 文件 | 内容 |
|---|---|
| `interfaces.md` | **接口主表**（§0 环境规则、§1 契约、§2 每任务记录、§3–§4 完结状态） |
| `2026-12-04-layout-restructure.md` | B0–B2：目录重构 |
| `2026-12-04-installer.md` | B3–B4：安装器与卸载器 |
| `2026-12-08-graceful-exit.md` | C1–C7：礼貌退出 |

`docs\archive\` 下是**已废弃**的设计与计划（如 `2026-09-12-rust-daemon\` 的
Rust 版守护进程方案）——留着是为了说明「为什么没走那条路」，**不是当前实现**，
改代码前别照着它做。

接手新工作时先读 `interfaces.md` §0——那里有约 23 条环境规则，都是从失败里总结出来的。
