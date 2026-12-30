using System.Globalization;
namespace SalaryDesktop.Core;
public static class TemplateLetterPdf
{
    public sealed record ItemSummary(int Count, decimal Total);
    public static Dictionary<string,ItemSummary> Summarize(IEnumerable<Employee> employees){
        var result=new Dictionary<string,ItemSummary>(StringComparer.Ordinal);
        foreach(var employee in employees)foreach(var item in StandardReports.Items(employee)){
            result.TryGetValue(item.Key,out var old);
            result[item.Key]=new((old?.Count??0)+1,(old?.Total??0)+item.Value);
        }
        return result;
    }
    public static Dictionary<string,ItemSummary> Summary(BackupSnapshot s,string month){
        if(s.Months.SingleOrDefault(m=>m.Name==month)?.Summary is {Length:>0} data)
            return System.Text.Json.JsonSerializer.Deserialize<Dictionary<string,ItemSummary>>(data,LetterTemplate.Json)??throw new InvalidDataException("تعذرت قراءة ملخص بنود الشهر.");
        return Summarize(s.Employees.Where(e=>e.Month==month));
    }
    public static string[] Items(BackupSnapshot s,string month)=>Summary(s,month).Where(p=>p.Value.Total!=0).Select(p=>p.Key).Order().ToArray();
    public static long Whole(decimal value)=>value>0&&value<=9_007_199_254_740_991m&&value==decimal.Truncate(value)?checked((long)value):throw new InvalidDataException("المبلغ يجب أن يكون عدداً صحيحاً موجباً.");
    public static byte[] LayoutPreview(LetterTemplate t,string month,LetterFonts fonts,bool includeAccount=false,TransferEntry? linkedEntry=null,bool original=false){
        string Or(string? s,string hint)=>string.IsNullOrWhiteSpace(s)?(original?"":hint):LetterTemplate.FormatNumbers(s);
        string Signer(string s){
            var parts=s.Trim().Split('\n');
            if(parts.Length==1)return s;
            if(parts.Length>3)return "توقيع غير مكتمل";
            return string.Join('\n',Enumerable.Range(0,3).Select(i=>i<parts.Length&&!string.IsNullOrWhiteSpace(parts[i])?parts[i]:"…"));
        }
        bool noSigners=new[]{t.FirstSigner,t.SecondSigner,t.ThirdSigner}.All(string.IsNullOrWhiteSpace);
        var preview=t with{Header=Or(t.Header,"الترويسة"),Number=Or(t.Number,"العدد"),Recipient=Or(t.Recipient,"الجهة المرسل إليها"),Subject=Or(t.Subject,"الموضوع"),
            FirstSigner=noSigners && !original?"التوقيع":Signer(t.FirstSigner),SecondSigner=Signer(t.SecondSigner),ThirdSigner=Signer(t.ThirdSigner),Footer=Or(t.Footer,"نسخة منه إلى")};
        int key=string.IsNullOrWhiteSpace(month)&&string.IsNullOrWhiteSpace(t.BodyMonth)?0:LetterDates.BodyKey(month,t.BodyMonth);
        string body=System.Text.RegularExpressions.Regex.Replace(Or(t.Body,"متن الكتاب"),@"\{\{([^{}]+)\}\}",m=>m.Groups[1].Value switch{
            "الشهر" when key!=0=>AdaptiveLetterPdf.MonthName(key%100),
            "السنة" when key!=0=>AdaptiveLetterPdf.Eastern((key/100).ToString()),
            "المبلغ" when linkedEntry!=null=>AdaptiveLetterPdf.Eastern(AdaptiveLetterPdf.Grouped(Whole(linkedEntry.Amount))),
            "المبلغ كتابة" when linkedEntry!=null=>ArabicAmountWords.Dinars(Whole(linkedEntry.Amount)),
            "المستفيد" when t.TransferLink!=null=>t.TransferLink.Entity,
            "المصرف والفرع" when t.TransferLink!=null=>t.TransferLink.Branch,
            "الحساب" when includeAccount&&!string.IsNullOrWhiteSpace(t.Account)=>t.Account,
            var field=>original?m.Value:"«"+field+"»"});
        return Document(preview,body,fonts,null,[],fitFooterWritingSpace:true,customBook:true);
    }
    public static bool MatchesBeneficiary(LetterTemplate t,TransferEntry entry){
        if(t.TransferLink is not {} link || link.Inactive==true || link.IndividualOnly==true && entry.Group!=TransferGroup.Anbar || entry.Account is not {} account)return false;
        var number=TransferPreparation.NormalizeAccount(t.Account);
        return PayrollAnalysis.Normalize(account.Entity)==PayrollAnalysis.Normalize(link.Entity) && number.Length>0 &&
            new[]{account.Iban,TransferPreparation.LocalAccount(account)??""}.Any(n=>TransferPreparation.NormalizeAccount(n)==number);
    }
    public static TransferEntry LinkedEntry(LetterTemplate t,string month,TransferSnapshot transfers){
        var entries=transfers.Entries.Where(e=>e.Month==month && MatchesBeneficiary(t,e) &&
            (t.TransferLink!.EntryId==null || e.Id==t.TransferLink.EntryId)).ToArray();
        if(entries.Length!=1 || entries[0].Group==TransferGroup.Unresolved || TransferPreparation.Issues(entries[0]).Count>0)
            throw new InvalidDataException("راجع قيد المستفيد في تحويلات هذا الشهر.");
        return entries[0];
    }
    public static byte[] Custom(LetterTemplate t,BackupSnapshot s,string month,LetterFonts fonts,TransferSnapshot? transfers=null){
        if(t.TransferLink==null && t.Source is ("manual" or "none"))return LayoutPreview(t,month,fonts,includeAccount:true,original:true);
        t.Validate();
        if(MonthNames.SortKey(month)==0)throw new InvalidDataException("اختر شهر الكتاب.");
        var key=LetterDates.BodyKey(month,t.BodyMonth);
        var values=new Dictionary<string,string>{{"الشهر",AdaptiveLetterPdf.MonthName(key%100)},{"السنة",AdaptiveLetterPdf.Eastern((key/100).ToString())}};
        var checks=new List<string>();
        decimal amount;
        if(t.TransferLink is {} link){
            var entry=LinkedEntry(t,month,transfers??throw new InvalidDataException("تعذّر تحميل تحويلات الشهر."));
            amount=entry.Amount;
            values["المستفيد"]=entry.Account!.Entity;
            values["المصرف والفرع"]=entry.Account.Branch;
            if(t.Recipient==link.Branch)t=t with{Recipient=entry.Account.Branch};
        }else amount=t.Source switch{
            "payroll"=>Summary(s,month).GetValueOrDefault(t.SourceName)?.Total??throw new InvalidDataException("بند الرواتب غير موجود في الشهر المختار."),
            "execution"=>PayrollAnalysis.Groups(s,month).SingleOrDefault(g=>g.Title==t.SourceName&&g.MissingAmounts==0)?.Total??throw new InvalidDataException("راجع مبالغ الجهة في الشهر المختار."),
            _=>throw new InvalidDataException("مصدر المبلغ غير معروف.")};
        var n=Whole(amount);
        if(!t.Body.Contains("{{المبلغ}}")&&!t.Body.Contains("{{المبلغ كتابة}}"))throw new InvalidDataException("أضف حقل المبلغ إلى المتن.");
        values["المبلغ"]=AdaptiveLetterPdf.Eastern(AdaptiveLetterPdf.Grouped(n));values["المبلغ كتابة"]=ArabicAmountWords.Dinars(n);
        if(t.Body.Contains("{{المبلغ}}"))checks.Add(n.ToString(CultureInfo.InvariantCulture));
        if(!string.IsNullOrWhiteSpace(t.Account)){
            var account=TransferPreparation.NormalizeAccount(t.Account);
            if(!TransferPreparation.ValidIban(account)&&!(account.Length==15&&account.All(char.IsAsciiDigit)))throw new InvalidDataException("راجع رقم الحساب.");
            if(!t.Body.Contains("{{الحساب}}"))throw new InvalidDataException("أضف حقل الحساب إلى المتن.");
            values["الحساب"]=account;checks.Add(account);
        }
        var formatted=t with{Header=LetterTemplate.FormatNumbers(t.Header),Recipient=LetterTemplate.FormatNumbers(t.Recipient),Subject=LetterTemplate.FormatNumbers(t.Subject),Footer=LetterTemplate.FormatNumbers(t.Footer)};
        return Document(formatted,LetterTemplate.Fill(LetterTemplate.FormatNumbers(t.Body),values),fonts,null,checks,fitFooterWritingSpace:true,customBook:true);
    }
    public static byte[] Document(LetterTemplate t,string body,LetterFonts fonts,LetterTable? table,IReadOnlyList<string> checks,bool fitFooterWritingSpace=false,bool customBook=false){
        var style=t.Style();var dates=LetterDates.Resolve(style);
        var blocks=AdaptiveLetterPdf.Opening(style,dates.Outgoing,body);
        if(table!=null)blocks.Add(LetterBlock.Of(table));
        if(fitFooterWritingSpace && new[]{style.First,style.Second,style.Third}.All(string.IsNullOrWhiteSpace))
            blocks.Add(LetterBlock.Of(new LetterTable([], [new[]{"","",""}], "Times New Roman",32,[1,1,1],ShowBorders:false)));
        else blocks.Add(AdaptiveLetterPdf.Signatures(style,dates.Committee));
        blocks.Add(AdaptiveLetterPdf.Footer(style, fitFooterWritingSpace));
        return AdaptiveLetterPdf.Write(blocks,fonts,false,style.SignatureOffset,checks,t,customBook:customBook);
    }
}
