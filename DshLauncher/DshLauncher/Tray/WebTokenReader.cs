// Tray\WebTokenReader.cs - recovers the process-launch token for the running
// dsh web instance.
//
// WHY THIS EXISTS
// ---------------
// `dsh web` serves its UI only to a request carrying the process token; a bare
// "http://127.0.0.1:3080/" answers 401 (measured). The tray's "open web" menu
// entry opens the bare URL, which works only because the browser/PWA already
// holds a session cookie - on a fresh machine, or after clearing site data,
// that URL is useless.
//
// The token itself cannot be computed or read from disk:
//   - @deepseek-ai/dsh-client-connection generates it per process with
//     `${ encodeBase64Url(randomBytes(N)) }` and keeps it in memory only;
//   - it is never written to a config file and never exported to the
//     environment (DSH_WEB_URL carries the bare origin, without the token).
//
// The one place it does surface is the readiness line dsh prints on startup:
//
//     dsh web: http://127.0.0.1:<port>/?token=<token>
//
// The daemon redirects that stdout into log\web_<timestamp>.log, so the newest
// such file is the only reliable source. Because the token rotates on every
// dsh restart, this is re-read on every menu open rather than cached.
//
// CONSTRAINTS DISCOVERED BY MEASUREMENT
// -------------------------------------
//   - The log file is held open by the node process; plain File.ReadAllText
//     fails with "being used by another process". It must be opened with
//     FileShare.ReadWrite.
//   - Roughly 10% of startup logs contain no readiness line at all (observed
//     across ~200 historical logs), so a missing token is a normal outcome,
//     not an error.
//   - Only the newest few files are worth reading: an older token belongs to
//     a dead process and authenticates nothing.

using System;
using System.Collections.Generic;
using System.IO;
using System.Text.RegularExpressions;

namespace DshLauncher.Tray
{
    /// <summary>
    /// Reads the dsh web process-launch token out of the daemon's captured
    /// stdout log. Returns null whenever the token cannot be determined, which
    /// the caller must treat as "offer the plain URL only".
    /// </summary>
    internal static class WebTokenReader
    {
        // dsh prints exactly: "dsh web: http://host:port/?token=..."
        // Anchored on the "dsh web:" prefix so unrelated URLs in the log (the
        // wechat QR page, plugin endpoints, ...) are never mistaken for it.
        private static readonly Regex ReadyLine = new Regex(
            @"dsh web:\s+(?<url>https?://\S+)",
            RegexOptions.Compiled | RegexOptions.CultureInvariant);

        private static readonly Regex TokenParam = new Regex(
            @"[?&]token=(?<token>[A-Za-z0-9_\-]+)",
            RegexOptions.Compiled | RegexOptions.CultureInvariant);

        // How many of the newest logs to inspect. One is normally enough; a few
        // more covers the case where the latest file is the "no readiness line"
        // kind while an earlier instance is still the one serving the port.
        private const int MaxLogsToScan = 5;

        /// <summary>
        /// The token of the instance that most recently announced itself, or
        /// null when no log holds a readiness line.
        /// </summary>
        internal static string TryReadLatest(string logDirectory)
        {
            string url = TryReadLatestUrl(logDirectory);
            if (url == null)
            {
                return null;
            }

            Match m = TokenParam.Match(url);
            return m.Success ? m.Groups["token"].Value : null;
        }

        /// <summary>
        /// The full authenticated URL announced by the newest readable log, or
        /// null. Preserves whatever host/port dsh actually printed, so a
        /// non-default port is picked up automatically.
        /// </summary>
        internal static string TryReadLatestUrl(string logDirectory)
        {
            foreach (FileInfo file in NewestLogs(logDirectory))
            {
                string text = TryReadShared(file.FullName);
                if (text == null)
                {
                    continue;
                }

                // Match the LAST readiness line in the file: a daemon restart
                // appends to the same log on some paths, and the newest token
                // is the one that authenticates the running instance.
                MatchCollection matches = ReadyLine.Matches(text);
                for (int i = matches.Count - 1; i >= 0; i--)
                {
                    string url = matches[i].Groups["url"].Value.TrimEnd('.', ',', ')');
                    if (TokenParam.IsMatch(url))
                    {
                        return url;
                    }
                }
            }

            return null;
        }

        private static IEnumerable<FileInfo> NewestLogs(string logDirectory)
        {
            if (string.IsNullOrEmpty(logDirectory) || !Directory.Exists(logDirectory))
            {
                return new FileInfo[0];
            }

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
                return new FileInfo[0];
            }

            // Order by NAME, not by last-write time.
            //
            // The daemon names these files web_<yyyy-MM-dd-HH-mm_ss>.log, so the
            // name *is* the startup timestamp. LastWriteTime is not a safe stand-in:
            // it only moves when buffered output is flushed (usually at process
            // exit), so a log that just announced readiness can still carry an
            // older mtime than an unrelated file touched later. Measured on a real
            // log directory, mtime order and name order disagreed - the two files
            // from the same restart pair came out swapped.
            files.Sort(delegate(FileInfo a, FileInfo b)
            {
                return string.CompareOrdinal(b.Name, a.Name);
            });

            if (files.Count > MaxLogsToScan)
            {
                files.RemoveRange(MaxLogsToScan, files.Count - MaxLogsToScan);
            }

            return files;
        }

        /// <summary>
        /// Reads a file the node process is still holding open. Without the
        /// FileShare.ReadWrite flag this throws IOException on every call.
        /// </summary>
        private static string TryReadShared(string path)
        {
            try
            {
                using (FileStream stream = new FileStream(
                    path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite))
                using (StreamReader reader = new StreamReader(stream))
                {
                    return reader.ReadToEnd();
                }
            }
            catch
            {
                return null;
            }
        }
    }
}
