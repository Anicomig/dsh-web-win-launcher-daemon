// src/shared/ExitSignalName.cs
// 「礼貌退出」命名事件的名字派生 —— C# 侧唯一实现。
//
// 与 scripts\_Common.ps1 的 Get-ExitEventName、以及守护进程里内联的
// Get-DaemonExitEventName 必须算出逐字节相同的名字，否则谁也叫不动谁。
// 三份一致性由 scripts\tests\ExitSignal.Tests.ps1 的跨语言 parity 与
// DaemonPaths.Tests.ps1 的静态断言共同钉住。
//
// 语法：C# 5（托盘由 csc.exe 编译，不能高于这个版本）。

using System;
using System.Security.Cryptography;
using System.Text;

namespace LauncherPaths
{
    internal static class ExitSignalName
    {
        /// <summary>
        /// Builds the event name for one component of one install root,
        /// e.g. Local\DshLauncher.Tray.Exit.4aa0add73baa11bc.
        /// </summary>
        /// <param name="installRoot">Install root; trailing separator and case are normalized away.</param>
        /// <param name="component">"Tray" or "Daemon".</param>
        internal static string For(string installRoot, string component)
        {
            // Same two normalizations as the PowerShell side: drop trailing
            // separators, lowercase. Windows path comparison is case-insensitive,
            // and the same tree can be referred to as F:\X and F:\X\.
            string normalized = (installRoot ?? string.Empty).TrimEnd('\\').ToLowerInvariant();

            string suffix;
            using (SHA256 sha = SHA256.Create())
            {
                byte[] digest = sha.ComputeHash(Encoding.UTF8.GetBytes(normalized));
                StringBuilder sb = new StringBuilder(16);
                for (int i = 0; i < 8; i++)
                {
                    sb.Append(digest[i].ToString("x2"));
                }
                suffix = sb.ToString();
            }

            return @"Local\DshLauncher." + component + ".Exit." + suffix;
        }
    }
}
