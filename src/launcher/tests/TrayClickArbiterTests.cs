// TrayClickArbiterTests.cs
// 托盘左键点击的去抖判定。纯逻辑，不碰 WinForms。
//
// 这里钉住的是用户选定的交互：**左键单击立即开网页；双击只开一次，
// 并且双击不再弹菜单**（菜单只由右键唤出）。
// 去抖靠「距上一次打开过了多久」，所以时钟必须可注入，断言才是确定性的。
using System;
using Xunit;
using DshLauncher.Tray;

namespace Tray.Tests
{
    public class TrayClickArbiterTests
    {
        /// <summary>可推进的假时钟。起始值不是 0，避免和「从未打开过」的哨兵值混淆。</summary>
        private sealed class FakeClock
        {
            private int _now = 100000;

            internal int Now { get { return _now; } }

            internal void Advance(int ms)
            {
                _now = _now + ms;
            }
        }

        private const int Threshold = 500;

        [Fact]
        public void FirstLeftClick_OpensWebImmediately()
        {
            var clock = new FakeClock();
            var a = new TrayClickArbiter(() => clock.Now, Threshold);

            Assert.Equal(TrayClickAction.OpenWeb, a.OnLeftMouseUp());
        }

        [Fact]
        public void DoubleClick_OpensWebExactlyOnce()
        {
            var clock = new FakeClock();
            var a = new TrayClickArbiter(() => clock.Now, Threshold);

            Assert.Equal(TrayClickAction.OpenWeb, a.OnLeftMouseUp());
            // 双击的第二次点击（几乎同一时刻）：不再开一次
            Assert.Equal(TrayClickAction.None, a.OnLeftMouseUp());
        }

        [Fact]
        public void SecondClickInsideThreshold_DoesNotOpenAgain()
        {
            var clock = new FakeClock();
            var a = new TrayClickArbiter(() => clock.Now, Threshold);

            Assert.Equal(TrayClickAction.OpenWeb, a.OnLeftMouseUp());
            clock.Advance(Threshold - 1);
            Assert.Equal(TrayClickAction.None, a.OnLeftMouseUp());
        }

        [Fact]
        public void SecondClickAfterThreshold_OpensWebAgain()
        {
            var clock = new FakeClock();
            var a = new TrayClickArbiter(() => clock.Now, Threshold);

            Assert.Equal(TrayClickAction.OpenWeb, a.OnLeftMouseUp());
            clock.Advance(Threshold);
            Assert.Equal(TrayClickAction.OpenWeb, a.OnLeftMouseUp());
        }

        [Fact]
        public void DebounceWindowSlidesFromTheLastOpen()
        {
            var clock = new FakeClock();
            var a = new TrayClickArbiter(() => clock.Now, Threshold);

            Assert.Equal(TrayClickAction.OpenWeb, a.OnLeftMouseUp());
            clock.Advance(Threshold - 1);
            Assert.Equal(TrayClickAction.None, a.OnLeftMouseUp());   // 被去抖吃掉
            clock.Advance(1);
            Assert.Equal(TrayClickAction.OpenWeb, a.OnLeftMouseUp()); // 窗口从「上一次打开」起算
        }
    }
}
