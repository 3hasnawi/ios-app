using System.IO;
using A=SalaryDesktop.Core;
namespace AnbarPayroll.Desktop;
public partial class MainWindow
{
    static string?[] TreasurySources(A.LetterTemplate template,string id,IEnumerable<string> names)
    {
        var available=names.ToHashSet(StringComparer.Ordinal);
        string? Resolve(int index,params string[] labels){
            if(template.TreasuryItems is {} saved && index<saved.Length)
                return available.Contains(saved[index])?saved[index]:null;
            var keys=labels.Select(A.PayrollAnalysis.Normalize).ToHashSet();
            var matches=available.Where(n=>keys.Contains(A.PayrollAnalysis.Normalize(n))).Take(2).ToArray();
            return matches.Length==1?matches[0]:null;
        }
        return id=="treasury_guarantee"?[Resolve(0,"تضمين","التضمين")]:
            [Resolve(0,"رسم طابع","رسم الطابع","رسم الطابع الضريبي"),Resolve(1,"بناء المدارس","بناء مدارس")];
    }

    readonly System.Collections.Concurrent.ConcurrentDictionary<string,(string Source,string Month,string[] Items,byte[] Pdf)> reviewedTreasury=new();
    void TreasuryBook(A.BackupSnapshot s,string month,string id,BookCommand command){
        bool schools=id=="treasury_schools";var names=A.TemplateLetterPdf.Items(s,month);
        if(names.Length==0)throw new InvalidDataException("لا توجد بنود رواتب ذات مبالغ لهذا الشهر.");
        var template=Builtin(s,id);
        var sources=TreasurySources(template,id,names);
        bool readyForPreview=command==BookCommand.Preview && sources[0]!=null &&
            (!schools || sources[1]!=null && sources[0]!=sources[1]);
        if(!readyForPreview){
            var first=Choices(names);first.SelectedItem=sources[0];
            var inputs=Column(Labeled(schools?"بند رسم الطابع الضريبي":"بند التضمين",first,360));
            var second=schools?Choices(names):null;
            if(second!=null){
                second.SelectedItem=sources[1];
                inputs.Children.Add(Labeled("بند بناء المدارس",second,360));
            }
            if(!InputForm(BookTitles[id],"متابعة",inputs))return;
            sources[0]=first.SelectedItem as string;
            if(second!=null)sources[1]=second.SelectedItem as string;
        }
        if(sources[0] is not string firstName || schools && sources[1]==null)throw new InvalidDataException("اختر بنود مبلغ كتاب الخزينة.");
        string secondName=schools?sources[1]!:"";
        if(schools&&firstName==secondName)throw new InvalidDataException("اختر بندين مختلفين.");
        var report=A.StandardReports.ItemList(s,month,firstName);
        string Money(long value)=>A.AdaptiveLetterPdf.Eastern(A.AdaptiveLetterPdf.Grouped(value));
        long Total(A.ReportSheet sheet)=>A.TemplateLetterPdf.Whole(sheet.Amounts!.Sum(v=>(decimal)A.TemplateLetterPdf.Whole(v)));
        var summaries=A.TemplateLetterPdf.Summary(s,month);
        void Verify(string item,A.ReportSheet sheet){
            if(!summaries.TryGetValue(item,out var summary)||summary.Count!=sheet.Rows.Count||summary.Total!=sheet.Total)
                throw new InvalidDataException("تفاصيل الرواتب لا تطابق ملخص بند "+item);
        }
        Verify(firstName,report);
        long total=Total(report);
        A.LetterTable table;
        if(schools){
            var secondReport=A.StandardReports.ItemList(s,month,secondName);Verify(secondName,secondReport);long other=Total(secondReport);var stamp=total;total=A.TemplateLetterPdf.Whole((decimal)total+other);
            table=new([], [new[]{"رسم طابع ضريبي",Money(stamp)},new[]{"بناء المدارس",Money(other)},new[]{"المجموع",Money(total)}],"Times New Roman",22,[2,1],BoldLastRow:true,WidthFraction:.5,AlignRight:true);
        }else{
            if(report.Rows.Any(r=>string.IsNullOrWhiteSpace(r[1])||string.IsNullOrWhiteSpace(r[2])))
                throw new InvalidDataException("أكمل الاسم والرتبة في ملف الرواتب.");
            var rows=report.Rows.Select((r,i)=>(r,amount:report.Amounts![i]))
                .OrderBy(p=>A.PayrollAnalysis.Normalize(p.r[2]))
                .Select((p,i)=>new[]{A.AdaptiveLetterPdf.Eastern((i+1).ToString()),p.r[1],p.r[2],Money(A.TemplateLetterPdf.Whole(p.amount)),"خزينة الأنبار"}).ToList();
            rows.Add(["","","المجموع",Money(total),""]);
            table=new(["ت","الرتبة","الاسم الكامل","المبلغ","جهة التنفيذ"],rows,"Times New Roman",20,[30,85,215,110,130],BoldLastRow:true);
        }
        template=template with{TreasuryItems=schools?[firstName,secondName]:[firstName]};
        var payer=A.TransferPreparation.Payer(s).Iban;
        if(string.IsNullOrEmpty(template.Account)&&s.SettingsPlists.ContainsKey("transferReferenceArchiveData"))
            template=template with{Account=A.LetterReferencePack.IndividualAccount(A.LetterReferencePack.Read(s),"tax_social",payer)??""};
        byte[] Render(A.LetterTemplate t){
            t.Validate();A.IndividualLetterBody.Validate(id,t.Body);
            var beneficiary=A.TransferPreparation.NormalizeAccount(t.Account);
            if(!A.TransferPreparation.ValidIban(payer)||!A.TransferPreparation.ValidIban(beneficiary)||beneficiary==payer)throw new InvalidDataException("راجع آيبان الجهة الدافعة والخزينة.");
            int key=A.LetterDates.BodyKey(month,t.BodyMonth);
            var values=new Dictionary<string,string>{{"المبلغ",Money(total)},{"المبلغ كتابة",A.ArabicAmountWords.Dinars(total)},{"الشهر",A.AdaptiveLetterPdf.MonthName(key%100)},{"السنة",A.AdaptiveLetterPdf.Eastern((key/100).ToString())},{"حسابنا",payer},{"حساب المستفيد",beneficiary}};
            // Preserve the shared template field in saved books, including templates restored from Apple devices.
            if(!schools)values["سبب التضمين"]="مبالغ التضمين المستقطعة من منتسبي قيادتنا المدرجة أسماؤهم أدناه";
            var result=A.TemplateLetterPdf.Document(t,A.LetterTemplate.Fill(A.LetterTemplate.FormatNumbers(t.Body),values),DocumentFonts(),table,[payer,beneficiary,total.ToString()]);
            using var document=UglyToad.PdfPig.PdfDocument.Open(result);
            if(document.NumberOfPages!=1)throw new InvalidDataException("لا يتسع كتاب الخزينة في صفحة واحدة. راجع حجم الخط وطول المتن والجدول.");
            return result;
        }
        if(command==BookCommand.Edit){_=EditOriginal();return;}
        async Task EditOriginal(){try{await SaveEditedLetter(s,month,id,template,Render);}catch(Exception ex){Error(ex);}}
        byte[] Reviewed(){
            var result=Render(template);
            reviewedTreasury[id]=(s.SourcePath,month,schools?[firstName,secondName]:[firstName],result);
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
