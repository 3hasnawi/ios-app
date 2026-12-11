using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Media.Animation;

namespace AnbarPayroll.Desktop;

public static class InterfaceMotion
{
    internal static bool Enabled => SystemParameters.ClientAreaAnimation && !SystemParameters.HighContrast;

    // Animate the tinted layer only. Keep the hit target, label and keyboard focus in place.
    public static readonly DependencyProperty TintProperty = DependencyProperty.RegisterAttached(
        "Tint", typeof(double), typeof(InterfaceMotion), new PropertyMetadata(0d, TintChanged));
    public static double GetTint(UIElement element) => (double)element.GetValue(TintProperty);
    public static void SetTint(UIElement element, double value) => element.SetValue(TintProperty, value);

    static void TintChanged(DependencyObject sender, DependencyPropertyChangedEventArgs args)
    {
        var element = (UIElement)sender;
        var from = element.Opacity;
        var to = (double)args.NewValue;
        element.SetCurrentValue(UIElement.OpacityProperty, to);
        Transition(element, from, to, 75);
    }

    internal static void Reveal(UIElement element) => Transition(element, .86, 1, 120);

    internal static void OpenFlyout(FlyoutSurface surface)
    {
        var duration = TimeSpan.FromMilliseconds(160);
        var curve = new KeySpline(.18, .76, .24, 1);
        DoubleAnimationUsingKeyFrames Enter(double from)
        {
            var animation = new DoubleAnimationUsingKeyFrames { Duration = duration, FillBehavior = FillBehavior.Stop };
            animation.KeyFrames.Add(new DiscreteDoubleKeyFrame(from, KeyTime.FromTimeSpan(TimeSpan.Zero)));
            animation.KeyFrames.Add(new SplineDoubleKeyFrame(1, KeyTime.FromTimeSpan(duration), curve));
            return animation;
        }

        var scale = new ScaleTransform();
        surface.RenderTransformOrigin = new Point(.5, .5);
        surface.RenderTransform = scale;
        var grow = Enter(.94);
        scale.BeginAnimation(ScaleTransform.ScaleXProperty, grow);
        scale.BeginAnimation(ScaleTransform.ScaleYProperty, grow);
        surface.BeginAnimation(UIElement.OpacityProperty, Enter(.12));
    }

    internal static void RevealSectionTitle(TextBlock title)
    {
        if (!Enabled) {
            title.RenderTransform = Transform.Identity;
            title.BeginAnimation(UIElement.OpacityProperty, null);
            return;
        }
        // The RTL header's local X axis points toward the physical left.
        double from = title.FlowDirection == FlowDirection.RightToLeft ? -16 : 16;
        var offset = new TranslateTransform();
        title.RenderTransform = offset;
        offset.BeginAnimation(TranslateTransform.XProperty, new DoubleAnimation(from, 0, TimeSpan.FromMilliseconds(190)) {
            EasingFunction = new CubicEase { EasingMode = EasingMode.EaseOut },
            FillBehavior = FillBehavior.Stop
        });
        Transition(title, .52, 1, 150);
    }

    static void Transition(UIElement element, double from, double to, int milliseconds)
    {
        var animation = Enabled && element.IsVisible
            ? new DoubleAnimation(from, to, TimeSpan.FromMilliseconds(milliseconds)) {
                EasingFunction = new QuadraticEase { EasingMode = EasingMode.EaseOut },
                FillBehavior = FillBehavior.Stop
            }
            : null;
        element.BeginAnimation(UIElement.OpacityProperty, animation);
    }

    internal static void Register(Application app)
    {
        DeskPalette.Register(app);
        void Update()
        {
            app.Resources[SystemParameters.MenuPopupAnimationKey] = Enabled && SystemParameters.MenuAnimation ? PopupAnimation.Fade : PopupAnimation.None;
            bool animateChoices = Enabled && SystemParameters.ComboBoxAnimation;
            app.Resources["DeskPopupAnimation"] = animateChoices ? PopupAnimation.Fade : PopupAnimation.None;
            app.Resources["DeskMonthPopupAnimation"] = animateChoices ? PopupAnimation.Slide : PopupAnimation.None;
            foreach (Window window in app.Windows) ConfigureFrame(window);
        }
        Update();
        SystemParameters.StaticPropertyChanged += (_, args) => {
            if (args.PropertyName is nameof(SystemParameters.ClientAreaAnimation) or nameof(SystemParameters.HighContrast) or nameof(SystemParameters.ComboBoxAnimation) or nameof(SystemParameters.MenuAnimation))
                app.Dispatcher.InvokeAsync(Update);
        };
        EventManager.RegisterClassHandler(typeof(Window), FrameworkElement.LoadedEvent, new RoutedEventHandler((sender, args) => {
            if (!ReferenceEquals(sender, args.OriginalSource)) return;
            var window = (Window)sender;
            ConfigureFrame(window);
            if (window.Owner != null && window is not ActionWindow && window.Content is UIElement content) Reveal(content);
        }));
    }

    // Windows animates the frame on show and close. DialogResult, Closing cancellation
    // and the privacy lock can all finish immediately, including inside nested dialogs.
    internal static void ConfigureFrame(Window window)
    {
        var handle = new WindowInteropHelper(window).Handle;
        if (handle == IntPtr.Zero) return;
        const int transitionsForcedDisabled = 3;
        int disabled = Enabled ? 0 : 1;
        DwmSetWindowAttribute(handle, transitionsForcedDisabled, ref disabled, sizeof(int));
        int dark = DeskPalette.Dark && !SystemParameters.HighContrast ? 1 : 0;
        DwmSetWindowAttribute(handle, 20, ref dark, sizeof(int));
        // Flyouts already have a single outline from their native window region or their transparent surface.
        const int defaultCorners = 0, doNotRound = 1, round = 2;
        int corners = ActionFlyout.IsActionWindow(window) ? doNotRound : SystemParameters.HighContrast ? defaultCorners : round;
        DwmSetWindowAttribute(handle, 33, ref corners, sizeof(int));
    }

    internal static void HideNativeFlyoutFrame(IntPtr handle)
    {
        // ActionWindow handles caption and resize hit testing and draws the visible edge.
        const int nonClientRenderingPolicy = 2, borderColor = 34;
        int disabled = 1;  // DWMNCRP_DISABLED
        int noColor = unchecked((int)0xFFFFFFFE);  // DWMWA_COLOR_NONE
        DwmSetWindowAttribute(handle, borderColor, ref noColor, sizeof(int));
        DwmSetWindowAttribute(handle, nonClientRenderingPolicy, ref disabled, sizeof(int));
    }

    [DllImport("dwmapi.dll")]
    static extern int DwmSetWindowAttribute(IntPtr hwnd, int attribute, ref int value, int size);
}
