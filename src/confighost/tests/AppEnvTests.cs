// Task 9: AppEnv 的对外表面（interfaces.md §1.3 T9 行）。
//
// 这个测试项目把 AppEnv.cs 以 <Compile Include> 链接进来（它只依赖 PathResolver 与
// BCL，不依赖任何宿主类型），于是可以直接断言 AppEnv 的**实际转发关系**，
// 而不只是间接测 PathResolver。断言一律是「关系式」（A 必须等于 Paths 的某个字段），
// 不写死盘符/目录名 —— AppEnv.Paths 在测试进程里由 testhost 的 baseDirectory 推出，
// 那个安装根不是真的安装根，但转发关系与真实运行时完全相同。
using System;
using System.IO;
using Xunit;
using LauncherPaths;

namespace ConfigHost.Tests
{
    public class AppEnvTests
    {
        // ---------- 计划 Step 1 的用例：安装根是 exe 目录的上一级 ----------

        [Fact]
        public void 安装根是exe目录的上一级()
        {
            string root = Path.Combine(Path.GetTempPath(), "dsh-env-" + Guid.NewGuid().ToString("N"));
            try
            {
                Directory.CreateDirectory(Path.Combine(root, "confighost"));
                var p = PathResolver.Resolve(Path.Combine(root, "confighost"));
                Assert.Equal(root, p.InstallRoot);
                Assert.Equal(Path.Combine(root, "confighost", "DshConfigHost.exe"), p.ConfigHostExe);
                Assert.Equal(Path.Combine(root, "daemon", "DshLauncherDaemon.exe"), p.DaemonExe);
                Assert.Equal(Path.Combine(root, "launcher"), p.LauncherDir);
            }
            finally
            {
                try { Directory.Delete(root, true); } catch (IOException) { } catch (UnauthorizedAccessException) { }
            }
        }

        // ---------- AppEnv 必须暴露的 10 个成员（§1.3 T9 行）----------

        [Fact]
        public void Paths_IsResolvedAndNonNull()
        {
            Assert.NotNull(AppEnv.Paths);
            // 14 个字段都必须有值，否则下游 File.Exists / Path.Combine 会静默出错
            Assert.False(string.IsNullOrEmpty(AppEnv.Paths.InstallRoot));
            Assert.False(string.IsNullOrEmpty(AppEnv.Paths.DataDir));
            Assert.False(string.IsNullOrEmpty(AppEnv.Paths.DaemonConfig));
            Assert.False(string.IsNullOrEmpty(AppEnv.Paths.TrayJson));
            Assert.False(string.IsNullOrEmpty(AppEnv.Paths.DefaultsJson));
            Assert.False(string.IsNullOrEmpty(AppEnv.Paths.BackupDir));
        }

        [Fact]
        public void InstallRoot_ForwardsToPaths()
        {
            Assert.Equal(AppEnv.Paths.InstallRoot, AppEnv.InstallRoot);
        }

        [Fact]
        public void HostDir_IsTheExeDirectory()
        {
            Assert.Equal(AppContext.BaseDirectory.TrimEnd('\\'), AppEnv.HostDir);
        }

        [Fact]
        public void ConfigFile_IsInTheDataDirectory()
        {
            // 新布局的关键点：配置文件不再在安装根下，而在数据目录里
            Assert.Equal(AppEnv.Paths.DaemonConfig, AppEnv.ConfigFile);
            Assert.Equal(AppEnv.Paths.DataDir, Path.GetDirectoryName(AppEnv.ConfigFile));
            Assert.NotEqual(AppEnv.InstallRoot, Path.GetDirectoryName(AppEnv.ConfigFile));
        }

        [Fact]
        public void DaemonExe_IsInTheDaemonDirectory()
        {
            Assert.Equal(AppEnv.Paths.DaemonExe, AppEnv.DaemonExe);
            Assert.Equal(AppEnv.Paths.DaemonDir, Path.GetDirectoryName(AppEnv.DaemonExe));
            Assert.Equal(AppEnv.DaemonExeName, Path.GetFileName(AppEnv.DaemonExe));
        }

        [Fact]
        public void AutostartSrcDir_IsTheLauncherDirectory()
        {
            // 自启 .lnk 源文件现在随托盘 exe 一起在 launcher\ 下（不再是 autostart\）
            Assert.Equal(AppEnv.Paths.LauncherDir, AppEnv.AutostartSrcDir);
            Assert.Equal(Path.Combine(AppEnv.InstallRoot, "launcher"), AppEnv.AutostartSrcDir);
        }

