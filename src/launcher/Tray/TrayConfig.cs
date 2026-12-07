// Tray\TrayConfig.cs
// Frozen configuration surface for the DshLauncher tray application.
//
// Language level: C# 5 / .NET Framework 4.0.
// No null-conditional operators, no string interpolation, no expression bodied
// members, no nameof, no tuples, no get-only auto-properties. Get-only properties
// are backed by private fields so the port can be refreshed in place.
//
// PATHS (Task 8): every location now comes from LauncherPaths.PathResolver, the
// shared C# implementation of docs/path-rules.md. The tray no longer walks up from
// its own directory guessing where things are: it derives ONE install root from its
// own exe directory and takes all 14 paths from that (R2 in the layout plan).
//
// THE SUBTLE PART - two forms of the daemon path, two different consumers:
//
//   DaemonExePath          ABSOLUTE. DaemonController uses it for File.Exists and
//                          ProcessStartInfo.FileName. It must stay absolute.
//   JSON "daemonExe"       RELATIVE to the install root (R2). That is what makes the
//                          install folder movable: the JSON never carries a stale
//                          absolute path.
//
// So the field stores the absolute path and only the serialization relativizes it
// (BuildJson / ToRelativeDaemonExe). Do not "simplify" this by storing the relative
// value in the field: the process launcher would then try to start a relative image.
//
// The JSON file is parsed with a tiny tolerant flat reader on purpose: we do not
// want a reference to System.Web.Extensions (JavaScriptSerializer) just for a few
// fields, and we must tolerate a hand-edited file whose path uses single
// backslashes instead of the JSON required double backslashes.

using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Reflection;
using System.Text;
using System.Text.RegularExpressions;
using LauncherPaths;

namespace DshLauncher.Tray
{
    internal sealed class TrayConfig
    {
        private const int DefaultWebPort = 3080;
        private const string DefaultWebHost = "http://127.0.0.1:";
        private const string JsonFileName = "DshLauncher.json";
        private const string DaemonExeKey = "daemonExe";
        private const string WebPortKey = "webPort";
        // 「打开方式」与 app-id：与 daemonExe/webPort 同住 DshLauncher.json，
        // 由 DshConfigHost 的「打开方式」切换时立即写入。
        private const string OpenModeKey = "openMode";
        private const string EdgeAppIdKey = "edgeAppId";

        private readonly ResolvedPaths _paths;
        private string _daemonExePath;
        private int _webPort;
        private string _webUrl;
        private string _configFilePath;
        private string _loadError;
        // 打开方式：来自 DshLauncherDaemon_Config.ps1（不是 JSON）
        private string _openMode = "browser";
        private string _edgeAppId = "";
        // CONFIG_DSH_HOME, resolved on first use (see the DshHome property).
        private string _dshHome = string.Empty;
        private bool _dshHomeLoaded;

        /// <summary>
        /// Every path this tray derives from its own location (interfaces.md §1.2).
        /// Never null: the last-resort fallback is an all-empty instance, so consumers
        /// can dereference it without a null check.
        /// </summary>
        public ResolvedPaths Paths { get { return _paths; } }

        /// <summary>
        /// ABSOLUTE path to DshLauncherDaemon.exe. This is what the process launcher
        /// uses (File.Exists + ProcessStartInfo.FileName); the JSON copy is relative.
        /// </summary>
        public string DaemonExePath { get { return _daemonExePath; } }

        /// <summary>Alias for <see cref="Paths"/>.DaemonDir, kept for existing callers.</summary>
        public string DaemonDirectory { get { return _paths.DaemonDir; } }

        /// <summary>Alias for <see cref="Paths"/>.LogDir, kept for existing callers.</summary>
        public string LogDirectory { get { return _paths.LogDir; } }

        // Web port for the daemon UI, read from the JSON file.
        public int WebPort { get { return _webPort; } }

        // "http://127.0.0.1:" + WebPort + "/". Derived.
        public string WebUrl { get { return _webUrl; } }

        /// <summary>
        /// Absolute path of the JSON file this instance was loaded from. When no file
        /// existed it is <see cref="Paths"/>.TrayJson, i.e. where it will be created.
        /// </summary>
        public string ConfigFilePath { get { return _configFilePath; } }

        // "browser" = 默认浏览器；"app" = Edge 网页应用（PWA）
        public string OpenMode { get { return _openMode; } }
        // 32 个 a-p 字符的 app-id；OpenMode="app" 时才有意义
        public string EdgeAppId { get { return _edgeAppId; } }

