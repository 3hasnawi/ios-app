using System.IO;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Automation;
using A=SalaryDesktop.Core;

namespace AnbarPayroll.Desktop;

public partial class MainWindow
{
    static string ImportFailure(Exception error)=>error switch{
        UnauthorizedAccessException=>"تعذّرت قراءة الملف. تحقق من صلاحية الوصول إليه.",
        IOException=>"تعذّر الوصول إلى الملف. أغلقه في Excel وتأكد من توفره على الجهاز.",
        InvalidDataException when error.Message.Any(c=>c is >= 'ء' and <= 'ي')=>error.Message,
        _=>"تعذّرت قراءة محتوى الملف. تحقق من سلامته ومن حفظه بالصيغة الصحيحة."
    };

    async Task<A.PayrollImportPreview?> ReviewPayrollFile(string file,ImportData detected)
    {
        var dialog=new ActionWindow{Title="استيراد ملف Excel",Owner=this,ShowInTaskbar=false,FlowDirection=FlowDirection.RightToLeft,
            WindowStartupLocation=WindowStartupLocation.CenterOwner,Width=Math.Min(490,SystemParameters.WorkArea.Width),
            SizeToContent=SizeToContent.Height,MaxHeight=SystemParameters.WorkArea.Height*.9};
        var today=A.BankReconciliation.BaghdadDay(DateTimeOffset.UtcNow);
        var period=Arabic.Period(Path.GetFileNameWithoutExtension(file),today.Year);
        var month=Choices(Arabic.Months);
        month.SelectedIndex=period%100-1;
        var year=new ComboBox{ItemsSource=Enumerable.Range(1900,301),SelectedItem=period>0?period/100:today.Year};
        const ImportData both=ImportData.Salaries|ImportData.Deductions;
        var available=detected==both?new[]{both,ImportData.Salaries,ImportData.Deductions}:new[]{detected};
        string Title(ImportData part)=>part switch{ImportData.Salaries=>"الرواتب فقط",ImportData.Deductions=>"الاستقطاعات فقط",_=>"الرواتب والاستقطاعات معاً"};
        var type=Choices(available.Select(Title));
        var fileLabel=new TextBlock{Text=Path.GetFileName(file),TextWrapping=TextWrapping.Wrap,FontWeight=FontWeights.SemiBold};
        fileLabel.SetResourceReference(TextBlock.FontSizeProperty,Appearance.FontKey(16));
        var missingMonth=Text("تعذّر تحديد الشهر من اسم الملف. اختر شهر البيانات.",13);
        var inputs=Column(fileLabel,Bar(Labeled("الشهر",month,185),Labeled("السنة",year,130)),missingMonth);
        inputs.Children.Add(available.Length>1?Labeled("البيانات المراد استيرادها",type,323):Text("محتوى الملف · "+Title(detected)));
        var feedback=Column();
        AutomationProperties.SetLiveSetting(feedback,AutomationLiveSetting.Polite);

        A.PayrollImportPreview? preview=null;
        var completion=new TaskCompletionSource<A.PayrollImportPreview?>(TaskCreationOptions.RunContinuationsAsynchronously);
        bool approved=false;
        var save=ButtonFor("استيراد",()=>{approved=true;dialog.Close();},FluentIcons.DocumentArrowDown,true);
        Button review=null!;
        review=ButtonFor("مراجعة الاستيراد",()=>_=Review(),FluentIcons.Eye,true);
        var cancel=ButtonFor("إلغاء",()=>dialog.Close());
        dialog.PreviewKeyDown+=(_,e)=>{if(e.Key==System.Windows.Input.Key.Escape){e.Handled=true;dialog.Close();}};

        void Reset(){
            preview=null;
            feedback.Children.Clear();
            missingMonth.Visibility=month.SelectedIndex<0?Visibility.Visible:Visibility.Collapsed;
            review.IsEnabled=month.SelectedIndex>=0;
            save.IsDefault=false;review.IsDefault=true;
            review.Visibility=Visibility.Visible;
            save.Visibility=Visibility.Collapsed;
        }
        async Task Review(){
            var key=(int)year.SelectedItem*100+month.SelectedIndex+1;
            var label=months.FirstOrDefault(m=>m.Key==key)?.Name??(Arabic.Months[key%100-1]+" "+key/100);
            var parts=available[type.SelectedIndex];
            inputs.IsEnabled=false;
            review.IsEnabled=false;
            feedback.Children.Clear();
            feedback.Children.Add(new DataLoadingState("جارٍ فحص البيانات…"));
            try{
                var result=await InspectImport(()=>store.PreviewExcel(file,label,parts));
                if(!dialog.IsVisible)return;
                var counts=new List<string>();
                if(result.Employees.Count>0)counts.Add($"{result.Employees.Count:N0} راتب");
                if(result.Deductions.Count>0)counts.Add($"{result.Deductions.Count:N0} استقطاع");
                string impact=parts switch{
                    ImportData.Salaries=>"تُستبدل رواتب الشهر المحدد وتبقى استقطاعاته محفوظة.",
                    ImportData.Deductions=>"تُستبدل استقطاعات الشهر المحدد وتبقى رواتبه محفوظة.",
                    _=>"تُستبدل رواتب الشهر المحدد واستقطاعاته."
                };
                if(parts.HasFlag(ImportData.Salaries))impact+=$" يحتفظ التطبيق برواتب أحدث {Arabic.Eastern(Store.PayrollMonthLimit.ToString())} شهراً.";
                feedback.Children.Clear();
                feedback.Children.Add(Box(Column(Bar(Glyph(FluentIcons.Checkmark,besideText:true),Text(label+" · "+string.Join(" · ",counts),15,true)),Text(impact,14))));
                preview=result;
                review.IsDefault=false;save.IsDefault=true;
                review.Visibility=Visibility.Collapsed;
                save.Visibility=Visibility.Visible;
                save.Focus();
            }catch(Exception error){
                if(!dialog.IsVisible)return;
                feedback.Children.Clear();
                var icon=Glyph(FluentIcons.Warning,besideText:true);
                icon.SetResourceReference(Control.ForegroundProperty,"SystemFillColorCautionBrush");
                feedback.Children.Add(Box(Column(Bar(icon,Text("تعذّر استيراد البيانات المحددة",15,true)),Text(ImportFailure(error),14))));
                review.IsEnabled=true;
            }finally{inputs.IsEnabled=true;}
        }

        month.SelectionChanged+=(_,_)=>Reset();
        year.SelectionChanged+=(_,_)=>Reset();
        type.SelectionChanged+=(_,_)=>Reset();
        Reset();
        var layout=new DockPanel{Margin=new Thickness(16)};
        var actions=Bar(review,save,cancel);
        DockPanel.SetDock(actions,Dock.Bottom);
        layout.Children.Add(actions);
        var heading=Bar(Glyph(FluentIcons.DocumentArrowDown,besideText:true),Text("استيراد ملف Excel",19,true));
        layout.Children.Add(new ScrollViewer{Content=Column(heading,Box(inputs),feedback),VerticalScrollBarVisibility=ScrollBarVisibility.Auto});
        dialog.Content=layout;
        dialog.Closed+=(_,_)=>completion.TrySetResult(approved?preview:null);
        dialog.Show();
        return await completion.Task;
    }
}
