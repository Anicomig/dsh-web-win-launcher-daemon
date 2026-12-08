// Tray\DaemonController.cs - daemon lifecycle actions used by the tray menu.
//
// Every member only returns a human-readable result string and never lets an
// exception escape: the caller decides how (or whether) to display it. There is
// deliberately no MessageBox and no UI dependency here beyond Process.Start.
//
// The configuration provider is invoked on EVERY operation, so the daemon path,
// port and log directory are always re-read from the JSON config in real time.
// It is never cached.

namespace DshLauncher.Tray
{
    using System;
    using System.Collections.Generic;
    using System.Diagnostics;
    using System.IO;
    using System.Management;
    using System.Text.RegularExpressions;
    using System.Threading;

    internal sealed class DaemonController
    {
        /// <summary>
        /// Re-read on every operation; must not be cached.
        /// </summary>
        private readonly Func<TrayConfig> _configProvider;

        /// <summary>
        /// Name of the daemon process image, without extension.
        /// </summary>
        public const string DaemonProcessName = "DshLauncherDaemon";

        public DaemonController(Func<TrayConfig> configProvider)
        {
            if (configProvider == null)
            {
                throw new ArgumentNullException("configProvider");
            }

            _configProvider = configProvider;
        }

        /// <summary>
        /// True when at least one process named DaemonProcessName is running.
        /// Any failure to enumerate processes is reported as "not running".
        /// </summary>
        public bool IsDaemonRunning()
        {
            Process[] procs = null;

            try
            {
                procs = Process.GetProcessesByName(DaemonProcessName);
                if (procs == null)
                {
                    return false;
                }

                return procs.Length > 0;
            }
            catch
            {
                return false;
            }
            finally
            {
                DisposeAll(procs);
            }
        }

        /// <summary>
        /// Opens the daemon web UI:
        ///   - default browser when OPEN_MODE = browser
        ///   - Edge PWA app window when OPEN_MODE = app and an app-id is configured
        /// </summary>
        public string OpenWeb()
        {
            try
            {
                TrayConfig cfg = _configProvider();
                return OpenWebUrl(cfg, cfg.WebUrl, null);
            }
            catch (Exception ex)
            {
                return "打开网页失败: " + ex.Message;
            }
        }

        /// <summary>
        /// The authenticated URL for the instance serving the configured port, or
        /// null when none can be had.
        ///
        /// Primary source is the in-process `dsh-get-token-url` plugin: it mints a
        /// fresh URL from the running DSH process, so what comes back is by
        /// construction the current token - there is nothing to be stale.
        ///
        /// Fallback is the captured stdout log, for installs without the plugin.
        /// That path can hand back a token from an earlier process, so it is only
        /// used when the bridge is unavailable, and the caller is expected to treat
        /// a wrong answer as "the browser will 401" rather than as a crash.
        /// </summary>
        public string ResolveTokenUrl(TrayConfig cfg)
        {
            if (cfg == null) return null;

            // 1) the bridge plugin (fresh by construction)
            string fromBridge = BridgeClient.TryGetUrl(cfg.DshHome, cfg.WebPort);
            if (!string.IsNullOrEmpty(fromBridge)) return fromBridge;

            // 2) captured log (best effort, no plugin)
            return WebTokenReader.TryReadLatestUrl(cfg.LogDirectory);
        }

        /// <summary>
        /// Opens the web UI in the default browser, explicitly at the authenticated
        /// URL when one is available.
        ///
        /// This is the "打开网页" entry under the PWA parent. It exists because a PWA
        /// window cannot be pointed at a token URL: when the profile's session cookie
        /// has expired the PWA opens blank, and a real browser navigation to the
        /// token URL is what re-establishes it.
        /// </summary>
        public string OpenWebInBrowser()
        {
            try
            {
                TrayConfig cfg = _configProvider();
                string url = ResolveTokenUrl(cfg);
                if (string.IsNullOrEmpty(url)) url = cfg.WebUrl;

                Process.Start(url);
                return "已打开 " + url;
            }
            catch (Exception ex)
            {
                return "打开网页失败: " + ex.Message;
            }
        }

