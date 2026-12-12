// Tray\ContextMenuBuilder.cs - builds the right-click menu, applies the dark
// theme, and wires the actions to DaemonController.
//
// The menu is state-driven: labels and enabled state are recomputed every time it
// opens, from the JSON config plus the live process state.
//
//   Daemon item  - one entry that toggles. Label is the ACTION to perform:
//                  "启动后台 Daemon" when stopped, "关闭后台 Daemon" when running.
//   config item  - opens the configuration window (<root>\confighost\DshConfigHost.exe).
//                  Hidden entirely when that component is not installed (R3).
//   dsh web item - ONE entry with three labels, each naming the action:
//                    daemon running    -> "重启 dsh web"  (kill node once; the daemon
//                                          then starts a fresh one)
//                    web up, no daemon -> "关闭 dsh web"  (kill node once; with no
//                                          daemon nothing starts it again)
//                    neither running   -> "启动 dsh web"  (the tray launches node
//                                          itself, see DshWebLauncher.cs)
//
// Result reporting: successes go to a balloon tip (unobtrusive), failures go to a
// MessageBox (they need acknowledging).

using System;
using System.ComponentModel;
using System.Drawing;
using System.Runtime.InteropServices;
using System.Windows.Forms;

namespace DshLauncher.Tray
{
    internal sealed class ContextMenuBuilder : IDisposable
    {
        private NotifyIcon _icon;
        private ContextMenuStrip _menu;
        private DaemonController _daemon;

        private ToolStripMenuItem _configWarning;
        private ToolStripSeparator _configSeparator;
        private ToolStripMenuItem _openWeb;
        private ToolStripMenuItem _openInBrowser;
        private ToolStripMenuItem _copyTokenUrl;
        private ToolStripMenuItem _copyPlainUrl;
        private ToolStripMenuItem _daemonToggle;
        private ToolStripMenuItem _dshWebAction;
        private ToolStripMenuItem _openLog;
        private ToolStripMenuItem _configItem;
        private ToolStripMenuItem _exitBoth;
        private ToolStripMenuItem _exitAll;
        private ToolStripMenuItem _exitLauncher;
        private ToolStripMenuItem _stopAllKeepTray;

        public event EventHandler RequestExit;

        public void WireTo(NotifyIcon icon)
        {
            _icon = icon;

            // Load() never throws. Refresh the port from the daemon's Config.ps1 once
            // at startup so the JSON always carries the port the daemon will use.
            TrayConfig startupConfig = TrayConfig.Load();
            startupConfig.RefreshPortFromDaemonConfig();

            // Passing the static loader as a delegate makes DaemonController re-read
            // the JSON file for every single operation.
            _daemon = new DaemonController(TrayConfig.Load);

            _menu = BuildMenu();

            // Deliberately NOT subscribing Opening. ShowAtCursor already refreshes the
            // menu state before measuring; refreshing again while the drop-down is
            // being shown would change properties (Padding, item visibility) mid-show,
            // which can make ToolStripDropDown recompute its position and undo the
            // anchoring. Keeping the refresh strictly before Show avoids that.
            //
            // Deliberately NOT assigning icon.ContextMenuStrip either: that path goes
            // through TrackPopupMenu, which always anchors the menu's TOP-LEFT corner
            // at the cursor and offers no way to change it. The tray calls
            // ShowAtCursor() from its MouseUp handler instead.
        }

