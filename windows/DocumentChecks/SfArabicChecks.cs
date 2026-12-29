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
                void Verify(FontFamily family)
                {
                    const TextFormattingMode mode = TextFormattingMode.Ideal;
                    const TextRenderingMode rendering = TextRenderingMode.Auto;
                    // Hinting is set on the visual root. Its dependency property isn't inherited.
                    foreach (var root in new Control[]{main,dialog,menu,tip})
                        if (TextOptions.GetTextHintingMode(root) != TextHintingMode.Fixed)
                            throw new InvalidDataException($"Unexpected hinting on {root.GetType().Name}");
                    foreach (var surface in surfaces) {
                        var actual = surface is Control c ? c.FontFamily : ((TextBlock)surface).FontFamily;
                        if (!Equals(actual, family) || TextOptions.GetTextFormattingMode(surface) != mode ||
                            TextOptions.GetTextRenderingMode(surface) != rendering)
                            throw new InvalidDataException($"Expected {family.Source} with {mode}/{rendering} on {surface.GetType().Name}, got {actual.Source} with {TextOptions.GetTextFormattingMode(surface)}/{TextOptions.GetTextRenderingMode(surface)}.");
                    }
                }
                Verify(sf);
                (appearance with { InterfaceFont = Appearance.Noto, Theme = "dark" }).Apply();
                Verify(InterfaceTypography.Current.Noto);
                appearance.Apply();
                Verify(sf);
                foreach (var theme in new[]{"light","dark"}) {
                    foreach (var name in Appearance.FontChoices) {
                        (appearance with { InterfaceFont=name, Theme=theme }).Apply();
                        Verify(InterfaceTypography.Current.Family);
                    }
                    if (!SystemParameters.HighContrast) {
                        foreach (var key in new[]{"DeskInk","DeskDim","DeskSelectedText"}) {
                            var ink=((SolidColorBrush)app.FindResource(key)).Color;
                            if (theme=="light" ? ink!=Colors.Black : ink.R<210 || ink.G<210 || ink.B<210)
                                throw new InvalidDataException($"Unexpected {theme} text colour for {key}: {ink}");
                        }
                    }
                }
                Console.WriteLine("PASS native text rendering and contrast for all six interface fonts in both themes");
                dialog.Close();
                Console.WriteLine("PASS SF Arabic on startup, switch away and reselect on the same window");
            } finally { main.Close(); }
        } finally { folder.Delete(true); }
    }
}
