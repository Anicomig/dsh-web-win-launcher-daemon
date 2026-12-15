# DSH Web Launcher Daemon（Windows）

[中文](README.md) | [English](README.en.md)

一个 Windows 上的守护进程 + 托盘程序，负责让
[DeepSeek Harness](https://github.com/deepseek-ai/dsh) 的 `dsh web` 网页界面
保持运行。**按用户安装（per-user），不申请管理员权限**，日常操作全在托盘右键菜单里。

- **守护进程**（`daemon\DshLauncherDaemon.exe`，约 58 KB，PS2EXE 编译）——静默看护
  `node "<dsh>\lib\bin.js" web …`：崩溃自动重启、抓取就绪标记行写日志、
  全程无控制台窗口。
- **托盘**（`launcher\DshLauncher.exe`，约 119 KB，csc 编译）——WinForms 托盘图标，
  暗色圆角右键菜单：打开网页（默认浏览器或 Edge 网页应用）、启停守护进程、
  启动/重启/关闭 dsh web、打开 log 目录、打开配置窗口、退出。
- **配置窗口**（`confighost\DshConfigHost.exe`，自包含单文件约 60 MB）——
  WebView2 本地窗口，读写守护进程的 `.ps1` 配置、切换打开方式、管理两个
  开机自启开关。

> **安装根可以随便移动。** 快捷方式里存的是绝对路径，所以托盘每次启动都会
> 校验并重建那 4 个 `.lnk`——复制/改名之后重新启动一次托盘即可，不需要跑任何修复脚本。
> 也可以重新运行安装根里的 `Install.exe` 走一遍「修复」。

## Windows 前提条件

- **Windows 10（1803 及以上）或 Windows 11**。Win11 开箱即用；Win10 可能
  需要补装下面两项。
- **Microsoft Edge WebView2 Runtime**。Win11 与多数 Win10 1803+ 已内置；
  缺失时配置窗口会给出可读提示而不是崩溃。下载页：
  <https://developer.microsoft.com/microsoft-edge/webview2/>
  （Evergreen Standalone Installer，约 110 MB，按用户安装）。
- **[Node.js](https://nodejs.org/) ≥ 18**。`dsh web` 本身是 Node 程序。
  `node` 需在 `PATH` 里，**或者**在配置窗口的「路径 → Node 可执行」里指全路径。
- **通过 npm 安装的 [`dsh`](https://github.com/deepseek-ai/dsh)**——被看护的
  对象就是它：
  ```cmd
  npm install -g @deepseek-ai/dsh
  ```
  安装程序的初始化步骤会自动找到
  `<npm 全局根>\node_modules\@deepseek-ai\dsh\lib\bin.js`。

> 全程不申请管理员权限、不写 HKLM、不注册任何 URL 协议。
> 两个开机自启快捷方式只放在**当前用户**的启动文件夹里。

## 安装与首次使用

1. **运行 `Install.exe`**（Inno 安装向导）。默认装到
   `%LOCALAPPDATA%\Programs\DshLauncher`，可以改到任意位置；**不需要管理员权限**。
2. **选择组件**（「标准 / 完整 / 自定义」三档，也可以逐个勾）：

   | 组件 | 装出来是什么 | 默认勾选 |
   |---|---|---|
   | 启动托盘 | `launcher\`：`DshLauncher.exe` + `LaunchDshLauncherDaemon.vbs` | 是 |
   | 配置窗口 | `confighost\`：`DshConfigHost.exe` + 6 个 dll + `wwwroot\` + `default-config.ps1` | 是 |
   | 守护进程 | `daemon\`：`DshLauncherDaemon.exe` | 是 |
   | DSH 插件 | `plugins\dsh-get-token-url\` | 否（「完整安装」才带上） |

   没勾的组件在安装根里**完全不落盘**，托盘和配置窗口会按「组件未安装」降级，
   不会反复报错。
3. 装完会**自动执行初始化**：按默认模板生成用户数据、重建快捷方式、
   探测本机 `node.exe` / `dsh` CLI / `~\.dsh` / `Documents\workspace`、
   跑一遍完整数据体检。失败时安装器会给出可读错误并以非零退出码结束。
4. **双击安装根里的 `DshLauncher.lnk`** 启动托盘（或从开始菜单「启动托盘」）。
   图标出现在通知区（可能在折叠的 `^` 里），右键就是菜单。
5. **托盘右键 →「启动后台 Daemon」**。守护进程静默启动；几秒后
   **右键 →「打开网页 (3080)」**就会在默认浏览器里打开 DSH 网页界面。

> 第一次打开网页时页面会要求登录——那是 `dsh web` 自己的认证，与本守护进程无关。
> 登录一次之后就会记住。
>
> 安装根里还有一个 `Install.exe` 副本：再运行它就是「修复 / 重装」，它会认出
> 已有安装并问你要修到原目录、全新安装，还是先卸载。

### 安装根长什么样

```
<安装根>\
├─ launcher\    DshLauncher.exe + LaunchDshLauncherDaemon.vbs
├─ confighost\  DshConfigHost.exe + 6 个 dll + wwwroot\ + default-config.ps1
├─ daemon\      DshLauncherDaemon.exe（+ 源码 .ps1 副本）
├─ plugins\     dsh-get-token-url\        ← 可选组件
├─ log\         dsh_daemon_*.log / web_*.log
├─ DshLauncher.lnk          双击启动托盘
├─ DshLauncherDaemon.lnk    双击启动守护进程
├─ Install.exe              再运行 = 修复 / 重装
└─ uninstall.exe            卸载
```

安装根里**没有** `scripts\`（脚本由安装包内嵌，装完从临时目录执行后即删）、
**没有** `data\`、**没有** `_backup\`——用户数据全在下面的数据目录。

### 日志在哪

`log\` 根下是**当前版本**的日志，守护进程只往这里写：

| 文件 | 内容 |
|---|---|
| `dsh_daemon_<时间戳>.log` | 守护进程状态切换、重启事件、退避与错误 |
| `web_<时间戳>.log` | dsh web（node）的标准输出 |
| `日志说明.txt` | 上面这些命名的说明 |

**旧版本的日志归档到子目录** `log\Legacy_Logs_<版本区间>\`（例如
`Legacy_Logs_0.1.0-0.3.0\`），别把它们平铺回 `log\` 根目录——托盘靠扫
`web_*.log` 里 `dsh web: http://...?token=...` 那一行来拿当前进程的令牌，
而它取文件用的是 `Directory.GetFiles(logDir, "web_*.log")`，**不递归**。
平铺的话托盘会把旧日志当候选，拿到一个早已失效的 token（token 每次 dsh
重启都会轮换）。放在子目录里就一定扫不到。

整个 `log\` 目录删掉不影响任何功能，守护进程会自己重建。

### 用户数据在哪

`%APPDATA%\DshLauncher\`（**不在安装根里**）：

| 文件 | 是什么 |
|---|---|
| `DshLauncherDaemon_Config.ps1` | 守护进程的运行时配置（端口、`NODE_EXE`、`DSH_HOME` 等机器相关路径） |
| `DshLauncher.json` | 托盘配置：`daemonExe`（相对安装根）、`webPort`、`openMode`、`edgeAppId` |
| `defaults.json` | 配置窗口「恢复默认」用的本机建议值 |
| `install.json` | 安装记录：`installRoot` / `version` / `components` / `installedAt` |
| `_backup\` | 配置被整体重置前的备份 |

数据目录不随安装目录走，所以**卸载后它默认还在**——卸载器第 3 段会问你要不要
一起删掉（见下文「卸载」）。

## 入口：安装器、卸载器与源码树里的脚本

发行版里只有两个入口：`Install.exe` 与 `uninstall.exe`。

源码树里的四个 `.cmd` 现在都在 `scripts\` 下，是给开发/本地验证用的薄包装
（纯 ASCII，避免批处理按控制台代码页解析中文出问题），真正的逻辑是同目录的 `.ps1`：

| 脚本 | 什么时候用 | 会不会改 `DshLauncherDaemon_Config.ps1`？ |
|---|---|---|
| **`scripts\Install.cmd`** | 新机器 / 新用户 / 想校验环境（等价于安装器做的那一步初始化） | **不会**（仅当配置文件不存在时按模板生成一份） |
| **`scripts\Initialization.cmd`** | 把安装文件夹移动或改名之后（发行版靠托盘自愈，一般用不到） | **不会** |
| **`scripts\uninstall.cmd`** | 从源码树卸载；发行版请用 `uninstall.exe` | 第 3 段删除它 |
| **`scripts\Fixed.cmd`** | 修复被改坏的数据；唯一会整体重置配置的入口 | **会**（动手前先备份） |

改配置只有两条路：直接编辑 `DshLauncherDaemon_Config.ps1`，或在 ConfigHost
窗口里改。`Install` 与 `Initialization` 绝不会悄悄覆盖你的配置。

> 卸载器 `uninstall.exe` 把 `scripts\Uninstall.ps1` + `_Common.ps1` 按原字节内嵌，
> 所以卸载逻辑只有一份实现，仓库里的脚本和装出来的卸载器不会分叉。

## 打开方式：网页 / Edge 网页应用

托盘那个菜单项有两种形态，由配置窗口「运行参数 → 打开方式」决定：

| 托盘菜单项 | 行为 |
|---|---|
| `打开网页 (3080)` | 用系统默认浏览器打开 `http://127.0.0.1:<端口>/` |
| `打开网页应用 (3080)` | 用已安装的 Edge 网页应用开独立窗口（`msedge --app-id=<id>`，无地址栏，像桌面应用） |

托盘图标**左键单击**就是这个动作（与右键菜单第一项完全一样）：
`browser` 开默认浏览器，`app` 开 Edge 网页应用。单击立即生效，
切换打开方式后下一次左键即生效，不需要重启托盘。

**切换即生效，不需要点保存**——这一项存在 `%APPDATA%\DshLauncher\DshLauncher.json` 里
（不在 `.ps1` 配置里），托盘每次右键都重新读该文件，所以菜单文本跟着变、
不用重启托盘。

选「Edge 网页应用」时窗口会读 Edge 的会话数据来定位 app-id（**只读**、共享
方式加锁，绝不碰 Cookie、历史、登录状态、书签）。检测不到通常是因为那个应用
还没「打开过」——窗口会给出三步引导：打开网址 → ⋮ 菜单 → 「将此站点作为应用
安装」→ 打开一次 → 回来点「重新检测」。

### 复制 / 打开带 token 的地址

裸地址 `http://127.0.0.1:3080/` 在没有会话 cookie 的机器上会返回 **401**。真正能
直接进去的是带 token 的地址。托盘那个菜单项悬浮就会展开子菜单：

| 配置 | 父项 | 子项 |
|---|---|---|
| 默认浏览器 | `打开网页 (3080)` | `复制 localhost/token`、`localhost:3080` |
| Edge 网页应用 | `打开网页应用 (3080)` | `打开网页`、`复制 localhost/token`、`localhost:3080` |

- 点父项仍是原来的行为（浏览器 / 网页应用）
- `复制 localhost/token` 把带 token 的完整地址放进剪贴板
- `打开网页` 只在网页应用模式下出现：PWA 窗口**无法**被指向任意 URL，cookie 过期后
  窗口会空白，用这一项走浏览器重新登录一次即可
- **取不到有效 token 时，带 token 的项会隐藏**（不是置灰）

token 从哪来？见下一节。

## DSH 插件：dsh-get-token-url

`dsh web` 的 token 由进程内 `randomBytes` 生成，**不落盘、不进环境变量**，重启就换。
要让托盘知道「现在这个 token 是什么」，靠的是插件
[**dsh-get-token-url**](https://github.com/Anicomig/dsh-get-token-url) —— 它跑在 DSH 进程
内部，按需向宿主的 `webserver/entry-url` 事件**现场取**一个永远新鲜的地址。

| 项 | 说明 |
|---|---|
| 插件页名称 | **Get Token URL** |
| 独立仓库 | <https://github.com/Anicomig/dsh-get-token-url> |
| npm 包 | [`dsh-get-token-url`](https://www.npmjs.com/package/dsh-get-token-url) |
| 路由 | `GET /local-bridge/auth`（仅 loopback，需回传每次启动的共享密钥） |
| 现成客户端 | [`clients/`](https://github.com/Anicomig/dsh-get-token-url/tree/main/clients) —— sh / Python / Node / PowerShell / C# 五份，给别的程序取 token 或 cookie |
| 装不装 | **推荐装**。不装也能用，托盘会回退到读捕获日志（可能拿到过期 token） |
| 需要 DSH | **0.3.0+**（`engines.dsh: ">=0.3.0-rc.1"`） |

### 安装

**推荐从 npm 装** —— 拿的是经过发布的打包产物，不依赖 Git 仓库可达：

```bash
dsh plugin --profile web add dsh-get-token-url
```

或 **插件 → 添加插件**，输入：

```
dsh-get-token-url
```

想装**未发布的开发版**时用 GitHub 源：

```bash
dsh plugin --profile web add github:Anicomig/dsh-get-token-url
```

装完**完整重启 DSH 进程**（不是重载配置）。

> 这行地址**不需要** `#path:` 之类的后缀。插件是独立仓库，仓库根就是插件包本身。
> （插件原先作为子目录放在本仓库里时需要 `#path:`，但那个形式有个隐患：pnpm 写
> 依赖时会把 `#path:` 丢掉，之后任何一次插件装卸触发依赖重解析，都会装错目录。
> 详见 [`plugins/README.md`](plugins/README.md)。）

也可以装本地副本：如果你在安装时勾了「DSH 插件」组件，插件文件就在
`<安装根>\plugins\dsh-get-token-url\`：

```bash
dsh plugin --profile web add "<安装根>/plugins/dsh-get-token-url"
```

或 GUI：**插件 → 添加插件 → 选择本地目录**。
（没勾那个组件时安装根里没有 `plugins\`，用上面的 npm 包名即可。）

### 从源码本地安装与构建

插件有独立的仓库，想自己改或离线装：

```bash
git clone https://github.com/Anicomig/dsh-get-token-url.git
cd dsh-get-token-url
pnpm install        # 只为跑测试；插件本身零运行时依赖
pnpm test           # 36 通过 / 2 项 POSIX 权限断言在 Windows 上跳过
dsh plugin --profile web add "D:/path/to/dsh-get-token-url"
```

插件**没有 build 步骤** —— 纯 JavaScript，`lib/index.js` 就是运行入口。

本仓库里的 `plugins/dsh-get-token-url/` 是该仓库的 **git submodule**。克隆本仓库时
用 `git clone --recurse-submodules`，否则那个目录是空的（`build\Build-Release.ps1`
在 submodule 未初始化时会跳过插件并打一行 WARN，安装包照样能出）。

> 已知限制：`$DSH_HOME/local-bridge.secret` 是全局唯一的，多实例同时跑时只有最后启动
> 的那个桥接可用，其它会 403 并回退到日志。详见插件自己的 README。

## 配置窗口

`confighost\DshConfigHost.exe` 是一个暗色单窗口编辑器，对应
`%APPDATA%\DshLauncher\DshLauncherDaemon_Config.ps1` 里的五个分组：

- **运行参数** —— 端口、监听地址、profile、`dsh` 追加参数、打开方式
- **路径** —— `node.exe`、`dsh` CLI、DSH 家目录、工作目录
- **检测与超时** —— 5 个轮询间隔与超时参数
- **开机启动** —— 守护进程 / 托盘两个开关（徽标显示启动文件夹的**真实状态**，不是缓存标记）
- **环境信息** —— 只读的排障信息

路径字段填完就地校验（绿勾 / 红叉）。「保存并重启」一步完成写文件 + 重启守护
进程——因为配置只在守护进程启动时读取一次。

完整说明见 [`docs/config-host.md`](docs/config-host.md)。

## 开机自启

配置窗口「开机启动」里有两个独立开关：

- **后台守护进程** —— 把 `launcher\LaunchDshLauncherDaemon.lnk` 复制到
  `%APPDATA%\Microsoft\Windows\Start Menu\Programs\Startup`。该快捷方式指向
  `launcher\LaunchDshLauncherDaemon.vbs`，静默拉起 `daemon\DshLauncherDaemon.exe`：
  无窗口、无控制台、成功失败都不弹框。
- **托盘程序** —— 把 `launcher\LaunchDshLauncher.lnk`（直接指向
  `launcher\DshLauncher.exe`）复制到同一个启动文件夹。

关掉开关就是把对应文件删掉，然后重新读目录状态。
安装/初始化对启动文件夹的处理是**「已有才覆盖，没有绝不新增」**——
是否开机自启完全由你决定，安装器不会替你加。

## 卸载

运行安装根里的 **`uninstall.exe`**（也可以从「设置 → 应用 / 程序和功能」卸载）。
它会开一个**控制台窗口**（不是图形向导），三段逐个问，默认全是「不」。

**开始前：它先请你退出，而不是让你自己去关。** 托盘与守护进程都监听一个
命名事件（`Local\DshLauncher.<组件>.Exit.<安装根哈希>`），卸载器 `Set` 一下
它们就自己退出——日志写得完整，不用强杀。10 秒没响应才 `Stop-Process -Force`
兜底（`-NoKillRunning` 可关掉强杀）。**`node.exe` 一律不碰**：dsh web 的
启停是托盘菜单里的事，由你自己决定。

1. **安装数据**（写到文件夹之外的）：`%LOCALAPPDATA%\DshConfigHost\` 的
   WebView2 缓存（可再生，不含配置）、启动文件夹里那两个自启 `.lnk`、
   **开始菜单与桌面上目标指向本安装目录的快捷方式**（按 `TargetPath` 判定，
   组里若还有别人的图标就保留）、「程序和功能」里指向本次安装根的那条记录、
   以及很老的版本遗留的 `HKCU\Software\Classes\dshlauncher` 键。
2. **安装目录**内容：清空本文件夹；需要额外输入确认词。清空后**连安装根目录
   本身也删掉**，不会留下一个空壳。
3. **用户数据**：整个 `%APPDATA%\DshLauncher\` 目录（配置、托盘 JSON、defaults、
   install.json、`_backup\`）。**这一步是可选的**——答「否」就原样保留，下次装回来还能接着用。

**如果 `dsh web` 还在跑，`log\` 这次删不掉。** 守护进程用
`-RedirectStandardOutput` 把 node 的 stdout 写进 `<安装根>\log\web_*.log`，
句柄由 node 继承；守护进程退出后句柄仍在 node 手里。卸载器不会替你杀 node，
所以会明确告诉你：「先在托盘菜单里点「关闭 dsh web」，再重新运行一次卸载」。

卸载器会先把自身拷到临时目录再干活（否则删不掉正在运行的自己），
临时文件用完自动清理。

## 源码布局

```
src\launcher\     托盘 C#（Program.cs、Tray\、Properties\、DshLauncher.csproj、build.cmd、tests\）
src\confighost\   配置窗口 C#（*.cs、ConfigHost.csproj、wwwroot\、default-config.ps1、tests\、build.cmd）
src\daemon\       守护进程源码 DshLauncherDaemon.ps1 + build.cmd
src\shared\       PathResolver.cs（托盘与配置窗口共用的 C# 路径解析）
                  ExitSignalName.cs（礼貌退出事件名派生，C# 与 PS 共用同一算法）
src\tools\        pathprobe\（路径探针）+ test-page-logic.mjs（页面纯逻辑测试）
src\uninstaller\  uninstall.exe 的 C# 载体（.NET 8 单文件，内嵌两个 ps1）
scripts\          Install / Fixed / Initialization / Uninstall / Migrate / _Common.ps1
                  + 四个 .cmd 包装 + tests\（Run-Tests.ps1 等）
build\            version.json（版本号唯一真相）、components.json（组件清单）、
                  Build-Release.ps1、Bump-Version.ps1、Check-Toolchain.ps1、
                  installer\（生成的 .iss + 两个手写片段）
plugins\          dsh-get-token-url（git submodule）
assets\           托盘图标 *.ico
docs\             使用文档；docs\archive\ 是已废弃的旧方案（不是当前实现）
dist\             构建产物（gitignored）：dev-install\、release\、installer\Install.exe
tools\            第三方工具链（gitignored），例如 innosetup\
releases\         本地归档的旧发布 zip（gitignored）
```

跑页面逻辑测试（16 条断言，无需构建）：

```cmd
node --test src\tools\test-page-logic.mjs
```

## 从源码重新编译

三个组件各自有 `build.cmd`，产物一律落到 `dist\dev-install\<组件>\`
（与发行树同构的 dev 树）：

| 产物 | 命令 | 需要 |
|---|---|---|
| 托盘（`DshLauncher.exe`） | `src\launcher\build.cmd` | 无额外依赖——用系统自带 `csc.exe`；图标取自 `..\..\assets\` |
| 配置窗口（`DshConfigHost.exe`） | `src\confighost\build.cmd` | .NET SDK（实测 10.0.401） |
| 守护进程（`DshLauncherDaemon.exe`） | `src\daemon\build.cmd` | PS2EXE 模块（`Install-Module ps2exe`）；编完自动 `icacls … /setintegritylevel Medium` |

有了 dev 树之后，**一条命令产出安装包**：

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File build\Build-Release.ps1
```

它按 `build\components.json` 组装发行树（`dist\release\`）、生成
`build\installer\DshLauncher.iss`、调用 `tools\innosetup\ISCC.exe`，
最后产出 **`dist\installer\Install.exe`**。版本号的唯一来源是
`build\version.json` 的 `version`（`-Version` 可临时覆盖）。

常用开关：`-Out <目录>`、`-Version <v>`、`-SkipPlugins`、
`-EmitIssOnly`（只重新生成 `.iss`）、`-CheckIss`（校验仓库里的 `.iss` 与生成结果逐字节一致）。
构建前可以先跑 `build\Check-Toolchain.ps1` 检查 dotnet / csc / ps2exe / iscc /
仓库完整性级别 / `uninstall.exe` 是否过期。

### 改版本号

版本号只写在 `build\version.json` 一处。改用这个脚本，别手动改：

```powershell
# 只改 version.json，并打印后续要跑的命令
powershell -NoProfile -ExecutionPolicy Bypass -File build\Bump-Version.ps1 -Version 0.5.0

# 改完直接跑完四条构建链（三个组件 + 安装包）
powershell -NoProfile -ExecutionPolicy Bypass -File build\Bump-Version.ps1 -Version 0.5.0 -Build
```

它会顺带同步 `AGENTS.md` 与 `README.md` 里那句「当前版本」，并在最后**回读四个
产物的 FileVersion 逐个核对**——版本号是构建时封进 PE 资源的，改完 JSON 不重编译
的话 exe 不会变，所以这一步是必须的。

## 已知的 Windows 坑（也是本项目长成这样的原因）

- **WebView2 Runtime** 是配置窗口唯一的外部依赖；`DshConfigHost.exe` 自身是
  约 60 MB 自包含单文件，不需要另装 .NET 运行时。
- **`.ps1` 必须 UTF-8 带 BOM**。Windows PowerShell 5.1 会把无 BOM 的文件按
  系统 ANSI 代码页解码，中文注释变乱码并破坏 here-string 边界，报出指向错误
  行号的「字符串缺少终止符」。`scripts\README.md` 与 `docs\config-host.md`
  记录了本项目实际踩过的几个坑。
- **托盘 EXE 必须以 Medium 完整性运行**。若编译进程是 Low 完整性，产出的 EXE
  继承该标签，`Shell_NotifyIcon` 会**静默失败**——进程活着、日志干净、图标
  永远不出现。`src\launcher\build.cmd` 已自动执行
  `icacls dist\dev-install\launcher\DshLauncher.exe /setintegritylevel Medium`。
- **托盘图标必须是经典 DIB 格式**（16/32/48 DIB + 256 PNG）。`csc.exe` 读不了
  纯 PNG 的小尺寸项。详见 `src\launcher\README.md`「三个必须知道的实现约束」。

## 诊断开关

`confighost\DshConfigHost.exe` 带参数运行可做可复现的自检，都不改变持久状态
（`--page-test-write` 结束后逐字节还原它碰过的文件）：

```cmd
confighost\DshConfigHost.exe --selftest          :: 41 条桥方法检查
confighost\DshConfigHost.exe --page-test         :: 76 条页面内断言（不写文件）
confighost\DshConfigHost.exe --page-test-write   :: 76 条 + 真实保存回路 + 真实重启守护进程（需 daemon 在跑）
confighost\DshConfigHost.exe --print-env         :: 打印解析出的安装根、版本、路径
```

## 测试

```powershell
# PowerShell 测试套件（884 条断言，含源码树布局检查）
powershell -NoProfile -ExecutionPolicy Bypass -File scripts\tests\Run-Tests.ps1

# 组件级
dotnet test src\launcher\tests\Tray.Tests.csproj        # 37 条
dotnet test src\confighost\tests\ConfigHost.Tests.csproj # 48 条
node --test src\tools\test-page-logic.mjs                # 16 条
```

`Run-Tests.ps1` 支持 `-Filter <名字>` 只跑匹配的测试文件。

## 版本

当前版本：**v0.4.1**，唯一来源是 `build\version.json` 的 `version`。
改版本号用 `build\Bump-Version.ps1`（见上文「改版本号」）。

| 组件 | 版本 | 在哪看 |
|---|---|---|
| 托盘 `DshLauncher.exe` | 0.4.1.0 | 文件属性 → 详细信息 |
| 守护进程 `DshLauncherDaemon.exe` | 0.4.1 | 文件属性，或启动日志第二行 `Version:` |
| 配置窗口 `DshConfigHost.exe` | 0.4.1.0 | 文件属性 → 详细信息 |
| 插件 `dsh-get-token-url` | 0.3.1 | 插件页详情，或 `package.json` |

前三个是**同一个产品版本**——它们一起安装、一起卸载、共享同一份配置文件，
不存在「只升级其中一个」的场景，所以不分开编版本号。插件是独立仓库
（[dsh-get-token-url](https://github.com/Anicomig/dsh-get-token-url)），
有自己的版本线。

守护进程的版本号来自它**自己 exe 的 PE 资源**（构建时由 PS2EXE 写入），
不是脚本里的字面量——所以文件属性和日志里那一行永远一致。

## 许可

本项目只是 `dsh web` 的一层看护，不包含 DeepSeek Harness 本身的任何代码。
它所依赖的两个外部运行时——Node.js 与 WebView2——各自遵循其许可证。