        /// <summary>
        /// Shows the menu anchored by its TOP-RIGHT corner at the cursor, so it opens
        /// up and to the left of the pointer.
        ///
        /// The menu size is measured after refreshing the item labels and visibility,
        /// because those change the width. The position is then clamped to the working
        /// area of the screen under the cursor: if the menu would leave the screen on
        /// the left it flips to the cursor's right, and it is nudged up when it would
        /// overflow the bottom.
        /// </summary>
        public void ShowAtCursor()
        {
            if (_menu == null)
            {
                return;
            }

            // Refresh first: item text and visibility change the measured size.
            RefreshMenuState();

            Point cursor = Cursor.Position;
            Size size = _menu.GetPreferredSize(Size.Empty);
            if (size.Width <= 0 || size.Height <= 0)
            {
                size = _menu.Size;
            }

            Rectangle work = Screen.FromPoint(cursor).WorkingArea;

            // Place the menu UP AND TO THE RIGHT of the pointer: the menu's
            // BOTTOM-LEFT corner sits at the cursor.
            //
            // The tray icon lives in the bottom-right corner of the screen, so the
            // vertical part is effectively "open upwards" (there is never room below)
            // and the horizontal part is "open to the right". The flips below only
            // kick in near the opposite edges.
            int x = cursor.X;                // menu's left edge at the cursor
            int y = cursor.Y - size.Height;  // menu's bottom edge at the cursor

            if (x + size.Width > work.Right) // no room on the right: flip to the left
            {
                x = cursor.X - size.Width;
            }
            if (x < work.Left)               // still overflowing: clamp to the edge
            {
                x = work.Left;
            }
            if (x + size.Width > work.Right)
            {
                x = work.Right - size.Width;
            }

            if (y < work.Top)                // no room above: open downwards
            {
                y = cursor.Y;
            }
            if (y + size.Height > work.Bottom)
            {
                y = work.Bottom - size.Height;
            }
            if (y < work.Top)
            {
                y = work.Top;
            }

            // Give the menu the anchor as its Win32 owner BEFORE it is ever shown, and
            // then show it with ABSOLUTE coordinates.
            //
            // Both halves were established by measurement:
            //
            //   * ToolStripDropDown.Show(Control, Point) does NOT reliably apply an
            //     owner - in the real tray process the menu window came back with
            //     "owner = NONE", and an unowned, visible, top-level window without
            //     WS_EX_TOOLWINDOW is exactly what the shell awards a taskbar button
            //     to. Setting GWLP_HWNDPARENT explicitly (touching Handle creates the
            //     window while it is still hidden) stops the button being created, and
            //     the owner survives the subsequent Show.
            //
            //   * Positioning relative to the anchor was racy: setting
            //     anchor.Location and immediately calling Show(anchor, offset) could
            //     use the anchor's previous position, which measured as a 48x36 px
            //     drift. Show(x, y) takes absolute screen coordinates and lands
            //     exactly, so the anchor never has to move at all.
            IntPtr menuHandle = _menu.Handle;

            // The anchor may have been killed from outside (it used to be reachable
            // from Alt+Tab). EnsureAnchorWindow rebuilds it when that happened and
            // returns Zero only if it truly cannot be built - it has already logged
            // the reason in that case.
            IntPtr anchorHandle = EnsureAnchorWindow();
            if (anchorHandle == IntPtr.Zero)
            {
                // Without an owner the menu would be an unowned top-level window:
                // it would get a taskbar button and would not dismiss on click
                // elsewhere. Showing it anyway is worse than not showing it.
                return;
            }

            IntPtr ownerBefore = GetWindow(menuHandle, GwOwner);

            // WS_EX_TOOLWINDOW is what actually keeps the taskbar button away.
            //
            // ToolStripDropDown.Show() RESETS the Win32 owner to NULL, measured
            // directly: ownerAfterSet=0x9B0EB4 then ownerAfterShow=NONE. An unowned,
            // visible, top-level window without WS_EX_TOOLWINDOW is precisely what the
            // shell awards a taskbar button to, so setting the owner alone cannot work.
            // The extended style survives Show, so setting it first means the button is
            // never created at all.
            SetToolWindow(menuHandle, true);

            _menu.Show(x, y);

            // Show() cleared the owner: put it back so the menu still behaves as a
            // popup of the anchor (correct z-order, dismissed along with its owner).
            try
            {
                SetWindowOwner(menuHandle, anchorHandle);
            }
            catch
            {
            }

            IntPtr ownerAfterShow = GetWindow(menuHandle, GwOwner);
            _lastDiag = "anchor=0x" + anchorHandle.ToInt64().ToString("X")
                + " ownerBefore=" + Fmt(ownerBefore)
                + " ownerAfterShow=" + Fmt(ownerAfterShow)
                + " toolWindow=" + IsToolWindow(menuHandle)
                // The anchor's own flag matters just as much: without it the anchor
                // shows up in Alt+Tab and can be closed from there, which used to
                // break the menu for the rest of the process lifetime.
                + " anchorToolWindow=" + IsToolWindow(anchorHandle);

            // Must come AFTER Show: this is what gives the menu foreground activation,
            // without which clicking elsewhere does not dismiss it.
            try
            {
                SetForegroundWindow(_menu.Handle);
            }
            catch
            {
            }

            LogPlacement(cursor, size, x, y);
        }

        // ---- hidden owner window -----------------------------------------

