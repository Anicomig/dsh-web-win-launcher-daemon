; ============================================================================
;  messages.iss —— 手写片段：自定义消息
;
;  由 build\Build-Release.ps1 原样拼进生成的 DshLauncher.iss 的 [CustomMessages] 段。
;  改这个文件后要重新生成 .iss（-EmitIssOnly）并提交。
;
;  两条硬规则（踩过）：
;    ① zhName. 前缀只有在 [Languages] 段里声明了 zhName 时才生效 ——
;       生成器会产出 Name: "zhName"; MessagesFile: "compiler:Languages\ChineseSimplified.isl"
;       而那个 .isl 不在 Inno 的安装包里，必须单独补（见 build\Check-Toolchain.ps1）。
;    ② 换行用 %n，占位符用 %1。写成 \n / {1} 不会生效（{1} 甚至会被当常量）。
; ============================================================================

zhName.Migrating=正在从旧版本迁移，请稍候…
zhName.Initializing=正在初始化，请稍候…
zhName.RepairTitle=检测到既有安装
zhName.RepairMsg=检测到已安装的 DSH Web Launcher：%n%1%n%n是(Y)=修复并重新安装到该目录%n否(N)=走全新安装向导%n取消=先卸载它
zhName.UninstallMissing=找不到 %1，无法从这里卸载。请改用「程序和功能」。
zhName.InstallFailed=初始化失败（退出码 %1）。%n%n请查看安装日志：%2
