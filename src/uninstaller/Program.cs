// ========== uninstall.exe —— 卸载载体（薄壳） ==========
//
// 这个 exe **不含任何卸载逻辑**。所有"删什么、问什么、改什么"都在
// scripts\Uninstall.ps1 里；本程序只负责三件事：
//   ① 把内嵌的两个 .ps1 原字节释放到 %TEMP%\DshLauncherUninstall；
//   ② 用 powershell.exe（5.1）跑 Uninstall.ps1，把它的退出码原样透传；
//   ③ 卸载要删掉安装根，而**首次运行的 exe 自己就住在安装根里** ——
//      所以第一次运行先把自身拷到 %TEMP% 再让副本干活，原件立刻退出。
//
// 命令行契约（interfaces.md §1.3 A4 行 + 2026-12-04-installer.md Task 4）：
//
//     uninstall.exe                                  完整卸载流程（两段式，见下）
//     uninstall.exe --self-test                      只做"准备"并打印 4 行 KEY=VALUE，不删任何东西，退出 0
//     uninstall.exe --install-root <p> --parent-pid <n>
//                                                    内部重启模式（副本用），不面向用户
//     其它                                           打印用法，退出 2
//
//     --self-test 允许附加 --install-root <p>，只为让测试能把 COMMAND 行指到一棵
//     假安装根上验证（正常用户不会这么用）。
//
// 退出码：
//     正常卸载 = **透传 Uninstall.ps1 的退出码**（0 / 1 / 2 都是它的语义）
//     参数错误 = 2
//     载体自身故障（拷不动、释放不出来）= 1
//
// 两段式工作流程（为什么必须两段）：
//   第 [2] 段会删掉整个安装根。第一次运行的 exe 就在安装根里，被占用着，
//   "删除自己正在运行的 exe"在 Windows 上做不到 —— 所以必须先退出。
//   于是：
//     第 1 段（无参数）：installRoot = 自身 exe 所在目录 → 删旧临时目录 → 建新 →
//                        把自己拷成 <temp>\uninstall.exe → 拉起副本（不等）→ 退出 0。
//     第 2 段（--install-root/--parent-pid）：等父进程（第 1 段）退出 →
//                        释放 ps1 → 跑 powershell → 透传退出码 → 安排延迟删除临时目录。
//
// 两个**不能改**的实现细节（都是审查发现的 Blocker）：
//   * 释放 ps1 必须**复制原始字节**。仓库里的 .ps1 本身已经是 UTF-8 带 BOM；
//     若用 `new UTF8Encoding(true)` 把文本重新编码写一遍，会得到双 BOM
//     （EF BB BF EF BB BF），PS 5.1 会把第二个 BOM 当正文，首行变乱码，
//     而且"内嵌资源与源文件逐字节一致"的哈希断言必然失败。
//   * 跑 powershell 必须 UseShellExecute = false 且**不重定向输出** ——
//     卸载是三段式问答，用户必须在控制台窗口里看见问题并作答。
//     重定向输出会让 Read-Host 读不到输入，卸载直接卡死或静默跳过。
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Reflection;
using System.Text;
using System.Threading;

namespace DshLauncher.Uninstaller
{
    internal static class Program
    {
        /// <summary>临时目录名（%TEMP%\DshLauncherUninstall）。self-test 与真实流程共用。</summary>
        private const string TempDirName = "DshLauncherUninstall";

        /// <summary>csproj 里 EmbeddedResource 的 LogicalName，必须逐字一致。</summary>
        private const string UninstallPs1Resource = "DshLauncher.Uninstaller.Uninstall.ps1";
        private const string CommonPs1Resource = "DshLauncher.Uninstaller._Common.ps1";

        private const string UninstallPs1Name = "Uninstall.ps1";
        private const string CommonPs1Name = "_Common.ps1";
        private const string CarrierExeName = "uninstall.exe";

