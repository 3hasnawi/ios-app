using A=SalaryDesktop.Core;
using AnbarPayroll;
using System.Globalization;

static partial class MacLetters {
    internal static Page BankSettings(A.BackupSnapshot s,string month,A.BankManualAmounts? manual){
        var page=new Page();
        void Form(string key,string title,string value)=>page.Fields.Add(new Field(key,title,value));
        var payer=A.TransferPreparation.Payer(s);
        page.Title="إعدادات كشف البنك";page.Info="حساب الدافع والتواقيع لكل الأشهر. المبالغ الإضافية تخص "+month;
        Form("payer","الجهة الدافعة",payer.Name);Form("iban","آيبان الدافع",payer.Iban);
        var names=A.GroupLetterSettingsReader.BankCommittee(s);
        Form("sign1","التوقيع الأول",names?.First??"");
        Form("sign2","التوقيع الثاني",names?.Second??"");
        Form("sign3","التوقيع الثالث",names?.Third??"");
        if(manual!=null){
            Form("leave","الإجازات المتراكمة",manual.AccumulatedLeave.ToString());
            Form("reward","مكافآت المنتسبين",manual.EmployeeRewards.ToString());
            var items=A.BankStatementCalculator.ReadManual(s,month).Items;
            Form("items","البنود الإضافية",System.Text.Json.JsonSerializer.Serialize(items.Select(x=>new {
                id=x.Id,title=x.Title,category=x.Category,amount=x.Amount.ToString("0",CultureInfo.InvariantCulture)
            })));
        }
        page.Actions.Add(new Cmd("حفظ الإعدادات","bankSettingsSave",Mode:"write"));return page;
    }
    sealed partial class LedgerDesk {
    private static long ParseAmount(string value)
    {
        var text = string.Concat(value.Trim().Select(c => c switch { >= '٠' and <= '٩' => (char)('0' + c - '٠'), >= '۰' and <= '۹' => (char)('0' + c - '۰'), _ => c }));
        var groups = text.Split([',', '٬']);
        if (groups.Any(g => g.Length == 0 || g.Any(c => !char.IsAsciiDigit(c))) ||
            groups.Length > 1 && (groups[0].Length > 3 || groups.Skip(1).Any(g => g.Length != 3)) ||
            !long.TryParse(string.Concat(groups), NumberStyles.None, CultureInfo.InvariantCulture, out var result))
            throw new InvalidDataException("أدخل مبلغاً صحيحاً بالدينار؛ ضع الفواصل بين كل ثلاث مراتب.");
        return result;
    }
        DateOnly Day(string field){
            if(!DateOnly.TryParseExact(Arabic.Digits(V(field)),["yyyy-MM-dd","yyyy/MM/dd"],CultureInfo.InvariantCulture,DateTimeStyles.None,out var day))
                throw new InvalidDataException("أدخل التاريخ بصيغة yyyy-MM-dd.");
            return day;
        }
        static string Date(DateOnly day)=>day.ToString("yyyy-MM-dd",CultureInfo.InvariantCulture);
        Page Bank(A.BackupSnapshot s){
            var periods=A.BankReconciliation.ReadFromBackup(s).OrderByDescending(x=>x.Start).ToList();
            var today=A.BankReconciliation.BaghdadDay(DateTimeOffset.UtcNow);
            page.Title="مطابقة حساب البنك";
            Page Save(A.BankPeriod next,decimal? judicial=null){
                store.SaveBank(s,periods.Where(x=>x.Id!=next.Id).Append(next).ToArray(),judicial);
                store.ExportBookCopy(Path.Combine(dir,"backup.zip"));
                return new Page{Changed=true,Title="حُفظت المطابقة",Marker=next.Id.ToString()};
            }
            if(op=="bank"){
                Action("فترة جديدة","bankPeriod");Action("إعدادات الكشف","bankSettings");
                page.Info="الفترات المحفوظة · "+periods.Count;
                foreach(var r in periods){
                    var t=A.BankReconciliation.Calculate(r);
                    Row(r.Month+" · "+(r.IsConfirmed?"معتمدة":"مفتوحة"),Date(r.Start)+" — "+Date(r.End)+" · "+r.Movements.Count+" حركة · التمويل "+Money(t.Funding),
                        "الختامي "+Money(t.Balance),new Cmd("فتح","bankOpen",r.Id.ToString()));
                }
                return page;
            }
            if(op is "bankSettings" or "bankSettingsSave"){
                var manual=s.Months.Any(m=>m.Name==month && m.EmployeeCount>0)?A.BankStatementCalculator.Manual(s,month):null;
                if(op=="bankSettingsSave"){
                    decimal Money(string value){
                        var text=string.Concat(value.Trim().Select(c=>char.IsDigit(c)?(char)('0'+char.GetNumericValue(c)):c));
                        if(!System.Text.RegularExpressions.Regex.IsMatch(text,@"^([0-9]+|[0-9]{1,3}([,٬][0-9]{3})+)$") ||
                           !decimal.TryParse(text.Replace(",","").Replace("٬",""),out var amount))
                            throw new InvalidDataException("راجع المبالغ وأدخل أعداداً صحيحة بالدينار.");
                        return amount;
                    }
                    A.BankAddition[]? items=null;
                    if(manual!=null){
                        using var json=System.Text.Json.JsonDocument.Parse(V("items"));
                        items=json.RootElement.EnumerateArray().Select(x=>new A.BankAddition(
                            x.GetProperty("id").GetGuid(),x.GetProperty("title").GetString()!.Trim(),
                            Money(x.GetProperty("amount").GetString()!),x.GetProperty("category").GetString()!.Trim())).ToArray();
                    }
                    store.SaveBankStatementSettings(s,month,manual==null?null:new A.BankManualAmounts(Money(V("leave")),Money(V("reward")),A.BankStatementCalculator.AdditionTotal(items!)),V("payer"),V("iban"),new(V("sign1"),V("sign2"),V("sign3")),items);
                    store.ExportBookCopy(Path.Combine(dir,"backup.zip"));
                    return new Page{Changed=true,Title="حُفظت إعدادات الكشف"};
                }
                return BankSettings(s,month,manual);
            }
            var old=id==""?null:periods.Single(x=>x.Id.ToString()==id);
            if(op is "bankPeriod" or "bankPeriodSave"){
                Check(old?.IsConfirmed!=true,"ألغِ اعتماد الفترة لتعديلها.");
                var template=old??periods.FirstOrDefault(x=>x.Id.ToString()==key)??periods.FirstOrDefault(x=>x.Month==month)??periods.FirstOrDefault();
                var c=template?.Committee;
                if(op=="bankPeriodSave"){
                    string? Optional(string f)=>V(f)==""?null:V(f);
                    var committee=new A.BankCommittee(Optional("rank1"),Optional("position1"),old?.Committee?.FirstDate,
                        Optional("rank2"),Optional("position2"),old?.Committee?.SecondDate,old?.Committee?.DefaultsInitialized??(V("first")+V("second")!=""?true:null));
                    var next=new A.BankPeriod(old?.Id??Guid.NewGuid(),V("period"),Day("start"),Day("end"),ParseAmount(V("opening")),
                        V("first"),V("second"),old?.AcceptedContractMissing,old?.AcceptedContractAmount,old?.Movements??[],committee,old?.ConfirmedAt,old?.Extra);
                    return Save(next);
                }
                page.Title=old==null?"فترة مطابقة جديدة":"تعديل الفترة واللجنة";
                page.Info="ابدأ بتمويل الشهر السابق وانتهِ قبل التمويل الجديد.";
                Form("period","شهر الرواتب",old?.Month??month);Form("start","تاريخ التمويل",Date(old?.Start??today));Form("end","نهاية الفترة",Date(old?.End??today));
                Form("opening","الرصيد الافتتاحي",old?.OpeningBalance.ToString()??"0");
                Form("first","عضو اللجنة الأول",template?.FirstMember);Form("rank1","الرتبة",c?.FirstRank);Form("position1","المنصب",c?.FirstPosition);
                Form("second","عضو اللجنة الثاني",template?.SecondMember);Form("rank2","الرتبة",c?.SecondRank);Form("position2","المنصب",c?.SecondPosition);
                Write("حفظ الفترة","bankPeriodSave",id);return page;
            }
            var p=old??throw new InvalidDataException("اختر فترة محفوظة.");
            var totals=A.BankReconciliation.Calculate(p);
            var balanced=totals.Funding>0&&totals.Balance==0;
            var caption=p.Month+" · "+Date(p.Start)+" — "+Date(p.End);
            page.Info=caption;
            if(op=="bankReport"){
                Check(p.Movements.Count>0,"أضف حركة أولاً.");
                return FilePage(dir,"كشف مطابقة المصرف "+caption,"pdf",WindowsReports.Reconciliation(s,p));
            }
            if(op=="bankOpen"){
                page.Title=p.IsConfirmed?"مطابقة معتمدة":"مطابقة مفتوحة";
                page.Info+="\nالافتتاحي "+Money(p.OpeningBalance)+" · التمويل "+Money(totals.Funding)+" · الدائن "+Money(totals.Credits)+" · المدين "+Money(totals.Debits)+" · الختامي "+Money(totals.Balance);
                if(totals.OutstandingRefunds.Count>0)page.Info+=" · المتبقي من المسترجع "+Money(totals.OutstandingRefunds.Sum(x=>x.Remaining));
                if(p.Movements.Count>0)Action("كشف مطابقة المصرف","bankReport",id);
                if(!p.IsConfirmed){
                    Action("إضافة حركة","bankMove",id);Action("المقترحات","bankSuggestions",id);Action("تعديل الفترة","bankPeriod",id);
                    Action("اعتماد الفترة","bankReview",id);
                }else Action("إلغاء اعتماد الفترة","bankUnlock",id,"","delete");
                Action("فترة جديدة","bankPeriod","",id);
                foreach(var line in totals.Lines){
                    var m=line.Movement;
                    var kind=m.IsFunding?"تمويل":m.IsRefund?"مسترجع":m.RefundOf!=null?"إعادة":m.Direction==A.MovementDirection.Credit?"دائن":"مدين";
                    Row(m.Description,Date(m.Date)+" · "+kind+" · الرصيد "+Money(line.Balance)+(m.Matched?" · مطابق":""),Money(m.Amount),
                        p.IsConfirmed?[]:[new Cmd("تعديل","bankMove",id,m.Id.ToString())]);
                }
                return page;
            }
            if(op=="bankUnlock"){Check(p.IsConfirmed);return Save(A.BankReconciliation.Unconfirm(p));}
            Check(!p.IsConfirmed,"الفترة معتمدة ومقفلة.");
            if(op is "bankReview" or "bankConfirm"){
                var period=A.MonthNames.SortKey(p.Month);
                bool needsStamp=period is >=202601 and <202607&&!A.MobileTaxLedger.Read(s.SettingsPlists.GetValueOrDefault(A.BankReconciliation.SettingsKey)).ContainsKey(period)&&store.MobileTaxGross(s,p.Month).HasValue;
                if(op=="bankConfirm"){
                    decimal? stamp=needsStamp?A.PayrollSpreadsheet.ParseMoney(V("stamp")):null;
                    Check(!needsStamp||stamp>=0,"راجع رسم الطابع العدلي.");
                    return Save(A.BankReconciliation.Confirm(p,DateTime.UtcNow),stamp);
                }
                page.Title="مراجعة اعتماد المطابقة";
                page.Info+=" · التمويل "+Money(totals.Funding)+" · الرصيد الختامي "+Money(totals.Balance);
                if(!balanced)page.Warnings.Add("التمويل أو الرصيد يحتاج مراجعة. تأكد من كشف المصرف الورقي قبل الاعتماد اليدوي.");
                if(needsStamp)Form("stamp","رسم الطابع العدلي");
                Write(balanced?"تأكيد الاعتماد":"اعتماد يدوي رغم التنبيهات","bankConfirm",id);return page;
            }
            if(op is "bankSuggestions" or "bankSuggest" or "bankPost"){
                var options=BankSuggestions.For(store.Snapshot(p.Month),p);
                page.Title="الحركات المقترحة";
                if(op=="bankSuggestions"){
                    if(options.Count==0)page.Info="لا توجد مبالغ متاحة للاقتراح لهذه الفترة.";
                    foreach(var x in options)Row(x.Title,"مدين",Money(x.Amount),new Cmd("اختيار","bankSuggest",id,x.Id));
                    return page;
                }
                var chosen=options.Single(x=>x.Id==key);
                if(op=="bankPost"){
                    var m=new A.BankMovement(Guid.NewGuid(),Day("date"),chosen.Title,chosen.Amount,A.MovementDirection.Debit,chosen.Id,chosen.Lines);
                    return Save(p with{Movements=p.Movements.Append(m).ToArray()});
                }
                page.Title=chosen.Title;page.Info+=" · "+Money(chosen.Amount);Form("date","تاريخ التنفيذ",Date(p.Start));
                Write("إضافة الحركة","bankPost",id,key);return page;
            }
            Check(op is "bankMove" or "bankMoveSave");
            var prior=key==""?null:p.Movements.Single(m=>m.Id.ToString()==key);
            var refunds=p.Movements.Where(m=>m.IsRefund&&m.Id!=prior?.Id).Select((m,i)=>(m.Id,label:$"{i+1} · {Date(m.Date)} · {m.Description} · {Money(m.Amount)}")).ToList();
            if(op=="bankMoveSave"){
                var refund=V("refundOf");
                Guid? linked=refund is "" or "بدون ربط"?null:refunds.Single(x=>x.label==refund).Id;
                var type=V("type");Check(type is "دائن" or "مدين" or "تمويل" or "مبلغ مسترجع","اختر نوع الحركة.");
                var move=new A.BankMovement(prior?.Id??Guid.NewGuid(),Day("date"),V("description"),ParseAmount(V("amount")),
                    type=="مدين"?A.MovementDirection.Debit:A.MovementDirection.Credit,prior?.SourceId,prior?.SourceLineIds,linked,
                    type=="مبلغ مسترجع",type=="تمويل",prior?.Matched??false,prior?.Extra);
                var moves=prior==null?p.Movements.Append(move):p.Movements.Select(x=>x.Id==prior.Id?A.BankReconciliation.Replace(prior,move):x);
                return Save(p with{Movements=moves.ToArray()});
            }
            page.Title=prior==null?"حركة جديدة":"تعديل الحركة";
            Form("description","البيان",prior?.Description);Form("date","تاريخ المصرف",Date(prior?.Date??p.Start));Form("amount","المبلغ",prior?.Amount.ToString());
            Form("type","نوع الحركة",prior?.IsFunding==true?"تمويل":prior?.IsRefund==true?"مبلغ مسترجع":prior?.Direction==A.MovementDirection.Debit?"مدين":"دائن",["دائن","مدين","تمويل","مبلغ مسترجع"]);
            if(refunds.Count>0)Form("refundOf","ربط بمسترجع",refunds.FirstOrDefault(x=>x.Id==prior?.RefundOf).label??"بدون ربط",["بدون ربط",..refunds.Select(x=>x.label)]);
            Write("حفظ الحركة","bankMoveSave",id,key);return page;
        }
    }
}
