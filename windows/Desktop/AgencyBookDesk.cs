using System.Windows;
using System.Windows.Controls;
using A=SalaryDesktop.Core;

namespace AnbarPayroll.Desktop;

public partial class MainWindow
{
    const string GroupAgencyName="تنفيذات مجمعة";
    sealed record AgencyPreviewLine(string Number,string Rank,string Name,string Amount,string Reference,bool Emphasis=false);

    void AgencyBookDesk(string revision,string month)
    {
        const string directorates="كل مديريات التنفيذ";
        var book=Choices(["كتاب مجموعة الرافدين","كتاب مجموعة الرشيد والمصارف الأخرى",directorates]);
        var portion=Choices(["الدفعة الشاملة"]);
        portion.IsEnabled=false;
        bool deferred=false,changingScope=false;
        string header="";
        var options=Column();
        var total=Text("",15,true);
        var list=GridViewWithAmounts([3], ("ت","Number",.45),("الرتبة","Rank",.85),("الاسم الكامل","Name",2.1),
            ("المبلغ","Amount",1.2),("رقم وتاريخ الإضبارة","Reference",1.4));
        list.CanUserSortColumns=false;
        var rowStyle=new Style(typeof(DataGridRow),(Style?)list.TryFindResource(typeof(DataGridRow)));
        rowStyle.Setters.Add(new Setter(Control.BackgroundProperty,new DynamicResourceExtension("DeskReviewSurface")));
        var emphasis=new DataTrigger{Binding=new System.Windows.Data.Binding(nameof(AgencyPreviewLine.Emphasis)),Value=true};
        emphasis.Setters.Add(new Setter(Control.FontWeightProperty,FontWeights.SemiBold));
        emphasis.Setters.Add(new Setter(Control.BackgroundProperty,new DynamicResourceExtension("DeskSoft")));
        rowStyle.Triggers.Add(emphasis);list.RowStyle=rowStyle;
        var selected=new HashSet<AgencyBookSection>();
        AgencyBookSection[] sections=[];
        string title="";
        AgencyBookSection[] Selection()=>sections.Where(selected.Contains).ToArray();
        Statement Report(){
            if(store.Active!=revision)
                throw new System.IO.InvalidDataException("تغيّرت بيانات الشهر. أعد فتح تنفيذات مجمعة.");
            return GroupAgencyReport.StatementFor(header,title,Selection());
        }
        var preview=ButtonFor("معاينة PDF",()=>Guard(()=>{
            new ReportWindow(Report()){Owner=this}.ShowDialog();
        }),FluentIcons.Eye,true);
        var excel=ButtonFor("تصدير Excel",()=>Guard(()=>{
            var report=Report();
            _=SaveFile(A.ReportSheet.FileName(title),"xlsx",report.ExcelBytes);
        }),FluentIcons.Document);
        excel.ToolTip="ملف Excel واحد، لكل جهة محددة ورقة مستقلة";
        PrintPreviewShortcut.Enable(preview);
        var toolbar=FilterBar(("المجموعة",book,1.45),("المصدر",portion,1),("",preview,0),("",excel,0));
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
        var loading=new DataLoadingState("جارٍ قراءة الجهات…");
        choicesArea.Children.Add(new ScrollViewer{Content=options,VerticalScrollBarVisibility=ScrollBarVisibility.Auto});
        choicesArea.Children.Add(loading);selector.Children.Add(choicesArea);
        split.Children.Add(Box(selector));
        Grid.SetColumn(list,1);split.Children.Add(list);
        root.Children.Add(split);CanvasArea.Children.Add(root);
        bool AllDirectorates()=>Equals(book.SelectedItem,directorates);
        void Refresh(){
            var included=Selection();
            list.Columns[4].Visibility=included.Any(s=>A.StandardReports.IsExecutionDirectorate(s.Title))
                ? Visibility.Visible : Visibility.Collapsed;
            var lines=new List<AgencyPreviewLine>();
            foreach(var s in included){
                lines.Add(new("","",s.Title,"","",true));
                bool showReference=A.StandardReports.IsExecutionDirectorate(s.Title);
                int i=0;
                foreach(var row in s.Rows)lines.Add(new((++i).ToString(),row.Rank,row.Name,row.Amount is {} value?Arabic.Money(value):"غير متوفر",showReference?row.Reference:""));
                lines.Add(new("","","مجموع الجهة",Arabic.Money(s.DetailTotal),"",true));
            }
            list.ItemsSource=lines;
            var label=AllDirectorates()?"المديريات المحددة":"الجهات المحددة";
            total.Text=$"{label}　{included.Length} من {sections.Length}　 ·　 مجموع المبالغ　{Arabic.Money(included.Sum(s=>s.Amount))}";
            excel.IsEnabled=preview.IsEnabled=included.Length>0 && included.All(s=>s.CanExport);
        }
        void SetScope(string[] choices,int index,bool enabled){
            changingScope=true;
            try{
                portion.ItemsSource=choices;
                portion.SelectedIndex=index;
                portion.IsEnabled=enabled;
            }finally{changingScope=false;}
        }
        int version=0;
        async Task ChangeBook(){
            int request=++version;
            bool Current()=>request==version && CanvasArea.Children.Contains(root);
            bool all=AllDirectorates();
            heading.Text=all?"المديريات المشمولة":"الجهات المشمولة";
            options.Children.Clear();sections=[];selected.Clear();Refresh();
            loading.Visibility=Visibility.Visible;
            portion.IsEnabled=false;
            try{
                AgencyBookSection[] result;
                if(all){
                    SetScope(["استقطاعات الشهر"],0,false);
                    title=$"{directorates} · {month}";
                    header=ReportHeader();
                    result=await Task.Run(()=>GroupAgencyReport.AllDirectorates(store,month));
                }else{
                    var group=book.SelectedIndex==0?A.TransferGroup.Rafidain:A.TransferGroup.OtherBanks;
                    var data=await LoadTransferMonth(revision,month);
                    if(!Current())return;
                    bool held=data.Batch!=null && deferred;
                    SetScope(data.Batch==null?["الدفعة الشاملة"]:["الدفعة الحالية بعد الفصل","الدفعة المؤجلة"],held?1:0,data.Batch!=null);
                    title=$"{GroupAgencyName} · {book.SelectedItem} · {portion.SelectedItem} · {month}";
                    header=A.ReportSheet.HeaderFor(data.Source);
                    result=await Task.Run(()=>GroupAgencyReport.Sections(data.Source,held?data.Batch!.Plan(true):data.Plan,group,data.Batch,held));
                }
                if(!Current())return;
                if(store.Active!=revision)throw new System.IO.InvalidDataException("تغيّرت بيانات الشهر. أعد فتح تنفيذات مجمعة.");
                sections=result;options.Children.Clear();
                foreach(var s in sections){
                    selected.Add(s);
                    var label=Column(Text(s.Title,14,true),Text($"عدد القيود　{s.Rows.Length}　 ·　 {Arabic.Money(s.Amount)}",13));
                    if(!s.CanExport)label.Children.Add(Text(all?"راجع قيود الاستقطاع التي بلا مبلغ":
                        $"راجع القيود · مجموع الأسماء {Arabic.Money(s.DetailTotal)} · الفرق عن الكتاب {Arabic.Money(s.Amount-s.DetailTotal)}",13,true));
                    var check=new CheckBox{Content=label,IsChecked=true,Margin=new Thickness(3,6,3,6)};
                    System.Windows.Automation.AutomationProperties.SetName(check,s.Title);
                    check.Click+=(_,_)=>{
                        if(check.IsChecked==true)selected.Add(s);else selected.Remove(s);
                        Refresh();
                    };
                    options.Children.Add(check);
                }
                if(sections.Length==0)options.Children.Add(Text(all?"لا توجد استقطاعات لمديريات التنفيذ في هذا الشهر.":"لا توجد جهات تنفيذ ضمن هذا الكتاب للدفعة المختارة."));
                Refresh();
            }catch(Exception ex){
                if(!Current())return;
                options.Children.Clear();options.Children.Add(Text(ex.Message));excel.IsEnabled=preview.IsEnabled=false;
            }finally{if(request==version)loading.Visibility=Visibility.Collapsed;}
        }
        book.SelectionChanged+=async (_,_)=>await ChangeBook();
        portion.SelectionChanged+=async (_,_)=>{
            if(changingScope || AllDirectorates())return;
            deferred=portion.SelectedIndex==1;
            await ChangeBook();
        };
        _=ChangeBook();
    }
}