        /// <summary>
        /// R3: the config host component is installed. The ONE criterion for
        /// "component present" is the entry file existing — no manifest is read.
        /// The menu hides 「配置」 when this is false.
        /// </summary>
        public bool CanOpenConfigHost { get { return File.Exists(_paths.ConfigHostExe); } }

        /// <summary>
        /// R3: the daemon component is installed. When false the tray reports
        /// "未安装守护进程组件（daemon）" instead of trying to launch it forever.
        /// </summary>
        public bool HasDaemon { get { return File.Exists(_paths.DaemonExe); } }

        // Human readable reason the last Load() fell back to defaults; null if fine.
        public string LoadError { get { return _loadError; } }

        /// <summary>
        /// The DSH home the daemon pins for its child, read from
        /// CONFIG_DSH_HOME in DshLauncherDaemon_Config.ps1 (which now lives in the
        /// DATA directory, not next to the daemon exe — see interfaces.md §1.2).
        ///
        /// The bridge plugin writes its shared secret under this home, so reading
        /// it from the daemon's own config (rather than from the tray's ambient
        /// environment) guarantees both look at the same file. Empty when the
        /// config cannot be read; the caller then falls back to ~/.dsh.
        ///
        /// Read lazily and cached per instance: the menu refreshes on every
        /// right-click and re-reading a file each time would be wasted work.
        /// </summary>
        public string DshHome
        {
            get
            {
                if (_dshHomeLoaded) return _dshHome;

                _dshHomeLoaded = true;
                try
                {
                    string configPs1 = _paths.DaemonConfig;
                    if (!string.IsNullOrEmpty(configPs1) && File.Exists(configPs1))
                    {
                        string text;
                        try
                        {
                            text = File.ReadAllText(configPs1, Encoding.UTF8);
                        }
                        catch (Exception)
                        {
                            text = File.ReadAllText(configPs1);
                        }

                        // $CONFIG_DSH_HOME = "C:\Users\x\.dsh"   (value always quoted)
                        Match m = Regex.Match(text,
                            "\\$\\s*CONFIG_DSH_HOME\\s*=\\s*[\"']([^\"']+)[\"']",
                            RegexOptions.Multiline);
                        if (m.Success)
                        {
                            _dshHome = m.Groups[1].Value.Trim();
                        }
                    }
                }
                catch
                {
                    _dshHome = string.Empty;
                }

                return _dshHome;
            }
        }

        private TrayConfig(ResolvedPaths paths)
        {
            _paths = paths == null ? EmptyPaths() : paths;
            _daemonExePath = _paths.DaemonExe;
            _webUrl = DefaultWebHost + DefaultWebPort.ToString(CultureInfo.InvariantCulture) + "/";
            _configFilePath = _paths.TrayJson;
            _webPort = DefaultWebPort;
            _loadError = null;
        }

        // ---------------------------------------------------------------
        // Loading
        // ---------------------------------------------------------------

        // Load from disk. NEVER throws. On any failure returns a config with
        // sensible defaults and sets LoadError to a message.
        public static TrayConfig Load()
        {
            string exeDirectory = null;
            ResolvedPaths paths = null;

            try
            {
                exeDirectory = GetExeDirectory();
                paths = PathResolver.Resolve(exeDirectory);
            }
            catch (Exception)
            {
                paths = null;
            }

            if (paths == null)
            {
                TrayConfig broken = new TrayConfig(EmptyPaths());
                broken._loadError = "Failed to resolve install paths from the tray location.";
                return broken;
            }

            return LoadCore(paths, exeDirectory);
        }

        /// <summary>
        /// Loads against explicitly resolved paths. This is the overload tests use:
        /// they must not have to fake where the executing assembly lives.
        /// </summary>
        internal static TrayConfig Load(ResolvedPaths paths)
        {
            if (paths == null)
            {
                return Load();
            }

            return LoadCore(paths, paths.LauncherDir);
        }

