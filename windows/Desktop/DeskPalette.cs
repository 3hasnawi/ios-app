using System.Windows;
using System.Windows.Media;
using Microsoft.Win32;

namespace AnbarPayroll.Desktop;

internal static class DeskPalette
{
    static string preference = "system";
    static (bool Dark, bool Contrast)? applied;
    public static bool Dark => applied?.Dark == true;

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
        void Set(string key, string light, string night, Brush accessible)
        {
            if (contrast) { resources[key] = accessible; return; }
            var brush = new SolidColorBrush((Color)ColorConverter.ConvertFromString(dark ? night : light));
            brush.Freeze();
            resources[key] = brush;
        }
        Set("DeskPaper", "#FFFFFF", "#232323", SystemColors.WindowBrush);
        Set("DeskRail", "#F7F7F6", "#181818", SystemColors.WindowBrush);
        Set("DeskInk", "#242625", "#EEEEEE", SystemColors.WindowTextBrush);
        Set("DeskDim", "#636964", "#B3B7B3", SystemColors.WindowTextBrush);
        Set("DeskLine", "#E3E5E1", "#3C403C", SystemColors.WindowTextBrush);
        Set("DeskSoft", "#F6F7F5", "#2B2D2B", SystemColors.WindowBrush);
        Set("DeskSelected", "#E9ECE8", "#353A36", SystemColors.HighlightBrush);
        Set("DeskSelectedText", "#242625", "#EFF3EF", SystemColors.HighlightTextBrush);
        Set("DeskPrimaryFill", "#212522", "#DFEBE1", SystemColors.HighlightBrush);
        Set("DeskPrimaryText", "#FFFFFF", "#17211A", SystemColors.HighlightTextBrush);
        Set("DeskActivitySave", "#237748", "#82D6A3", SystemColors.WindowTextBrush);
        Set("DeskActivityUpload", "#7546AB", "#CEABF4", SystemColors.WindowTextBrush);
        Set("DeskActivityDownload", "#2365AF", "#92C6FF", SystemColors.WindowTextBrush);
        Set("DeskActivitySync", "#08767A", "#75D9D7", SystemColors.WindowTextBrush);
        Set("DeskActivityImport", "#945614", "#EAC184", SystemColors.WindowTextBrush);
        Set("DeskActivityExecute", "#655565", "#CDB9CD", SystemColors.WindowTextBrush);
        Set("DeskHero", "#25392F", "#293D33", SystemColors.WindowBrush);
        Set("DeskHeroText", "#F4F8F5", "#F4F8F5", SystemColors.WindowTextBrush);
        Set("DeskHeroLine", "#52665A", "#53685C", SystemColors.WindowTextBrush);
        foreach(Window window in Application.Current.Windows)InterfaceMotion.ConfigureFrame(window);
    }
}
