using System.Windows;
using System.Windows.Controls;
using System.Windows.Interop;
using System.Windows.Media;

namespace AnbarPayroll.Desktop;

// Choose per-pixel transparency before WPF creates the HWND, including for SizeToContent dialogs.
public class ActionWindow : Window
{
    public static readonly DependencyProperty ShowFlyoutCaptionProperty=DependencyProperty.Register(
        nameof(ShowFlyoutCaption),typeof(bool),typeof(ActionWindow),new PropertyMetadata(true));
    public bool ShowFlyoutCaption
    {
        get=>(bool)GetValue(ShowFlyoutCaptionProperty);
        set=>SetValue(ShowFlyoutCaptionProperty,value);
    }

    public ActionWindow()
    {
        WindowStyle = WindowStyle.None;
        AllowsTransparency = true;
        Background = Brushes.Transparent;
        SetResourceReference(StyleProperty, "DeskBaseWindow");
        SetResourceReference(TemplateProperty, "DeskFlyoutTemplate");
        IsVisibleChanged += (_, _) => {
            if (!IsVisible || Owner == null || !InterfaceMotion.Enabled) return;
            ApplyTemplate();
            if (Template?.FindName("FlyoutEdge", this) is FlyoutSurface surface)
                InterfaceMotion.OpenFlyout(surface);
        };
    }

    protected override void OnSourceInitialized(EventArgs e)
    {
        base.OnSourceInitialized(e);
        var source = HwndSource.FromHwnd(new WindowInteropHelper(this).Handle)!;
        InterfaceMotion.HideNativeFlyoutFrame(source.Handle);
        source.AddHook(HitTest);
    }

    IntPtr HitTest(IntPtr handle, int message, IntPtr wParam, IntPtr lParam, ref bool handled)
    {
        if (message != 0x0084) return IntPtr.Zero; // WM_NCHITTEST uses physical screen coordinates.
        var screen = new Point((short)lParam.ToInt64(), (short)(lParam.ToInt64() >> 16));
        int hit = 0;
        if (WindowState == WindowState.Normal && ResizeMode is ResizeMode.CanResize or ResizeMode.CanResizeWithGrip)
            hit = WindowPlacement.ResizeHit(handle, screen, VisualTreeHelper.GetDpi(this), new Thickness(6));
        if (hit == 0 && Template?.FindName("FlyoutCaption", this) is FrameworkElement { IsVisible: true } caption &&
            PresentationSource.FromVisual(caption) != null) {
            var p = caption.PointFromScreen(screen);
            if (new Rect(caption.RenderSize).Contains(p)) hit = 2; // HTCAPTION
        }
        handled = hit != 0;
        return new IntPtr(hit);
    }
}

// Border rounds its own fill, but a child with an opaque background can paint across it.
public sealed class FlyoutSurface : Border
{
    protected override Geometry GetLayoutClip(Size layoutSlotSize)
    {
        double radius = CornerRadius.TopLeft;
        return new RectangleGeometry(new Rect(RenderSize), radius, radius);
    }
}
