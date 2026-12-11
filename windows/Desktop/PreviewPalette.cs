using System.Windows;
using System.Windows.Media;
using Microsoft.Web.WebView2.Core;
using Microsoft.Web.WebView2.Wpf;

namespace AnbarPayroll.Desktop;

internal static class PreviewPalette
{
    internal static void Attach(Window window, IWebView2 viewer)
    {
        void Refresh()
        {
            var color = ((SolidColorBrush)window.FindResource("DeskPaper")).Color;
            viewer.DefaultBackgroundColor = System.Drawing.Color.FromArgb(255, color.R, color.G, color.B);
            if (viewer.CoreWebView2 is {} web)
                web.Profile.PreferredColorScheme = SystemParameters.HighContrast ? CoreWebView2PreferredColorScheme.Auto :
                    DeskPalette.Dark ? CoreWebView2PreferredColorScheme.Dark : CoreWebView2PreferredColorScheme.Light;
        }
        void Initialized(object? sender, CoreWebView2InitializationCompletedEventArgs args)
        {
            if (args.IsSuccess) Refresh();
        }
        viewer.CoreWebView2InitializationCompleted += Initialized;
        window.Loaded += (_,_) => { DeskPalette.Changed -= Refresh; DeskPalette.Changed += Refresh; Refresh(); };
        window.Closed += (_,_) => {
            DeskPalette.Changed -= Refresh;
            viewer.CoreWebView2InitializationCompleted -= Initialized;
        };
    }
}