        private Form _anchorWindow;

        [DllImport("user32.dll")]
        private static extern bool SetForegroundWindow(IntPtr hWnd);

        // GWLP_HWNDPARENT = -8. For a top-level window this sets the OWNER.
        [DllImport("user32.dll", EntryPoint = "SetWindowLongPtr")]
        private static extern IntPtr SetWindowLongPtr64(IntPtr hWnd, int nIndex, IntPtr value);

        [DllImport("user32.dll", EntryPoint = "SetWindowLong")]
        private static extern IntPtr SetWindowLong32(IntPtr hWnd, int nIndex, IntPtr value);

        private static void SetWindowOwner(IntPtr child, IntPtr owner)
        {
            if (IntPtr.Size == 8)
            {
                SetWindowLongPtr64(child, -8, owner);
            }
            else
            {
                SetWindowLong32(child, -8, owner);
            }
        }

        private const uint GwOwner = 4;
        private const int GwlExStyle = -20;
        private const int WsExToolWindow = 0x00000080;

        [DllImport("user32.dll")]
        private static extern IntPtr GetWindow(IntPtr hWnd, uint uCmd);

        [DllImport("user32.dll")]
        private static extern bool IsWindow(IntPtr hWnd);

        [DllImport("user32.dll", EntryPoint = "GetWindowLongPtr")]
        private static extern IntPtr GetWindowLongPtr64(IntPtr hWnd, int nIndex);

        [DllImport("user32.dll", EntryPoint = "GetWindowLong")]
        private static extern IntPtr GetWindowLong32(IntPtr hWnd, int nIndex);

        private static int ExStyle(IntPtr hWnd)
        {
            return (int)(IntPtr.Size == 8
                ? GetWindowLongPtr64(hWnd, GwlExStyle)
                : GetWindowLong32(hWnd, GwlExStyle));
        }

        private static void SetToolWindow(IntPtr hWnd, bool on)
        {
            int current = ExStyle(hWnd);
            int wanted = on ? (current | WsExToolWindow) : (current & ~WsExToolWindow);
            if (wanted == current)
            {
                return;
            }

            if (IntPtr.Size == 8)
            {
                SetWindowLongPtr64(hWnd, GwlExStyle, new IntPtr(wanted));
            }
            else
            {
                SetWindowLong32(hWnd, GwlExStyle, new IntPtr(wanted));
            }
        }

        private static bool IsToolWindow(IntPtr hWnd)
        {
            return (ExStyle(hWnd) & WsExToolWindow) != 0;
        }

        /// <summary>
        /// Keeps a hover submenu off the taskbar.
        ///
        /// The parent row's drop-down is its own top-level window, so the style
        /// applied to the main menu does not reach it. Without WS_EX_TOOLWINDOW an
        /// unowned, visible popup is exactly what the shell awards a taskbar button
        /// to - and because the submenu outlives the parent closing, that button
        /// stays behind as a stray taskbar entry until the submenu is dismissed.
        /// Measured: hovering either submenu of the tray menu added one.
        ///
        /// DropDownOpening is the hook because the drop-down is created lazily: the
        /// handle does not exist until the first time the submenu is opened, and
        /// the style has to be in place before Show() creates the shell's button.
        /// Touching .Handle here forces creation while it is still hidden, which is
        /// the same ordering the main menu relies on.
        /// </summary>
        private static void HardenSubmenu(ToolStripMenuItem parent)
        {
            if (parent == null) return;

            parent.DropDownOpening += delegate
            {
                try
                {
                    ToolStripDropDown drop = parent.DropDown;
                    if (drop != null)
                    {
                        SetToolWindow(drop.Handle, true);
                    }
                }
                catch
                {
                    // Never let a cosmetic fix break the menu.
                }
            };
        }

        private string _lastDiag = string.Empty;

        private static string Fmt(IntPtr h)
        {
            return h == IntPtr.Zero ? "NONE" : "0x" + h.ToInt64().ToString("X");
        }

