// Tray\TokenStore.cs - the shared token file plus the checks that decide whether
// the token in it still belongs to the instance actually serving the port.
//
// WHY A FILE AT ALL
// -----------------
// The token cannot be recomputed: dsh-client-connection mints it per process with
// randomBytes and keeps it in memory. It only ever reaches the outside world as
// the startup line dsh prints on stdout:
//
//     dsh web: http://127.0.0.1:<port>/?token=<token>
//
// The daemon captures that line into log\web_<ts>.log. The tray's own launcher
// cannot use a pipe for the same purpose (the pipe would die with the tray while
// node keeps running), so it redirects to a file instead. Both paths then publish
// what they found into one place - token.json - so the menu has a single source
// to read regardless of who started dsh web.
//
// WHY THE EXTRA FIELDS
// --------------------
// A token is only meaningful for the process that minted it: restart dsh web and
// the old token is dead. Worse, "newest log file" is not a reliable proxy for
// "current instance" - a tray-started instance writes no captured log at all, and
// a daemon restart can leave a newer log on disk while an older process still
// owns the port. So the file records the identity of its writer and every one of
// those facts is re-checked before the token is trusted:
//
//   1. port     - the token must be for the port we are about to open
//   2. pid      - that process must still be alive
//      pidStart - and must be the SAME process, not a recycled pid
//   3. an HTTP probe must still accept the token (303)
//
// Layer 3 is the only one that cannot be fooled: layers 1-2 are cheap local
// rejections, the probe is the final answer. It is safe to repeat because the
// token is a process-level constant rather than a single-use nonce - measured,
// two probes in a row both returned 303.
//
// Language level: C# 5 / .NET Framework 4.0.

using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Net;
using System.Text;
using System.Text.RegularExpressions;

namespace DshLauncher.Tray
{
    /// <summary>
    /// What token.json holds. Every field is written by the component that
    /// captured the readiness line; none of them are guesses.
    /// </summary>
    internal sealed class TokenRecord
    {
        public string Token;
        public int Port;
        public int Pid;
        public string PidStart;   // ISO-8601, rounded to seconds
        public string WrittenAt;  // ISO-8601
        public string Source;     // "daemon" | "tray"
    }

    internal static class TokenStore
    {
        private const string FileName = "token.json";

        // A pid can be reused by the OS within seconds on a busy machine, so the
        // start time is compared with a small tolerance. It only has to separate
        // "same process" from "different process", not to be exact.
        private const double PidStartToleranceSeconds = 3.0;

        // Local loopback only. This bounds a menu right-click: the probe runs on
        // every open (by design - see the class comment), so it must never hang.
        // 300ms is ample for 127.0.0.1 (a healthy round trip measures ~5ms) while
        // keeping the worst case - a wedged dsh web that accepts but never replies -
        // short enough that the menu still feels immediate.
        private const int ProbeTimeoutMs = 300;

        private static readonly Regex TokenField = new Regex(
            "\"token\"\\s*:\\s*\"(?<v>[^\"]*)\"", RegexOptions.Compiled);
        private static readonly Regex PortField = new Regex(
            "\"port\"\\s*:\\s*(?<v>\\d+)", RegexOptions.Compiled);
        private static readonly Regex PidField = new Regex(
            "\"pid\"\\s*:\\s*(?<v>\\d+)", RegexOptions.Compiled);
        private static readonly Regex PidStartField = new Regex(
            "\"pidStart\"\\s*:\\s*\"(?<v>[^\"]*)\"", RegexOptions.Compiled);
        private static readonly Regex WrittenAtField = new Regex(
            "\"writtenAt\"\\s*:\\s*\"(?<v>[^\"]*)\"", RegexOptions.Compiled);
        private static readonly Regex SourceField = new Regex(
            "\"source\"\\s*:\\s*\"(?<v>[^\"]*)\"", RegexOptions.Compiled);

        /// <summary>Full path of token.json for an installation root.</summary>
        internal static string PathFor(string installRoot)
        {
            if (string.IsNullOrEmpty(installRoot)) return null;
            return Path.Combine(installRoot, FileName);
        }

