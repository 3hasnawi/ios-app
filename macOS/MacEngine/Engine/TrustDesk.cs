using A=SalaryDesktop.Core;
using AnbarPayroll;
using System.Text.Json;

static partial class MacLetters {
    // One reader per immutable report worker. Do not retain unrelated settings,
    // payroll rows, account directories or archive metadata between previews.
    public sealed class TrustReader(Store store) {
        A.SalaryTrustLedger? ledger;
        string? header;
        Store.CashCheck? audit;
        public static bool Handles(string op)=>op is "trust" or "trustMovements" or "trustCancel" or "trustEdit" or "trustPay" or "trustReview" or "trustNew" or "trustPerson" or "trustSelected" or "trustMonths"
            or "trustReport" or "trustPersonReport" or "trustMonthly" or "trustExcel";
        public Page Read(string dir,string month,Func<string,string> get){
            Check(Handles(get("op")));
            if(ledger==null){
                var snapshot=store.Snapshot();
                header=A.ReportSheet.HeaderFor(snapshot);
                var saved=A.SalaryTrust.ReadFromBackup(snapshot);
                audit=store.CheckTrust(saved,snapshot.Months);
                ledger=saved;
            }
            return new LedgerDesk(store,dir,month,get).Trust(null,ledger,header,audit);
        }
    }
    sealed partial class LedgerDesk {
        public Page Trust(A.BackupSnapshot? source,A.SalaryTrustLedger? cached=null,string? reportHeader=null,Store.CashCheck? audit=null){
            var ledger=cached??(source==null?A.SalaryTrust.Empty:A.SalaryTrust.ReadFromBackup(source));
            if(source!=null && TrustReader.Handles(op))
                audit=store.CheckTrust(ledger,source.Months);
            var reportLedger=audit?.Report??ledger;
            IReadOnlyList<A.SalaryTrustEntry> entries=ledger.Entries.Where(e=>e.CashDetached!=true).ToArray();
            if(op=="trust" && audit!=null)page.Warnings.AddRange(audit.Warnings);
            string Period(A.SalaryTrustEntry e)=>A.SalaryTrust.MonthLabel(e.Year,e.Month);
            string Person(A.SalaryTrustEntry e)=>A.PersonProfiles.Key(e.Name);
            string Summary(A.SalaryTrustEntry e)=>A.SalaryTrust.PaymentStatus(e)+" · الاستحقاق "+Money(e.Amount)+" · المصروف "+Money(A.SalaryTrust.Paid(e));
            string Balance(A.SalaryTrustEntry e)=>e.ReviewPending?"للمراجعة":"المتبقي "+Money(A.SalaryTrust.Remaining(e));
            Page Report(IReadOnlyList<A.SalaryTrustEntry> list,string period,string state,string search,bool full=false){
                var sheet=A.SalaryTrustReports.Sheet(ledger,list,reportHeader??Header(source),period,state,search);
                var excel=A.SalaryTrustReports.Excel(sheet,list,full,source?.Books);
                if(full)return FilePage(dir,"جميع الأمانات","xlsx",excel);
                File.WriteAllBytes(Path.Combine(dir,"out.xlsx"),excel);
                return FilePage(dir,"كشف أمانات الرواتب","pdf",A.SalaryTrustReports.Pdf(sheet,Fonts(),DateTime.Now));
            }
            page.Title="أمانات الرواتب";
            var pendingNames=entries.Where(x=>x.NameReviewIds!=null).ToArray();
            if(op=="trust" && pendingNames.Length>0)Action($"مراجعة الأسماء ({pendingNames.Length}) · صرف معلّق","trustNames");
            if(op=="trustNames"){
                page.Title="مراجعة الأسماء";
                page.Info="عُلّق صرف هذه القيود فقط. افتح القيد للمقارنة وتأكيد الهوية.";
                foreach(var fresh in pendingNames)Row(fresh.Name,Period(fresh)+" · "+fresh.Workplace,Money(fresh.Amount),new Cmd("مقارنة الاسم","trustName",fresh.Id));
                return page;
            }
            if(op is "trustName" or "trustSame" or "trustDifferent"){
                var fresh=pendingNames.SingleOrDefault(x=>x.Id==id)??throw new InvalidDataException("تغيّرت المراجعة. افتح الأمانات مجدداً.");
                if(op!="trustName"){
                    store.ResolveTrustName(RequiredSource(),id,op=="trustSame"?key:null);
                    return Done(op=="trustSame"?"حُفظ تصحيح الاسم والصرف والكتب لهذا الشهر":"بقي الصرف السابق منفصلاً وأتيح الاستحقاق الجديد.");
                }
                string Identity(A.SalaryTrustEntry row)=>string.Join(" · ",new[]{row.Rank,row.Workplace,
                    string.IsNullOrEmpty(row.CashUnifiedId)?"":"الموحّد "+row.CashUnifiedId}.Where(s=>s.Length>0));
                page.Title="الاسم الجديد · "+fresh.Name+" · "+Period(fresh);
                page.Info=Identity(fresh)+" · الاستحقاق "+Money(fresh.Amount)+" د.ع";
                foreach(var old in ledger.Entries.Where(x=>fresh.NameReviewIds!.Contains(x.Id))){
                    var balance=A.SalaryTrust.Paid(old)>fresh.Amount || old.LegacyPaid && old.Amount!=fresh.Amount?
                        "اختلاف المبلغ يبقي القيد خارج الرصيد للمراجعة":"المتبقي بعد الربط "+Money(fresh.Amount-A.SalaryTrust.Paid(old));
                    Row("السابق · "+old.Name,Identity(old)+"\n"+Summary(old)+" · "+A.SalaryTrust.PaymentDates(old)+
                        " · الكتب المرتبطة "+(old.BookIds?.Count??0),balance,new Cmd("نفس المنتسب · ربط الصرف والكتب","trustSame",id,old.Id,"write"));
                }
                Write("منتسب مختلف عن جميع الأسماء السابقة · إتاحة المبلغ كاملاً","trustDifferent",id);
                Action("المراجعة لاحقاً","trust");
                return page;
            }
            if(op is "trustImport" or "trustReplace"){
                var incoming=A.SalaryTrustSpreadsheet.Read(Input);
                var merged=A.SalaryTrust.ReplaceSpreadsheet(incoming,ledger);
                if(op=="trustReplace"){
                    store.ImportTrust(incoming,store.Active);return Done("حُفظ سجل الأمانات");
                }
                page.Title="مراجعة استيراد الأمانات";
                var oldKeys=entries.Select(A.SalaryTrust.Key).ToHashSet();
                var keys=merged.Entries.Select(A.SalaryTrust.Key).ToHashSet();
                page.Info=$"بعد الاستيراد {keys.Count} · جديدة {keys.Except(oldKeys).Count()} · ستُزال {oldKeys.Except(keys).Count()}";
                page.Warnings.Add("سيُستبدل سجل Excel السابق مع الاحتفاظ بالقيود المحلية والدفعات وفق قواعد الاستيراد.");
                foreach(var e in merged.Entries)Row(e.Name,Period(e)+" · "+Summary(e),Balance(e));
                Action("استبدال السجل المستورد","trustReplace","","","delete");return page;
            }
            if(op is "trust" or "trustReport" or "trustMonthly" or "trustExcel" or "trustSelected"){
                Action("إضافة قيد","trustNew");
                Action("حركات الصرف والإلغاء","trustMovements");
                if(entries.Count==0 && reportLedger.Entries.Count==0 && ledger.Entries.Count==0 && ledger.CashMonths is not {Count:>0}){page.Info="تُضاف الأمانات تلقائياً عند استيراد الرواتب.";return page;}
                var periods=ledger.Entries.Concat(reportLedger.Entries).Select(e=>e.Year*100+e.Month).Concat(audit?.Matched??[]).Distinct().OrderDescending().ToArray();
                var label=Filter("period","الشهر",["كل الأشهر",..periods.Select(Label)]);
                string[] choices=["مصروف","غير مصروف","مصروف جزئياً"];
                var state=V("status") switch {
                    "مصروف بالكامل"=>"مصروف", var value when choices.Contains(value)=>value, _=>"كل الحالات"
                };
                Form("status","حالة الصرف",state,choices);
                var search=V("search");Form("search","اسم المنتسب",search);
                int period=periods.FirstOrDefault(k=>Label(k)==label);
                // Match the balance shown for the person within the selected period.
                IReadOnlyList<A.SalaryTrustEntry> Visible(IEnumerable<A.SalaryTrustEntry> sourceRows){
                    var scoped=A.SalaryTrustReports.Filtered(sourceRows,period,A.SalaryTrustFilter.All,search);
                    if(state=="كل الحالات")return scoped;
                    var confirmed=scoped.Where(e=>!e.ReviewPending).ToArray();
                    var names=confirmed.GroupBy(Person).Where(group=>{
                        var paid=group.Sum(A.SalaryTrust.Paid);
                        var status=paid==0?"غير مصروف":paid==group.Sum(e=>e.Amount)?"مصروف":"مصروف جزئياً";
                        return status==state;
                    }).Select(group=>group.Key).ToHashSet();
                    return confirmed.Where(e=>names.Contains(Person(e))).ToArray();
                }
                if(op=="trustSelected"){
                    var keys=JsonSerializer.Deserialize<HashSet<string>>(key)!;
                    var selected=Visible(entries.Where(e=>keys.Contains(Person(e))));
                    Check(selected.Select(Person).Distinct().Count()==keys.Count);
                    return Report(selected,label,state,"القيود المحددة");
                }
                if(op=="trustMonthly"){
                    Check(period>0,"اختر شهراً محدداً للكشف الشهري.");
                    Check(audit?.Invalid.Contains(period)!=true,"راجع رواتب الشهر قبل التصدير.");
                    var sheet=A.SalaryTrustReports.MonthlySheet(reportLedger,period/100,period%100,reportHeader??Header(source),allowEmpty:audit?.Matched.Contains(period)==true);
                    return FilePage(dir,"كشف أمانات "+label,"pdf",A.ReportPdf.Generate([sheet],Fonts(),DateTime.Now));
                }
                var shown=Visible(entries);
                if(op=="trustReport")return Report(shown,label,state,search);
                if(op=="trustExcel" && key.Length>0){
                    Check(int.TryParse(key,out var year) && periods.Any(p=>p/100==year),"اختر سنة من دفتر الأمانات.");
                    Check(audit?.Invalid.Any(p=>p/100==year)!=true,"راجع رواتب الأشهر قبل التصدير.");
                    var sheets=Enumerable.Range(1,12).Select(n=>(
                        A.EmployeeDeductions.MonthTitles[n-1],
                        A.SalaryTrustReports.MonthlySheet(reportLedger,year,n,reportHeader??Header(source),allowEmpty:true))).ToArray();
                    return FilePage(dir,"أمانات الرواتب "+year,"xlsx",A.XlsxReport.Generate(sheets));
                }
                if(op=="trustExcel")return Report(A.SalaryTrustReports.Filtered(ledger.Entries,0,A.SalaryTrustFilter.All,""),"كل الأشهر","كل الحالات","",true);
                Action("عرض النتائج","trust");Action("كشف التصفية","trustReport");Action("كشف شهري","trustMonthly");Action("Excel للكل","trustExcel");
                foreach(var year in periods.Select(k=>k/100).Distinct())
                    Action(year.ToString(),"trustExcel","",year.ToString());
                page.Info=$"القيود {shown.Count} · للمراجعة {shown.Count(e=>e.ReviewPending)} · المتبقي المؤكد "+Money(A.SalaryTrust.Outstanding(shown));
                foreach(var g in shown.GroupBy(Person).OrderBy(g=>g.Key,StringComparer.Create(new System.Globalization.CultureInfo("ar-IQ"),false))){
                    var confirmed=g.Where(e=>!e.ReviewPending).ToArray();
                    page.Rows.Add(new {
                        Title=g.First().Name,Detail="",Value=Money(A.SalaryTrust.Outstanding(g)),
                        Commands=new[]{new Cmd("كل الأشهر","trustPerson",g.Key)},
                        Trust=new { Count=g.Count(), Amount=confirmed.Sum(e=>e.Amount), Paid=confirmed.Sum(A.SalaryTrust.Paid),
                            Review=g.Count()-confirmed.Length, ReviewAmount=g.Where(e=>e.ReviewPending).Sum(e=>e.Amount) }
                    });
                }
                return page;
            }
            if(op is "trustNew" or "trustCreate"){
                if(op=="trustCreate"){
                    Check(int.TryParse(Arabic.Digits(V("year")),out int y)&&y is >=1900 and <=2200,"راجع السنة.");
                    Check(int.TryParse(Arabic.Digits(V("number")),out int n)&&n is >=1 and <=12,"راجع رقم الشهر.");
                    var next=new A.SalaryTrustEntry(Guid.NewGuid().ToString(),V("name"),V("rank"),V("workplace"),y,n,Whole("amount"),V("state"),V("note"),"",false,false,[],LocallyManaged:true,AutomaticCash:false);
                    store.AppendLocalTrust(source,next);return Done("أُضيف قيد الأمانة",Person(next));
                }
                int period=Arabic.Period(month);
                page.Title="إضافة أمانة";
                Form("name","الاسم");Form("rank","الرتبة");Form("workplace","محل العمل");Form("year","السنة",period>0?(period/100).ToString():"");
                Form("number","رقم الشهر",period>0?(period%100).ToString():"",Enumerable.Range(1,12).Select(x=>x.ToString()).ToArray());
                Form("amount","الاستحقاق");Form("state","الحالة");Form("note","الملاحظات");Write("حفظ الأمانة","trustCreate");return page;
            }
            A.BackupSnapshot RequiredSource()=>source??throw new InvalidDataException("افتح نسخة محفوظة.");
            if(op is "trustCash" or "trustCashSave"){
                var next=A.SalaryTrust.AddPayrollCash(ledger,Arabic.Period(month),RequiredSource().Employees);
                var added=next.Entries.Skip(entries.Count).ToArray();
                Check(added.Length>0,"لا توجد رواتب كاش جديدة في هذا الشهر.");
                if(op=="trustCashSave"){store.AddSavedTrustCash(RequiredSource(),month);return Done("أُضيفت رواتب الكاش");}
                page.Title="رواتب الكاش · "+month;page.Info=added.Length+" قيد جديد";
                foreach(var e in added)Row(e.Name,e.Workplace,Money(e.Amount));
                Write("إضافة إلى الأمانات","trustCashSave");return page;
            }
            if(op is "trustPerson" or "trustPersonReport" or "trustPay" or "trustReview" or "trustPaySave" or "trustMonths"){
                var list=entries.Where(e=>Person(e)==id).OrderByDescending(e=>e.Year).ThenByDescending(e=>e.Month).ToArray();
                Check(list.Length>0);var name=list[0].Name;
                page.Title=name;page.Info="كل الأشهر · المتبقي المؤكد "+Money(A.SalaryTrust.Outstanding(list));
                if(op=="trustMonths"){
                    var ids=JsonSerializer.Deserialize<HashSet<string>>(key)!;
                    var chosen=list.Where(e=>ids.Contains(e.Id)).ToArray();
                    Check(chosen.Length==ids.Count);return Report(chosen,"الأشهر المحددة","",name);
                }
                if(op=="trustPersonReport")return Report(list,"كل الأشهر","كل الحالات",name);
                if(op=="trustPerson"){
                    Action("كشف المنتسب","trustPersonReport",id);
                    if(A.SalaryTrust.Outstanding(list)>0){
                        Action("صرف متعدد","trustPay",id);Action("صرف كامل المتبقي","trustReview",id,"all");
                    }
                    foreach(var e in list)page.Rows.Add(new {
                        Title=Period(e),Detail=string.Join(" · ",new[]{A.SalaryTrust.PaymentDates(e),e.CaseStatus,e.Note}.Where(x=>!string.IsNullOrWhiteSpace(x))),
                        Value=Balance(e),Commands=new[]{e.NameReviewIds!=null?new Cmd("مراجعة الاسم","trustName",e.Id):new Cmd("تعديل","trustEdit",e.Id),new Cmd("الكتب","trustBooks",e.Id),new Cmd("حذف","trustDelete",e.Id,"","delete")}.Where(c=>c.Op!="trustDelete" || A.SalaryTrust.CanDelete(e)).ToArray(),
                        Trust=new { Count=1,Amount=e.ReviewPending?0:e.Amount,Paid=A.SalaryTrust.Paid(e),
                            Review=e.ReviewPending?1:0,ReviewAmount=e.ReviewPending?e.Amount:0 }
                    });
                    return page;
                }
                if(op=="trustPaySave"){
                    var amounts=JsonSerializer.Deserialize<Dictionary<string,long>>(key)!;
                    store.PayTrustMonths(RequiredSource(),id,amounts);return Done("حُفظت دفعات الأشهر",id);
                }
                var selectedIds=op=="trustReview" && key!="" && key!="all"
                    ? JsonSerializer.Deserialize<HashSet<string>>(key) ?? throw new InvalidDataException("راجع اختيار الأشهر.") : null;
                var reviewed=new Dictionary<string,long>();
                foreach(var e in list.Where(x=>!x.ReviewPending&&A.SalaryTrust.Remaining(x)>0)){
                    var remaining=A.SalaryTrust.Remaining(e);
                    if(op=="trustPay"){Form("pay"+e.Id,Period(e)+" · "+Money(remaining));continue;}
                    if(selectedIds!=null && !selectedIds.Contains(e.Id))continue;
                    if(selectedIds==null&&key!="all"&&V("pay"+e.Id)=="")continue;
                    long amount=selectedIds!=null||key=="all"?remaining:Whole("pay"+e.Id);
                    Check(amount<=remaining,"المبلغ يتجاوز رصيد "+Period(e));
                    reviewed.Add(e.Id,amount);Row(Period(e),"بعد الصرف "+Money(remaining-amount),Money(amount));
                }
                if(op=="trustPay"){Action("مراجعة الصرف","trustReview",id);return page;}
                Check(selectedIds==null||reviewed.Count==selectedIds.Count,"تغيّر رصيد أحد الأشهر. راجع الاختيار.");
                Check(reviewed.Count>0,"أدخل مبلغ صرف واحداً على الأقل.");
                page.Info="صرف "+Money(reviewed.Values.Sum())+" دينار · "+reviewed.Count+" شهر";
                Write("تثبيت الصرف","trustPaySave",id,JsonSerializer.Serialize(reviewed));return page;
            }
            void Movements(A.SalaryTrustEntry e) {
                string title=e.Name+" · "+Period(e)+(e.CashDetached==true?" · خارج الرصيد":"");
                if(e.LegacyPaid) Row(title,"صرف سابق · "+e.ImportedPaymentDate,Money(e.Amount),
                    new Cmd("إلغاء حركة الصرف","trustCancel",e.Id,"legacy"));
                foreach(var p in e.Payments)
                    Row(title,string.Join(" · ",new[]{p.BookNumber,p.BookDate,p.Note}.Where(x=>x!="")),Money(p.Amount),
                        new Cmd("إلغاء حركة الصرف","trustCancel",e.Id,p.Id));
            }
            void History(string? filter) {
                foreach(var c in (ledger.CancelledPayments??[]).Reverse().Where(c=>filter==null || filter==c.EntryId))
                    Row("ملغاة · "+c.Name+" · "+A.SalaryTrust.MonthLabel(c.Year,c.Month),
                        string.Join(" · ",new[]{c.CancelledOn,c.Reason,c.Legacy?"صرف سابق":"",c.ImportedPaymentDate,
                            c.Payment.BookNumber,c.Payment.BookDate,c.Payment.Note}.Where(x=>!string.IsNullOrEmpty(x))),Money(c.Payment.Amount));
            }
            if(op=="trustMovements"){
                page.Title="حركات الصرف والإلغاء";
                History(null);
                foreach(var e in ledger.Entries) Movements(e);
                if(page.Rows.Count==0) page.Info="لا توجد حركات صرف.";
                return page;
            }
            var entry=ledger.Entries.Single(e=>e.Id==id);
            page.Title=entry.Name+" · "+Period(entry);page.Info=Summary(entry)+" · "+Balance(entry);
            if(op=="trustCancel"){
                var p=entry.Payments.SingleOrDefault(p=>p.Id==key);
                Check(p!=null || (entry.LegacyPaid && key=="legacy"),"تغيّرت الحركة. أعد فتح الأمانات.");
                page.Info="إلغاء صرف "+Money(p?.Amount??entry.Amount)+" · "+
                    (p==null?"صرف سابق "+entry.ImportedPaymentDate:p.BookNumber+" "+p.BookDate+" "+p.Note)+
                    " · يُحفظ التاريخ تلقائياً وتبقى الحركة في السجل.";
                Form("reason","سبب الإلغاء (إلزامي)");
                Write("تأكيد إلغاء الصرف","trustCancelSave",id,key);
                return page;
            }
            if(op=="trustCancelSave"){
                store.CancelTrustPayment(RequiredSource(),id,key,V("reason"));
                return Done("أُلغيت الحركة وحُفظ السبب والتاريخ",entry.CashDetached==true?"":Person(entry));
            }
            if(op=="trustDelete"){store.DeleteTrustEntry(RequiredSource(),id);return Done("حُذف القيد",entries.Count(e=>Person(e)==Person(entry))>1?Person(entry):"");}
            if(entry.NameReviewIds!=null && op is "trustSave" or "trustEdit")
                throw new InvalidDataException("عُلّق الصرف. افتح مراجعة الأسماء من أمانات الرواتب.");
            if(op=="trustSave"){
                long revised=V("amount")==""?entry.Amount:Whole("amount");
                Check(revised>=A.SalaryTrust.Paid(entry)&&(!entry.LegacyPaid||revised==entry.Amount),"راجع الاستحقاق والدفعات السابقة.");
                var changed=entry with{Amount=revised,CaseStatus=V("state"),Note=V("note")};
                if(entry.ReviewPending&&V("resolution") is "اعتماد غير مصروف" or "اعتماد مصروف بالكامل")
                    changed=changed with{ReviewPending=false,LegacyPaid=V("resolution")=="اعتماد مصروف بالكامل"};
                if(V("payment")!=""){
                    var amount=Whole("payment");Check(!entry.ReviewPending&&amount<=A.SalaryTrust.Remaining(changed),"المبلغ يتجاوز الرصيد المتاح.");
                    var payment=new A.SalaryTrustPayment(Guid.NewGuid().ToString(),amount,V("book"),Arabic.Digits(V("bookDate")),V("memo"));
                    changed=changed with{Payments=entry.Payments.Append(payment).ToArray()};
                }else Check(V("book")+V("bookDate")+V("memo")=="","أدخل مبلغ الصرف.");
                store.EditTrust(RequiredSource(),changed);return Done("حُفظ قيد الأمانة",Person(entry));
            }
            if(op=="trustEdit"){
                if(!entry.LegacyPaid)Form("amount","الاستحقاق بالدينار",entry.Amount.ToString());
                Form("state","وصف الحالة",entry.CaseStatus);Form("note","ملاحظات القيد",entry.Note);
                if(entry.ReviewPending)Form("resolution","حسم المراجعة","يبقى للمراجعة",["يبقى للمراجعة","اعتماد غير مصروف","اعتماد مصروف بالكامل"]);
                else if(A.SalaryTrust.Remaining(entry)>0){
                    Form("payment","مبلغ الصرف");Form("book","رقم الكتاب");Form("bookDate","تاريخ الكتاب");Form("memo","ملاحظات الصرف");
                }
                if(!A.SalaryTrust.CanDelete(entry))page.Info+=" · الحذف متوقف ما دام القيد مصروفاً أو مرتبطاً بكتاب.";
                Movements(entry);
                History(entry.Id);
                Write("حفظ القيد والصرف","trustSave",id);return page;
            }
            var s=RequiredSource();
            var linked=(entry.BookIds??[]).Select(Guid.Parse).ToHashSet();
            if(op=="trustBooks"){
                if(s.Books.Count==0)page.Info="لا توجد كتب في الأرشيف.";
                foreach(var b in s.Books.OrderByDescending(x=>linked.Contains(x.Id))){
                    var code=b.Id.ToString();bool has=linked.Contains(b.Id);
                    Row(b.Title,b.Month+" · "+b.Entity,has?"مرتبط":"",new Cmd("معاينة","trustPreview",id,code),
                        new Cmd(has?"إزالة الارتباط":"ربط",has?"trustUnlink":"trustLink",id,code,has?"delete":"write"));
                }
                return page;
            }
            var book=s.Books.Single(b=>b.Id==Guid.Parse(key));
            if(op=="trustPreview")return FilePage(dir,book.Title,"pdf",store.ReadBook(new(book.Id,book.Title,book.Month,book.Entity??"",book.Pages)));
            Check(op is "trustLink" or "trustUnlink");
            store.UpdateTrustBook(s,new HashSet<string>{id},book.Id,op=="trustUnlink");
            return Done("حُدّث ارتباط الكتاب",Person(entry));
        }
    }
}