        private static TrayConfig LoadCore(ResolvedPaths paths, string exeDirectory)
        {
            TrayConfig config = new TrayConfig(paths);
            try
            {
                List<string> candidates = BuildCandidatePaths(paths, exeDirectory);
                string found = FindFirstExisting(candidates);

                if (found == null)
                {
                    // No config file anywhere: use defaults, but remember where it
                    // lives (the data directory) so a later refresh can create it.
                    config._configFilePath = paths.TrayJson;
                    config._daemonExePath = paths.DaemonExe;
                    config._loadError = "Configuration file not found. Searched: "
                        + JoinPaths(candidates)
                        + ". Falling back to defaults.";
                    config.RecomputeDerived();
                    return config;
                }

                config._configFilePath = found;

                string json = ReadAllTextUtf8(found);
                string daemonExe = ReadStringValue(json, DaemonExeKey);
                int port = ReadIntValue(json, WebPortKey);
                string problem = null;

                if (daemonExe == null || daemonExe.Trim().Length == 0)
                {
                    daemonExe = paths.DaemonExe;
                    problem = "Missing or empty \"" + DaemonExeKey + "\" in " + found
                        + "; using " + daemonExe + ".";
                }
                else
                {
                    // Relative (new) and absolute (0.3.0) values are both accepted.
                    daemonExe = ResolveDaemonExe(paths, daemonExe);
                }

                if (port <= 0)
                {
                    port = DefaultWebPort;
                    if (problem == null)
                    {
                        problem = "Missing or invalid \"" + WebPortKey + "\" in " + found
                            + "; using " + DefaultWebPort.ToString(CultureInfo.InvariantCulture) + ".";
                    }
                    else
                    {
                        problem = problem + " Also missing or invalid \"" + WebPortKey
                            + "\"; using " + DefaultWebPort.ToString(CultureInfo.InvariantCulture) + ".";
                    }
                }

                config._webPort = port;
                config.SetDaemonExePath(daemonExe, paths);
                config.RecomputeDerived();
                config._loadError = problem;

                // openMode / edgeAppId 就在这份 JSON 里（由 DshConfigHost 的
                // 「打开方式」立即写入）。托盘每次右键都会重新 Load，所以切换后
                // 下一次右键就能看到菜单项变化，不需要重启托盘。
                try
                {
                    string om = ReadStringValue(json, OpenModeKey);
                    if (om == "browser" || om == "app") config._openMode = om;
                    string ai = ReadStringValue(json, EdgeAppIdKey);
                    if (ai != null && System.Text.RegularExpressions.Regex.IsMatch(ai, "^[a-p]{32}$"))
                        config._edgeAppId = ai;
                }
                catch { /* 缺键或格式不对就保持默认 browser */ }

                return config;
            }
            catch (Exception ex)
            {
                // Last resort: a usable object, never an exception.
                try
                {
                    config._configFilePath = paths.TrayJson;
                    config._webPort = DefaultWebPort;
                    config.SetDaemonExePath(paths.DaemonExe, paths);
                    config.RecomputeDerived();
                    config._loadError = "Failed to load configuration: " + ex.Message;
                }
                catch (Exception inner)
                {
                    config._daemonExePath = paths.DaemonExe;
                    config._webPort = DefaultWebPort;
                    config._webUrl = DefaultWebHost
                        + DefaultWebPort.ToString(CultureInfo.InvariantCulture) + "/";
                    config._configFilePath = JsonFileName;
                    config._loadError = "Failed to load configuration: " + inner.Message;
                }
                return config;
            }
        }

        // ---------------------------------------------------------------
        // daemonExe: the one field with two forms
        // ---------------------------------------------------------------

        /// <summary>
        /// Resolves the JSON "daemonExe" value to an ABSOLUTE path.
        ///   empty            -> the install-root default (&lt;root&gt;\daemon\...)
        ///   relative         -> combined with the install root (the new form, R2)
        ///   already absolute -> returned as is (compatibility with 0.3.0 files)
        /// </summary>
        internal static string ResolveDaemonExe(ResolvedPaths paths, string jsonValue)
        {
            string fallback = paths == null ? string.Empty : paths.DaemonExe;

            if (jsonValue == null || jsonValue.Trim().Length == 0)
            {
                return fallback;
            }

            string v = jsonValue.Trim();
            if (Path.IsPathRooted(v))
            {
                return v;
            }

            string root = paths == null ? null : paths.InstallRoot;
            if (string.IsNullOrEmpty(root))
            {
                return v;
            }

            return Path.Combine(root, v);
        }

        /// <summary>
        /// Converts an absolute daemon path into the form stored in JSON: relative to
        /// the install root, or the absolute value when it lies outside the root (an
        /// old layout / a manually pointed install cannot be relativized).
        /// </summary>
        internal static string ToRelativeDaemonExe(ResolvedPaths paths, string absDaemonExe)
        {
            if (string.IsNullOrEmpty(absDaemonExe))
            {
                return string.Empty;
            }

            string root = paths == null ? null : paths.InstallRoot;
            if (!string.IsNullOrEmpty(root)
                && absDaemonExe.StartsWith(root + "\\", StringComparison.OrdinalIgnoreCase))
            {
                return absDaemonExe.Substring(root.Length + 1);   // daemon\DshLauncherDaemon.exe
            }

            return absDaemonExe;
        }

