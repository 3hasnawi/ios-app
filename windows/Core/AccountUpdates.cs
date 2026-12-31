using System.Text.Json;
using System.Text.Json.Nodes;
using Claunia.PropertyList;
using ClosedXML.Excel;
using A=SalaryDesktop.Core;
namespace AnbarPayroll;
public sealed partial class Store
{
    public sealed record AccountEdit(A.ExecutionAccount? Before,A.ExecutionAccount After);
    static string NameKey(string name)=>A.PayrollAnalysis.Normalize(name);
    static string Number(string? value)=>A.TransferPreparation.NormalizeAccount(value??"");
    public static List<AccountEdit> AccountWorkbook(A.BackupSnapshot? source,string path){
        using var file=new XLWorkbook(path);
        var accounts=(source?.Accounts??[]).ToDictionary(x=>NameKey(x.Entity));
        if(file.Worksheets.Count!=1)throw new InvalidDataException("اختر ملف الدليل بورقة حسابات واحدة لتجنّب إهمال حسابات أخرى.");
        var sheet=file.Worksheet(1);
        Dictionary<string,int>? header=null;
        List<AccountEdit> changes=[];var seen=new HashSet<string>();
        foreach(var row in sheet.RowsUsed()){
            if(header==null){
                var cells=row.CellsUsed().Select(c=>(Key:NameKey(c.GetString()),Column:c.Address.ColumnNumber)).ToArray();
                if(!cells.Any(x=>x.Key==NameKey("IBAN")))continue;
                header=cells.ToDictionary(x=>x.Key,x=>x.Column);continue;
            }
            string Read(params string[] names){
                foreach(var name in names)if(header.TryGetValue(NameKey(name),out int index))return row.Cell(index).GetFormattedString().Trim();
                return "";
            }
            var entity=Read("الجهة المستفيدة","الجهة","اسم المستفيد","المستفيد");
            var iban=Read("IBAN");
            if(entity=="" && iban=="")continue;
            if(!seen.Add(NameKey(entity)))throw new InvalidDataException("تكرر مستفيد في الملف.");
            var prior=accounts.GetValueOrDefault(NameKey(entity));
            string Keep(string field,string? old)=>field==""?old??"":field;
            iban=Keep(iban,prior?.Iban);
            var local=Keep(Read("الحساب المحلي","رقم الحساب"),prior?.LocalAccount);
            if(prior?.LocalAccount!=null && local==prior.LocalAccount && Read("الحساب المحلي","رقم الحساب")=="" &&
                A.TransferPreparation.ValidIban(iban) && Number(iban)!=Number(prior.Iban))local=Number(iban)[^15..];
            var next=AccountDirectory.Account(entity,Keep(Read("المصرف والفرع","الفرع"),prior?.Branch),iban,
                Keep(Read("SWIFT","سويفت"),prior?.Swift),local);
            if(next!=prior)changes.Add(new(prior,next));
        }
        if(header==null||changes.Count==0)throw new InvalidDataException("لم نجد حسابات جديدة أو معدّلة. استخدم عناوين ملف الدليل.");
        return changes;
    }
    static bool MatchesAccount(A.ExecutionAccount old,string? entity,string? number)=>
        NameKey(old.Entity)==NameKey(entity??"") && Number(number)!="" &&
        (Number(number)==Number(old.Iban)||Number(number)==A.TransferPreparation.LocalAccount(old));
    public static string AccountReview(A.BackupSnapshot? s,IEnumerable<AccountEdit> edits){
        var result=new List<string>();
        var templates=s==null?[]:LetterLibrary(s);
        var links=s==null?new():A.IndividualLetterLinks.Read(s);
        var accounts=s==null?new():A.TransferPreparation.SettingDictionary(s,"transferPayrollAccountLinks");
        foreach(var (old,next) in edits){
            string Describe(A.ExecutionAccount x)=>string.Join(" · ",x.Entity,x.Iban,x.LocalAccount,x.Branch,x.Swift,A.TransferPreparation.Classify(x) switch{
                A.TransferGroup.Anbar=>"فردي",A.TransferGroup.Rafidain=>"الرافدين",A.TransferGroup.OtherBanks=>"الرشيد والمصارف الأخرى",_=>"غير مصنف"});
            if(old!=null){
                result.Add("السابق　"+Describe(old));
                result.AddRange(accounts.Where(p=>p.Value==NameKey(old.Entity)).Select(x=>"البند　"+x.Key));
                result.AddRange(links.Where(p=>MatchesAccount(old,p.Value.AccountKey,p.Value.Iban??p.Value.LocalAccount)).Select(x=>"كتاب　"+x.Key+" · "+x.Value.Title));
                foreach(var t in templates.Where(t=>t.TransferLink!=null && NameKey(t.TransferLink.Entity)==NameKey(old.Entity))){
                    result.Add(MatchesAccount(old,t.TransferLink!.Entity,t.Account)
                        ? "قالب　"+t.Title+" · "+t.TransferLink.EntryId
                        : "للمراجعة فقط · "+t.Title+" · حساب مختلف لن يتغيّر · "+t.Account);
                }
            }
            result.Add("الجديد　"+Describe(next));
        }
        result.Add("أعد تصدير الملفات غير المعتمدة بعد الحفظ.");
        return string.Join("\n",result);
    }
    public void SaveAccountEdits(A.BackupSnapshot? s,IReadOnlyList<AccountEdit> edits,IReadOnlyDictionary<string,string>? bindings=null){
        if(edits.Count==0&&bindings==null)return;
        if((s==null?null:Path.GetDirectoryName(s.SourcePath))!=Active)throw new IOException("تغيّرت النسخة بعد المراجعة.");
        var accounts=s?.Accounts.ToList()??[];
        var settings=new Dictionary<string,byte[]>();
        var letters=s==null?new():A.IndividualLetterLinks.Read(s);
        var links=s==null?new():A.TransferPreparation.SettingDictionary(s,"transferPayrollAccountLinks");
        var library=s==null?new():LetterData(s,LibraryKey);
        var builtin=s==null?new():LetterData(s,BuiltinKey);
        bool changedLinks=false,changedLibrary=false,changedBuiltin=false,changedLetters=false;
        foreach(var (old,raw) in edits){
            var next=AccountDirectory.Account(raw.Entity,raw.Branch,raw.Iban,raw.Swift,raw.LocalAccount??"");
            if(old!=null && A.TransferPreparation.Classify(old)!=A.TransferGroup.Unresolved && A.TransferPreparation.Classify(next)==A.TransferGroup.Unresolved)
                throw new InvalidDataException("تعذر تصنيف الفرع الجديد للمستفيد "+next.Entity);
            if(old==null){accounts.Add(next);continue;}
            int index=accounts.IndexOf(old);
            if(index<0)throw new InvalidDataException("راجع الحساب السابق.");
            accounts[index]=next;
            var prior=NameKey(old.Entity);var key=NameKey(next.Entity);
            if(prior!=key){
                foreach(var pair in links.Where(p=>p.Value==prior).ToArray())links[pair.Key]=key;
                links.TryAdd("deduction|"+prior,key);changedLinks=true;
            }
            foreach(var (id,link) in letters.ToArray()){
                if(link.AccountKey!=prior || !MatchesAccount(old,link.AccountKey,string.IsNullOrEmpty(link.Iban)?link.LocalAccount:link.Iban) ||
                    !string.IsNullOrEmpty(link.LocalAccount)&&Number(link.LocalAccount)!=A.TransferPreparation.LocalAccount(old))continue;
                var book=builtin["individual"]?[id] as JsonObject;
                string? Effective(string field)=>(string?)(book?[field]??builtin["common"]?[field]);
                var custom=Effective("beneficiaryAccount");
                var previousNumber=id=="ramadi"?old.Iban:A.TransferPreparation.LocalAccount(old);
                if(!string.IsNullOrWhiteSpace(custom) && (Number(custom)=="" || Number(custom)!=Number(previousNumber))){
                    var title=id switch{"housing"=>"صندوق الإسكان","water"=>"الموارد المائية","ramadi"=>"الرمادي",
                        "rafidain_anbar"=>"الرافدين فرع الأنبار",_=>id};
                    throw new InvalidDataException($"حساب المستفيد المخصص في كتاب «{title}» للبند «{link.Title}» يختلف عن حساب الجهة السابق. راجع الكتاب قبل الحفظ.");
                }
                if(!string.IsNullOrWhiteSpace(custom)){
                    string? account=id=="ramadi"?next.Iban:A.TransferPreparation.LocalAccount(next);
                    if(string.IsNullOrWhiteSpace(account))throw new InvalidDataException("رقم الحساب الجديد غير متوافق مع الكتاب.");
                    // لا نغيّر الحقول المشتركة لكتب أخرى عند تخصيص الحساب الموروث.
                    if(book==null){
                        builtin["individual"]??=new JsonObject();
                        builtin["individual"]![id]=book=new JsonObject();
                    }
                    book["beneficiaryAccount"]=account;
                    book["beneficiaryOriginal"]=account;
                    changedBuiltin=true;
                }
                letters[id]=link with{AccountKey=key,Iban=next.Iban,LocalAccount=next.LocalAccount};changedLetters=true;
            }
            if(library["templates"] is JsonArray templates)foreach(var template in templates){
                if(template?["transferLink"] is not JsonObject link||!MatchesAccount(old,(string?)link["entity"],(string?)template["account"]))continue;
                var priorNumber=Number((string?)template["account"]);
                var newNumber=priorNumber.Length==15?A.TransferPreparation.LocalAccount(next):next.Iban;
                if(string.IsNullOrWhiteSpace(newNumber))throw new InvalidDataException("الآيبان الجديد غير متوافق مع القالب.");
                template["account"]=newNumber;
                if((string?)template["recipient"]==old.Branch)template["recipient"]=next.Branch;
                link["entity"]=next.Entity;link["branch"]=next.Branch;
                if(A.TransferPreparation.Classify(next) is A.TransferGroup.Rafidain or A.TransferGroup.OtherBanks)
                    link["individualOnly"]=true;
                if(library["beneficiaryDefaults"] is JsonObject defaults && defaults[ProfileKey(old.Entity,priorNumber)] is {} saved)
                    defaults[ProfileKey(next.Entity,newNumber)]??=saved.DeepClone();
                changedLibrary=true;
            }
        }
        if(accounts.DistinctBy(a=>NameKey(a.Entity)).Count()!=accounts.Count)throw new InvalidDataException("اسم الجهة مكرر.");
        A.TransferPreparation.RequireOwnership(accounts);
        if(bindings!=null){
            if(s==null)throw new InvalidDataException("أكمل بيانات الدافع.");
            var payer=A.TransferPreparation.Payer(s);
            if(string.IsNullOrWhiteSpace(payer.Name)||!A.TransferPreparation.ValidIban(payer.Iban))throw new InvalidDataException("أكمل حساب الجهة الدافعة في كشف البنك.");
            foreach(var (k,v) in bindings){
                var a=accounts.SingleOrDefault(x=>NameKey(x.Entity)==v);
                if(a==null||A.TransferPreparation.Classify(a)==A.TransferGroup.Unresolved)throw new InvalidDataException("راجع الحساب والفرع.");
                links[k]=v;changedLinks=true;
            }
        }
        if(changedLetters)settings["transferLetterEntityLinks"]=A.IndividualLetterLinks.Encode(letters);
        if(changedLinks)settings["transferPayrollAccountLinks"]=Plist(new NSData(JsonSerializer.SerializeToUtf8Bytes(links)));
        if(changedLibrary)settings[LibraryKey]=Plist(new NSData(JsonSerializer.SerializeToUtf8Bytes(library)));
        if(changedBuiltin)settings[BuiltinKey]=Plist(new NSData(JsonSerializer.SerializeToUtf8Bytes(builtin)));
        if(s!=null){
            var affected=ContractRecords(s).Where(r=>!r.ContainsKey("cancelledAt")&&((NSDictionary)r["confirmed"]).Count==0)
                .Select(r=>r["month"].ToString()!).Where(m=>!MonthlyApproval.Read(s).Any(r=>r.Month==m&&r.CancelledAt==null))
                .Where(m=>ActiveBatch(s,m)!.Parts.Any(p=>edits.Any(x=>x.Before!=null&&x.Before==p.Entity.Account)||
                    bindings?.ContainsKey(p.Entity.PayrollRecipient??"deduction|"+NameKey(p.Entity.Group.Title))==true)).ToArray();
            if(affected.Length>0){
                ApplyImportBatch(Path.GetDirectoryName(s.SourcePath),[staging=>{
                    staging.SaveUnindexedSettings(staging.Snapshot(),settings,accounts:accounts);
                    foreach(string m in affected)staging.RefreshSplit(m,true);
                }]);return;
            }
        }
        SaveUnindexedSettings(s,settings,accounts:accounts);
    }
}
