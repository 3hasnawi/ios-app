using System.Text.Json;
using System.Text.Json.Nodes;
using AnbarPayroll;
using A=SalaryDesktop.Core;

static partial class MacLetters {
    static readonly Dictionary<string,string> BookTitles=new(){
        ["rafidain_group"]="مجموعة الرافدين",["other_banks_group"]="مجموعة الرشيد والمصارف الأخرى",["food_company"]="شركة عراق الجوال",
        ["food_tax"]="ضريبة عقد الإطعام",["tax_social"]="الضريبة والحماية الاجتماعية",["cash_salary"]="أمانات رواتب",["contracts"]="ضمان العقود",
        ["ramadi"]="تنفيذ الرمادي",["housing"]="صندوق الإسكان",["water"]="الموارد المائية",["rafidain_anbar"]="الرافدين فرع الأنبار",
        ["treasury_guarantee"]="كتاب التضمين",["treasury_schools"]="رسم الطابع وبناء المدارس"};
    static A.LetterFonts DocumentFonts(){
        const string dir="/System/Library/Fonts/Supplemental/";
        var timesBold=File.ReadAllBytes(dir+"Times New Roman Bold.ttf");
        var arial=WindowsReports.Fonts();
        return new(File.ReadAllBytes(dir+"Times New Roman.ttf"),timesBold,arial.Regular,arial.Bold,timesBold,WindowsReports.Logo());
    }
    static string DefaultBody(string id)=>id.EndsWith("_group")?A.GroupLetterPdf.DefaultBodyTemplate:A.IndividualLetterBody.Default(id);
    static A.LetterTemplate Builtin(A.BackupSnapshot s,string id){
        var saved=A.GroupLetterSettingsReader.Read(s,id);
        if(id.StartsWith("treasury_")&&saved.Template==null){
            saved=A.GroupLetterSettingsReader.Read(s,"food_tax") with{First=saved.First,Second=saved.Second,Third=saved.Third,Template=null,BodyTemplate=null,BodyMonth=null,OutgoingMonth=null,SignatureOffset=0,Footer="نسخة منه إلى:\nمديرية خزينة الأنبار للاطلاع وإعلامنا الاستلام ... مع التقدير.\nشعبة المصروفات / شعبة الموازنة / شعبة الرواتب / إجراء اللازم والمتابعة.\nالأرشيف إجراء اللازم."};
        }
        return A.LetterTemplate.From(saved,BookTitles[id],DefaultBody(id));
    }
    static A.IndividualAccountOverride? BookAccount(A.BackupSnapshot s,string id,string month){
        bool entity=id is "ramadi" or "water" or "housing";
        if(!entity&&id is not ("food_company" or "food_tax" or "tax_social" or "contracts" or "cash_salary"))return null;
        var payer=A.TransferPreparation.Payer(s).Iban;if(!A.TransferPreparation.ValidIban(payer)||!s.SettingsPlists.ContainsKey("transferReferenceArchiveData"))return null;
        var refs=A.LetterReferencePack.Read(s);if(refs.Count==0)return null;
        var reference=A.LetterReferencePack.IndividualAccount(refs,id,payer);if(reference==null)return null;
        if(!entity)return new(reference,id,reference,reference);
        var entry=A.IndividualLetterLinks.Resolve(s,id,A.TransferPreparation.Prepare(s,month).Entries.Where(e=>e.Group==A.TransferGroup.Anbar).ToArray(),()=>reference);
        if(entry?.Account==null)return null;
        var original=id=="ramadi"?entry.Account.Iban:A.TransferPreparation.LocalAccount(entry.Account);
        return string.IsNullOrEmpty(original)?null:new(original,entry.Title,original,reference);
    }
    public static object Run(Store store,JsonNode request,string dir,string month){
        string action=request["action"]!.GetValue<string>();
        string kind=request["kind"]?.GetValue<string>()??"custom";
        bool custom=kind=="custom";
        if(!custom&&!BookTitles.ContainsKey(kind))throw new InvalidDataException("نوع القالب غير معروف.");
        // Manual letters and layout previews need no monthly ledger access.
        if(action=="preview"){
            var draft=request["template"]!.Deserialize<A.LetterTemplate>(A.LetterTemplate.Json)!;
            draft.Validate(false);
            var fonts=DocumentFonts();
            byte[] pdf;
            if(!custom)pdf=A.TemplateLetterPdf.LayoutPreview(draft,month,fonts,includeAccount:true);
            else if(draft.TransferLink==null && draft.Source is ("none" or "manual"))
                pdf=A.TemplateLetterPdf.LayoutPreview(draft,month,fonts,includeAccount:true,original:true);
            else {
                var context=store.Snapshot();
                var transfers=draft.TransferLink==null?null:store.LetterTransfers(context,month);
                if(transfers!=null && Store.ActiveBatch(context,month)==null){
                    var entry=A.TemplateLetterPdf.LinkedEntry(draft,month,transfers);
                    var books=SourceBooks(context,transfers,BranchBooks(context,transfers,null,false),entry);
                    if(books.Any(b=>b.Template?.Id!=draft.Id) || Store.LetterLibrary(context).Any(t=>t.Id==draft.Id && t.TransferLink?.Inactive==true))
                        throw new InvalidDataException("راجع اختيار كتاب البند في التحويلات قبل التصدير.");
                }
                pdf=A.TemplateLetterPdf.Custom(draft,draft.TransferLink==null?Store.CustomBookData(context,month,draft.Source):context,month,fonts,transfers);
            }
            File.WriteAllBytes(Path.Combine(dir,"letter.pdf"),pdf);
            return new {success=true};
        }
        bool resolveEntity=(action is "open" or "save") && (kind is "ramadi" or "water" or "housing");
        // Only list/manual edits can omit approvals. Linked previews and
        // beneficiary resolution continue to use the full accounting context.
        var s=resolveEntity ? store.Snapshot(month) :
            (custom || action=="list") ? store.BookSnapshot() : store.Snapshot();
        if(action=="draftProfile" && custom){
            var draft=request["template"]!.Deserialize<A.LetterTemplate>(A.LetterTemplate.Json)!;
            var link=draft.TransferLink ?? throw new InvalidDataException("لا توجد جهة مرتبطة بالمسودة.");
            return new {profile=Store.LetterDefaults(s,link.Entity,draft.Account)};
        }
        if(action=="list"){
            var builtin=BookTitles.Select(pair=>new {kind=pair.Key,label=pair.Value,template=Builtin(s,pair.Key)});
            var accounts=s.Accounts.SelectMany(a=>new[]{a.Iban,a.LocalAccount}.Where(n=>!string.IsNullOrWhiteSpace(n)).Distinct()
                .Select(n=>new {label=a.Entity+" · "+a.Branch+" · "+n,number=n}));
            return new {custom=Store.LetterLibrary(s),builtin,accounts,blank=Store.CustomLetterHeading(s,new A.LetterTemplate{Title="مسودة جديدة"})};
        }
        if(action=="open"){
            var original=Builtin(s,kind);
            var binding=BookAccount(s,kind,month);
            if(binding!=null)original=original with{Account=A.IndividualAccountCustomization.Read(s,kind)?.Value??binding.Original};
            bool treasury=kind.StartsWith("treasury_");
            if(treasury&&string.IsNullOrEmpty(original.Account)&&s.SettingsPlists.ContainsKey("transferReferenceArchiveData")&&A.TransferPreparation.ValidIban(A.TransferPreparation.Payer(s).Iban)){
                var refs=A.LetterReferencePack.Read(s);
                original=original with{Account=A.LetterReferencePack.IndividualAccount(refs,"tax_social",A.TransferPreparation.Payer(s).Iban)??""};
            }
            return new {template=original,accountEnabled=binding!=null||treasury};
        }
        var t=request["template"]!.Deserialize<A.LetterTemplate>(A.LetterTemplate.Json)!;
        if(action is not ("save" or "delete")||(!custom&&action=="delete"))throw new InvalidDataException();
        A.IndividualAccountOverride? update=null;
        if(!custom){
            if(kind.StartsWith("treasury_")&&t.Account.Length>0&&(!A.TransferPreparation.ValidIban(t.Account)||t.Account==A.TransferPreparation.Payer(s).Iban))
                throw new InvalidDataException("راجع آيبان حساب الخزينة.");
            if(BookAccount(s,kind,month) is {} binding){
                var value=A.TransferPreparation.NormalizeAccount(t.Account);
                if(value.Length==0||value==binding.Original)update=new("","","","");
                else{
                    bool local=kind is "housing" or "water";
                    if(local?value.Length!=15||!value.All(char.IsAsciiDigit):!A.TransferPreparation.ValidIban(value)||value.Substring(4,4)!=binding.Original.Substring(4,4)||value==A.TransferPreparation.Payer(s).Iban)
                        throw new InvalidDataException("راجع حساب المستفيد ومصرفه.");
                    update=binding with{Value=value};
                }
            }
        }
        var saved=store.SaveLetterTemplate(s,custom?null:kind,t,action=="delete",update);
        if(custom && Store.LetterLibrary(saved).Any(b=>b.Id==t.Id)!=(action=="save"))throw new InvalidDataException("تعذّر التحقق من حفظ القالب.");
        store.ExportBookCopy(Path.Combine(dir,"backup.zip"));
        return new {success=true};
    }
}
