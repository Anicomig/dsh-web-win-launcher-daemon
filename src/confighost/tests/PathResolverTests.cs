// Task 6: the ConfigHost side of the shared path resolver.
//
// Same contract as src/launcher/tests/PathResolverTests.cs — both projects compile the
// SAME src/shared/PathResolver.cs, so both assert the SAME normative cases from
// docs/path-rules.md §3 (F1–F6) and interfaces.md §1.2 (the 14 fields). The duplication
// is deliberate: the plan requires the F1–F6 coverage in each test project, and a
// consumer of this file (T9's AppEnv tests) should not have to reach into the tray's
// test project. The tray copy additionally carries the normalization edge cases.
//
// Method names are ASCII; comments are Chinese to match the rest of the repo.
using System;
using System.IO;
using System.Reflection;
using Xunit;
using LauncherPaths;

namespace ConfigHost.Tests
{
    public class PathResolverTests
    {
        /// <summary>Serializes the tests that depend on process-wide environment state.</summary>
        private static readonly object EnvGate = new object();

        // interfaces.md §1.2 — exactly these 14, in this order.
        private static readonly string[] FieldNames = new string[]
        {
            "InstallRoot", "DataDir", "LogDir", "LauncherDir", "DaemonDir", "ConfigHostDir",
            "DaemonExe", "TrayExe", "ConfigHostExe", "DaemonConfig", "TrayJson",
            "DefaultsJson", "InstallJson", "BackupDir"
        };

        // ---------- helpers ----------

        private static string NewRoot()
        {
            string root = Path.Combine(Path.GetTempPath(), "dsh-pr-" + Guid.NewGuid().ToString("N"));
            Directory.CreateDirectory(Path.Combine(root, "launcher"));
            Directory.CreateDirectory(Path.Combine(root, "daemon"));
            Directory.CreateDirectory(Path.Combine(root, "confighost"));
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

        private static string AppDataDshLauncher()
        {
            return Path.Combine(
                Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), "DshLauncher");
        }

        private static void WithEnv(string envValue, Action action)
        {
            lock (EnvGate)
            {
                string saved = Environment.GetEnvironmentVariable(PathResolver.DataDirEnvVar);
                try
                {
                    Environment.SetEnvironmentVariable(PathResolver.DataDirEnvVar, envValue);
                    action();
                }
                finally
                {
                    Environment.SetEnvironmentVariable(PathResolver.DataDirEnvVar, saved);
                }
            }
        }

        /// <summary>PowerShell's Join-Path, as an oracle independent of the implementation.</summary>
        private static string JoinPathLikePowerShell(string basePath, string child)
        {
            string b = basePath.Replace('/', '\\');
            string c = child.Replace('/', '\\');
            int i = 0;
            while (i < c.Length && c[i] == '\\') i++;
            string tail = c.Substring(i);
            if (b.Length > 0 && b[b.Length - 1] == '\\') return b + tail;
            return b + "\\" + tail;
        }

        // ---------- the constant ----------

        [Fact]
        public void DataDirEnvVar_HasTheFrozenName()
        {
            Assert.Equal("DSH_LAUNCHER_DATA", PathResolver.DataDirEnvVar);
        }

        // ---------- F1 ----------

        // F1：<t>\launcher、无 override、无环境变量、<root>\data 不存在 → %APPDATA%\DshLauncher
        [Fact]
        public void F1_NoDataDir_UsesAppData()
        {
            string root = NewRoot();
            try
            {
                WithEnv(null, delegate
                {
                    ResolvedPaths p = PathResolver.Resolve(Path.Combine(root, "launcher"));
                    Assert.Equal(root, p.InstallRoot);
                    Assert.Equal(AppDataDshLauncher(), p.DataDir);
                });
            }
            finally
            {
                DeleteQuiet(root);
            }
        }

        // ---------- F2 ----------

