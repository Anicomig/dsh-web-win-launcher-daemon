// ========== pathprobe ==========
//
// Command-line face of LauncherPaths.PathResolver, used by the cross-language parity
// test (scripts/tests/PathParity.Tests.ps1, Task 7):
//
//     pathprobe <exeDir> [dataDirOverride]
//
// It writes ONE line of JSON to stdout with the 14 fields of interfaces.md §1.2, in
// that exact order, then exits 0. The daemon answers the same question with
// `DshLauncherDaemon.exe -PrintPaths -OutFile <json>`; the two must agree field by
// field, which is why the JSON is hand-written here instead of being produced by a
// serializer: key order and escaping stay under our control and do not depend on a
// framework version.
//
// Exit codes: 0 = resolved, 1 = the path rules rejected the input (a drive root or a
// UNC share root has no install root to derive), 2 = bad usage.
using System;
using System.Globalization;
using System.Text;
using LauncherPaths;

namespace PathProbe
{
    internal static class Program
    {
        private static int Main(string[] args)
        {
            if (args == null || args.Length < 1 || args.Length > 2)
            {
                Console.Error.WriteLine("usage: pathprobe <exeDir> [dataDirOverride]");
                return 2;
            }

            // Mirror the daemon exactly:
            //   * a NON-EMPTY second argument is priority 1 and is used verbatim, through the
            //     PURE overload — the environment variable must not be consulted at all;
            //   * otherwise (no second argument, or an explicitly empty one) the probe has to
            //     behave like the running daemon and honour DSH_LAUNCHER_DATA (priority 2).
            // Using the pure overload unconditionally would silently ignore the env var and
            // break F6 parity. T5's Resolve-DaemonPaths treats "" exactly like "not given"
            // (`if (-not $override) { $override = $env:DSH_LAUNCHER_DATA }`), so we do too.
            string dataDirOverride = args.Length >= 2 ? args[1] : null;

            ResolvedPaths paths;
            try
            {
                if (string.IsNullOrEmpty(dataDirOverride))
                {
                    paths = PathResolver.Resolve(args[0]);
                }
                else
                {
                    paths = PathResolver.Resolve(args[0], dataDirOverride);
                }
            }
            catch (Exception ex)
            {
                Console.Error.WriteLine("pathprobe: " + ex.Message);
                return 1;
            }

            string json = ToJson(paths);

            // UTF-8, no BOM, LF-terminated: byte-stable across runs and hosts.
            try
            {
                Console.OutputEncoding = new UTF8Encoding(false);
            }
            catch (Exception)
            {
                // Redirected/closed stdout can refuse an encoding change; the default is
                // already UTF-8 on .NET 8, so ignore it.
            }
            Console.Out.Write(json + "\n");
            Console.Out.Flush();
            return 0;
        }

        /// <summary>
        /// Serializes the 14 fields in interfaces.md §1.2 order. Written by hand so the
        /// key order is a literal part of this file rather than a serializer detail.
        /// </summary>
        private static string ToJson(ResolvedPaths p)
        {
            StringBuilder sb = new StringBuilder(1024);
            sb.Append('{');
            AppendPair(sb, "InstallRoot", p.InstallRoot, true);
            AppendPair(sb, "DataDir", p.DataDir, false);
            AppendPair(sb, "LogDir", p.LogDir, false);
            AppendPair(sb, "LauncherDir", p.LauncherDir, false);
            AppendPair(sb, "DaemonDir", p.DaemonDir, false);
            AppendPair(sb, "ConfigHostDir", p.ConfigHostDir, false);
            AppendPair(sb, "DaemonExe", p.DaemonExe, false);
            AppendPair(sb, "TrayExe", p.TrayExe, false);
            AppendPair(sb, "ConfigHostExe", p.ConfigHostExe, false);
            AppendPair(sb, "DaemonConfig", p.DaemonConfig, false);
            AppendPair(sb, "TrayJson", p.TrayJson, false);
            AppendPair(sb, "DefaultsJson", p.DefaultsJson, false);
            AppendPair(sb, "InstallJson", p.InstallJson, false);
            AppendPair(sb, "BackupDir", p.BackupDir, false);
            sb.Append('}');
            return sb.ToString();
        }

        private static void AppendPair(StringBuilder sb, string name, string value, bool first)
        {
            if (!first) sb.Append(',');
            AppendString(sb, name);
            sb.Append(':');
            AppendString(sb, value);
        }

        /// <summary>Minimal JSON string escaping (quotes, backslashes, control chars).</summary>
        private static void AppendString(StringBuilder sb, string value)
        {
            if (value == null)
            {
                sb.Append("null");
                return;
            }
            sb.Append('"');
            for (int i = 0; i < value.Length; i++)
            {
                char c = value[i];
                switch (c)
                {
                    case '"': sb.Append("\\\""); break;
                    case '\\': sb.Append("\\\\"); break;
                    case '\b': sb.Append("\\b"); break;
                    case '\f': sb.Append("\\f"); break;
                    case '\n': sb.Append("\\n"); break;
                    case '\r': sb.Append("\\r"); break;
                    case '\t': sb.Append("\\t"); break;
                    default:
                        if (c < ' ')
                        {
                            sb.Append("\\u");
                            sb.Append(((int)c).ToString("x4", CultureInfo.InvariantCulture));
                        }
                        else
                        {
                            sb.Append(c);
                        }
                        break;
                }
            }
            sb.Append('"');
        }
    }
}
