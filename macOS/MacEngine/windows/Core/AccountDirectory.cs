using System.Text.Json;
using System.Text.Json.Nodes;
using Claunia.PropertyList;
using A=SalaryDesktop.Core;

namespace AnbarPayroll;

public static class AccountDirectory
{
    public static A.ExecutionAccount Account(string entity,string branch,string iban,string swift,string local)
    {
        string key=A.TransferPreparation.NormalizeAccount(iban);
        string code=A.TransferPreparation.NormalizeAccount(swift);
        string number=A.TransferPreparation.NormalizeAccount(local);
        var account=new A.ExecutionAccount(entity.Trim(),key,branch.Trim(),code,number.Length==0?null:number);
        if(account.Entity.Length==0 || account.Entity.IndexOfAny(['|','"','\r','\n'])>=0)
            throw new InvalidDataException("أدخل اسم الجهة المستفيدة.");
        if(key.Length==0 && number.Length==0)throw new InvalidDataException("أدخل الآيبان أو رقم الحساب المحلي.");
        if(key.Length>0 && !A.TransferPreparation.ValidIban(key))throw new InvalidDataException("راجع رقم IBAN العراقي وأرقام التحقق.");
        if(number.Length>0 && A.TransferPreparation.LocalAccount(account)==null)throw new InvalidDataException("راجع الحساب المحلي ذي ١٥ رقماً ومطابقته للآيبان.");
        if(code.Length>0 && !A.TransferPreparation.ValidSwift(code))throw new InvalidDataException("راجع رمز SWIFT.");
        if(key.Length>0 && code.Length>0 && !A.TransferPreparation.SwiftMatchesIban(key,code))throw new InvalidDataException("رمز SWIFT لا يطابق مصرف الآيبان.");
        return account;
    }

    public static (string Branch,string Swift)? RecognizeBranch(string value,IEnumerable<A.ExecutionAccount> accounts)
    {
        var iban=A.TransferPreparation.NormalizeAccount(value);
        bool IraqiFormat(string n)=>n.Length==23 && n[2..4].All(char.IsAsciiDigit) && n[4..8].All(char.IsAsciiLetter)
            && n[8..].All(char.IsAsciiDigit) && A.TransferPreparation.ValidIban(n);
        if(!IraqiFormat(iban))return null;
        var bankAndBranch=iban[4..11];
        string branch="",swift="";
        foreach(var account in accounts){
            var known=A.TransferPreparation.NormalizeAccount(account.Iban);
            if(!IraqiFormat(known) || known[4..11]!=bankAndBranch)continue;
            var label=account.Branch.Trim();
            var bic=A.TransferPreparation.NormalizeAccount(account.Swift);
            if(label.Length>0){
                if(branch.Length>0 && Arabic.Key(label)!=Arabic.Key(branch))return null;
                branch=label;
            }
            if(bic.Length>0){
                if(!A.TransferPreparation.SwiftMatchesIban(iban,bic)
                    || swift.Length>0 && swift!=bic)return null;
                swift=bic;
            }
        }
        return branch.Length==0 && swift.Length==0?null:(branch,swift);
    }

    public static byte[] Excel(IReadOnlyList<A.ExecutionAccount> accounts,string header)
    {
        var sheet=new A.ReportSheet(header,"دليل الحسابات المصرفية",
            [new("ت",6,A.ReportColumnKind.Serial),new("الجهة المستفيدة",34,A.ReportColumnKind.Text),
             new("المصرف والفرع",34,A.ReportColumnKind.Text),new("IBAN",32,A.ReportColumnKind.Text),
             new("SWIFT",18,A.ReportColumnKind.Text),new("الحساب المحلي",22,A.ReportColumnKind.Text)],
            accounts.Select(a=>new[]{"",a.Entity,a.Branch,a.Iban,a.Swift,a.LocalAccount??""}).ToList(),[],ShowTotal:false);
        return A.XlsxReport.Generate(sheet);
    }
}

