using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Input;

namespace AnbarPayroll.Desktop;

public partial class MainWindow
{
    CancellationTokenSource? query;
    bool canPreviewLedger;
    DataLoadingState ledgerLoading=null!;
    TextBlock ledgerTotal=null!,ledgerPeople=null!,ledgerCount=null!;

    static StackPanel LedgerLabel(string title,string symbol)
    {
        var icon=Glyph(symbol,besideText:true);
        AlignBatchIcon(icon);
        var label=Text(title,12,true);
        label.TextTrimming=TextTrimming.CharacterEllipsis;
        label.TextWrapping=TextWrapping.NoWrap;

        var row=new StackPanel{Orientation=Orientation.Horizontal};
        row.Children.Add(icon);row.Children.Add(label);
        return row;
    }

    Filters Current()=>new(Search:search?.Text??"",Agency:agency?.SelectedIndex>0?(string)agency.SelectedItem:"",
        Year:int.TryParse(year?.SelectedItem?.ToString(),out int y)?y:0,Month:Array.IndexOf(Arabic.Months,monthFilter?.SelectedItem as string)+1);

    sealed record LedgerPeriod(int Year,int Month)
    {
        public string MonthLabel=>Month==0?"كل الأشهر":Arabic.Months[Month-1];
        public string YearLabel=>Year==0?"كل السنوات":Year.ToString();
        public override string ToString()=>Year==0 && Month==0?"كل الفترات":MonthLabel+" "+YearLabel;
    }

    bool settingLedgerPeriod;
    void LedgerPeriodChanged(object sender,SelectionChangedEventArgs e)
    {
        if(settingLedgerPeriod || page!=AgencyPage || LedgerPeriodHeader.SelectedItem is not LedgerPeriod choice ||
            year==null || monthFilter==null)return;
        var filters=Current();
        if(filters.Year==choice.Year && filters.Month==choice.Month)return;
        // تغيّر السنة يعيد تجهيز قائمة الأشهر المتاحة قبل اختيار الشهر المطلوب.
        settingLedgerPeriod=true;
        try{
            year.SelectedItem=choice.YearLabel;
            monthFilter.SelectedItem=choice.MonthLabel;
        }finally{settingLedgerPeriod=false;}
    }