        /// <summary>等父进程退出的上限（计划要求 30 s）与轮询间隔（200 ms）。</summary>
        private const int ParentWaitTotalMs = 30000;
        private const int ParentPollMs = 200;

        /// <summary>第 1 段选定的临时目录 —— 第 2 段必须用同一个，所以靠它传递。</summary>
        private static string _tempDirChosen;

        /// <summary>命令行显式指定的临时目录（--temp-dir），优先于自动挑选。</summary>
        private static string _tempDirOverride;

        private static int Main(string[] args)
        {
            bool selfTest = false;
            string installRoot = null;
            int parentPid = 0;

            for (int i = 0; i < (args == null ? 0 : args.Length); i++)
            {
                string a = args[i];
                switch (a)
                {
                    case "--self-test":
                        selfTest = true;
                        break;

                    case "--install-root":
                        if (i + 1 >= args.Length) { return PrintUsageAndFail("--install-root 缺少路径参数"); }
                        installRoot = args[++i];
                        if (string.IsNullOrEmpty(installRoot)) { return PrintUsageAndFail("--install-root 的路径为空"); }
                        break;

                    case "--parent-pid":
                        if (i + 1 >= args.Length) { return PrintUsageAndFail("--parent-pid 缺少进程号"); }
                        string pidText = args[++i];
                        if (!int.TryParse(pidText, out parentPid) || parentPid <= 0)
                        {
                            return PrintUsageAndFail("--parent-pid 不是正整数：" + pidText);
                        }
                        break;

                    case "--temp-dir":
                        if (i + 1 >= args.Length) { return PrintUsageAndFail("--temp-dir 缺少路径参数"); }
                        _tempDirOverride = args[++i];
                        if (string.IsNullOrEmpty(_tempDirOverride)) { return PrintUsageAndFail("--temp-dir 的路径为空"); }
                        break;

                    default:
                        // 含 --help / -h / 任何拼错的开关：一律按契约退出 2。
                        return PrintUsageAndFail("未知参数：" + a);
                }
            }

            // 第 1 段（无参数）：把自己挪出安装根，交给副本干活。
            if (!selfTest && installRoot == null && parentPid == 0)
            {
                return RunFirstStage();
            }

            // --self-test 只做"准备 + 打印"，绝不删东西、绝不启动 powershell。
            // 允许附加 --install-root 只为让测试把 COMMAND 指到一棵假安装根上；
            // 不附加时用自身 exe 所在目录（与第 1 段的推导一致），让输出是真实可用的预览。
            if (selfTest)
            {
                string previewRoot = installRoot;
                if (previewRoot == null) { previewRoot = DeriveInstallRoot(); }
                if (previewRoot == null)
                {
                    Console.Error.WriteLine("uninstall: --self-test 无法确定安装根。");
                    return 1;
                }
                return RunSelfTest(previewRoot);
            }

            // 第 2 段（--install-root + --parent-pid）：真正的干活阶段。
            // 两个参数必须成对出现；缺一个就是参数错误（契约：其它参数 → 2）。
            if (installRoot == null)
            {
                return PrintUsageAndFail("--parent-pid 必须与 --install-root 一起使用");
            }
            if (parentPid == 0)
            {
                return PrintUsageAndFail("--install-root 必须与 --parent-pid 一起使用");
            }

            return RunSecondStage(installRoot, parentPid);
        }

        // ------------------------------------------------------------------
        // 第 1 段：无参数运行
        // ------------------------------------------------------------------

