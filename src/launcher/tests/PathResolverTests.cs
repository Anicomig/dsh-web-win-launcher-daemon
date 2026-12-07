// Task 6: shared C# path resolver — the normative F1-F6 cases plus the normalization
// edge cases that the PS/C# parity test (Task 7) will exercise.
//
// The contract is docs/path-rules.md (F1-F6 + the 14 field names) and interfaces.md
// §1.1/§1.2. Method names are ASCII on purpose (the plan asks for it); comments are
// Chinese to match the rest of the repo.
//
// NOTE ON THE ENVIRONMENT VARIABLE: Resolve(exeDir) reads DSH_LAUNCHER_DATA, which is
// process-global state. Every test here takes PathResolverTests.EnvGate so an env-var
// test can never interleave with a test that asserts the variable is absent. The other
// overload, Resolve(exeDir, dataDirOverride), is pure and never reads it — one test
// below pins exactly that.
using System;
using System.Collections.Generic;
using System.IO;
using System.Reflection;
using Xunit;
using LauncherPaths;

namespace Tray.Tests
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

        /// <summary>Reads every one of the 14 properties through reflection.</summary>
        private static Dictionary<string, string> ReadAll(ResolvedPaths paths)
        {
            Dictionary<string, string> values = new Dictionary<string, string>(StringComparer.Ordinal);
            for (int i = 0; i < FieldNames.Length; i++)
            {
                PropertyInfo pi = typeof(ResolvedPaths).GetProperty(
                    FieldNames[i], BindingFlags.Public | BindingFlags.Instance);
                Assert.True(pi != null, "ResolvedPaths 缺少属性 " + FieldNames[i]);
                Assert.Equal(typeof(string), pi.PropertyType);
                values[FieldNames[i]] = (string)pi.GetValue(paths, null);
            }
            return values;
        }

        /// <summary>
        /// Runs <paramref name="action"/> with DSH_LAUNCHER_DATA cleared (or set to
        /// <paramref name="envValue"/>), restoring the previous value afterwards.
        /// </summary>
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

                    // 优先级 1 > 2
                    ResolvedPaths q = PathResolver.Resolve(Path.Combine(root, "launcher"), other);
                    Assert.Equal(other, q.DataDir);
                });
            }
            finally
            {
                DeleteQuiet(root);
            }
        }

        // ---------- purity of the two-argument overload ----------

        // Resolve(exeDir, dataDirOverride) 必须是纯函数：不读环境变量。
        // 环境变量指向 env，override 传空 → 必须落到 <root>\data，而不是 env。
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

                    // 纯函数也不该把环境变量当成 override
                    Assert.NotEqual(envData, p.DataDir);
                });
            }
            finally
            {
                DeleteQuiet(root);
            }
        }

        // 空字符串 override 与 null 等价：都算"没给"，落到规则 3 / 4。
        [Fact]
        public void EmptyOverride_FallsThroughToRule3ThenRule4()
        {
            string root = NewRoot();
            try
            {
                WithEnv(null, delegate
                {
                    ResolvedPaths noData = PathResolver.Resolve(Path.Combine(root, "launcher"), string.Empty);
                    Assert.Equal(AppDataDshLauncher(), noData.DataDir);

                    Directory.CreateDirectory(Path.Combine(root, "data"));
                    ResolvedPaths withData = PathResolver.Resolve(Path.Combine(root, "launcher"), string.Empty);
                    Assert.Equal(Path.Combine(root, "data"), withData.DataDir);
                });
            }
            finally
            {
                DeleteQuiet(root);
            }
        }

        // ---------- override is used VERBATIM (T5 record in interfaces.md §2) ----------

        // T5 的 override 逐字使用：不 TrimEnd、不绝对化、不改斜杠。T7 会逐字段比对，
        // 任何"顺手规范化"都会在 parity 测试上红。
        [Fact]
        public void Override_IsUsedVerbatim()
        {
            string root = NewRoot();
            try
            {
                string[] overrides = new string[]
                {
                    root + "\\trailing\\",        // 尾反斜杠
                    root + "\\double\\\\",        // 双尾反斜杠
                    root + "/forward/",           // 正斜杠
                    "relative",                   // 相对路径
                    "relative\\",                 // 相对 + 尾斜杠
                    " ",                          // 单个空格也是"非空"
                };
                foreach (string ov in overrides)
                {
                    ResolvedPaths p = PathResolver.Resolve(Path.Combine(root, "launcher"), ov);
                    Assert.Equal(ov, p.DataDir);
                    // 其余 13 个字段都以 DataDir 为前缀拼接，且同样保留原样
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

        // ---------- exeDir normalization ----------

        // exeDir 会被规范化：相对路径绝对化、正斜杠转反斜杠、"." / ".." 折叠、去尾部分隔符。
        [Fact]
        public void ExeDir_IsNormalized()
        {
            string root = NewRoot();
            try
            {
                string launcher = Path.Combine(root, "launcher");
                string[] variants = new string[]
                {
                    launcher + "\\",
                    launcher + "\\\\",
                    launcher.Replace('\\', '/'),
                    launcher.Replace('\\', '/') + "/",
                    Path.Combine(launcher, "."),
                    Path.Combine(root, "launcher", "..", "launcher"),
                    root + "\\\\launcher",
                };
                foreach (string exeDir in variants)
                {
                    ResolvedPaths p = PathResolver.Resolve(exeDir);
                    Assert.Equal(root, p.InstallRoot);
                    Assert.Equal(launcher, p.LauncherDir);
                    Assert.Equal(Path.Combine(root, "log"), p.LogDir);
                }
            }
            finally
            {
                DeleteQuiet(root);
            }
        }

        // 不存在的目录也要能探测（全新安装 / 假设布局），走 GetFullPath 分支。
        [Fact]
        public void MissingExeDir_IsStillResolvable()
        {
            string root = NewRoot();
            try
            {
                string missing = Path.Combine(root, "nope", "launcher");
                ResolvedPaths p = PathResolver.Resolve(missing);
                Assert.Equal(Path.Combine(root, "nope"), p.InstallRoot);
                Assert.Equal(AppDataDshLauncher(), p.DataDir);
            }
            finally
            {
                DeleteQuiet(root);
            }
        }

        // ---------- the 14 fields as a set ----------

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

        // 14 个字段都不以 '\' 结尾（T5 记录明确要求；T7 会逐字段比对）。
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
                    PathResolver.Resolve(Path.Combine(root, "launcher"), Path.Combine(root, "other")),
                };
                foreach (ResolvedPaths p in samples)
                {
                    Dictionary<string, string> values = ReadAll(p);
                    foreach (string name in FieldNames)
                    {
                        string v = values[name];
                        Assert.False(string.IsNullOrEmpty(v), name + " 不得为空");
                        Assert.False(v.EndsWith("\\", StringComparison.Ordinal), name + " 不得以 \\ 结尾");
                    }
                }
            }
            finally
            {
                DeleteQuiet(root);
            }
        }

        // ---------- degenerate inputs ----------

        // 驱动器根 / UNC 共享根没有父目录：报错而不是编造路径（T5 的选择）。
        [Fact]
        public void DriveRoot_Throws()
        {
            Assert.Throws<ArgumentException>(delegate { PathResolver.Resolve("C:\\"); });
            Assert.Throws<ArgumentException>(delegate { PathResolver.Resolve("C:"); });
        }

        // 空 exeDir 交给 GetFullPath 抛（与 PS 侧一致）。
        [Fact]
        public void EmptyExeDir_Throws()
        {
            Assert.Throws<ArgumentException>(delegate { PathResolver.Resolve(string.Empty); });
        }

        // ---------- local Join-Path mirror, used only by Override_IsUsedVerbatim ----------

        /// <summary>
        /// PowerShell's Join-Path, as a test oracle independent of the implementation
        /// (deliberately a separate copy: a bug shared with the implementation would
        /// otherwise hide itself).
        /// </summary>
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
    }
}
