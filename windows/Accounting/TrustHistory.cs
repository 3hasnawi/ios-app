namespace SalaryDesktop.Core;

public sealed record CashMonth(int Period, SalaryTrustEntry[] Rows);
public sealed record CancelledPayment(string EntryId,string Name,int Year,int Month,SalaryTrustPayment Payment,
    string CancelledOn,string Reason,bool Legacy,string? ImportedPaymentDate=null);

public static partial class SalaryTrust
{
    static bool Same(string a,string b)=>StringComparer.OrdinalIgnoreCase.Equals(a,b);
    static int Period(SalaryTrustEntry e)=>e.Year*100+e.Month;
    public static bool PendingName(SalaryTrustEntry e)=>e.NameReviewIds is {Length:>0};
    public static bool CanDelete(SalaryTrustEntry e)=>!e.LegacyPaid && e.Payments.Count==0 && !PendingName(e) && e.BookIds is not {Count:>0};
    public static IEnumerable<int> Periods(SalaryTrustLedger ledger)=>ledger.Entries.Select(Period)
        .Concat((ledger.CashMonths??[]).Select(m=>m.Period)).Distinct().OrderDescending();
    public static SalaryTrustEntry[] StatementRows(SalaryTrustLedger ledger,int period)=>
        (ledger.CashMonths??[]).SingleOrDefault(m=>m.Period==period)?.Rows ??
        ledger.Entries.Where(e=>Period(e)==period && e.CashDetached!=true).ToArray();

    static void ValidateHistory(SalaryTrustLedger ledger,HashSet<Guid> ids){
        var periods=new HashSet<int>();
        foreach(var m in ledger.CashMonths??[]){
            if(m==null||!periods.Add(m.Period)||m.Period<FirstCashMonth||m.Period%100 is <1 or >12||m.Period>220012||
                m.Rows==null||m.Rows.Any(e=>e==null || Period(e)!=m.Period || e.Payments==null || e.Payments.Count!=0 || e.LegacyPaid ||
                    e.BookIds is {Count:>0} || e.ReviewPending || e.CashDetached==true || PendingName(e)))
                throw new InvalidDataException("قائمة تحويل الأمانات غير صالحة.");
            Validate(new(1,m.Rows,false));
        }
        foreach(var c in ledger.CancelledPayments??[]){
            if(c?.Payment==null)throw new InvalidDataException("بيانات إلغاء غير مكتملة.");
            var p=c.Payment;
            if(!Guid.TryParse(c.EntryId,out _) || !Guid.TryParse(p.Id,out var id)|| !ids.Add(id) ||
                c.Month is <1 or >12 || c.Year is <1900 or >2200 || string.IsNullOrWhiteSpace(c.Name) ||
                !ValidDate(c.CancelledOn) || string.IsNullOrWhiteSpace(c.Reason) || c.Reason.Length>500 ||
                p.Amount is <=0 or >Maximum || p.BookNumber is null || p.Note is null || p.BookDate is null ||
                (p.BookDate.Length>0 && !ValidDate(p.BookDate)))
                throw new InvalidDataException("حركة إلغاء غير صالحة أو معرّف صرف مكرّر.");
        }
        if(!ledger.Entries.Any(PendingName))return;
        var map=ledger.Entries.ToDictionary(e=>e.Id,StringComparer.OrdinalIgnoreCase);
        foreach(var e in ledger.Entries.Where(PendingName)){
            if(!e.ReviewPending || e.NameReviewIds!.Any(id=>!map.TryGetValue(id,out var other)||Same(e.Id,id)||Period(other)!=Period(e)))
                throw new InvalidDataException("مرجع مراجعة اسم الأمانة غير صالح.");
        }
    }

    static string? CashIdentifier(string? raw){
        if(string.IsNullOrEmpty(raw))return null;
        var digits=string.Concat(raw.Select(System.Globalization.CharUnicodeInfo.GetDecimalDigitValue)
            .Where(n=>n>=0).Select(n=>(char)('0'+n)));
        return digits.Any(c=>c!='0') ? digits : null;
    }

