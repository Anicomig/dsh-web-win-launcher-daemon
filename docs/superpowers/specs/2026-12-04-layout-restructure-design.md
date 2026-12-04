# DSH Web Launcher Daemon —— 项目结构重构设计

日期：2026-12-04
分支：`refactor/layout`（worktree：`.agents/worktrees/refactor-layout`）
修订：v3（依据用户对三个开放问题的决策 + dev 数据隔离方案的改进）

---

## 1. 背景与动机

项目当前由 4 个功能部件（`launcher` 托盘 / `plugins` DSH 插件 / `confighost` 配置窗口 / `daemon` 守护进程）
加 4 个 `.cmd` 入口（`Install` / `Initialization` / `Fixed` / `uninstall`）组成。表面上分类清楚，
实际存在三类结构性混乱：

**(1) 目录约定被多个二进制各自独立假设了一遍**

没有任何一处配置声明了「安装根目录长什么样」。每个程序各自猜：

| 位置 | 当前假设 |
|---|---|
| `DshLauncherDaemon.ps1:46` | 配置文件 = `APP_DIR\DshLauncherDaemon_Config.ps1`（`APP_DIR` = exe 所在目录） |
| `DshLauncherDaemon.ps1:102` | 日志目录 = `APP_DIR\log` |
| `ConfigHost/src/AppEnv.cs:24-29` | `InstallRoot` = exe 目录的上一级；配置 = `InstallRoot\*.ps1`；daemon = `InstallRoot\*.exe`；自启源 = `InstallRoot\autostart` |
| `DshLauncher/DshLauncher/Tray/TrayConfig.cs:422` | `DshLauncher.json` 在 exe 目录 / 上两级逐层找 |
| `Tray/TrayConfig.cs:351,461` | daemon 目录 = exe 目录的**上两级**；日志 = daemon 目录 + `\log` |
| `Tray/ConfigPageLauncher.cs:19,31` | 配置窗口 = `<installRoot>\ConfigHost\DshConfigHost.exe` |
| `ConfigHost/src/HostBridge.cs:371,427` | 托盘 JSON = `<InstallRoot>\DshLauncher\DshLauncher.json`；daemon = `<InstallRoot>\DshLauncherDaemon.exe` |
| `ConfigHost/src/Program.cs:236-256` | 靠「向上找名为 ConfigHost 的目录」反推安装根 |

也就是说「daemon 与 config 在根、launcher 在一级子目录、log 在根」这套约定，
是**八份互不知情的代码**分别写死的。任何目录调整都会同时打断这八处——
这是整个重构唯一的真难点，其余都是搬文件。

> 顺带发现的一个现存 bug：`GetDefaultDaemonDirectory`（`TrayConfig.cs:461`）从 exe 目录往上两级。
> 在源码树里 exe 是 `DshLauncher\dist\DshLauncher.exe`，往上两级正好是安装根，**碰巧对**；
> 但在发布副本里 exe 是 `DshLauncher\DshLauncher.exe`，往上两级就**多爬了一层**。
> 之所以没暴露，是因为发布包的 JSON 里永远有绝对路径，这个回退分支平时走不到。
> 新布局下三个组件都恰好在安装根下一层，规则统一为「上一级 = 安装根」。

**(2) 发行物靠手工同步清单维护，且已经漂移**

`scripts/Sync-Release.ps1` 用 `$renames` / `$sourceDirs` / `$mustNotExist` 三个白名单拼出
`dsh-web-launcher-daemon\` 发布副本树。这份清单已经在处理不存在的东西
（`tools\DshLauncherDaemon.ps1` 已删除、`DshLauncher\dist\` 是构建产物），
发布副本 `src\tools\` 里留着上一版残留。仓库里还压着两个 61 MB 的
`dsh-web-launcher-daemon-v0.x.0.zip`。**同步清单是「第二份真相」，必然腐化。**

**(3) 根目录同时扮演三个角色**：源码树根 / 安装根 / 发布副本根。

4 个 `.cmd` 靠 `%~dp0scripts\X.ps1` 相对定位，所以三种形态都能跑——代价是每个脚本都必须同时照顾
三种布局（`Resolve-TrayExe` 就是为此写的回退分支）。

**动机**：让目录布局由**一份组件清单**声明并由构建产出；让用户拿到的是一个自包含、
可搬运、可选择性安装的成品；让「源码版 / 安装版 / 封装版」三者的差异收敛到构建脚本里，
而不是散落在每个脚本的 if 分支中。

---

## 2. 目标 / 非目标 / 反目标

### 目标

1. 安装版根目录只保留：4 个组件文件夹 + `log\` + 2 个 `.lnk` + `Install.exe` + `uninstall.exe`。
2. 用户数据（配置、token、托盘 JSON、默认值、安装记录、备份）统一进 `%APPDATA%\DshLauncher\`，
   与程序代码彻底分离。
3. 安装目录**可搬运**：整体复制/移动到任意路径后仍可运行，程序内部的路径无需修复。
4. 组件可选择安装：`launcher` / `confighost` / `daemon` / `plugins` **四个都可勾选**，
   前三个默认勾选，`plugins` 默认不勾；未安装的组件在所有相关逻辑中**降级而非报错**。
5. `Install.exe` 是唯一发行入口；从任意位置启动都能识别既有安装，并提供
   **安装 / 修复 / 卸载** 三选一。
6. 源码树是唯一真相；发布物由 manifest 驱动组装，不再手工同步。
7. **只有一种安装布局**。源码树不假装自己是安装目录，它通过构建产出同构的 dev 树。
8. **dev 树与真机安装完全隔离**，且隔离是自动的——不需要设置环境变量、不需要包装脚本。

### 非目标

- 不改动托盘的菜单行为、ConfigHost 的网页（`wwwroot\app.js` / `index.html`）、daemon 的主循环逻辑。
- 不改动 `plugins/dsh-get-token-url` 本体（独立仓库 submodule）。
- 不引入自动更新（Velopack/Squirrel）能力——留作将来独立议题。
- 不改协议注册、注册表写入策略（新版本来就不注册 `dshlauncher://`）。
- 不做多版本并排安装。

### 反目标（做到即视为失败）

- **不产生第二份真相**：组件清单不得同时以 `.iss` / `.cs` / `.ps1` 另一种形式被手写维护；
  卸载逻辑不得有 PS 版与 EXE 版两套实现；dev 初始化不得另写一套安装逻辑。
