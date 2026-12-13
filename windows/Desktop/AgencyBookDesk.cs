using System.Windows;
using System.Windows.Controls;
using A=SalaryDesktop.Core;

namespace AnbarPayroll.Desktop;

public partial class MainWindow
{
    const string GroupAgencyName="تنفيذات مجمعة";
    sealed record AgencyPreviewLine(string Number,string Rank,string Name,string Amount,string Reference,bool Emphasis=false);

    void AgencyBookDesk(TransferMonth data)
    {
        var book=Choices(["كتاب مجموعة الرافدين","كتاب مجموعة الرشيد والمصارف الأخرى"]);
        var portion=Choices(data.Batch==null?["الدفعة الشاملة"]:new[]{"الدفعة الحالية بعد الفصل","الدفعة المؤجلة"});
        portion.IsEnabled=data.Batch!=null;
        var options=Column();
        var total=Text("",15,true);
        var list=GridViewWithAmounts([3], ("ت","Number",.45),("الرتبة","Rank",.85),("الاسم الكامل","Name",2.1),
            ("المبلغ","Amount",1.2),("رقم وتاريخ الإضبارة","Reference",1.4));
        list.CanUserSortColumns=false;
        var rowStyle=new Style(typeof(DataGridRow),(Style?)list.TryFindResource(typeof(DataGridRow)));
        var emphasis=new DataTrigger{Binding=new System.Windows.Data.Binding(nameof(AgencyPreviewLine.Emphasis)),Value=true};
        emphasis.Setters.Add(new Setter(Control.FontWeightProperty,FontWeights.SemiBold));
        rowStyle.Triggers.Add(emphasis);list.RowStyle=rowStyle;
        var selected=new HashSet<string>();
        AgencyBookSection[] sections=[];
        string title="";
        AgencyBookSection[] Selection()=>sections.Where(s=>selected.Contains(s.Entry.Id)).ToArray();
        var preview=ButtonFor("معاينة PDF",()=>Guard(()=>{
            var report=GroupAgencyReport.StatementFor(A.ReportSheet.HeaderFor(data.Source),title,Selection());
            new ReportWindow(report){Owner=this}.ShowDialog();
        }),FluentIcons.Eye,true);
        PrintPreviewShortcut.Enable(preview);
        var toolbar=FilterBar(("كتاب المجموعة",book,1.45),("الدفعة",portion,1),("",preview,0));
        var root=new DockPanel();
        DockPanel.SetDock(toolbar,Dock.Top);root.Children.Add(toolbar);
        root.Children.Add(new SectionDivider());
        var footer=Box(total);
        DockPanel.SetDock(footer,Dock.Bottom);root.Children.Add(footer);
        var split=new Grid();
        split.ColumnDefinitions.Add(new(){Width=new GridLength(1,GridUnitType.Star)});
        split.ColumnDefinitions.Add(new(){Width=new GridLength(2.2,GridUnitType.Star)});
        var selector=new DockPanel();
        var heading=Text("الجهات المشمولة",16,true);
        DockPanel.SetDock(heading,Dock.Top);selector.Children.Add(heading);
        var choicesArea=new Grid();
        var loading=new DataLoadingState("جارٍ قراءة جهات الكتاب…");
        choicesArea.Children.Add(new ScrollViewer{Content=options,VerticalScrollBarVisibility=ScrollBarVisibility.Auto});
        choicesArea.Children.Add(loading);selector.Children.Add(choicesArea);
        split.Children.Add(Box(selector));
        Grid.SetColumn(list,1);split.Children.Add(list);
        root.Children.Add(split);CanvasArea.Children.Add(root);
        void Refresh(){
            var included=Selection();
            list.Columns[4].Visibility=included.Any(s=>A.StandardReports.IsExecutionDirectorate(s.Entry.Title))
                ? Visibility.Visible : Visibility.Collapsed;
            var lines=new List<AgencyPreviewLine>();
            foreach(var s in included){
                lines.Add(new("","",s.Entry.Title,"","",true));
                bool showReference=A.StandardReports.IsExecutionDirectorate(s.Entry.Title);
                int i=0;
                foreach(var row in s.Rows)lines.Add(new((++i).ToString(),row.Rank,row.Name,row.Amount is {} value?Arabic.Money(value):"غير متوفر",showReference?row.Reference:""));
                lines.Add(new("","","مجموع الجهة",Arabic.Money(s.DetailTotal),"",true));
            }
            list.ItemsSource=lines;
            total.Text=$"الجهات المحددة　{included.Length} من {sections.Length}　 ·　 مجموع مبالغ الكتاب المحددة　{Arabic.Money(included.Sum(s=>s.Entry.Amount))}";
            preview.IsEnabled=included.Length>0 && included.All(s=>s.MatchesBook);
        }
        int version=0;
        async Task ChangeBook(){
            int request=++version;
            bool deferred=portion.SelectedIndex==1;
            var group=book.SelectedIndex==0?A.TransferGroup.Rafidain:A.TransferGroup.OtherBanks;
            title=$"{GroupAgencyName} · {book.SelectedItem} · {portion.SelectedItem} · {data.Plan.Month}";
            options.Children.Clear();sections=[];selected.Clear();Refresh();
            loading.Visibility=Visibility.Visible;
            try{
                var result=await Task.Run(()=>GroupAgencyReport.Sections(data.Source,deferred?data.Batch!.Plan(true):data.Plan,group,data.Batch,deferred));
                if(request!=version || !CanvasArea.Children.Contains(root))return;
                sections=result;options.Children.Clear();
                foreach(var s in sections){
                    selected.Add(s.Entry.Id);
                    var label=Column(Text(s.Entry.Title,14,true),Text($"عدد القيود　{s.Rows.Length}　 ·　 {Arabic.Money(s.Entry.Amount)}",13));
                    if(!s.MatchesBook)label.Children.Add(Text($"راجع القيود · مجموع الأسماء {Arabic.Money(s.DetailTotal)} · الفرق عن الكتاب {Arabic.Money(s.Entry.Amount-s.DetailTotal)}",13,true));
                    var check=new CheckBox{Content=label,IsChecked=true,Margin=new Thickness(3,6,3,6)};
                    System.Windows.Automation.AutomationProperties.SetName(check,s.Entry.Title);
                    check.Click+=(_,_)=>{
                        if(check.IsChecked==true)selected.Add(s.Entry.Id);else selected.Remove(s.Entry.Id);
                        Refresh();
                    };
                    options.Children.Add(check);
                }
                if(sections.Length==0)options.Children.Add(Text("لا توجد جهات تنفيذ ضمن هذا الكتاب للدفعة المختارة."));
                Refresh();
            }catch(Exception ex){
                if(request!=version || !CanvasArea.Children.Contains(root))return;
                options.Children.Clear();options.Children.Add(Text(ex.Message));preview.IsEnabled=false;
            }finally{if(request==version)loading.Visibility=Visibility.Collapsed;}
        }
        book.SelectionChanged+=async (_,_)=>await ChangeBook();
        portion.SelectionChanged+=async (_,_)=>await ChangeBook();
        _=ChangeBook();
    }
}
