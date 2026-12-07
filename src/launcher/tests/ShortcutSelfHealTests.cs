// Task 8: 快捷方式自愈（Review Focus #1）。
//
// 用户会把整个安装目录拖到别处。.lnk 里是绝对路径（Windows 快捷方式格式强制），
// 搬走后必然失效 —— 用户不该被要求跑任何修复脚本，托盘重启时顺手修好即可。
//
// 这些测试**不只断言文件存在**，还通过 WScript.Shell COM 读回 TargetPath，
// 否则"建了但指错"能蒙混过关。
//
// ⚠️ 依赖 WScript.Shell COM：交互式桌面会话一定可用；无桌面的 CI 里可能不可用。
// 那种情况下 EnsureAll 按设计**吞掉异常**（自愈失败不该让托盘起不来），本组测试会失败。
// 若要在无桌面 CI 上跑，应打 [Trait("Category","RequiresDesktop")] 并在 CI 排除，
// **不要为了让 CI 绿而删掉它**。
using System;
using System.IO;
using System.Reflection;
using Xunit;
using LauncherPaths;
using DshLauncher.Tray;

namespace Tray.Tests
{
    public class ShortcutSelfHealTests
    {
        // 读 .lnk 的 TargetPath（与生产实现同一套 COM late binding，但独立写一遍：
        // 直接复用实现里的私有方法会让"读回的值"与"写入的值"共享同一个 bug）。
        private static string ReadTarget(string lnkPath)
        {
            Type t = Type.GetTypeFromProgID("WScript.Shell");
            Assert.True(t != null, "WScript.Shell COM 不可用（无桌面会话？）");
            object shell = Activator.CreateInstance(t);
            object lnk = t.InvokeMember("CreateShortcut", BindingFlags.InvokeMethod,
                null, shell, new object[] { lnkPath });
            return (string)lnk.GetType().InvokeMember("TargetPath",
                BindingFlags.GetProperty, null, lnk, null);
        }

        // 伪造一个"搬走后残留的旧快捷方式"：指向一个不存在的老位置。
        private static void PointShortcutAt(string lnkPath, string target)
        {
            Type t = Type.GetTypeFromProgID("WScript.Shell");
            object shell = Activator.CreateInstance(t);
            object sc = t.InvokeMember("CreateShortcut", BindingFlags.InvokeMethod,
                null, shell, new object[] { lnkPath });
            sc.GetType().InvokeMember("TargetPath", BindingFlags.SetProperty,
                null, sc, new object[] { target });
            sc.GetType().InvokeMember("Save", BindingFlags.InvokeMethod, null, sc, null);
        }

        private static void Prepare(string root, out ResolvedPaths paths)
        {
            Directory.CreateDirectory(Path.Combine(root, "launcher"));
            Directory.CreateDirectory(Path.Combine(root, "daemon"));
            Directory.CreateDirectory(Path.Combine(root, "data"));
            paths = PathResolver.Resolve(Path.Combine(root, "launcher"), null);
            File.WriteAllText(paths.TrayExe, "x");
            File.WriteAllText(paths.DaemonExe, "x");
            File.WriteAllText(Path.Combine(paths.LauncherDir, "LaunchDshLauncherDaemon.vbs"), "x");
        }

