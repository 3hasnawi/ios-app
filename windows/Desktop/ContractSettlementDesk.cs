using System.IO;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Automation;
using A=SalaryDesktop.Core;

namespace AnbarPayroll.Desktop;

public partial class MainWindow
{
    string? contractMonth;
    string ContractPeriod=>contractMonth??SelectedMonth?.Name??"";
    Button ContractImportButton()=>ButtonFor("استيراد رواتب العقود",ImportContractPayroll,FluentIcons.ArrowUpload);
    async void ImportContractPayroll(){
        var year=Choices(ContractArchive.ImportYears.Select(y=>y.ToString()));
        if(!InputForm("استيراد رواتب العقود","اختيار ملف Excel",Labeled("السنة",year,260),Text("لسنة 2023 اختر ملفاً بورقتي 11 و12. لسنتي 2024 و2025 اختر الأوراق 1 إلى 12.")))return;
        int selected=ContractArchive.ImportYears[year.SelectedIndex];
        var file=new Microsoft.Win32.OpenFileDialog{Filter="Excel (*.xlsx)|*.xlsx"};
        if(file.ShowDialog(this)!=true)return;
        var revision=store.Active;
        await Working(()=>store.ImportContractYear(revision,file.FileName,selected),"حُفظت رواتب العقود للسنة.",()=>{
            contractMonth=Arabic.Months[ContractArchive.FirstMonth(selected)-1]+" "+selected;ShowPage(WorkReports.ContractGuaranteeTitle);
        },kind:ActivityKind.Import);
    }