        [Fact]
        public void DefaultsPath_IsInTheDataDirectory()
        {
            Assert.Equal(AppEnv.Paths.DefaultsJson, AppEnv.DefaultsPath);
            Assert.Equal(AppEnv.Paths.DataDir, Path.GetDirectoryName(AppEnv.DefaultsPath));
            Assert.Equal(AppEnv.DefaultsFile, Path.GetFileName(AppEnv.DefaultsPath));
        }

        [Fact]
        public void BackupDir_IsInTheDataDirectory()
        {
            Assert.Equal(AppEnv.Paths.BackupDir, AppEnv.BackupDir);
            Assert.Equal(AppEnv.Paths.DataDir, Path.GetDirectoryName(AppEnv.BackupDir));
            Assert.Equal("_backup", Path.GetFileName(AppEnv.BackupDir));
        }

        [Fact]
        public void TrayJsonPath_IsInTheDataDirectory()
        {
            // 「打开方式」写的 DshLauncher.json 现在在数据目录里
            Assert.Equal(AppEnv.Paths.TrayJson, AppEnv.TrayJsonPath);
            Assert.Equal(AppEnv.Paths.DataDir, Path.GetDirectoryName(AppEnv.TrayJsonPath));
            Assert.Equal("DshLauncher.json", Path.GetFileName(AppEnv.TrayJsonPath));
        }

        [Fact]
        public void ConfigExists_TracksConfigFile()
        {
            Assert.Equal(File.Exists(AppEnv.ConfigFile), AppEnv.ConfigExists);
        }

        [Fact]
        public void StartupDir_IsNotDerivedFromTheInstallRoot()
        {
            // Startup 目录与安装位置无关，仍来自 SpecialFolder
            Assert.Equal(Environment.GetFolderPath(Environment.SpecialFolder.Startup), AppEnv.StartupDir);
        }

        // ---------- 计划 Step 4 的 daemonExe 相对化规则 ----------

        [Fact]
        public void ToRelativeDaemonExe_StripsTheInstallRootPrefix()
        {
            string abs = Path.Combine(AppEnv.InstallRoot, "daemon", AppEnv.DaemonExeName);
            Assert.Equal(Path.Combine("daemon", AppEnv.DaemonExeName),
                AppEnv.ToRelativeDaemonExe(abs));
        }

        [Fact]
        public void ToRelativeDaemonExe_StripsThePrefixCaseInsensitively()
        {
            string abs = AppEnv.InstallRoot.ToUpperInvariant() + "\\daemon\\" + AppEnv.DaemonExeName;
            Assert.Equal(Path.Combine("daemon", AppEnv.DaemonExeName),
                AppEnv.ToRelativeDaemonExe(abs));
        }

        [Fact]
        public void ToRelativeDaemonExe_KeepsAbsolutePathsOutsideTheRoot()
        {
            // 安装根之外的绝对路径无法相对化 → 原样保留（旧布局/手工指向的安装）
            string outside = Path.Combine(Path.GetPathRoot(Path.GetTempPath()), "elsewhere", AppEnv.DaemonExeName);
            Assert.Equal(outside, AppEnv.ToRelativeDaemonExe(outside));
        }

        [Fact]
        public void ToRelativeDaemonExe_KeepsAlreadyRelativePaths()
        {
            // 托盘 T8 写进 JSON 的就是相对形式；再写一遍不能变成绝对路径
            string rel = Path.Combine("daemon", AppEnv.DaemonExeName);
            Assert.Equal(rel, AppEnv.ToRelativeDaemonExe(rel));
        }

        [Fact]
        public void ToRelativeDaemonExe_NullOrEmpty_BecomesEmpty()
        {
            Assert.Equal(string.Empty, AppEnv.ToRelativeDaemonExe(null));
            Assert.Equal(string.Empty, AppEnv.ToRelativeDaemonExe(""));
            Assert.Equal(string.Empty, AppEnv.ToRelativeDaemonExe("   "));
        }

        [Fact]
        public void ToRelativeDaemonExe_DoesNotMistakeASiblingDirectoryForTheRoot()
        {
            // 前缀匹配必须是「安装根 + \」而不是裸字符串前缀：<root>2\... 不在根下
            string sibling = AppEnv.InstallRoot + "2\\daemon\\" + AppEnv.DaemonExeName;
            Assert.Equal(sibling, AppEnv.ToRelativeDaemonExe(sibling));
        }
    }
}
