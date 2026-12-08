// Tray\ExitSignal.cs - 接收「礼貌退出」信号。
//
// 为什么需要它：托盘是 WinExe，没有控制台、没有命令行开关、也没有任何
// 消息循环之外的输入通道。外部（卸载脚本、另一个菜单项）无法让它「自己退出」，
// 只能 Kill —— 那样它来不及写完日志，调用方也无法区分「正常退出」和「被杀」。
//
// 实现要点（都实测过）：
//   * 命名 EventWaitHandle 跨进程可用，PS 5.1 与 .NET Framework 4.0 都支持。
//   * ThreadPool.RegisterWaitForSingleObject 的回调跑在线程池线程上，
//     绝不能在那里直接 Application.ExitThread()。必须 BeginInvoke 回 UI 线程。
//   * 用来 marshaling 的 Control 不需要 Show()：强制读一次 Handle 就够了，
//     托盘因此仍然不需要任何可见窗口。
//   * 事件建不出来时不致命：一个不能被告知退出的托盘，仍然是一个能用的托盘。
//
// 语法：C# 5（托盘由 csc.exe 编译）。

using System;
using System.Threading;
using System.Windows.Forms;

namespace DshLauncher.Tray
{
    internal sealed class ExitSignal : IDisposable
    {
        private readonly string _eventName;
        private readonly Control _marshalTarget;
        private readonly EventHandler _onExitRequested;

        private EventWaitHandle _handle;
        private RegisteredWaitHandle _registration;

        internal ExitSignal(string eventName, Control marshalTarget, EventHandler onExitRequested)
        {
            if (string.IsNullOrEmpty(eventName)) { throw new ArgumentNullException("eventName"); }
            if (marshalTarget == null) { throw new ArgumentNullException("marshalTarget"); }
            if (onExitRequested == null) { throw new ArgumentNullException("onExitRequested"); }

            _eventName = eventName;
            _marshalTarget = marshalTarget;
            _onExitRequested = onExitRequested;
        }

        /// <summary>
        /// Creates the named event and starts waiting. Returns false (and stays
        /// inert) when the event cannot be created.
        /// </summary>
        internal bool Start()
        {
            try
            {
                _handle = new EventWaitHandle(false, EventResetMode.AutoReset, _eventName);
            }
            catch
            {
                _handle = null;
                return false;
            }

            try
            {
                _registration = ThreadPool.RegisterWaitForSingleObject(
                    _handle, new WaitOrTimerCallback(OnSignalled), null,
                    Timeout.Infinite, false);
                return true;
            }
            catch
            {
                Dispose();
                return false;
            }
        }

        private void OnSignalled(object state, bool timedOut)
        {
            if (timedOut) { return; }

            // Pool thread: hop back to the UI thread before touching WinForms.
            try
            {
                _marshalTarget.BeginInvoke((MethodInvoker)delegate
                {
                    EventHandler handler = _onExitRequested;
                    if (handler != null) { handler(this, EventArgs.Empty); }
                });
            }
            catch
            {
                // The window is gone or shutting down: nothing left to ask.
            }
        }

        public void Dispose()
        {
            if (_registration != null)
            {
                try { _registration.Unregister(null); } catch { }
                _registration = null;
            }
            if (_handle != null)
            {
                try { _handle.Close(); } catch { }
                _handle = null;
            }
        }
    }
}
