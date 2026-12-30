using System.Text.Json;
using System.Text.Json.Nodes;
using Claunia.PropertyList;
using A=SalaryDesktop.Core;

namespace AnbarPayroll;
public sealed partial class Store
{
    const string LibraryKey="customTransferTemplatesV1", BuiltinKey="transferLetterCustomizations";
    static JsonObject LetterData(A.BackupSnapshot s,string key){
        if(!s.SettingsPlists.TryGetValue(key,out var bytes))return new();
        if(SalaryDesktop.Core.AccountingPlist.Parse(bytes) is not NSData data)throw new InvalidDataException("تعذرت قراءة إعدادات الكتب.");
        return data.Bytes.Length==0?new():JsonNode.Parse(data.Bytes)?.AsObject()??throw new InvalidDataException("تعذرت قراءة قوالب الكتب.");
    }
    public sealed record BeneficiaryDefaults(string Attachments,string Copies);
    static string ProfileKey(string entity,string number)=>A.PayrollAnalysis.Normalize(entity)+"|"+A.TransferPreparation.NormalizeAccount(number);
    public static BeneficiaryDefaults? LetterDefaults(A.BackupSnapshot source,string entity,string number)=>
        LetterData(source,LibraryKey)["beneficiaryDefaults"]?[ProfileKey(entity,number)]?.Deserialize<BeneficiaryDefaults>(A.LetterTemplate.Json);
    public A.TransferSnapshot ReviewedLetter(A.BackupSnapshot source,string month,A.LetterTemplate template){
        var transfer=LetterTransfers(source,month);
        var entry=A.TemplateLetterPdf.LinkedEntry(template,month,transfer);
        if(ActiveBatch(source,month)==null)RequireExclusive(source,entry,transfer);
        A.TransferPreparation.RequireOwnership(transfer.Entries.Where(x=>x.Account!=null).Select(x=>x.Account!));
        return transfer;
    }
    public A.TransferSnapshot LetterTransfers(A.BackupSnapshot source,string month){
        if(ActiveBatch(source,month) is {} batch){
            if(source.Months.Single(m=>m.Name==month).ImportedAt!=batch.ImportedAt)throw new InvalidDataException("تغير استيراد الشهر بعد اعتماد الفصل.");
            return batch.Plan(false);
        }
        var monthly=ReadSnapshot([month],null,source.SourcePath);
        return A.TransferPreparation.Prepare(monthly,month);
    }
    // ننقل الكشيدة من نص الترويسة نفسه ونترك الترويسات المكتوبة يدوياً دون تغيير.
    public static string RefundHeading(string? header)=>
        string.IsNullOrWhiteSpace(header) ? A.LetterTemplate.StandardHeading : A.LetterTemplate.CompleteHeading(header);
    public static A.LetterTemplate CustomLetterHeading(A.BackupSnapshot source,A.LetterTemplate draft){
        if(draft.Header.ReplaceLineEndings("\n").Trim()!=A.LetterTemplate.LegacyHeading)return draft;
        var group=A.GroupLetterSettingsReader.Read(source,"other_banks_group");
        var header=RefundHeading(group.Header);
        var sizes=draft.FontSizes;
        if(group.Template?.FontSizes?.TryGetValue("header",out int points)==true && sizes?.ContainsKey("header")!=true)
            sizes=new Dictionary<string,int>(sizes??new()){["header"]=points};
        return draft with{Header=header,FontSizes=sizes};
    }
    public static List<A.LetterTemplate> LetterLibrary(A.BackupSnapshot s){
        var data=LetterData(s,LibraryKey);
        if(data.Count==0)return [];
        if((int?)data["version"]!=1||data["templates"] is not JsonArray array)throw new InvalidDataException("إصدار مكتبة الكتب غير مدعوم.");
        var result=array.Deserialize<List<A.LetterTemplate>>(A.LetterTemplate.Json)??throw new InvalidDataException();
        foreach(var t in result)t.Validate(false);
        if(result.Select(t=>t.Id).Distinct().Count()!=result.Count)throw new InvalidDataException("معرّف قالب مكرر.");
        return result.ConvertAll(t=>CustomLetterHeading(s,t));
    }
    // قد تتغير النسخة أثناء تحرير كتاب آخر. لا ننقل صفوف الشهر أو مكتبة قديمة إلى النسخة الجديدة.
    A.BackupSnapshot CustomEditSource(A.BackupSnapshot opened,A.LetterTemplate draft){
        var revision=Path.GetDirectoryName(opened.SourcePath);
        if(revision==Active || revision==null || Path.GetDirectoryName(revision)!=Root)return opened;
        var original=LetterLibrary(opened).SingleOrDefault(x=>x.Id==draft.Id);
        if(original==null)return opened; // يبقى إنشاء كتاب جديد خاضعاً لفحص النسخة الأصلي.
        var latest=Snapshot();
        var current=LetterLibrary(latest).SingleOrDefault(x=>x.Id==draft.Id);
        if(current==null)throw new IOException("حُذف الكتاب بعد فتحه. لم تُحفظ التعديلات.");
        if(!JsonNode.DeepEquals(JsonSerializer.SerializeToNode(original,A.LetterTemplate.Json),
                                JsonSerializer.SerializeToNode(current,A.LetterTemplate.Json)))
            throw new IOException("عُدّل الكتاب نفسه بعد فتحه. أعد فتحه لمراجعة التعديل الأحدث.");
        if(draft.TransferLink is {} link){
            var key=ProfileKey(link.Entity,draft.Account);
            JsonNode? Defaults(A.BackupSnapshot source)=>LetterData(source,LibraryKey)["beneficiaryDefaults"]?[key];
            if(!JsonNode.DeepEquals(Defaults(opened),Defaults(latest)))
                throw new IOException("تغيّرت إعدادات المستفيد بعد فتح الكتاب. راجعها قبل الحفظ.");
        }
        return latest;
    }
    public A.BackupSnapshot SaveLetterTemplate(A.BackupSnapshot s,string? book,A.LetterTemplate t,bool remove=false, A.IndividualAccountOverride? account=null){
        if(book==null && !remove)s=CustomEditSource(s,t);
        var key=book==null?LibraryKey:BuiltinKey;
        var root=LetterData(s,key);
        if(book!=null){
            var committee=A.GroupLetterSettingsReader.BankCommittee(s)??new("","","");
            t=t with{FirstSigner=committee.First,SecondSigner=committee.Second,ThirdSigner=committee.Third};
        }
        var node=JsonSerializer.SerializeToNode(t,A.LetterTemplate.Json)!.AsObject();
        if(book==null){
            var existing=LetterLibrary(s);
            root["version"]=1;root["templates"]??=new JsonArray();
            var list=root["templates"]!.AsArray();
            var index=existing.FindIndex(x=>x.Id==t.Id);
            if(remove){if(index<0)throw new InvalidDataException("القالب غير موجود.");list.RemoveAt(index);}
            else {
                t.Validate(false);
                if(t.TransferLink is {} linked){
                    root["beneficiaryDefaults"]??=new JsonObject();
                    root["beneficiaryDefaults"]![ProfileKey(linked.Entity,t.Account)]=JsonSerializer.SerializeToNode(new BeneficiaryDefaults(t.Attachments??"",t.Footer),A.LetterTemplate.Json);
                }
                if(index<0)list.Add(node);
                else MergeTemplate(list[index]!.AsObject(),node);
            }
        }else{
            t.Validate(allowUnsignedTemplate:true);
            if(book.EndsWith("_group"))A.GroupLetterPdf.ValidateBodyTemplate(t.Body);else A.IndividualLetterBody.Validate(book,t.Body);
            root["common"]??=new JsonObject();root["individual"]??=new JsonObject();
            var books=root["individual"]!.AsObject();books[book]??=new JsonObject();var item=books[book]!.AsObject();
            item["manualCommittee"]=false;
            item["letterTemplate"]??=new JsonObject();MergeTemplate(item["letterTemplate"]!.AsObject(),node);
            item["bodyMonth"]=t.BodyMonth??"";item["outgoingMonth"]=t.OutgoingMonth??"";
            if(book is "food_company" or "food_tax"){
                if(string.IsNullOrWhiteSpace(t.FoodContractReference)||t.FoodContractReference.Length>200)throw new InvalidDataException("أدخل رقم عقد الإطعام وتاريخه.");
                root["common"]!["foodContractReference"]=t.FoodContractReference;
            }
            if(account!=null){
                item["beneficiaryAccount"]=account.Value;item["beneficiaryOriginal"]=account.Original;item["beneficiaryReference"]=account.Reference;item["beneficiarySource"]=account.Source;
            }
        }
        byte[] payload=JsonSerializer.SerializeToUtf8Bytes(root);
        var plist=Plist(new NSData(payload));
        var revision=SaveUnindexedSettings(s,new Dictionary<string,byte[]>{{key,plist}},m=>m["contentVersion"]=Math.Max((int?)m["contentVersion"]??5,book==null?9:10));
        // تعديل القالب لا يغير صفوف الشهر التي قرأها العارض مسبقاً.
        return ReadSnapshot([],null,RevisionPath(revision)) with{Employees=s.Employees,Deductions=s.Deductions};
    }
    static void MergeTemplate(JsonObject target,JsonObject source){
        foreach(var prop in typeof(A.LetterTemplate).GetProperties()){
            string key=JsonNamingPolicy.CamelCase.ConvertName(prop.Name);
            if(source.TryGetPropertyValue(key,out var value))target[key]=value?.DeepClone();else target.Remove(key);
        }
    }
}