    static bool Similar(SalaryTrustEntry a,SalaryTrustEntry b){
        if(b.CashUnifiedId!=null && CashIdentifier(a.CashUnifiedId)==b.CashUnifiedId)return true;
        var l=PayrollAnalysis.Normalize(a.Name).Split(' ',StringSplitOptions.RemoveEmptyEntries);
        var r=PayrollAnalysis.Normalize(b.Name).Split(' ',StringSplitOptions.RemoveEmptyEntries);
        if(l.Length>r.Length)(l,r)=(r,l);
        if(l.Length<2 || r.Length-l.Length>1)return false;
        if(l.Length>=4 && l.Length==r.Length && l.Where((w,i)=>r[i]!=w).Count()==1)return true;
        if(l.Length+1==r.Length){
            int matched=0;
            foreach(var word in r)if(matched<l.Length && l[matched]==word)matched++;
            if(matched==l.Length)return true;
        }
        string x=string.Concat(l),y=string.Concat(r);
        if(x.Length>y.Length)(x,y)=(y,x);
        if(x.Length<5 || y.Length-x.Length>1)return false;
        int k=0;while(k<x.Length && x[k]==y[k])k++;
        if(k==x.Length)return true;
        if(y.Length>x.Length)return x[k..]==y[(k+1)..];
        return x[(k+1)..]==y[(k+1)..] || k+1<x.Length && x[k]==y[k+1] && x[k+1]==y[k] && x[(k+2)..]==y[(k+2)..];
    }

