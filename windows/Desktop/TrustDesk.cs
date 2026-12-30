using System.Globalization;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Data;
using System.Windows.Input;
using System.Windows.Media;
using A=SalaryDesktop.Core;

namespace AnbarPayroll.Desktop;

public partial class MainWindow
{
    sealed class TrustLine
    {
        public A.SalaryTrustEntry Entry {get;}
        public string Key {get;}
        public string Title {get;}
        public string Detail {get;}
        public string Hint {get;}
        public long PaidValue {get;}
        public long Due {get;}
        public long ReviewValue {get;}
        public int ReviewCount {get;}
        public string Amount {get;}
        public string Paid {get;}
        public string Remaining {get;}
        public string CompactPaid=>Paid=="—"?"":"المصروف "+Paid;
        public string Tone=>ReviewCount>0?"Review":Due==0?"Paid":PaidValue>0?"Partial":"Unpaid";
        public string Status {get;}
        public bool Payable=>Due>0;
        public string Payment {get;set;}="";

        public TrustLine(IReadOnlyList<A.SalaryTrustEntry> items,bool month=false){
            Entry=items[0];Key=A.PersonProfiles.Key(Entry.Name);
            Title=month?A.SalaryTrust.MonthLabel(Entry.Year,Entry.Month):Entry.Name;
            Detail=month?string.Join(" · ",new[]{Entry.ImportedStatus,A.SalaryTrust.PaymentDates(Entry),Entry.CaseStatus,Entry.Note}
                .Where(x=>!string.IsNullOrWhiteSpace(x)).Distinct()):items.Count+" شهر";
            ReviewCount=items.Count(e=>e.ReviewPending||e.CashDetached==true);
            ReviewValue=items.Where(e=>e.ReviewPending).Sum(e=>e.Amount);
            PaidValue=items.Where(e=>!e.ReviewPending).Sum(A.SalaryTrust.Paid);
            Due=A.SalaryTrust.Outstanding(items);
            Amount=Arabic.Money(items.Sum(e=>e.Amount));
            bool unknown=items.All(e=>e.ReviewPending);
            Paid=unknown?"—":Arabic.Money(PaidValue);
            Remaining=unknown?"—":Arabic.Money(Due);
            Status=month && Entry.CashDetached==true?"خارج الرصيد":unknown?"للمراجعة":ReviewCount>0?"مراجعة جزئية":Due==0?"مصروف":PaidValue>0?"مصروف جزئياً":"غير مصروف";
            Hint=string.Join("\n",new[]{Title,Detail,ReviewCount>0?"غير محتسب في الرصيد · "+Arabic.Money(ReviewValue)+" د.ع":""}.Where(x=>x.Length>0));
        }
    }

