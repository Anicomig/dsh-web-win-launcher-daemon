// Tray\DshWebLauncher.cs - starts dsh web directly from the tray.
//
// The tray's "dsh web" menu item has three states; this file implements the third
// one. When neither the daemon nor dsh web is running, the item starts dsh web on
// its own, so the user does not have to start the daemon just to get the web UI.
//
// The launch deliberately mirrors Start-DshWeb in DshLauncherDaemon.ps1, so a
// tray-started instance is indistinguishable from a daemon-started one:
//
//   <node> "<dsh bin.js>" web --host <host> --port <port> [--no-open] [extra...]
//   cwd  = $CONFIG_WORKSPACE_DIR, or the daemon directory when that is missing
//          (the same fallback the daemon applies)
//   env  = DSH_HOME and DSH_PROFILE_DIR pinned in the child environment
//
// Every parameter is re-read from DshLauncherDaemon_Config.ps1 on each call, so
// editing that file takes effect without restarting the tray.
//
// Why stdout is deliberately NOT redirected: the daemon redirects into
// log\web_<ts>.log because it owns the child for the child's whole lifetime. A
// tray that redirected would hand the child a pipe held by the tray process, and
// exiting the tray ("仅退出 Launcher" must leave dsh web running) would break that
// pipe under a still-running node process. dsh keeps its own structured log under
// %DSH_HOME%\logs\, so no diagnostics are lost.
//
// Language level: C# 5 / .NET Framework 4.0. No null-conditional operators, no
// string interpolation, no expression bodied members, no nameof.

using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Globalization;
using System.IO;
using System.Text;
using System.Text.RegularExpressions;

namespace DshLauncher.Tray
{
    internal static class DshWebLauncher
    {
        private const string DaemonConfigFileName = "DshLauncherDaemon_Config.ps1";

        private const int FallbackPort = 3080;
        private const string FallbackHost = "127.0.0.1";
        private const string FallbackProfile = "web";

