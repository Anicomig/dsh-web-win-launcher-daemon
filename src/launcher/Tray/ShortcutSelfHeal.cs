// Tray\ShortcutSelfHeal.cs - rebuilds the four launcher shortcuts at tray startup.
//
// Windows shortcut (.lnk) files store ABSOLUTE target paths; the format has no
// relative form. So moving or renaming the install folder always breaks them, and
// the user must not be asked to run any repair script: the tray fixes them itself
// on the next start (Review Focus #1 in the layout-restructure plan).
//
// Language level: C# 5 / .NET Framework 4.0. No LINQ (the tray's csc invocation
// does not reference System.Core), no null-conditional operators, no string
// interpolation, no expression-bodied members, no nameof.
//
// COM is used through late binding on purpose: taking a reference to
// IWshRuntimeLibrary / COM interop assemblies would add a build-time dependency
// and an embedded interop type for two properties and one method.
//
// Every failure is swallowed: a shortcut that cannot be repaired must never stop
// the tray from starting.

using System;
using System.Collections.Generic;
using System.IO;
using System.Reflection;

namespace DshLauncher.Tray
{
    /// <summary>
    /// Rebuilds the shortcuts that point at the launcher / daemon when the install
    /// folder was moved. Returns the file names it actually rewrote.
    /// </summary>
    internal static class ShortcutSelfHeal
    {
        /// <summary>File name of the tray shortcut in the install root.</summary>
        internal const string TrayShortcutName = "DshLauncher.lnk";

        /// <summary>File name of the daemon shortcut in the install root.</summary>
        internal const string DaemonShortcutName = "DshLauncherDaemon.lnk";

        /// <summary>File name of the tray autostart shortcut (launcher folder).</summary>
        internal const string AutostartTrayShortcutName = "LaunchDshLauncher.lnk";

        /// <summary>File name of the daemon autostart shortcut (launcher folder).</summary>
        internal const string AutostartDaemonShortcutName = "LaunchDshLauncherDaemon.lnk";

        /// <summary>File name of the VBS trampoline that starts the daemon.</summary>
        internal const string DaemonVbsName = "LaunchDshLauncherDaemon.vbs";

        /// <summary>
        /// Ensures all four shortcuts exist and point at the current install.
        /// </summary>
        /// <param name="paths">Every path is derived from this; do not split it up.</param>
        /// <returns>
        /// The .lnk file names that were created or repaired; empty when everything
        /// was already correct. Never null.
        /// </returns>
        internal static IList<string> EnsureAll(LauncherPaths.ResolvedPaths paths)
        {
            List<string> repaired = new List<string>();
            if (paths == null)
            {
                return repaired;
            }

            try
            {
                // Root shortcuts: "start the tray" / "start the daemon".
                Ensure(paths, repaired, Path.Combine(paths.InstallRoot, TrayShortcutName),
                       paths.TrayExe, paths.LauncherDir, paths.TrayExe, 1,
                       "DSH Launcher (start tray)");

                Ensure(paths, repaired, Path.Combine(paths.InstallRoot, DaemonShortcutName),
                       paths.DaemonExe, paths.DaemonDir, paths.DaemonExe, 1,
                       "DSH Web Launcher Daemon (start daemon)");

                // Autostart shortcuts: they live in launcher\ and go into the user's
                // Startup folder, so they must not open a console window (style 7).
                Ensure(paths, repaired, Path.Combine(paths.LauncherDir, AutostartTrayShortcutName),
                       paths.TrayExe, paths.LauncherDir, paths.TrayExe, 7,
                       "DSH Launcher tray (autostart, no install)");

                // The daemon autostart entry goes through the VBS trampoline: starting
                // the ps2exe daemon directly would show a console window.
                Ensure(paths, repaired,
                       Path.Combine(paths.LauncherDir, AutostartDaemonShortcutName),
                       Path.Combine(paths.LauncherDir, DaemonVbsName),
                       paths.InstallRoot, paths.DaemonExe, 7,
                       "DSH Web Launcher Daemon (autostart, no install)");
            }
            catch (Exception)
            {
                // Self-heal is best effort: never let it break tray startup.
            }

            return repaired;
        }