    void DeductionGrid(Review? review)
    {
        offset=0;
        // الأشهر مرتبة من الأحدث، وقد يحتوي أحدث شهر رواتب فقط.
        var key=review==null ? months.FirstOrDefault(m=>m.Key>0 && m.Actual>0)?.Key??0 : Arabic.Period(review.Month);
        if(review==null && reportOwner!=null && SelectedMonth is {Actual:>0} selected)key=selected.Key;
        var keys=months.Where(m=>m.Key>0 && m.Actual>0).Select(m=>m.Key).Distinct().ToArray();
        var years=keys.Select(k=>k/100).Distinct().OrderDescending();
        var dock=new DockPanel();
        search=new TextBox{ToolTip="ابحث بالاسم أو الرتبة أو الجهة أو الإضبارة أو الشهر أو المبلغ أو الحالة"};
        agency=Choices(new[]{"كل الجهات"}.Concat(agencies));
        year=Choices(new[]{"كل السنوات"}.Concat(years.Select(y=>y.ToString())));
        monthFilter=Choices([]);
        void SetMonths(string? preferred){
            int selectedYear=int.TryParse(year.SelectedItem as string,out var y)?y:0;
            var options=keys.Where(k=>selectedYear==0 || k/100==selectedYear).Select(k=>k%100)
                .Where(n=>n is >=1 and <=12).Distinct().Order().Select(n=>Arabic.Months[n-1]);
            monthFilter.ItemsSource=options.Prepend("كل الأشهر").ToList();
            if(preferred!=null && monthFilter.Items.Contains(preferred))monthFilter.SelectedItem=preferred;
            else monthFilter.SelectedIndex=0;
        }
        if(key>0)year.SelectedItem=(key/100).ToString();
        SetMonths(key%100 is >=1 and <=12?Arabic.Months[key%100-1]:null);
        if(review!=null)agency.SelectedItem=review.Agency;
        var periods=new List<LedgerPeriod>{new(0,0)};
        foreach(var group in keys.OrderDescending().GroupBy(k=>k/100)){
            periods.Add(new(group.Key,0));
            periods.AddRange(group.Select(k=>new LedgerPeriod(group.Key,k%100)));
        }
        periods.AddRange(keys.Select(k=>k%100).Distinct().Order().Select(m=>new LedgerPeriod(0,m)));
        LedgerPeriodHeader.ItemsSource=periods;

        canPreviewLedger=false;
        PrintPreviewShortcut.Enable(search,"معاينة كشف الاستقطاعات",()=>_=EntityReport(review),()=>canPreviewLedger);
        var tools=new Grid();
        AutomationProperties.SetAutomationId(tools,"ReportFilterRow");
        void Field(string title,string symbol,Control input,double weight){
            int index=tools.ColumnDefinitions.Count;
            tools.ColumnDefinitions.Add(new(){Width=new GridLength(weight,GridUnitType.Star)});
            AutomationProperties.SetName(input,title);
            input.Height=38;input.MinWidth=0;input.VerticalContentAlignment=VerticalAlignment.Center;
            if(input is ComboBox combo){
                combo.HorizontalContentAlignment=HorizontalAlignment.Center;
                combo.SetBinding(ToolTipProperty,new System.Windows.Data.Binding("SelectedItem"){Source=combo});
            }
            var label=LedgerLabel(title,symbol);
            label.HorizontalAlignment=HorizontalAlignment.Center;
            var field=Column(label,input);
            field.VerticalAlignment=VerticalAlignment.Center;
            field.Margin=new Thickness(3,0,3,0);
            Grid.SetColumn(field,index);tools.Children.Add(field);
        }
        Field("بحث في جميع الحقول",FluentIcons.Search,search,1.9);
        Field("جهة التنفيذ",FluentIcons.BuildingBank,agency,1.3);
        Field("الشهر",FluentIcons.CalendarMonth,monthFilter,1);
        Field("السنة",FluentIcons.CalendarLtr,year,.75);
        var widths=tools.ColumnDefinitions.Select(c=>c.Width).ToArray();
        tools.RowDefinitions.Add(new(){Height=GridLength.Auto});
        tools.RowDefinitions.Add(new(){Height=GridLength.Auto});
        tools.SizeChanged+=(_,_)=>{
            bool compact=tools.ActualWidth<560*appearance.LayoutScale;
            for(int i=0;i<tools.Children.Count;i++){
                tools.ColumnDefinitions[i].Width=compact?(i<2?new GridLength(1,GridUnitType.Star):new GridLength(0)):widths[i];
                Grid.SetRow(tools.Children[i],compact?i/2:0);
                Grid.SetColumn(tools.Children[i],compact?i%2:i);
            }
        };
        var top=Box(tools);
        top.Padding=new Thickness(6);top.Margin=new Thickness(4,1,4,2);
        DockPanel.SetDock(top,Dock.Top);dock.Children.Add(top);
        dock.Children.Add(new SectionDivider());
        var gridView=GridView(("الرتبة",nameof(Deduction.Rank),.65),("الاسم",nameof(Deduction.Name),1.5),
            ("المبلغ",nameof(Deduction.Value),.9),("جهة التنفيذ",nameof(Deduction.Agency),1.3),
            ("رقم الإضبارة",nameof(Deduction.Reference),1.5),("الشهر",nameof(Deduction.Month),1));
        var columns=gridView.Columns.Cast<DataGridTextColumn>().ToDictionary(c=>((System.Windows.Data.Binding)c.Binding).Path.Path);
        var nameColumn=columns[nameof(Deduction.Name)];
        var amountColumn=columns[nameof(Deduction.Value)];
        grid=gridView;grid.CanUserSortColumns=false;
        var cellText=new Style(typeof(TextBlock),nameColumn.ElementStyle);
        cellText.Setters.Add(new Setter(TextBlock.TextWrappingProperty,TextWrapping.Wrap));
        cellText.Setters.Add(new Setter(FrameworkElement.MarginProperty,new Thickness(5,4,5,4)));
        foreach(DataGridTextColumn col in grid.Columns)col.ElementStyle=cellText;
        var amountText=new Style(typeof(TextBlock),cellText);
        amountText.Setters.Add(new Setter(TextBlock.FontWeightProperty,FontWeights.SemiBold));
        amountText.Setters.Add(new Setter(TextBlock.TextAlignmentProperty,TextAlignment.Left));
        amountColumn.ElementStyle=amountText;
        grid.RowHeight=double.NaN;grid.MinRowHeight=36;
        void PeriodLabel(){
            var filters=Current();
            if(!settingLedgerPeriod)LedgerPeriodHeader.SelectedItem=new LedgerPeriod(filters.Year,filters.Month);
            columns[nameof(Deduction.Month)].Visibility=filters.Year>0 && filters.Month>0?Visibility.Collapsed:Visibility.Visible;
        }
        PeriodLabel();
        BindLedgerActions(gridView,nameColumn,columns[nameof(Deduction.Agency)],columns[nameof(Deduction.Reference)]);
        var rename=new MenuItem{Header="توحيد تسمية جهة التنفيذ"};
        rename.Click+=(_,_)=>Guard(()=>RenameAgency());
        agency.ContextMenu=new ContextMenu{Items={rename}};
        previous=HomeAction("السابق",()=>{offset=Math.Max(0,offset-PageSize);_=LoadGrid();},FluentIcons.ChevronRight);
        next=HomeAction("التالي",()=>{offset+=PageSize;_=LoadGrid();},FluentIcons.ChevronLeft);
        previous.IsEnabled=next.IsEnabled=false;
        previous.Visibility=next.Visibility=Visibility.Collapsed;
        footer=Text("",12);
        var pager=new StackPanel{Orientation=Orientation.Horizontal,VerticalAlignment=VerticalAlignment.Center};
        pager.Children.Add(footer);pager.Children.Add(previous);pager.Children.Add(next);
        var metrics=new WrapPanel{VerticalAlignment=VerticalAlignment.Center};
        TextBlock Metric(string label,string icon){
            var cell=LedgerLabel(label,icon);
            var value=Text("—",13,true);value.Margin=new Thickness(4,0,4,0);
            cell.Children.Add(value);cell.Margin=new Thickness(4,0,6,0);metrics.Children.Add(cell);
            return value;
        }
        ledgerTotal=Metric("مجموع الاستقطاعات",FluentIcons.Money);
        ledgerPeople=Metric("المنتسبون",FluentIcons.People);
        ledgerCount=Metric("القيود",FluentIcons.TextBulletListLtr);
        var band=new DockPanel();DockPanel.SetDock(pager,Dock.Left);band.Children.Add(pager);band.Children.Add(metrics);
        var bottom=Box(band,"DeskSoft");bottom.Padding=new Thickness(5,2,5,2);
        DockPanel.SetDock(bottom,Dock.Bottom);dock.Children.Add(bottom);
        var results=new Grid();
        ledgerLoading=new DataLoadingState("جارٍ تحميل القيود…");
        results.Children.Add(gridView);results.Children.Add(ledgerLoading);
        dock.Children.Add(results);CanvasArea.Children.Add(dock);
        void Changed(){
            query?.Cancel();generation++;offset=0;
            canPreviewLedger=previous.IsEnabled=next.IsEnabled=false;
            PeriodLabel();ledgerTotal.Text=ledgerPeople.Text=ledgerCount.Text="—";
            gridView.ItemsSource=null;footer.Text="";ledgerLoading.Visibility=Visibility.Visible;
            debounce.Stop();debounce.Start();
        }
        search.TextChanged+=(_,_)=>Changed();
        bool adjusting=false;
        agency.SelectionChanged+=(_,_)=>Changed();
        monthFilter.SelectionChanged+=(_,_)=>{if(!adjusting)Changed();};
        year.SelectionChanged+=(_,_)=>{
            adjusting=true;
            try{SetMonths(monthFilter.SelectedItem as string);}finally{adjusting=false;}
            Changed();
        };
        _=LoadGrid();
    }