        /// <summary>
        /// Opens the web UI at a specific URL (normally the one carrying the
        /// process token), honouring the configured open mode.
        ///
        /// Edge PWA mode cannot navigate to an arbitrary URL: the window is
        /// addressed by --app-id. So there the token is not applicable and the
        /// normal app launch is used, with a caller-supplied note explaining the
        /// substitution - the alternative would be silently launching a surface
        /// that ignores the requested URL.
        /// </summary>
        public string OpenWebUrl(TrayConfig cfg, string url, string pwaNote)
        {
            try
            {
                if (cfg.OpenMode == "app" && !string.IsNullOrEmpty(cfg.EdgeAppId))
                {
                    string launched = OpenWebAsEdgeApp(cfg);
                    return pwaNote == null ? launched : launched + "；" + pwaNote;
                }

                Process.Start(url);
                return "已打开 " + url;
            }
            catch (Exception ex)
            {
                return "打开网页失败: " + ex.Message;
            }
        }

        private string OpenWebAsEdgeApp(TrayConfig cfg)
        {
            // 沿用 README 推荐的 msedge.exe 候选路径；找不到回退到默认浏览器 + 提示
            string edge = LocateEdgeExe();
            if (edge == null)
            {
                Process.Start(cfg.WebUrl);
                return "未找到 msedge.exe，已用默认浏览器打开 " + cfg.WebUrl;
            }
            var psi = new ProcessStartInfo
            {
                FileName = edge,
                // --profile-directory=Default 与 daemon 一致；--app-id 走"已注册应用"路径
                // 会复用已开过的窗口（这是 PWA 的正常行为，文档坑 2 验证过）
                Arguments = "--profile-directory=Default --app-id=" + cfg.EdgeAppId,
                UseShellExecute = true
            };
            try
            {
                Process.Start(psi);
                return "已打开网页应用 " + (cfg.EdgeAppId.Length > 8 ? cfg.EdgeAppId.Substring(0, 8) + "..." : cfg.EdgeAppId);
            }
            catch (Exception ex)
            {
                // 启动失败回退到默认浏览器，不让用户被卡住
                Process.Start(cfg.WebUrl);
                return "用 Edge PWA 启动失败（" + ex.Message + "），已回退到默认浏览器";
            }
        }

