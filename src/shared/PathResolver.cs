// ========== Shared path resolution (PowerShell + C#) ==========
//
// The single C# implementation of the path rules written down in docs/path-rules.md.
// Its PowerShell twin is Resolve-DaemonPaths in src/daemon/DshLauncherDaemon.ps1;
// scripts/tests/PathParity.Tests.ps1 (Task 7) asserts that the two produce identical
// results for identical inputs. CHANGE ONE SIDE AND YOU MUST CHANGE THE OTHER.
//
// This file is compiled three ways, so it is deliberately written in C# 5 and against
// the .NET Framework 4.0 surface:
//   * src/launcher/build.cmd      -> csc.exe (.NET Framework 4.0), into the tray exe
//   * src/confighost/ConfigHost.csproj -> dotnet (.NET 8), into the config host
//   * src/tools/pathprobe         -> dotnet (.NET 8), the parity probe
// Therefore: NO ?., NO string interpolation, NO nameof, NO expression-bodied members,
// NO tuples, NO auto-property initializers, NO LINQ (the tray's csc invocation does not
// reference System.Core).
//
// Field names are frozen by interfaces.md §1.2 (14 of them, this exact order and
// spelling). PS object properties, these C# properties and the JSON keys emitted by
// pathprobe and by `DshLauncherDaemon.ps1 -PrintPaths` must all be byte-identical.

using System;
using System.Collections.Generic;
using System.IO;
using System.Text;

namespace LauncherPaths
{
    /// <summary>
    /// Every path a launcher component derives from its own location, resolved once.
    /// </summary>
    /// <remarks>
    /// Property names/order are the contract in interfaces.md §1.2. The setters are
    /// <c>internal</c> so that only <see cref="PathResolver"/> can create a populated
    /// instance while every other assembly in the build can still read it.
    /// </remarks>
    public sealed class ResolvedPaths
    {
        /// <summary>Install root = the parent of the component exe directory.</summary>
        public string InstallRoot { get; internal set; }

        /// <summary>User data directory (see the 4-step rule in docs/path-rules.md §2).</summary>
        public string DataDir { get; internal set; }

        /// <summary>&lt;root&gt;\log — logs follow the program, not the user data.</summary>
        public string LogDir { get; internal set; }

        /// <summary>&lt;root&gt;\launcher</summary>
        public string LauncherDir { get; internal set; }

        /// <summary>&lt;root&gt;\daemon</summary>
        public string DaemonDir { get; internal set; }

        /// <summary>&lt;root&gt;\confighost</summary>
        public string ConfigHostDir { get; internal set; }

        /// <summary>&lt;root&gt;\daemon\DshLauncherDaemon.exe</summary>
        public string DaemonExe { get; internal set; }

        /// <summary>&lt;root&gt;\launcher\DshLauncher.exe</summary>
        public string TrayExe { get; internal set; }

        /// <summary>&lt;root&gt;\confighost\DshConfigHost.exe</summary>
        public string ConfigHostExe { get; internal set; }

        /// <summary>&lt;data&gt;\DshLauncherDaemon_Config.ps1</summary>
        public string DaemonConfig { get; internal set; }

        /// <summary>&lt;data&gt;\DshLauncher.json</summary>
        public string TrayJson { get; internal set; }

        /// <summary>&lt;data&gt;\defaults.json</summary>
        public string DefaultsJson { get; internal set; }

        /// <summary>&lt;data&gt;\install.json</summary>
        public string InstallJson { get; internal set; }

        /// <summary>&lt;data&gt;\_backup</summary>
        public string BackupDir { get; internal set; }
    }

    /// <summary>
    /// Resolves <see cref="ResolvedPaths"/> from the directory a component exe lives in.
    /// </summary>
    public static class PathResolver
    {
        /// <summary>
        /// Environment variable that points a dev tree or a test run at an isolated data
        /// directory. It is priority 2: an explicit override argument always wins.
        /// </summary>
        public const string DataDirEnvVar = "DSH_LAUNCHER_DATA";

