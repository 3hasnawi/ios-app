using System.IO;
using System.Windows;
using System.Windows.Controls;
using A=SalaryDesktop.Core;

namespace AnbarPayroll.Desktop;

public partial class MainWindow
{
    string? contractMonth;
    string ContractPeriod=>contractMonth??SelectedMonth?.Name??"";
    Button ContractImportButton()=>ButtonFor("استيراد رواتب العقود",async ()=>{
        var year=Choices(["2025","2024"]);
        if(!ConfirmForm("استيراد رواتب العقود","اختيار ملف Excel",Labeled("السنة",year,260),Text("ملف واحد للسنة، بأوراق مرقّمة من 1 إلى 12.")))return;
        int selected=year.SelectedIndex==1?2024:2025;
        var file=new Microsoft.Win32.OpenFileDialog{Filter="Excel (*.xlsx)|*.xlsx"};
        if(file.ShowDialog(this)!=true)return;
        var revision=store.Active;
        await Working(()=>store.ImportContractYear(revision,file.FileName,selected),"حُفظت رواتب العقود للسنة.",()=>{
            contractMonth=Arabic.Months[0]+" "+selected;ShowPage(WorkReports.ContractGuaranteeTitle);
        },kind:ActivityKind.Import);
    },FluentIcons.ArrowUpload);