    static DataGrid TrustGrid(bool months){
        var grid=GridViewWithAmounts([0,1,2],("الاستحقاق","Amount",1),("المصروف","Paid",1),("المتبقي","Remaining",1));
        grid.SelectionMode=DataGridSelectionMode.Extended;grid.SelectionUnit=DataGridSelectionUnit.FullRow;
        grid.RowHeight=double.NaN;grid.MinRowHeight=48;grid.BorderThickness=new Thickness(0);
        grid.CanUserReorderColumns=false;grid.Tag=Visibility.Collapsed;
        AutomationProperties.SetName(grid,months?"أشهر المنتسب":"دفتر الأمانات");
        var header=new Style(typeof(DataGridColumnHeader),grid.ColumnHeaderStyle??(Style)grid.FindResource(typeof(DataGridColumnHeader)));
        header.Setters.Add(new Setter(HorizontalContentAlignmentProperty,HorizontalAlignment.Center));
        header.Setters.Add(new Setter(Control.ForegroundProperty,new DynamicResourceExtension("DeskDim")));
        grid.ColumnHeaderStyle=header;
        var amountStyle=new Style(typeof(TextBlock),(Style)grid.FindResource("GridAmountText"));
        amountStyle.Setters.Add(new Setter(TextBlock.TextAlignmentProperty,TextAlignment.Center));
        amountStyle.Setters.Add(new Setter(VerticalAlignmentProperty,VerticalAlignment.Center));
        foreach(DataGridTextColumn col in grid.Columns){
            col.MinWidth=102;
            col.ElementStyle=amountStyle;col.CanUserSort=false;
        }
        DataGridTemplateColumn Template(string key,object label,double width)=>new(){
            Header=label,CellTemplate=(DataTemplate)grid.FindResource(key),Width=new DataGridLength(width),
            CanUserSort=false,CanUserResize=false};

        var all=new CheckBox{ToolTip="تحديد الكل أو إلغاء التحديد",VerticalAlignment=VerticalAlignment.Center};
        AutomationProperties.SetName(all,"تحديد كل الصفوف");
        var pick=Template("TrustPick",all,44);
        grid.Columns.Insert(0,pick);
        var title=Template("TrustDescription",months?"الشهر":"المنتسب",180);
        title.Width=new DataGridLength(2.35,DataGridLengthUnitType.Star);title.MinWidth=145;
        title.ClipboardContentBinding=new Binding(nameof(TrustLine.Title));
        var titleHeader=new Style(typeof(DataGridColumnHeader),header);
        titleHeader.Setters.Add(new Setter(HorizontalContentAlignmentProperty,HorizontalAlignment.Left));
        title.HeaderStyle=titleHeader;
        grid.Columns.Insert(1,title);grid.Columns.Insert(2,Template("TrustBadge","حالة الصرف",132));
        grid.Columns[2].ClipboardContentBinding=new Binding(nameof(TrustLine.Status));
        if(months)grid.Columns.Add(Template("TrustEdit","",36));
        void RefreshAll(){
            all.IsEnabled=grid.Items.Count>0;
            all.IsChecked=grid.Items.Count>0 && grid.SelectedItems.Count==grid.Items.Count;
        }
        all.Click+=(_,_)=>{if(all.IsChecked==true)grid.SelectAll();else grid.UnselectAll();RefreshAll();};
        grid.SelectionChanged+=(_,_)=>RefreshAll();
        ((System.Collections.Specialized.INotifyCollectionChanged)grid.Items).CollectionChanged+=(_,_)=>RefreshAll();
        grid.PreviewMouseLeftButtonDown+=(_,e)=>{
            if(e.OriginalSource is not DependencyObject target)return;
            for(var node=target;node!=null && node!=grid;node=ElementTree.Parent(node)){
                if(node is not DataGridCell cell)continue;
                if(cell.Column==pick && ItemsControl.ContainerFromElement(grid,cell) is DataGridRow row){
                    e.Handled=true;
                    if(e.ClickCount==1)row.IsSelected=!row.IsSelected;
                }
                break;
            }
        };
        if(!months)grid.SizeChanged+=(_,_)=>FitTrustColumns(grid,715);
        return grid;
    }

    static void FitTrustColumns(DataGrid grid,double minWidth){
        bool compact=grid.ActualWidth<minWidth;
        grid.Columns[4].Visibility=compact?Visibility.Collapsed:Visibility.Visible;
        grid.Tag=compact?Visibility.Visible:Visibility.Collapsed;
    }

    static FrameworkElement TrustSurface(DataGrid grid,TextBlock empty){
        var content=new Grid();content.Children.Add(grid);content.Children.Add(empty);
        empty.HorizontalAlignment=HorizontalAlignment.Center;empty.IsHitTestVisible=false;
        empty.SetResourceReference(TextBlock.ForegroundProperty,"DeskDim");
        var panel=Box(content);panel.Padding=new Thickness(0);panel.Margin=new Thickness(4,0,4,0);
        panel.CornerRadius=new CornerRadius(13);
        content.SizeChanged+=(_,_)=>content.Clip=new RectangleGeometry(new Rect(content.RenderSize),12,12);
        return panel;
    }
    static Border TrustSummary(IReadOnlyList<TrustLine> rows,bool months){
        var icon=Glyph(months?FluentIcons.CalendarMonth:FluentIcons.Shield,true);
        icon.SetResourceReference(ForegroundProperty,"DeskCardInkViolet");
        icon.Margin=new Thickness(0,0,8,0);
        var count=Text(rows.Count+(months?" شهر":" منتسب"),15,true);
        var warning=Text(rows.Sum(r=>r.ReviewCount)+" للمراجعة",14,true);
        warning.Margin=new Thickness(12,0,12,0);
        warning.SetResourceReference(TextBlock.ForegroundProperty,"DeskCardInkAmber");
        warning.ToolTip="غير محتسب في الرصيد · "+Arabic.Money(rows.Sum(r=>r.ReviewValue))+" د.ع";
        if(!rows.Any(r=>r.ReviewCount>0))warning.Visibility=Visibility.Collapsed;
        var paid=Text("المصروف  "+Arabic.Money(rows.Sum(r=>r.PaidValue)),14);
        paid.SetResourceReference(TextBlock.ForegroundProperty,"DeskDim");
        var divider=new Border{Width=1,Height=19,Margin=new Thickness(15,0,15,0)};
        divider.SetResourceReference(Border.BackgroundProperty,"DeskLine");
        var due=Text("المتبقي المؤكد  "+Arabic.Money(rows.Sum(r=>r.Due))+" د.ع",15,true);
        var bar=new DockPanel();
        foreach(var x in new FrameworkElement[]{icon,count,warning,due,divider,paid}){
            DockPanel.SetDock(x,x==icon||x==count||x==warning?Dock.Left:Dock.Right);bar.Children.Add(x);
        }
        bar.Children.Add(new Border());
        var box=Box(bar,"DeskCardFillViolet");box.Padding=new Thickness(14,10,14,10);
        box.BorderThickness=new Thickness(0);box.Margin=new Thickness(4,6,4,10);
        return box;
    }