        /// <summary>
        /// Resolves the paths, taking the data directory from <see cref="DataDirEnvVar"/>
        /// when the caller supplied no explicit override.
        /// </summary>
        /// <remarks>
        /// This is the overload a running component uses. Read the variable defensively:
        /// a locked-down process can be denied environment access.
        /// </remarks>
        public static ResolvedPaths Resolve(string exeDir)
        {
            string dataDirOverride = null;
            try
            {
                dataDirOverride = Environment.GetEnvironmentVariable(DataDirEnvVar);
            }
            catch (Exception)
            {
                dataDirOverride = null;
            }
            return Resolve(exeDir, dataDirOverride);
        }

        /// <summary>
        /// Resolves the paths from <paramref name="exeDir"/> and an explicit data-directory
        /// override. PURE: it never reads <see cref="DataDirEnvVar"/>, which is what lets
        /// tests stay independent of global process state.
        /// </summary>
        /// <param name="exeDir">
        /// The directory the component exe lives in (launcher, daemon or confighost).
        /// Normalized: relative paths are made absolute and trailing separators dropped.
        /// </param>
        /// <param name="dataDirOverride">
        /// Priority-1 data directory. Used VERBATIM when non-empty: no trimming, no
        /// absolutization, no slash rewriting (interfaces.md §2, T5 record). A null or
        /// empty value falls through to priority 3 and 4.
        /// </param>
        /// <exception cref="ArgumentException">
        /// <paramref name="exeDir"/> has no parent directory (a drive root or a UNC share
        /// root), so there is no install root to derive.
        /// </exception>
        public static ResolvedPaths Resolve(string exeDir, string dataDirOverride)
        {
            string exeFull = NormalizeExeDir(exeDir);

            string root = Path.GetDirectoryName(exeFull);
            if (root != null)
            {
                root = root.TrimEnd('\\');
            }
            if (root == null || root.Length == 0)
            {
                // Degenerate input (a drive root, a UNC share root): there is no parent to
                // install under. Fail loudly instead of building paths out of "".
                throw new ArgumentException(
                    "Cannot derive an install root from exeDir '" + exeDir + "' (no parent directory).",
                    "exeDir");
            }

            // Data directory priority, verbatim from docs/path-rules.md §2:
            //   1. explicit override   2. DSH_LAUNCHER_DATA   3. <root>\data exists   4. APPDATA
            // Priority 2 lives in the other overload, so this pure function only implements
            // 1, 3 and 4. Rule 3 tests for the DIRECTORY, not install.json, so a dev tree can
            // create the marker first and the config second (no chicken-and-egg).
            string data;
            if (!string.IsNullOrEmpty(dataDirOverride))
            {
                // Verbatim on purpose — see the parameter docs.
                data = dataDirOverride;
            }
            else
            {
                string rootData = JoinPath(root, "data");
                if (Directory.Exists(rootData))
                {
                    data = rootData;
                }
                else
                {
                    data = JoinPath(GetAppDataDir(), "DshLauncher");
                }
            }

            string launcherDir = JoinPath(root, "launcher");
            string daemonDir = JoinPath(root, "daemon");
            string configHostDir = JoinPath(root, "confighost");

            ResolvedPaths paths = new ResolvedPaths();
            paths.InstallRoot = root;
            paths.DataDir = data;
            paths.LogDir = JoinPath(root, "log");
            paths.LauncherDir = launcherDir;
            paths.DaemonDir = daemonDir;
            paths.ConfigHostDir = configHostDir;
            paths.DaemonExe = JoinPath(daemonDir, "DshLauncherDaemon.exe");
            paths.TrayExe = JoinPath(launcherDir, "DshLauncher.exe");
            paths.ConfigHostExe = JoinPath(configHostDir, "DshConfigHost.exe");
            paths.DaemonConfig = JoinPath(data, "DshLauncherDaemon_Config.ps1");
            paths.TrayJson = JoinPath(data, "DshLauncher.json");
            paths.DefaultsJson = JoinPath(data, "defaults.json");
            paths.InstallJson = JoinPath(data, "install.json");
            paths.BackupDir = JoinPath(data, "_backup");
            return paths;
        }