    FrameworkElement ContractActions(ContractPaymentBook book,string month,ContractBankMonth link,Sheet review,ContractSettlement.Suggestion? suggestion,TextBox search)
    {
        var source=book.Source;
        var ledger=book.Ledger;
        var saved=link.Record;
        var archive=book.Archive;
        var names=ledger.Keys.Concat(source.Months.Select(m=>m.Name)).Concat(archive.Sources.Keys).Concat(archive.Approvals.Keys)
            .Where(n=>Arabic.Period(n)>0).DistinctBy(Arabic.Period).ToDictionary(Arabic.Period,n=>n);
        int active=Arabic.Period(month),year=active/100;
        var years=names.Keys.Select(k=>k/100).Append(year).Distinct().OrderDescending().ToArray();
        ContractYearHeader.SelectionChanged-=ContractYearChanged;
        ContractYearHeader.ItemsSource=years;
        ContractYearHeader.SelectedItem=year;
        ContractYearHeader.SelectionChanged+=ContractYearChanged;
        contractPeriodNames=names;
        var approved=ledger.Where(p=>p.Value.ApprovedRows!=null && Arabic.Period(p.Key)/100==year).ToArray();
        var monthPicker=ContractMonthPicker(active%100,number=>{
            int period=year*100+number;
            if(!names.TryGetValue(period,out var target))return ContractMonthState.NoData;
            var record=period==active?saved:ledger.GetValueOrDefault(target);
            return record?.ApprovedRows!=null?ContractMonthState.Approved:
                record!=null?ContractMonthState.InSettlement:ContractMonthState.Pending;
        },number=>SelectContractMonth(year,number),ContractArchive.FirstMonth(year));
        int yearMonths=12-ContractArchive.FirstMonth(year)+1;
        async void Export(bool annual){
            try{
                if(store.Active!=Path.GetDirectoryName(source.SourcePath))throw new IOException("تغيّرت البيانات. أعد فتح القسم.");
                var report=await Task.Run(()=>annual?store.ApprovedContractYear(source,year):WorkReports.ApprovedContractList(source,month));
                if(page!=WorkReports.ContractGuaranteeTitle || ContractPeriod!=month || store.Active!=Path.GetDirectoryName(source.SourcePath))return;
                var title=WorkReports.ContractGuaranteeTitle+" · "+(annual?(report.Sheets.Count==yearMonths?"سنة ":"الأشهر المعتمدة من ")+year:month);
                new ReportWindow(report,title,true){Owner=this}.ShowDialog();
            }catch(Exception error){Error(error);}
        }
        var export=OptionsButton(menu=>{
            MenuAction(menu,"الشهر · "+month,()=>Export(false),saved?.ApprovedRows!=null);
            MenuAction(menu,(approved.Length==yearMonths?"السنة كاملة":"الأشهر المعتمدة")+" · "+approved.Length+" من "+yearMonths,()=>Export(true),approved.Length>0);
        },FluentIcons.Eye);
        System.Windows.Automation.AutomationProperties.SetName(export,"معاينة وتصدير");
        export.Content=ButtonFor("معاينة وتصدير",()=>{},FluentIcons.Eye).Content;

        var statisticsYears=ledger.Where(p=>p.Value.ApprovedRows!=null)
            .Select(p=>Arabic.Period(p.Key)/100).Distinct().OrderDescending().ToArray();
        async void ShowStatistics(int? selectedYear){
            try{
                var report=await Task.Run(()=>store.ContractStatistics(source,selectedYear));
                if(page==WorkReports.ContractGuaranteeTitle && ContractPeriod==month && store.Active==Path.GetDirectoryName(source.SourcePath))
                    new ReportWindow(report,report.Sheets[0].Title,true){Owner=this}.ShowDialog();
            }catch(Exception error){Error(error);}
        }
        var statistics=OptionsButton(menu=>{
            foreach(int y in statisticsYears)MenuAction(menu,y.ToString(),()=>ShowStatistics(y));
            MenuAction(menu,"كل السنوات",()=>ShowStatistics(null));
        },FluentIcons.DataPie);
        statistics.Content=ButtonFor("احصائيات",()=>{},FluentIcons.DataPie).Content;
        statistics.IsEnabled=statisticsYears.Length>0;
        System.Windows.Automation.AutomationProperties.SetName(statistics,"احصائيات");
        var more=OptionsButton(menu=>{
            MenuAction(menu,"بحث في تسديدات كل السنوات",()=>ShowContractPayments(source,month));
            MenuAction(menu,"استيراد رواتب العقود",ImportContractPayroll);
            if(archive.Approvals.TryGetValue(month,out var editions) && editions.Count>0){
                var history=new MenuItem{Header="الاعتمادات المحفوظة"};
                foreach(var (record,index) in editions.Select((v,i)=>(v,i)).Reverse()){
                    var item=new MenuItem{Header=$"اعتماد {index+1} · {Arabic.Money(record.Actual)}"};
                    item.Click+=(_,_)=>Guard(()=>new ReportWindow(WorkReports.ArchivedContractList(source,month,record),month,true){Owner=this}.ShowDialog());
                    history.Items.Add(item);
                }
                menu.Items.Add(history);
            }
        });
        more.Content=ButtonFor("المزيد",()=>{},FluentIcons.ChevronDown).Content;
        System.Windows.Automation.AutomationProperties.SetName(more,"المزيد من خيارات العقود");

        async void ChooseSource(bool fromLetter,decimal? letter){
            try{
                if(fromLetter && letter==null){
                    if(!InputForm("انتظار كتاب التحويل","استخدام الكتاب عند اعتماده",Text(month+" · ستنتظر القائمة مبلغ الكتاب. تبقى الاعتمادات السابقة في السجل.")))return;
                    await Working(()=>store.WaitForContractLetter(source,month),"بانتظار اعتماد كتاب التحويل.",()=>ShowPage(WorkReports.ContractGuaranteeTitle));
                    return;
                }
                decimal amount;
                if(fromLetter){
                    if(letter is not {} value || !InputForm("استخدام كتاب التحويل", "اعتماد المصدر",
                        Text(month+" · مبلغ الكتاب "+Arabic.Money(value)),Text("ستُراجع قائمة الأسماء على مبلغ الكتاب، وتُعتمد عند المطابقة.")))return;
                    amount=value;
                }else{
                    var input=new TextBox();
                    if(!InputForm("تسوية يدوية · "+month,"حفظ واعتماد عند المطابقة",
                        Labeled("المبلغ المحوّل فعلياً",input,285),Text("يبقى هذا المبلغ مصدر الشهر حتى تختار كتاب التحويل.")))return;
                    amount=A.PayrollSpreadsheet.ParseMoney(input.Text)??throw new InvalidDataException("أدخل المبلغ المحوّل فعلياً.");
                }
                await Working(()=>{
                    var people=ContractArchive.List(source,month).People;
                    var next=ContractSettlement.ChooseSource(people,ledger.GetValueOrDefault(month),amount,fromLetter);
                    store.SaveContractSettlement(source,month,next);
                },"حُفظ مصدر مبلغ الشهر.",()=>ShowPage(WorkReports.ContractGuaranteeTitle));
            }catch(Exception ex){Error(ex);}
        }
        FrameworkElement Toolbar(string status,params Button[] actions){
            var caption=Text(status,14);
            caption.Margin=new Thickness(8,0,8,0);
            var controls=new StackPanel{Orientation=Orientation.Horizontal};
            controls.Children.Add(monthPicker);
            if(ContractBankMonth.UsesBank(month) && source.Months.Any(m=>m.Name==month && m.EmployeeCount>0)){
                var sourcePicker=OptionsButton(menu=>{
                    var letter=link.Linked?link.Transferred:link.AvailableLetter;
                    MenuAction(menu,letter is {} amount?"كتاب التحويل · "+Arabic.Money(amount):"كتاب التحويل · بانتظار الاعتماد",
                        ()=>ChooseSource(true,letter),!link.Linked);
                    MenuAction(menu,"إدخال المحوّل يدوياً",()=>ChooseSource(false,null),link.Linked);
                });
                sourcePicker.Content=ButtonFor("مصدر المبلغ",()=>{},FluentIcons.ChevronDown).Content;
                System.Windows.Automation.AutomationProperties.SetName(sourcePicker,"مصدر مبلغ الشهر");
                controls.Children.Add(sourcePicker);
            }
            foreach(var action in actions)controls.Children.Add(action);
            var searchField=review.Rows.Any(r=>r[0]!=null)?ContractSearchField(search):null;
            var tools=new StackPanel{Orientation=Orientation.Horizontal};
            tools.Children.Add(PrintPreviewShortcut.Enable(export));tools.Children.Add(statistics);tools.Children.Add(more);
            var header=new Grid();
            header.ColumnDefinitions.Add(new(){Width=new GridLength(1,GridUnitType.Star)});
            header.ColumnDefinitions.Add(new(){Width=GridLength.Auto});
            Grid.SetColumn(tools,1);
            header.Children.Add(controls);
            header.Children.Add(tools);
            // Status and search may move below the commands, never a second line of buttons.
            var fields=new DockPanel();
            if(searchField!=null){DockPanel.SetDock(searchField,Dock.Right);fields.Children.Add(searchField);}
            fields.Children.Add(caption);
            var body=Column(new CommandStrip{Content=header},fields);
            void PlaceFields(){
                double width=body.ActualWidth;
                if(width<=0)return;
                var natural=new Size(double.PositiveInfinity,double.PositiveInfinity);
                fields.Measure(natural);
                double commands=controls.Children.Cast<FrameworkElement>().Where(x=>x!=fields).Sum(x=>x.DesiredSize.Width)+tools.DesiredSize.Width;
                bool inline=commands+fields.DesiredSize.Width+18<=width;
                if(inline && fields.Parent==body){
                    body.Children.Remove(fields);controls.Children.Insert(1,fields);
                }else if(!inline && fields.Parent==controls){
                    controls.Children.Remove(fields);body.Children.Insert(1,fields);
                }
            }
            body.SizeChanged+=(_,e)=>{if(e.WidthChanged)PlaceFields();};
            body.Loaded+=(_,_)=>PlaceFields();
            if(names.ContainsKey(active)){
                decimal? namesTotal=saved?.NamesTotal;
                var totalRow=review.Rows.FirstOrDefault(r=>r.Length>=6 && r[0]==null && (Equals(r[2],"مجموع الأسماء") || Equals(r[2],"مجموع القيم المتاحة")));
                bool partial=Equals(totalRow?[2],"مجموع القيم المتاحة") && totalRow?[5] is decimal;
                if(totalRow?[5] is decimal raw && (namesTotal==null || review.Rows.Any(r=>Equals(r[2],"تغيّر أساس التسوية · تحتاج مراجعة"))))namesTotal=raw;
                decimal? paid=link.Linked?link.Transferred:saved?.Actual;
                string Money(decimal? value)=>value is {} n?Arabic.Money(n):"—";
                var metrics=BatchMetrics(2,true,(partial?"مجموع الأسماء المقروءة":"مجموع الأسماء",Money(namesTotal)),
                    (link.Linked?"مبلغ كتاب التحويل المعتمد":"المحوّل يدوياً",Money(paid)),(partial?"الفرق الأولي":"الفرق",Money(paid-namesTotal)));
                var strip=new Border{Child=metrics,Padding=new Thickness(4,6,4,6),Margin=new Thickness(0,5,0,5),CornerRadius=new CornerRadius(15)};
                strip.SetResourceReference(Border.BackgroundProperty,"DeskGlassFill");
                body.Children.Add(strip);
            }
            if(suggestion is {} offer && saved!=null){
                var proposal=ContractProposal(offer,saved.Actual);
                var card=Box(proposal);
                string accept=offer.Remaining==0?"قبول الاقتراح واعتماد الشهر":"قبول التسوية الجزئية";
                proposal.Children.Add(CommandRow(ButtonFor(accept,async ()=>await Working(()=>{
                    var people=ContractArchive.List(source,month).People;
                    store.SaveContractSettlement(source,month,saved.Accept(month,people,offer));
                },offer.Remaining==0?"اعتُمد الشهر.":"حُفظت التسوية الجزئية.",()=>ShowPage(WorkReports.ContractGuaranteeTitle)),FluentIcons.Checkmark,true),
                    ButtonFor("رفض الاقتراح",()=>card.Visibility=Visibility.Collapsed)));
                body.Children.Add(card);
            }
            return body;
        }
        async void SetApproval(bool approve)
        {
            if(saved==null)return;
            try {
                var title=approve?"اعتماد قائمة العقود":"إلغاء اعتماد القائمة";
                if(!ConfirmForm(title,title,Text(month+"　·　"+Arabic.Money(saved.Actual))))return;
                await Working(()=>{
                    var next=approve?saved.Approve(ContractArchive.List(source,month).People):saved with {ApprovedRows=null};
                    store.SaveContractSettlement(source,month,next);
                },approve?"اعتُمدت القائمة.":"أعيد فتح القائمة للتعديل.",()=>ShowPage(WorkReports.ContractGuaranteeTitle));
            } catch(Exception ex){Error(ex);}
        }
        if(!names.ContainsKey(active))return Toolbar("بانتظار بيانات العقود لهذا الشهر.");
        if(link.Linked){
            return saved is {ApprovedRows:null}
                ? Toolbar(link.Status,ButtonFor("تسوية الضمان",()=>EditContractSettlement(source,month,link),FluentIcons.Settings))
                : Toolbar(link.Status);
        }
        if(saved?.ApprovedRows!=null)
            return Toolbar("قائمة معتمدة",ButtonFor("إلغاء الاعتماد",()=>SetApproval(false),FluentIcons.Edit));
        var approve=ButtonFor("اعتماد القائمة",()=>SetApproval(true),FluentIcons.Checkmark,true);
        approve.IsEnabled=saved?.CanApprove==true;
        var settle=ButtonFor("تسوية الضمان",()=>EditContractSettlement(source,month,link),FluentIcons.Settings);
        return Toolbar(saved==null?"لم تبدأ التسوية":saved.CanApprove?"جاهز للاعتماد":"قيد التسوية",settle,approve);
    }

