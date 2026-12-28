using AnbarPayroll;
using ClosedXML.Excel;
using A=SalaryDesktop.Core;

static class LeavePaymentChecks
{
    public static void Run(string folder,Action<bool,string> check)
    {
        var path=Path.Combine(folder,"leave-payments.xlsx");
        using(var workbook=new XLWorkbook()){
            var sheet=workbook.AddWorksheet("دفعات");
            string[] header=["الرتبة","الاسم","المبلغ","الشهر","السنة","الملاحظات"];
            for(int i=0;i<header.Length;i++)sheet.Cell(2,i+2).Value=header[i];
            for(int i=3;i<=5;i++){
                sheet.Cell(i,3).Value="أحمد مثال";
                sheet.Cell(i,4).Value=i==3?12345:7000;
                sheet.Cell(i,5).Value=i==3?"سنوات سابقة 2023":"اذار#2";
                sheet.Cell(i,6).Value=i==3?2022:2024;
                if(i!=3)sheet.Cell(i,7).Value=45;
            }
            workbook.SaveAs(path);
        }
        var incoming=A.LeaveRegister.Import(path);
        var store=new Store(Path.Combine(folder,"leave-source"),localSections:true);
        store.SaveLeavePayments(null,incoming);
        string revision=store.Active!;
        store.SaveLeavePayments(store.Snapshot(),A.LeaveRegister.Import(path));
        check(store.Active==revision && incoming.Select(r=>r.Id).Distinct().Count()==3,"leave import retains repeated payments and is idempotent");
        var restored=new Store(Path.Combine(folder,"leave-restored"));
        restored.Import(store.Archive);
        var person=restored.SearchPeople("احمد مثال").Single();
        var rows=restored.EmployeeDetails(person.Name).Leave;
        check(person.Leave && !person.Payroll && rows.Count==3 && rows.Sum(r=>r.Amount)==26345 && rows.Count(r=>r.Note=="45")==2 &&
            rows.Single(r=>r.Year==2022).Month=="سنوات سابقة 2023","standalone leave register restores and matches name, note, date and amount without payroll");
        restored.ApplyExcel(new("أيلول 2026",[],[new("أيلول 2026",person.Name,"جهة تجريبية",25,"","")],[]),restored.Active);
        check(restored.SearchPeople("احمد مثال").Single() is {Leave:true,Deductions:true} && restored.EmployeeDetails(person.Name).Leave.Count==3,
            "deduction import preserves leave payments alongside other results for the same name");
        var next=Path.Combine(folder,"next-leave.xlsx");
        using(var workbook=new XLWorkbook(path)){
            var sheet=workbook.Worksheet(1);
            sheet.Row(5).Delete();
            sheet.Cell(4,5).Value="نيسان";
            workbook.SaveAs(next);
        }
        var nextRows=A.LeaveRegister.Import(next);
        restored.SaveLeavePayments(restored.Snapshot(),nextRows);
        var appended=restored.EmployeeDetails(person.Name).Leave;
        check(appended.Count==4 && appended.Count(r=>r.Month=="نيسان")==1,"append a second workbook with overlapping rows");
        restored.SaveLeavePayments(restored.Snapshot(),nextRows,true);
        var replaced=restored.EmployeeDetails(person.Name).Leave;
        check(replaced.Count==2 && replaced.All(nextRows.Contains) && restored.SearchPeople(person.Name).Single().Deductions,
            "replace the leave register with the full second workbook and preserve other sections");
    }
}