        /// <summary>
        /// A 1x1 borderless window parked off-screen. It exists only so the menu has a
        /// real owner: an owned popup gets no taskbar button and behaves like a menu,
        /// whereas an unowned drop-down is a plain top-level window.
        ///
        /// Two things about it are load-bearing, and both were learned the hard way:
        ///
        /// 1. WS_EX_TOOLWINDOW must be set explicitly.
        ///    Form.ShowInTaskbar = false only clears WS_EX_APPWINDOW; on .NET
        ///    Framework 4.x it does NOT add WS_EX_TOOLWINDOW (measured: exstyle
        ///    stays 0x10000). A visible top-level window without WS_EX_TOOLWINDOW is
        ///    exactly what the shell awards an Alt+Tab entry to, so the anchor used
        ///    to show up in Alt+Tab as an unnamed blank card. The user could close
        ///    it there, which disposed the Form and left the tray permanently
        ///    broken. With WS_EX_TOOLWINDOW the anchor never enters Alt+Tab, so it
        ///    cannot be closed by accident.
        ///
        /// 2. Liveness must be re-checked, not just null-checked.
        ///    The field surviving a Close() is not proof the window is alive: a
        ///    closed Form is disposed, and reading .Handle on a disposed Form
        ///    throws. That exception used to escape ShowAtCursor and abort the
        ///    whole menu. So the anchor is validated here and rebuilt when dead.
        ///
        /// Returns the live anchor handle, or IntPtr.Zero if one cannot be made.
        /// </summary>
        private IntPtr EnsureAnchorWindow()
        {
            if (_anchorWindow != null && IsAnchorAlive())
            {
                return _anchorWindow.Handle;
            }

            // The old anchor is unusable: dispose it if it still is an object, and
            // drop the reference so the code below builds a fresh one.
            if (_anchorWindow != null)
            {
                try { _anchorWindow.Dispose(); } catch { }
                _anchorWindow = null;
            }

            try
            {
                _anchorWindow = new Form();
                _anchorWindow.FormBorderStyle = FormBorderStyle.None;
                _anchorWindow.ShowInTaskbar = false;
                _anchorWindow.StartPosition = FormStartPosition.Manual;
                _anchorWindow.MinimizeBox = false;
                _anchorWindow.MaximizeBox = false;
                _anchorWindow.ShowIcon = false;
                _anchorWindow.Size = new Size(1, 1);
                _anchorWindow.Location = new Point(-32000, -32000);
                _anchorWindow.Show();

                // Keep it out of Alt+Tab and off the taskbar. Must happen after the
                // handle exists; the live style survives Show().
                SetToolWindow(_anchorWindow.Handle, true);

                return _anchorWindow.Handle;
            }
            catch (Exception ex)
            {
                // Never let anchor trouble take the whole menu down with it.
                _anchorWindow = null;
                LogAnchorFailure(ex);
                return IntPtr.Zero;
            }
        }

        /// <summary>
        /// True when the anchor is a live, usable window. A disposed Form throws
        /// on .Handle, so every access here is guarded.
        /// </summary>
        private bool IsAnchorAlive()
        {
            try
            {
                if (_anchorWindow.IsDisposed)
                {
                    return false;
                }

                IntPtr h = _anchorWindow.Handle;
                return h != IntPtr.Zero && IsWindow(h);
            }
            catch
            {
                return false;
            }
        }

        // ---- placement diagnostics ---------------------------------------

        private const string PlacementLogName = "tray_menu.log";
        private const long PlacementLogMaxBytes = 128 * 1024;

        /// <summary>
        /// Records where the menu was asked to appear and where it actually appeared.
        /// Written next to the executable; truncated once it passes 128 KB.
        /// </summary>
        private void LogPlacement(Point cursor, Size size, int wantX, int wantY)
        {
            try
            {
                string dir = System.IO.Path.GetDirectoryName(
                    System.Reflection.Assembly.GetExecutingAssembly().Location);
                string path = System.IO.Path.Combine(dir ?? ".", PlacementLogName);

                System.IO.FileInfo info = new System.IO.FileInfo(path);
                if (info.Exists && info.Length > PlacementLogMaxBytes)
                {
                    System.IO.File.Delete(path);
                }

                int actualX = -1;
                int actualY = -1;
                try
                {
                    Rectangle bounds = _menu.Bounds;
                    actualX = bounds.X;
                    actualY = bounds.Y;
                }
                catch
                {
                }

                string line = DateTime.Now.ToString("yyyy-MM-dd HH:mm:ss")
                    + "  cursor=" + cursor.X + "," + cursor.Y
                    + "  measured=" + size.Width + "x" + size.Height
                    + "  requested=" + wantX + "," + wantY
                    + "  actual=" + actualX + "," + actualY
                    + "  right=" + (actualX + size.Width)
                    + "  bottom=" + (actualY + size.Height)
                    + "  " + _lastDiag
                    + Environment.NewLine;

                System.IO.File.AppendAllText(path, line);
            }
            catch
            {
                // Diagnostics must never break the menu.
            }
        }