    internal enum ContractMonthState { NoData, Pending, InSettlement, Approved }

    internal static Button ContractMonthPicker(int active,Func<int,ContractMonthState> stateFor,Action<int> select,int firstMonth=1)
    {
        var picker=OptionsButton(menu=>{
            for(int index=firstMonth;index<=12;index++){
                int number=index;
                string month=Arabic.Months[number-1];
                var state=stateFor(number);
                string status=state switch{
                    ContractMonthState.Approved=>"معتمد",
                    ContractMonthState.InSettlement=>"قيد التسوية",
                    ContractMonthState.NoData=>"بانتظار البيانات",
                    _=>"بانتظار الاعتماد"
                };
                bool approved=state==ContractMonthState.Approved;
                var row=new Grid();
                row.ColumnDefinitions.Add(new ColumnDefinition());
                row.ColumnDefinitions.Add(new ColumnDefinition{Width=GridLength.Auto});
                var name=Text(month,14,number==active);
                name.Margin=new Thickness(0,0,16,0);
                row.Children.Add(name);
                var badge=new StackPanel{Orientation=Orientation.Horizontal,VerticalAlignment=VerticalAlignment.Center};
                if(approved){
                    var check=Glyph(FluentIcons.Checkmark);
                    check.FontSize=10;
                    check.SetResourceReference(ForegroundProperty,"DeskActivitySuccess");
                    var seal=new Border{Width=16,Height=16,CornerRadius=new CornerRadius(8),BorderThickness=new Thickness(1.5),
                        Margin=new Thickness(0,0,4,0),Child=check,VerticalAlignment=VerticalAlignment.Center};
                    seal.SetResourceReference(Border.BorderBrushProperty,"DeskActivitySuccess");
                    badge.Children.Add(seal);
                }
                var caption=Text(status,12,approved);
                caption.SetResourceReference(TextBlock.ForegroundProperty,approved?"DeskActivitySuccess":"DeskDim");
                badge.Children.Add(caption);
                Grid.SetColumn(badge,1);row.Children.Add(badge);
                var item=new MenuItem{Header=row,IsChecked=number==active};
                item.SetResourceReference(TemplateProperty,"ContractMonthMenuRow");
                AutomationProperties.SetName(item,month+"، "+status);
                if(number==active)AutomationProperties.SetItemStatus(item,"الشهر المحدد");
                item.Click+=(_,_)=>{if(number!=active)select(number);};
                menu.Items.Add(item);
            }
        });
        string label=active is >=1 and <=12?Arabic.Months[active-1]:"اختيار الشهر";
        picker.Content=ButtonFor(label,()=>{},FluentIcons.ChevronDown).Content;
        AutomationProperties.SetName(picker,"اختيار الشهر · "+label);
        var popup=picker.ContextMenu!;
        popup.MinWidth=214;
        popup.Placement=PlacementMode.Custom;
        popup.CustomPopupPlacementCallback=(size,anchor,_)=>{
            // نقطة الأصل في الحقل العربي قد تقع عند حافته اليمنى؛ نحسب مركزه بإحداثيات الشاشة.
            double center=picker.PointToScreen(new Point(picker.ActualWidth/2,0)).X-picker.PointToScreen(new Point()).X;
            double x=center-size.Width/2;
            return [new CustomPopupPlacement(new Point(x,anchor.Height+3),PopupPrimaryAxis.Horizontal),
                new CustomPopupPlacement(new Point(x,-size.Height-3),PopupPrimaryAxis.Horizontal)];
        };
        return picker;
    }

