# 路径规则（PS 与 C# 的共同依据）

> 本文件是 `interfaces.md` §1.1 + §1.2 的成文表述，供两套实现共同遵守：
>
> - PowerShell：`src/daemon/DshLauncherDaemon.ps1` 的 `Resolve-DaemonPaths`
> - C#：`src/shared/PathResolver.cs`（命名空间 `LauncherPaths`）
>
> 一致性由 `scripts/tests/PathParity.Tests.ps1` 锁住（T7）。
> **改这里就必须同时改两套实现**，否则 parity 测试会红。

---

## 1. 三条硬规则

### R1 用户数据在数据目录

配置 / token / `defaults.json` / 托盘 JSON / `install.json` / `_backup` 全部住在**数据目录**，
不在安装目录里。

- 发行版数据目录 = `%APPDATA%\DshLauncher\`
- dev 树数据目录 = `<installRoot>\data\`

**发行版的安装根下不得存在 `data\` 目录。** 它的存在就是「这是 dev 树」的标记 ——
这也是 dev 树与真机安装天然隔离的机制：dev 跑一次不会碰到真机 `%APPDATA%\DshLauncher\`。

### R2 安装位置靠相对推导，禁止绝对路径

安装根 = **组件 exe 目录的上一级**。三个组件都恰好在根下一层，所以一条规则覆盖全部：

```
<installRoot>\
    launcher\      DshLauncher.exe
    confighost\    DshConfigHost.exe
    daemon\        DshLauncherDaemon.exe
    log\
    plugins\
