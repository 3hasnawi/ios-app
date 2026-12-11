using System.Windows;
using System.Windows.Media;
using Microsoft.Win32;

namespace AnbarPayroll.Desktop;

internal static class DeskPalette
{
    static string preference = "system";
    static (bool Dark, bool Contrast)? applied;
    public static bool Dark => applied?.Dark == true;

    internal static event Action? Changed;

    public static void Register(Application app)
    {
        Refresh();
        SystemEvents.UserPreferenceChanged += (_, _) => {
            if (!app.Dispatcher.HasShutdownStarted) app.Dispatcher.InvokeAsync(Refresh);
        };
        SystemParameters.StaticPropertyChanged += (_, e) => {
            if (e.PropertyName == nameof(SystemParameters.HighContrast)) app.Dispatcher.InvokeAsync(Refresh);
        };
    }

    public static void Select(string theme)
    {
        preference = theme;
        Refresh();
    }

    static void Refresh()
    {
        bool dark = preference switch {
            "dark" => true, "light" => false,
            _ => Registry.GetValue(@"HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize",
                                   "AppsUseLightTheme", 1) is 0
        };
        bool contrast = SystemParameters.HighContrast;
        if (applied == (dark, contrast)) return;
        applied = (dark, contrast);
        var resources = Application.Current.Resources;
        static SolidColorBrush Solid(string color)
        {
            var brush = new SolidColorBrush((Color)ColorConverter.ConvertFromString(color));
            brush.Freeze();
            return brush;
        }
        void Set(string key, string light, string night, Brush accessible)
        {
            resources[key] = contrast ? accessible : Solid(dark ? night : light);
        }
        // WPF mirrors these logical coordinates in the RTL shell: navy starts at the physical right edge.
        var brand = new LinearGradientBrush { StartPoint = new Point(0, .5), EndPoint = new Point(1, .5) };
        brand.GradientStops.Add(new GradientStop(Color.FromRgb(0x10, 0x2B, 0x46), 0));
        brand.GradientStops.Add(new GradientStop(Color.FromRgb(0x14, 0x39, 0x4A), .56));
        brand.GradientStops.Add(new GradientStop(Color.FromRgb(0x18, 0x46, 0x4A), 1));
        brand.Freeze();
        Brush BrandSurface(string night, Brush accessible) => contrast ? accessible : dark ? Solid(night) : brand;
        resources["DeskBrandSurface"] = BrandSurface("#1D2125", SystemColors.WindowBrush);
        resources["DeskRailSurface"] = BrandSurface("#171A1E", SystemColors.WindowBrush);
        resources["DeskPrimaryFill"] = BrandSurface("#303438", SystemColors.HighlightBrush);
        Set("DeskTransferTabOutline", "#B4C6C5", "#59636E", SystemColors.WindowTextBrush);
        Set("DeskSectionDivider", "#628284", "#3A4046", SystemColors.WindowTextBrush);
        Set("DeskPaper", "#E6E9EC", "#15181B", SystemColors.WindowBrush);
        Set("DeskCaptionFill", "#DDE2E6", "#191E23", SystemColors.WindowBrush);
        Set("DeskRailText", "#F3F8F9", "#9AA6B3", SystemColors.WindowTextBrush);
        Set("DeskReviewSurface", "#EDF0F2", "#202428", SystemColors.WindowBrush);
        Set("DeskFieldFill", "#F0F2F3", "#303438", SystemColors.WindowBrush);
        Set("DeskInk", "#262D33", "#EEF0F2", SystemColors.WindowTextBrush);
        Set("DeskDim", "#515E66", "#A2ABB5", SystemColors.WindowTextBrush);
        Set("DeskDisabledInk", "#667179", "#8E99A4", SystemColors.GrayTextBrush);
        Set("DeskAccentInk", "#346574", "#A5BDD8", SystemColors.HotTrackBrush);
        Set("DeskHover", "#DAE2E7", "#343A40", SystemColors.HighlightBrush);
        Set("DeskBackdrop", "#30262D33", "#740A0C0E", Brushes.Transparent);
        Set("DeskLoadingArc", "#49676C", "#EEF0F2", SystemColors.WindowTextBrush);
        Set("DeskLoadingTrack", "#C9D0D5", "#32373C", SystemColors.WindowBrush);
        Set("DeskLine", "#C9D0D5", "#32373C", SystemColors.WindowTextBrush);
        Set("DeskMonthFill", "#F0F2F3", "#303438", SystemColors.WindowBrush);
        Brush Rim(string navy, string teal, Brush accessible)
        {
            if (contrast) return accessible;
            var rim = new LinearGradientBrush((Color)ColorConverter.ConvertFromString(navy),
                (Color)ColorConverter.ConvertFromString(teal), new Point(0, .5), new Point(1, .5));
            rim.Freeze();
            return rim;
        }
        resources["DeskFlyoutRim"] = Rim(dark ? "#505860" : "#95A3AE", dark ? "#464C52" : "#8DA4A6", SystemColors.WindowTextBrush);
        resources["DeskMonthIdleRim"] = Rim(dark ? "#57616B" : "#889CA9", dark ? "#515961" : "#81A9A4", SystemColors.WindowTextBrush);
        resources["DeskMonthActiveRim"] = Rim(dark ? "#A5BDD8" : "#577788", dark ? "#9BAFBE" : "#54837D", SystemColors.HighlightBrush);
        Set("DeskMonthOutline", "#49676C", "#818B96", SystemColors.WindowTextBrush);
        void CardTone(string tone,string ink,string fill,string nightInk,string nightFill)
        {
            Set("DeskCardInk"+tone,ink,nightInk,SystemColors.WindowTextBrush);
            Set("DeskCardFill"+tone,fill,nightFill,SystemColors.WindowBrush);
        }
        CardTone("Teal","#146965","#E0E9EA","#9BC8C3","#2A3035");
        CardTone("Blue","#355F96","#E3EBF6","#A7BFDC","#2A3035");
        CardTone("Rose","#9E425C","#F6E5EB","#D3AAB4","#2A3035");
        CardTone("Violet","#655791","#EAE5F4","#BBB4CE","#2A3035");
        CardTone("Amber","#84591F","#F3E8D3","#D8BB93","#2A3035");
        Set("DeskSoft", "#F0F2F3", "#202428", SystemColors.WindowBrush);
        Set("DeskSelected", "#CEDEE4", "#2B2F34", SystemColors.HighlightBrush);
        Set("DeskCellFocus", "#537C7E", "#A5BDD8", SystemColors.WindowTextBrush);
        resources["DeskSelectedCellFocus"] = contrast ? SystemColors.HighlightTextBrush : resources["DeskCellFocus"];
        Set("DeskSelectedText", "#153646", "#F6F7F8", SystemColors.HighlightTextBrush);
        Set("DeskPrimaryText", "#FFFFFF", "#FFFFFF", SystemColors.HighlightTextBrush);
        Set("DeskActivitySuccess", "#237748", "#82D6A3", SystemColors.WindowTextBrush);
        Set("DeskActivityFailure", "#B53535", "#FF9696", SystemColors.WindowTextBrush);
        Set("DeskBrandSecondaryText", "#C6D8DA", "#A2ABB5", SystemColors.WindowTextBrush);
        Set("DeskBrandHighlight", "#81DCD1", "#F6F7F8", SystemColors.HighlightTextBrush);
        Set("DeskRailSelected", "#18FFFFFF", "#2B2F34", SystemColors.HighlightBrush);
        Set("DeskRailResultSuccess", "#91E4AE", "#91E4AE", SystemColors.WindowTextBrush);
        Set("DeskRailResultFailure", "#FFB6B4", "#FFB6B4", SystemColors.WindowTextBrush);
        Set("DeskAmountText", "#155458", "#C9D6DF", SystemColors.WindowTextBrush);
        Set("DeskBrandText", "#F3F8F9", "#EEF0F2", SystemColors.WindowTextBrush);
        Set("DeskBrandLine", "#3DFFFFFF", "#32373C", SystemColors.WindowTextBrush);
        Set("DeskStorage0", "#195660", "#72B6B1", SystemColors.WindowTextBrush);
        Set("DeskStorage1", "#478A8A", "#9FC7BD", SystemColors.HighlightBrush);
        Set("DeskStorage2", "#7998B1", "#90A9C5", SystemColors.HotTrackBrush);
        Set("DeskStorage3", "#B39676", "#D1AD89", SystemColors.GrayTextBrush);
        Set("DeskStorage4", "#98A6A8", "#A1AAAE", SystemColors.WindowTextBrush);
        Set("DeskStorage5", "#C1C8C9", "#66777A", SystemColors.HighlightBrush);
        Changed?.Invoke();
        foreach(Window window in Application.Current.Windows)InterfaceMotion.ConfigureFrame(window);
    }
}