    void BindLedgerActions(DataGrid ledger,DataGridColumn nameColumn,DataGridColumn agencyColumn,DataGridColumn referenceColumn)
    {
        DataGridCell? Cell(object? source){
            for(var node=source as DependencyObject;node!=null && node!=ledger;node=ElementTree.Parent(node))
                if(node is DataGridCell cell && cell.DataContext is Deduction)return cell;
            return null;
        }
        void Profile(Deduction row)=>_=OpenPerson(new Store.SearchResult(row.Name,false,true,false,false),current:()=>ledger.IsLoaded);
        void Menu(DataGridCell cell){
            if(cell.DataContext is not Deduction row)return;
            ledger.SelectedItem=row;
            var menu=new ContextMenu{PlacementTarget=cell,Placement=PlacementMode.Bottom,FlowDirection=FlowDirection.RightToLeft};
            void Add(string title,Action action){
                var item=new MenuItem{Header=title};item.Click+=(_,_)=>Guard(action);menu.Items.Add(item);
            }
            if(cell.Column==nameColumn){
                Add("ملف المنتسب",()=>Profile(row));
                Add("كشف استقطاع منتسب",()=>OpenEmployee(row));
            }
            if(cell.Column==agencyColumn)Add("توحيد تسمية جهة التنفيذ",()=>RenameAgency(row.Agency));
            if(cell.Column==referenceColumn && !string.IsNullOrWhiteSpace(row.Reference) &&
                !string.IsNullOrWhiteSpace(row.Name) && !string.IsNullOrWhiteSpace(row.Agency))
                Add("توحيد رقم الإضبارة",()=>UnifyCaseReference(row));
            FieldCopy.AddCellAction(menu,FieldCopy.ValueAt(cell),cell);
            menu.IsOpen=true;
        }
        DeskOptionsButton.AddTo(ledger,(container,anchor)=>{
            if(container.Item is not Deduction row)return;
            var menu=DeskOptionsButton.Menu(anchor);
            MenuAction(menu,"ملف المنتسب",()=>Profile(row));
            MenuAction(menu,"كشف استقطاع منتسب",()=>OpenEmployee(row));
            MenuAction(menu,"توحيد تسمية جهة التنفيذ",()=>RenameAgency(row.Agency));
            if(!string.IsNullOrWhiteSpace(row.Reference) && !string.IsNullOrWhiteSpace(row.Name) && !string.IsNullOrWhiteSpace(row.Agency))
                MenuAction(menu,"توحيد رقم الإضبارة",()=>UnifyCaseReference(row));
            DeskOptionsButton.Open(menu);
        });
        ledger.ContextMenuOpening+=(_,e)=>{
            var cell=Cell(e.OriginalSource);
            if(cell!=null && (cell.Column==nameColumn||cell.Column==agencyColumn||cell.Column==referenceColumn)){e.Handled=true;Menu(cell);}
        };
        ledger.PreviewMouseLeftButtonDown+=(_,e)=>{
            if(e.ClickCount==2 && Cell(e.OriginalSource) is {} cell && cell.Column==nameColumn && cell.DataContext is Deduction row){
                e.Handled=true;Guard(()=>OpenEmployee(row));
            }
        };
        ledger.PreviewKeyDown+=(_,e)=>{
            if(e.Key==Key.Enter && ledger.CurrentColumn==nameColumn && ledger.CurrentItem is Deduction row){
                e.Handled=true;Guard(()=>OpenEmployee(row));
            }
        };
    }

