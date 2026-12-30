using A=SalaryDesktop.Core;
using AnbarPayroll;
using System.Globalization;

static partial class MacLetters {
    sealed partial class LedgerDesk(Store store,string dir,string month,Func<string,string> get){
        readonly Page page=new();
        readonly string op=get("op"),id=get("id"),key=get("key");
        string Input=>Path.Combine(dir,"input.xlsx");
        string V(string name)=>get(name);
        void Action(string title,string action,string target="",string arg="",string mode="")=>page.Actions.Add(new Cmd(title,action,target,arg,mode));
        void Write(string title,string action,string target="",string arg="")=>Action(title,action,target,arg,"write");
        void Form(string field,string title,string? value="",string[]? options=null)=>page.Fields.Add(new Field(field,title,value??"",options));
        void Row(string title,string detail,string value,params Cmd[] commands)=>page.Rows.Add(new Item(title,detail,value,commands));
        Page Done(string title,string marker=""){var result=Saved(store,dir,title);result.Marker=marker;return result;}
        static string Label(int period)=>A.SalaryTrust.MonthLabel(period/100,period%100);
        static string Header(A.BackupSnapshot? s)=>s==null?A.ReportSheet.DefaultHeader:A.ReportSheet.HeaderFor(s);
        string Filter(string field,string title,string[] values){
            var selected=values.Contains(V(field))?V(field):values.First();
            Form(field,title,selected,values);return selected;
        }
        long Whole(string field,bool signed=false){
            var amount=A.PayrollSpreadsheet.ParseMoney(V(field));
            if(amount==null||decimal.Truncate(amount.Value)!=amount||amount>9007199254740991m||amount<(signed?-9007199254740991m:1m))
                throw new InvalidDataException(signed?"راجع الرصيد بالدينار.":"أدخل مبلغاً صحيحاً موجباً بالدينار.");
            return (long)amount;
        }
        public Page Open(){
            if(op.StartsWith("audit"))return Audit();
            var source=store.Active==null?null:op.StartsWith("bank") && op!="bankReport" ? store.BookSnapshot():
                op is "trustPaySave" or "trustSave" or "trustCancelSave" ? store.BookSnapshot():
                op is "trustPreview" or "trustBooks" or "bankReport" ? store.Snapshot():store.Snapshot(month);
            if(op.StartsWith("leave"))return Leave(source);
            if(op.StartsWith("tax"))return Tax(source);
            if(op.StartsWith("trust"))return Trust(source);
            if(source==null)throw new InvalidDataException("افتح نسخة محفوظة أولاً.");
            return Bank(source);
        }
        Page Leave(A.BackupSnapshot? s){
            var ledger=A.LeaveRegister.Read(s?.SettingsPlists.GetValueOrDefault(A.LeaveRegister.Key));
            var rows=ledger.Rows;
            page.Title="الإجازات المتراكمة";
            void Display(A.LeavePayment r){
                // Keep the print description intact. Copyable fields must preserve separators in notes.
                page.Rows.Add(new {
                    Title=r.Name, Detail=string.Join(" · ",new[]{r.Rank,r.Month+" "+r.Year,r.Note}.Where(x=>x!="")),
                    Value=Money(r.Amount), Commands=Array.Empty<Cmd>(),
                    Leave=new {r.Rank,r.Month,r.Year,r.Note}
                });
            }
            if(op is "leaveImport" or "leaveAppend" or "leaveReplace"){
                var incoming=A.LeaveRegister.Import(Input);
                var existing=rows.Select(r=>r.Id).ToHashSet();
                var ids=incoming.Select(r=>r.Id).ToHashSet();
                int added=ids.Except(existing).Count(),removed=existing.Except(ids).Count();
                if(op!="leaveImport"){
                    Check(op=="leaveReplace"||added>0,"كل الدفعات محفوظة مسبقاً.");
                    store.SaveLeavePayments(s,incoming,op=="leaveReplace");return Done("حُفظت دفعات الإجازات");
                }
                page.Title="مراجعة استيراد الإجازات";
                page.Info=$"جديدة {added} · محفوظة {incoming.Count-added} · ستُزال عند الاستبدال {removed}";
                if(added>0)Write("إضافة الدفعات الجديدة","leaveAppend");
                Action("استبدال السجل بالكامل","leaveReplace","","","delete");
                foreach(var r in incoming)Display(r);return page;
            }
            if(op=="leave"){
                Action("إضافة دفعة","leaveEdit");Action("استيراد Excel","leaveImport","","","pick");
                page.Info=rows.Count+" دفعة · المجموع "+Money(rows.Sum(r=>(decimal)r.Amount))+" دينار";
                foreach(var r in rows.OrderByDescending(r=>r.Year))Display(r);
                return page;
            }
            var previous=id==""?null:rows.Single(r=>r.Id==id);
            if(op=="leaveEdit"){
                page.Title=previous==null?"إضافة دفعة":"تعديل دفعة";
                Form("name","الاسم",previous?.Name);Form("rank","الرتبة",previous?.Rank);Form("amount","المبلغ المستلم",previous?.Amount.ToString());
                Form("period","الشهر",previous?.Month);Form("year","السنة",previous?.Year.ToString());Form("note","الملاحظات",previous?.Note);
                Write("حفظ الدفعة","leaveSave",id);return page;
            }
            if(op=="leaveDelete"){Check(previous!=null);rows.Remove(previous!);}
            else{
                Check(op=="leaveSave");
                var payment=A.LeavePayment.Create(V("name"),V("rank"),V("amount"),V("period"),V("year"),V("note"));
                if(previous!=null)rows[rows.IndexOf(previous)]=payment with{Id=id};else rows.Add(payment);
            }
            store.SaveLeavePayments(s,rows,true);return Done(op=="leaveDelete"?"حُذفت الدفعة":"حُفظت الدفعة");
        }
        Page Tax(A.BackupSnapshot? s){
            var saved=A.MobileTaxLedger.Read(s?.SettingsPlists.GetValueOrDefault(A.BankReconciliation.SettingsKey));
            page.Title="أمانات ضريبية";
            // From December 2026 the last transfer approval supersedes the legacy bank entry.
            var latest=MonthlyApproval.Read(s).Where(r=>r.Period>202611)
                .GroupBy(r=>r.Period).Select(g=>g.Last()).ToArray();
            foreach(var approval in latest){
                saved.Remove(approval.Period);
                if(approval.CancelledAt==null && approval.Tax!=null)saved.Add(approval.Period,approval.Tax);
                if(approval.CancelledAt!=null && approval.Tax!=null)
                    page.Warnings.Add(approval.Month+" · بانتظار إعادة الاعتماد");
            }
            if(op=="tax" && s!=null && month.Length>0 && !saved.ContainsKey(Arabic.Period(month))){
                page.Warnings.Add(A.FoodContractReport.RowsForMonth(s,month).Count==0
                    ? "كشف عراق الجوال غير متوفر لشهر "+month+"."
                    : "لا يوجد قيد محفوظ لشهر "+month+". يُثبّت المبلغ عند اعتماد الدفعة الشاملة.");
            }
            string[] headers=["ت","الشهر","المبلغ الكلي","صندوق الشهداء ٣٪","حساب البنك","ضريبة ١٫٨٪","الطابع المالي","الطابع العدلي","صافي عراق الجوال"];
            void Show(string name,decimal[] amounts)=>page.Rows.Add(new {
                title=name,detail="",value="",commands=Array.Empty<Cmd>(),amounts=amounts.Select(Arabic.WholeDinars).ToArray()
            });
            if(op is "taxImport" or "taxSave"){
                var data=A.MobileTaxLedger.Import(Input);
                var fresh=data.Where(r=>!saved.ContainsKey(r.Period) && !latest.Any(a=>a.Period==r.Period)).ToArray();
                Check(fresh.Length>0,"أشهر الملف محفوظة أو مرتبطة باعتمادات الدفعة الشاملة.");
                if(op=="taxSave"){store.ImportMobileTax(store.Active,fresh);return Done("حُفظ السجل الضريبي");}
                page.Title="السجل الضريبي السابق";page.Info=$"أشهر جديدة {fresh.Length} · ستبقى الأشهر المحفوظة دون تغيير";
                foreach(var r in fresh)Show(Label(r.Period),r.Amounts());
                Write("إضافة الأشهر الجديدة","taxSave");return page;
            }
            Action("استيراد السجل السابق","taxImport","","","pick");
            if(saved.Count==0){page.Info="لا توجد قيود محفوظة. تُثبّت المبالغ عند الاعتماد أو استيراد السجل السابق.";return page;}
            int[] periods=saved.Keys.Order().ToArray();
            var year=Filter("year","السنة",["كل السنوات",..periods.Select(k=>(k/100).ToString()).Distinct()]);
            var choices=periods.Select(Label).ToArray();
            var first=Filter("from","من شهر",["البداية",..choices]);
            var last=Filter("to","إلى شهر",["النهاية",..choices]);
            int start=Array.IndexOf(choices,first),end=Array.IndexOf(choices,last);
            var rows=periods.Where((k,i)=>i>=start&&(end<0||i<=end)&&(year=="كل السنوات"||year==(k/100).ToString())).Select(k=>saved[k]).ToArray();
            Action("عرض الفترة","tax");
            if(rows.Length==0){Check(op!="taxReport","لا توجد أشهر ضمن الفترة.");page.Warnings.Add("راجع بداية الفترة ونهايتها والسنة المختارة.");return page;}
            var period=rows.Length==1?Label(rows[0].Period):"من "+Label(rows[0].Period)+" إلى "+Label(rows[^1].Period);
            var totals=Enumerable.Range(0,7).Select(i=>rows.Sum(r=>r.Amounts()[i])).ToArray();
            if(op=="taxReport"){
                var data=rows.Select((r,i)=>new object?[]{i+1,Label(r.Period)}.Concat(r.Amounts().Cast<object?>()).ToArray()).ToList();
                data.Add(new object?[]{null,"مجموع الفترة"}.Concat(totals.Cast<object?>()).ToArray());
                string title="شركة عراق الجوال عقد الاطعام المرقم 3 في 20/6/2022 · "+period;
                return SheetPage(dir,page.Title,new Statement(Header(s),[new Sheet(page.Title,title,headers,data,8,0,ShowTotal:false)]){WideTable=true,WholeDinarAmounts=true});
            }
            Action("معاينة الكشف","taxReport");
            page.Info=period+" · "+rows.Length+" شهر";
            Show("مجموع الفترة",totals);
            foreach(var r in rows)Show(Label(r.Period),r.Amounts());
            return page;
        }
    internal static string ReviewTitle(string kind) => kind switch {
        "جديد في الرواتب"=>"الموظفون الجدد", "خارج من الرواتب"=>"الخارجون من الرواتب",
        "تغيّر الصافي"=>"تغيّر صافي الراتب", "تغيّرت الرتبة"=>"تغيّر الرتبة", "تغيّر الحساب"=>"تغيّر الحساب المصرفي",
        "عدد الاطفال"=>"تغيّر عدد الأطفال", "الحالة الزوجية"=>"تغيّر الزوجية", "اسم الشهادة"=>"تغيّر الشهادة",
        "IBAN فارغ" or "IBAN مكرر" or "IBAN يحتاج مراجعة"=>"IBAN",
        "استقطاع بلا راتب"=>"استقطاعات بلا راتب", "مجموع الاستقطاعات"=>"مطابقة المجاميع",
        "حساب الصافي"=>"خطأ في الحساب", "رقم مكرر"=>"تكرار الرقم الموحّد",
        "راتب بلا ملاك"=>"لهم راتب وليسوا في الملاك", "ملاك بلا راتب"=>"في الملاك بلا راتب",
        "رتبة مختلفة عن الملاك"=>"الرتبة مختلفة عن الملاك", _=>kind
    };
        Page Audit(){
            Check(store.Active!=null&&month!="","اختر شهر الرواتب.");
            var prev=store.Months().FirstOrDefault(m=>A.MonthNames.SortKey(m.Name)==A.MonthNames.Previous(month))?.Name??"";
            var s=store.Snapshot(month,prev);
            var result=A.SalaryReview.Prepare(s,month,Store.AuditStaff(s));
            var all=result.Rows.OrderByDescending(r=>A.SalaryReviewDiagnosis.Severe.Contains(r.Kind)).ToArray();
            string filter=Filter("category","نوع الحالة",["كل الحالات",..all.Select(r=>ReviewTitle(r.Kind)).Distinct()]);
            var search=V("search");
            if(filter=="تكرار الرقم الموحّد"){
                Form("search","اسم المنتسب أو الرقم",search);
                var groups=AuditStatements.SharedNumbers(all,search);
                if(op=="auditReport"){
                    Check(groups.Length>0,"لا توجد حالات مطابقة.");
                    return SheetPage(dir,"تدقيق الرواتب",AuditStatements.SharedNumberReport(Header(s),
                        "الأرقام الموحّدة المكرّرة · "+month,groups));
                }
                page.Title="تدقيق الرواتب";
                page.Info=month+" · عدد الأرقام المكرّرة "+groups.Length;
                Action("عرض النتائج","audit");Action("كشف التدقيق","auditReport");
                foreach(var group in groups)
                    Row("⚠ "+group.Label+" · "+group.Printed,string.Join("\n",group.Names),"الأسماء "+group.Names.Length);
                return page;
            }
            Form("search","اسم المنتسب",search);
            var rows=all.Where(r=>(filter=="كل الحالات"||ReviewTitle(r.Kind)==filter)&&Norm(r.Name).Contains(Norm(search))).ToArray();
            string period=result.PreviousMonth is {} previous?previous+" ← "+month:month;
            if(op=="auditReport"){
                Check(rows.Length>0,"لا توجد حالات مطابقة.");
                return SheetPage(dir,"تدقيق الرواتب",AuditStatements.Payroll(Header(s),"تدقيق الرواتب · "+filter+" · "+period+" "+search,rows,showStatus:filter is "كل الحالات" or "IBAN"));
            }
            page.Title="تدقيق الرواتب";page.Info=(result.ComparisonNote??period)+$" · {result.EmployeeCount} منتسب · {rows.Length} حالة · استبعاد لتشابه الأسماء {result.ExcludedAmbiguous}";
            page.Warnings.AddRange(result.Notes);Action("عرض النتائج","audit");Action("كشف التدقيق","auditReport");
            foreach(var r in rows){
                var parts=new List<string>{r.Kind,r.Detail};
                if(r.ComparedField is {} fields)parts.Add((fields.Previous+" ← "+fields.Current).Replace('\n',' '));
                var (beforeTitle,afterTitle)=r.Kind switch{
                    "حساب الصافي"=>("الصافي المتوقع","الصافي المسجل"),
                    "مجموع الاستقطاعات" or "مطابقة استقطاعات المنتسبين"=>("استقطاعات المصارف","مجموع الجهات"),
                    "استقطاع بلا راتب" or "الرعاية الصحية"=>("","مبلغ الاستقطاع"),
                    _=>("السابق","الحالي")
                };
                if(r.Before is {} before)parts.Add(beforeTitle+" "+Money(before));
                if(r.After is {} after)parts.Add(afterTitle+" "+Money(after));
                if(!string.IsNullOrEmpty(r.FieldNote))parts.Add(r.FieldNote);
                var diff=r.Kind is "تغيّر الصافي" or "حساب الصافي" or "مجموع الاستقطاعات" or "مطابقة استقطاعات المنتسبين"?r.After-r.Before:null;
                Row((A.SalaryReviewDiagnosis.Severe.Contains(r.Kind)?"⚠ ":"")+r.Name,string.Join(" · ",parts.Distinct()),diff?.ToString("+#,##0.############;-#,##0.############;0")??"—");
            }
            return page;
        }
    }
}