        // ---------- normalization ----------

        /// <summary>
        /// Normalizes the component directory exactly like the PowerShell twin:
        /// an existing directory is lexically normalized while keeping the spelling the
        /// caller typed (that is what Resolve-Path does), a missing one goes through
        /// Path.GetFullPath (that is the PowerShell fallback); either way trailing
        /// separators are dropped.
        /// </summary>
        private static string NormalizeExeDir(string exeDir)
        {
            string typed = exeDir == null ? string.Empty : exeDir;
            string full;
            if (typed.Length > 0 && Directory.Exists(typed))
            {
                full = LexicalFullPath(typed);
            }
            else
            {
                // Missing directory (fresh-install probing, hypothetical layouts) or empty
                // input. GetFullPath throws on "", which the PowerShell twin also does.
                full = Path.GetFullPath(typed);
            }
            return full.TrimEnd('\\');
        }

        /// <summary>
        /// Makes <paramref name="path"/> absolute and collapses "." / ".." and duplicate
        /// separators WITHOUT asking the file system, so the caller's spelling (case, 8.3
        /// short names, trailing spaces) survives — that is how PowerShell's Resolve-Path
        /// behaves for an existing path.
        /// </summary>
        private static string LexicalFullPath(string path)
        {
            string p = path.Replace('/', '\\');
            string combined;

            if (p.Length >= 2 && p[0] == '\\' && p[1] == '\\')
            {
                // UNC (\\server\share\...) or a device path (\\?\C:\...). Either way the
                // first two components form the root and are never popped by "..".
                combined = p;
            }
            else if (p.Length >= 2 && p[1] == ':')
            {
                if (p.Length > 2 && p[2] == '\\')
                {
                    combined = p;
                }
                else if (p.Length == 2)
                {
                    // "C:" is drive-relative; treat the drive root as the base.
                    combined = p + "\\";
                }
                else
                {
                    combined = p.Substring(0, 2) + "\\" + p.Substring(2);
                }
            }
            else if (p.Length > 0 && p[0] == '\\')
            {
                // Rooted on the current drive.
                combined = CurrentDriveRoot() + p.Substring(1);
            }
            else
            {
                string current = Environment.CurrentDirectory;
                combined = current.TrimEnd('\\') + "\\" + p;
            }

            return CollapseSegments(combined);
        }

        /// <summary>Collapses "." / ".." / empty segments of an absolute path.</summary>
        private static string CollapseSegments(string path)
        {
            string rootPrefix;
            string remainder;

            if (path.Length >= 2 && path[0] == '\\' && path[1] == '\\')
            {
                // \\server\share\rest -> root is "\\server\share\"
                int serverEnd = path.IndexOf('\\', 2);
                if (serverEnd < 0)
                {
                    return path; // "\\server" alone: nothing to collapse
                }
                int shareEnd = path.IndexOf('\\', serverEnd + 1);
                if (shareEnd < 0)
                {
                    return path; // "\\server\share" alone
                }
                rootPrefix = path.Substring(0, shareEnd + 1);
                remainder = path.Substring(shareEnd + 1);
            }
            else if (path.Length >= 2 && path[1] == ':')
            {
                rootPrefix = path.Substring(0, 2) + "\\";
                remainder = path.Length > 2 ? path.Substring(path[2] == '\\' ? 3 : 2) : string.Empty;
            }
            else if (path.Length > 0 && path[0] == '\\')
            {
                rootPrefix = "\\";
                remainder = path.Substring(1);
            }
            else
            {
                rootPrefix = string.Empty;
                remainder = path;
            }

            string[] parts = remainder.Split(new char[] { '\\' });
            List<string> stack = new List<string>(parts.Length);
            for (int i = 0; i < parts.Length; i++)
            {
                string part = parts[i];
                if (part.Length == 0 || part == ".")
                {
                    continue;
                }
                if (part == "..")
                {
                    if (stack.Count > 0)
                    {
                        stack.RemoveAt(stack.Count - 1);
                    }
                    continue;
                }
                stack.Add(part);
            }

            if (rootPrefix.Length == 0)
            {
                // Relative input never reaches here in practice; keep it relative.
                return string.Join("\\", stack.ToArray());
            }
            if (stack.Count == 0)
            {
                return rootPrefix;
            }
            return rootPrefix + string.Join("\\", stack.ToArray());
        }