    void UnifyCaseReference(Deduction row)
    {
        if(store.Active is not {} revision)return;
        var records=store.Find(new(Person:row.Name,Agency:row.Agency)).Where(r=>r.Name==row.Name).ToList();
        var key=Arabic.CaseKey(row.Reference);
        var matching=records.Where(r=>Arabic.CaseKey(r.Reference)==key).ToArray();
        var target=Choices(records.Select(r=>r.Reference).Where(r=>r.Length>0).Distinct());
        target.IsEditable=true;target.SelectedIndex=-1;
        target.Text=row.Reference;
        if(!InputForm("توحيد رقم الإضبارة","مراجعة التغيير",Text(row.Name+"　·　"+row.Agency),
            Text("الرقم الحالي　"+row.Reference),Labeled("الرقم المعتمد",target,370),
            Text("اختر رقماً محفوظاً أو اكتب الرقم الصحيح. يشمل التوحيد جميع الأشهر المحفوظة لهذا المنتسب لدى هذه الجهة.")))return;
        var approved=target.Text.Trim();
        if(approved.Length==0)throw new System.IO.InvalidDataException("أدخل رقم الإضبارة المعتمد.");
        var affected=matching.Where(r=>r.Reference!=approved).ToArray();
        if(affected.Length==0){Status.Text="رقم الإضبارة موحّد بالفعل.";return;}
        if(!InputForm("تأكيد توحيد الإضبارة","حفظ التوحيد",Text(row.Name+"　·　"+row.Agency),
            Text("الرقم الحالي　"+row.Reference),Text("الرقم المعتمد　"+approved,16,true),
            Text($"عدد القيود التي سيتغيّر رقمها　{affected.Length:N0}　·　عدد الأشهر　{affected.DistinctBy(r=>r.Month).Count()}")))return;
        _=Working(()=>store.UnifyCaseReference(revision,row,approved),"حُفظ رقم الإضبارة المعتمد.",()=>{offset=0;_=LoadGrid();});
    }

