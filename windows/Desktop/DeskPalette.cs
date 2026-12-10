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
        // WPF mirrors these logical coordinates in the RTL shell: navy starts at the physical right edge.
        var brand = new LinearGradientBrush { StartPoint = new Point(0, .5), EndPoint = new Point(1, .5) };
        brand.GradientStops.Add(new GradientStop(Color.FromRgb(0x10, 0x2B, 0x46), 0));
        brand.GradientStops.Add(new GradientStop(Color.FromRgb(0x14, 0x39, 0x4A), .56));
        brand.GradientStops.Add(new GradientStop(Color.FromRgb(0x18, 0x46, 0x4A), 1));
        brand.Freeze();
        resources["DeskBrandSurface"] = contrast ? SystemColors.WindowBrush : brand;
        resources["DeskPrimaryFill"] = contrast ? SystemColors.HighlightBrush : brand;
        Set("DeskTransferTabOutline", "#B4C6C5", "#536A6C", SystemColors.WindowTextBrush);
        Set("DeskSectionDivider", "#477B7A", "#79A9A7", SystemColors.WindowTextBrush);
        Set("DeskPaper", "#FFFFFF", "#232323", SystemColors.WindowBrush);
        Set("DeskCaptionFill", "#F7F7F6", "#181818", SystemColors.WindowBrush);
        Set("DeskInk", "#242625", "#EEEEEE", SystemColors.WindowTextBrush);
        Set("DeskDim", "#636964", "#B3B7B3", SystemColors.WindowTextBrush);
        Set("DeskLine", "#E3E5E1", "#3C403C", SystemColors.WindowTextBrush);
        Set("DeskMonthFill", "#F6F9F8", "#252E32", SystemColors.WindowBrush);
        Brush Rim(string navy, string teal, Brush accessible)
        {
            if (contrast) return accessible;
            var rim = new LinearGradientBrush((Color)ColorConverter.ConvertFromString(navy),
                (Color)ColorConverter.ConvertFromString(teal), new Point(0, .5), new Point(1, .5));
            rim.Freeze();
            return rim;
        }
        resources["DeskFlyoutRim"] = Rim(dark ? "#758698" : "#727F95", dark ? "#6D9695" : "#709498", SystemColors.WindowTextBrush);
        resources["DeskMonthIdleRim"] = Rim(dark ? "#627987" : "#889CA9", dark ? "#648780" : "#81A9A4", SystemColors.WindowTextBrush);
        resources["DeskMonthActiveRim"] = Rim(dark ? "#90ABBA" : "#577788", dark ? "#8CB7AE" : "#54837D", SystemColors.HighlightBrush);
        Set("DeskMonthOutline", "#49676C", "#779593", SystemColors.WindowTextBrush);
        void CardTone(string tone,string ink,string fill,string nightInk,string nightFill)
        {
            Set("DeskCardInk"+tone,ink,nightInk,SystemColors.WindowTextBrush);
            Set("DeskCardFill"+tone,fill,nightFill,SystemColors.WindowBrush);
        }
        CardTone("Teal","#146965","#DCF3EF","#A9E6DD","#204444");
        CardTone("Blue","#355F96","#E6EEF9","#C4DEFF","#263D55");
        CardTone("Rose","#9E425C","#FAE9ED","#F7C3CE","#4D303A");
        CardTone("Violet","#655791","#EFEBF8","#DCD2F6","#393348");
        CardTone("Amber","#84591F","#F8EDDA","#F6D59C","#463B2C");
        Set("DeskSoft", "#F6F7F5", "#2B2D2B", SystemColors.WindowBrush);
        Set("DeskSelected", "#E7EEF0", "#313C42", SystemColors.HighlightBrush);
        Set("DeskCellFocus", "#537C7E", "#85B0B1", SystemColors.WindowTextBrush);
        resources["DeskSelectedCellFocus"] = contrast ? SystemColors.HighlightTextBrush : resources["DeskCellFocus"];
        Set("DeskSelectedText", "#153646", "#EAF3F4", SystemColors.HighlightTextBrush);
        Set("DeskPrimaryText", "#FFFFFF", "#FFFFFF", SystemColors.HighlightTextBrush);
        Set("DeskActivitySuccess", "#237748", "#82D6A3", SystemColors.WindowTextBrush);
        Set("DeskActivityFailure", "#B53535", "#FF9696", SystemColors.WindowTextBrush);
        Set("DeskBrandSecondaryText", "#C6D8DA", "#C6D8DA", SystemColors.WindowTextBrush);
        Set("DeskBrandHighlight", "#81DCD1", "#81DCD1", SystemColors.HighlightTextBrush);
        Set("DeskRailSelected", "#18FFFFFF", "#18FFFFFF", SystemColors.HighlightBrush);
        Set("DeskRailResultSuccess", "#91E4AE", "#91E4AE", SystemColors.WindowTextBrush);
        Set("DeskRailResultFailure", "#FFB6B4", "#FFB6B4", SystemColors.WindowTextBrush);
        Set("DeskAmountText", "#155458", "#99DCD7", SystemColors.WindowTextBrush);
        Set("DeskBrandText", "#F3F8F9", "#F3F8F9", SystemColors.WindowTextBrush);
        Set("DeskBrandLine", "#3DFFFFFF", "#3DFFFFFF", SystemColors.WindowTextBrush);
        foreach(Window window in Application.Current.Windows)InterfaceMotion.ConfigureFrame(window);
    }
}
