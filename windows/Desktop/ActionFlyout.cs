using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Interop;
using System.Windows.Media;

namespace AnbarPayroll.Desktop;

internal sealed class ActionFlyout
{
    [StructLayout(LayoutKind.Sequential)]
    struct Bounds { public int Left, Top, Right, Bottom; }

    [DllImport("user32.dll")] static extern bool GetWindowRect(IntPtr hwnd, out Bounds bounds);
    [DllImport("user32.dll")] static extern bool SetWindowPos(IntPtr hwnd, IntPtr after, int x, int y, int width, int height, uint flags);
    [DllImport("user32.dll")] static extern bool IsWindowEnabled(IntPtr hwnd);

    readonly Window window;
    readonly Window root;
    readonly IntPtr handle;
    HwndSource? shade;
    bool pressed;

    static readonly DependencyProperty InstanceProperty = DependencyProperty.RegisterAttached(
        "Instance", typeof(ActionFlyout), typeof(ActionFlyout));
    internal static readonly DependencyProperty KeepOpenProperty = DependencyProperty.RegisterAttached(
        "KeepOpen", typeof(bool), typeof(ActionFlyout), new PropertyMetadata(false));

    internal static bool IsActionWindow(Window window) =>
        window.Owner != null && window is not (MainWindow or ReportWindow) &&
        !(Application.Current is App app && app.DeviceLock?.IsPrompt(window) == true);

    internal static void Attach(Window window)
    {
        if (!IsActionWindow(window) || window.GetValue(InstanceProperty) != null) return;
        window.SetValue(InstanceProperty, new ActionFlyout(window));
    }

    ActionFlyout(Window window)
    {
        this.window = window;
        root = window.Owner;
        while (root.Owner != null) root = root.Owner;
        handle = new WindowInteropHelper(window).Handle;
        if (!window.AllowsTransparency) {
            window.WindowStyle = WindowStyle.None;
            window.SetResourceReference(Control.TemplateProperty, "DeskFlyoutTemplate");
            window.SetResourceReference(System.Windows.Shell.WindowChrome.WindowChromeProperty,
                window.ResizeMode is ResizeMode.CanResize or ResizeMode.CanResizeWithGrip ? "DeskFlyoutChrome" : "DeskFlyoutFixedChrome");
        }
        window.ShowInTaskbar = false;
        window.Closed += Closed;
        window.IsVisibleChanged += VisibilityChanged;
        root.LocationChanged += BoundsChanged;
        root.SizeChanged += BoundsChanged;
        window.Activated += BoundsChanged;
        Position();
    }

    void VisibilityChanged(object sender, DependencyPropertyChangedEventArgs args)
    {
        if (window.IsVisible) Position();
        else ReleaseShade();
    }

    void BoundsChanged(object? sender, EventArgs args) => Position();

    void Position()
    {
        if (!window.IsVisible || !root.IsVisible || root.WindowState == WindowState.Minimized) return;
        var ownerHandle = new WindowInteropHelper(root).Handle;
        if (!GetWindowRect(ownerHandle, out var rect)) return;
        if (shade == null) {
            // سطح خاص بالنافذة المالكة يستقبل نقرة الخارج حتى عند تعطيل المالك بواسطة ShowDialog.
            var parameters = new HwndSourceParameters("Mahasibi.ActionBackdrop") {
                ParentWindow = ownerHandle, WindowStyle = unchecked((int)0x80000000), // WS_POPUP
                ExtendedWindowStyle = 0x08000080, // WS_EX_NOACTIVATE | WS_EX_TOOLWINDOW
                UsesPerPixelOpacity = true, Width = 1, Height = 1, HwndSourceHook = BackdropMessage
            };
            shade = new HwndSource(parameters);
            shade.RootVisual = new Border { Background = new SolidColorBrush(Color.FromArgb(48, 27, 48, 42)) };
        }
        // النافذة العائمة فوق التظليل؛ تبقى قوائمها وحقولها ونافذة المعاينة المتداخلة قابلة للتفاعل.
        SetWindowPos(shade.Handle, handle, rect.Left, rect.Top, rect.Right - rect.Left, rect.Bottom - rect.Top,
            0x0010 | 0x0040 | 0x0200); // SWP_NOACTIVATE | SWP_SHOWWINDOW | SWP_NOOWNERZORDER
    }

    IntPtr BackdropMessage(IntPtr hwnd, int msg, IntPtr wParam, IntPtr lParam, ref bool handled)
    {
        if (msg == 0x0021) { handled = true; return new IntPtr(3); } // MA_NOACTIVATE
        if (msg == 0x0201) { pressed = true; handled = true; } // WM_LBUTTONDOWN
        if (msg == 0x0202 && pressed) {
            pressed = false;
            handled = true;
            window.Dispatcher.InvokeAsync(() => {
                if (window.IsVisible && IsWindowEnabled(handle) && !(bool)window.GetValue(KeepOpenProperty) &&
                    !window.OwnedWindows.Cast<Window>().Any(child => child.IsVisible)) window.Close();
            });
        }
        return IntPtr.Zero;
    }

    void ReleaseShade()
    {
        shade?.Dispose();
        shade = null;
        pressed = false;
    }

    void Closed(object? sender, EventArgs args)
    {
        root.LocationChanged -= BoundsChanged;
        root.SizeChanged -= BoundsChanged;
        window.Activated -= BoundsChanged;
        window.IsVisibleChanged -= VisibilityChanged;
        ReleaseShade();
    }
}
