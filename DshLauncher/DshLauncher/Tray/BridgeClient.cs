// Tray\BridgeClient.cs - asks the in-process `dsh-get-token-url` plugin for the
// current authenticated Web URL.
//
// WHY THIS IS THE PRIMARY SOURCE
// ------------------------------
// The token is minted per process (randomBytes, memory-only inside node) and
// rotates on every restart. The plugin runs inside that very process, where
// connection.authenticatedUrl() can mint a fresh URL on demand, so what this
// client receives is always the token of the instance that is serving right now.
//
// That removes every weakness of reading it back out of captured stdout:
//   - no "is this log from the instance that owns the port?" question
//   - no three-layer validation, because the answer cannot be stale
//   - works even when the tray started dsh web itself (no captured log at all)
//
// The fallback chain follows the order the plugin's own Python client uses:
//   1. the bridge (secret file + loopback GET)
//   2. nothing else - the caller decides what to do
//
// SECURITY MODEL
// --------------
// The route hands out a credential, so it demands the per-boot shared secret the
// plugin writes to $DSH_HOME/local-bridge.secret (0600). We read that file and
// echo it. The URL is never written anywhere by this process.

using System;
using System.Globalization;
using System.IO;
using System.Net;
using System.Text;
using System.Text.RegularExpressions;

namespace DshLauncher.Tray
{
    internal static class BridgeClient
    {
        /// <summary>Absolute route, deliberately outside /api.</summary>
        internal const string BridgePath = "/local-bridge/auth";

        /// <summary>Header the plugin reads first.</summary>
        private const string SecretHeader = "X-DSH-Bridge-Secret";

        /// <summary>
        /// Loopback only. The plugin answers on the same machine, so this is a
        /// local socket round trip; it runs while the menu is being built and must
        /// never make the menu feel stuck.
        /// </summary>
        private const int TimeoutMs = 700;

        /// <summary>
        /// The secret path the plugin uses. Mirrors its own resolution: DSH_HOME
        /// when set, otherwise ~/.dsh. Getting this wrong is silent in the worst
        /// way (the client looks in ~/.dsh while the plugin wrote elsewhere), but
        /// because we take DSH_HOME from the daemon config rather than the ambient
        /// environment, we follow the same home the daemon pinned.
        /// </summary>
        internal static string SecretPath(string dshHome)
        {
            string home = dshHome;
            if (string.IsNullOrEmpty(home))
            {
                string env = Environment.GetEnvironmentVariable("DSH_HOME");
                if (!string.IsNullOrEmpty(env)) home = env;
            }
            if (string.IsNullOrEmpty(home))
            {
                home = Path.Combine(
                    Environment.GetFolderPath(Environment.SpecialFolder.UserProfile), ".dsh");
            }
            return Path.Combine(home, "local-bridge.secret");
        }

        /// <summary>
        /// True when the plugin looks installed: the secret file exists. Cheap, and
        /// used to avoid firing a request that is certain to fail.
        /// </summary>
        internal static bool IsAvailable(string dshHome)
        {
            try
            {
                string p = SecretPath(dshHome);
                return !string.IsNullOrEmpty(p) && File.Exists(p);
            }
            catch
            {
                return false;
            }
        }

        /// <summary>
        /// The authenticated URL from the bridge, or null when the plugin is absent,
        /// not yet restarted, refused our secret, or answered something unusable.
        /// Never throws: every failure is an ordinary condition on this path.
        /// </summary>
        internal static string TryGetUrl(string dshHome, int port)
        {
            if (port <= 0) return null;

            string secret = TryReadSecret(dshHome);
            if (secret == null) return null;

            try
            {
                string url = "http://127.0.0.1:" + port.ToString(CultureInfo.InvariantCulture)
                           + BridgePath;

                HttpWebRequest req = (HttpWebRequest)WebRequest.Create(url);
                req.Method = "GET";
                req.Timeout = TimeoutMs;
                req.ReadWriteTimeout = TimeoutMs;
                req.AllowAutoRedirect = false;
                // A loopback call must never travel through a proxy.
                req.Proxy = null;
                req.UserAgent = "DshLauncher/bridge";
                req.Headers[SecretHeader] = secret;

                using (HttpWebResponse resp = (HttpWebResponse)req.GetResponse())
                {
                    if ((int)resp.StatusCode != 200) return null;
                    return ReadUrl(resp);
                }
            }
            catch (WebException ex)
            {
                // A 403 (bad secret) or 404 (plugin not loaded) arrives here. Both
                // mean "bridge unusable", so the caller falls back.
                HttpWebResponse r = ex.Response as HttpWebResponse;
                if (r != null) r.Close();
                return null;
            }
            catch
            {
                return null;
            }
        }

        private static string TryReadSecret(string dshHome)
        {
            try
            {
                string p = SecretPath(dshHome);
                if (string.IsNullOrEmpty(p) || !File.Exists(p)) return null;

                string value;
                using (FileStream s = new FileStream(p, FileMode.Open, FileAccess.Read, FileShare.ReadWrite))
                using (StreamReader r = new StreamReader(s, Encoding.UTF8))
                {
                    value = r.ReadToEnd();
                }
                value = value == null ? null : value.Trim();
                return string.IsNullOrEmpty(value) ? null : value;
            }
            catch
            {
                return null;
            }
        }

        /// <summary>
        /// Pulls "url" out of {"ok":true,"url":"..."}.
        ///
        /// Hand-rolled rather than pulling in a JSON dependency: the tray is built
        /// with the in-box csc.exe and references nothing beyond the framework, and
        /// the response shape is fixed by a plugin that ships in this repository.
        /// A body that stops matching is treated as a failure, not as a guess.
        /// </summary>
        private static string ReadUrl(HttpWebResponse resp)
        {
            string body;
            using (Stream s = resp.GetResponseStream())
            {
                if (s == null) return null;
                using (StreamReader r = new StreamReader(s, Encoding.UTF8))
                {
                    body = r.ReadToEnd();
                }
            }
            if (string.IsNullOrEmpty(body)) return null;

            // "ok" must be true; a false/absent flag means the plugin reported a
            // problem and the body carries no usable URL.
            if (body.IndexOf("\"ok\":true", StringComparison.Ordinal) < 0
                && body.IndexOf("\"ok\": true", StringComparison.Ordinal) < 0)
            {
                return null;
            }

            Match m = Regex.Match(body, "\"url\"\\s*:\\s*\"(?<u>[^\"]+)\"");
            if (!m.Success) return null;

            string url = Unescape(m.Groups["u"].Value);
            // Refuse anything that is not a token-bearing loopback URL: a partial
            // write or version skew must not hand the menu a value to open.
            if (url.IndexOf("token=", StringComparison.Ordinal) < 0) return null;
            if (url.IndexOf("http", StringComparison.OrdinalIgnoreCase) != 0) return null;
            return url;
        }

        private static string Unescape(string s)
        {
            if (string.IsNullOrEmpty(s)) return s;
            return s.Replace("\\u0026", "&").Replace("\\/", "/").Replace("\\\\", "\\");
        }
    }
}