        // ---- writing ------------------------------------------------------

        /// <summary>
        /// Publishes a token for the instance that produced it. Silently does
        /// nothing when the inputs are unusable: a missing token file only costs
        /// the menu its token-aware entries, it must never break startup.
        /// </summary>
        internal static bool TryWrite(string installRoot, string token, int port,
                                      int pid, string source)
        {
            if (string.IsNullOrEmpty(installRoot) || string.IsNullOrEmpty(token)) return false;
            if (port <= 0 || pid <= 0) return false;

            try
            {
                string pidStart = TryGetProcessStart(pid);
                string json = BuildJson(token, port, pid, pidStart, source);
                string path = PathFor(installRoot);
                string tmp = path + ".tmp";

                // Atomic: a reader must never observe a half-written file.
                File.WriteAllText(tmp, json, new UTF8Encoding(false));
                if (File.Exists(path))
                {
                    File.Replace(tmp, path, null);
                }
                else
                {
                    File.Move(tmp, path);
                }
                return true;
            }
            catch
            {
                return false;
            }
        }

        /// <summary>Removes the file. Called when dsh web stops, so no stale
        /// credential is left lying around.</summary>
        internal static void TryDelete(string installRoot)
        {
            try
            {
                string path = PathFor(installRoot);
                if (path != null && File.Exists(path)) File.Delete(path);
                if (path != null && File.Exists(path + ".tmp")) File.Delete(path + ".tmp");
            }
            catch
            {
            }
        }

        private static string BuildJson(string token, int port, int pid,
                                        string pidStart, string source)
        {
            StringBuilder sb = new StringBuilder();
            sb.Append("{\r\n");
            sb.Append("  \"token\": \"").Append(Escape(token)).Append("\",\r\n");
            sb.Append("  \"port\": ").Append(port.ToString(CultureInfo.InvariantCulture)).Append(",\r\n");
            sb.Append("  \"pid\": ").Append(pid.ToString(CultureInfo.InvariantCulture)).Append(",\r\n");
            sb.Append("  \"pidStart\": \"").Append(Escape(pidStart)).Append("\",\r\n");
            sb.Append("  \"writtenAt\": \"").Append(NowIso()).Append("\",\r\n");
            sb.Append("  \"source\": \"").Append(Escape(source)).Append("\"\r\n");
            sb.Append("}\r\n");
            return sb.ToString();
        }

        private static string Escape(string s)
        {
            if (s == null) return string.Empty;
            return s.Replace("\\", "\\\\").Replace("\"", "\\\"");
        }

        // ---- reading ------------------------------------------------------

        /// <summary>Parses token.json. Returns null when absent or unreadable.</summary>
        internal static TokenRecord TryRead(string installRoot)
        {
            try
            {
                string path = PathFor(installRoot);
                if (path == null || !File.Exists(path)) return null;

                string text = File.ReadAllText(path, Encoding.UTF8);
                TokenRecord r = new TokenRecord();

                Match m = TokenField.Match(text);
                if (!m.Success) return null;
                r.Token = Unescape(m.Groups["v"].Value);
                if (r.Token.Length == 0) return null;

                m = PortField.Match(text);
                r.Port = m.Success ? int.Parse(m.Groups["v"].Value, CultureInfo.InvariantCulture) : 0;

                m = PidField.Match(text);
                r.Pid = m.Success ? int.Parse(m.Groups["v"].Value, CultureInfo.InvariantCulture) : 0;

                m = PidStartField.Match(text);
                r.PidStart = m.Success ? m.Groups["v"].Value : string.Empty;

                m = WrittenAtField.Match(text);
                r.WrittenAt = m.Success ? m.Groups["v"].Value : string.Empty;

                m = SourceField.Match(text);
                r.Source = m.Success ? m.Groups["v"].Value : string.Empty;

                return r;
            }
            catch
            {
                return null;
            }
        }