        // ---------------------------------------------------------------
        // Port refresh
        // ---------------------------------------------------------------

        // Re-read $CONFIG_PORT from DshLauncherDaemon_Config.ps1 in the DATA directory,
        // then write the JSON back to disk with the new port. Returns true if the
        // port changed. NEVER throws.
        public bool RefreshPortFromDaemonConfig()
        {
            try
            {
                string configPs1 = _paths.DaemonConfig;
                if (string.IsNullOrEmpty(configPs1) || !File.Exists(configPs1))
                {
                    return false;
                }

                string text;
                try
                {
                    text = File.ReadAllText(configPs1, Encoding.UTF8);
                }
                catch (Exception)
                {
                    text = File.ReadAllText(configPs1);
                }

                Match match = Regex.Match(text, "\\$\\s*CONFIG_PORT\\s*=\\s*(\\d+)",
                    RegexOptions.Multiline);
                if (!match.Success)
                {
                    return false;
                }

                int newPort;
                if (!int.TryParse(match.Groups[1].Value, NumberStyles.Integer,
                        CultureInfo.InvariantCulture, out newPort))
                {
                    return false;
                }

                if (newPort <= 0 || newPort == _webPort)
                {
                    return false;
                }

                string target = _configFilePath;
                if (target == null || target.Length == 0)
                {
                    // The file was never found: create it in the data directory.
                    target = _paths.TrayJson;
                }
                if (target == null || target.Length == 0)
                {
                    return false;
                }

                // NOTE: BuildJson relativizes internally. Refreshing the port must not
                // write the absolute path back into the file (R2).
                string json = BuildJson(_paths, _daemonExePath, newPort, _openMode, _edgeAppId);
                File.WriteAllText(target, json, new UTF8Encoding(false));

                _configFilePath = target;
                _webPort = newPort;
                RecomputeDerived();
                return true;
            }
            catch (Exception)
            {
                return false;
            }
        }

        // ---------------------------------------------------------------
        // Internals
        // ---------------------------------------------------------------

        private void SetDaemonExePath(string daemonExe, ResolvedPaths paths)
        {
            string resolved = ResolveDaemonExe(paths, daemonExe);
            _daemonExePath = resolved == null ? string.Empty : resolved;
            if (_daemonExePath.Length == 0)
            {
                _daemonExePath = paths == null ? string.Empty : paths.DaemonExe;
            }
        }

        private void RecomputeDerived()
        {
            _webUrl = DefaultWebHost
                + _webPort.ToString(CultureInfo.InvariantCulture) + "/";

            if (_configFilePath == null || _configFilePath.Length == 0)
            {
                _configFilePath = _paths.TrayJson;
            }
        }

        // An all-empty ResolvedPaths, used only when the exe location itself cannot
        // be resolved. Consumers dereference these strings, so they must not be null.
        private static ResolvedPaths EmptyPaths()
        {
            ResolvedPaths p = new ResolvedPaths();
            p.InstallRoot = string.Empty;
            p.DataDir = string.Empty;
            p.LogDir = string.Empty;
            p.LauncherDir = string.Empty;
            p.DaemonDir = string.Empty;
            p.ConfigHostDir = string.Empty;
            p.DaemonExe = string.Empty;
            p.TrayExe = string.Empty;
            p.ConfigHostExe = string.Empty;
            p.DaemonConfig = string.Empty;
            p.TrayJson = string.Empty;
            p.DefaultsJson = string.Empty;
            p.InstallJson = string.Empty;
            p.BackupDir = string.Empty;
            return p;
        }

        // Directory of the running executable. Falls back to the application base
        // directory when the assembly has no location (shadow copy, some hosts).
        private static string GetExeDirectory()
        {
            string location = null;

            try
            {
                location = Assembly.GetExecutingAssembly().Location;
            }
            catch (Exception)
            {
                location = null;
            }

            if (location == null || location.Length == 0)
            {
                try
                {
                    Assembly entry = Assembly.GetEntryAssembly();
                    if (entry != null)
                    {
                        location = entry.Location;
                    }
                }
                catch (Exception)
                {
                    location = null;
                }
            }

            string directory = null;
            if (location != null && location.Length > 0)
            {
                try
                {
                    directory = Path.GetDirectoryName(location);
                }
                catch (Exception)
                {
                    directory = null;
                }
            }

            if (directory == null || directory.Length == 0)
            {
                directory = AppDomain.CurrentDomain.BaseDirectory;
            }

            if (directory == null)
            {
                directory = string.Empty;
            }

            return directory;
        }

