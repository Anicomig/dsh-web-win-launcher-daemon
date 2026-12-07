// Task 8: TrayConfig 的路径契约（R2：安装位置靠相对推导）。
//
// 这里测的是**真实行为**，不是 File.Exists 空转：
//   * daemonExe 的三种 JSON 值（相对 / 旧版绝对 / 空）如何解析
//   * 字段 DaemonExePath 必须保持**绝对**（进程启动器用它），而写回 JSON 时必须是相对路径
//   * RefreshPortFromDaemonConfig 也必须走同一条相对化路径 —— 否则刷新端口时会把绝对路径
//     写回去，R2 与 E2E 的相对路径断言会随机失败
//
// 方法名用 ASCII（计划要求）；注释用中文。
//
// 环境变量：全部用 PathResolver.Resolve(dir, null) 这个纯重载，不用读
// DSH_LAUNCHER_DATA 的单参重载 —— 同进程里 PathResolverTests 会临时改写那个环境变量
// （xUnit 并行跑测试类），用纯重载才能保证这些断言与进程全局状态无关。
using System;
using System.IO;
using System.Text;
using Xunit;
using LauncherPaths;
using DshLauncher.Tray;

namespace Tray.Tests
{
    public class TrayConfigTests
    {
        // ---------- helpers ----------

        private static string NewRoot()
        {
            string root = Path.Combine(Path.GetTempPath(), "dsh-tc-" + Guid.NewGuid().ToString("N"));
            Directory.CreateDirectory(Path.Combine(root, "launcher"));
            Directory.CreateDirectory(Path.Combine(root, "daemon"));
            Directory.CreateDirectory(Path.Combine(root, "data"));
            return root;
        }

        private static void DeleteQuiet(string dir)
        {
            try
            {
                if (dir != null && Directory.Exists(dir)) Directory.Delete(dir, true);
            }
            catch (IOException) { }
            catch (UnauthorizedAccessException) { }
        }

        private static void WriteUtf8NoBom(string path, string text)
        {
            File.WriteAllText(path, text, new UTF8Encoding(false));
        }

        private static ResolvedPaths ResolveIn(string root)
        {
            // 纯重载：不读环境变量。
            return PathResolver.Resolve(Path.Combine(root, "launcher"), null);
        }

        // ---------- Review Focus #5：相对路径与旧版绝对路径都要能读 ----------

        [Fact]
        public void RelativeDaemonExe_ResolvesAgainstInstallRoot()
        {
            string root = NewRoot();
            try
            {
                ResolvedPaths paths = ResolveIn(root);
                string resolved = TrayConfig.ResolveDaemonExe(paths, @"daemon\DshLauncherDaemon.exe");
                Assert.Equal(Path.Combine(root, "daemon", "DshLauncherDaemon.exe"), resolved);
                Assert.Equal(paths.DaemonExe, resolved);
            }
            finally
            {
                DeleteQuiet(root);
            }
        }

        [Fact]
        public void AbsoluteDaemonExe_IsKeptAsIs()
        {
            string root = NewRoot();
            try
            {
                ResolvedPaths paths = ResolveIn(root);
                string abs = @"D:\old\place\DshLauncherDaemon.exe";
                Assert.Equal(abs, TrayConfig.ResolveDaemonExe(paths, abs));
            }
            finally
            {
                DeleteQuiet(root);
            }
        }

        [Fact]
        public void EmptyDaemonExe_FallsBackToDefault()
        {
            string root = NewRoot();
            try
            {
                ResolvedPaths paths = ResolveIn(root);
                Assert.Equal(paths.DaemonExe, TrayConfig.ResolveDaemonExe(paths, ""));
                Assert.Equal(paths.DaemonExe, TrayConfig.ResolveDaemonExe(paths, null));
                Assert.Equal(paths.DaemonExe, TrayConfig.ResolveDaemonExe(paths, "   "));
            }
            finally
            {
                DeleteQuiet(root);
            }
        }

        // ---------- 关键：字段绝对、序列化相对 ----------