    Dictionary<int,string> contractPeriodNames=new();
    void SelectContractMonth(int year,int number)
    {
        contractMonth=contractPeriodNames.GetValueOrDefault(year*100+number)??(Arabic.Months[number-1]+" "+year);
        ShowPage(WorkReports.ContractGuaranteeTitle);
    }
    void ContractYearChanged(object sender,SelectionChangedEventArgs args)
    {
        if(page!=WorkReports.ContractGuaranteeTitle || ContractYearHeader.SelectedItem is not int year)return;
        int number=Math.Clamp(Arabic.Period(ContractPeriod)%100,ContractArchive.FirstMonth(year),12);
        SelectContractMonth(year,number);
    }

    static StackPanel ContractProposal(ContractSettlement.Suggestion offer,decimal actual)
    {
        var rows=new StackPanel();
        foreach(var line in offer.Lines){
            string person=string.IsNullOrWhiteSpace(line.Person.Workplace)?line.Person.Name:line.Person.Name+" · "+line.Person.Workplace;
            rows.Children.Add(Text(person,14,true));
            if(line.PaidWithholding is {} paid && line.BeforeWithholding is {} before){
                rows.Children.Add(Text("١٢٪　قبل "+Arabic.Money(decimal.Round(line.Before-before,3,MidpointRounding.AwayFromZero))+"　·　بعد "+Arabic.Money(line.After-paid),13));
                rows.Children.Add(Text("٥٪　قبل "+Arabic.Money(decimal.Round(before,3,MidpointRounding.AwayFromZero))+"　·　بعد "+Arabic.Money(paid),13));
            }
            rows.Children.Add(Text("قبل　"+Arabic.Money(line.Before)+"　·　بعد　"+Arabic.Money(line.After),13));
        }
        var scroll=new ScrollViewer{Content=rows,MaxHeight=145,VerticalScrollBarVisibility=ScrollBarVisibility.Auto};
        string title=offer.WithholdingTarget is {} withheld
            ? "تقريب حصص الأسماء　·　١٢٪ "+Arabic.Money(actual-withheld)+"　·　٥٪ "+Arabic.Money(withheld)
            : "اقتراح تسوية الفرق";
        return Column(Text(title,15,true),scroll,
            Text("صافي التعديل　"+Arabic.Money(offer.Adjustment)+"　·　المتبقي　"+Arabic.Money(offer.Remaining),14));
    }