    static SalaryTrustEntry Attach(SalaryTrustEntry old,SalaryTrustEntry fresh){
        if(Paid(old)>fresh.Amount || old.LegacyPaid && old.Amount!=fresh.Amount)
            return old with{CashDetached=true,CashUnifiedId=fresh.CashUnifiedId??old.CashUnifiedId};
        return old with{Name=fresh.Name,Rank=fresh.Rank,Workplace=fresh.Workplace,Amount=fresh.Amount,
            CaseStatus=fresh.CaseStatus,
            CashUnifiedId=fresh.CashUnifiedId??old.CashUnifiedId,CashDetached=null};
    }
    static SalaryTrustLedger Reconcile(SalaryTrustLedger ledger,int period,List<SalaryTrustEntry> current){
        var old=ledger.Entries.Where(e=>Period(e)==period).ToDictionary(Key);
        var names=current.Select(Key).ToHashSet();
        var missing=old.Values.Where(e=>!names.Contains(Key(e)) && Paid(e)>0).ToArray();
        var updated=new Dictionary<string,SalaryTrustEntry>();
        var list=new List<SalaryTrustEntry>();
        foreach(var row in current){
            var key=Key(row);
            old.TryGetValue(key,out var prior);
            var item=prior==null ? row : Attach(prior,row);
            // لا نعيد فتح قرار فصل اسم مستمر. راجع العائد من خارج الرصيد والمعلّق فقط مع الأسماء الجديدة.
            if(prior==null || PendingName(item) ||
                prior.CashDetached==true && Paid(prior)==0 && !prior.ReviewPending){
                var previousIds=item.NameReviewIds?.ToHashSet(StringComparer.OrdinalIgnoreCase);
                var ids=missing.Where(e=>previousIds?.Contains(e.Id)==true || Similar(e,row)).Select(e=>e.Id).ToArray();
                if(ids.Length>0 || previousIds!=null)
                    item=item with{ReviewPending=ids.Length>0,NameReviewIds=ids.Length==0?null:ids};
            }
            updated.Add(key,item);
            // صف الكشف يطابق الاستيراد نفسه. الرقم السابق للمتابعة فقط.
            list.Add(row with{Id=item.Id});
        }
        var entries=new List<SalaryTrustEntry>();
        foreach(var e in ledger.Entries){
            if(Period(e)!=period)entries.Add(e);
            else if(updated.Remove(Key(e),out var item))entries.Add(item);
            else{
                var absent=PendingName(e) ? e with{ReviewPending=false,NameReviewIds=null} : e;
                if(absent.AutomaticCash!=true || !CanReconcileCash(absent))
                    entries.Add(absent with{CashDetached=true});
            }
        }
        entries.AddRange(updated.Values);
        CashMonth[] months=[..(ledger.CashMonths??[]).Where(m=>m.Period!=period),new(period,list.ToArray())];
        var result=ledger with{Entries=entries,CashMonths=months.OrderBy(m=>m.Period).ToArray()};
        Validate(result);
        var previous=ledger.CashMonths?.SingleOrDefault(m=>m.Period==period);
        if(previous!=null && entries.SequenceEqual(ledger.Entries) && previous.Rows.SequenceEqual(list))return ledger;
        return result;
    }
    static SalaryTrustLedger RemoveCandidate(SalaryTrustLedger ledger,string id){
        var entries=ledger.Entries.Select(e=>{
            if(!PendingName(e))return e;
            string[] ids=e.NameReviewIds!.Where(x=>!Same(x,id)).ToArray();
            return e with{ReviewPending=ids.Length!=0,NameReviewIds=ids.Length==0?null:ids};
        }).ToArray();
        return ledger with{Entries=entries};
    }
    public static SalaryTrustLedger ResolveName(SalaryTrustLedger ledger,string entryId,string? candidate){
        var item=ledger.Entries.Single(e=>Same(e.Id,entryId));
        if(!PendingName(item)||item.CashDetached==true)throw new InvalidDataException("أعد فتح مراجعة الأسماء.");
        var result=ledger;
        if(candidate==null){
            result=ledger with{Entries=ledger.Entries.Select(e=>e==item ? e with{ReviewPending=false,NameReviewIds=null}:e).ToArray()};
        }else{
            var original=ledger.Entries.Single(e=>Same(e.Id,candidate));
            var month=ledger.CashMonths?.SingleOrDefault(m=>m.Period==Period(item));
            if(month==null || !item.NameReviewIds!.Any(id=>Same(id,candidate)) || original.CashDetached!=true ||
                Paid(original)==0 || Period(original)!=Period(item) || Paid(item)>0 ||
                !month.Rows.Any(r=>Same(r.Id,item.Id) && Key(r)==Key(item) && r.Amount==item.Amount) || month.Rows.Any(r=>Same(r.Id,candidate)))
                throw new InvalidDataException("تعذّر تأكيد تطابق القيدين. راجع قائمة الشهر والكتب.");
            // قد يعود القيد غير المصروف بملاحظة محفوظة. لا تُفقد عند تأكيد أن الاسمين لشخص واحد.
            var note=original.Note;
            if(!string.IsNullOrWhiteSpace(item.Note) && note!=item.Note){
                note=string.IsNullOrWhiteSpace(note) ? item.Note : note+"\n"+item.Note;
                if(note.Length>2000)throw new InvalidDataException("ملاحظتا القيدين تتجاوزان ٢٠٠٠ حرف. لم يُدمج الاسمان. راجع الملاحظات أولاً.");
            }
            var books=(original.BookIds??[]).Concat(item.BookIds??[]).Distinct(StringComparer.OrdinalIgnoreCase).ToArray();
            var merged=Attach(original,item) with{Name=item.Name,Rank=item.Rank,Workplace=item.Workplace,Note=note,
                LocallyManaged=true,BookIds=books.Length>0?books:original.BookIds,
                CaseStatus=item.CaseStatus.Length>0?item.CaseStatus:original.CaseStatus,
                CashUnifiedId=item.CashUnifiedId??original.CashUnifiedId};
            var fixedMonth=month with{Rows=month.Rows.Select(r=>Same(r.Id,item.Id)?r with{Id=original.Id}:r).ToArray()};
            result=RemoveCandidate(ledger with{Entries=ledger.Entries.Where(e=>e!=item).Select(e=>e==original?merged:e).ToArray(),
                CashMonths=ledger.CashMonths!.Select(m=>m==month?fixedMonth:m).ToArray()},candidate);
        }
        Validate(result);return result;
    }
    public static SalaryTrustLedger CancelPayment(SalaryTrustLedger ledger,string entryId,string? paymentId,string reason){
        reason=reason.Trim();
        if(reason.Length is 0 or >500)throw new InvalidDataException("أدخل سبب الإلغاء بما لا يتجاوز ٥٠٠ حرف.");
        var e=ledger.Entries.Single(x=>Same(x.Id,entryId));
        var p=e.LegacyPaid && paymentId==null ? new SalaryTrustPayment(Guid.NewGuid().ToString(),e.Amount,"","",""):
            e.Payments.SingleOrDefault(x=>Same(x.Id,paymentId??""))??throw new InvalidDataException("الحركة غير متاحة للإلغاء.");
        var date=TimeZoneInfo.ConvertTimeBySystemTimeZoneId(DateTime.UtcNow,"Arabic Standard Time").ToString("yyyy-MM-dd",System.Globalization.CultureInfo.InvariantCulture);
        var log=new CancelledPayment(e.Id,e.Name,e.Year,e.Month,p,date,reason,e.LegacyPaid,e.ImportedPaymentDate);
        var updated=e with{LegacyPaid=false,ImportedPaymentDate=e.LegacyPaid?null:e.ImportedPaymentDate,LocallyManaged=true,
            Payments=e.Payments.Where(x=>x!=p).ToArray()};
        var fresh=ledger.CashMonths?.SingleOrDefault(m=>m.Period==Period(e))?.Rows.SingleOrDefault(x=>Same(x.Id,e.Id));
        if(e.CashDetached==true && fresh!=null)updated=Attach(updated,fresh);
        var result=ledger with{Entries=ledger.Entries.Select(x=>x==e?updated:x).ToArray(),CancelledPayments=[..ledger.CancelledPayments??[],log]};
        if(Paid(updated)==0)result=RemoveCandidate(result,e.Id);
        Validate(result);return result;
    }
}