        /// <summary>
        /// Records an anchor-window problem next to the placement log. The tray is a
        /// windowless app, so this file is the only place where "the menu silently
        /// did nothing" can be explained after the fact.
        /// </summary>
        private void LogAnchorFailure(Exception ex)
        {
            try
            {
                string dir = System.IO.Path.GetDirectoryName(
                    System.Reflection.Assembly.GetExecutingAssembly().Location);
                string path = System.IO.Path.Combine(dir ?? ".", PlacementLogName);

                string line = DateTime.Now.ToString("yyyy-MM-dd HH:mm:ss")
                    + "  ANCHOR-FAILURE  "
                    + (ex == null ? "(no handle)" : ex.GetType().Name + ": " + ex.Message)
                    + Environment.NewLine;

                System.IO.File.AppendAllText(path, line);
            }
            catch
            {
                // Diagnostics must never break the menu.
            }
        }

        private ContextMenuStrip BuildMenu()
        {
            ContextMenuStrip menu = new ContextMenuStrip();

            _configWarning = new ToolStripMenuItem("配置读取异常");
            _configWarning.Enabled = false;
            _configWarning.Visible = false;

            _configSeparator = new ToolStripSeparator();
            _configSeparator.Visible = false;

            _openWeb = new ToolStripMenuItem("打开网页 (3080)");

            // Hover submenu for the web entry. Contents depend on the open mode and
            // on whether a usable token exists; RefreshMenuState decides.
            //
            // A click on the parent still performs the normal "open the web UI"
            // action; the submenu only offers alternatives. WinForms fires BOTH the
            // parent's Click and opens the submenu on a real click, so the Click
            // handler closes the menu first - that keeps "click = open" true while
            // hover still reveals the extras.
            //
            //   打开网页      only in PWA mode: a way into the browser when the PWA
            //                 window is blank because the profile lost its cookie.
            //                 In browser mode the parent already does this.
            //   复制 localhost/token   the authenticated URL, only when usable
            //   localhost:<port>       the bare URL, always
            _openInBrowser = new ToolStripMenuItem("打开网页");
            _copyTokenUrl = new ToolStripMenuItem("复制 localhost/token");
            _copyPlainUrl = new ToolStripMenuItem("localhost:3080");
            _openWeb.DropDownItems.AddRange(new ToolStripItem[] {
                _openInBrowser, _copyTokenUrl, _copyPlainUrl
            });
            HardenSubmenu(_openWeb);

            _daemonToggle = new ToolStripMenuItem("启动后台 Daemon");
            _dshWebAction = new ToolStripMenuItem("关闭 dsh web");
            _openLog = new ToolStripMenuItem("打开 log");
            _configItem = new ToolStripMenuItem("配置");

            ToolStripSeparator sep = new ToolStripSeparator();

            // The three exit entries collapse into one row with a hover submenu.
            // A click on the row itself does the least destructive thing (exit
            // the tray only), so a stray click can never stop the daemon.
            //
            // The children escalate:
            //   stop daemon + dsh web, keep this tray   (so it can be restarted
            //                                            from the same menu)
            //   exit the tray, leave dsh web running
            //   stop everything and exit the tray
            _exitLauncher = new ToolStripMenuItem("退出 Launcher");
            _stopAllKeepTray = new ToolStripMenuItem("关闭 Daemon 及 dsh web");
            _exitBoth = new ToolStripMenuItem("退出 Daemon 及 Launcher");
            _exitAll = new ToolStripMenuItem("关闭 dsh web，Daemon 及 Launcher");
            _exitLauncher.DropDownItems.AddRange(new ToolStripItem[] {
                _stopAllKeepTray, _exitBoth, _exitAll
            });
            HardenSubmenu(_exitLauncher);

            _openWeb.Click += new EventHandler(OnOpenWeb);
            _openInBrowser.Click += new EventHandler(OnOpenInBrowser);
            _copyTokenUrl.Click += new EventHandler(OnCopyTokenUrl);
            _copyPlainUrl.Click += new EventHandler(OnCopyPlainUrl);
            _daemonToggle.Click += new EventHandler(OnDaemonToggle);
            _dshWebAction.Click += new EventHandler(OnDshWebAction);
            _openLog.Click += new EventHandler(OnOpenLog);
            _configItem.Click += new EventHandler(OnConfig);
            _exitBoth.Click += new EventHandler(OnExitBoth);
            _exitAll.Click += new EventHandler(OnExitAll);
            _exitLauncher.Click += new EventHandler(OnExitLauncher);
            _stopAllKeepTray.Click += new EventHandler(OnStopAllKeepTray);

            menu.Items.AddRange(new ToolStripItem[] {
                _configWarning, _configSeparator,
                _openWeb, _daemonToggle, _dshWebAction, _openLog, _configItem,
                sep, _exitLauncher
            });
            return menu;
        }