        // JSON 里存的是相对路径 -> DaemonExePath 必须是**绝对**路径（DaemonController
        // 用它 File.Exists / si.FileName）。
        [Fact]
        public void DaemonExePath_StaysAbsolute_WhenJsonStoresRelativePath()
        {
            string root = NewRoot();
            try
            {
                ResolvedPaths paths = ResolveIn(root);
                WriteUtf8NoBom(paths.TrayJson,
                    "{\r\n  \"daemonExe\": \"daemon\\\\DshLauncherDaemon.exe\",\r\n  \"webPort\": 3080\r\n}\r\n");

                TrayConfig cfg = TrayConfig.Load(paths);

                Assert.Equal(paths.TrayJson, cfg.ConfigFilePath);
                Assert.Equal(paths.DaemonExe, cfg.DaemonExePath);
                Assert.True(Path.IsPathRooted(cfg.DaemonExePath), "DaemonExePath 必须是绝对路径");
                Assert.Equal(Path.Combine(root, "daemon", "DshLauncherDaemon.exe"), cfg.DaemonExePath);
            }
            finally
            {
                DeleteQuiet(root);
            }
        }

        [Fact]
        public void ToRelativeDaemonExe_StripsInstallRoot()
        {
            string root = NewRoot();
            try
            {
                ResolvedPaths paths = ResolveIn(root);
                string rel = TrayConfig.ToRelativeDaemonExe(paths, paths.DaemonExe);
                Assert.Equal(@"daemon\DshLauncherDaemon.exe", rel);
                Assert.False(Path.IsPathRooted(rel), "相对化之后不得再是绝对路径");
            }
            finally
            {
                DeleteQuiet(root);
            }
        }

        [Fact]
        public void ToRelativeDaemonExe_KeepsForeignAbsolutePath()
        {
            string root = NewRoot();
            try
            {
                ResolvedPaths paths = ResolveIn(root);
                string foreign = @"D:\somewhere\else\DshLauncherDaemon.exe";
                Assert.Equal(foreign, TrayConfig.ToRelativeDaemonExe(paths, foreign));
                Assert.Equal(string.Empty, TrayConfig.ToRelativeDaemonExe(paths, null));
                Assert.Equal(string.Empty, TrayConfig.ToRelativeDaemonExe(paths, ""));
            }
            finally
            {
                DeleteQuiet(root);
            }
        }

        // BuildJson 写出的 daemonExe 必须是相对安装根的相对路径（R2）。
        [Fact]
        public void BuildJson_WritesRelativeDaemonExe()
        {
            string root = NewRoot();
            try
            {
                ResolvedPaths paths = ResolveIn(root);
                string json = TrayConfig.BuildJson(paths, paths.DaemonExe, 3080, "browser", "");

                Assert.Contains("\"daemonExe\": \"daemon\\\\DshLauncherDaemon.exe\"", json);
                Assert.DoesNotContain(paths.InstallRoot, json);
            }
            finally
            {
                DeleteQuiet(root);
            }
        }

        // 刷新端口是第二个写 JSON 的地方：它必须同样相对化，否则绝对路径会被写回去。
        [Fact]
        public void RefreshPort_WritesRelativeDaemonExeAndNewPort()
        {
            string root = NewRoot();
            try
            {
                ResolvedPaths paths = ResolveIn(root);
                WriteUtf8NoBom(paths.TrayJson,
                    "{\r\n  \"daemonExe\": \"daemon\\\\DshLauncherDaemon.exe\",\r\n  \"webPort\": 3080,\r\n"
                    + "  \"openMode\": \"app\",\r\n  \"edgeAppId\": \"abcdefghijklmnopabcdefghijklmnop\"\r\n}\r\n");
                WriteUtf8NoBom(paths.DaemonConfig,
                    "$CONFIG_PORT = 4000\r\n$CONFIG_HOST = \"127.0.0.1\"\r\n");

                TrayConfig cfg = TrayConfig.Load(paths);
                Assert.Equal(3080, cfg.WebPort);
                Assert.Equal(paths.DaemonExe, cfg.DaemonExePath);

                Assert.True(cfg.RefreshPortFromDaemonConfig(), "端口从 3080 变到 4000，必须返回 true");
                Assert.Equal(4000, cfg.WebPort);

                string text = File.ReadAllText(paths.TrayJson);
                Assert.Contains("\"webPort\": 4000", text);
                Assert.Contains("\"daemonExe\": \"daemon\\\\DshLauncherDaemon.exe\"", text);
                Assert.DoesNotContain(paths.InstallRoot, text);

                // 刷新端口不得抹掉「打开方式」
                Assert.Contains("\"openMode\": \"app\"", text);
                Assert.Contains("\"edgeAppId\": \"abcdefghijklmnopabcdefghijklmnop\"", text);
            }
            finally
            {
                DeleteQuiet(root);
            }
        }
    }
}