        /// <summary>
        /// 把自己复制到临时目录并以"内部重启模式"拉起副本，然后立刻退出 0。
        /// 不等待副本 —— 副本要先等我们退出才能继续（见 RunSecondStage 的父进程轮询）。
        /// </summary>
        private static int RunFirstStage()
        {
            // installRoot = 自身 exe 所在目录。安装根下就是 uninstall.exe 本身
            // （Inno 的 [Files] 把它装到 {app}）。
            string exePath = SelfExePath();
            string root = DeriveInstallRoot();
            if (string.IsNullOrEmpty(exePath) || string.IsNullOrEmpty(root))
            {
                Console.Error.WriteLine("uninstall: 无法从自身 exe 路径推导安装根。");
                return 1;
            }
            string tempDir = GetTempDir(root);
            try
            {
                // 先删旧的再建新的：上一轮的残留（尤其是上一轮副本的 exe）必须先清掉，
                // 否则 File.Copy 可能因文件被占用而失败。
                DeleteDirectoryBestEffort(tempDir);
                Directory.CreateDirectory(tempDir);
            }
            catch (Exception ex)
            {
                // 首选临时目录不可用 —— 退到安装根旁边（那里刚被用户访问过，一定可写）。
                string fallback = TempDirBesideInstallRoot(root);
                try
                {
                    DeleteDirectoryBestEffort(fallback);
                    Directory.CreateDirectory(fallback);
                    tempDir = fallback;
                    _tempDirChosen = fallback;
                }
                catch (Exception ex2)
                {
                    Console.Error.WriteLine("uninstall: 准备临时目录失败：" + ex.Message + " / " + ex2.Message);
                    return 1;
                }
            }

            string tempExe = Path.Combine(tempDir, CarrierExeName);
            try
            {
                File.Copy(exePath, tempExe, true);
            }
            catch (Exception ex)
            {
                Console.Error.WriteLine("uninstall: 无法把自身复制到临时目录：" + ex.Message);
                return 1;
            }

            try
            {
                // UseShellExecute = false：直接 CreateProcess，不经过 shell，
                // 副本会**继承当前控制台**。父进程退出后控制台仍被副本占用，
                // 所以用户看到的问答窗口就是同一个，不会闪退。
                ProcessStartInfo psi = new ProcessStartInfo(tempExe);
                psi.Arguments = "--install-root " + QuoteArgument(root)
                              + " --parent-pid " + Environment.ProcessId.ToString(System.Globalization.CultureInfo.InvariantCulture)
                              // 第 2 段必须用同一个临时目录 —— 两段各自挑一遍可能挑到不同位置。
                              + " --temp-dir " + QuoteArgument(tempDir);
                psi.UseShellExecute = false;
                psi.WorkingDirectory = tempDir;

                // 不等待：副本在等我们退出，等它就是死锁。
                Process.Start(psi);
            }
            catch (Exception ex)
            {
                Console.Error.WriteLine("uninstall: 无法启动卸载副本：" + ex.Message);
                return 1;
            }

            // 立刻退出 0：让安装根里的 exe 解锁，副本才能删干净安装根。
            return 0;
        }

        // ------------------------------------------------------------------
        // 第 2 段：副本运行（--install-root / --parent-pid）
        // ------------------------------------------------------------------

        private static int RunSecondStage(string installRoot, int parentPid)
        {
            WaitForParentExit(parentPid);

            string tempDir;
            try
            {
                // 第 1 段用 --temp-dir 把选定的目录传过来了，这里直接用它；
                // 没传（手动调用副本）就自己挑一个。
                tempDir = GetTempDir(installRoot);
            }
            catch (Exception ex)
            {
                Console.Error.WriteLine("uninstall: 找不到可用的临时目录：" + ex.Message);
                return 1;
            }

            string uninstallPs1 = Path.Combine(tempDir, UninstallPs1Name);
            string commonPs1 = Path.Combine(tempDir, CommonPs1Name);

            int exitCode;
            try
            {
                Directory.CreateDirectory(tempDir);
                // **原字节复制**，不重新编码（双 BOM 会打断 PS 5.1，见文件头注释）。
                ExtractResource(UninstallPs1Resource, uninstallPs1);
                ExtractResource(CommonPs1Resource, commonPs1);

                string command = BuildCommandLine(uninstallPs1, installRoot);

                // UseShellExecute = false 且**不重定向任何输出**：
                // Uninstall.ps1 有三段式 Read-Host 问答，用户必须能看见并输入。
                ProcessStartInfo psi = new ProcessStartInfo(GetPowerShellPath(), command);
                psi.UseShellExecute = false;
                psi.WorkingDirectory = tempDir;

                using (Process ps = Process.Start(psi))
                {
                    ps.WaitForExit();
                    exitCode = ps.ExitCode;
                }
            }
            catch (Exception ex)
            {
                Console.Error.WriteLine("uninstall: 启动卸载脚本失败：" + ex.Message);
                exitCode = 1;
            }

            // 临时目录里躺着自己正在运行的 exe，删不掉 → 起一个脱离的 cmd 延迟删除。
            ScheduleTempDirCleanup(tempDir);
            return exitCode;
        }