    static Button TrustPreview(DataGrid grid,Action show){
        var preview=PrintPreviewShortcut.Enable(ButtonFor("معاينة المحدد",show,FluentIcons.Eye));
        var label=(TextBlock)((StackPanel)preview.Content).Children[1];
        void Refresh(){
            var n=grid.SelectedItems.Count;preview.IsEnabled=n>0;
            label.Text=n>0?"معاينة المحدد ("+n+")":"معاينة المحدد";
        }
        grid.SelectionChanged+=(_,_)=>Refresh();Refresh();return preview;
    }

    static void TrustOpenRow(DataGrid grid,Action<TrustLine> open){
        GridEnter.OnSelectedRow<TrustLine>(grid,open);
        grid.MouseDoubleClick+=(_,e)=>{
            if(e.OriginalSource is not DependencyObject target)return;
            for(var node=target;node!=null && node!=grid;node=ElementTree.Parent(node)){
                if(node is ButtonBase or TextBoxBase || node is DataGridCell cell && cell.Column==grid.Columns[0])return;
                if(node is DataGridRow {Item:TrustLine row}){e.Handled=true;open(row);return;}
            }
        };
    }

    void TrustDesk(A.BackupSnapshot source,Store.CashCheck audit){
        var ledger=A.SalaryTrust.ReadFromBackup(source);
        var screen=new DockPanel();
        var grid=TrustGrid(false);
        var search=new TextBox();
        const string prompt="بحث باسم المنتسب";
        var searchBar=new Grid{MinWidth=130,Margin=new Thickness(4,3,4,3),VerticalAlignment=VerticalAlignment.Center};
        search.Padding=new Thickness(34,4,34,4);search.ToolTip=prompt;
        AutomationProperties.SetName(search,prompt);
        var lens=Glyph(FluentIcons.Search);
        lens.HorizontalAlignment=HorizontalAlignment.Left;lens.Margin=new Thickness(8,0,0,0);lens.IsHitTestVisible=false;
        var promptLabel=Text(prompt,14);
        promptLabel.Margin=new Thickness(34,0,0,0);promptLabel.IsHitTestVisible=false;promptLabel.TextWrapping=TextWrapping.NoWrap;
        promptLabel.SetResourceReference(TextBlock.ForegroundProperty,"DeskDim");
        searchBar.Children.Add(search);searchBar.Children.Add(lens);searchBar.Children.Add(promptLabel);
        var clear=ButtonFor("مسح البحث",()=>{search.Clear();search.Focus();});
        SetButtonIcon(clear,FluentIcons.Dismiss,26,15);clear.ToolTip="مسح البحث";
        clear.HorizontalAlignment=HorizontalAlignment.Right;clear.Visibility=Visibility.Collapsed;
        searchBar.Children.Add(clear);
        var periods=A.SalaryTrust.Periods(ledger).ToArray();
        var period=Choices(new[]{"كل الأشهر"}.Concat(periods.Select(p=>A.SalaryTrust.MonthLabel(p/100,p%100))));
        period.MinWidth=155;
        AutomationProperties.SetName(period,"الشهر");period.ToolTip="الشهر";
        var state=A.SalaryTrustFilter.All;
        var filter=new StackPanel{Orientation=Orientation.Horizontal,VerticalAlignment=VerticalAlignment.Center};
        AutomationProperties.SetName(filter,"حالة الصرف");
        var summary=new ContentControl{HorizontalContentAlignment=HorizontalAlignment.Stretch};
        var empty=Text("",16);
        var header=A.ReportSheet.HeaderFor(source);
        int Period()=>period.SelectedIndex>0?periods[period.SelectedIndex-1]:0;
        IReadOnlyList<A.SalaryTrustEntry> visible=[];
        void Preview(bool selected){
            var keys=grid.SelectedItems.Cast<TrustLine>().Select(r=>r.Key).ToHashSet();
            var items=selected?visible.Where(e=>keys.Contains(A.PersonProfiles.Key(e.Name))).ToArray():visible;
            if(items.Count==0)return;
            var label=(string)period.SelectedItem;var status=A.SalaryTrust.FilterTitle(state);var query=selected?"القيود المحددة":search.Text;
            var current=ledger;
            var report=new Lazy<A.ReportSheet>(()=>A.SalaryTrustReports.Sheet(current,items,header,label,status,query));
            _=ShowPreparedPreview(grid,selected?"الأمانات المحددة":TrustName,()=>Task.Run(()=>A.SalaryTrustReports.Pdf(report.Value,Fonts(),DateTime.Now)),
                null,()=>A.SalaryTrustReports.Excel(report.Value,items));
        }
        bool preparing=false;
        async Task OfficialReport(int year,int? month){
            if(preparing || busy || syncing)return;
            var snapshot=source;
            bool Current()=>grid.IsLoaded && ReferenceEquals(source,snapshot) &&
                store.Active==System.IO.Path.GetDirectoryName(snapshot.SourcePath) &&
                (month==null || Period()==year*100+month);
            preparing=true;
            try{
                TrustReport report;
                using(var activity=BeginActivity(ActivityKind.Execute,"جارٍ مطابقة أمانات الرواتب…")){
                    report=await Task.Run(()=>store.TrustStatement(snapshot,year,month));
                    activity.Complete();
                }
                if(!Current())return;
                if(report.Notices.Count>0){
                    var info=Text(string.Join("\n",report.Notices),14);
                    info.MaxWidth=530;info.TextWrapping=TextWrapping.Wrap;
                    var message=Text("يعتمد الكشف على قائمة التحويل المحفوظة للشهر، وعلى الدفتر عند غيابها. يبقى الدفتر وحركات الصرف دون تغيير.",14,true);
                    message.MaxWidth=530;message.TextWrapping=TextWrapping.Wrap;
                    if(!ConfirmForm("مراجعة فروقات الأمانات",month==null?"متابعة التصدير":"معاينة الكشف",message,info) || !Current())return;
                }
                if(month==null)
                    await SaveFile("أمانات الرواتب "+year,"xlsx",report.Excel);
                else
                    await ShowPreparedPreview(grid,"كشف أمانات الرواتب · "+period.SelectedItem,
                        ()=>Task.Run(()=>A.ReportPdf.Generate([report.Sheets.Single().Sheet],Fonts(),DateTime.Now)),Current);
            }catch(Exception ex){if(grid.IsLoaded)Error(ex);}
            finally{preparing=false;}
        }
        void Monthly(){
            int p=Period();
            if(p>0)_=OfficialReport(p/100,p%100);
        }
        void Annual(){
            var years=periods.Select(p=>p/100).Distinct().ToArray();
            if(years.Length==0)return;
            var picker=Choices(years.Select(y=>y.ToString(CultureInfo.InvariantCulture)));
            picker.SelectedIndex=Math.Max(0,Array.IndexOf(years,Period()/100));
            if(InputForm("تصدير سنة إلى Excel","تصدير",Labeled("سنة الأمانات",picker,300),
                Text("ملف واحد يضم ١٢ ورقة لجميع أشهر السنة.",14)) && picker.SelectedIndex>=0)
                _=OfficialReport(years[picker.SelectedIndex],null);
        }
        var add=ButtonFor("إضافة قيد",()=>Guard(()=>NewTrustEntry(source)),FluentIcons.Add);
        void ReviewNames(){
            var pending=ledger.Entries.Where(e=>A.SalaryTrust.PendingName(e)&&e.CashDetached!=true).ToArray();
            if(pending.Length==0)return;
            string Info(A.SalaryTrustEntry e)=>e.Name+" · "+A.SalaryTrust.MonthLabel(e.Year,e.Month)+" · "+Arabic.Money(e.Amount);
            var select=Choices(pending.Select(Info));
            if(!InputForm("مراجعة الأسماء","مقارنة",Labeled("الاسم الجديد",select,460)))return;
            var item=pending[select.SelectedIndex];
            var old=ledger.Entries.Where(e=>item.NameReviewIds!.Contains(e.Id,StringComparer.OrdinalIgnoreCase)).ToArray();
            var picker=Choices(old.Select(Info));
            var details=Text("",14);details.MaxWidth=530;details.TextWrapping=TextWrapping.Wrap;
            string Show(A.SalaryTrustEntry r)=>Info(r)+"\nالرقم الموحّد "+(r.CashUnifiedId??"—")+" · المصروف "+Arabic.Money(A.SalaryTrust.Paid(r))+
                " · المتبقي "+Arabic.Money(r.Amount-A.SalaryTrust.Paid(r))+"\nالكتب "+string.Join("، ",source.Books.Where(b=>(r.BookIds??[]).Contains(b.Id.ToString(),StringComparer.OrdinalIgnoreCase)).Select(b=>b.Title));
            var choice=Choices(new[]{"تأجيل","نفس المنتسب","منتسب مختلف عن جميع المرشحين"});
            void Update(){var prior=old[picker.SelectedIndex];details.Text="السابق　"+Show(prior)+"\nالجديد　"+Show(item)+"\nالفرق بعد الربط　"+Arabic.Money(item.Amount-A.SalaryTrust.Paid(prior));}
            picker.SelectionChanged+=(_,_)=>Update();Update();
            if(!ConfirmForm("مقارنة الأسماء","تأكيد القرار",Labeled("القيد السابق",picker,500),details,Labeled("قرار المراجعة",choice,500)) || choice.SelectedIndex==0)return;
            var id=choice.SelectedIndex==1?old[picker.SelectedIndex].Id:null;
            var reviewed=source;
            _=Working(()=>store.ResolveTrustName(reviewed,item.Id,id),"حُفظ قرار مراجعة الاسم.",()=>{Reload();ShowPage(TrustName);});
        }
        var more=OptionsButton(menu=>{
            if(ledger.Entries.Any(A.SalaryTrust.PendingName))MenuAction(menu,"مراجعة الأسماء",ReviewNames);
            if(ledger.CancelledPayments is {Length:>0} log)MenuAction(menu,"سجل إلغاء الصرف",()=>{
                var detail=Text(string.Join("\n",log.Reverse().Select(c=>c.Name+" · "+A.SalaryTrust.MonthLabel(c.Year,c.Month)+" · "+
                    Arabic.Money(c.Payment.Amount)+" · "+c.Payment.BookNumber+" · "+(c.Legacy?c.ImportedPaymentDate:c.Payment.BookDate)+" · أُلغي في "+c.CancelledOn+" · "+c.Reason)));
                detail.MaxWidth=600;detail.TextWrapping=TextWrapping.Wrap;ConfirmForm("سجل إلغاء الصرف","إغلاق",detail);
            });
            MenuAction(menu,"كشف الشهر بالكامل",Monthly,Period()>0);
            MenuAction(menu,"تصدير سنة إلى Excel",Annual,periods.Length>0);
            MenuAction(menu,"تصدير كل الأمانات إلى Excel",()=>{
                var all=A.SalaryTrustReports.Filtered(ledger.Entries,0,A.SalaryTrustFilter.All,"");
                _=SaveFile(TrustName,"xlsx",()=>A.SalaryTrustReports.Excel(
                    A.SalaryTrustReports.Sheet(ledger,all,header,"كل الأشهر","كل الحالات",""),all,true,source.Books,ledger.CancelledPayments));
            },ledger.Entries.Count>0);
        },FluentIcons.MoreHorizontal);
        SetButtonIcon(more,FluentIcons.MoreHorizontal,36);more.ToolTip="الكشوف والتصدير";
        PrintPreviewShortcut.Enable(more,"كشف الشهر بالكامل",Monthly,()=>Period()>0);
        var tools=new DockPanel{Margin=new Thickness(0,0,0,2)};
        foreach(var control in new FrameworkElement[]{more,add,filter,period}){
            control.Margin=new Thickness(4,3,4,3);DockPanel.SetDock(control,Dock.Right);tools.Children.Add(control);
        }
        tools.Children.Add(searchBar);
        var warning=ButtonFor("مراجعة فروقات كاش الرواتب",()=>{
            var info=Text(string.Join("\n",audit.Warnings),14);
            info.MaxWidth=560;info.TextWrapping=TextWrapping.Wrap;
            ConfirmForm("مطابقة أمانات الرواتب","إغلاق",info);
        });
        warning.HorizontalAlignment=HorizontalAlignment.Right;
        var top=Column(tools,warning,summary);
        DockPanel.SetDock(top,Dock.Top);screen.Children.Add(top);
        var preview=TrustPreview(grid,()=>Preview(true));
        var results=PrintPreviewShortcut.Enable(ButtonFor("معاينة النتائج",()=>Preview(false),FluentIcons.Eye));
        var reset=ButtonFor("إلغاء التحديد",grid.UnselectAll,FluentIcons.Dismiss);
        var hint=Text("انقر مرتين على الاسم لتعديل كل أشهره",14);
        hint.SetResourceReference(TextBlock.ForegroundProperty,"DeskDim");hint.Margin=new Thickness(8,0,8,0);
        var footer=new DockPanel{Margin=new Thickness(0,7,0,0)};
        var commands=CommandRow(preview,results);DockPanel.SetDock(commands,Dock.Right);
        footer.Children.Add(commands);footer.Children.Add(reset);footer.Children.Add(hint);
        DockPanel.SetDock(footer,Dock.Bottom);screen.Children.Add(footer);
        screen.Children.Add(TrustSurface(grid,empty));CanvasArea.Children.Add(screen);
        void Selection(){
            reset.Visibility=grid.SelectedItems.Count>0?Visibility.Visible:Visibility.Collapsed;
            hint.Visibility=grid.SelectedItems.Count>0?Visibility.Collapsed:Visibility.Visible;
        }
        grid.SelectionChanged+=(_,_)=>Selection();
        void Draw(){
            if(period.SelectedIndex<0)return;
            grid.UnselectAll();
            clear.Visibility=search.Text.Length>0?Visibility.Visible:Visibility.Collapsed;
            promptLabel.Visibility=search.Text.Length==0?Visibility.Visible:Visibility.Collapsed;
            warning.Visibility=audit.Warnings.Count>0?Visibility.Visible:Visibility.Collapsed;
            var balances=audit.Excluded.Count==0 ? ledger.Entries : ledger.Entries.Where(e=>!audit.Excluded.Contains(e.Id)).ToArray();
            visible=A.SalaryTrustReports.Filtered(balances,Period(),state,search.Text);
            var rows=visible.GroupBy(e=>A.PersonProfiles.Key(e.Name)).OrderBy(g=>g.Key,StringComparer.Create(CultureInfo.GetCultureInfo("ar-IQ"),false))
                .Select(g=>new TrustLine(g.ToArray())).ToList();
            grid.ItemsSource=rows;summary.Content=TrustSummary(rows,false);
            empty.Text=ledger.Entries.Count==0?"أضف قيداً أو استورد الرواتب":"لا توجد نتائج مطابقة";
            empty.Visibility=rows.Count==0?Visibility.Visible:Visibility.Collapsed;
            results.IsEnabled=rows.Count>0;Selection();
        }
        foreach(var option in A.SalaryTrust.Filters){
            var button=new ToggleButton{Content=option.Title,Style=(Style)FindResource("LetterToggle"),
                MinHeight=34,Margin=new Thickness(2,0,2,0),Padding=new Thickness(8,4,8,4),
                ToolTip="اضغط مرة ثانية لعرض كل الحالات"};
            AutomationProperties.SetName(button,option.Title);
            button.Click+=(_,_)=>{
                state=state==option.Filter ? A.SalaryTrustFilter.All : option.Filter;
                foreach(ToggleButton item in filter.Children)item.IsChecked=item==button && state!=A.SalaryTrustFilter.All;
                Draw();
            };
            filter.Children.Add(button);
        }
        search.TextChanged+=(_,_)=>Draw();period.SelectionChanged+=(_,_)=>Draw();Draw();
        void Open(TrustLine row){
            TrustDetailsForBalance(source,row.Key,row.Title,audit.Excluded,updated=>{
                if(!screen.IsLoaded)return;
                var scroller=grid.Template.FindName("DG_ScrollViewer",grid) as ScrollViewer;
                var offset=scroller?.VerticalOffset??0;
                var oldPeriod=Period();source=updated;ledger=A.SalaryTrust.ReadFromBackup(source);
                audit=store.CheckTrust(ledger,updated.Months);
                periods=A.SalaryTrust.Periods(ledger).ToArray();
                period.ItemsSource=new[]{"كل الأشهر"}.Concat(periods.Select(p=>A.SalaryTrust.MonthLabel(p/100,p%100))).ToArray();
                period.SelectedIndex=Array.IndexOf(periods,oldPeriod)+1;
                Draw();grid.SelectedItem=grid.Items.Cast<TrustLine>().FirstOrDefault(p=>p.Key==row.Key);
                grid.UpdateLayout();scroller?.ScrollToVerticalOffset(offset);
            });
        }
        TrustOpenRow(grid,Open);
        void Actions(ContextMenu menu,TrustLine row)=>MenuAction(menu,"تفاصيل الأمانات وتعديل الصرف",()=>Open(row));
        TrustSelectionMenu(grid,()=>Preview(true),Actions);
        DeskOptionsButton.AddTo(grid,(row,anchor)=>{
            var menu=DeskOptionsButton.Menu(anchor);Actions(menu,(TrustLine)row.Item);DeskOptionsButton.Open(menu);
        });
    }

