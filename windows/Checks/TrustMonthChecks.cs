using AnbarPayroll;
using ClosedXML.Excel;
using UglyToad.PdfPig;
using System.Globalization;
using A=SalaryDesktop.Core;
using T=SalaryDesktop.Core.SalaryTrust;

static class TrustMonthChecks
{
    public static void Run(string fixtures,Action<bool,string> check){
        var root=Directory.CreateTempSubdirectory("trust-month-");
        try{
            string At(string path)=>Path.Combine(root.FullName,path);
            var store=new Store(At("source"),localSections:true);
            store.Import(Path.Combine(fixtures,"split-approval-trust.zip"));
            const string nov="تشرين الثاني 2026";
            var salaries=store.Snapshot(nov).Employees.Select(e=>e with{Details=TrustCashChecks.Card}).ToArray();
            store.ApplyExcel(new(nov,salaries,[],[]),store.Active);
            var linked=T.ReadFromBackup(store.Snapshot()).Entries.Single().BookIds!;
            string Id()=>Guid.NewGuid().ToString();
            A.SalaryTrustEntry Entry(string name,int month,long amount)=>new(Id(),name,"رقيب","اختبار",2026,month,
                amount,"","","",false,false,[],LocallyManaged:true);
            var paid=Entry("منتسب تاريخي",9,310750) with{
                Note="ملاحظة للقيد",CaseStatus="حالة مستوردة",ImportedPaymentDate="2027/01/12",BookIds=linked,
                Payments=[new(Id(),100000,"أ ٢١","2026-12-22","دفعة أولى"),new(Id(),210750,"ب ١٢","2027-01-12","تسديد")]
            };
            var legacy=Entry("منتسب قديم",10,85000) with{LegacyPaid=true,ImportedStatus="مصروف",LocallyManaged=null,ImportedPaymentDate="2026/11/20"};
            var partial=Entry("منتسب جزئي",9,40000) with{Payments=[new(Id(),12000,"ج ٣","2027-01-14","جزء")]};
            store.ImportTrust(new(2,[paid,legacy,partial,Entry("قيد آخر",10,78950),Entry(paid.Name,8,1500),
                Entry("مراجعة",9,5300) with{ReviewPending=true},Entry("تشرين الثاني",11,2500)],true),store.Active);
            var before=store.Snapshot();
            var original=T.ReadFromBackup(before);
            var revision=store.Active;
            void Reject(string id,int m){
                try{store.CorrectTrustMonth(before,id,m);throw new Exception("Invalid correction accepted");}
                catch(InvalidDataException){}
            }
            foreach(var m in new[]{0,8,9,11,12,13})Reject(paid.Id,m);
            Reject(original.Entries.Single(e=>e.Month==11 && e.Name=="تشرين الثاني").Id,7);
            Reject(Id(),5);
            check(revision==store.Active && T.Encode(T.ReadFromBackup(store.Snapshot())).SequenceEqual(T.Encode(original)),
                "reject missing, duplicate, unchanged, invalid and payroll periods atomically");
            void Match(Store s,int from,int to,string phase){
                var snap=s.Snapshot();
                var annual=s.TrustStatement(snap,2026);
                using var book=new XLWorkbook(new MemoryStream(annual.Excel()));
                long combined=0;
                foreach(int m in new[]{9,10}){
                    var month=s.TrustStatement(snap,2026,m).Sheets.Single().Sheet;
                    var tab=book.Worksheet(m);
                    var total=(long)month.Amounts.Sum();
                    int count=month.Rows.Count;
                    bool match=Enumerable.Range(0,count).All(i=>tab.Cell(i+4,1).GetDouble()==i+1 &&
                        tab.Cell(i+4,2).GetString()==month.Rows[i][1] && tab.Cell(i+4,3).GetString()==month.Rows[i][2] &&
                        (decimal)tab.Cell(i+4,4).GetDouble()==month.Amounts[i] && tab.Cell(i+4,5).GetString()==month.Rows[i][4]);
                    check(match && total==(m==9?from:to) && tab.Cell(count+4,4).GetDouble()==total &&
                        tab.Cell(count+4,4).FormulaA1==$"SUM(D4:D{count+3})" && tab.Name==A.EmployeeDeductions.MonthTitles[m-1],
                        $"{phase} month {m} matches annual sheet, total {total}");
                    if(OperatingSystem.IsWindows()){
                        string fonts=Environment.GetFolderPath(Environment.SpecialFolder.Fonts);
                        var assets=new A.ReportAssets(File.ReadAllBytes(Path.Combine(fonts,"arial.ttf")),File.ReadAllBytes(Path.Combine(fonts,"arialbd.ttf")),null);
                        using var pdf=PdfDocument.Open(A.ReportPdf.Generate([month],assets,DateTime.Now));
                        var text=string.Concat(pdf.GetPages().SelectMany(p=>p.Letters).Select(l=>l.Value));
                        check(month.Amounts.Append(total).All(a=>text.Contains(a.ToString("N0",CultureInfo.InvariantCulture))) &&
                            text.Contains("310,750")==((m==9?from:to)>310750),$"{phase} PDF {m} original amounts and total");
                    }
                    combined+=total;
                }
                check(combined==520000,$"{phase} combined total 520000");
            }
            Match(store,356050,163950,"before");
            store.CorrectTrustMonth(before,paid.Id,10);
            var current=store.Active;
            try{store.CorrectTrustMonth(before,paid.Id,7);throw new Exception("accepted stale month");}
            catch(IOException){}
            check(current==store.Active,"stale correction refused");
            var expected=original with{Entries=original.Entries.Select(e=>e.Id==paid.Id?e with{Month=10}:e).ToArray()};
            void Verify(Store s,string phase){
                var saved=T.ReadFromBackup(s.Snapshot());
                var row=s.EmployeeDetails(paid.Name).Trust.Entries.Single(e=>e.Id==paid.Id);
                check(T.Encode(expected).SequenceEqual(T.Encode(saved)) && row.Month==10 && row.Payments.SequenceEqual(paid.Payments) &&
                    row.BookIds!.SequenceEqual(linked) && T.Paid(row)==row.Amount && T.Remaining(row)==0 &&
                    MonthlyApproval.Read(s.Snapshot()).Count==1,phase+" only month changed, two payment IDs, dates, notes, links, approvals and profile intact");
                Match(s,45300,474700,phase);
            }
            var reopened=new Store(At("source"),localSections:true);
            Verify(reopened,"reopened");
            reopened.ExportBackup(At("exchange.zip"));
            var restored=new Store(At("receiver"));
            restored.Import(At("exchange.zip"));
            Verify(restored,"restored");
            restored.CorrectTrustMonth(restored.Snapshot(),legacy.Id,9);
            restored.CorrectTrustMonth(restored.Snapshot(),partial.Id,10);
            var replay=T.ReadFromBackup(restored.Snapshot());
            var target=expected with{Entries=expected.Entries.Select(e=>e.Id==legacy.Id?e with{Month=9}:e.Id==partial.Id?e with{Month=10}:e).ToArray()};
            check(T.Encode(replay).SequenceEqual(T.Encode(target)) && T.Remaining(replay.Entries.Single(e=>e.Id==partial.Id))==28000,
                "legacy payout and partial payout with later date survive correction");
            restored.CorrectTrustMonth(restored.Snapshot(),legacy.Id,10);
            restored.CorrectTrustMonth(restored.Snapshot(),partial.Id,9);
            restored.CorrectTrustMonth(restored.Snapshot(),paid.Id,9);
            check(T.Encode(T.ReadFromBackup(restored.Snapshot())).SequenceEqual(T.Encode(original)),"reversing explicit corrections restores exact original ledger");
        }finally{root.Delete(true);}
    }
}