        /// <summary>
        /// Recomputes every dynamic part of the menu from the current state: the port
        /// label, the two state-dependent item labels, and the config warning row.
        /// Idempotent, so it is safe to call both before measuring (ShowAtCursor) and
        /// again from Opening.
        /// </summary>
        private void RefreshMenuState()
        {
            TrayConfig cfg = TrayConfig.Load();

            bool isEdgeApp = cfg.OpenMode == "app" && !string.IsNullOrEmpty(cfg.EdgeAppId);

            _openWeb.Text = isEdgeApp
                ? "打开网页应用 (" + cfg.WebPort + ")"
                : "打开网页 (" + cfg.WebPort + ")";

            // The bare address always works as a clipboard value, whatever the
            // open mode is: it is just the URL the browser would use.
            _copyPlainUrl.Text = "localhost:" + cfg.WebPort;

            // A token is only worth showing when it belongs to the process serving
            // the port right now. ResolveToken asks the in-process bridge plugin
            // first (which mints a fresh URL on demand, so it cannot be stale) and
            // only falls back to the captured log when the plugin is absent.
            string tokenUrl = _daemon.ResolveTokenUrl(cfg);
            bool hasToken = !string.IsNullOrEmpty(tokenUrl);

            // "打开网页" only earns its place in PWA mode, where the parent opens the
            // app window and the browser is the fallback route into the same data.
            // In browser mode the parent already does exactly this.
            //
            // Available (not Visible) is the switch used here: Visible on an item
            // inside a drop-down reports false until the drop-down itself is shown,
            // so it cannot be used to decide what to display.
            _openInBrowser.Available = isEdgeApp;
            _openInBrowser.Text = "打开网页";

            // Token-dependent entries are hidden, not disabled: an entry that
            // cannot work is noise, and "含 token" is meaningless without one.
            _copyTokenUrl.Available = hasToken;
            _copyTokenUrl.Enabled = hasToken;
            _copyTokenUrl.Text = "复制 localhost/token";

            bool daemonRunning = _daemon.IsDaemonRunning();

            // One entry, two labels. The label names the action, not the state.
            _daemonToggle.Text = daemonRunning ? "关闭后台 Daemon" : "启动后台 Daemon";

            // One entry, three labels; the label always names the action. The branches
            // are resolved in the same order the click handler dispatches, so the label
            // can never disagree with what the click will do.
            if (daemonRunning)
            {
                // The daemon keeps node alive, so killing it amounts to a restart.
                _dshWebAction.Text = "重启 dsh web";
            }
            else if (_daemon.IsDshWebRunning())
            {
                // Nothing would start node again, so killing it really closes it.
                _dshWebAction.Text = "关闭 dsh web";
            }
            else
            {
                // Nothing is running: this click starts dsh web.
                _dshWebAction.Text = "启动 dsh web";
            }

            bool hasWarning = !string.IsNullOrEmpty(cfg.LoadError);
            _configWarning.Visible = hasWarning;
            _configSeparator.Visible = hasWarning;
            if (hasWarning)
            {
                _configWarning.Text = "配置异常: " + Truncate(cfg.LoadError, 64);
            }

            // R3：配置窗口组件没装就**隐藏**「配置」项。
            // 判据只有一处（TrayConfig.CanOpenConfigHost = 组件入口文件存在），
            // 菜单不自己再算一遍 File.Exists —— 否则两处判据迟早会分叉。
            _configItem.Visible = cfg.CanOpenConfigHost;

            // Idempotent: safe to reapply on every open.
            DarkMenuRenderer.Apply(_menu);
        }

