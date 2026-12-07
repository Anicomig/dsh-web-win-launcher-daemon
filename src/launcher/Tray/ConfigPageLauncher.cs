// Tray\ConfigPageLauncher.cs - opens the configuration window.
//
// The page is hosted by <root>\confighost\DshConfigHost.exe (WinForms + WebView2).
// The host discovers absolute paths from its own location, so the tray no longer
// has to maintain a paths.js side channel, and no browser or custom protocol is
// involved any more.
//
// `installRoot` is the REAL install root (the parent of launcher/ confighost/
// daemon/), not the daemon directory: the host component lives in a sibling folder.
// It used to be passed cfg.DaemonDirectory, which worked only because the old
// layout had both components in the same folder.
//
// R3: a missing config host degrades. The message says the component is not
// installed; it must NOT tell the user to run build.cmd — an end user who did not
// install that component has no repository to build.
//
// Contract unchanged: never throws; every failure comes back as a message the
// tray can show.

using System;
using System.Diagnostics;
using System.IO;

namespace DshLauncher.Tray
{
    internal static class ConfigPageLauncher
    {
        internal const string HostDirName = "confighost";
        internal const string HostExeName = "DshConfigHost.exe";

        /// <summary>Message returned when the config host component is not installed.</summary>
        internal const string NotInstalledMessage = "未安装配置窗口组件（confighost）";

        public static string OpenConfigPage(string installRoot, string trayExePath)
        {
            try
            {
                if (string.IsNullOrEmpty(installRoot) || !Directory.Exists(installRoot))
                {
                    return "找不到安装目录: " + installRoot;
                }

                string hostExe = Path.Combine(installRoot, HostDirName, HostExeName);
                if (!File.Exists(hostExe))
                {
                    // Degradation, not an error: the component is simply not installed.
                    return NotInstalledMessage;
                }

                ProcessStartInfo si = new ProcessStartInfo();
                si.FileName = hostExe;
                si.WorkingDirectory = Path.GetDirectoryName(hostExe);
                si.UseShellExecute = true;
                Process.Start(si);

                return "已打开配置窗口";
            }
            catch (Exception ex)
            {
                return "打开配置窗口失败: " + ex.Message;
            }
        }
    }
}