        // ------------------------------------------------------------------
        // --self-test：只准备 + 打印，不删任何东西
        // ------------------------------------------------------------------

        /// <summary>
        /// 释放两个 ps1 并打印关键路径，**不启动 powershell、不删任何文件**。
        /// 唯一产生的副作用是 %TEMP%\DshLauncherUninstall 下多出两个 ps1 ——
        /// 这也是自检要证明"释放出来的字节和仓库里一致"的素材。
        /// </summary>
        private static int RunSelfTest(string installRoot)
        {
            // 自检输出可能含非 ASCII 路径；PS 5.1 抓取子进程输出时按 UTF-8 解码才不会乱码。
            try { Console.OutputEncoding = new UTF8Encoding(false); }
            catch (Exception) { /* 输出被重定向/关闭时改编码会失败，忽略即可 */ }

            string tempDir;
            try
            {
                tempDir = GetTempDir(installRoot);
            }
            catch (Exception ex)
            {
                Console.Error.WriteLine("uninstall: --self-test 准备失败：" + ex.Message);
                return 1;
            }
            string uninstallPs1 = Path.Combine(tempDir, UninstallPs1Name);
            string commonPs1 = Path.Combine(tempDir, CommonPs1Name);

            try
            {
                Directory.CreateDirectory(tempDir);
                ExtractResource(UninstallPs1Resource, uninstallPs1);
                ExtractResource(CommonPs1Resource, commonPs1);
            }
            catch (Exception ex)
            {
                Console.Error.WriteLine("uninstall: --self-test 准备失败：" + ex.Message);
                return 1;
            }

            Console.Out.WriteLine("TEMP=" + tempDir);
            Console.Out.WriteLine("UNINSTALL_PS1=" + uninstallPs1);
            Console.Out.WriteLine("COMMON_PS1=" + commonPs1);
            Console.Out.WriteLine("COMMAND=" + BuildCommandLine(uninstallPs1, installRoot));
            Console.Out.Flush();
            return 0;
        }

        // ------------------------------------------------------------------
        // 公共小工具
        // ------------------------------------------------------------------

        /// <summary>
        /// 临时目录：按候选顺序挑**第一个真正能建出来**的。
        ///
        /// 首选 %TEMP%\DshLauncherUninstall（Path.GetTempPath，不读 TMP 环境变量自作主张）。
        /// 但首选不一定能用：.NET 8 的 Directory.CreateDirectory 会沿路径向上遍历并
        /// 访问祖先目录的属性，在某些机器上（例如 %LOCALAPPDATA% 所在的 AppData
        /// 目录 ACL 禁止枚举）会抛 UnauthorizedAccessException —— 实测本机
        /// "%LOCALAPPDATA%\Temp\..." 一律失败，而 PowerShell 的 New-Item 正常。
        /// 所以必须有回退：依次试 %TEMP%、%LOCALAPPDATA%\Temp、
        /// %USERPROFILE%\AppData\Local\Temp、%SystemRoot%\Temp，
        /// 最后退到安装根同级的临时目录（一定能建 —— 那里刚被用户访问过）。
        ///
        /// 第 1 段选定的目录必须传给第 2 段（否则两段可能落在不同位置），
        /// 所以选择结果会被缓存，且可由 --temp-dir 显式指定。
        /// </summary>
        private static string GetTempDir()
        {
            return GetTempDir(null);
        }