```

因此 `exeDir = <installRoot>\daemon` 推出的 `installRoot` 就是 `<installRoot>`，
`exeDir = <installRoot>\launcher` 与 `exeDir = <installRoot>\confighost` 同理。

**唯一例外是 `.lnk`**：Windows 快捷方式格式强制绝对路径，只能重建（见托盘的自愈逻辑），
不能靠相对推导。

### R3 组件缺失要降级，不能报错

- 缺 confighost → 托盘隐藏「配置」入口，体检记 INFO
- 缺 daemon → 托盘显示「守护进程未安装」，而不是反复重启

**组件存在与否一律按「组件入口文件是否存在」（`File.Exists`）判定**，不读任何清单文件。

---

## 2. 数据目录判定规则（4 步优先级）

PS 与 C# 必须逐字一致，按顺序取**第一个**命中项：

| 优先级 | 条件 | 结果 |
|---|---|---|
| 1 | 显式 override 参数非空 | 用它 |
| 2 | 环境变量 `DSH_LAUNCHER_DATA` 非空 | 用它 |
| 3 | `<installRoot>\data\` **目录存在** | 用它 |
| 4 | 以上都不满足 | `%APPDATA%\DshLauncher\` |

要点：

- **优先级 1 是函数参数，优先级 2 才是环境变量。** 显式传参永远赢过环境变量 ——
  测试靠这一点做到不依赖全局状态（C# 侧的 `Resolve(exeDir, dataDirOverride)` 因此是**纯函数**，
  不读环境变量；只有 `Resolve(exeDir)` 才读 `$env:DSH_LAUNCHER_DATA`）。
- **规则 3 用「目录存在」，不是「`install.json` 存在」。** 这样消除了「先有鸡还是先有蛋」：
  dev 初始化第一步就是建这个空目录，之后才写 `install.json`。
- 规则 2 的变量名是 `DSH_LAUNCHER_DATA`（常量 `DataDirEnvVar`）。它的作用是
  **让 dev 树 / 测试显式指向一个隔离的数据目录**，优先级高于「`<root>\data` 存在」。
- 规则 4 是 `%APPDATA%`（`[Environment]::GetFolderPath('ApplicationData')` /
  `$env:APPDATA`），子目录固定为 `DshLauncher`。

---

## 3. 规范用例表（F1–F6）

`<t>` 是一个临时根目录，组件目录为 `<t>\launcher`、`<t>\daemon`、`<t>\confighost`。
所有实现（PS / C#）与所有测试（`DaemonPaths.Tests.ps1` / `PathParity.Tests.ps1`）
都必须逐字符合下表。

| # | exeDir | dataDirOverride | 环境变量 `DSH_LAUNCHER_DATA` | `<root>\data\` 存在 | → installRoot | → dataDir |
|---|---|---|---|---|---|---|
| F1 | `<t>\launcher` | 无 | 无 | 否 | `<t>` | `%APPDATA%\DshLauncher` |
| F2 | `<t>\launcher` | 无 | 无 | **是** | `<t>` | `<t>\data` |
| F3 | `<t>\launcher` | `<t>\other` | 任意 | 任意 | `<t>` | `<t>\other` |
| F4 | `<t>\daemon` | 无 | 无 | 是 | `<t>` | `<t>\data` |
| F5 | `<t>\confighost` | 无 | 无 | 否 | `<t>` | `%APPDATA%\DshLauncher` |
| F6 | `<t>\launcher` | 无 | `<t>\env` | 是 | `<t>` | `<t>\env` |

逐条读法：

- **F1**：发行版常态 —— 安装根下没有 `data\`，所以落 `%APPDATA%`。
- **F2**：dev 树常态 —— 建了 `<root>\data\`，所以落安装根下。
- **F3**：显式 override 赢过一切（包括已存在的 `<root>\data\`）。
- **F4**：daemon 从 `<t>\daemon` 推出 `<t>`，与从 `launcher` 推出的一致 —— 这是 R2 的核心。
- **F5**：confighost 同理。
- **F6**：`DSH_LAUNCHER_DATA` 赢过「`<root>\data` 存在」，但输给显式 override。
  这是 dev 树「跑一次不能碰真机 APPDATA」的兜底机制。

---

## 4. 路径字段名（14 个）

**PS 对象属性、C# 属性、JSON 键三处必须逐字一致**，共 14 个。T7 的 parity 测试逐一比对。

| 字段 | 含义 | 示例（root=`D:\App`，data=`C:\Users\u\AppData\Roaming\DshLauncher`） |
|---|---|---|
| `InstallRoot` | 安装根 = 组件 exe 目录的上一级 | `D:\App` |
| `DataDir` | 数据目录（按 §2 的 4 步优先级） | `C:\Users\u\AppData\Roaming\DshLauncher` |
| `LogDir` | `<root>\log` | `D:\App\log` |
| `LauncherDir` | `<root>\launcher` | `D:\App\launcher` |
| `DaemonDir` | `<root>\daemon` | `D:\App\daemon` |
| `ConfigHostDir` | `<root>\confighost` | `D:\App\confighost` |
| `DaemonExe` | `<root>\daemon\DshLauncherDaemon.exe` | `D:\App\daemon\DshLauncherDaemon.exe` |
| `TrayExe` | `<root>\launcher\DshLauncher.exe` | `D:\App\launcher\DshLauncher.exe` |
| `ConfigHostExe` | `<root>\confighost\DshConfigHost.exe` | `D:\App\confighost\DshConfigHost.exe` |
| `DaemonConfig` | `<data>\DshLauncherDaemon_Config.ps1` | `…\DshLauncher\DshLauncherDaemon_Config.ps1` |
| `TrayJson` | `<data>\DshLauncher.json` | `…\DshLauncher\DshLauncher.json` |
| `DefaultsJson` | `<data>\defaults.json` | `…\DshLauncher\defaults.json` |
| `InstallJson` | `<data>\install.json` | `…\DshLauncher\install.json` |
| `BackupDir` | `<data>\_backup` | `…\DshLauncher\_backup` |

注意 `LogDir` 属于**安装根**（`<root>\log`），不属于数据目录 —— 日志是运行产物，
跟着程序走，方便整棵目录搬走后仍能找到。

---

## 5. daemon 侧诊断入口（`-PrintPaths`）

`src/daemon/DshLauncherDaemon.ps1` 提供一条短路，用于回答「程序认为自己的路径是什么」：

```
DshLauncherDaemon.exe -PrintPaths [-ExeDir <dir>] [-DataDir <dir>] -OutFile <json>
```

- 打印一行 JSON，键 = §4 的 14 个字段，然后 `exit 0`。
- **不读配置、不建日志目录、不进主循环** —— 因此配置缺失/损坏时也能用。
- `-ExeDir` / `-DataDir` 是诊断与测试用的覆盖（对应 §2 的优先级 1）。
- **`-OutFile` 不是可选的便利功能，而是必需的**：PS2EXE 的 `-noConsole` 宿主没有 stdout，
  它把每一个输出对象变成 MessageBox，而 MessageBox 会挂住无窗口进程。
  编译后的 exe 必须走 `-OutFile`；只有未编译的 `.ps1` 才能安全写 stdout。
- 不能用 `powershell -File <exe>` 调用编译产物（`-File` 只接受 `.ps1`），要直接 `& <exe> ...`。

C# 侧的对应物是 `src/tools/pathprobe`：`pathprobe <exeDir> [dataDirOverride]` → stdout 一行 JSON，
字段名相同。

---

## 6. 测试对照

| 用例 | PS 测试 | C# 测试 |
|---|---|---|
| F1–F6 | `scripts/tests/DaemonPaths.Tests.ps1` | `src/*/tests/PathResolverTests.cs` |
| 跨语言逐字段相等 | `scripts/tests/PathParity.Tests.ps1` | — |

测试**一律走 `-PrintPaths -OutFile`**，不依赖 stdout —— 保持与生产路径（编译后的 exe）一致，
避免「测试过、EXE 挂」。
