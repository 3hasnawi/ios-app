using System.Globalization;
using System.IO;
using System.Text.Json;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Data;
using System.Windows.Media;
using A=SalaryDesktop.Core;

namespace AnbarPayroll.Desktop;

internal sealed record Appearance(int Level=0,bool Hindi=false,string Theme="system", string InterfaceFont="IBM Plex Sans Arabic")
{
    const string FileName="appearance.json";
    internal const int MinLevel=-4, MaxLevel=4;
    internal static bool ValidLevel(int level)=>level is >= MinLevel and <= MaxLevel;
    // تصغير الخط لا يصغّر مساحة النقر أو يقتطع أزرار صفوف الجداول.
    internal double LayoutScale=>1+Math.Max(0,Level)*.05;

    internal const string Plex="IBM Plex Sans Arabic", Segoe="Segoe UI", Tahoma="Tahoma", Arial="Arial", Noto="Noto Sans Arabic", Sf="SF Arabic";
    internal static readonly string[] FontChoices=[Plex,Segoe,Tahoma,Arial,Noto,Sf];
    static readonly Lazy<FontFamily?> installedSfArabic = new(() => {
        var families = Fonts.SystemFontFamilies;
        foreach (string name in new[] { "SF Arabic", "SF Arabic Text", "SF Arabic Display" }) {
            var match = families.FirstOrDefault(family =>
                family.Source.Equals(name, StringComparison.OrdinalIgnoreCase) ||
                family.FamilyNames.Values.Contains(name, StringComparer.OrdinalIgnoreCase));
            if (match != null) return match;
        }
        return null;
    });
    internal static FontFamily? InstalledSfArabic => installedSfArabic.Value;

    public static Appearance Read(string root)
    {
        try { var saved=JsonSerializer.Deserialize<Appearance>(File.ReadAllText(Path.Combine(root,FileName)));return saved!=null && ValidLevel(saved.Level)?saved:new(); }
        catch(Exception ex) when(ex is IOException or JsonException or UnauthorizedAccessException){return new();}
    }

    public void Save(string root)
    {
        Directory.CreateDirectory(root);
        A.ReportFiles.Save(JsonSerializer.SerializeToUtf8Bytes(this),Path.Combine(root,FileName),".json");
    }

    public void Apply()
    {
        DisplayNumerals.Hindi=Hindi;
        ApplyTheme();
        double scale=(100+5*Level)/100d;
        var resources=Application.Current.Resources;
        InterfaceTypography.Current.Select(InterfaceFont);
        for(int half=20;half<=64;half++){
            double size=half*.5;
            resources[FontKey(size)]=size*scale;
        }
        resources["TableRowHeight"]=34*LayoutScale;
        resources["TableHeaderHeight"]=38*LayoutScale;
    }

    internal void ApplyTheme()
    {
#pragma warning disable WPF0001 // WPF exposes the native Fluent theme selection through this API.
        var mode=Theme switch{"dark"=>ThemeMode.Dark,"light"=>ThemeMode.Light,_=>ThemeMode.System};
        if(Application.Current.ThemeMode!=mode)Application.Current.ThemeMode=mode;
#pragma warning restore WPF0001
        DeskPalette.Select(Theme);
    }

    public static void InputDigits(object sender,TextChangedEventArgs e)
    {
        if(sender is not TextBox field || !ReferenceEquals(e.OriginalSource,field))return;
        var value=field.Text;
        bool numeric=value.Length>0 && value.All(c=>char.IsDigit(c)||"/.,: -٬٫".Contains(c));
        bool localAccount=value.Length==15 && value.All(char.IsDigit);
        bool hindi=DisplayNumerals.Hindi && numeric && !localAccount;
        System.Windows.Media.NumberSubstitution.SetCultureSource(field,System.Windows.Media.NumberCultureSource.Override);
        System.Windows.Media.NumberSubstitution.SetCultureOverride(field,CultureInfo.GetCultureInfo(hindi?"ar-EG":"en-US"));
        System.Windows.Media.NumberSubstitution.SetSubstitution(field,hindi?System.Windows.Media.NumberSubstitutionMethod.NativeNational:System.Windows.Media.NumberSubstitutionMethod.European);
    }

    public static string FontKey(double size)=>"UiFont"+size.ToString("0.#",CultureInfo.InvariantCulture);
}

public sealed class DisplayNumberConverter:IValueConverter
{
    public object Convert(object value,Type targetType,object parameter,CultureInfo culture)=>DisplayNumerals.Format(value?.ToString()??"");
    public object ConvertBack(object value,Type targetType,object parameter,CultureInfo culture)=>Binding.DoNothing;
}

public sealed class DisplayText:TextBlock
{
    static DisplayText()=>TextProperty.OverrideMetadata(typeof(DisplayText),new FrameworkPropertyMetadata("",null,(_,raw)=>DisplayNumerals.Format((string?)raw??"")));
}

public partial class MainWindow
{
    Appearance appearance=new();

    static void RefreshDisplayedNumbers(DependencyObject visual)
    {
        if(visual is TextBlock label){
            label.GetBindingExpression(TextBlock.TextProperty)?.UpdateTarget();
            label.CoerceValue(TextBlock.TextProperty);
        }
        for(int i=0;i<System.Windows.Media.VisualTreeHelper.GetChildrenCount(visual);i++)
            RefreshDisplayedNumbers(System.Windows.Media.VisualTreeHelper.GetChild(visual,i));
    }