        private static string NewRoot()
        {
            return Path.Combine(Path.GetTempPath(), "dsh-lnk-" + Guid.NewGuid().ToString("N"));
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

        [Fact]
        public void MissingShortcuts_AreRecreatedWithCorrectTargets()
        {
            string root = NewRoot();
            ResolvedPaths paths;
            Prepare(root, out paths);
            try
            {
                System.Collections.Generic.IList<string> fixedList = ShortcutSelfHeal.EnsureAll(paths);
                Assert.NotEmpty(fixedList);

                // 不只看存在，还要看**指向对不对**
                Assert.Equal(paths.TrayExe, ReadTarget(Path.Combine(root, "DshLauncher.lnk")));
                Assert.Equal(paths.DaemonExe, ReadTarget(Path.Combine(root, "DshLauncherDaemon.lnk")));
                Assert.Equal(paths.TrayExe, ReadTarget(Path.Combine(paths.LauncherDir, "LaunchDshLauncher.lnk")));
                Assert.Equal(Path.Combine(paths.LauncherDir, "LaunchDshLauncherDaemon.vbs"),
                    ReadTarget(Path.Combine(paths.LauncherDir, "LaunchDshLauncherDaemon.lnk")));
            }
            finally
            {
                DeleteQuiet(root);
            }
        }

        [Fact]
        public void AlreadyCorrectShortcuts_AreNotRewritten()
        {
            string root = NewRoot();
            ResolvedPaths paths;
            Prepare(root, out paths);
            try
            {
                ShortcutSelfHeal.EnsureAll(paths);
                System.Collections.Generic.IList<string> second = ShortcutSelfHeal.EnsureAll(paths);
                Assert.Empty(second);   // 第二次没有任何东西需要修
            }
            finally
            {
                DeleteQuiet(root);
            }
        }

        // Review Focus #1 的核心场景：整个目录搬走后，旧 .lnk 指向老路径。
        [Fact]
        public void MovedInstall_RepairsStaleTargets()
        {
            string root = NewRoot();
            ResolvedPaths paths;
            Prepare(root, out paths);
            try
            {
                ShortcutSelfHeal.EnsureAll(paths);

                string lnk = Path.Combine(root, "DshLauncher.lnk");
                PointShortcutAt(lnk, @"D:\old\gone\DshLauncher.exe");
                Assert.Equal(@"D:\old\gone\DshLauncher.exe", ReadTarget(lnk));

                System.Collections.Generic.IList<string> repaired = ShortcutSelfHeal.EnsureAll(paths);

                Assert.Contains("DshLauncher.lnk", repaired);
                Assert.Equal(paths.TrayExe, ReadTarget(lnk));
            }
            finally
            {
                DeleteQuiet(root);
            }
        }

        // 目标文件不存在 -> 跳过，不造指向不存在文件的快捷方式。
        [Fact]
        public void MissingTargetFile_IsSkippedNotCreated()
        {
            string root = NewRoot();
            ResolvedPaths paths;
            Prepare(root, out paths);
            try
            {
                File.Delete(paths.DaemonExe);

                System.Collections.Generic.IList<string> fixedList = ShortcutSelfHeal.EnsureAll(paths);

                string daemonLnk = Path.Combine(root, "DshLauncherDaemon.lnk");
                Assert.False(File.Exists(daemonLnk), "daemon 不存在时不得创建指向它的快捷方式");
                Assert.DoesNotContain("DshLauncherDaemon.lnk", fixedList);

                // 其它三个照旧修好（vbs 仍在）
                Assert.Equal(paths.TrayExe, ReadTarget(Path.Combine(root, "DshLauncher.lnk")));
                Assert.Equal(Path.Combine(paths.LauncherDir, "LaunchDshLauncherDaemon.vbs"),
                    ReadTarget(Path.Combine(paths.LauncherDir, "LaunchDshLauncherDaemon.lnk")));
            }
            finally
            {
                DeleteQuiet(root);
            }
        }

        // 任何异常都必须被吞掉：自愈失败不该让托盘起不来。
        // 用一个"根目录不存在"的 paths 触发写盘失败。
        [Fact]
        public void BrokenEnvironment_NeverThrows()
        {
            string root = NewRoot();
            ResolvedPaths paths;
            Prepare(root, out paths);
            try
            {
                // 安装根整个删掉：.lnk 写到不存在的目录必然失败。
                DeleteQuiet(root);

                System.Collections.Generic.IList<string> fixedList = ShortcutSelfHeal.EnsureAll(paths);
                Assert.NotNull(fixedList);
            }
            finally
            {
                DeleteQuiet(root);
            }
        }
    }
}
