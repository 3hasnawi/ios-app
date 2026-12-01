using System.Globalization;
using System.IO;
using System.Text.Json;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Data;
using A=SalaryDesktop.Core;

namespace AnbarPayroll.Desktop;

internal sealed record Appearance(int Level=0,bool Hindi=false,string Theme="system")
{
    const string FileName="appearance.json";

    public static Appearance Read(string root)
    {
        try { var saved=JsonSerializer.Deserialize<Appearance>(File.ReadAllText(Path.Combine(root,FileName)));return saved is {Level:>=0 and <=4}?saved:new(); }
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
#pragma warning disable WPF0001 // WPF exposes the native Fluent theme selection through this API.
        var mode=Theme switch{"dark"=>ThemeMode.Dark,"light"=>ThemeMode.Light,_=>ThemeMode.System};
        if(Application.Current.ThemeMode!=mode)Application.Current.ThemeMode=mode;
#pragma warning restore WPF0001
        DeskPalette.Select(Theme);
        double scale=1+Level*.05;
        var resources=Application.Current.Resources;
        for(int half=20;half<=64;half++){
            double size=half*.5;
            resources[FontKey(size)]=size*scale;
        }
        resources["TableRowHeight"]=34*scale;
        resources["TableHeaderHeight"]=38*scale;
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
        var sizes=Choices(["عادي (100٪)","105٪","110٪","115٪","120٪"]);
        sizes.SelectedIndex=appearance.Level;
        string[] themes=["system","light","dark"];
        var theme=Choices(["حسب النظام","فاتح","داكن"]);
        theme.SelectedIndex=Math.Max(0,Array.IndexOf(themes,appearance.Theme));
        var numbers=new ComboBox{ItemsSource=new[]{"إنجليزية (123)","هندية (١٢٣)"},SelectedIndex=appearance.Hindi?1:0,
            ItemTemplate=(DataTemplate)FindResource("NumeralExamples")};
        var sample=Text("مثال　12,500 دينار",16,true);
        void Change(){
            var next=new Appearance(sizes.SelectedIndex,numbers.SelectedIndex==1,themes[theme.SelectedIndex]);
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
        var fields=new System.Windows.Controls.Primitives.UniformGrid{Columns=3,Rows=1};
        foreach(var field in new[]{BatchField("ثيم الواجهة",theme),BatchField("حجم خط المحتوى",sizes),BatchField("شكل أرقام الواجهة",numbers)}){
            field.Margin=new Thickness(2,0,2,0);fields.Children.Add(field);
        }
        if(dialog!=null)fields.SizeChanged+=(_,_)=>{
            bool narrow=fields.ActualWidth<400;
            fields.Columns=narrow?1:3;fields.Rows=narrow?3:1;
        };
        var example=new Border{Child=sample,Padding=new Thickness(8,3,8,3),Margin=new Thickness(2,6,2,0),CornerRadius=new CornerRadius(4)};
        example.SetResourceReference(Border.BackgroundProperty,"SystemFillColorSuccessBackgroundBrush");
        return SettingsCard("المظهر والأرقام",FluentIcons.Color,fields,example);
    }
}