- **不要求用户手工改配置文件或跑脚本来让程序在搬过目录后可用**。
  （唯一的例外是 `.lnk` 快捷方式——Windows 格式限制，见 §5.6；该例外由托盘**自愈**覆盖。）
- **不让安装器要求管理员权限**（per-user 安装）。
- **不让开发态的运行污染真机安装的状态**（见 §5.7）。
- **不因为重构而丢失用户现有配置**：旧的 `DshLauncherDaemon_Config.ps1` 里的用户自定义值
  （端口、DSH_HOME、打开方式等）必须被迁移，不能被重置。

---

## 3. 约束与工具链现状

### 3.1 本机工具链（2026-12-04 实测）

| 工具 | 状态 | 位置 / 说明 |
|---|---|---|
| `dotnet` | ✅ 10.0.401 | `C:\Program Files\dotnet\sdk`；SDK 仅此一个 |
| `csc.exe` | ✅ | `C:\Windows\Microsoft.NET\Framework64\v4.0.30319\csc.exe`（.NET Framework 4.0，托盘用它） |
| `node` | ✅ | — |
| **PS2EXE** | ✅ **已安装为 PowerShell 模块** | `F:\Users\Anicomig\Documents\WindowsPowerShell\Modules\ps2exe\`（v1.0.17，`Invoke-PS2EXE` + `Win-PS2EXE.exe`） |
| **Inno Setup `iscc.exe`** | ❌ 未安装 | 需装到工作区 `tools\innosetup\`（gitignored） |

**PS2EXE 的形态变化**（与现有文档不符，需同步）：README 里写的是「第三方源码包放到
`_ps2exe_dl\`，用 `Import-Module .\_ps2exe_dl\PS2EXE-master\Module\ps2exe.psd1`」。
本机实际装的是**已注册的 PowerShell 模块**（1.0.17），可直接：

```powershell
Import-Module ps2exe            # 按模块名导入
Invoke-PS2EXE -inputFile '.\src\daemon\DshLauncherDaemon.ps1' `
              -outputFile '.\dist\dev-install\daemon\DshLauncherDaemon.exe' `
              -noConsole -version <v> -iconFile <ico>
```

参数与旧文档记的一致（`-inputFile` / `-outputFile` / `-noConsole` / `-version` / `-iconFile`），
**不需要再下载 `_ps2exe_dl\`**。B1 的 daemon 构建链因此**没有前置阻塞**。
（`_ps2exe_dl` 相关说明与 `.gitignore` 条目在 B4 清理。）

### 3.2 其它约束

| 约束 | 说明 |
|---|---|
| 三条独立构建链 | daemon exe 由 PS2EXE 编译；托盘由 `csc.exe` 编译（.NET Framework 4.0 / C# 5）；ConfigHost 与 uninstaller 载体由 `dotnet publish` 编译（.NET 8 自包含单文件）。改了源码必须分别重编译并以新二进制验证。 |
| 现有脚本的职责契约 | `Install` / `Initialization` **绝不修改** `DshLauncherDaemon_Config.ps1`；只有 `Fixed` 会整体覆盖（且先备份）。这个契约要保留。 |
| `.cmd` 纯 ASCII | 现有 4 个 `.cmd` 刻意保持纯 ASCII（批处理按控制台代码页解析中文）。新加的脚本文件沿用此约定。 |
| 不申请管理员权限 | 全链路 per-user。 |
| 子模块 | `plugins/dsh-get-token-url` 是 submodule，新 clone / 新 worktree 下为空目录；构建脚本必须能识别并报告「插件未初始化」，不能静默跳过。 |

---

## 4. 方案对比与选型

### 4.1 用户数据放在哪

| 方案 | 收益 | 代价 |
|---|---|---|
| A. 装在安装目录内 `data\` | 整个安装是自包含文件夹，复制/压缩/卸载都是一整个目录 | 装到 Program Files 需管理员权限；token 跟着目录走 |
| B. 全部放 `%APPDATA%\DshLauncher\` | 安装目录纯程序、per-user 免管理员；重装/升级不丢配置；**搬目录后仍可用** | 整个文件夹不再是「配置随行」的可移植单元 |
| C. 混合：配置在 `data\`，token 进 `%LOCALAPPDATA%` | 凭据与代码分离 | 两处路径，所有脚本都要知道 token 在哪 |

**选 B**（用户已确认）。附带要求：搬动安装目录后仍能读 APPDATA 继续工作；
卸载时可选是否一并清理 APPDATA 用户数据。

> **推论 1：托盘 JSON `DshLauncher.json` 也进 APPDATA。**
> 它里面的 `openMode` / `edgeAppId` 本来就是用户偏好（ConfigHost 写入），
> 而 `daemonExe` 在新布局下可以变成相对路径（见推论 2）。
>
> **推论 2：`daemonExe` 保留键，但值改为相对安装根的相对路径**（如 `daemon\DshLauncherDaemon.exe`）。
> 读方同时接受相对与绝对两种形式（相对 → 按安装根解析；绝对 → 原样使用），
> 以便兼容旧 JSON。理由：三个写入方（`_Common.ps1` 的 `Write-JsonConfig`、
> `TrayConfig.BuildJson`、`HostBridge.SetOpenMode`）都需要写这个键，
> 与其三方约定「删掉它」，不如统一「写相对路径」。
>
> **推论 3：`data\` 这个名字在发行版里不出现**——它是 dev 树的数据目录（§5.7），
> 发行版的用户数据在 APPDATA，不在安装根里。

### 4.2 安装器技术选型

按 8 条硬需求（单文件 EXE / 自定义安装目录 / 组件勾选且 plugins 默认不勾 /
卸载时问「是否清理 AppData」/ 任意位置启动能检测既有安装 / per-user 免管理员 /
可脚本化生成 / 内嵌 payload）逐条核对主流工具：

| 工具 | 满足 | 结论 |
|---|---|---|
| **Inno Setup 6** | 8/8 | 选中。免费无限制、`iscc.exe` 可进 CI；`[Components]` + `iscustom` 类型支持组件勾选；`CurUninstallStepChanged` 支持卸载期自定义问答（有生产范例）；`PrivilegesRequired=lowest` 支持 per-user；预处理器可由脚本从 JSON 生成 `.iss` |
| WiX v4/v5 + Burn | 4/8 | MSI 不支持任意安装目录，卸载交互弱，不是本场景强项 |
| NSIS | 5/8 | 学习曲线陡，Unicode 处理是已知痛点（项目有大量中文输出） |
| Advanced Installer | 7/8 | 商业授权，GUI 友好 |
| Velopack / Squirrel.Windows | 5/8 | .NET 原生、适合自动更新，但无组件勾选模型；留作将来自动更新层 |

**选 Inno Setup 6 + 自研 `uninstall.exe`**（用户已确认）。

**Inno Setup 的安装位置**：装到工作区内的 `tools\innosetup\`（**不入 git**，`.gitignore` 加
`tools/innosetup/`）。官方安装包支持静默安装与自定义目录：

```
innosetup-6.7.3.exe /SP- /VERYSILENT /SUPPRESSMSGBOXES /NORESTART /CURRENTUSER ^
                   /DIR="<repo>\tools\innosetup"