        private static string LocateEdgeExe()
        {
            string[] candidates =
            {
                Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ProgramFilesX86),
                             "Microsoft", "Edge", "Application", "msedge.exe"),
                Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles),
                             "Microsoft", "Edge", "Application", "msedge.exe")
            };
            foreach (var c in candidates) if (File.Exists(c)) return c;
            return null;
        }

        /// <summary>
        /// Starts the daemon executable without elevation and without waiting.
        /// UseShellExecute is used so the shell can resolve the image, but no
        /// elevation verb is requested: the daemon must start with no UAC prompt.
        /// </summary>
        public string StartDaemon()
        {
            try
            {
                TrayConfig cfg = _configProvider();

                // R3: a missing daemon must degrade, not spin. Trying to start a
                // non-existent image (or letting the menu toggle restart it forever)
                // turns into an empty restart loop, so report the component as absent.
                if (!cfg.HasDaemon)
                {
                    return "未安装守护进程组件（daemon）";
                }

                if (!File.Exists(cfg.DaemonExePath))
                {
                    return "找不到守护进程: " + cfg.DaemonExePath;
                }

                if (IsDaemonRunning())
                {
                    return "守护进程已在运行";
                }

                ProcessStartInfo si = new ProcessStartInfo();
                si.FileName = cfg.DaemonExePath;
                si.WorkingDirectory = cfg.Paths.DaemonDir;
                si.UseShellExecute = true;

                Process.Start(si);
                return "已启动守护进程";
            }
            catch (Exception ex)
            {
                return "启动守护进程失败: " + ex.Message;
            }
        }

        /// <summary>
        /// Asks every daemon process to exit on its own, waiting up to waitMs for
        /// it to actually disappear. Never kills: the caller decides whether to
        /// escalate (see StopDaemon).
        ///
        /// Returns a human-readable string whose PREFIX carries the meaning:
        ///   "已结束" / "守护进程未在运行"  -> the daemon is gone, success
        ///   anything else                  -> it is still running (or unknown)
        /// StopDaemon relies on exactly that contract.
        /// </summary>
        public string StopDaemonGracefully(int waitMs)
        {
            Process[] procs = null;

            try
            {
                procs = Process.GetProcessesByName(DaemonProcessName);
                if (procs == null || procs.Length == 0)
                {
                    return "守护进程未在运行";
                }

                string eventName = null;

                try
                {
                    TrayConfig cfg = _configProvider();
                    eventName = LauncherPaths.ExitSignalName.For(cfg.Paths.InstallRoot, "Daemon");

                    EventWaitHandle ev;
                    try
                    {
                        // OpenExisting, deliberately NOT a new EventWaitHandle:
                        // creating one here would leave a stray kernel object that
                        // nobody waits on, and would make a missing daemon look
                        // like a daemon that is merely slow to respond.
                        ev = EventWaitHandle.OpenExisting(eventName);
                    }
                    catch (WaitHandleCannotBeOpenedException)
                    {
                        // The process exists but never created its exit event: an
                        // older build, or one still in its startup path. Report it;
                        // do not silently kill, the caller decides.
                        return "守护进程没有响应退出请求（未创建退出事件），可能是旧版本";
                    }

                    using (ev)
                    {
                        ev.Set();
                    }
                }
                finally
                {
                    DisposeAll(procs);
                    procs = null;
                }

                int waited = 0;
                while (waited < waitMs)
                {
                    Process[] left = Process.GetProcessesByName(DaemonProcessName);
                    int remaining = left == null ? 0 : left.Length;
                    DisposeAll(left);

                    if (remaining == 0)
                    {
                        return "已结束守护进程（礼貌退出）";
                    }

                    Thread.Sleep(100);
                    waited += 100;
                }

                return "守护进程仍在运行（" + (waitMs / 1000).ToString() +
                       " 秒内未响应退出请求，事件 " + eventName + "）";
            }
            catch (Exception ex)
            {
                return "结束守护进程失败: " + ex.Message;
            }
            finally
            {
                DisposeAll(procs);
            }
        }

        /// <summary>
        /// Stops the daemon: ask politely first, kill only if that fails.
        ///
        /// Order matters. A killed daemon leaves its node child running; a daemon
        /// that exits on request also leaves node running, but it gets to write
        /// its shutdown line to the log first, which is what makes a post-mortem
        /// possible.
        /// </summary>
        public string StopDaemon()
        {
            string polite = StopDaemonGracefully(5000);
            if (polite.StartsWith("已结束") || polite.StartsWith("守护进程未在运行"))
            {
                return polite;
            }

            // Escalation: the daemon ignored (or could not receive) the request.
            return polite + "；已改为强制结束：" + KillDaemonProcesses();
        }

        /// <summary>
        /// Kills every process named DaemonProcessName and reports the outcome.
        /// Processes that cannot be killed (typically because the daemon runs at
        /// a higher integrity level) are counted and reported, not thrown.
        /// </summary>
        private string KillDaemonProcesses()
        {
            Process[] procs = null;

            try
            {
                procs = Process.GetProcessesByName(DaemonProcessName);
                if (procs == null || procs.Length == 0)
                {
                    return "守护进程未在运行";
                }

                int killed = 0;
                int failed = 0;

                for (int i = 0; i < procs.Length; i++)
                {
                    Process p = procs[i];

                    try
                    {
                        p.Kill();
                        killed++;
                    }
                    catch
                    {
                        failed++;
                    }

                    // Give the OS a moment to reap the process. This must never
                    // propagate: the kill result is already recorded above.
                    try
                    {
                        p.WaitForExit(3000);
                    }
                    catch
                    {
                    }
                }

                string message = "已结束守护进程 (" + killed.ToString() + " 个)";
                if (failed > 0)
                {
                    message += "，" + failed.ToString() + " 个失败（可能需要管理员权限）";
                }

                return message;
            }
            catch (Exception ex)
            {
                return "结束守护进程失败: " + ex.Message;
            }
            finally
            {
                DisposeAll(procs);
            }
        }

        /// <summary>
        /// Opens the configured log directory in Explorer, creating it first when
        /// it does not exist yet.
        /// </summary>
        public string OpenLogFolder()
        {
            try
            {
                TrayConfig cfg = _configProvider();

                if (!Directory.Exists(cfg.LogDirectory))
                {
                    try
                    {
                        Directory.CreateDirectory(cfg.LogDirectory);
                    }
                    catch
                    {
                        return "日志目录不存在: " + cfg.LogDirectory;
                    }
                }

                Process.Start("explorer.exe", "\"" + cfg.LogDirectory + "\"");
                return "已打开 " + cfg.LogDirectory;
            }
            catch (Exception ex)
            {
                return "打开日志目录失败: " + ex.Message;
            }
        }

        /// <summary>
        /// True when a dsh web node process is running. Used only for menu labelling.
        /// </summary>
        public bool IsDshWebRunning()
        {
            try
            {
                return FindDshWebProcessIds().Count > 0;
            }
            catch
            {
                return false;
            }
        }

        /// <summary>
        /// Kills the dsh web node process once.
        ///
        /// Note this is intentionally a ONE-SHOT kill: while the daemon is alive it
        /// polls port 3080 and will start a fresh node within its next poll, which is
        /// exactly what makes this action useful as a "restart dsh web". When the
        /// daemon is not running nothing brings node back, so the menu labels the same
        /// action "close dsh web" instead.
        /// </summary>
        public string StopDshWeb()
        {
            try
            {
                List<int> pids = FindDshWebProcessIds();
                if (pids.Count == 0)
                {
                    int wp = ConfiguredWebPort();
                        return wp > 0
                            ? ("端口 " + wp + " 上没有发现 dsh web 进程（其它端口上的实例不会被触碰）")
                            : "未发现运行中的 dsh web 进程";
                }

                int killed = 0;
                int failed = 0;

                for (int i = 0; i < pids.Count; i++)
                {
                    Process p = null;
                    try
                    {
                        p = Process.GetProcessById(pids[i]);
                        p.Kill();
                        try { p.WaitForExit(3000); }
                        catch { }
                        killed++;
                    }
                    catch
                    {
                        failed++;
                    }
                    finally
                    {
                        if (p != null)
                        {
                            try { p.Dispose(); }
                            catch { }
                        }
                    }
                }

                string message = "已结束 dsh web 进程 (" + killed + " 个)";
                if (failed > 0)
                {
                    message += "，" + failed + " 个失败（可能需要管理员权限）";
                }
                return message;
            }
            catch (Exception ex)
            {
                return "结束 dsh web 失败: " + ex.Message;
            }
        }

        /// <summary>
        /// Starts dsh web when neither the daemon nor dsh web is running.
        ///
        /// This is the third state of the tray's dsh web entry; the other two states
        /// both reuse StopDshWeb. It launches node directly rather than starting the
        /// daemon, which keeps the two menu entries independent: "启动 dsh web" leaves
        /// the daemon stopped, so the entry then reads "关闭 dsh web" until the user
        /// starts the daemon from its own entry.
        /// </summary>
        public string StartDshWeb()
        {
            try
            {
                TrayConfig cfg = _configProvider();
                return DshWebLauncher.StartDshWeb(cfg.Paths);
            }
            catch (Exception ex)
            {
                return "启动 dsh web 失败: " + ex.Message;
            }
        }

        /// <summary>
        /// Locates dsh web node processes by two independent signals:
        ///
        ///   1. the process is a child of a live DshLauncherDaemon process - precise,
        ///      and the normal case;
        ///   2. the command line looks like the dsh CLI running the web profile -
        ///      the fallback for a node process orphaned when the daemon exited, since
        ///      its recorded parent PID then points at a dead process.
        ///
        /// The desktop profile is explicitly excluded so the Electron application is
        /// never touched. Returns an empty list if process enumeration is unavailable.
        /// </summary>
        /// <summary>
        /// The web port we are supposed to manage. 0 when it cannot be determined,
        /// in which case the narrowing step is skipped rather than guessed.
        /// </summary>
        private int ConfiguredWebPort()
        {
            try
            {
                TrayConfig cfg = _configProvider();
                if (cfg == null) return 0;
                return cfg.WebPort;
            }
            catch
            {
                return 0;
            }
        }

        private List<int> FindDshWebProcessIds()
        {
            List<int> found = new List<int>();

            int webPort = ConfiguredWebPort();
            List<int> listeningOnOurPort = TcpListenerProbe.PidsListeningOn(webPort);

            List<int> daemonPids = new List<int>();
            try
            {
                Process[] daemons = Process.GetProcessesByName(DaemonProcessName);
                for (int i = 0; i < daemons.Length; i++)
                {
                    try { daemonPids.Add(daemons[i].Id); }
                    catch { }
                }
                DisposeAll(daemons);
            }
            catch
            {
            }

            try
            {
                ManagementObjectSearcher searcher = new ManagementObjectSearcher(
                    "SELECT ProcessId, ParentProcessId, CommandLine FROM Win32_Process WHERE Name='node.exe'");

                ManagementObjectCollection rows = searcher.Get();
                try
                {
                    foreach (ManagementBaseObject row in rows)
                    {
                        int pid = Convert.ToInt32(row["ProcessId"]);
                        int parentPid = Convert.ToInt32(row["ParentProcessId"]);
                        object rawCmd = row["CommandLine"];
                        string cmd = rawCmd == null ? string.Empty : rawCmd.ToString();

                        bool isDaemonChild = daemonPids.Contains(parentPid);

                        bool looksLikeDshWeb =
                            cmd.IndexOf("deepseek-ai", StringComparison.OrdinalIgnoreCase) >= 0
                            && cmd.IndexOf("bin.js", StringComparison.OrdinalIgnoreCase) >= 0
                            && Regex.IsMatch(cmd, @"(^|\s)web(\s|$)", RegexOptions.IgnoreCase)
                            && cmd.IndexOf("desktop", StringComparison.OrdinalIgnoreCase) < 0;

                        if (!isDaemonChild && !looksLikeDshWeb) continue;

                        // Narrowing: a dsh web the user started on another port is
                        // none of ours, even though it looks exactly like ours.
                        if (!DshWebScope.IsOurDshWeb(cmd, webPort, listeningOnOurPort.Contains(pid)))
                        {
                            continue;
                        }

                        if (!found.Contains(pid)) found.Add(pid);
                    }
                }
                finally
                {
                    try { rows.Dispose(); } catch { }
                    try { searcher.Dispose(); } catch { }
                }
            }
            catch
            {
                // WMI unavailable: fall back to whatever the daemon-child pass found.
            }

            return found;
        }

        /// <summary>
        /// Disposes a process array without ever throwing; null entries and null
        /// arrays are tolerated.
        /// </summary>
        private static void DisposeAll(Process[] procs)
        {
            if (procs == null)
            {
                return;
            }

            for (int i = 0; i < procs.Length; i++)
            {
                if (procs[i] == null)
                {
                    continue;
                }

                try
                {
                    procs[i].Dispose();
                }
                catch
                {
                }
            }
        }
    }
}