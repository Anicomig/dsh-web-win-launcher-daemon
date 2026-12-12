// Tray\NotifyIconHost.cs - owns the NotifyIcon instance and exposes events
// the context menu wires to. Holds the menu builder and the embedded icon.

using System;
using System.Drawing;
using System.IO;
using System.Reflection;
using System.Windows.Forms;
using Microsoft.Win32;

namespace DshLauncher.Tray
{
    internal sealed class NotifyIconHost : IDisposable
    {
        private NotifyIcon _notifyIcon;
        private ContextMenuBuilder _menu;
        private bool _initialized;

        // 左键点击的去抖判定。双击间隔由系统决定（默认 500ms）：两次点击间隔
        // 小于它就算一次双击，只打开一次网页。
        private readonly TrayClickArbiter _arbiter =
            new TrayClickArbiter(SystemInformation.DoubleClickTime);

        public event EventHandler RequestExit;

        /// <summary>
        /// The underlying NotifyIcon, exposed only so startup diagnostics in
        /// Program.cs can report its internal window handle and Visible state.
        /// </summary>
        internal NotifyIcon NotifyIconInternal
        {
            get { return _notifyIcon; }
        }

        public void Initialize()
        {
            if (_initialized) return;
            _initialized = true;

            _notifyIcon = new NotifyIcon
            {
                Icon       = LoadIcon(),
                Text       = "DSH Launcher Daemon",
                Visible    = true,
            };

            _menu = new ContextMenuBuilder();
            _menu.WireTo(_notifyIcon);
            _menu.RequestExit += new EventHandler(OnMenuRequestExit);

            // The menu is shown by hand rather than through NotifyIcon.ContextMenuStrip,
            // so it can be anchored by its top-right corner. See ShowAtCursor.
            _notifyIcon.MouseUp += new MouseEventHandler(OnTrayMouseUp);
        }

        private void OnMenuRequestExit(object sender, EventArgs e)
        {
            var handler = RequestExit;
            if (handler != null) handler(this, EventArgs.Empty);
        }

        private void OnTrayMouseUp(object sender, MouseEventArgs e)
        {
            if (e.Button == MouseButtons.Left)
            {
                // 左键：立即打开网页（与右键菜单第一项同一实现）。
                // 双击的第二次点击会被 TrayClickArbiter 去抖掉，不会开第二次。
                ApplyClickAction(_arbiter.OnLeftMouseUp());
                return;
            }

            if (e.Button != MouseButtons.Right)
            {
                return;
            }

            if (_menu != null)
            {
                _menu.ShowAtCursor();
            }
        }

        private void ApplyClickAction(TrayClickAction action)
        {
            if (action == TrayClickAction.OpenWeb)
            {
                if (_menu != null) _menu.OpenWebFromTray();
            }
        }

        private static Icon LoadIcon()
        {
            // A black glyph is invisible on a dark taskbar and a white glyph is
            // invisible on a light one. Pick the variant matching the system theme.
            // (Acceptance testing initially shipped only the black glyph and the
            // icon was effectively invisible on this machine's dark taskbar.)
            if (IsLightTaskbar())
            {
                return Properties.Resources.DshLauncherIconLight;
            }
            return Properties.Resources.DshLauncherIcon;
        }

        /// <summary>
        /// Reads the taskbar theme from the per-user personalization settings.
        /// SystemUsesLightTheme = 1 means a light taskbar (needs the black glyph).
        /// </summary>
        private static bool IsLightTaskbar()
        {
            const string personalizeKey =
                @"SOFTWARE\Microsoft\Windows\CurrentVersion\Themes\Personalize";

            try
            {
                using (RegistryKey key = Registry.CurrentUser.OpenSubKey(personalizeKey))
                {
                    if (key != null)
                    {
                        object value = key.GetValue("SystemUsesLightTheme");
                        if (value != null)
                        {
                            return Convert.ToInt32(value) == 1;
                        }
                    }
                }
            }
            catch
            {
                // Unreadable or malformed value: fall through to the default.
            }

            // Windows 11 ships with a dark taskbar; assume dark when unknown.
            return false;
        }

        public void Dispose()
        {
            if (_notifyIcon != null)
            {
                _notifyIcon.Visible = false;
                _notifyIcon.Dispose();
                _notifyIcon = null;
            }
            if (_menu != null)
            {
                _menu.Dispose();
                _menu = null;
            }
        }
    }
}