        /// <summary>
        /// Starts dsh web and returns a human readable result. Never throws: every
        /// failure comes back as a message the caller can display.
        /// </summary>
        /// <param name="daemonDirectory">
        /// Directory holding DshLauncherDaemon_Config.ps1. Located from the JSON
        /// config, so it follows the daemon wherever the folder is moved.
        /// </param>
        public static string StartDshWeb(string daemonDirectory)
        {
            try
            {
                if (string.IsNullOrEmpty(daemonDirectory))
                {
                    return "启动 dsh web 失败: 尚未确定守护进程目录";
                }

                string configPs1 = Path.Combine(daemonDirectory, DaemonConfigFileName);
                if (!File.Exists(configPs1))
                {
                    return "找不到 " + DaemonConfigFileName + "，无法启动 dsh web";
                }

                string text = ReadAllText(configPs1);

                string nodeExe = ReadStringValue(text, "CONFIG_NODE_EXE");
                string dshCli = ReadStringValue(text, "CONFIG_DSH_CLI");
                string dshHome = ReadStringValue(text, "CONFIG_DSH_HOME");
                string profile = ReadStringValue(text, "CONFIG_DSH_PROFILE");
                string workspace = ReadStringValue(text, "CONFIG_WORKSPACE_DIR");
                string host = ReadStringValue(text, "CONFIG_HOST");
                int port = ReadIntValue(text, "CONFIG_PORT");
                bool noOpen = ReadBoolValue(text, "CONFIG_NO_OPEN", true);

                if (string.IsNullOrEmpty(nodeExe))
                {
                    return "找不到 node.exe: 配置里没有 $CONFIG_NODE_EXE";
                }
                if (!File.Exists(nodeExe))
                {
                    return "找不到 node.exe: " + nodeExe;
                }

                if (string.IsNullOrEmpty(dshCli))
                {
                    return "找不到 dsh 的 bin.js: 配置里没有 $CONFIG_DSH_CLI";
                }
                if (!File.Exists(dshCli))
                {
                    return "找不到 dsh 的 bin.js: " + dshCli;
                }

                if (string.IsNullOrEmpty(host)) host = FallbackHost;
                if (port <= 0) port = FallbackPort;
                if (string.IsNullOrEmpty(profile)) profile = FallbackProfile;

                // The daemon pins DSH_PROFILE_DIR explicitly; a wrong DSH_HOME is the
                // classic way to end up in a different harness home, so validate the
                // profile directory before launching rather than after.
                string profileDir = null;
                if (!string.IsNullOrEmpty(dshHome))
                {
                    profileDir = Path.Combine(Path.Combine(dshHome, "profiles"), profile);
                    if (!Directory.Exists(profileDir))
                    {
                        return "profile 目录不存在: " + profileDir;
                    }
                }

                // Same fallback the daemon uses: an unusable workspace must not stop
                // dsh web from starting.
                string workDir;
                if (!string.IsNullOrEmpty(workspace) && Directory.Exists(workspace))
                {
                    workDir = workspace;
                }
                else
                {
                    workDir = daemonDirectory;
                }

                List<string> args = new List<string>();
                args.Add(Quote(dshCli));
                args.Add("web");
                args.Add("--host");
                args.Add(host);
                args.Add("--port");
                args.Add(port.ToString(CultureInfo.InvariantCulture));
                if (noOpen)
                {
                    args.Add("--no-open");
                }

                List<string> extra = ReadStringList(text, "CONFIG_EXTRA_ARGS");
                for (int i = 0; i < extra.Count; i++)
                {
                    args.Add(Quote(extra[i]));
                }

                ProcessStartInfo si = new ProcessStartInfo();
                si.FileName = nodeExe;
                si.Arguments = string.Join(" ", args.ToArray());
                si.WorkingDirectory = workDir;
                si.WindowStyle = ProcessWindowStyle.Hidden;

                // UseShellExecute must be false, otherwise EnvironmentVariables is
                // ignored. The daemon achieves the same thing by setting $env: in its
                // own process and letting the child inherit it.
                si.UseShellExecute = false;
                si.CreateNoWindow = true;
                if (!string.IsNullOrEmpty(dshHome))
                {
                    si.EnvironmentVariables["DSH_HOME"] = dshHome;
                }
                if (!string.IsNullOrEmpty(profileDir))
                {
                    si.EnvironmentVariables["DSH_PROFILE_DIR"] = profileDir;
                }

                // Capture the readiness line into a file so the token can be
                // recovered, WITHOUT handing the child a pipe.
                //
                // dsh prints "dsh web: http://.../?token=..." on stdout and that line
                // is the only way to obtain the token (it is memory-only in node).
                // A .NET RedirectStandardOutput pipe would be owned by THIS process,
                // so "仅退出 Launcher" - which must leave dsh web running - would
                // break it under a live node. Instead cmd.exe opens the file, node
                // inherits that handle, and cmd exits immediately after spawning.
                // Measured: killing cmd leaves node serving normally (probe 303),
                // because a file handle has no owning process.
                string capturePath = null;
                string logDir = Path.Combine(daemonDirectory, "log");
                try
                {
                    if (!Directory.Exists(logDir)) Directory.CreateDirectory(logDir);
                    capturePath = Path.Combine(logDir,
                        "web_" + DateTime.Now.ToString("yyyy-MM-dd-HH-mm_ss", CultureInfo.InvariantCulture)
                        + "_tray.log");
                }
                catch
                {
                    capturePath = null;
                }

                Process child;
                if (capturePath != null)
                {
                    // cmd /c ""node" "bin.js" web ... > "log" 2>&1"
                    // The outer quotes keep the whole redirected command together.
                    string inner = "\"" + si.FileName + "\" " + si.Arguments
                                 + " > \"" + capturePath + "\" 2>&1";
                    ProcessStartInfo csi = new ProcessStartInfo();
                    csi.FileName = "cmd.exe";
                    csi.Arguments = "/c \"" + inner + "\"";
                    csi.WorkingDirectory = workDir;
                    csi.WindowStyle = ProcessWindowStyle.Hidden;
                    csi.UseShellExecute = false;
                    csi.CreateNoWindow = true;
                    if (!string.IsNullOrEmpty(dshHome))
                    {
                        csi.EnvironmentVariables["DSH_HOME"] = dshHome;
                    }
                    if (!string.IsNullOrEmpty(profileDir))
                    {
                        csi.EnvironmentVariables["DSH_PROFILE_DIR"] = profileDir;
                    }
                    child = Process.Start(csi);
                }
                else
                {
                    child = Process.Start(si);
                }

                if (child == null)
                {
                    return "启动 dsh web 失败: 进程未能创建";
                }

                int pid = 0;
                try { pid = child.Id; }
                catch { }
                try { child.Dispose(); }
                catch { }

                // The pid above is cmd's, not node's, and the token only appears
                // once node has been up for ~20s. Watch the capture file in the
                // background and publish what it finds into token.json.
                if (capturePath != null)
                {
                    try { StartTokenCaptureWatcher(daemonDirectory, port, capturePath); }
                    catch { }
                }

                return "已启动 dsh web (端口 "
                    + port.ToString(CultureInfo.InvariantCulture)
                    + "，PID " + pid.ToString(CultureInfo.InvariantCulture) + ")";
            }
            catch (Exception ex)
            {
                return "启动 dsh web 失败: " + ex.Message;
            }
        }

        // ---- token capture -------------------------------------------------