    async Task LoadGrid()
    {
        if(grid==null)return;
        query?.Cancel();using var current=new CancellationTokenSource();query=current;
        int version=++generation,skip=offset;var f=Current();
        grid.ItemsSource=null;ledgerLoading.Visibility=Visibility.Visible;
        try{
            previous!.IsEnabled=next!.IsEnabled=false;
            var result=await Task.Run(()=>{
                var total=store.DeductionTotals(f,token:current.Token);
                current.Token.ThrowIfCancellationRequested();
                return (total.Count,total.Total,total.People,Rows:store.Find(f,PageSize,skip).ToList());
            });
            if(version!=generation||current.IsCancellationRequested)return;
            grid.ItemsSource=result.Rows;
            ledgerTotal.Text=Arabic.Money(result.Total);
            ledgerPeople.Text=Arabic.Money(result.People);
            ledgerCount.Text=Arabic.Money(result.Count);
            footer!.Text=result.Count==0?"لا توجد قيود":result.Count>PageSize?$"{skip+1}–{skip+result.Rows.Count}":"";
            previous.Visibility=next.Visibility=result.Count>PageSize?Visibility.Visible:Visibility.Collapsed;
            previous.IsEnabled=skip>0;next.IsEnabled=skip+PageSize<result.Count;canPreviewLedger=result.Count>0;
        }catch(OperationCanceledException){}catch(Exception ex){if(version==generation)Error(ex);}
        finally{if(version==generation)ledgerLoading.Visibility=Visibility.Collapsed;if(query==current)query=null;}
    }

    string ReportHeader()=>store.Metadata("header") is {Length:>0} h?h:"قيادة شرطة محافظة الانبار";
    async Task EntityReport(Review? review=null)
    {
        var filters=Current();
        var anchor=search!;
        int version=generation;
        canPreviewLedger=false;
        try{
            var report=await Task.Run(()=>{
                var entries=store.Find(filters);
                if(review!=null && review.Agency==filters.Agency && filters.Year*100+filters.Month==Arabic.Period(review.Month)){
                    bool added=review.Title=="جهات جديدة";
                    var changes=entries.Where(r=>r.Month==review.Month && r.Amount>0).Select(r=>
                        new DeductionReviewLine(r.Name,r.Agency,r.Reference,added?0:r.Amount,added?r.Amount!.Value:0));
                    return AuditStatements.Deductions(ReportHeader(),review.Title+" · "+review.Agency+" · "+review.Month,changes);
                }
                return Statement.Entities(entries,ReportHeader(),true);
            });
            if(anchor.IsLoaded && version==generation)
                new ReportWindow(report){Owner=this}.ShowDialog();
        }
        catch(Exception ex){if(anchor.IsLoaded && version==generation)Error(ex);}
        finally{if(anchor.IsLoaded && version==generation)canPreviewLedger=true;}
    }

    sealed record DeductionAmountChoice(decimal? Amount)
    {
        public override string ToString()=>Amount is decimal value?Arabic.Money(value):"كل المبالغ";
    }

