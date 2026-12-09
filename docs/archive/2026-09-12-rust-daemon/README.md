# 已废弃：Rust 版守护进程的设计与实现计划（2026-09-12）

这个文件夹只作历史留档，**不是当前实现，不要照着做**。

## 里面是什么

| 文件 | 内容 |
|---|---|
| `2026-09-12-dsh-launcher-daemon-design.md` | 设计规格：Rust 单 EXE + Tokio，六模块（config/state/process/health/tray/log），`WAITING`/`ACTIVE`/`CRASH` 状态机，TCP 短探测 + HTTP `__DSH_BOOT__` 长探测，PS1+JSON 双文件热重载，托盘三色图标，日志保留 N 份 |
| `2026-09-12-dsh-launcher-daemon.md` | 对应的实现计划，Task 1–12（脚手架 → config → 状态机 → 日志 → 进程 → 健康探测 → 主循环 → 托盘 → 集成测试 → 文档 → 验收） |
| `2026-09-12-node-exe-and-entry-design.md` | 后续设计：把单一 `dsh_web_command` 拆成 `node_exe` + `dsh_entry` + `dsh_web_args`，加启动路径校验（失败 exit 2）与旧配置自动迁移 |
| `2026-09-12-node-exe-and-entry.md` | 上面那项拆分的实现计划 |

## 为什么废弃

这套方案（Rust 技术栈、单 EXE、无安装器、手写托盘）走到 v0.2.0 就停了，
后来整个重写为现在的形态：

- 守护进程 `daemon\DshLauncherDaemon.exe`（PowerShell + PS2EXE）
- 托盘 `launcher\DshLauncher.exe`（C# 5 + csc）
- 配置窗口 `confighost\DshConfigHost.exe`（.NET 8 + WebView2）
- 安装器 Inno Setup，带安装/修复/卸载三态

所以这里写的技术栈、目录布局（`src/config/`、`src/health/` 等）、
构建方式（`cargo build --release`）、以及 `docs/design/…` 这类引用路径
**全部对不上当前仓库**。所有验收 checkbox 都没勾过。

当前仓库的真相在：`AGENTS.md`、`docs\path-rules.md`、
`docs\superpowers\plans\interfaces.md`。

## 归档说明

这 4 个文件原先放在工作区根目录的 `_archive-dsh-launcher-daemon-rust-docs\`，
从未进过 git（旧仓库那次目录清理也没带上它们）。2026-12-09 移入本仓库，
首次纳入版本管理。