    FrameworkElement ContractActions(A.BackupSnapshot source,string month,ContractBankMonth link,Sheet review)
    {
        var ledger=ContractSettlement.Read(source.SettingsPlists.GetValueOrDefault(ContractSettlement.Key));
        var saved=link.Record;
        var archive=ContractArchive.Read(source.SettingsPlists.GetValueOrDefault(ContractArchive.Key));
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
        var calendar=new System.Windows.Controls.Primitives.UniformGrid{Columns=6,Margin=new Thickness(0,4,0,7)};
        for(int i=1;i<=12;i++){
            var key=year*100+i;
            var label=Arabic.Months[i-1];
            bool exists=names.TryGetValue(key,out var name);
            var target=name??(label+" "+year);
            var record=ledger.GetValueOrDefault(target);
            if(key==active)record=saved;
            string status=!exists?"بانتظار البيانات":record?.ApprovedRows!=null?"✓ معتمد":record!=null?"قيد التسوية":"بانتظار الاعتماد";
            var tile=ButtonFor(label,()=>{contractMonth=target;ShowPage(WorkReports.ContractGuaranteeTitle);},primary:key==active);
            tile.Content=new TextBlock{Text=label+"\n"+status,TextAlignment=TextAlignment.Center};
            tile.VerticalContentAlignment=VerticalAlignment.Center;
            tile.Height=52;tile.Margin=new Thickness(2);tile.Padding=new Thickness(2);
            System.Windows.Automation.AutomationProperties.SetName(tile,label+" · "+status);
            calendar.Children.Add(tile);
        }
        async void Export(bool annual){
            try{
                if(store.Active!=Path.GetDirectoryName(source.SourcePath))throw new IOException("تغيّرت البيانات. أعد فتح القسم.");
                var report=await Task.Run(()=>annual?store.ApprovedContractYear(source,year):WorkReports.ApprovedContractList(source,month));
                if(page!=WorkReports.ContractGuaranteeTitle || ContractPeriod!=month || store.Active!=Path.GetDirectoryName(source.SourcePath))return;
                var title=WorkReports.ContractGuaranteeTitle+" · "+(annual?(report.Sheets.Count==12?"سنة ":"الأشهر المعتمدة من ")+year:month);
                new ReportWindow(report,title,true){Owner=this}.ShowDialog();
            }catch(Exception error){Error(error);}
        }
        var export=OptionsButton(menu=>{
            MenuAction(menu,"الشهر · "+month,()=>Export(false),saved?.ApprovedRows!=null);
            MenuAction(menu,(approved.Length==12?"السنة كاملة":"الأشهر المعتمدة")+" · "+approved.Length+" من 12",()=>Export(true),approved.Length>0);
        },FluentIcons.Eye);
        System.Windows.Automation.AutomationProperties.SetName(export,"معاينة وتصدير");
        export.Content=ButtonFor("معاينة وتصدير",()=>{},FluentIcons.Eye).Content;
        FrameworkElement Toolbar(params UIElement[] buttons){
            var result=Bar(Text(month,16,true));
            foreach(var button in buttons)result.Children.Add(button);
            if(archive.Approvals.TryGetValue(month,out var editions) && editions.Count>0){
                var archived=OptionsButton(menu=>{
                    foreach(var (record,index) in editions.Select((v,i)=>(v,i)).Reverse())
                        MenuAction(menu,$"اعتماد {index+1} · {Arabic.Money(record.Actual)}",()=>Guard(()=>{
                            new ReportWindow(WorkReports.ArchivedContractList(source,month,record),month,true){Owner=this}.ShowDialog();
                        }));
                },FluentIcons.Clock);
                archived.Content=ButtonFor("الاعتمادات المحفوظة",()=>{},FluentIcons.Clock).Content;
                result.Children.Add(archived);
            }
            var head=Bar(Text("سجل الأشهر",17,true),Text(approved.Length+" من 12 شهراً معتمداً"),PrintPreviewShortcut.Enable(export),ContractImportButton());
            var body=Column(head,calendar,result);
            if(names.ContainsKey(active)){
                decimal? namesTotal=saved?.NamesTotal;
                var totalRow=review.Rows.FirstOrDefault(r=>r.Length>=6 && Equals(r[2],"مجموع الأسماء"));
                if(namesTotal==null && totalRow?[5] is decimal raw)namesTotal=raw;
                decimal? paid=link.Linked?link.Transferred:saved?.Actual;
                string Money(decimal? value)=>value is {} n?Arabic.Money(n):"—";
                var stats=new System.Windows.Controls.Primitives.UniformGrid{Columns=3,Margin=new Thickness(3,3,3,6)};
                foreach(var (label,value) in new[]{("مجموع الأسماء",namesTotal),(link.Linked?"مبلغ كتاب التحويل المعتمد":"المحوّل · إدخال يدوي",paid),("فرق المحوّل عن الأسماء",paid-namesTotal)}){
                    var cell=Column(Text(label,13),Text(Money(value),16,true));
                    foreach(TextBlock t in cell.Children)t.TextAlignment=TextAlignment.Center;
                    stats.Children.Add(cell);
                }
                var strip=new Border{Child=stats,CornerRadius=new CornerRadius(8)};
                strip.SetResourceReference(BackgroundProperty,"DeskMonthFill");
                body.Children.Add(strip);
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
        if(!names.ContainsKey(active))return Toolbar(Text("بانتظار بيانات العقود لهذا الشهر."));
        if(link.Linked){
            var items=new List<UIElement>{Text(link.Status,15,true)};
            if(saved is {ApprovedRows:null})items.Add(ButtonFor("تسوية الضمان",()=>EditContractSettlement(source,month,link),FluentIcons.Settings));
            return Toolbar(items.ToArray());
        }
        if(saved?.ApprovedRows!=null)
            return Toolbar(Text("قائمة معتمدة",16,true),ButtonFor("إلغاء الاعتماد",()=>SetApproval(false),FluentIcons.Edit));
        var approve=ButtonFor("اعتماد القائمة",()=>SetApproval(true),FluentIcons.Checkmark,true);
        approve.IsEnabled=saved?.CanApprove==true;
        var settle=ButtonFor("تسوية الضمان",()=>EditContractSettlement(source,month,link),FluentIcons.Settings);
        return Toolbar(settle,approve);
    }

    Dictionary<int,string> contractPeriodNames=new();
    void ContractYearChanged(object sender,SelectionChangedEventArgs args)
    {
        if(page!=WorkReports.ContractGuaranteeTitle || ContractYearHeader.SelectedItem is not int year)return;
        int number=Math.Clamp(Arabic.Period(ContractPeriod)%100,1,12);
        contractMonth=contractPeriodNames.GetValueOrDefault(year*100+number)??(Arabic.Months[number-1]+" "+year);
        ShowPage(WorkReports.ContractGuaranteeTitle);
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
            const string clear="إلغاء تسويات الشهر";
            if(saved?.General is {} general && general!=0)modes.Add(allocate);
            if(saved!=null)modes.Add(clear);
            var mode=Choices(modes);
            if(modes.Contains(allocate))mode.SelectedItem=allocate;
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
            mode.SelectionChanged+=(_,_)=>Refresh();names.SelectionChanged+=(_,_)=>Refresh();Refresh();
            if(!ConfirmForm("تسوية ضمان العقود",link.Linked?"حفظ":"حفظ واعتماد عند المطابقة",Text(month+"　·　مجموع الأسماء "+Arabic.Money(people.Sum(p=>p.Total)??0)),Labeled("نوع التسوية",mode,340),actualField,personFields,Text("الفرق العام المتبقي　"+Arabic.Money(saved?.General??0))))return;
            ContractSettlement? next=null;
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
            }
            await Working(()=>store.SaveContractSettlement(source,month,next),next?.ApprovedRows!=null?"اعتُمدت قائمة الشهر.":next is {General:not 0}?"حُفظت التسوية. الفرق المتبقي "+Arabic.Money(next.General)+"؛ اختر الأسماء لتوزيعه.":"حُفظت تسوية الشهر.",()=>ShowPage(WorkReports.ContractGuaranteeTitle));
        }catch(Exception e){Error(e);}
    }
}