public sealed partial class Store
{
    public List<string> SaveDirectoryAccount(A.BackupSnapshot? snapshot,A.ExecutionAccount? original,A.ExecutionAccount account,bool preview=false)
    {
        account=AccountDirectory.Account(account.Entity,account.Branch,account.Iban,account.Swift,account.LocalAccount??"");
        var accounts=snapshot?.Accounts.ToList()??[];
        int index=original==null?-1:accounts.IndexOf(original);
        if(original!=null && index<0)throw new InvalidDataException("تغيّر الحساب بعد فتحه. أعد فتح الدليل.");
        string key=A.PayrollAnalysis.Normalize(account.Entity);
        if(accounts.Where((a,i)=>i!=index).Any(a=>A.PayrollAnalysis.Normalize(a.Entity)==key))
            throw new InvalidDataException("يوجد حساب محفوظ باسم هذه الجهة.");
        var settings=new Dictionary<string,byte[]>();
        var effects=new List<string>();
        var refresh=new List<string>();
        if(original==null)accounts.Add(account);
        else{
            accounts[index]=account;
            var oldKey=A.PayrollAnalysis.Normalize(original.Entity);
            if(oldKey!=key){
                var links=A.TransferPreparation.SettingDictionary(snapshot!,"transferPayrollAccountLinks");
                foreach(var pair in links.Where(p=>p.Value==oldKey).ToArray())links[pair.Key]=key;
                // تطابق الاسم يعمل كرابط ضمني قبل إعادة التسمية.
                links.TryAdd("deduction|"+oldKey,key);
                settings["transferPayrollAccountLinks"]=Plist(new NSData(JsonSerializer.SerializeToUtf8Bytes(links)));
            }
            effects.Add("السابق "+original.Iban+" · "+original.LocalAccount+" · "+original.Branch);
            effects.Add("الجديد "+account.Iban+" · "+account.LocalAccount+" · "+account.Branch+" · "+account.Swift);
            var group=A.TransferPreparation.Classify(account);
            if(group is A.TransferGroup.OtherBanks or A.TransferGroup.Rafidain &&
                (!A.TransferPreparation.ValidIban(account.Iban) || !A.TransferPreparation.ValidSwift(account.Swift)))
                throw new InvalidDataException("أكمل IBAN ورمز SWIFT للجهة قبل تحديث مجموعة التحويل.");
            effects.Add(group switch{ A.TransferGroup.Anbar=>"كتب فرع الأنبار", A.TransferGroup.Rafidain=>"مجموعة الرافدين",
                A.TransferGroup.OtherBanks=>"الرشيد والمصارف الأخرى",_=>"راجع تصنيف المصرف قبل التصدير" });
            var bindings=A.TransferPreparation.SettingDictionary(snapshot!,"transferPayrollAccountLinks");
            foreach(var b in bindings.Where(x=>x.Value==oldKey))
                effects.Add("بند · "+(b.Key switch{"fundFood"=>"عقد الإطعام","fundDonations"=>"تبرعات","health"=>"الرعاية الصحية","sports"=>"النشاط الرياضي",_=>b.Key.Replace("deduction|","")}));
            var letters=A.IndividualLetterLinks.Read(snapshot!);
            var built=LetterData(snapshot!,BuiltinKey);
            bool builtChanged=false;
            string Number(string prior){
                if(original.Iban.Length>0 && A.TransferPreparation.NormalizeAccount(prior)==A.TransferPreparation.NormalizeAccount(original.Iban))
                    return account.Iban.Length>0?account.Iban:account.LocalAccount!;
                return A.TransferPreparation.LocalAccount(account)??throw new InvalidDataException("أكمل الحساب المحلي للقالب المرتبط.");
            }
            bool changed=false;
            foreach(var (id,link) in letters.ToArray()){
                if(link.AccountKey!=oldKey || link.Iban!=A.TransferPreparation.NormalizeAccount(original.Iban) ||
                   link.LocalAccount!=(original.LocalAccount==null?null:A.TransferPreparation.NormalizeAccount(original.LocalAccount)))continue;
                effects.Add("كتاب · "+link.Title);
                if(built["individual"]?[id] is JsonObject item && (string?)item["beneficiaryAccount"] is {Length:>0} pinned){
                    var oldNumber=id=="ramadi"?original.Iban:A.TransferPreparation.LocalAccount(original);
                    if(A.TransferPreparation.NormalizeAccount(pinned)!=oldNumber)
                        throw new InvalidDataException("راجع الحساب المخصص في كتاب "+link.Title+" قبل تحديث الدليل.");
                    item["beneficiaryAccount"]=Number(pinned);
                    item["beneficiaryOriginal"]=Number(pinned);
                    builtChanged=true;
                }
                var updated=link with{AccountKey=key,Iban=account.Iban,LocalAccount=account.LocalAccount};
                if(updated!=link){letters[id]=updated;changed=true;}
            }
            if(builtChanged)settings[BuiltinKey]=Plist(new NSData(JsonSerializer.SerializeToUtf8Bytes(built)));
            var library=LetterData(snapshot!,LibraryKey);
            bool edited=false;
            if(library["templates"] is JsonArray templates){
                foreach(var t in templates.OfType<JsonObject>()){
                    if(t["transferLink"] is not JsonObject linked || A.PayrollAnalysis.Normalize((string?)linked["entity"]??"")!=oldKey)continue;
                    string prior=A.TransferPreparation.NormalizeAccount((string?)t["account"]??"");
                    if(prior=="" || (prior!=A.TransferPreparation.NormalizeAccount(original.Iban) && prior!=original.LocalAccount)){
                        effects.Add("ربط مختلف يحتاج مراجعة · "+(string?)t["title"]);continue;
                    }
                    var number=Number(prior);
                    if(library["beneficiaryDefaults"] is JsonObject profiles && profiles[ProfileKey(original.Entity,prior)] is {} profile)
                        profiles[ProfileKey(account.Entity,number)]=profile.DeepClone();
                    if((string?)t["recipient"]==(string?)linked["branch"])t["recipient"]=account.Branch;
                    linked["entity"]=account.Entity;linked["branch"]=account.Branch;
                    if(group is A.TransferGroup.Rafidain or A.TransferGroup.OtherBanks)linked["individualOnly"]=true;
                    t["account"]=number;
                    t.Deserialize<A.LetterTemplate>(A.LetterTemplate.Json)!.Validate(false);
                    effects.Add("قالب · "+(string?)t["title"]);edited=true;
                }
            }
            if(edited)settings[LibraryKey]=Plist(new NSData(JsonSerializer.SerializeToUtf8Bytes(library)));
            var locked=MonthlyApproval.Read(snapshot!).Where(r=>r.CancelledAt==null).Select(r=>r.Period).ToHashSet();
            foreach(var rec in ContractRecords(snapshot!).Where(r=>!r.ContainsKey("cancelledAt"))){
                string m=rec["month"].ToString()!;
                var batch=ActiveBatch(snapshot!,m)!;
                if(!batch.Parts.Any(p=>p.Entity.Account is {} a && A.PayrollAnalysis.Normalize(a.Entity)==oldKey && A.TransferPreparation.SameAccount(a,original)))continue;
                if(locked.Contains(Arabic.Period(m)) || ((NSDictionary)rec["confirmed"]).Count>0){
                    effects.Add("محفوظ دون تغيير · "+m);continue;
                }
                if(snapshot!.Months.SingleOrDefault(x=>x.Name==m)?.ImportedAt!=batch.ImportedAt)
                    throw new InvalidDataException("راجع فصل "+m+" بعد تغيير بيانات الشهر قبل تعديل الحساب.");
                effects.Add("إعادة الفصل والتصدير · "+m);
                refresh.Add(m);
            }
            if(changed)settings["transferLetterEntityLinks"]=A.IndividualLetterLinks.Encode(letters);
        }
        if(A.TransferPreparation.AccountConflict(accounts.Select(a=>(a.Entity,(A.ExecutionAccount?)a))) is {} conflict)
            throw new InvalidDataException(conflict);
        if(!preview){
            SaveUnindexedSettings(snapshot,settings,accounts:accounts);
            foreach(var m in refresh)RefreshImportedSplit(m,requireValid:true);
        }
        return effects;
    }
}

public sealed partial class Store {
    public void ImportDirectory(A.BackupSnapshot? snapshot,List<A.ExecutionAccount> incoming){
        var accounts=snapshot?.Accounts.ToList()??[];
        accounts.AddRange(incoming);
        SaveUnindexedSettings(snapshot,new Dictionary<string,byte[]>(),accounts:accounts);
    }
}
