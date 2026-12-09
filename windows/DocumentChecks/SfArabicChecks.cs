using System.IO;
using System.Windows;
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
                void Verify(FontFamily family, TextFormattingMode mode)
                {
                    if (!Equals(main.PageTitle.FontFamily, family) ||
                        TextOptions.GetTextFormattingMode(main.PageTitle) != mode ||
                        TextOptions.GetTextFormattingMode(main.Period) != mode)
                        throw new InvalidDataException($"Expected {family.Source} with {mode} in the heading and month selector.");
                }
                Verify(sf, TextFormattingMode.Ideal);
                (appearance with { InterfaceFont = Appearance.Noto }).Apply();
                Verify(InterfaceTypography.Current.Noto, TextFormattingMode.Display);
                appearance.Apply();
                Verify(sf, TextFormattingMode.Ideal);
                Console.WriteLine("PASS SF Arabic on startup, switch away and reselect on the same window");
            } finally { main.Close(); }
        } finally { folder.Delete(true); }
    }
}