    void NewTrustEntry(A.BackupSnapshot source){
        var name=new TextBox();var rank=new TextBox();var work=new TextBox();var amount=new TextBox();
        var state=new TextBox();var note=new TextBox();
        var p=Arabic.Period(SelectedMonth?.Name??"");
        var year=new TextBox{Text=(p>0?p/100:DateTime.Today.Year).ToString(CultureInfo.InvariantCulture)};
        var month=Choices(A.EmployeeDeductions.MonthTitles);
        month.SelectedIndex=(p>0?p%100:DateTime.Today.Month)-1;
        if(!InputForm("إضافة قيد أمانة","حفظ الأمانة",Labeled("الاسم",name,346),
            Bar(Labeled("الرتبة",rank,120),Labeled("محل العمل",work,218)),
            Bar(Labeled("السنة",year,120),Labeled("الشهر",month,218)),
            Labeled("الاستحقاق بالدينار",amount,346),Labeled("الحالة",state,346),Labeled("الملاحظات",note,346)))return;
        if(!int.TryParse(Arabic.Digits(year.Text),out int y)||y is <1900 or >2200 || month.SelectedIndex<0 ||
           !TrustMoney(amount.Text,out var value)||value<=0||value>A.SalaryTrust.Maximum || string.IsNullOrWhiteSpace(name.Text))
            throw new System.IO.InvalidDataException("راجع الاسم والشهر والسنة ومبلغ الأمانة.");
        var item=new A.SalaryTrustEntry(Guid.NewGuid().ToString(),name.Text.Trim(),rank.Text.Trim(),work.Text.Trim(),y,
            month.SelectedIndex+1,value,state.Text.Trim(),note.Text.Trim(),"",false,false,[],LocallyManaged:true);
        _=Working(()=>store.AppendLocalTrust(source,item),"أُضيف قيد الأمانة.",()=>{if(page==TrustName)ShowPage(TrustName);});
    }

    static bool TrustMoney(string text,out long value){
        var raw=Arabic.Digits(text.Trim()).Replace('٬',',');value=0;
        return System.Text.RegularExpressions.Regex.IsMatch(raw,@"^(?:[0-9]+|[0-9]{1,3}(?:,[0-9]{3})+)$") &&
            long.TryParse(raw.Replace(",",""),NumberStyles.None,CultureInfo.InvariantCulture,out value);
    }
}