        /// <summary>
        /// 选一个**真正能写**的临时目录。
        ///
        /// 首选 %TEMP%\DshLauncherUninstall（Path.GetTempPath）。但首选不一定能用：
        /// .NET 8 的 Directory.CreateDirectory 会沿路径向上遍历并访问祖先目录的属性，
        /// 在某些机器上（例如 %LOCALAPPDATA% 所在的 AppData 目录 ACL 禁止枚举）
        /// 会抛 UnauthorizedAccessException —— 实测本机 "%LOCALAPPDATA%\Temp\..." 一律失败，
        /// 而 PowerShell 的 New-Item 正常。
        ///
        /// 所以必须有回退，顺序：
        ///   ① <安装根的父目录>\DshLauncherUninstall —— 刚被用户访问过，一定可写；
        ///   ② %TEMP%、%LOCALAPPDATA%、%USERPROFILE%\AppData\Local、%SystemRoot%\Temp；
        ///   ③ 每个候选都要**写探针文件**验证可写（CreateDirectory 可能"成功"但不可写）。
        ///
        /// 另外：候选必须是**绝对路径**。相对路径的临时目录会被建在当前工作目录里，
        /// 卸载时清不掉，而且行为随启动位置变化。
        /// </summary>
        private static string GetTempDir(string installRoot)
        {
            if (_tempDirChosen != null) { return _tempDirChosen; }

            // 显式指定的目录也要**验证可写** —— 不可写时不能直接用，
            // 否则后面释放资源才会失败，错误信息还很难懂。
            if (_tempDirOverride != null)
            {
                if (!Path.IsPathRooted(_tempDirOverride))
                {
                    throw new IOException("--temp-dir 必须是绝对路径：" + _tempDirOverride);
                }
                if (TryMakeUsable(_tempDirOverride))
                {
                    _tempDirChosen = _tempDirOverride;
                    return _tempDirChosen;
                }
                throw new IOException("--temp-dir 不可写：" + _tempDirOverride);
            }

            foreach (string candidate in TempDirCandidates(installRoot))
            {
                if (string.IsNullOrEmpty(candidate) || !Path.IsPathRooted(candidate)) { continue; }
                if (TryMakeUsable(candidate))
                {
                    _tempDirChosen = candidate;
                    return candidate;
                }
            }

            // 一个都建不出来 —— 抛给调用方，由它报错（退出码 1）。
            throw new IOException("找不到可用的临时目录（试过：" +
                string.Join(" | ", TempDirCandidates(installRoot)) + "）");
        }

        /// <summary>建目录并写一个探针文件，确认它真的可写。成功返回 true。</summary>
        private static bool TryMakeUsable(string dir)
        {
            try
            {
                Directory.CreateDirectory(dir);
                // 真正写一个探针文件：CreateDirectory 可能"成功"但目录不可写。
                string probe = Path.Combine(dir, ".dsh-write-probe");
                File.WriteAllText(probe, "x");
                File.Delete(probe);
                return true;
            }
            catch (Exception)
            {
                return false;
            }
        }

