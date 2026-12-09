using System.IO;
using System.Windows;
using System.Windows.Controls;
using A=SalaryDesktop.Core;

namespace AnbarPayroll.Desktop;

public partial class MainWindow
{
    async void EditContractSettlement(A.BackupSnapshot source,string month)
    {
        try {
            var (bank,people)=await Task.Run(()=>A.BankStatementCalculator.ContractList(source,month));
            if(page!=WorkReports.ContractGuaranteeTitle || SelectedMonth?.Name!=month || store.Active!=Path.GetDirectoryName(source.SourcePath))return;
            var saved=ContractSettlement.Read(source.SettingsPlists.GetValueOrDefault(ContractSettlement.Key)).GetValueOrDefault(month);
            var modes=new List<string>{"تسوية عامة للشهر","تعديل مبلغ اسم"};
            if(saved!=null)modes.Add("إلغاء تسويات الشهر");
            var mode=Choices(modes);
            var actual=new TextBox{Text=Arabic.Money(saved?.Actual??bank.ContractContribution)};
            var choices=people.GroupBy(p=>(p.Name,p.Workplace)).Where(g=>g.Count()==1 && g.First().Total!=null)
                .Select(g=>g.First()).OrderBy(p=>p.Name).ToArray();
            var names=Choices(choices.Select(p=>p.Name+" · "+p.Workplace));
            names.IsTextSearchEnabled=true;
            var revised=new TextBox();
            var original=Text("",14);
            var personFields=Column(Labeled("الاسم ومحل العمل",names,340),original,Labeled("مبلغ الاسم بعد التسوية",revised,340));
            var actualField=Labeled("المبلغ المحوّل فعلياً",actual,340);
            void Refresh(){
                bool personMode=mode.SelectedIndex==1;
                personFields.Visibility=personMode?Visibility.Visible:Visibility.Collapsed;
                actualField.Visibility=mode.SelectedIndex==2?Visibility.Collapsed:Visibility.Visible;
                if(names.SelectedIndex is var i && i>=0 && i<choices.Length){
                    var p=choices[i];var changed=saved?.Entries.Find(e=>e.Name==p.Name && e.Workplace==p.Workplace);
                    original.Text="مبلغ الاسم الأصلي　"+Arabic.Money(p.Total!.Value);
                    revised.Text=Arabic.Money(changed?.Revised??p.Total.Value);
                }
            }
            mode.SelectionChanged+=(_,_)=>Refresh();names.SelectionChanged+=(_,_)=>Refresh();Refresh();
            if(!ConfirmForm("تسوية ضمان العقود","حفظ",Text(month+"　·　مجموع الأسماء "+Arabic.Money(people.Sum(p=>p.Total)??0)),Labeled("نوع التسوية",mode,340),actualField,personFields))return;
            ContractSettlement? next=null;
            if(mode.SelectedIndex!=2){
                var amount=A.PayrollSpreadsheet.ParseMoney(actual.Text)??throw new InvalidDataException("راجع المبلغ المحوّل.");
                var p=mode.SelectedIndex==1 ? choices.ElementAtOrDefault(names.SelectedIndex)??throw new InvalidDataException("اختر اسماً مميزاً.") : null;
                next=ContractSettlement.Edit(people,saved,amount,p,p==null?null:A.PayrollSpreadsheet.ParseMoney(revised.Text));
            }
            await Working(()=>store.SaveContractSettlement(source,month,next),"حُفظ دفتر تسويات ضمان العقود.",()=>ShowPage(WorkReports.ContractGuaranteeTitle));
        }catch(Exception e){Error(e);}
    }
}
