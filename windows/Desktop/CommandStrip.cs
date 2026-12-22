using System.Windows;
using System.Windows.Controls;
using System.Windows.Automation;
using System.Windows.Input;

namespace AnbarPayroll.Desktop;

// Keep the original controls in the focus tree. Only change their presentation when
// their measured extent exceeds the viewport (including larger fonts and DPI settings).
public sealed class CommandStrip : ScrollViewer
{
    readonly List<Action> restore=[];
    double fullWidth;
    public CommandStrip()
    {
        HorizontalScrollBarVisibility=ScrollBarVisibility.Auto;
        VerticalScrollBarVisibility=ScrollBarVisibility.Disabled;
        HorizontalContentAlignment=HorizontalAlignment.Stretch;
        VerticalContentAlignment=VerticalAlignment.Center;
        Focusable=false;
        PanningMode=PanningMode.HorizontalOnly;
        ScrollChanged+=(_,e)=>{
            if(e.OriginalSource!=this || ViewportWidth<=0)return;
            if(fullWidth>0 && ViewportWidth>=fullWidth){
                ResetCaptions();
            }else if(fullWidth==0 && ExtentWidth>ViewportWidth+1){
                fullWidth=ExtentWidth;
                foreach(var button in Buttons(Content))Compact(button);
            }
        };
        Unloaded+=(_,_)=>ResetCaptions();
    }

    internal static IEnumerable<Button> Buttons(object? node)
    {
        if(node is Button button)yield return button;
        else if(node is Border border){
            foreach(var child in Buttons(border.Child))yield return child;
        }else if(node is Panel panel){
            foreach(UIElement item in panel.Children)
                foreach(var child in Buttons(item))yield return child;
        }
    }

    internal void ResetCaptions()
    {
        foreach(var reset in restore)reset();
        restore.Clear();
        fullWidth=0;
    }

    void Compact(Button button)
    {
        var caption=button.Content switch{
            TextBlock t=>t,
            Panel panel=>panel.Children.OfType<TextBlock>().LastOrDefault(),
            _=>null
        };
        if(caption==null)return;
        var padding=button.Padding;
        if(padding.Left>6 || padding.Right>6){
            button.SetCurrentValue(PaddingProperty,new Thickness(6,padding.Top,6,padding.Bottom));
            restore.Add(()=>button.SetCurrentValue(PaddingProperty,padding));
        }
        var title=caption.Text;
        string shorter=title switch{
            "الدفعة الشاملة"=>"الشاملة","الدفعات المؤجلة"=>"المؤجلة","إعادة المبالغ"=>"الإعادة",
            "تأجيل استقطاعات العقود"=>"تأجيل العقود","الكتب المرتبطة"=>"الكتب",
            "كشف حساب البنك"=>"كشف البنك","مطابقة كشف المصرف"=>"المطابقة",
            "معاينة الكشف"=>"معاينة","مصدر المبلغ"=>"المصدر",
            "معاينة القائمة"=>"معاينة","مسودة جديدة"=>"مسودة",
            "تصدير Excel"=>"Excel","تصدير ملفات CSV"=>"تصدير CSV","استيراد Excel"=>"استيراد",
            "تعديل القيد والصرف"=>"تعديل القيد","إزالة الارتباط"=>"فك الربط",
            "صرف كامل المتبقي لكل الأشهر"=>"صرف المتبقي للكل","المنتسبون حسب مبلغ الاستقطاع"=>"حسب المبلغ",
            "حسابات الدفعة"=>"الحسابات","الملفات المعتمدة"=>"الملفات","تسوية الضمان"=>"التسوية",
            "إضافة منتسب"=>"إضافة","تحديث الفهرس"=>"تحديث","إعدادات الكشف"=>"الإعدادات",
            _=>title
        };
        if(shorter==title || caption.GetBindingExpression(TextBlock.TextProperty)!=null)return;
        if(button.ToolTip==null)button.ToolTip=title;
        if(string.IsNullOrEmpty(AutomationProperties.GetName(button)))AutomationProperties.SetName(button,title);
        caption.Text=shorter;
        restore.Add(()=>{if(caption.Text==shorter)caption.Text=title;});
    }

    protected override void OnMouseWheel(MouseWheelEventArgs e)
    {
        if(e.Handled || ScrollableWidth<=0)return;
        var next=Math.Clamp(HorizontalOffset-e.Delta,0,ScrollableWidth);
        if(Math.Abs(next-HorizontalOffset)<.5)return;
        ScrollToHorizontalOffset(next);
        e.Handled=true;
    }
}

public partial class MainWindow
{
    static CommandStrip CommandRow(params UIElement[] items)
    {
        var row=new StackPanel{Orientation=Orientation.Horizontal};
        foreach(var item in items)row.Children.Add(item);
        return new CommandStrip{Content=row};
    }
}