        private static IEnumerable<string> TempDirCandidates(string installRoot)
        {
            // ① 安装根旁边 —— 一定可写（用户刚访问过它才能启动卸载器）
            string beside = TempDirBesideInstallRoot(installRoot);
            if (!string.IsNullOrEmpty(beside)) { yield return beside; }

            // ② 常规临时目录
            string t = Path.GetTempPath();
            if (!string.IsNullOrEmpty(t)) { yield return Path.Combine(t, TempDirName); }

            // 其余候选一律用**环境变量**拼，不用 Environment.GetFolderPath：
            // 实测单文件发布下 SpecialFolder.LocalApplicationData 会返回**空串**
            // （受当前进程权限/完整性级别影响），于是 Path.Combine("", name)
            // 得到一个**相对路径** "DshLauncherUninstall" —— 相对路径的目录会被
            // 建在当前工作目录里，卸载时清不掉。
            foreach (string key in new[] { "LOCALAPPDATA", "TEMP", "TMP", "USERPROFILE", "SystemRoot" })
            {
                string v = Environment.GetEnvironmentVariable(key);
                if (string.IsNullOrEmpty(v)) { continue; }
                string candidate;
                if (key == "LOCALAPPDATA" || key == "TEMP" || key == "TMP")
                {
                    candidate = Path.Combine(v, TempDirName);
                }
                else if (key == "USERPROFILE")
                {
                    candidate = Path.Combine(v, "AppData", "Local", TempDirName);
                }
                else
                {
                    candidate = Path.Combine(v, "Temp", TempDirName);
                }
                if (!string.IsNullOrEmpty(candidate)) { yield return candidate; }
            }
        }

        /// <summary>把临时目录放到安装根旁边 —— 最后的兜底，那里一定可写。</summary>
        private static string TempDirBesideInstallRoot(string installRoot)
        {
            string parent = null;
            if (!string.IsNullOrEmpty(installRoot))
            {
                try { parent = Path.GetDirectoryName(Path.GetFullPath(installRoot)); } catch { parent = null; }
            }
            if (string.IsNullOrEmpty(parent))
            {
                // 不用 GetFolderPath：单文件发布下它可能返回空串（见 TempDirCandidates 的注释）。
                parent = Environment.GetEnvironmentVariable("USERPROFILE");
                if (string.IsNullOrEmpty(parent)) { parent = Environment.GetEnvironmentVariable("SystemDrive"); }
            }
            if (string.IsNullOrEmpty(parent)) { return TempDirName; }
            return Path.Combine(parent, TempDirName);
        }

        /// <summary>
        /// 自身 exe 的完整路径。Environment.ProcessPath 在 net8 单文件下**一定有值**，
        /// 这里只保留一条不会被 IL3000 警告的兜底（Assembly.Location 在单文件里恒为空）。
        /// </summary>
        private static string SelfExePath()
        {
            string p = Environment.ProcessPath;
            if (!string.IsNullOrEmpty(p)) { return p; }
            // 兜底：AppContext.BaseDirectory 指向单文件解包目录，不是 exe 所在目录，
            // 所以只在极端情况下用来拼 uninstall.exe 的名字。
            return Path.Combine(AppContext.BaseDirectory, CarrierExeName);
        }

        /// <summary>installRoot = 自身 exe 所在目录（第 1 段与 --self-test 的默认预览根共用）。</summary>
        private static string DeriveInstallRoot()
        {
            string exePath = SelfExePath();
            if (string.IsNullOrEmpty(exePath)) { return null; }
            return Path.GetDirectoryName(exePath);
        }

        /// <summary>
        /// powershell.exe 的完整路径。用 %SystemRoot%\System32\WindowsPowerShell\v1.0 拼，
        /// **不硬编码 C:\** —— Windows 可以装在别的盘上。
        ///
        /// 取 %SystemRoot% 用**环境变量**而不是 Environment.GetFolderPath(SpecialFolder.System)：
        /// 实测单文件发布下 GetFolderPath 可能返回空串，那样拼出来的路径就废了
        /// （见 TempDirCandidates 的注释）。
        /// </summary>
        private static string GetPowerShellPath()
        {
            string root = Environment.GetEnvironmentVariable("SystemRoot");
            if (string.IsNullOrEmpty(root))
            {
                string systemDir = Environment.GetFolderPath(Environment.SpecialFolder.System);
                if (!string.IsNullOrEmpty(systemDir))
                {
                    root = Path.GetDirectoryName(systemDir);   // System32 的上一级就是 SystemRoot
                }
            }
            if (string.IsNullOrEmpty(root)) { root = @"C:\Windows"; }
            return Path.Combine(Path.Combine(Path.Combine(root, "System32"), "WindowsPowerShell"), "v1.0")
                     + Path.DirectorySeparatorChar + "powershell.exe";
        }

