using System;
using System.IO;
using System.Reflection;
using LauncherPaths;

namespace ConfigHost
{
    /// <summary>
    /// DshConfigHost 对磁盘布局的唯一认知来源。
    ///
    /// 布局由 Task 6 的 PathResolver 统一决定（docs/path-rules.md、interfaces.md §1.2）：
    /// exe 位于 &lt;安装根&gt;\confighost\，安装根 = 该目录的上一级；用户数据
    /// （配置、defaults、托盘 JSON、备份）全部在**数据目录**：发行版是
    /// %APPDATA%\DshLauncher\，dev 树是 &lt;安装根&gt;\data\。
    ///
    /// 所以这里不再自己拼路径 —— 每个字段都转发 Paths（ResolvedPaths），
    /// 于是 PowerShell / 托盘 / 配置窗口三处只有一份路径规则。唯一两个例外是
    /// HostDir（exe 自己所在目录，HostWindow / PageTest 用它找 wwwroot）与
    /// StartupDir（%APPDATA%\...\Startup，与安装位置无关）。
    ///
    /// 注意：安装根只在产物被放到 &lt;安装根&gt;\confighost\ 时成立。
    /// bin\Debug\net8.0-windows\ 里的开发产物推出来的安装根是错的，所以运行验证
    /// 必须先把 exe 复制到 &lt;安装根&gt;\confighost\ 再跑（build.cmd 负责这件事）。
    /// </summary>
    internal static class AppEnv
    {
        public const string ConfigFileName  = "DshLauncherDaemon_Config.ps1";
        public const string DaemonExeName   = "DshLauncherDaemon.exe";
        public const string DaemonProcName  = "DshLauncherDaemon";
        public const string DefaultsFile    = "defaults.json";

        /// <summary>exe 自己所在的目录（正常安装下是 &lt;安装根&gt;\confighost）。</summary>
        public static string HostDir { get; } = AppContext.BaseDirectory.TrimEnd('\\');

        /// <summary>
        /// 14 个路径字段（interfaces.md §1.2）的唯一来源。启动时解析一次：
        /// 进程生命周期内安装位置不会变，数据目录也不该中途改变（改了要重启）。
        /// </summary>
        public static ResolvedPaths Paths { get; } =
            PathResolver.Resolve(AppContext.BaseDirectory.TrimEnd('\\'));

        public static string InstallRoot     { get { return Paths.InstallRoot; } }

        /// <summary>&lt;数据目录&gt;\DshLauncherDaemon_Config.ps1（不再在安装根下）。</summary>
        public static string ConfigFile      { get { return Paths.DaemonConfig; } }

        /// <summary>&lt;安装根&gt;\daemon\DshLauncherDaemon.exe。</summary>
        public static string DaemonExe       { get { return Paths.DaemonExe; } }

        /// <summary>自启 .lnk 源文件目录 = &lt;安装根&gt;\launcher（不再是 autostart\）。</summary>
        public static string AutostartSrcDir { get { return Paths.LauncherDir; } }

        /// <summary>&lt;数据目录&gt;\defaults.json。</summary>
        public static string DefaultsPath    { get { return Paths.DefaultsJson; } }

        /// <summary>&lt;数据目录&gt;\_backup。</summary>
        public static string BackupDir       { get { return Paths.BackupDir; } }

        /// <summary>&lt;数据目录&gt;\DshLauncher.json（托盘配置，「打开方式」写在这里）。</summary>
        public static string TrayJsonPath    { get { return Paths.TrayJson; } }

        /// <summary>用户 Startup 目录 —— 与安装位置无关，所以不来自 Paths。</summary>
        public static string StartupDir      { get { return Environment.GetFolderPath(Environment.SpecialFolder.Startup); } }

        public static string HostVersion
        {
            get
            {
                var a = Assembly.GetExecutingAssembly();
                var v = a.GetCustomAttribute<AssemblyInformationalVersionAttribute>();
                if (v == null || string.IsNullOrEmpty(v.InformationalVersion)) return "0.0.0";
                return v.InformationalVersion.Split('+')[0];
            }
        }

        public static bool ConfigExists { get { return File.Exists(ConfigFile); } }

        /// <summary>
        /// 把 daemon 路径转成 DshLauncher.json 里存的形式（计划 Task 9 Step 4）：
        /// 绝对且在安装根之下 → 去掉根前缀（daemon\DshLauncherDaemon.exe）；
        /// 绝对但在安装根之外 → 保留绝对值（无法相对化）；
        /// 已经是相对路径 → 原样保留（托盘 T8 写的就是这种）；
        /// null / 空 → 空串，调用方用默认值兜底。
        /// 与托盘的 TrayConfig.ToRelativeDaemonExe 同一规则：那边写 JSON，这边改 JSON。
        /// </summary>
        internal static string ToRelativeDaemonExe(string daemonExe)
        {
            if (daemonExe == null) return string.Empty;
            string v = daemonExe.Trim();
            if (v.Length == 0) return string.Empty;
            if (!Path.IsPathRooted(v)) return v;

            string root = Paths.InstallRoot;
            if (!string.IsNullOrEmpty(root)
                && v.StartsWith(root + "\\", StringComparison.OrdinalIgnoreCase))
            {
                string rel = v.Substring(root.Length + 1);
                if (rel.Length > 0) return rel;
            }
            return v;
        }
    }
}