        // Search order (Task 8 Step 3e):
        //   1. <data>\DshLauncher.json            (the new home; data directory)
        //   2. <root>\launcher\DshLauncher.json   (dev tree that was never initialised)
        //   3. <exe dir>\DshLauncher.json         (old layout fallback)
        private static List<string> BuildCandidatePaths(ResolvedPaths paths, string exeDirectory)
        {
            List<string> candidates = new List<string>();

            if (paths != null)
            {
                AddUnique(candidates, paths.TrayJson);
                AddUnique(candidates, Combine(paths.LauncherDir, JsonFileName));
            }

            AddUnique(candidates, Combine(exeDirectory, JsonFileName));

            return candidates;
        }

        private static string Combine(string directory, string fileName)
        {
            if (directory == null || directory.Length == 0)
            {
                return fileName;
            }

            try
            {
                return Path.Combine(directory, fileName);
            }
            catch (Exception)
            {
                return fileName;
            }
        }

        private static void AddUnique(List<string> paths, string path)
        {
            if (path == null || path.Length == 0)
            {
                return;
            }

            for (int i = 0; i < paths.Count; i++)
            {
                if (string.Equals(paths[i], path, StringComparison.OrdinalIgnoreCase))
                {
                    return;
                }
            }

            paths.Add(path);
        }

        private static string FindFirstExisting(List<string> paths)
        {
            for (int i = 0; i < paths.Count; i++)
            {
                try
                {
                    if (File.Exists(paths[i]))
                    {
                        return paths[i];
                    }
                }
                catch (Exception)
                {
                    // Ignore invalid candidate paths and keep searching.
                }
            }

            return null;
        }

        private static string JoinPaths(List<string> paths)
        {
            StringBuilder builder = new StringBuilder();
            for (int i = 0; i < paths.Count; i++)
            {
                if (i > 0)
                {
                    builder.Append("; ");
                }
                builder.Append(paths[i]);
            }
            return builder.ToString();
        }

        /// <summary>
        /// 从 JSON 文本里取一个字符串键（容错：缺键返回 null）。
        /// openMode / edgeAppId 走这里，不再去解析 ps1 —— 那一版把两个字段
        /// 放进 DshLauncherDaemon_Config.ps1，而 ps1 的写入是"只替换已存在的行"，
        /// 字段不存在时会被静默跳过，于是保存后重开又变回默认。
        /// </summary>
        private static string ReadAllTextUtf8(string path)
        {
            try
            {
                return File.ReadAllText(path, Encoding.UTF8);
            }
            catch (Exception)
            {
                return File.ReadAllText(path);
            }
        }

        // ---------------------------------------------------------------
        // Tiny tolerant flat-JSON readers (no System.Web.Extensions needed)
        // ---------------------------------------------------------------

        // Find "key", then the next ':', then the next quoted string.
        private static string ReadStringValue(string json, string key)
        {
            if (json == null)
            {
                return null;
            }

            int keyIndex = FindKey(json, key);
            if (keyIndex < 0)
            {
                return null;
            }

            int colon = json.IndexOf(':', keyIndex);
            if (colon < 0)
            {
                return null;
            }

            // The value must be a quoted string starting right after the colon,
            // possibly separated by whitespace. If it is not (for example the file
            // says "daemonExe": , or the value is a number) the key counts as
            // absent instead of accidentally reading the next key.
            int openQuote = colon + 1;
            while (openQuote < json.Length && IsWhiteSpace(json[openQuote]))
            {
                openQuote++;
            }

            if (openQuote >= json.Length || json[openQuote] != '"')
            {
                return null;
            }

            int start = openQuote + 1;
            int end = -1;
            int i = start;

            while (i < json.Length)
            {
                char c = json[i];

                if (c == '\\')
                {
                    // Skip the escaped character.
                    i = i + 2;
                    continue;
                }

                if (c == '"')
                {
                    end = i;
                    break;
                }

                if (c == '\r' || c == '\n')
                {
                    // Unterminated on this line: stop at the line end. This keeps a
                    // hand-edited value that ends with a backslash from swallowing
                    // the rest of the file.
                    break;
                }

                i++;
            }

            if (end < 0)
            {
                end = i;
            }

            if (end <= start)
            {
                return string.Empty;
            }

            string raw = json.Substring(start, end - start);
            return Unescape(raw);
        }