    async void EditContractSettlement(A.BackupSnapshot source,string month,ContractBankMonth link)
    {
        try {
            var (bank,people)=await Task.Run(()=>ContractArchive.List(source,month));
            if(page!=WorkReports.ContractGuaranteeTitle || ContractPeriod!=month || store.Active!=Path.GetDirectoryName(source.SourcePath))return;
            var saved=link.Record;
            if(link.Linked && (link.Transferred==null || saved?.ApprovedRows!=null))return;
            var modes=new List<string>{"تسوية عامة للشهر","تعديل مبلغ اسم"};
            const string allocate="توزيع الفرق العام على اسم";
            bool keepManual=!link.Linked && ContractBankMonth.UsesBank(month);
            string clear=keepManual?"مسح تعديلات الأسماء":"إلغاء تسويات الشهر";
            if(saved?.General is {} general && general!=0)modes.Add(allocate);
            if(saved!=null)modes.Add(clear);
            var mode=Choices(modes);
            mode.SelectedIndex=0;
            var actual=new TextBox{Text=(link.Transferred??saved?.Actual) is decimal known ? Arabic.Money(known) : ""};
            var choices=people.GroupBy(p=>(p.Name,p.Workplace)).Where(g=>g.Count()==1 && g.First().Total!=null)
                .Select(g=>g.First()).OrderBy(p=>p.Name).ToArray();
            var names=Choices(choices.Select(p=>p.Name+" · "+p.Workplace));
            names.IsTextSearchEnabled=true;
            names.SelectedIndex=-1;
            var revised=new TextBox();
            var original=Text("",14);
            var revisedField=Labeled("مبلغ الاسم بعد التسوية",revised,340);
            var portion=new TextBox{Text=Arabic.Money(Math.Abs(saved?.General??0))};
            var portionField=Labeled("حصة الاسم من الفرق",portion,340);
            var personFields=Column(Labeled("الاسم ومحل العمل",names,340),original,revisedField,portionField);
            var actualField=Labeled("المبلغ المحوّل فعلياً",actual,340);
            var preview=new ContentControl();
            var consent=new CheckBox{Content="تطبيق التوزيع المقترح عند الحفظ"};
            ContractSettlement.Suggestion? displayed=null;
            int previewVersion=0;
            async void PreviewAmount(){
                int version=++previewVersion;
                displayed=null;
                consent.IsChecked=false;
                preview.Content=null;
                consent.Visibility=Visibility.Collapsed;
                if(mode.SelectedIndex==0 && A.PayrollSpreadsheet.ParseMoney(actual.Text) is {} amount && amount>=0){
                    try{
                        await Task.Delay(150);
                        if(version!=previewVersion)return;
                        var offer=await Task.Run(()=>ContractSettlement.Edit(people,saved,amount,null,null).Suggest(month,people));
                        if(version!=previewVersion)return;
                        displayed=offer;
                    }catch(InvalidDataException){return;}
                }
                preview.Content=displayed==null?null:ContractProposal(displayed,A.PayrollSpreadsheet.ParseMoney(actual.Text)!.Value);
                consent.Visibility=displayed==null?Visibility.Collapsed:Visibility.Visible;
            }
            void Refresh(){
                bool personMode=mode.SelectedIndex==1 || Equals(mode.SelectedItem,allocate);
                personFields.Visibility=personMode?Visibility.Visible:Visibility.Collapsed;
                actual.IsReadOnly=link.Linked || Equals(mode.SelectedItem,allocate);
                revisedField.Visibility=Equals(mode.SelectedItem,allocate)?Visibility.Collapsed:Visibility.Visible;
                portionField.Visibility=Equals(mode.SelectedItem,allocate)?Visibility.Visible:Visibility.Collapsed;
                if(actual.IsReadOnly)actual.Text=Arabic.Money(link.Transferred??saved!.Actual);
                actualField.Visibility=Equals(mode.SelectedItem,clear)?Visibility.Collapsed:Visibility.Visible;
                if(names.SelectedIndex is var i && i>=0 && i<choices.Length){
                    var p=choices[i];var changed=saved?.Entries.Find(e=>e.Name==p.Name && e.Workplace==p.Workplace);
                    original.Text="مبلغ الاسم الأصلي　"+Arabic.Money(p.Total!.Value);
                    revised.Text=Arabic.Money(changed?.Revised??p.Total.Value);
                }
            }
            actual.TextChanged+=(_,_)=>PreviewAmount();
            mode.SelectionChanged+=(_,_)=>{Refresh();PreviewAmount();};names.SelectionChanged+=(_,_)=>Refresh();Refresh();PreviewAmount();
            bool confirmed=InputForm("تسوية ضمان العقود",link.Linked?"حفظ":"حفظ واعتماد عند المطابقة",
                Text(month+"　·　مجموع الأسماء "+Arabic.Money(saved?.NamesTotal??people.Sum(p=>p.Total)??0)),
                Labeled("نوع التسوية",mode,340),actualField,personFields,preview,consent);
            previewVersion++;
            if(!confirmed)return;
            ContractSettlement? next=null;
            if(Equals(mode.SelectedItem,clear) && keepManual && saved!=null)next=ContractSettlement.Edit(people,null,saved.Actual,null,null);
            if(!Equals(mode.SelectedItem,clear)){
                var amount=A.PayrollSpreadsheet.ParseMoney(actual.Text)??throw new InvalidDataException("راجع المبلغ المحوّل.");
                bool allocating=Equals(mode.SelectedItem,allocate);
                if(allocating)amount=saved!.Actual;
                var p=mode.SelectedIndex==1 || allocating ? choices.ElementAtOrDefault(names.SelectedIndex)??throw new InvalidDataException("اختر اسماً مميزاً.") : null;
                decimal? finalAmount=A.PayrollSpreadsheet.ParseMoney(revised.Text);
                if(allocating && p!=null){
                    var part=A.PayrollSpreadsheet.ParseMoney(portion.Text)??throw new InvalidDataException("راجع حصة الاسم من الفرق.");
                    var prior=saved!.Entries.Find(e=>e.Name==p.Name && e.Workplace==p.Workplace)?.Revised??p.Total;
                    finalAmount=prior+Math.Sign(saved.General)*part;
                }
                next=ContractSettlement.Settle(people,saved,amount,p,finalAmount,allocating,!link.Linked);
                if(mode.SelectedIndex==0 && consent.IsChecked==true && displayed!=null)next=next.Accept(month,people,displayed);
            }
            await Working(()=>store.SaveContractSettlement(source,month,next),next?.ApprovedRows!=null?"اعتُمدت قائمة الشهر.":next is {General:not 0}?"حُفظت التسوية. الفرق المتبقي "+Arabic.Money(next.General)+".":"حُفظت تسوية الشهر.",()=>ShowPage(WorkReports.ContractGuaranteeTitle));
        }catch(Exception e){Error(e);}
    }
}