        // F2：<root>\data 目录存在 → 用它；同时逐字段校验 §1.2 的 14 个字段
        [Fact]
        public void F2_DataDirExists_IsUsedAndAllFieldsAreCorrect()
        {
            string root = NewRoot();
            try
            {
                string data = Path.Combine(root, "data");
                Directory.CreateDirectory(data);
                WithEnv(null, delegate
                {
                    ResolvedPaths p = PathResolver.Resolve(Path.Combine(root, "launcher"));

                    Assert.Equal(root, p.InstallRoot);
                    Assert.Equal(data, p.DataDir);
                    Assert.Equal(Path.Combine(root, "log"), p.LogDir);
                    Assert.Equal(Path.Combine(root, "launcher"), p.LauncherDir);
                    Assert.Equal(Path.Combine(root, "daemon"), p.DaemonDir);
                    Assert.Equal(Path.Combine(root, "confighost"), p.ConfigHostDir);
                    Assert.Equal(Path.Combine(root, "daemon", "DshLauncherDaemon.exe"), p.DaemonExe);
                    Assert.Equal(Path.Combine(root, "launcher", "DshLauncher.exe"), p.TrayExe);
                    Assert.Equal(Path.Combine(root, "confighost", "DshConfigHost.exe"), p.ConfigHostExe);
                    Assert.Equal(Path.Combine(data, "DshLauncherDaemon_Config.ps1"), p.DaemonConfig);
                    Assert.Equal(Path.Combine(data, "DshLauncher.json"), p.TrayJson);
                    Assert.Equal(Path.Combine(data, "defaults.json"), p.DefaultsJson);
                    Assert.Equal(Path.Combine(data, "install.json"), p.InstallJson);
                    Assert.Equal(Path.Combine(data, "_backup"), p.BackupDir);
                });
            }
            finally
            {
                DeleteQuiet(root);
            }
        }

        // ---------- F3 ----------

        // F3：显式 override 赢过一切（包括已存在的 <root>\data）
        [Fact]
        public void F3_ExplicitOverride_Wins()
        {
            string root = NewRoot();
            try
            {
                Directory.CreateDirectory(Path.Combine(root, "data"));
                string other = Path.Combine(root, "other");
                Directory.CreateDirectory(other);
                WithEnv(null, delegate
                {
                    ResolvedPaths p = PathResolver.Resolve(Path.Combine(root, "launcher"), other);
                    Assert.Equal(root, p.InstallRoot);
                    Assert.Equal(other, p.DataDir);
                });
            }
            finally
            {
                DeleteQuiet(root);
            }
        }

        // ---------- F4 ----------

        // F4：exeDir=<root>\daemon 推出来的 installRoot 与从 launcher 推出的一致（R2 的核心）
        [Fact]
        public void F4_DaemonComponent_YieldsSameRoot()
        {
            string root = NewRoot();
            try
            {
                Directory.CreateDirectory(Path.Combine(root, "data"));
                WithEnv(null, delegate
                {
                    ResolvedPaths p = PathResolver.Resolve(Path.Combine(root, "daemon"));
                    Assert.Equal(root, p.InstallRoot);
                    Assert.Equal(Path.Combine(root, "data"), p.DataDir);
                    Assert.Equal(Path.Combine(root, "daemon"), p.DaemonDir);
                    Assert.Equal(Path.Combine(root, "daemon", "DshLauncherDaemon.exe"), p.DaemonExe);
                });
            }
            finally
            {
                DeleteQuiet(root);
            }
        }

        // ---------- F5 ----------

        // F5：exeDir=<root>\confighost、无 <root>\data → %APPDATA%\DshLauncher
        [Fact]
        public void F5_ConfigHostComponent_UsesAppData()
        {
            string root = NewRoot();
            try
            {
                WithEnv(null, delegate
                {
                    ResolvedPaths p = PathResolver.Resolve(Path.Combine(root, "confighost"));
                    Assert.Equal(root, p.InstallRoot);
                    Assert.Equal(AppDataDshLauncher(), p.DataDir);
                    Assert.Equal(Path.Combine(root, "confighost"), p.ConfigHostDir);
                    Assert.Equal(Path.Combine(root, "confighost", "DshConfigHost.exe"), p.ConfigHostExe);
                });
            }
            finally
            {
                DeleteQuiet(root);
            }
        }

        // ---------- F6 ----------

        // F6：DSH_LAUNCHER_DATA 赢过"<root>\data 存在"，但输给显式 override
        [Fact]
        public void F6_EnvVar_WinsOverRootData_LosesToExplicitOverride()
        {
            string root = NewRoot();
            try
            {
                Directory.CreateDirectory(Path.Combine(root, "data"));
                string envData = Path.Combine(root, "env");
                string other = Path.Combine(root, "other");
                Directory.CreateDirectory(other);
                WithEnv(envData, delegate
                {
                    ResolvedPaths p = PathResolver.Resolve(Path.Combine(root, "launcher"));
                    Assert.Equal(envData, p.DataDir);
                    Assert.Equal(Path.Combine(envData, "install.json"), p.InstallJson);

                    ResolvedPaths q = PathResolver.Resolve(Path.Combine(root, "launcher"), other);
                    Assert.Equal(other, q.DataDir);
                });
            }
            finally
            {
                DeleteQuiet(root);
            }
        }