        // The parent entry now owns a hover submenu. A real click on it fires both
        // this handler AND opens the submenu, so the menu is closed here first:
        // that keeps "click = open the web UI" intact instead of leaving a
        // submenu hanging over the window the user just opened.
        private void OnOpenWeb(object sender, EventArgs e)
        {
            DoOpenWeb();
        }

        /// <summary>
        /// 「打开网页 / 打开网页应用」的**唯一实现**。
        ///
        /// 菜单第一项与托盘左键点击都走这里。两处各写一遍的话，「跟随实际设置」
        /// 迟早分叉：左键开浏览器、菜单开网页应用，用户点哪边看到的东西不一样。
        /// </summary>
        private void DoOpenWeb()
        {
            CloseMenu();
            Report(_daemon.OpenWeb());
        }

        /// <summary>
        /// 托盘左键点击的入口。效果与右键菜单第一项完全相同：
        /// 跟随 DshLauncher.json 的 openMode —— browser 走默认浏览器，
        /// app 走 Edge 网页应用。
        /// </summary>
        public void OpenWebFromTray()
        {
            DoOpenWeb();
        }

        // "打开网页": opens the browser explicitly, at the authenticated URL when one
        // is available. Shown only in PWA mode, where it is the way back in after
        // the PWA's session cookie has expired - a PWA window cannot be pointed at
        // a token URL, but a browser can, and that is what re-establishes the cookie.
        private void OnOpenInBrowser(object sender, EventArgs e)
        {
            CloseMenu();
            Report(_daemon.OpenWebInBrowser());
        }

        private void OnCopyTokenUrl(object sender, EventArgs e)
        {
            CloseMenu();

            TrayConfig cfg = TrayConfig.Load();
            string url = _daemon.ResolveTokenUrl(cfg);
            if (string.IsNullOrEmpty(url))
            {
                Report("未取到有效 token（DSH 未就绪，或桥接插件未安装且无可回退日志）");
                return;
            }

            CopyToClipboard(url, "已复制带 token 的地址");
        }

        private void OnCopyPlainUrl(object sender, EventArgs e)
        {
            CloseMenu();

            TrayConfig cfg = TrayConfig.Load();
            CopyToClipboard(cfg.WebUrl, "已复制 " + cfg.WebUrl);
        }

        private void CopyToClipboard(string text, string successMessage)
        {
            try
            {
                Clipboard.SetText(text);
                Report(successMessage);
            }
            catch (Exception ex)
            {
                Report("复制失败: " + ex.Message);
            }
        }

        /// <summary>
        /// Closes the drop-down from inside an item handler. Without this a click
        /// on a parent item that owns a submenu would both run the action and
        /// leave the submenu open.
        /// </summary>
        private void CloseMenu()
        {
            try
            {
                if (_menu != null)
                {
                    _menu.Close();
                }
            }
            catch
            {
            }
        }

        private void OnDaemonToggle(object sender, EventArgs e)
        {
            if (_daemon.IsDaemonRunning())
            {
                Report(_daemon.StopDaemon());
                return;
            }

            // Starting: take the port from the daemon's own config first.
            TrayConfig cfg = TrayConfig.Load();
            cfg.RefreshPortFromDaemonConfig();
            Report(_daemon.StartDaemon());
        }

        // Three states share this single entry. The branches mirror RefreshMenuState
        // exactly, so the label the user just read always describes this click.
        private void OnDshWebAction(object sender, EventArgs e)
        {
            if (_daemon.IsDaemonRunning())
            {
                // Restart: kill node once, then the daemon starts a fresh one.
                Report(_daemon.StopDshWeb());
                return;
            }

            if (_daemon.IsDshWebRunning())
            {
                // Close: kill node once; with no daemon nothing brings it back.
                Report(_daemon.StopDshWeb());
                return;
            }

            // Start: nothing was running, so launch dsh web directly.
            Report(_daemon.StartDshWeb());
        }

        // 配置窗口组件在 <root>\confighost\ 下，与托盘（<root>\launcher\）是兄弟目录，
        // 所以这里必须传**真正的安装根**（cfg.Paths.InstallRoot），不能传 DaemonDirectory ——
        // 旧布局两个组件同目录才碰巧能用。
        // 组件缺失时 OpenConfigPage 返回降级提示；菜单项本身在 RefreshMenuState 里
        // 已经按 cfg.CanOpenConfigHost 隐藏了，所以这条路径只在竞态（菜单打开后组件被删）下走到。
        private void OnConfig(object sender, EventArgs e)
        {
            TrayConfig cfg = TrayConfig.Load();

            string trayExe = string.Empty;
            try
            {
                System.Reflection.Assembly asm = System.Reflection.Assembly.GetEntryAssembly();
                if (asm != null && asm.Location != null)
                {
                    trayExe = asm.Location;
                }
            }
            catch (Exception)
            {
                // 拿不到自身路径不影响打开页面，paths.js 里该项留空即可
            }

            Report(ConfigPageLauncher.OpenConfigPage(cfg.Paths.InstallRoot, trayExe));
        }
        private void OnOpenLog(object sender, EventArgs e)
        {
            Report(_daemon.OpenLogFolder());
        }

