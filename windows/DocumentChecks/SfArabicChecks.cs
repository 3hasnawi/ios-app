using System.IO;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using AnbarPayroll.Desktop;

internal static class SfArabicChecks
{
    internal static void Run()
    {
        var app = new Application { ShutdownMode = ShutdownMode.OnExplicitShutdown };
        app.Resources.MergedDictionaries.Add(new ResourceDictionary {
            Source = new Uri("/AnbarPayroll;component/DeskTheme.xaml", UriKind.Relative)
        });
        var sf = Appearance.InstalledSfArabic ?? throw new InvalidDataException("SF Arabic fixture is missing");
        var folder = Directory.CreateTempSubdirectory();
        try {
            var appearance = new Appearance(Theme: "light", InterfaceFont: Appearance.Sf);
            appearance.Save(folder.FullName);
            var main = new MainWindow(new AnbarPayroll.Store(folder.FullName));
            try {
                var dialog = new ActionWindow { Content = new TextBox() };
                var menu = new ContextMenu { Style = (Style)app.FindResource(typeof(ContextMenu)) };
                var tip = new ToolTip { Style = (Style)app.FindResource(typeof(ToolTip)) };
                FrameworkElement[] surfaces = [main.PageTitle, main.Period, (TextBox)dialog.Content, menu, tip];
                void Verify(FontFamily family, TextFormattingMode mode)
                {
                    var rendering = SystemParameters.HighContrast ? TextRenderingMode.Auto : TextRenderingMode.Grayscale;
                    foreach (var surface in surfaces) {
                        var actual = surface is Control c ? c.FontFamily : ((TextBlock)surface).FontFamily;
                        if (!Equals(actual, family) || TextOptions.GetTextFormattingMode(surface) != mode ||
                            TextOptions.GetTextRenderingMode(surface) != rendering)
                            throw new InvalidDataException($"Expected {family.Source} with {mode}/{rendering} on {surface.GetType().Name}, got {actual.Source} with {TextOptions.GetTextFormattingMode(surface)}/{TextOptions.GetTextRenderingMode(surface)}.");
                    }
                }
                Verify(sf, TextFormattingMode.Ideal);
                (appearance with { InterfaceFont = Appearance.Noto, Theme = "dark" }).Apply();
                Verify(InterfaceTypography.Current.Noto, TextFormattingMode.Display);
                appearance.Apply();
                Verify(sf, TextFormattingMode.Ideal);
                dialog.Close();
                Console.WriteLine("PASS SF Arabic on startup, switch away and reselect on the same window");
            } finally { main.Close(); }
        } finally { folder.Delete(true); }
    }
}
