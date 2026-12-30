using System.Text.Json;
using AnbarPayroll;
using A=SalaryDesktop.Core;

static class MobileTaxChecks
{
    sealed class ExportProgress:IProgress<double>
    {
        public double Last {get;private set;}
        public void Report(double value){
            if(value<Last || value>1)throw new Exception("Invalid backup progress");
            Last=value;
        }
    }
    internal static void Run(string dir)
    {
        var root=Directory.CreateTempSubdirectory("tax-ledger-");
        try{
            var store=new Store(root.FullName);
            const string month="كانون الأول 2026";
            void Payroll(string period, int amount){
                var items=JsonSerializer.SerializeToUtf8Bytes(new Dictionary<string,decimal>{{"شركة عراق الجوال",amount*3/4},{"عراق الجوال الإضافي",amount/4}});
                store.ApplyExcel(new(period,[new A.Employee(period,"منتسب تجريبي","ضابط","قسم تجريبي",1000,items,TrustCashChecks.Card,null)],[],[]),store.Active);
            }
            var day=new DateOnly(2026,12,1);
            var period=new A.BankPeriod(Guid.NewGuid(),month,day,day.AddDays(30),0,"أ","ب",null,null,[]);
            SortedDictionary<int,A.MobileTaxMonth> Rows(Store s)=>A.MobileTaxLedger.Read(s.Snapshot().SettingsPlists.GetValueOrDefault(A.BankReconciliation.SettingsKey));
            Payroll(month,1000000);
            store.SaveBank(store.Snapshot(),[period]);
            if(Rows(store).Count!=0)throw new Exception("Draft posted a tax month");
            var confirmed=A.BankReconciliation.Confirm(period,DateTime.UtcNow);
            store.SaveBank(store.Snapshot(),[confirmed]);
            if(Rows(store).Count!=0)throw new Exception("Bank reconciliation posted a transfer approval");
            var statement=A.BankStatementCalculator.Calculate(store.Snapshot(month),month);
            var tax=A.MobileTaxLedger.FromFood(202612,statement.FoodPayrollTotal!.Value);
            var approval=new MonthlyApproval(Guid.NewGuid(),202612,month,1,null,200,
                [new("a","جهة تجريبية أ",100,150,0,["كتاب أ"],[]),new("b","جهة تجريبية ب",100,50,0,["كتاب ب"],[])],
                [],"دافع تجريبي","",[],tax,[new("اختبار","csv",[1,2,3]),new("كتاب","pdf",[4,5,6])]);
            store.PersistApproval(store.Snapshot(),approval,false);
            if(store.Snapshot().Version!=16)throw new Exception("Approval saved in a legacy format");
            var saved=Rows(store)[202612];
            if(approval.Covered!=approval.Required || approval.Rows.Count(r=>r.Difference!=0)!=2)throw new Exception("Offsetting mismatch was hidden");
            store.ChangeApproval(store.Snapshot(),approval,true);
            if(store.Snapshot().Version!=16)throw new Exception("Cancelled history lost its version protection");
            if(Rows(store).ContainsKey(202612))throw new Exception("Cancelled amount still in tax register");
            approval=approval with{Id=Guid.NewGuid(),ApprovedAt=3};
            store.PersistApproval(store.Snapshot(),approval,false);
            if(MonthlyApproval.Read(store.Snapshot()).Count(r=>r.CancelledAt==null)!=1)throw new Exception("Reapproval duplicated the active month");
            if(saved.Gross!=statement.Breakdown["شركة عراق الجوال"] || saved.Gross!=1000000 ||
               saved.Tax!=A.IndividualLetterPreparation.PayrollFigures("food_tax",statement).Total ||
               saved.Company!=A.IndividualLetterPreparation.PayrollFigures("food_company",statement).Total)
                throw new Exception("Tax month differs from the bank or transfer totals across food payroll items");
            if(saved.Bank!=970000 || saved.Tax!=17460 || saved.Company!=952540 || saved.Fiscal!=0 || saved.Judicial!=0)throw new Exception("Incorrect confirmed tax split");
            store.SaveBank(store.Snapshot(),[period]);
            Payroll(month,2000000);
            if(Rows(store).ContainsKey(202612)||MonthlyApproval.Read(store.Snapshot()).Any(r=>r.CancelledAt==null))throw new Exception("Re-import did not revoke derived records");
            saved=A.MobileTaxLedger.FromFood(202612,2000000);
            approval=approval with{Id=Guid.NewGuid(),ApprovedAt=4,Tax=saved};
            store.PersistApproval(store.Snapshot(),approval,false);
            store.SaveBank(store.Snapshot(),[confirmed]);
            for(int m=1;m<=12;m++)Payroll(Arabic.Months[m-1]+" 2027",250000);
            if(store.Snapshot(month).Employees.Count!=0 || Rows(store)[202612]!=saved)throw new Exception("Frozen amount changed after payroll retention");
            var old=new A.MobileTaxMonth(202505,1000,30,970,17.456m,0.03m,1m,951.514m);
            store.ImportMobileTax(store.Active,[old]);
            store.ImportMobileTax(store.Active,[old with{Tax=1}]);
            Directory.CreateDirectory(dir);
            string file=Path.Combine(dir,"tax-backup.zip");
            var progress=new ExportProgress();
            store.ExportBackup(file,progress);
            if(progress.Last!=1)throw new Exception("Backup copy did not report completion");
            var restored=new Store(Path.Combine(root.FullName,"restored"));restored.Import(file);
            if(Rows(restored)[202505]!=old || Rows(restored)[202612]!=saved)throw new Exception("Lost historical or approved amounts in backup");
            var frozen=MonthlyApproval.Read(restored.Snapshot()).Single(r=>r.CancelledAt==null);
            if(restored.Snapshot().Version!=16 || frozen.Id!=approval.Id || frozen.Rows[1].Difference!=50 ||
                !frozen.Files.Single(f=>f.Ext=="csv").Data.SequenceEqual(new byte[]{1,2,3}) ||
                !frozen.Files.Single(f=>f.Ext=="pdf").Data.SequenceEqual(new byte[]{4,5,6}))
                throw new Exception("Restored approval lost its frozen files or item differences");
            decimal[] amounts=[1200.45m,1200.5m];
            var reportRows=amounts.Select(x=>new object?[]{1,"شهر تجريبي",x}).ToList();
            reportRows.Add([null,"مجموع الفترة",amounts.Sum()]);
            var report=new Statement("قسم تجريبي",[new Sheet("أمانات ضريبية","كشف تجريبي",["ت","الشهر","المبلغ"],reportRows,2,0,ShowTotal:false)])
                {WideTable=true,WholeDinarAmounts=true};
            var html=report.Html();
            if(!html.Contains(">1,200</td>") || !html.Contains(">1,201</td>") || !html.Contains(">2,401</td>") || html.Contains("1,200."))
                throw new Exception("Tax preview must display whole dinars for amounts and their exact sum");
            var taxFile=Path.Combine(dir,"tax-display.xlsx");
            report.Excel(taxFile);
            using(var workbook=new ClosedXML.Excel.XLWorkbook(taxFile)){
                var cell=workbook.Worksheet(1).Cell("C5");
                if(cell.GetDouble()!=1200.5 || cell.Style.NumberFormat.Format!="#,##0" || workbook.Worksheet(1).Cell("C6").GetDouble()!=2400.95)
                    throw new Exception("Tax Excel must keep the underlying decimals and display whole dinars");
            }
            var history=new Store(Path.Combine(root.FullName,"history"));
            history.ImportMobileTax(history.Active,[old]);
            var historyFile=Path.Combine(dir,"history-only.zip");
            history.ExportBackup(historyFile);
            var historyRestored=new Store(Path.Combine(root.FullName,"history-restored"));
            historyRestored.Import(historyFile);
            if(historyRestored.Snapshot().Version>=16 || Rows(historyRestored)[202505]!=old)throw new Exception("Could not restore tax history without payroll");
            var june=A.MobileTaxLedger.FromFood(202606,1000000,10000)!;
            if(june.Fiscal!=2910 || june.Company!=939630)throw new Exception("June stamp rate incorrect");
            Console.WriteLine("PASS tax ledger: draft, confirmation, replacement, reapproval, eviction, historical decimals and backup restore");
        }finally{root.Delete(true);}
    }
}
