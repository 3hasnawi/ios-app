using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Interop;

namespace AnbarPayroll.Desktop;

internal sealed class DesktopInstance : IDisposable
{
    const string ActivationWindow = "AnbarPayroll.Desktop.Activation";
    const int ActivateMessage = 0x8001; // WM_APP + 1
    static readonly IntPtr MessageOnly = new(-3);
    readonly Mutex mutex = new(false, @"Local\AnbarPayroll.Desktop");
    HwndSource? listener;
    bool ownsMutex;

    // إذا كان الإغلاق جارياً، ننتظر تحرير القفل قبل بدء جلسة بيانات جديدة.
    internal bool StartOrActivate(out bool activated)
    {
        activated = false;
        var elapsed = Stopwatch.StartNew();
        do {
            try { ownsMutex = mutex.WaitOne(100); }
            catch (AbandonedMutexException) { ownsMutex = true; }
            if (ownsMutex) {
                listener = new HwndSource(new HwndSourceParameters(ActivationWindow) {
                    ParentWindow = MessageOnly, WindowStyle = 0, Width = 0, Height = 0
                });
                listener.AddHook(OnMessage);
                return true;
            }
            var target = FindWindowEx(MessageOnly, IntPtr.Zero, null, ActivationWindow);
            if (target == IntPtr.Zero) continue;
            GetWindowThreadProcessId(target, out uint processId);
            if (processId != 0) AllowSetForegroundWindow(processId);
            if (SendMessageTimeout(target, ActivateMessage, IntPtr.Zero, IntPtr.Zero, 3, 400, out var reply) != IntPtr.Zero && reply != IntPtr.Zero) {
                activated = true;
                return false;
            }
        } while (elapsed.Elapsed < TimeSpan.FromSeconds(5));
        return false;
    }

    IntPtr OnMessage(IntPtr hwnd, int message, IntPtr wParam, IntPtr lParam, ref bool handled)
    {
        if (message != ActivateMessage) return IntPtr.Zero;
        handled = true;
        bool activated = Application.Current is App { Tray: {} tray }
            ? tray.Open() : ActivateWindow(Application.Current?.MainWindow);
        return activated ? 1 : 0;
    }

    internal static bool ActivateWindow(Window? window)
    {
        if (window?.IsVisible != true || window.Dispatcher.HasShutdownStarted) return false;
        var main = new WindowInteropHelper(window).Handle;
        if (IsIconic(main)) ShowWindow(main, 9); // SW_RESTORE يحتفظ بحالة التكبير السابقة.
        // استعد نافذة التحقق أو الحوار التابع إذا كانت النافذة الرئيسية معطلة.
        var target = GetLastActivePopup(main);
        if (!IsWindowVisible(target) || !IsWindowEnabled(target)) target = GetWindow(main, 6); // GW_ENABLEDPOPUP
        if (!IsWindowVisible(target) || !IsWindowEnabled(target)) return false;
        if (target != main && IsIconic(target)) ShowWindow(target, 9);
        SetForegroundWindow(target);
        return true;
    }

    public void Dispose()
    {
        try { listener?.Dispose(); }
        finally {
            if (ownsMutex) mutex.ReleaseMutex();
            mutex.Dispose();
        }
    }

    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    static extern IntPtr FindWindowEx(IntPtr parent, IntPtr after, string? className, string title);
    [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr window, out uint processId);
    [DllImport("user32.dll")] static extern bool AllowSetForegroundWindow(uint processId);
    [DllImport("user32.dll")] static extern IntPtr SendMessageTimeout(IntPtr window, int message, IntPtr wParam, IntPtr lParam, uint flags, uint timeout, out IntPtr result);
    [DllImport("user32.dll")] static extern IntPtr GetLastActivePopup(IntPtr window);
    [DllImport("user32.dll")] static extern IntPtr GetWindow(IntPtr window, uint command);
    [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr window);
    [DllImport("user32.dll")] static extern bool IsWindowEnabled(IntPtr window);
    [DllImport("user32.dll")] static extern bool IsIconic(IntPtr window);
    [DllImport("user32.dll")] static extern bool ShowWindow(IntPtr window, int command);
    [DllImport("user32.dll")] static extern bool SetForegroundWindow(IntPtr window);
}
