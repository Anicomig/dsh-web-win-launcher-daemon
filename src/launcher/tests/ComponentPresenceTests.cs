// Task 8: 组件存在性（R3：组件缺失必须降级，不能报错）。
//
// 这个文件**必须测 TrayConfig 的 CanOpenConfigHost / HasDaemon 属性本身**。
// 只断言 File.Exists 是空转的：文件是测试自己刚建的，当然存在，永远绿，
// 什么都保护不了 —— 那正是计划正文特意警告的假测试。
//
// 判据只有一处：组件入口文件是否存在（File.Exists），不读任何清单。
using System;
using System.IO;
using System.Text;
using Xunit;
using LauncherPaths;
using DshLauncher.Tray;

namespace Tray.Tests
{
    public class ComponentPresenceTests
    {
        private static string NewRoot()
        {
            string root = Path.Combine(Path.GetTempPath(), "dsh-cp-" + Guid.NewGuid().ToString("N"));
            Directory.CreateDirectory(Path.Combine(root, "launcher"));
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

        private static ResolvedPaths ResolveIn(string root)
        {
            return PathResolver.Resolve(Path.Combine(root, "launcher"), null);
        }

        private static void WriteConfigJson(ResolvedPaths paths)
        {
            File.WriteAllText(paths.TrayJson,
                "{\r\n  \"daemonExe\": \"daemon\\\\DshLauncherDaemon.exe\",\r\n  \"webPort\": 3080\r\n}\r\n",
                new UTF8Encoding(false));
        }

        // 只装了 launcher：两个组件都不在 -> 两个标志都必须是 false。
        [Fact]
        public void NoConfigHostExe_CanOpenConfigHostIsFalse()
        {
            string root = NewRoot();
            try
            {
                ResolvedPaths paths = ResolveIn(root);
                WriteConfigJson(paths);

                TrayConfig cfg = TrayConfig.Load(paths);

                Assert.False(cfg.CanOpenConfigHost);
                Assert.False(cfg.HasDaemon);
            }
            finally
            {
                DeleteQuiet(root);
            }
        }

        // 装了 confighost + daemon：两个标志都必须是 true。
        [Fact]
        public void PresentConfigHostAndDaemon_BothFlagsTrue()
        {
            string root = NewRoot();
            try
            {
                Directory.CreateDirectory(Path.Combine(root, "confighost"));
                Directory.CreateDirectory(Path.Combine(root, "daemon"));
                ResolvedPaths paths = ResolveIn(root);
                WriteConfigJson(paths);

                File.WriteAllText(paths.ConfigHostExe, "x");
                File.WriteAllText(paths.DaemonExe, "x");

                TrayConfig cfg = TrayConfig.Load(paths);

                Assert.True(cfg.CanOpenConfigHost);
                Assert.True(cfg.HasDaemon);
            }
            finally
            {
                DeleteQuiet(root);
            }
        }

        // 半装：只删 confighost，daemon 仍在 -> 两个标志必须各自独立判定。
        [Fact]
        public void HalfInstall_FlagsAreIndependent()
        {
            string root = NewRoot();
            try
            {
                Directory.CreateDirectory(Path.Combine(root, "confighost"));
                Directory.CreateDirectory(Path.Combine(root, "daemon"));
                ResolvedPaths paths = ResolveIn(root);
                WriteConfigJson(paths);
                File.WriteAllText(paths.DaemonExe, "x");

                TrayConfig cfg = TrayConfig.Load(paths);

                Assert.False(cfg.CanOpenConfigHost);
                Assert.True(cfg.HasDaemon);

                // 反过来：补上 confighost、删掉 daemon
                File.WriteAllText(paths.ConfigHostExe, "x");
                File.Delete(paths.DaemonExe);
                TrayConfig cfg2 = TrayConfig.Load(paths);

                Assert.True(cfg2.CanOpenConfigHost);
                Assert.False(cfg2.HasDaemon);
            }
            finally
            {
                DeleteQuiet(root);
            }
        }
    }
}