    internal void OpenEmployee(Deduction row,Window? owner=null,IReadOnlyList<Deduction>? loaded=null)
    {
        var records=loaded??store.Find(new(Person:row.Name)).ToList();
        var entities=Choices(records.Select(r=>r.Agency).Distinct());
        entities.SelectedItem=row.Agency;
        var refs=Choices([]);var amounts=Choices([]);var start=Choices([]);var end=Choices([]);
        var dialog=new ActionWindow{Owner=owner??this,Title="كشف استقطاع منتسب",FlowDirection=FlowDirection.RightToLeft,Width=410,Height=410,
            ResizeMode=ResizeMode.NoResize,WindowStartupLocation=WindowStartupLocation.CenterOwner};
        var balance=Text("",21,true);
        balance.SetResourceReference(ForegroundProperty,"DeskBrandText");
        var coverage=Text("",13);
        var verified=months.Where(m=>m.Verified).Select(m=>m.Key).ToHashSet();
        var sumLabel=Text("",12);
        decimal? Amount()=>(amounts.SelectedItem as DeductionAmountChoice)?.Amount;
        IEnumerable<Deduction> Matches(decimal? amount)=>Statement.EmployeeRows(records,row.Name,entities.SelectedItem as string??"",Reference(),amount);
        var conflicts=store.ConflictingPayrollMonths(row.Name);
        var shortcut=Text("معاينة الكشف  Enter أو Ctrl+P",12);
        bool available=false;
        void UpdateBalance(){
            var first=start.SelectedItem as MonthInfo;
            var last=end.SelectedItem as MonthInfo;
            int conflict=first!=null && last!=null ? conflicts.FirstOrDefault(k=>first.Key<=k && k<=last.Key) : 0;
            available=first!=null && last!=null && conflict==0;
            shortcut.Visibility=available?Visibility.Visible:Visibility.Collapsed;
            if(conflict>0){
                balance.Text="—";
                sumLabel.Text=DisplayNumerals.Format($"تكرّر الاسم في رواتب {conflict%100}/{conflict/100}");
                coverage.Text="اختر فترة لا تشمل شهر التكرار.";
                return;
            }
            var lines=Matches(Amount())
                .Where(r=>first!=null && last!=null && first.Key<=r.Period && r.Period<=last.Key).ToArray();
            var checkedRows=lines.Where(r=>verified.Contains(r.Period)).ToArray();
            sumLabel.Text=checkedRows.Length==lines.Length?"مجموع الاستقطاعات للفترة":"مجموع القيود المتحققة";
            balance.Text=DisplayNumerals.Format(Arabic.Money(checkedRows.Sum(r=>r.Amount??0)));
            coverage.Text=DisplayNumerals.Format($"عدد القيود {lines.Length}   ·   الأشهر المشمولة {lines.Select(r=>r.Period).Distinct().Count()}");
        }
        void Preview(){
            if(start.SelectedItem is not MonthInfo first || end.SelectedItem is not MonthInfo last)return;
            var report=store.PersonStatement(row.Name,(string)entities.SelectedItem,Reference(),first.Key,last.Key,ReportHeader(),Amount());
            new ReportWindow(report){Owner=dialog}.ShowDialog();
        }
        PrintPreviewShortcut.Enable(dialog,"معاينة كشف استقطاعات المنتسب",()=>Guard(Preview),
            ()=>available);
        AutomationProperties.SetAcceleratorKey(dialog,"Ctrl+P, Enter");
        dialog.PreviewKeyDown+=(_,e)=>{
            if(e.Key!=Key.Enter || Keyboard.Modifiers!=ModifierKeys.None || !dialog.IsActive)return;
            if(entities.IsDropDownOpen || refs.IsDropDownOpen || amounts.IsDropDownOpen || start.IsDropDownOpen || end.IsDropDownOpen)return;
            e.Handled=PrintPreviewShortcut.TryOpen(dialog,e.IsRepeat);
        };
        string Reference()=>refs.SelectedIndex>0?(string)refs.SelectedItem:"";
        void SetPeriods(){
            var keys=Matches(Amount())
                .Select(r=>r.Period).Where(k=>k>0).ToHashSet();
            var periods=months.Where(m=>keys.Contains(m.Key)).DistinctBy(m=>m.Key).OrderBy(m=>m.Key).ToList();
            start.ItemsSource=end.ItemsSource=periods;
            start.SelectedIndex=periods.Count>0?0:-1;end.SelectedIndex=periods.Count-1;
            UpdateBalance();
        }
        void SetAmounts(){
            var choices=Matches(null).Where(r=>r.Amount.HasValue).Select(r=>r.Amount!.Value)
                .Distinct().Order().Select(value=>new DeductionAmountChoice(value)).ToList();
            choices.Insert(0,new(null));
            amounts.SelectionChanged-=AmountChanged;
            amounts.ItemsSource=choices;
            amounts.SelectedIndex=0;
            amounts.IsEnabled=choices.Count>1;
            amounts.SelectionChanged+=AmountChanged;
            SetPeriods();
        }
        void AmountChanged(object sender,SelectionChangedEventArgs e)=>SetPeriods();
        void ReferenceChanged(object sender,SelectionChangedEventArgs e)=>SetAmounts();
        void SetRefs(string initial){
            var options=records.Where(r=>r.Agency==(string?)entities.SelectedItem && r.Reference.Length>0)
                .Select(r=>r.Reference).DistinctBy(Arabic.CaseKey).Order().ToList();
            refs.SelectionChanged-=ReferenceChanged;
            refs.ItemsSource=new[]{"كل الإضبارات"}.Concat(options).ToList();
            refs.SelectedIndex=options.FindIndex(r=>Arabic.CaseKey(r)==Arabic.CaseKey(initial))+1;
            refs.IsEnabled=options.Count>0;
            refs.SelectionChanged+=ReferenceChanged;
            SetAmounts();
        }
        SetRefs(row.Reference);
        entities.SelectionChanged+=(_,_)=>SetRefs("");
        start.SelectionChanged+=(_,_)=>{if(start.SelectedItem is MonthInfo a && end.SelectedItem is MonthInfo b && a.Key>b.Key)end.SelectedItem=a;UpdateBalance();};
        end.SelectionChanged+=(_,_)=>{if(start.SelectedItem is MonthInfo a && end.SelectedItem is MonthInfo b && b.Key<a.Key)start.SelectedItem=b;UpdateBalance();};
        var name=Text(row.Name,17);
        name.SetResourceReference(ForegroundProperty,"DeskBrandText");
        sumLabel.SetResourceReference(ForegroundProperty,"DeskBrandSecondaryText");
        var totals=new DockPanel();
        DockPanel.SetDock(balance,Dock.Right);
        totals.Children.Add(balance);totals.Children.Add(sumLabel);
        var divider=new Border{Height=1,Margin=new Thickness(0,5,0,4)};
        divider.SetResourceReference(Border.BackgroundProperty,"DeskBrandLine");
        var banner=Box(Column(name,divider,totals),"DeskBrandSurface");
        banner.Padding=new Thickness(13,8,13,8);
        banner.Margin=new Thickness(0,0,0,8);
        banner.CornerRadius=new CornerRadius(10);

        StackPanel Field(string caption,ComboBox picker){
            AutomationProperties.SetName(picker,caption);
            picker.MinHeight=32;
            picker.Margin=new Thickness(0,3,0,0);
            picker.SetBinding(ToolTipProperty,new System.Windows.Data.Binding("SelectedItem"){Source=picker});
            return Column(Text(caption,12,true),picker);
        }
        var range=new Grid();
        range.ColumnDefinitions.Add(new ColumnDefinition());
        range.ColumnDefinitions.Add(new ColumnDefinition{Width=new GridLength(10)});
        range.ColumnDefinitions.Add(new ColumnDefinition());
        range.Children.Add(Field("من شهر",start));
        var until=Field("إلى شهر",end);
        Grid.SetColumn(until,2);range.Children.Add(until);
        var agencyField=Field("جهة الاستقطاع",entities);
        var referenceField=Field("رقم وتاريخ الإضبارة",refs);
        var amountField=Field("مبلغ الاستقطاع",amounts);
        agencyField.Margin=referenceField.Margin=amountField.Margin=new Thickness(0,0,0,4);

        var footer=new DockPanel();
        shortcut.Margin=new Thickness(5,0,0,0);
        DockPanel.SetDock(shortcut,Dock.Right);
        footer.Children.Add(shortcut);footer.Children.Add(coverage);
        var footerBand=new Border{Child=footer,BorderThickness=new Thickness(0,1,0,0),Padding=new Thickness(0,7,0,0),
            Margin=new Thickness(0,8,0,0)};
        footerBand.SetResourceReference(Border.BorderBrushProperty,"DeskLine");
        var body=new DockPanel{Margin=new Thickness(15,10,15,10)};
        DockPanel.SetDock(footerBand,Dock.Bottom);
        body.Children.Add(footerBand);body.Children.Add(Column(banner,agencyField,referenceField,amountField,range));
        dialog.Content=new ScrollViewer{Content=body,VerticalScrollBarVisibility=ScrollBarVisibility.Auto,
            HorizontalScrollBarVisibility=ScrollBarVisibility.Disabled};
        dialog.ShowDialog();
    }
}