        /// <summary>
        /// Ensures one shortcut. Adds its file name to <paramref name="repaired"/>
        /// only when it was created or rewritten; skips silently when the target
        /// file does not exist (a shortcut to a missing file is worse than none).
        /// </summary>
        private static void Ensure(
            LauncherPaths.ResolvedPaths paths,
            List<string> repaired,
            string shortcutPath,
            string targetPath,
            string workingDirectory,
            string iconPath,
            int windowStyle,
            string description)
        {
            try
            {
                if (string.IsNullOrEmpty(shortcutPath) || string.IsNullOrEmpty(targetPath))
                {
                    return;
                }

                // Do not manufacture shortcuts that point at nothing: a component that
                // is not installed must degrade, not produce a broken menu entry (R3).
                if (!File.Exists(targetPath))
                {
                    return;
                }

                if (IsAlreadyCorrect(shortcutPath, targetPath, workingDirectory))
                {
                    return;
                }

                Write(shortcutPath, targetPath, workingDirectory, iconPath, windowStyle, description);
                repaired.Add(Path.GetFileName(shortcutPath));
            }
            catch (Exception)
            {
                // One broken shortcut must not stop the others.
            }
        }

        /// <summary>
        /// True when the existing shortcut already points at
        /// <paramref name="targetPath"/> from <paramref name="workingDirectory"/>.
        /// </summary>
        private static bool IsAlreadyCorrect(
            string shortcutPath, string targetPath, string workingDirectory)
        {
            if (!File.Exists(shortcutPath))
            {
                return false;
            }

            string existingTarget;
            if (!TryReadTarget(shortcutPath, out existingTarget))
            {
                return false;
            }

            if (!string.Equals(existingTarget, targetPath, StringComparison.OrdinalIgnoreCase))
            {
                return false;
            }

            // A shortcut that points at the right file but starts it in the wrong
            // directory is broken in a subtler way (the daemon resolves its config
            // relative to its own folder), so compare that too.
            string existingWorkDir;
            if (TryReadWorkingDirectory(shortcutPath, out existingWorkDir))
            {
                if (!string.IsNullOrEmpty(workingDirectory)
                    && !string.Equals(existingWorkDir, workingDirectory,
                        StringComparison.OrdinalIgnoreCase))
                {
                    return false;
                }
            }

            return true;
        }

        /// <summary>Reads the TargetPath of an existing .lnk; false on any failure.</summary>
        private static bool TryReadTarget(string shortcutPath, out string target)
        {
            target = null;
            try
            {
                object shortcut = CreateShortcut(shortcutPath);
                target = (string)shortcut.GetType().InvokeMember(
                    "TargetPath", BindingFlags.GetProperty, null, shortcut, null);
                return !string.IsNullOrEmpty(target);
            }
            catch (Exception)
            {
                return false;
            }
        }

        /// <summary>Reads the WorkingDirectory of an existing .lnk; false on failure.</summary>
        private static bool TryReadWorkingDirectory(string shortcutPath, out string workingDirectory)
        {
            workingDirectory = null;
            try
            {
                object shortcut = CreateShortcut(shortcutPath);
                workingDirectory = (string)shortcut.GetType().InvokeMember(
                    "WorkingDirectory", BindingFlags.GetProperty, null, shortcut, null);
                return !string.IsNullOrEmpty(workingDirectory);
            }
            catch (Exception)
            {
                return false;
            }
        }

        /// <summary>Creates or overwrites one .lnk.</summary>
        private static void Write(
            string shortcutPath,
            string targetPath,
            string workingDirectory,
            string iconPath,
            int windowStyle,
            string description)
        {
            object shortcut = CreateShortcut(shortcutPath);
            Type type = shortcut.GetType();

            type.InvokeMember("TargetPath", BindingFlags.SetProperty, null, shortcut,
                new object[] { targetPath });

            if (!string.IsNullOrEmpty(workingDirectory))
            {
                type.InvokeMember("WorkingDirectory", BindingFlags.SetProperty, null, shortcut,
                    new object[] { workingDirectory });
            }

            if (!string.IsNullOrEmpty(iconPath))
            {
                type.InvokeMember("IconLocation", BindingFlags.SetProperty, null, shortcut,
                    new object[] { iconPath + ",0" });
            }

            type.InvokeMember("WindowStyle", BindingFlags.SetProperty, null, shortcut,
                new object[] { windowStyle });

            if (!string.IsNullOrEmpty(description))
            {
                type.InvokeMember("Description", BindingFlags.SetProperty, null, shortcut,
                    new object[] { description });
            }

            type.InvokeMember("Save", BindingFlags.InvokeMethod, null, shortcut, null);
        }

        /// <summary>
        /// WScript.Shell.CreateShortcut(path) through late binding. Throws when COM
        /// is unavailable (no interactive desktop); callers swallow that.
        /// </summary>
        private static object CreateShortcut(string shortcutPath)
        {
            Type shellType = Type.GetTypeFromProgID("WScript.Shell");
            if (shellType == null)
            {
                throw new InvalidOperationException("WScript.Shell is not available");
            }

            object shell = Activator.CreateInstance(shellType);
            return shellType.InvokeMember("CreateShortcut", BindingFlags.InvokeMethod,
                null, shell, new object[] { shortcutPath });
        }
    }
}