        // Escaped double backslashes and escaped quotes are decoded. A value that
        // contains no "\\" at all is a hand-edited single-backslash path and is
        // returned unchanged.
        private static string Unescape(string raw)
        {
            if (raw == null || raw.Length == 0)
            {
                return raw;
            }

            if (raw.IndexOf("\\\\", StringComparison.Ordinal) < 0)
            {
                return raw;
            }

            StringBuilder builder = new StringBuilder(raw.Length);
            int i = 0;
            while (i < raw.Length)
            {
                char c = raw[i];
                if (c == '\\' && i + 1 < raw.Length)
                {
                    char next = raw[i + 1];
                    if (next == '\\')
                    {
                        builder.Append('\\');
                        i = i + 2;
                        continue;
                    }
                    if (next == '"')
                    {
                        builder.Append('"');
                        i = i + 2;
                        continue;
                    }
                }

                builder.Append(c);
                i++;
            }

            return builder.ToString();
        }

        // Find "key", then the next ':', then the next run of digits.
        private static int ReadIntValue(string json, string key)
        {
            if (json == null)
            {
                return -1;
            }

            int keyIndex = FindKey(json, key);
            if (keyIndex < 0)
            {
                return -1;
            }

            int colon = json.IndexOf(':', keyIndex);
            if (colon < 0)
            {
                return -1;
            }

            int i = colon + 1;
            while (i < json.Length && !IsDigit(json[i]))
            {
                // Stop at the end of this field so digits belonging to a later
                // value can never be picked up.
                char c = json[i];
                if (c == ',' || c == '}' || c == ']' || c == '\r' || c == '\n')
                {
                    return -1;
                }
                i++;
            }

            if (i >= json.Length)
            {
                return -1;
            }

            int start = i;
            while (i < json.Length && IsDigit(json[i]))
            {
                i++;
            }

            string digits = json.Substring(start, i - start);
            int value;
            if (!int.TryParse(digits, NumberStyles.Integer, CultureInfo.InvariantCulture,
                    out value))
            {
                return -1;
            }

            return value;
        }

        // Index just past the quoted key name, or -1 when absent.
        private static int FindKey(string json, string key)
        {
            string needle = "\"" + key + "\"";
            int index = json.IndexOf(needle, StringComparison.Ordinal);
            if (index < 0)
            {
                return -1;
            }

            return index + needle.Length;
        }

        private static bool IsDigit(char c)
        {
            return c >= '0' && c <= '9';
        }

        private static bool IsWhiteSpace(char c)
        {
            return c == ' ' || c == '\t' || c == '\r' || c == '\n';
        }

        // ---------------------------------------------------------------
        // Serialization
        // ---------------------------------------------------------------

        // Writes the shape the loader expects. The daemon path is stored RELATIVE to
        // the install root (R2): that is what keeps the install folder movable, and
        // this method takes the absolute path so no caller can forget to relativize.
        //
        // openMode / edgeAppId 必须一起写回：这份 JSON 里存着「打开方式」，
        // 而本函数只负责刷新端口 —— 早先只写 daemonExe/webPort，会把用户的
        // 打开方式抹成默认值。
        internal static string BuildJson(
            ResolvedPaths paths, string daemonExe, int webPort, string openMode, string edgeAppId)
        {
            string path = ToRelativeDaemonExe(paths, daemonExe);
            path = path.Replace("\\", "\\\\").Replace("\"", "\\\"");

            string mode = (openMode == "app") ? "app" : "browser";
            string appId = edgeAppId == null ? string.Empty : edgeAppId;

            StringBuilder builder = new StringBuilder();
            builder.Append("{\r\n");
            builder.Append("  \"daemonExe\": \"").Append(path).Append("\",\r\n");
            builder.Append("  \"webPort\": ");
            builder.Append(webPort.ToString(CultureInfo.InvariantCulture));
            builder.Append(",\r\n");
            builder.Append("  \"openMode\": \"").Append(mode).Append("\",\r\n");
            builder.Append("  \"edgeAppId\": \"").Append(appId).Append("\"\r\n");
            builder.Append("}\r\n");
            return builder.ToString();
        }
    }
}
