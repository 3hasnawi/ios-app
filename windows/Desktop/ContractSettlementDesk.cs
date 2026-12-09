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

    WrapPanel ContractActions(A.BackupSnapshot source,string month,ContractBankMonth link)
    {
        var ledger=ContractSettlement.Read(source.SettingsPlists.GetValueOrDefault(ContractSettlement.Key));
        var saved=link.Record;
        var archive=ContractArchive.Read(source.SettingsPlists.GetValueOrDefault(ContractArchive.Key));
        var history=OptionsButton(menu=>{
            foreach(var name in ledger.Keys.Union(months.Select(m=>m.Name)).Union(archive.Sources.Keys).Union(archive.Approvals.Keys).DistinctBy(Arabic.Period).OrderByDescending(Arabic.Period)){
                var record=ledger.GetValueOrDefault(name);
                string state=record?.ApprovedRows!=null?"معتمد":record==null?"لم تبدأ التسوية":record.CanApprove?"جاهز للاعتماد":"قيد التسوية";
                if(ContractBankMonth.UsesBank(name))
                    state=name==month?link.Status:record is {BankManaged:true,ApprovedRows:not null}?"معتمد من كشف البنك":"قيد المطابقة المصرفية";
                if(record!=null && record.ApprovedRows==null && record.Actual!=record.NamesTotal)
                    state+=" · فرق الأسماء "+Arabic.Money(record.Actual-record.NamesTotal);
                MenuAction(menu,name+" · "+state,()=>{
                    contractMonth=name;ShowPage(WorkReports.ContractGuaranteeTitle);
                });
            }
        },FluentIcons.Clock);
        history.Content=ButtonFor("سجل الأشهر",()=>{},FluentIcons.Clock).Content;
        WrapPanel Toolbar(params UIElement[] buttons){
            var result=Bar(history,Text(month,15,true),ContractImportButton());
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
            return result;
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
        if(link.Linked){
            var linkedBar=Toolbar(Text(link.Status,15,true));
            if(link.Transferred is {} paid)linkedBar.Children.Add(Text("المحوّل من كشف المصرف　"+Arabic.Money(paid)));
            if(saved?.ApprovedRows!=null)linkedBar.Children.Add(PrintPreviewShortcut.Enable(ButtonFor("معاينة القائمة",()=>Guard(()=>{
                var fresh=store.Snapshot(month);
                new ReportWindow(WorkReports.ApprovedContractList(fresh,month),WorkReports.ContractGuaranteeTitle+" · "+month,true){Owner=this}.ShowDialog();
            }),FluentIcons.Eye,true)));
            else if(saved!=null)linkedBar.Children.Add(ButtonFor("تسوية الضمان",()=>EditContractSettlement(source,month,link),FluentIcons.Settings));
            return linkedBar;
        }
        if(saved?.ApprovedRows!=null)
            return Toolbar(Text("قائمة معتمدة",16,true),PrintPreviewShortcut.Enable(ButtonFor("معاينة القائمة",()=>Guard(()=>{
                if(store.Active!=Path.GetDirectoryName(source.SourcePath))throw new InvalidDataException("تغيّرت البيانات. أعد فتح القسم.");
                new ReportWindow(WorkReports.ApprovedContractList(source,month),WorkReports.ContractGuaranteeTitle+" · "+month,true){Owner=this}.ShowDialog();
            }),FluentIcons.Eye,true)),ButtonFor("إلغاء الاعتماد",()=>SetApproval(false),FluentIcons.Edit));
        var approve=ButtonFor("اعتماد القائمة",()=>SetApproval(true),FluentIcons.Checkmark,true);
        approve.IsEnabled=saved?.CanApprove==true;
        var bar=Toolbar(ButtonFor("تسوية الضمان",()=>EditContractSettlement(source,month,link),FluentIcons.Settings),approve);
        if(saved!=null)bar.Children.Add(Text("فرق المحوّل عن الأسماء　"+Arabic.Money(saved.Actual-saved.NamesTotal),14,true));
        return bar;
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
            var actual=new TextBox{Text=Arabic.Money(link.Transferred??saved?.Actual??bank.ContractContribution)};
            var choices=people.GroupBy(p=>(p.Name,p.Workplace)).Where(g=>g.Count()==1 && g.First().Total!=null)
                .Select(g=>g.First()).OrderBy(p=>p.Name).ToArray();
            var names=Choices(choices.Select(p=>p.Name+" · "+p.Workplace));
            names.IsTextSearchEnabled=true;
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
            if(!ConfirmForm("تسوية ضمان العقود","حفظ",Text(month+"　·　مجموع الأسماء "+Arabic.Money(people.Sum(p=>p.Total)??0)),Labeled("نوع التسوية",mode,340),actualField,personFields,Text("الفرق العام المتبقي　"+Arabic.Money(saved?.General??0))))return;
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
                next=ContractSettlement.Edit(people,saved,amount,p,finalAmount,allocating);
            }
            await Working(()=>store.SaveContractSettlement(source,month,next),"حُفظ دفتر تسويات ضمان العقود.",()=>ShowPage(WorkReports.ContractGuaranteeTitle));
        }catch(Exception e){Error(e);}
    }
}