        private static string Unescape(string s)
        {
            if (string.IsNullOrEmpty(s)) return string.Empty;
            return s.Replace("\\\"", "\"").Replace("\\\\", "\\");
        }

        // ---- validation ---------------------------------------------------

        /// <summary>
        /// The token to use, or null when there is no token that provably belongs
        /// to the instance serving <paramref name="expectedPort"/> right now.
        ///
        /// Layers 1 and 2 are local and cheap; layer 3 is the deciding one.
        /// </summary>
        internal static string ResolveUsableToken(string installRoot, int expectedPort)
        {
            TokenRecord r = TryRead(installRoot);
            if (r == null) return null;

            // Layer 1: recorded for a different port - not our instance.
            if (r.Port > 0 && expectedPort > 0 && r.Port != expectedPort) return null;

            // Layer 2: the writer must still be the same live process.
            if (!WriterStillAlive(r)) return null;

            // Layer 3: the server itself must still accept it.
            if (!ProbeAccepts(expectedPort, r.Token)) return null;

            return r.Token;
        }

        /// <summary>
        /// True when the recorded pid is running and its start time matches.
        /// Guards against pid reuse: an unrelated process that inherited the
        /// number would start at a different moment.
        /// </summary>
        internal static bool WriterStillAlive(TokenRecord r)
        {
            try
            {
                if (r.Pid <= 0) return false;

                System.Diagnostics.Process p;
                try
                {
                    p = System.Diagnostics.Process.GetProcessById(r.Pid);
                }
                catch
                {
                    return false;   // no such process
                }

                if (p == null) return false;
                if (p.HasExited) return false;

                // When pidStart is missing the file predates this field; accept
                // liveness alone rather than rejecting an otherwise good token.
                if (string.IsNullOrEmpty(r.PidStart)) return true;

                DateTime recorded;
                if (!TryParseIso(r.PidStart, out recorded)) return true;

                DateTime actual;
                try { actual = p.StartTime.ToUniversalTime(); }
                catch { return true; }   // access denied: fall back to liveness

                double drift = Math.Abs((actual - recorded).TotalSeconds);
                return drift <= PidStartToleranceSeconds;
            }
            catch
            {
                return false;
            }
        }

        /// <summary>
        /// True when GET /?token=X is answered with 303, i.e. the server accepted
        /// the token and minted a session cookie. 401 means the token belongs to a
        /// dead instance.
        /// </summary>
        internal static bool ProbeAccepts(int port, string token)
        {
            if (port <= 0 || string.IsNullOrEmpty(token)) return false;

            try
            {
                string url = "http://127.0.0.1:" + port.ToString(CultureInfo.InvariantCulture)
                           + "/?token=" + Uri.EscapeDataString(token);

                HttpWebRequest req = (HttpWebRequest)WebRequest.Create(url);
                req.Method = "GET";
                req.Timeout = ProbeTimeoutMs;
                req.ReadWriteTimeout = ProbeTimeoutMs;
                // The exchange is meaningless to follow: we only care about the
                // status code, and following it would set a cookie we do not use.
                req.AllowAutoRedirect = false;
                req.Proxy = null;               // loopback must never go via a proxy
                req.UserAgent = "DshLauncher/token-probe";

                using (HttpWebResponse resp = (HttpWebResponse)req.GetResponse())
                {
                    return (int)resp.StatusCode == 303;
                }
            }
            catch (WebException ex)
            {
                // 401 arrives as an exception on .NET; that is the normal
                // "token is stale" answer, not a failure.
                HttpWebResponse resp = ex.Response as HttpWebResponse;
                if (resp != null)
                {
                    int code = (int)resp.StatusCode;
                    resp.Close();
                    return code == 303;
                }
                return false;
            }
            catch
            {
                return false;
            }
        }

        /// <summary>
        /// Returns true when the token is currently accepted by the server.
        ///
        /// NOT a cookie seeding step. Kept deliberately honest: this only proves
        /// the server would mint a cookie for this token. It cannot put that
        /// cookie into the browser profile - the Set-Cookie it receives is
        /// discarded (no CookieContainer), and the Edge cookie store is written
        /// only by the browser itself. Recovering an expired cookie is what the
        /// menu's "打开网页" entry is for.
        /// </summary>
        internal static bool IsTokenAccepted(int port, string token)
        {
            return ProbeAccepts(port, token);
        }

