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
    public static A.LetterTemplate BeneficiaryTemplate(A.BackupSnapshot source,A.TransferEntry entry){
        if(entry.Group!=A.TransferGroup.Anbar || entry.Account is not {} account || A.TransferPreparation.Issues(entry).Count!=0)
            throw new InvalidDataException("اربط حساب فرع الأنبار وأكمل بيانات الجهة أولاً.");
        var number=string.IsNullOrWhiteSpace(account.Iban)?account.LocalAccount??"":account.Iban;
        var defaults=LetterDefaults(source,account.Entity,number);
        var style=A.LetterTemplate.From(A.GroupLetterSettingsReader.Read(source,"rafidain_group"),entry.Title,A.LetterTemplate.LinkedBody);
        var template=new A.LetterTemplate{
            Header=style.Header, Number=style.Number, Title=entry.Title, Recipient=account.Branch,
            TransferLink=new(account.Entity,account.Branch,entry.Id), Account=number, Body=A.LetterTemplate.LinkedBody,
            FirstSigner=style.FirstSigner,SecondSigner=style.SecondSigner,ThirdSigner=style.ThirdSigner,
            Footer=defaults?.Copies??style.Footer, Attachments=defaults?.Attachments,FontSizes=style.FontSizes
        };
        template.Validate(false);
        return template;
    }

    public A.BackupSnapshot SaveLetterTemplate(A.BackupSnapshot s,string? book,A.LetterTemplate t,bool remove=false, A.IndividualAccountOverride? account=null){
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
        return ReadSnapshot([],null,Path.Combine(revision,BackupName),booksOnly:bookWorkspace) with{Employees=s.Employees,Deductions=s.Deductions};
    }
    static void MergeTemplate(JsonObject target,JsonObject source){
        foreach(var prop in typeof(A.LetterTemplate).GetProperties()){
            string key=JsonNamingPolicy.CamelCase.ConvertName(prop.Name);
            if(source.TryGetPropertyValue(key,out var value))target[key]=value?.DeepClone();else target.Remove(key);
        }
    }
}
