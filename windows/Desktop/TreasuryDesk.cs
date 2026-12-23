using System.IO;
using A=SalaryDesktop.Core;
namespace AnbarPayroll.Desktop;
public partial class MainWindow
{
    static string?[] SchoolSources(A.LetterTemplate template,IEnumerable<string> names)
    {
        var available=names.ToHashSet(StringComparer.Ordinal);
        string? Resolve(int index,params string[] labels){
            if(template.TreasuryItems is {} saved && index<saved.Length)
                return available.Contains(saved[index])?saved[index]:null;
            var keys=labels.Select(A.PayrollAnalysis.Normalize).ToHashSet();
            var matches=available.Where(n=>keys.Contains(A.PayrollAnalysis.Normalize(n))).Take(2).ToArray();
            return matches.Length==1?matches[0]:null;
        }
        return [Resolve(0,"رسم طابع","رسم الطابع","رسم الطابع الضريبي"),Resolve(1,"بناء المدارس","بناء مدارس")];
    }

    readonly System.Collections.Concurrent.ConcurrentDictionary<string,(string Source,string Month,string[] Items,byte[] Pdf)> reviewedTreasury=new();
    void TreasuryBook(A.BackupSnapshot s,string month,string id,BookCommand command){
        bool schools=id=="treasury_schools";
        var template=Builtin(s,id);
        string Money(long value)=>A.AdaptiveLetterPdf.Eastern(A.AdaptiveLetterPdf.Grouped(value));
        string[] selected;
        string? linkedIban=null;
        long total;
        A.LetterTable table;
        if(schools){
            var names=A.TemplateLetterPdf.Items(s,month);
            if(names.Length==0)throw new InvalidDataException("لا توجد بنود رواتب ذات مبالغ لهذا الشهر.");
            var sources=SchoolSources(template,names);
            if(command!=BookCommand.Preview || sources[0]==null || sources[1]==null || sources[0]==sources[1]){
                var first=Choices(names);first.SelectedItem=sources[0];
                var second=Choices(names);second.SelectedItem=sources[1];
                if(!InputForm(BookTitles[id],"متابعة",Column(Labeled("بند رسم الطابع الضريبي",first,360),
                    Labeled("بند بناء المدارس",second,360))))return;
                sources=[first.SelectedItem as string,second.SelectedItem as string];
            }
            if(sources[0] is not string firstName || sources[1] is not string secondName)
                throw new InvalidDataException("اختر بنود مبلغ كتاب الخزينة.");
            if(firstName==secondName)throw new InvalidDataException("اختر بندين مختلفين.");
            selected=[firstName,secondName];
            var summaries=A.TemplateLetterPdf.Summary(s,month);
            long Total(string item){
                var sheet=A.StandardReports.ItemList(s,month,item);
                if(!summaries.TryGetValue(item,out var summary)||summary.Count!=sheet.Rows.Count||summary.Total!=sheet.Total)
                    throw new InvalidDataException("تفاصيل الرواتب لا تطابق ملخص بند "+item);
                return A.TemplateLetterPdf.Whole(sheet.Amounts!.Sum(v=>(decimal)A.TemplateLetterPdf.Whole(v)));
            }
            var stamp=Total(firstName);var other=Total(secondName);total=A.TemplateLetterPdf.Whole((decimal)stamp+other);
            table=new([], [new[]{"رسم طابع ضريبي",Money(stamp)},new[]{"بناء المدارس",Money(other)},new[]{"المجموع",Money(total)}],"Times New Roman",22,[2,1],BoldLastRow:true,WidthFraction:.5,AlignRight:true);
            template=template with{TreasuryItems=selected};
        }else{
            var guarantee=A.BankStatementCalculator.Calculate(s,month).Treasury;
            if(guarantee.Error!=null)throw new InvalidDataException(guarantee.Error);
            if(guarantee.Title is not string title)throw new InvalidDataException("لا توجد استقطاعات تضمين نافذة لهذا الشهر.");
            var entry=A.TransferPreparation.Prepare(s,month).Entries.Single(e=>e.Id=="deduction|"+title);
            if(entry.Group!=A.TransferGroup.Anbar || entry.Amount!=guarantee.Total || A.TransferPreparation.Issues(entry).Count>0)
                throw new InvalidDataException("راجع ربط قيد التضمين وحسابه في فرع الأنبار.");
            if(entry.Account?.Iban is {Length:>0} iban){
                linkedIban=A.TransferPreparation.NormalizeAccount(iban);
                if(string.IsNullOrWhiteSpace(template.Account))template=template with{Account=linkedIban};
            }
            selected=[title];
            if(guarantee.Rows.Any(r=>string.IsNullOrWhiteSpace(r.Rank)))throw new InvalidDataException("راجع الرتبة في استقطاعات التضمين.");
            total=A.TemplateLetterPdf.Whole(guarantee.Total);
            var rows=guarantee.Rows.OrderBy(r=>A.PayrollAnalysis.Normalize(r.Name))
                .Select((r,i)=>new[]{(i+1).ToString(System.Globalization.CultureInfo.InvariantCulture),r.Rank,r.Name,A.AdaptiveLetterPdf.Grouped(A.TemplateLetterPdf.Whole(r.Amount!.Value)),"خزينة الأنبار"}).ToList();
            rows.Add(["","","المجموع",A.AdaptiveLetterPdf.Grouped(total),""]);
            table=new(["ت","الرتبة","الاسم الكامل","المبلغ","جهة التنفيذ"],rows,"Arial",18,[34,75,190,101,169],BoldLastRow:true,TreasuryNames:true);
        }
        var payer=A.TransferPreparation.Payer(s).Iban;
        if(string.IsNullOrEmpty(template.Account)&&s.SettingsPlists.ContainsKey("transferReferenceArchiveData"))
            template=template with{Account=A.LetterReferencePack.IndividualAccount(A.LetterReferencePack.Read(s),"tax_social",payer)??""};
        byte[] Render(A.LetterTemplate t){
            t.Validate();A.IndividualLetterBody.Validate(id,t.Body);
            var beneficiary=A.TransferPreparation.NormalizeAccount(t.Account);
            if(linkedIban!=null && beneficiary!=linkedIban)throw new InvalidDataException("حساب الكتاب لا يطابق حساب جهة التضمين.");
            if(!A.TransferPreparation.ValidIban(payer)||!A.TransferPreparation.ValidIban(beneficiary)||beneficiary==payer)throw new InvalidDataException("راجع آيبان الجهة الدافعة والخزينة.");
            int key=A.LetterDates.BodyKey(month,t.BodyMonth);
            var values=new Dictionary<string,string>{{"المبلغ",Money(total)},{"المبلغ كتابة",A.ArabicAmountWords.Dinars(total)},{"الشهر",A.AdaptiveLetterPdf.MonthName(key%100)},{"السنة",A.AdaptiveLetterPdf.Eastern((key/100).ToString())},{"حسابنا",payer},{"حساب المستفيد",beneficiary}};
            // Preserve the shared template field in saved books, including templates restored from Apple devices.
            if(!schools)values["سبب التضمين"]="مبالغ الإيراد النهائي للتضمين لمنسوبي قيادتنا المدرجة أسماؤهم أدناه";
            var result=A.TemplateLetterPdf.Document(t,A.LetterTemplate.Fill(A.LetterTemplate.FormatNumbers(t.Body),values),DocumentFonts(),table,[payer,beneficiary,total.ToString()]);
            using var document=UglyToad.PdfPig.PdfDocument.Open(result);
            if(document.NumberOfPages!=1)throw new InvalidDataException("لا يتسع كتاب الخزينة في صفحة واحدة. راجع حجم الخط وطول المتن والجدول.");
            return result;
        }
        if(command==BookCommand.Edit){_=EditOriginal();return;}
        async Task EditOriginal(){try{await SaveEditedLetter(s,month,id,template,Render);}catch(Exception ex){Error(ex);}}
        byte[] Reviewed(){
            var result=Render(template);
            reviewedTreasury[id]=(s.SourcePath,month,selected,result);
            return result;
        }
        var pdf=new Lazy<byte[]>(Reviewed);
        void Export()=>_=SaveFile(BookTitles[id],"pdf",()=>pdf.Value,
            ()=>store.SaveLetterTemplate(s,id,template),()=>ShowPage(CurrentTransfers));
        if(command==BookCommand.Preview)_=PreviewTransferLetter(BookTitles[id],()=>pdf.Value,Export,async ()=>{
            var saved=await SaveEditedLetter(s,month,id,template,Render);
            if(saved==null)return;
            s=saved;template=Builtin(s,id);
            pdf=new Lazy<byte[]>(Reviewed);
        });
        else Export();
    }
}