        /// <summary>
        /// 将要执行的 powershell 命令行。self-test 打印的就是这个字符串，
        /// 真实执行也用它 —— 保证"打印出来的"和"实际跑的"不可能不一致。
        /// </summary>
        private static string BuildCommandLine(string uninstallPs1Path, string installRoot)
        {
            StringBuilder sb = new StringBuilder(512);
            sb.Append('"').Append(GetPowerShellPath()).Append('"');
            sb.Append(" -NoProfile -ExecutionPolicy Bypass");
            sb.Append(" -File ").Append(QuoteArgument(uninstallPs1Path));
            sb.Append(" -Root ").Append(QuoteArgument(installRoot));
            return sb.ToString();
        }

        /// <summary>Windows 命令行参数引用：只在需要时加引号，内部引号翻倍（CreateProcess 规则）。</summary>
        private static string QuoteArgument(string value)
        {
            if (value == null) { return "\"\""; }
            bool needsQuotes = value.Length == 0;
            for (int i = 0; i < value.Length && !needsQuotes; i++)
            {
                char c = value[i];
                if (c == ' ' || c == '\t' || c == '"') { needsQuotes = true; }
            }
            if (!needsQuotes) { return value; }

            StringBuilder sb = new StringBuilder(value.Length + 8);
            sb.Append('"');
            int backslashes = 0;
            for (int i = 0; i < value.Length; i++)
            {
                char c = value[i];
                if (c == '\\')
                {
                    backslashes++;
                    continue;
                }
                if (c == '"')
                {
                    // 引号前的反斜杠要翻倍，再补一个转义引号
                    sb.Append('\\', backslashes * 2 + 1);
                    sb.Append('"');
                    backslashes = 0;
                    continue;
                }
                sb.Append('\\', backslashes);
                backslashes = 0;
                sb.Append(c);
            }
            // 结尾的反斜杠若紧跟结束引号，也要翻倍，否则会把结束引号转义掉
            sb.Append('\\', backslashes * 2);
            sb.Append('"');
            return sb.ToString();
        }

        /// <summary>
        /// 把内嵌资源**按原字节**写到 destPath。
        /// 一个字节都不动：源文件自带 UTF-8 BOM，重新编码会产生双 BOM（见文件头注释）。
        /// </summary>
        private static void ExtractResource(string resourceName, string destPath)
        {
            Assembly asm = Assembly.GetExecutingAssembly();
            using (Stream src = asm.GetManifestResourceStream(resourceName))
            {
                if (src == null)
                {
                    throw new InvalidOperationException("内嵌资源缺失：" + resourceName
                        + "（可用资源：" + string.Join(", ", asm.GetManifestResourceNames()) + "）");
                }
                using (FileStream fs = new FileStream(destPath, FileMode.Create, FileAccess.Write, FileShare.None))
                {
                    src.CopyTo(fs);
                }
            }
        }

        /// <summary>
        /// 等父进程（第 1 段）退出：每 200 ms 一次，最多 30 s。
        /// 超时不报错 —— 父进程可能已经被别的东西杀掉了，或者 PID 已复用；
        /// 继续卸载比卡死更符合用户预期（副本本来就要删掉安装根）。
        /// </summary>
        private static void WaitForParentExit(int parentPid)
        {
            if (parentPid <= 0) { return; }

            int waited = 0;
            while (waited < ParentWaitTotalMs)
            {
                bool stillRunning = false;
                try
                {
                    using (Process p = Process.GetProcessById(parentPid))
                    {
                        // HasExited 需要句柄；进程存在就说明还没退出。
                        stillRunning = !p.HasExited;
                    }
                }
                catch (ArgumentException)
                {
                    // 进程不存在（已退出）—— GetProcessById 抛 ArgumentException
                    stillRunning = false;
                }
                catch (InvalidOperationException)
                {
                    stillRunning = false;
                }

                if (!stillRunning) { return; }

                Thread.Sleep(ParentPollMs);
                waited += ParentPollMs;
            }
        }