        /// <summary>
        /// Polls the captured dsh output for the readiness line and publishes the
        /// token into token.json once it appears.
        ///
        /// Runs on a background thread because the line only shows up ~20s after
        /// launch (measured), and the tray must not block while waiting. Gives up
        /// after about two minutes: if the token has not appeared by then, dsh
        /// either failed to start or this build stopped printing it.
        ///
        /// The pid recorded is resolved by asking who is listening on the port,
        /// not the pid Process.Start returned - that one belongs to cmd.exe.
        /// </summary>
        private static void StartTokenCaptureWatcher(string installRoot, int port, string capturePath)
        {
            System.Threading.Thread t = new System.Threading.Thread(
                delegate()
                {
                    try
                    {
                        for (int i = 0; i < 60; i++)
                        {
                            System.Threading.Thread.Sleep(2000);

                            string token = TryReadTokenFromCapture(capturePath, port);
                            if (token == null) continue;

                            int nodePid = 0;
                            try
                            {
                                List<int> pids = TcpListenerProbe.PidsListeningOn(port);
                                if (pids != null && pids.Count > 0) nodePid = pids[0];
                            }
                            catch { }

                            if (nodePid > 0)
                            {
                                TokenStore.TryWrite(installRoot, token, port, nodePid, "tray");
                                return;
                            }
                            // Not listening yet: keep the token, try again next tick.
                        }
                    }
                    catch
                    {
                    }
                });
            t.IsBackground = true;
            t.Start();
        }

        /// <summary>
        /// Extracts the token from a captured log, but only when the advertised
        /// port matches the port we started on.
        /// </summary>
        private static string TryReadTokenFromCapture(string path, int port)
        {
            string text;
            try
            {
                using (FileStream s = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite))
                using (StreamReader r = new StreamReader(s))
                {
                    text = r.ReadToEnd();
                }
            }
            catch
            {
                return null;
            }

            MatchCollection ms = Regex.Matches(text, @"dsh web:\s+(?<url>https?://\S+)");
            for (int i = ms.Count - 1; i >= 0; i--)
            {
                string url = ms[i].Groups["url"].Value.TrimEnd('.', ',', ')');
                Match pm = Regex.Match(url, @":(?<p>\d+)/");
                if (pm.Success)
                {
                    int p;
                    if (int.TryParse(pm.Groups["p"].Value, out p) && p != port) continue;
                }
                Match tm = Regex.Match(url, @"[?&]token=(?<t>[A-Za-z0-9_\-]+)");
                if (tm.Success) return tm.Groups["t"].Value;
            }
            return null;
        }

        // ---- config reading ------------------------------------------------

        private static string ReadAllText(string path)
        {
            try
            {
                return File.ReadAllText(path, Encoding.UTF8);
            }
            catch (Exception)
            {
                // Fall back to the ambient encoding when the strict read fails.
                return File.ReadAllText(path);
            }
        }

        // $CONFIG_NAME = "value"
        private static string ReadStringValue(string text, string name)
        {
            Match m = Regex.Match(text,
                "\\$\\s*" + name + "\\s*=\\s*\"([^\"]*)\"",
                RegexOptions.Multiline);
            return m.Success ? m.Groups[1].Value : null;
        }

        // $CONFIG_NAME = 3080
        private static int ReadIntValue(string text, string name)
        {
            Match m = Regex.Match(text,
                "\\$\\s*" + name + "\\s*=\\s*(\\d+)",
                RegexOptions.Multiline);
            if (!m.Success)
            {
                return 0;
            }

            int value;
            if (!int.TryParse(m.Groups[1].Value, NumberStyles.Integer,
                    CultureInfo.InvariantCulture, out value))
            {
                return 0;
            }
            return value;
        }

        // $CONFIG_NAME = $true / $false
        //
        // defaultWhenMissing exists because a missing $CONFIG_NO_OPEN must not be
        // read as "false": that would pop a browser window open on a tray-initiated
        // start, and the menu already has a dedicated "打开网页" entry for that.
        private static bool ReadBoolValue(string text, string name, bool defaultWhenMissing)
        {
            Match m = Regex.Match(text,
                "\\$\\s*" + name + "\\s*=\\s*\\$(true|false)",
                RegexOptions.IgnoreCase | RegexOptions.Multiline);
            if (!m.Success)
            {
                return defaultWhenMissing;
            }
            return string.Equals(m.Groups[1].Value, "true", StringComparison.OrdinalIgnoreCase);
        }

        // $CONFIG_NAME = @("a", "b")  -> ["a", "b"]
        private static List<string> ReadStringList(string text, string name)
        {
            List<string> result = new List<string>();

            Match m = Regex.Match(text,
                "\\$\\s*" + name + "\\s*=\\s*@\\s*\\(([^)]*)\\)",
                RegexOptions.Multiline);
            if (!m.Success)
            {
                return result;
            }

            MatchCollection quoted = Regex.Matches(m.Groups[1].Value, "\"([^\"]*)\"");
            for (int i = 0; i < quoted.Count; i++)
            {
                string value = quoted[i].Groups[1].Value;
                if (value.Length > 0)
                {
                    result.Add(value);
                }
            }
            return result;
        }

        // Config values are filesystem paths and switch names; they never contain a
        // double quote, so plain wrapping is sufficient for the Win32 command line.
        private static string Quote(string value)
        {
            return "\"" + value + "\"";
        }
    }
}