        /// <summary>"C:\" for the drive the process is currently on.</summary>
        private static string CurrentDriveRoot()
        {
            string current = Environment.CurrentDirectory;
            if (current.Length >= 2 && current[1] == ':')
            {
                return current.Substring(0, 2) + "\\";
            }
            return "\\";
        }

        /// <summary>
        /// %APPDATA%, preferring the environment variable because that is exactly what the
        /// PowerShell twin reads. Falls back to the shell API when the variable is missing
        /// (the PowerShell twin would throw in that case).
        /// </summary>
        private static string GetAppDataDir()
        {
            string appData = null;
            try
            {
                appData = Environment.GetEnvironmentVariable("APPDATA");
            }
            catch (Exception)
            {
                appData = null;
            }
            if (string.IsNullOrEmpty(appData))
            {
                appData = Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData);
            }
            return appData;
        }

        /// <summary>
        /// PowerShell's <c>Join-Path</c>, reproduced. It is NOT <see cref="Path.Combine"/>:
        ///   * it never lets the child win just because it is rooted  (C:\a + \b = C:\a\b)
        ///   * it rewrites '/' to '\' in both parts                (C:/a + b/c = C:\a\b\c)
        ///   * it strips leading separators from the child, then reuses the base's trailing
        ///     separator when it has one (C:\a\\ + b = C:\a\\b)
        ///   * an empty base throws (as PowerShell does)
        /// The parity test compares field values, so this has to be exact.
        /// </summary>
        /// <remarks>
        /// DELIBERATE DEVIATION, documented in the T6 record of interfaces.md §2: real
        /// Join-Path resolves a drive-qualified base against the PowerShell drive table and
        /// raises a NON-TERMINATING DriveNotFoundException when that drive does not exist
        /// (e.g. base "Z:\data" on a machine without Z:), returning $null. The daemon then
        /// emits null for every field derived from that base. We instead return the correct
        /// path, because (a) the probe exists precisely to answer "what would you compute if
        /// you were installed on Z:", and (b) a null field would crash every consumer (T8's
        /// TrayConfig, T9's AppEnv) that dereferences these strings. The parity test must not
        /// feed inputs whose drive does not exist; every input with an existing drive, a UNC
        /// share, or a relative path agrees exactly.
        /// </remarks>
        private static string JoinPath(string basePath, string child)
        {
            if (basePath == null)
            {
                throw new ArgumentNullException("basePath");
            }
            if (basePath.Length == 0)
            {
                throw new ArgumentException("Cannot bind argument to parameter 'Path' because it is an empty string.", "basePath");
            }

            string b = basePath.Replace('/', '\\');
            string c = (child == null ? string.Empty : child).Replace('/', '\\');

            int start = 0;
            while (start < c.Length && c[start] == '\\')
            {
                start++;
            }
            string tail = start == 0 ? c : c.Substring(start);

            if (b.Length > 0 && b[b.Length - 1] == '\\')
            {
                return b + tail;
            }
            return b + "\\" + tail;
        }
    }
}
