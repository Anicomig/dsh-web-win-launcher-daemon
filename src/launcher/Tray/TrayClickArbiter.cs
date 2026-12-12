// Tray\TrayClickArbiter.cs - 托盘左键点击的去抖判定。纯逻辑，不引用 WinForms
// （测试工程 src\launcher\tests 没有 WinForms 引用，只有纯逻辑文件才会被编进去）。
//
// 需求（用户选定）：**左键单击立即打开网页；双击只开一次，且双击不再弹菜单**
// （菜单只由右键唤出）。
//
// 做法：用「距上一次打开网页过了多久」识别双击的第二次点击——两次点击间隔
// 小于系统的双击间隔（DoubleClickTime，默认 500ms）就算一次双击，只开一次。
//
// 为什么不去听 DoubleClick 事件：那个事件的到达顺序在不同平台/版本上并不一致
// （可能在第二次 MouseUp 之前，也可能在之后），而且「一次双击到底报了几次
// MouseUp」也不该靠猜。按时间去抖对两种情况都成立：开一次网页，不弹菜单。
//
// 时钟可注入（Func<int>），所以测试是确定性的，不用真的等 500ms。
using System;

namespace DshLauncher.Tray
{
    internal enum TrayClickAction
    {
        None = 0,
        OpenWeb = 1
    }

    // 线程约定：本类只在托盘的 UI 线程上被调用（托盘的 UI 回调必须留在
    // UI 线程上，见 AGENTS.md 硬规则），因此内部状态不需要加锁。
    internal sealed class TrayClickArbiter
    {
        /// <summary>默认阈值：与 Windows 默认双击间隔一致。</summary>
        internal const int DefaultThresholdMs = 500;

        private readonly Func<int> _clock;
        private readonly int _thresholdMs;

        private bool _hasOpened;
        private int _lastOpenTick;

        internal TrayClickArbiter()
            : this(null, DefaultThresholdMs)
        {
        }

        /// <param name="thresholdMs">去抖窗口（毫秒）。</param>
        internal TrayClickArbiter(int thresholdMs)
            : this(null, thresholdMs)
        {
        }

        /// <param name="clock">毫秒时钟；传 null 用 <see cref="Environment.TickCount"/>。</param>
        /// <param name="thresholdMs">去抖窗口；小于 0 按 0 处理。</param>
        internal TrayClickArbiter(Func<int> clock, int thresholdMs)
        {
            _clock = clock ?? DefaultClock;
            _thresholdMs = thresholdMs < 0 ? 0 : thresholdMs;
        }

        private static int DefaultClock()
        {
            return Environment.TickCount;
        }

        /// <summary>
        /// 左键抬起。第一次立即返回 OpenWeb；落在去抖窗口内的再次抬起返回 None。
        /// </summary>
        internal TrayClickAction OnLeftMouseUp()
        {
            int now = _clock();

            if (_hasOpened)
            {
                // 回绕处理：TickCount 约 24.9 天回绕一次（max → min）。这里的
                // now - _lastOpenTick 是有符号 int 减法，靠补码运算保证正确：
                // 两次相距很近的采样即使跨过回绕点，差值依然是正确的小正数。
                // elapsed >= 0 兜住唯一剩下的情况——真实间隔达到约 2^31 毫秒
                // （约 24.8 天）时差值变负，那早已远超去抖窗口，按「不是双击」
                // 处理（重新打开）。
                int elapsed = now - _lastOpenTick;
                if (elapsed >= 0 && elapsed < _thresholdMs)
                {
                    return TrayClickAction.None;
                }
            }

            _hasOpened = true;
            _lastOpenTick = now;
            return TrayClickAction.OpenWeb;
        }
    }
}