        /// <summary>尽力删除目录：删不掉不抛异常（调用方只在准备阶段要求目录干净）。</summary>
        private static void DeleteDirectoryBestEffort(string dir)
        {
            for (int attempt = 0; attempt < 5; attempt++)
            {
                try
                {
                    if (!Directory.Exists(dir)) { return; }
                    Directory.Delete(dir, true);
                    return;
                }
                catch (Exception)
                {
                    // 上一轮副本的 exe 可能还被占用；等一会再试。
                    Thread.Sleep(200);
                }
            }
        }

        /// <summary>
        /// 延迟删除临时目录：本进程的 exe 就在里面，自己删不掉自己。
        /// 起一个**脱离的** cmd，先 ping 三次（约 2 s，不依赖 timeout.exe 的输入重定向）
        /// 等本进程退出，再 rmdir /s /q。
        /// </summary>
        private static void ScheduleTempDirCleanup(string tempDir)
        {
            try
            {
                // cmd.exe 的路径同样用环境变量拼（GetFolderPath 可能返回空串，见 GetPowerShellPath）
                string systemRoot = Environment.GetEnvironmentVariable("SystemRoot");
                if (string.IsNullOrEmpty(systemRoot))
                {
                    string systemDir = Environment.GetFolderPath(Environment.SpecialFolder.System);
                    systemRoot = string.IsNullOrEmpty(systemDir) ? @"C:\Windows" : Path.GetDirectoryName(systemDir);
                }
                string cmdExe = Path.Combine(systemRoot, "System32", "cmd.exe");
                if (!File.Exists(cmdExe)) { return; }

                // 延迟删除要**重试**：本进程刚退出时它的 exe 可能还被系统短暂持有，
                // 单次 rmdir 会删掉内容却留下空目录（实测：安装根旁边的
                // DshLauncherUninstall 目录卸载后还在，里面是空的）。
                // 所以循环三次，每次先 ping 等一下再 rmdir；目录真删掉了就提前退出。
                string loop = "ping -n 3 127.0.0.1 >nul"
                           + " & rmdir /s /q " + QuoteArgument(tempDir)
                           + " & ping -n 3 127.0.0.1 >nul"
                           + " & if exist " + QuoteArgument(tempDir) + " rmdir /s /q " + QuoteArgument(tempDir)
                           + " & ping -n 3 127.0.0.1 >nul"
                           + " & if exist " + QuoteArgument(tempDir) + " rmdir /s /q " + QuoteArgument(tempDir);

                // /S /c "<整条命令>"：/S 让 cmd 剥掉最外层一对引号，内层带空格的路径引号才不会被吃掉。
                ProcessStartInfo psi = new ProcessStartInfo(cmdExe, "/S /c " + QuoteArgument(loop));
                psi.UseShellExecute = false;
                psi.CreateNoWindow = true;
                Process.Start(psi);
            }
            catch (Exception)
            {
                // 清不掉临时目录不影响卸载结果，静默跳过（下次运行第 1 段会先删旧的）。
            }
        }

        /// <summary>打印用法并返回 2（契约：参数错误 = 2）。用法保持纯 ASCII，避免控制台代码页问题。</summary>
        private static int PrintUsageAndFail(string reason)
        {
            if (!string.IsNullOrEmpty(reason))
            {
                Console.Error.WriteLine("uninstall: " + reason);
            }
            Console.Error.WriteLine("usage: uninstall.exe");
            Console.Error.WriteLine("       uninstall.exe --self-test [--install-root <path>] [--temp-dir <path>]");
            Console.Error.WriteLine("       uninstall.exe --install-root <path> --parent-pid <pid> [--temp-dir <path>]   (internal)");
            Console.Error.Flush();
            return 2;
        }
    }
}