        // "退出 Launcher" is now a parent row with a hover submenu, and its own
        // click is the least destructive action (exit the tray only). Both the
        // row click and the explicit child item route here.
        private void OnExitLauncher(object sender, EventArgs e)
        {
            CloseMenu();
            RaiseExit();
        }

        // Stops both the daemon and dsh web but KEEPS this tray running, so both
        // can be started again from the same menu without relaunching anything.
        // Order matters: stop the daemon first, otherwise it would see the
        // dsh web process disappear and restart it. (StopDaemon asks politely and
        // may take a few seconds, which makes that ordering matter more, not less.)
        private void OnStopAllKeepTray(object sender, EventArgs e)
        {
            CloseMenu();

            string daemonResult = _daemon.StopDaemon();
            string webResult = _daemon.StopDshWeb();

            string message;
            if (IsErrorResult(daemonResult) || IsErrorResult(webResult))
            {
                message = daemonResult + "；" + webResult;
            }
            else
            {
                message = "已关闭 Daemon 及 dsh web（托盘仍在运行）";
            }
            Report(message);
        }

        // Leaves dsh web running: only the daemon and this tray exit.
        private void OnExitBoth(object sender, EventArgs e)
        {
            CloseMenu();
            _daemon.StopDaemon();
            RaiseExit();
        }

        // Full stop: daemon first, THEN dsh web, then this tray.
        //
        // The order used to be the other way round (web, then daemon). That was
        // harmless while StopDaemon killed instantly, but StopDaemon now asks the
        // daemon to exit and may wait up to 5 seconds for it to comply. During
        // that window the daemon keeps polling the port (every 2 seconds by
        // default) and would relaunch the node process we just killed -- leaving
        // an orphan behind. Removing the daemon first closes that window.
        private void OnExitAll(object sender, EventArgs e)
        {
            CloseMenu();
            _daemon.StopDaemon();
            _daemon.StopDshWeb();
            RaiseExit();
        }

        private void RaiseExit()
        {
            EventHandler handler = RequestExit;
            if (handler != null) handler(this, EventArgs.Empty);
        }

        private void Report(string message)
        {
            if (string.IsNullOrEmpty(message)) return;

            if (IsErrorResult(message))
            {
                MessageBox.Show(message, "DSH Launcher", MessageBoxButtons.OK, MessageBoxIcon.Warning);
                return;
            }

            if (_icon != null)
            {
                _icon.BalloonTipTitle = "DSH Launcher";
                _icon.BalloonTipText = message;
                _icon.ShowBalloonTip(2500);
            }
        }

        // DaemonController reports failures with one of these markers; everything
        // else is a success or an informational message.
        private static bool IsErrorResult(string message)
        {
            return message.IndexOf("失败", StringComparison.Ordinal) >= 0
                || message.IndexOf("找不到", StringComparison.Ordinal) >= 0
                || message.IndexOf("不存在", StringComparison.Ordinal) >= 0
                // "未响应" / "仍在运行" come from StopDaemonGracefully when the
                // daemon ignored the exit request. Without these two, a failed
                // shutdown would be reported as "已关闭 Daemon 及 dsh web".
                || message.IndexOf("未响应", StringComparison.Ordinal) >= 0
                || message.IndexOf("仍在运行", StringComparison.Ordinal) >= 0;
        }

        private static string Truncate(string text, int max)
        {
            if (string.IsNullOrEmpty(text)) return string.Empty;
            if (text.Length <= max) return text;
            return text.Substring(0, max) + "...";
        }

        public void Dispose()
        {
            if (_menu != null)
            {
                _menu.Dispose();
                _menu = null;
            }

            if (_anchorWindow != null)
            {
                _anchorWindow.Dispose();
                _anchorWindow = null;
            }
        }
    }
}
