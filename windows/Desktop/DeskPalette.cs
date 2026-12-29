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
        // Neutral antialiasing keeps RGB fringes off Arabic strokes on glass and opaque surfaces.
        resources["DeskTextRendering"] = contrast ? TextRenderingMode.Auto : TextRenderingMode.Grayscale;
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
        // فرش ثابتة تشترك بها النوافذ. لا نعيد إنشاء التدرجات أثناء التمرير.
        static LinearGradientBrush Gradient(string first, string middle, string last, bool vertical = false)
        {
            var brush = new LinearGradientBrush {
                StartPoint = new Point(0, 0), EndPoint = vertical ? new Point(0, 1) : new Point(1, .15)
            };
            brush.GradientStops.Add(new GradientStop((Color)ColorConverter.ConvertFromString(first), 0));
            brush.GradientStops.Add(new GradientStop((Color)ColorConverter.ConvertFromString(middle), .52));
            brush.GradientStops.Add(new GradientStop((Color)ColorConverter.ConvertFromString(last), 1));
            brush.Freeze();
            return brush;
        }
        var brand = Gradient("#102B46", "#14394A", "#18464A");
        var rail = dark ? Gradient("#273F56", "#294851", "#2D5153") : brand;
        var action = dark ? Gradient("#375772", "#355C6B", "#336162") : brand;
        resources["DeskBrandSurface"] = resources["DeskRailSurface"] = contrast ? SystemColors.WindowBrush : rail;
        resources["DeskPrimaryFill"] = contrast ? SystemColors.HighlightBrush : action;
        resources["DeskGlassFill"] = contrast ? SystemColors.WindowBrush : dark
            ? Gradient("#45535F", "#3D4B56", "#35424D", true)
            : Gradient("#F8FBFC", "#EDF2F5", "#DFE8EC", true);
        resources["DeskGlassEdge"] = contrast ? SystemColors.WindowTextBrush : dark
            ? Gradient("#788996", "#5A6D79", "#32404D", true)
            : Gradient("#FEFFFF", "#C1D0D8", "#ACBEC8", true);
        resources["DeskGlassLight"] = contrast ? Brushes.Transparent :
            Gradient("#28FFFFFF", "#02FFFFFF", "#050C3543", true);
        resources["DeskRailSelected"] = contrast ? SystemColors.HighlightBrush :
            Gradient("#39FFFFFF", "#20FFFFFF", "#15FFFFFF", true);
        resources["DeskRailEdge"] = contrast ? SystemColors.HighlightTextBrush :
            Gradient("#77FFFFFF", "#29FFFFFF", "#19FFFFFF", true);
        Set("DeskRailIcon", "#12FFFFFF", "#11FFFFFF", Brushes.Transparent);
        Set("DeskRailIconActive", "#25FFFFFF", "#27FFFFFF", Brushes.Transparent);
        Set("DeskGlassLine", "#B1C3CC", "#637784", SystemColors.WindowTextBrush);
        Set("DeskTransferTabOutline", "#B4C6C5", "#59636E", SystemColors.WindowTextBrush);
        Set("DeskSectionDivider", "#628284", "#3A4046", SystemColors.WindowTextBrush);
        Set("DeskPaper", "#E6E9EC", "#2B323A", SystemColors.WindowBrush);
        Set("DeskCaptionFill", "#DDE2E6", "#29343F", SystemColors.WindowBrush);
        Set("DeskRailText", "#FAFBFC", "#F5F7F8", SystemColors.WindowTextBrush);
        Set("DeskReviewSurface", "#FFFFFF", "#343D46", SystemColors.WindowBrush);
        Set("DeskFieldFill", "#F0F2F3", "#3D4852", SystemColors.WindowBrush);
        Set("DeskInk", "#1C1E22", "#F5F6F7", SystemColors.WindowTextBrush);
        Set("DeskDim", "#41474E", "#D8DDE2", SystemColors.WindowTextBrush);
        Set("DeskDisabledInk", "#555D65", "#C3CBD2", SystemColors.GrayTextBrush);
        Set("DeskAccentInk", "#285867", "#C0DAF2", SystemColors.HotTrackBrush);
        Set("DeskHover", "#DAE2E7", "#435462", SystemColors.HighlightBrush);
        Set("DeskBackdrop", "#30262D33", "#740A0C0E", Brushes.Transparent);
        Set("DeskLoadingArc", "#49676C", "#EEF0F2", SystemColors.WindowTextBrush);
        Set("DeskLoadingTrack", "#C9D0D5", "#495864", SystemColors.WindowBrush);
        Set("DeskLine", "#C9D0D5", "#495864", SystemColors.WindowTextBrush);
        Set("DeskMonthFill", "#F0F2F3", "#3D4852", SystemColors.WindowBrush);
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
        CardTone("Teal","#146965","#E0E9EA","#9BC8C3","#303B46");
        CardTone("Blue","#355F96","#E3EBF6","#A7BFDC","#303B46");
        CardTone("Rose","#9E425C","#F6E5EB","#D3AAB4","#303B46");
        CardTone("Violet","#655791","#EAE5F4","#BBB4CE","#303B46");
        CardTone("Amber","#84591F","#F3E8D3","#D8BB93","#303B46");
        Set("DeskSoft", "#EDF2F5", "#404D59", SystemColors.WindowBrush);
        Set("DeskSelected", "#CEDEE4", "#455A68", SystemColors.HighlightBrush);
        Set("DeskCellFocus", "#537C7E", "#A5BDD8", SystemColors.WindowTextBrush);
        resources["DeskSelectedCellFocus"] = contrast ? SystemColors.HighlightTextBrush : resources["DeskCellFocus"];
        Set("DeskSelectedText", "#153646", "#F6F7F8", SystemColors.HighlightTextBrush);
        Set("DeskPrimaryText", "#FFFFFF", "#FFFFFF", SystemColors.HighlightTextBrush);
        Set("DeskAlertInk", "#A1192B", "#FFB7BA", SystemColors.WindowTextBrush);
        Set("DeskAlertFill", "#FCE6E8", "#58313B", SystemColors.WindowBrush);
        Set("DeskCurrentInk", "#105D36", "#A0EDBD", SystemColors.WindowTextBrush);
        Set("DeskCurrentFill", "#DDF3E7", "#214B3C", SystemColors.WindowBrush);
        Set("DeskActivitySuccess", "#237748", "#82D6A3", SystemColors.WindowTextBrush);
        Set("DeskActivityFailure", "#B53535", "#FF9696", SystemColors.WindowTextBrush);
        Set("DeskBrandSecondaryText", "#D9E3E6", "#D5E0E6", SystemColors.WindowTextBrush);
        Set("DeskBrandHighlight", "#94ECE0", "#A2F2EA", SystemColors.HighlightTextBrush);
        Set("DeskRailResultSuccess", "#91E4AE", "#91E4AE", SystemColors.WindowTextBrush);
        Set("DeskRailResultFailure", "#FFB6B4", "#FFB6B4", SystemColors.WindowTextBrush);
        Set("DeskAmountText", "#146965", "#9BC8C3", SystemColors.WindowTextBrush);
        Set("DeskBrandText", "#F3F8F9", "#EEF0F2", SystemColors.WindowTextBrush);
        Set("DeskBrandLine", "#3DFFFFFF", "#495864", SystemColors.WindowTextBrush);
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