```

`iscc.exe` 位于 `tools\innosetup\ISCC.exe`。`build/Check-Toolchain.ps1` 按此路径查找，
找不到时给出上述安装命令。**B0–B2 不依赖 Inno**（Inno 只在 B3 用到）。

**关键设计：安装后的初始化由 PowerShell 脚本执行，不是由 Inno 的 Pascal 代码执行。**

安装根目录保持干净（不含 `scripts\`），但脚本逻辑仍是唯一真相，做法是：

- `build/Build-Release.ps1` 把 `scripts\*.ps1` 作为 **Inno 的源文件**打进安装包，
  在安装时解压到 `{tmp}`（Inno 的临时目录），`[Run]` 执行
  `powershell -NoProfile -ExecutionPolicy Bypass -File {tmp}\Install.ps1 -Root {app}`，
  装完 `deleteafterinstall` 清掉临时目录。
- 于是：安装根无 `scripts\`，**而 `scripts\Install.ps1` 与 `_Common.ps1` 仍是唯一实现**
  （探测 node.exe / dsh CLI、写配置、生成 defaults.json、建快捷方式、体检，全在 PS 里）。
- Inno 的 `[Code]` 段**只做三态检测**（读 `install.json` 决定进哪条路径），不承担任何业务逻辑。

这条同时解决了「谁做装后初始化」和「Pascal 里重写一遍探测逻辑」两个问题。

**为什么保留自研 `uninstall.exe` 而不用 Inno 的 `unins000.exe`**：
现有的 `scripts/Uninstall.ps1` 已经是成熟的三段式问答（安装数据 / 安装目录内容 / 用户数据），
正是用户要的「卸载时可选是否同步清理 APPDATA」。
用 Inno 卸载器承载这套交互需要在 Pascal 里重写一遍 → 违反反目标「不产生第二份真相」。

**`uninstall.exe` 的实现形态**：薄载体（carrier），不是第二套卸载实现。

```
uninstall.exe  (C#，net8.0-windows 单文件自包含，与 ConfigHost 同一发布链)
   ├─ 内嵌资源：Uninstall.ps1 + _Common.ps1
   ├─ 启动时把自身复制到 %TEMP%\DshLauncherUninstall\ 并从副本运行
   │    ← 解决「卸载时要删掉自己所在的安装根」这个自删问题
   ├─ 把两个 ps1 释放到同一临时目录
   └─ 执行 powershell -File %TEMP%\...\Uninstall.ps1 -Root "<installRoot>"
        ← 显式传 -Root：临时目录不是安装根，脚本不能靠 $PSScriptRoot 反推
```

`Uninstall.ps1` 仍是唯一实现，`_Common.ps1` 随它一起释放到同目录，
`$PSScriptRoot` 的 dot-source 因此照常工作。

### 4.3 源码树 ↔ 安装版的关系

| 方案 | 说明 | 结论 |
|---|---|---|
| 双树 + 手工同步清单 | 现状。`Sync-Release.ps1` 的白名单已漂移 | 否决 |
| 单树 + 构建期组装 | 源码树是唯一真相，构建脚本按 manifest **生成**安装布局 | **选中** |
| 安装器自组装 | 安装器自带 payload 运行时解包 | 与上一条合并——Inno 本来就这么干 |

**选 manifest 驱动**：`build/components.json` 声明每个组件的源码位置、运行时文件、
默认是否勾选。构建脚本读它 → 组装安装目录 → 产出 payload → 编译进 Inno。
`Sync-Release.ps1` 这套手工同步清单就此退休，`dsh-web-launcher-daemon\` 发布副本树也退休。

**关键：只有一种安装布局。** 详见 §5.5。

---

## 5. 目录布局

### 5.1 源码仓库

```
/
├─ src/                     源码
│  ├─ launcher/             托盘 C#（Program.cs, Tray/, *.csproj, build.cmd）
│  ├─ confighost/           配置窗口 C#（*.cs, tests/, wwwroot/, build.cmd）
│  ├─ daemon/               DshLauncherDaemon.ps1 + build.cmd（新增）
│  └─ tools/                test-page-logic.mjs 等
├─ scripts/                 Install / Fixed / Initialization / Uninstall / Migrate / _Common.ps1
│                           + 4 个 .cmd 包装（Install.cmd 等）
├─ plugins/                 dsh-get-token-url（submodule）
├─ assets/                  *.ico
├─ build/
│  ├─ components.json       组件清单（唯一真相）
│  ├─ Check-Toolchain.ps1   前置检查（dotnet / csc / iscc / ps2exe 模块）
│  ├─ Build-Release.ps1     组装发行布局 + 生成 .iss + 调用 iscc + 注入版本号
│  └─ installer/
│     └─ DshLauncher.iss    Inno 脚本（生成物 + 手写 [Code] / [CustomMessages]）
├─ src/uninstaller/         uninstall.exe 的 C# 载体（.NET 8 单文件自包含，内嵌两个 ps1）
├─ dist/                    构建产物（gitignored）
│  └─ dev-install/          dev 树（与发行布局同构）
├─ tools/innosetup/         Inno Setup（gitignored）
├─ docs/
└─ README.md / README.en.md / README_DSH.md
```

**4 个 `.cmd` 从仓库根移入 `scripts\`**（改为 `%~dp0Install.ps1`）。
仓库根不再有散落的入口文件——这正是「太混乱复杂」里最显眼的一项。

**重命名代价**：`DshLauncher\` → `src\launcher\`、`ConfigHost\` → `src\confighost\`
是纯重命名，但要同步改 `build.cmd` 里的 `..\assets\` 路径（变 `..\..\assets\`）、
`.csproj` 的相对引用。换来的是源码树里出现与安装版一致的组件名，两边对照不会迷路。

### 5.2 安装版

```
<InstallRoot>\
├─ launcher\        DshLauncher.exe + 自启快捷方式源 .lnk
├─ plugins\         dsh-get-token-url\          ← 可选组件，默认不装
├─ confighost\      DshConfigHost.exe + 7 个原生 dll + wwwroot\ + default-config.ps1
├─ daemon\          DshLauncherDaemon.exe
├─ log\             dsh_daemon_*.log / web_*.log / tray_*.log
├─ DshLauncher.lnk         ← 双击启动托盘
├─ DshLauncherDaemon.lnk   ← 双击启动守护进程
├─ Install.exe
└─ uninstall.exe
```

**没有 `autostart\` 文件夹**：它当前只存两个「自启快捷方式源文件」
（`StartupManager.cs:17-25` 靠它们与启动文件夹里的副本逐字节比对来判定 on/off/error）。
源文件挪进 `launcher\`（托盘组件本来就管快捷方式），`AppEnv.AutostartSrcDir`
改为 `InstallRoot\launcher`。语义不变，目录少一个。

**没有 `data\` 文件夹**：发行版的用户数据在 APPDATA（§4.1）。`data\` 只出现在 dev 树（§5.7）。

**没有 `scripts\` 文件夹**：脚本由 Inno 内嵌，装后从 `{tmp}` 执行（§4.2）。

**没有 `_backup\` 文件夹**：备份是用户数据，移到 `%APPDATA%\DshLauncher\_backup\`（§7.3）。

### 5.3 用户数据目录

```
%APPDATA%\DshLauncher\
├─ DshLauncherDaemon_Config.ps1   运行时配置（NODE_EXE / DSH_HOME / 端口等机器相关路径）
├─ DshLauncher.json                托盘配置（webPort / openMode / edgeAppId / daemonExe 相对路径）
├─ defaults.json                   ConfigHost「恢复默认」的值（机器相关）
├─ install.json                    安装记录：installRoot / version / components / installedAt
├─ token.json                      standalone 模式的 token 记录（当前无写入方，见下）
└─ _backup\                        配置修改前的备份
```

> `token.json` 在当前代码里**已无写入方**：插件模式由 `dsh-get-token-url` 在进程内发放 token
> （`Tray/BridgeClient.cs`），无插件模式由 `Tray/WebTokenReader.cs` 从 daemon 捕获的
> `web_*.log` 里正则提取。`.gitignore` 里对 `token.json` 的说明属于历史遗留。
> 该文件保留在清单中，供 standalone 模式将来落地。

### 5.4 三条路径规则

这三条定死，项目就不会再漂。

| 规则 | 内容 |
|---|---|
| **R1 用户数据在数据目录** | 配置 / token / defaults / 托盘 JSON / 备份 全部在**数据目录**（发行版 = `%APPDATA%\DshLauncher\`；dev 树 = `<root>\data\`）。数据目录由 §5.7 的规则定位 |
| **R2 安装位置靠相对推导，禁止绝对路径** | 安装根 = 组件 exe 目录的**上一级**（三个组件都在根下一层，规则统一）；daemon = `<root>\daemon`；日志 = `<root>\log`；托盘 JSON 里的 `daemonExe` 是**相对安装根**的相对路径。**唯一例外是 `.lnk`**——Windows 快捷方式格式强制绝对路径，只能重建 |
| **R3 组件缺失要降级，不能报错** | 没装 confighost 就不该在体检里判 FAIL；托盘菜单的「配置」项在 confighost 缺失时隐藏；没装 daemon 时托盘显示「守护进程未安装」而不是反复重启 |

**候选列表是这个代码库已有的惯用法**：`TrayConfig.BuildCandidatePaths` + `FindFirstExisting`
已经在用「按候选顺序找第一个存在的」。扩展候选列表是顺着现有写法走，不是引入新概念。

### 5.5 只有一种安装布局（关键决策）

**问题**：源码树（`src\launcher\`、`src\confighost\`）与安装版（`launcher\`、`confighost\`）
目录不同。若脚本与程序同时支持两种布局，就会回到今天 `Resolve-TrayExe`
「flat 优先、dist 回退」的双模式分支——正是要消灭的东西。

**决策：源码树不假装自己是安装目录。dev 树与发行树同构。**

```
dist\dev-install\          ← dev 树，布局与发行版完全一致
├─ launcher\  DshLauncher.exe
├─ confighost\ DshConfigHost.exe + wwwroot\
├─ daemon\    DshLauncherDaemon.exe
├─ data\      ← dev 专用数据目录（见 §5.7）
└─ log\
```

- 所有路径解析只按**安装布局**实现一套，不写第二种形态。
- dev 树里**没有** `Install.exe` / `uninstall.exe`（安装器不属于任何组件）。
- dev 树**有**根目录的两个 `.lnk`（`DshLauncher.lnk` / `DshLauncherDaemon.lnk`），
  由 dev 初始化（`Install.ps1 -Root <dev> -DataDir <dev>\data`）建出来，
  与发行版一致 —— 这样"dev 树与发行树同构"才没有例外，E2E 也能直接比对两者。
  托盘启动时的自愈（§5.6）负责在目录被搬动后修正它们。
  > 早先版本这里写的是"dev 树没有根目录 `.lnk`"，与 §6.1 的 dev 初始化步骤冲突，已按此条统一。

### 5.6 快捷方式自愈

`.lnk` 存绝对路径，Windows 格式，无法相对化。搬目录后必然失效。

**解决办法不是「让用户跑修复脚本」（违反反目标），而是托盘启动时自愈**：

> 托盘启动时校验 4 个 `.lnk`（根目录 2 个 + `launcher\` 下 2 个自启源）：
> 目标是否指向当前的托盘 exe / daemon exe。若不是，用 `WScript.Shell` 重新写。
> 实现约 40 行，用 COM late binding（reflection 或 `dynamic`），不引入新的编译期引用。

搬目录后用户必须重新启动一次托盘（本来也要，进程已随旧路径失效），
此时快捷方式自动修好，**用户无需任何手工操作**。

自愈同时覆盖 dev 树：dev 树首次运行时根目录没有 `.lnk`，托盘会自己建。

### 5.7 dev 树与真机的数据隔离

**问题**：dev 树如果也往 `%APPDATA%\DshLauncher\install.json` 写安装记录，
跑一次 dev 就把真机的安装状态顶掉，`Install.exe` 的三态检测就乱了。
**这个担心完全成立。**

**初版方案（环境变量）的问题**：`DSH_LAUNCHER_DATA` 是**进程级**环境变量——
① 从资源管理器双击 exe、② 从快捷方式启动、③ 开机自启，这三种情况变量都不在，
   dev 又会写回真机 APPDATA；④ 兄弟进程之间不共享，daemon 读到了而托盘没读到，
   两者对「数据在哪」的理解不一致。环境变量要求人记得设，三个月后自己也会忘。

**采用方案：靠「我是谁」判断，不靠环境变量。**

数据目录的定位规则（三个组件统一实现）：

```
1. 若 <安装根>\data\install.json 存在  → 数据目录 = <安装根>\data\      （dev 树）
2. 否则                                  → 数据目录 = %APPDATA%\DshLauncher\   （发行版）
```

- **发行版**：`<安装根>\data\` 不存在 → 走 APPDATA。✅
- **dev 树**：`<root>\data\install.json` 存在 → 走 `<root>\data\`。✅
  **双击、直接运行、快捷方式、开机自启，全都自动隔离**——
  不需要环境变量、不需要包装脚本、不需要人记任何设置。
- `DSH_LAUNCHER_DATA` **保留为逃生舱**：优先级高于上述两条，用于临时测试或指向别处；
  **默认不需要它**。

**为什么这条规则对三个组件都成立**：三个组件都在安装根**下一层**
（`launcher\` / `confighost\` / `daemon\`），所以「上一级 = 安装根」是统一的。

**dev 树的初始化**：复用**同一条**安装代码路径，不另写一套。

```
scripts\Install.cmd -Root ..\dist\dev-install -DataDir ..\dist\dev-install\data
```

`Install.ps1` 新增一个可选参数 `-DataDir`：
- 给了 `-DataDir` → 数据目录用它，并在其中写 `install.json`；
- 不给 → 数据目录用 `%APPDATA%\DshLauncher\`。

于是 dev 初始化 = 真机安装 = **同一个脚本**，只是根目录和数据目录不同。
`install.json` 记 `installRoot` / `version` / `components` / `installedAt`，
dev 树那份天然与真机那份物理分离，**互不覆盖**。

> 现状对比：今天 dev 跑的就是真机那份 `%APPDATA%` 配置（daemon 的 `APP_DIR` 就在仓库根，
> 配置 ps1 也在仓库根）。改完之后 dev 与真机天然隔离，**比现状更干净**。

---

## 6. 组件清单（manifest）

`build/components.json`：

```json
{
  "version": "0.4.0",
  "appId": "{...固定 GUID...}",
  "components": [
    { "id": "launcher", "name": "启动托盘", "source": "src/launcher",
      "defaultSelected": true,
      "runtime": ["DshLauncher.exe", "LaunchDshLauncher.lnk", "LaunchDshLauncherDaemon.lnk"] },
    { "id": "confighost", "name": "配置窗口", "source": "src/confighost",
      "defaultSelected": true,
      "runtime": ["DshConfigHost.exe", "WebView2Loader.dll", "D3DCompiler_47_cor3.dll",
                  "PenImc_cor3.dll", "PresentationNative_cor3.dll",
                  "vcruntime140_cor3.dll", "wpfgfx_cor3.dll",
                  "wwwroot/", "default-config.ps1"] },
    { "id": "daemon", "name": "守护进程", "source": "src/daemon",
      "defaultSelected": true,
      "runtime": ["DshLauncherDaemon.exe"] },
    { "id": "plugins", "name": "DSH 插件", "source": "plugins",
      "defaultSelected": false,
      "runtime": ["dsh-get-token-url/"] }
  ]
}
```

**字段语义修正**（v1 的错误）：v1 用 `optional: false` 同时表达「默认勾选」和「不可取消」，
自相矛盾。正确语义是 **`defaultSelected`**：四个组件**全部可勾选**，
前三个 `true`、`plugins` `false`。是否存在「不可取消」的组件？**没有**。

**Inno 侧实现要点**：要同时支持「按类型批量选」和「逐个勾选」，必须定义
`Types: Name: "custom"; Description: "自定义"; Flags: iscustom`，
否则 Inno 只允许选安装类型、不允许手动勾选组件。
默认勾选状态由 `[Components]` 的 `Types` 归属 + `iscustom` 配合实现。

**运行时不读 manifest**。托盘 / ConfigHost 判断「某组件装没装」一律用
**组件入口文件是否存在**（`Tray/ConfigPageLauncher.cs` 现在就是这么干的：
`File.Exists(hostExe)`）。这是最健壮的做法：用户手删了文件，状态立刻正确，
不依赖任何清单同步。`install.json` 只用于安装器自己（安装根、版本、装了哪些）。

**单一真相的保证**：`Build-Release.ps1` 读它生成 `DshLauncher.iss` 的 `[Components]` / `[Files]` /
`[Run]` / `[Registry]` 段。`.iss` 里**只允许**存在手写的 `[Code]` 段与 `[CustomMessages]`
（这两段是行为代码，不是清单数据）。CI 加一条检查：生成的 `.iss` 与仓库中的一致，
不一致就构建失败——防止有人手改了 `.iss`。

**版本号的单一来源**：`components.json` 的 `version` 是产品版本的唯一出处。
`Build-Release.ps1` 在组装阶段把它注入四处：

| 目标 | 注入方式 |
|---|---|
| daemon `$script:DAEMON_VERSION` | 组装时正则改写该行 |
| 托盘 `VERSION` 资源 | 组装时改写 `build.cmd` 里的 `set VERSION=` |
| ConfigHost `<Version>` | `dotnet publish -p:Version=<v>`（当前 csproj 里的 `1.0.0` 是陈旧值） |
| Inno `AppVersion` | 由 manifest 生成 |

### 6.1 dev 树的产出方式

**dev 树不跑完整构建**，各组件自己的 `build.cmd` 直接把产物输出到 dev 树的正确位置：

| 组件 | 命令 | 产出 |
|---|---|---|
| launcher | `src\launcher\build.cmd` | `dist\dev-install\launcher\DshLauncher.exe` |
| confighost | `src\confighost\build.cmd` | `dist\dev-install\confighost\DshConfigHost.exe` + 7 个 dll |
| daemon | `src\daemon\build.cmd`（**新增**） | `dist\dev-install\daemon\DshLauncherDaemon.exe` |

改完一个组件就只跑它自己的 `build.cmd`，**不需要跑完整构建**。

**但 `data\`、`log\`、`.lnk`、`install.json` 不属于任何单个组件**，没人产出。
解法：dev 初始化复用**安装脚本本身**（§5.7）：

```
scripts\Install.cmd -Root ..\dist\dev-install -DataDir ..\dist\dev-install\data
```

它创建 `data\` 与 `log\`、写 `install.json`、建根目录两个 `.lnk`——
**与真机安装是同一条代码路径**，不存在第二套 dev 初始化逻辑。

---

## 7. 安装器行为

### 7.1 三态检测（`Install.exe` 启动时）

按顺序判定，命中即止：

| 序 | 判据 | 提供的操作 |
|---|---|---|
| ① | `%APPDATA%\DshLauncher\install.json` 存在且 `installRoot` 有效 | 修复 / 卸载 / 重新安装（显示实际路径） |
| ② | 自身目录具备安装特征（含 `launcher\` 与 `daemon\`） | 修复 / 卸载 / 重新安装 |
| ③ | 都不满足 | 全新安装向导 |

**判定只依赖 `install.json`**，不依赖「某个组件目录是否存在」——
因为组件可以不全选（§6），用组件存在性判定会把「只装了 daemon」误判成未安装。

**不用注册表做检测**：`install.json` 已是设计好的唯一真相，注册表只是 Inno 的副产品，
引入第二处真相会破坏 R1。

> dev 树的 `install.json` 在 `dist\dev-install\data\` 里，与真机那份物理分离，
> 不会被 dev 顶掉，检测逻辑不受影响。

### 7.2 安装向导（全新安装）

1. **目录页**：默认 `%LOCALAPPDATA%\Programs\DshLauncher`（per-user，免管理员）。
2. **组件页**：四个组件都可勾选；`launcher` / `confighost` / `daemon` 默认勾选，
   `plugins` 默认不勾。
3. **执行**：Inno 解包所选组件 → 执行 `{tmp}\Install.ps1 -Root {app}`
   （该脚本负责：建 `log\`、写 `DshLauncher.json`、建根目录两个 `.lnk` 与
   `launcher\` 下两个自启源 `.lnk`、从 `default-config.ps1` 推导 `defaults.json`、
   用模板 + 本机探测生成 `DshLauncherDaemon_Config.ps1`、跑完整体检）。
4. **收尾**：写 `%APPDATA%\DshLauncher\install.json`
   （`installRoot` / `version` / `components` / `installedAt`）。
5. **插件**：勾选 `plugins` 时，额外提示用户执行
   `dsh plugin add "<installRoot>\plugins\dsh-get-token-url"`
   （插件需要注册进 DSH 才能生效，这是 DSH 侧的行为，安装器不代劳）。

### 7.3 卸载（`uninstall.exe`）

沿用 `scripts/Uninstall.ps1` 现有的三段式，逐项询问、默认全「否」：

| 段 | 内容 | 新增 |
|---|---|---|
| [1] 安装数据 | `%LOCALAPPDATA%\DshConfigHost`（WebView2 缓存，可再生）、启动文件夹里的两个自启 `.lnk`、遗留 `HKCU\Software\Classes\dshlauncher` | — |
| [2] 安装目录内容 | 清空安装根目录内容，需手输确认词 | `_backup\` 已移出安装根，故不再有「保留 `_backup`」这一条 |
| [3] 用户数据 | **数据目录（配置 + token + defaults + install.json + `_backup\`）** | ← 本次新增，对应用户诉求 |

**「是否同步清理 APPDATA」= 第 [3] 段的默认「否」询问**，用户说 yes 才删。

### 7.4 修复（fixed）

「修复」= 重跑一次安装向导的覆盖安装 + 收尾初始化（重建 `.lnk`、重建 `defaults.json`、
体检并报告）。**不做整体配置重置**——那是 `Fixed.cmd` 的既有职责
（它是唯一会整体覆盖 `DshLauncherDaemon_Config.ps1` 的入口，且先备份），保持不变。

### 7.5 旧版本迁移

检测到**旧布局**时（旧布局有两种形态：发布副本 `<Root>\DshLauncher\DshLauncher.exe` +
`<Root>\autostart\`；开发树 `<Root>\DshLauncher\dist\DshLauncher.exe`），
执行迁移。

**迁移在 PS 层执行，不在 Inno 的 `[Code]` 里**（保持业务逻辑单一）。
Inno 检测到旧布局后，执行 `{tmp}\Migrate.ps1 -Root <oldRoot>`（该脚本也内嵌进安装包）。

迁移步骤：

1. 备份旧安装根到 `<oldRoot>\..\<name>.bak-<timestamp>`。
2. 把 `DshLauncherDaemon_Config.ps1` / `DshLauncher.json` / `token.json` 迁到数据目录。
3. **按键合并**，不整体覆盖：新增 `_Common.ps1` 的 `Merge-ConfigFromOld` 函数——
   以模板为骨架，对每个 `CONFIG_*` 键：旧文件里**有**该键 → 保留旧值；
   旧文件里**没有** → 用模板值；模板里是 `__DETECT_*__` 占位符且旧文件没有该键 →
   用本机探测结果补齐；探测不到 → 保留占位符并报 WARN。
   托盘 JSON 同理：`openMode` / `edgeAppId` / `webPort` 保留旧值，
   `daemonExe` 改写成新布局的相对路径。
4. 按新布局摆放程序文件。
5. 写 `install.json`。

迁移失败时**保留旧目录不动**并明确报错，不做半吊子迁移。

---

## 8. 需要修改的代码点

按「谁拥有路径知识」分组。所有「找文件」的地方一律改成**候选列表 + 取第一个存在的**。

### 8.0 新增的公共路径解析

三个组件都要「找安装根 / 找数据目录」。语言不同（PS / C# 5 / C# 8），
但规则相同（R1 / §5.7）。为避免三份实现漂移：

- **PowerShell 侧**：`_Common.ps1` 的 `Get-InstallRoot` / `Get-DataDir`（唯一实现）。
- **C# 侧**：托盘（C# 5 / .NET 4.0）与 ConfigHost（.NET 8）各自实现一份
  `PathResolver`（各约 40 行）。**接受这份重复**——两个项目的语言版本、目标框架、
  可用 API 完全不同，强行共享要么引入进程间调用，要么降级其中一个。
  规则只有两条，写两遍比造一套跨进程机制便宜。
  重复风险用**测试**兜住：两边的规则写在同一份 `docs/path-rules.md` 里，
  各自有对应的单元测试。

### 8.1 daemon（`src/daemon/DshLauncherDaemon.ps1`）

| 位置 | 改成 |
|---|---|
| `:46` `$script:CONFIG_FILE` | 数据目录下的 `DshLauncherDaemon_Config.ps1`（§5.7 规则） |
| `:102` `$script:LOG_DIR` | `<安装根>\log\`（`APP_DIR` 的上一级） |
| `:18-28` `$script:APP_DIR` | 保持不变（它已经是可靠的 exe 位置来源） |
| `:10` `$script:DAEMON_VERSION` | 由构建注入（§6） |

### 8.2 托盘（`src/launcher/Tray/`）

| 位置 | 改成 |
|---|---|
| `TrayConfig.cs:422` `BuildCandidatePaths` | 候选表加入**数据目录**下的 `DshLauncher.json`（排第一），保留原有 3 级目录候选作为旧布局回退 |
| `TrayConfig.cs:461` `GetDefaultDaemonDirectory` | 统一为：安装根 = exe 目录的上一级；daemon = `<安装根>\daemon`；旧布局候选垫底 |
| `TrayConfig.cs:351` `_logDirectory` | 安装根 `log\`，不再挂在 daemon 目录下 |
| `TrayConfig.cs:104` `DshHome` | 配置 ps1 路径跟随新的候选表 |
| `TrayConfig.cs:248-315` `RefreshPortFromDaemonConfig` | **同样要改**：它现在从 `_daemonDirectory` 找配置 ps1，而配置已在数据目录 |
| `TrayConfig.cs:806-824` `BuildJson` | `daemonExe` 写**相对安装根**的相对路径 |
| `ConfigPageLauncher.cs:19,31` | `HostDirName = "ConfigHost"` → `"confighost"`；路径 `<installRoot>\confighost\DshConfigHost.exe` |
| `ContextMenuBuilder.cs:802` | 现在把 `cfg.DaemonDirectory` 当 installRoot 传下去 —— 新布局下那会变成 `<root>\daemon`，必须改传**真正的安装根** |
| **新增** 快捷方式自愈 | 托盘启动时校验并重建 4 个 `.lnk`（§5.6） |

### 8.3 ConfigHost（`src/confighost/`）

| 位置 | 改成 |
|---|---|
| `AppEnv.cs:27` `ConfigFile` | 数据目录下的 `DshLauncherDaemon_Config.ps1`（§5.7 规则） |
| `AppEnv.cs:28` `DaemonExe` | `<安装根>\daemon\DshLauncherDaemon.exe` |
| `AppEnv.cs:29` `AutostartSrcDir` | `<安装根>\launcher` |
| `AppEnv.cs:31` `DefaultsPath` | 数据目录下的 `defaults.json` |
| `HostBridge.cs:371` `JsonConfigPath` | 数据目录下的 `DshLauncher.json` |
| `HostBridge.cs:427` | daemon 回退路径 → `<安装根>\daemon\DshLauncherDaemon.exe` |
| `HostBridge.cs:194` `_backup` | `<安装根>\_backup` → 数据目录下的 `_backup\` |
| `Program.cs:236-256` `ReadPort` | 靠「向上找名为 ConfigHost 的目录」反推安装根 —— 新布局下目录名是 `confighost`，且配置已在数据目录。改为直接读 `AppEnv.ConfigFile` |

### 8.4 脚本层（`scripts/`）

| 文件 | 改动 |
|---|---|
| `_Common.ps1:109-134` `Get-Layout` | 换新布局；新增 `Get-DataDir`（§5.7 规则）；新增按组件的存在性判断 |
| `_Common.ps1` `Write-JsonConfig:200-226` | `daemonExe` 改写相对路径；`openMode` / `edgeAppId` 仍必须原样保留 |
| `_Common.ps1` `Test-InstallIntegrity:669-854` | 按**已安装组件**决定检查项；缺组件记 INFO 而非 FAIL（R3） |
| `_Common.ps1` | 新增 `Merge-ConfigFromOld`（§7.5 步骤 3） |
| `Install.ps1` | 新增 `-DataDir` 参数（§5.7）；其余适配新路径 |
| `Fixed.ps1` / `Initialization.ps1` | 适配新路径；`Initialization` 收敛为「只重建 `.lnk` + 体检」 |
| `Uninstall.ps1` | 第 [3] 段改为清**数据目录**（可选，默认否） |
| `Sync-Release.ps1` | **退休**，由 `build/Build-Release.ps1` 取代 |
| 4 个 `.cmd` | 从仓库根移入 `scripts\`，路径改 `%~dp0X.ps1` |
| **新增** `Migrate.ps1` | 旧布局迁移（§7.5） |

### 8.5 新增文件

| 文件 | 作用 |
|---|---|
| `build/components.json` | 组件清单（唯一真相） |
| `build/Check-Toolchain.ps1` | 前置检查：`dotnet` / `csc` / `ps2exe` 模块 / `tools\innosetup\ISCC.exe` |
| `build/Build-Release.ps1` | 组装发行布局 / 生成 `.iss` / 调用 `iscc` / 注入版本号 |
| `build/installer/DshLauncher.iss` | Inno 脚本（生成物 + 手写 `[Code]` / `[CustomMessages]`） |
| `src/daemon/build.cmd` | daemon 的 PS2EXE 编译脚本（当前只有 README 里的手工命令） |
| `src/uninstaller/` | `uninstall.exe` 的 C# 载体（.NET 8 单文件自包含，内嵌两个 ps1） |
| `scripts/Migrate.ps1` | 旧布局迁移 |
| `docs/path-rules.md` | R1 / R2 / 数据目录规则的成文表述（C# 两处实现的依据） |

### 8.6 不改

`Tray/` 其余文件、`ConfigHost/wwwroot/*`、`ConfigHost/src/` 其余文件
（`ConfigEditor.cs` / `EdgeAppDetector.cs` / `FolderTarget.cs` / `RestartFlow.cs` /
`SelfTest.cs` / `HostWindow.cs` / `DaemonController.cs` 的业务逻辑）、
daemon 主循环、`plugins/` 本体。

> 注：`SelfTest.cs` 会引用 `AppEnv.InstallRoot` 做断言，需随 §8.3 的路径变更同步更新断言值
> （属「跟随改动」，非行为变更）。

---

## 9. 风险

| 风险 | 影响 | 缓解 |
|---|---|---|
| **改源码 ≠ 生效**：三个二进制分别由 PS2EXE / `csc.exe` / `dotnet publish` 产出 | 改了 daemon 的路径逻辑却没重编译 EXE，装出来还是旧行为，且**极易骗过自己** | 每个批次以**重编译后的二进制**验收；daemon 批次的验收清单里明确列出「重编译 + 重新组装 dev 树 + 跑一遍」 |
| **Inno Setup 本机未安装** | B3 无法开始 | B0 先装到 `tools\innosetup\`（不入 git）；`Check-Toolchain.ps1` 检查并给出安装命令。**不阻塞 B0–B2** |
| **PS2EXE 版本与文档不符**（本机 1.0.17 已注册模块，文档写 1.0.18 源码包） | 按旧文档找不到模块 | B1 实测 `Import-Module ps2exe` + `Invoke-PS2EXE` 能编出 exe；同步更新 README 与 `.gitignore`（B4） |
| 组件可选 → 到处要判空 | 漏判一处就是运行时崩溃或满屏报错 | R3 写成规则；`Test-InstallIntegrity` 与托盘菜单项统一按「组件入口文件是否存在」判定 |
| `uninstall.exe` 自删问题 | 卸载器删不掉自己所在的安装根 | 载体启动时先复制自身到 `%TEMP%` 再从副本运行（§4.2） |
| 卸载时 PS 脚本的 `$PSScriptRoot` 不是安装根 | 脚本会算错根目录 | 载体显式传 `-Root "<installRoot>"`；`Uninstall.ps1` 已有 `-Root` 参数 |
| Inno 的 `[Code]` Pascal 逻辑出错 | 安装器行为诡异 | `[Code]` 只做三态检测与跳转，不承担业务逻辑；业务逻辑全在 PS |
| 旧配置迁移丢失用户自定义值 | 违反反目标 | `Merge-ConfigFromOld` 按键合并，只补齐不覆盖；迁移前强制备份；§7.5 写明验收点 |
| 目录重命名引发大量路径引用失效 | 编译不过 / 运行时找不到资源 | 单独作为一个批次（B1），先做纯重命名并保证三套构建全绿，再做行为改动（B2） |
| C# 路径解析写了两遍（托盘 C# 5 / ConfigHost C# 8） | 两边规则漂移 | 规则写进 `docs/path-rules.md`；两边各有单元测试；同一批次内完成 |
| 「只有一种布局」使 dev 循环多一步 | 开发时改完要重建对应组件 | 各组件 `build.cmd` **直接输出到 dev 树**，只跑改动的那个组件（§6.1），不是完整构建 |

---

## 10. 分期

每个批次独立可验收、独立可回滚。

| 批次 | 内容 | 验收 |
|---|---|---|
| **B0 基线与工具链** | 建 `build/components.json`；`Check-Toolchain.ps1`；装 Inno Setup 到 `tools\innosetup\`；`Build-Release.ps1` 产出等价于现有发布包的目录；实测 PS2EXE 模块可用 | 新旧发布包文件清单逐项可比；工具链检查脚本能准确报出缺什么；PS2EXE 能编出 exe |
| **B1 目录重命名** | `DshLauncher\`→`src\launcher\`，`ConfigHost\`→`src\confighost\`，新增 `src\daemon\build.cmd`；4 个 `.cmd` 移入 `scripts\`；三套构建全绿，产物输出到 `dist\dev-install\` | `csc` / `dotnet publish` / PS2EXE 三条链各自产出可运行文件，且落在 dev 树正确位置 |
| **B2 路径规则** | 落地 R1/R2/R3 与 §5.7 数据目录规则：§8.1–8.4 全部改动；**不引入 Inno**；`Install.ps1 -DataDir` 支持 dev 初始化 | dev 树跑通；**把整个 dev 树复制到别处后仍可用**（核心验收点）；**dev 跑完不碰真机 `%APPDATA%`**（核心验收点）；托盘菜单在缺 confighost / 缺 daemon 时正确降级 |
| **B3 安装器** | `Build-Release.ps1` 生成 `.iss`；`iscc` 编译 `Install.exe`（三态检测 + 组件页 + 内嵌 ps1 执行）；.NET 8 载体编译 `uninstall.exe`；`Migrate.ps1`；`install.json` 读写 | 在一台干净机器上：全新安装 → 勾选/不勾选 plugins → 修复 → 卸载（保留 APPDATA / 清理 APPDATA 两种）→ 从别处再启动 `Install.exe` 能识别既有安装 |
| **B4 收尾** | 退休 `Sync-Release.ps1` 与 `dsh-web-launcher-daemon\` 发布副本；清理 61 MB zip 与 `_ps2exe_dl` 相关文档/`.gitignore`；更新 README | 仓库根目录只剩源码与 `build/`；README 与实际布局一致 |

---

## 11. 留给实现者的部分

以下由实现者自行决定，不影响设计：

- `[Code]` 段的具体 Pascal 写法与自定义页布局。
- `components.json` 的字段命名细节（只要 `Build-Release.ps1` 与生成器一致）。
- `DSH_LAUNCHER_DATA` 逃生舱的确切名字与优先级位置（本文已定：优先于两条默认规则）。
- Inno 目录页默认值的最终选择（本文建议 `%LOCALAPPDATA%\Programs\DshLauncher`）。
- 各候选路径的**排列顺序**在 `TrayConfig.cs` 里的最终形态（原则：数据目录优先，旧布局垫底）。
- 体检项在组件缺失时用 INFO 还是 WARN。
- 托盘快捷方式自愈用 COM late binding 的具体写法（reflection 或 `dynamic`）。
- `uninstall.exe` 载体的项目组织与临时目录命名。
- `src/uninstaller/` 目标框架跟随 ConfigHost（`net8.0-windows`）。
- dev 树 `data\` 目录里 `install.json` 的字段是否额外记 `"kind": "dev"`（用于托盘显示 dev 标识）。

## 12. 已定、不要再讨论的部分

- 用户数据位置：发行版 `%APPDATA%\DshLauncher\`；dev 树 `<root>\data\`（§4.1 / §5.7）
- **数据隔离靠「安装根下有没有 data\install.json」，不靠环境变量**（§5.7）
- 安装器：Inno Setup 6 + 自研 `uninstall.exe`（§4.2）
- Inno Setup 装在工作区 `tools\innosetup\`（不入 git）
- 装后初始化由内嵌的 PowerShell 执行，Inno `[Code]` 只做三态检测（§4.2）
- 源码树 ↔ 安装版：manifest 驱动组装，且**只有一种安装布局**（§4.3 / §5.5）
- dev 树由各组件 `build.cmd` 直接产出，dev 初始化复用 `Install.ps1 -DataDir`（§6.1）
- 三条路径规则 R1/R2/R3（§5.4）
- 快捷方式自愈由托盘负责（§5.6）
- 组件划分：launcher / confighost / daemon / plugins，四个都可勾选，前三个默认勾选（§6）
- 卸载时可选清理数据目录（§7.3）
- 版本号唯一来源：`components.json`（§6）