    Border AppearanceSettings(Window? dialog=null)
    {
        var sizes=Choices(Enumerable.Range(Appearance.MinLevel,Appearance.MaxLevel-Appearance.MinLevel+1)
            .Select(level=>level==0?"عادي (100٪)":$"{100+5*level}٪"));
        sizes.SelectedIndex=appearance.Level-Appearance.MinLevel;
        string[] themes=["system","light","dark"];
        var theme=Choices(["حسب النظام","فاتح","داكن"]);
        theme.SelectedIndex=Math.Max(0,Array.IndexOf(themes,appearance.Theme));
        var numbers=new ComboBox{ItemsSource=new[]{"إنجليزية (123)","هندية (١٢٣)"},SelectedIndex=appearance.Hindi?1:0,
            ItemTemplate=(DataTemplate)FindResource("NumeralExamples")};
        bool sfAvailable = Appearance.InstalledSfArabic != null;
        var font = new ComboBox();
        foreach(string name in Appearance.FontChoices){
            bool available=name!=Appearance.Sf || sfAvailable;
            font.Items.Add(new ComboBoxItem{Tag=name,Content=available?name:name+" · غير مثبّت",IsEnabled=available});
        }
        string selectedFont=appearance.InterfaceFont==Appearance.Sf && !sfAvailable?Appearance.Plex:appearance.InterfaceFont;
        font.SelectedIndex=Math.Max(0,Array.IndexOf(Appearance.FontChoices,selectedFont));
        var sample=Text("مثال　12,500 دينار",16,true);
        void Change(bool fontChanged=false){
            if(sizes.SelectedIndex<0)return;
            var next=new Appearance(sizes.SelectedIndex+Appearance.MinLevel,numbers.SelectedIndex==1,themes[theme.SelectedIndex],
                fontChanged ? (string)((ComboBoxItem)font.SelectedItem).Tag : appearance.InterfaceFont);
            try{
                bool numbersChanged=appearance.Hindi!=next.Hindi;
                SaveAppearance(next);appearance=next;appearance.Apply();
                sample.CoerceValue(TextBlock.TextProperty);
                var wasInitializing=initializing;
                initializing=true;
                try{Period.Items.Refresh();}finally{initializing=wasInitializing;}
                if(Period.Template?.FindName("SelectedContent",Period) is ContentPresenter selected &&
                    System.Windows.Media.VisualTreeHelper.GetChildrenCount(selected)>0 &&
                    System.Windows.Media.VisualTreeHelper.GetChild(selected,0) is TextBlock month)
                    month.GetBindingExpression(TextBlock.TextProperty)?.UpdateTarget();
                if(dialog==null){compactSettingsSection=1;ShowPage("الإعدادات");}
                else if(numbersChanged){RefreshDisplayedNumbers(this);RefreshDisplayedNumbers(dialog);}
            }catch(Exception ex){Error(ex);}
        }
        theme.SelectionChanged+=(_,_)=>Change();sizes.SelectionChanged+=(_,_)=>Change();numbers.SelectionChanged+=(_,_)=>Change();
        font.SelectionChanged+=(_,_)=>Change(true);
        var fields=new System.Windows.Controls.Primitives.UniformGrid{Columns=2};
        foreach(var field in new[]{BatchField("ثيم الواجهة",theme),BatchField("خط الواجهة",font),BatchField("حجم خط المحتوى",sizes),BatchField("شكل أرقام الواجهة",numbers)}){
            field.Margin=new Thickness(2,0,2,0);fields.Children.Add(field);
        }
        fields.SizeChanged+=(_,_)=>{
            // Leave room for the full family name, the arrow and both field insets.
            double fieldWidth=204*appearance.LayoutScale;
            fields.Columns=fields.ActualWidth>=4*fieldWidth?4:fields.ActualWidth>=2*fieldWidth?2:1;
        };
        var example=new Border{Child=sample,Padding=new Thickness(8,3,8,3),Margin=new Thickness(2,6,2,0),CornerRadius=new CornerRadius(4)};
        example.SetResourceReference(Border.BackgroundProperty,"SystemFillColorSuccessBackgroundBrush");
        if(sfAvailable)return SettingsCard(dialog!=null,"المظهر والأرقام",FluentIcons.Color,fields,example);
        var install=ButtonFor("خطوط ويندوز",()=>{
            try{
                using var process=System.Diagnostics.Process.Start(new System.Diagnostics.ProcessStartInfo("ms-settings:fonts"){UseShellExecute=true});
            }catch(System.ComponentModel.Win32Exception ex){Error(ex);}
        },FluentIcons.Settings);
        install.ToolTip="ثبّت ملف الخط في ويندوز ثم أعد فتح محاسبي.";
        var footer=new DockPanel{Margin=new Thickness(0,3,0,0)};
        DockPanel.SetDock(install,Dock.Left);
        footer.Children.Add(install);
        footer.Children.Add(example);
        return SettingsCard(dialog!=null,"المظهر والأرقام",FluentIcons.Color,fields,footer);
    }
}