        // ---------- purity / verbatim / field set ----------

        // Resolve(exeDir, dataDirOverride) 是纯函数：环境变量指向 env，override 传空
        // → 必须落到 <root>\data，而不是 env。
        [Fact]
        public void TwoArgOverload_DoesNotReadEnvVar()
        {
            string root = NewRoot();
            try
            {
                Directory.CreateDirectory(Path.Combine(root, "data"));
                string envData = Path.Combine(root, "env");
                WithEnv(envData, delegate
                {
                    ResolvedPaths p = PathResolver.Resolve(Path.Combine(root, "launcher"), null);
                    Assert.Equal(Path.Combine(root, "data"), p.DataDir);

                    ResolvedPaths q = PathResolver.Resolve(Path.Combine(root, "launcher"), string.Empty);
                    Assert.Equal(Path.Combine(root, "data"), q.DataDir);
                    Assert.NotEqual(envData, p.DataDir);
                });
            }
            finally
            {
                DeleteQuiet(root);
            }
        }

        // T5 的 override 逐字使用：不 TrimEnd、不绝对化、不改斜杠（T7 会逐字段比对）。
        [Fact]
        public void Override_IsUsedVerbatim()
        {
            string root = NewRoot();
            try
            {
                string[] overrides = new string[]
                {
                    root + "\\trailing\\",
                    root + "\\double\\\\",
                    root + "/forward/",
                    "relative",
                    "relative\\",
                    " ",
                };
                foreach (string ov in overrides)
                {
                    ResolvedPaths p = PathResolver.Resolve(Path.Combine(root, "launcher"), ov);
                    Assert.Equal(ov, p.DataDir);
                    Assert.Equal(JoinPathLikePowerShell(ov, "install.json"), p.InstallJson);
                    Assert.Equal(JoinPathLikePowerShell(ov, "DshLauncher.json"), p.TrayJson);
                    Assert.Equal(JoinPathLikePowerShell(ov, "defaults.json"), p.DefaultsJson);
                    Assert.Equal(JoinPathLikePowerShell(ov, "DshLauncherDaemon_Config.ps1"), p.DaemonConfig);
                    Assert.Equal(JoinPathLikePowerShell(ov, "_backup"), p.BackupDir);
                }
            }
            finally
            {
                DeleteQuiet(root);
            }
        }

        // §1.2：恰好 14 个 public string 属性，名字逐字一致，顺序与表格一致。
        [Fact]
        public void ResolvedPaths_HasExactlyTheFourteenFieldsInOrder()
        {
            PropertyInfo[] props = typeof(ResolvedPaths).GetProperties(
                BindingFlags.Public | BindingFlags.Instance);
            Assert.Equal(14, props.Length);
            for (int i = 0; i < FieldNames.Length; i++)
            {
                Assert.Equal(FieldNames[i], props[i].Name);
                Assert.Equal(typeof(string), props[i].PropertyType);
            }
        }

        // 14 个字段都不以 '\' 结尾（T5 记录明确要求）。
        [Fact]
        public void NoFieldEndsWithBackslash()
        {
            string root = NewRoot();
            try
            {
                Directory.CreateDirectory(Path.Combine(root, "data"));
                ResolvedPaths[] samples = new ResolvedPaths[]
                {
                    PathResolver.Resolve(Path.Combine(root, "launcher")),
                    PathResolver.Resolve(Path.Combine(root, "daemon")),
                    PathResolver.Resolve(Path.Combine(root, "confighost")),
                    PathResolver.Resolve(Path.Combine(root, "launcher") + "\\"),
                };
                for (int s = 0; s < samples.Length; s++)
                {
                    for (int i = 0; i < FieldNames.Length; i++)
                    {
                        PropertyInfo pi = typeof(ResolvedPaths).GetProperty(FieldNames[i]);
                        string v = (string)pi.GetValue(samples[s], null);
                        Assert.False(string.IsNullOrEmpty(v), FieldNames[i] + " 不得为空");
                        Assert.False(v.EndsWith("\\", StringComparison.Ordinal), FieldNames[i] + " 不得以 \\ 结尾");
                    }
                }
            }
            finally
            {
                DeleteQuiet(root);
            }
        }
    }
}