        // ---- helpers ------------------------------------------------------

        internal static string TryGetProcessStart(int pid)
        {
            try
            {
                System.Diagnostics.Process p = System.Diagnostics.Process.GetProcessById(pid);
                if (p == null) return string.Empty;
                return p.StartTime.ToUniversalTime()
                    .ToString("yyyy-MM-dd'T'HH:mm:ss'Z'", CultureInfo.InvariantCulture);
            }
            catch
            {
                return string.Empty;
            }
        }

        private static string NowIso()
        {
            return DateTime.UtcNow.ToString("yyyy-MM-dd'T'HH:mm:ss'Z'", CultureInfo.InvariantCulture);
        }

        private static bool TryParseIso(string s, out DateTime value)
        {
            value = DateTime.MinValue;
            if (string.IsNullOrEmpty(s)) return false;
            return DateTime.TryParse(s, CultureInfo.InvariantCulture,
                DateTimeStyles.AdjustToUniversal | DateTimeStyles.AssumeUniversal,
                out value);
        }

        /// <summary>
        /// Scans the daemon's captured logs for the newest readiness line, used as
        /// a fallback when token.json is missing (for example an instance started
        /// before this build). Kept here so both sources live in one file.
        /// </summary>
        internal static string TryResolveFromLogs(string logDirectory, int expectedPort)
        {
            if (string.IsNullOrEmpty(logDirectory) || !Directory.Exists(logDirectory)) return null;

            List<FileInfo> files;
            try
            {
                files = new List<FileInfo>();
                foreach (string path in Directory.GetFiles(logDirectory, "web_*.log"))
                {
                    files.Add(new FileInfo(path));
                }
            }
            catch
            {
                return null;
            }

            // Filename carries the start timestamp; mtime only moves when buffered
            // output flushes, so it cannot order these files reliably.
            files.Sort(delegate(FileInfo a, FileInfo b)
            {
                return string.CompareOrdinal(b.Name, a.Name);
            });

            // Only the newest file is probed.
            //
            // Each probe can cost up to ProbeTimeoutMs, and this whole method runs
            // on the UI thread before the menu is shown. Scanning five files was
            // measured at ~4s against a listener that accepts but never answers
            // (a wedged dsh web still holding the port), during which a right-click
            // appears to do nothing. The newest log is also the only one that can
            // belong to the running instance: an older file's token died with its
            // process, and layer 3 would reject it anyway.
            foreach (FileInfo f in files)
            {
                string token = TryExtractToken(f.FullName, expectedPort);
                if (token != null && ProbeAccepts(expectedPort, token))
                {
                    return token;
                }
                break;
            }
            return null;
        }

        private static string TryExtractToken(string path, int expectedPort)
        {
            try
            {
                string text;
                using (FileStream s = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite))
                using (StreamReader r = new StreamReader(s))
                {
                    text = r.ReadToEnd();
                }

                MatchCollection ms = Regex.Matches(text, @"dsh web:\s+(?<url>https?://\S+)");
                for (int i = ms.Count - 1; i >= 0; i--)
                {
                    string url = ms[i].Groups["url"].Value.TrimEnd('.', ',', ')');
                    Match t = Regex.Match(url, @"[?&]token=(?<tok>[A-Za-z0-9_\-]+)");
                    if (!t.Success) continue;

                    // Only accept a line that advertises the port we care about.
                    Match pm = Regex.Match(url, @":(?<p>\d+)/");
                    if (pm.Success && expectedPort > 0)
                    {
                        int p = int.Parse(pm.Groups["p"].Value, CultureInfo.InvariantCulture);
                        if (p != expectedPort) continue;
                    }
                    return t.Groups["tok"].Value;
                }
            }
            catch
            {
            }
            return null;
        }
    }
}
