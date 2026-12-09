using System.ComponentModel;
using System.Windows.Media;

namespace AnbarPayroll.Desktop;

public sealed class InterfaceTypography : INotifyPropertyChanged
{
    public static InterfaceTypography Current { get; } = new();
    internal FontFamily Plex { get; } = Bundled("IBMPlexSansArabic", Appearance.Plex);
    internal FontFamily Noto { get; } = Bundled("NotoSansArabic", Appearance.Noto);

    private InterfaceTypography() => Family = Plex;

    public FontFamily Family { get; private set; }
    public TextFormattingMode MainTextMode { get; private set; } = TextFormattingMode.Display;
    public event PropertyChangedEventHandler? PropertyChanged;

    static FontFamily Bundled(string directory, string family) =>
        new(new Uri("pack://application:,,,/AnbarPayroll;component/"), $"./Fonts/{directory}/#{family}");

    internal void Select(string name)
    {
        var selected = name switch {
            Appearance.Segoe or Appearance.Tahoma or Appearance.Arial => new FontFamily(name),
            Appearance.Noto => Noto,
            Appearance.Sf => Appearance.InstalledSfArabic ?? Plex,
            _ => Plex
        };
        if (Equals(Family, selected)) return;
        Family = selected;
        // يعتمد تموضع النقاط ووصل الحروف في SF Arabic على القياسات الكسرية.
        MainTextMode = name == Appearance.Sf && selected != Plex ? TextFormattingMode.Ideal : TextFormattingMode.Display;
        PropertyChanged?.Invoke(this, new(nameof(MainTextMode)));
        PropertyChanged?.Invoke(this, new(nameof(Family)));
    }
}
