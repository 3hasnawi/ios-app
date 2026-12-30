using System.Text.Json;
using System.Security.Cryptography;
using Claunia.PropertyList;
using A=SalaryDesktop.Core;

namespace AnbarPayroll;

public sealed record RestoreLoss(string Section,string Detail,int Count=1);
public sealed partial class Store
{
    static string Digest<T>(T value)=>Convert.ToHexString(SHA256.HashData(JsonSerializer.SerializeToUtf8Bytes(value)));
    static string Mask(string value){
        var v=A.TransferPreparation.NormalizeAccount(value);
        return v.Length<=4?"••••":"••••"+v[^4..];
    }
    public IReadOnlyList<RestoreLoss> ReviewRestore(WorkspaceValidation incoming,string stamp){
        var revision=Active;
        void Check(){if(WorkspaceStamp!=stamp)throw new IOException("تغيّرت البيانات أثناء المراجعة. أعد المحاولة.");}
        Check();
        if(revision==null)return [];
        var before=ReadSnapshot([],null,RevisionPath(revision));
        var after=ReadSnapshot([],null,RevisionPath(incoming.Revision));
        var losses=CompareInventory(before,after);
        using var old=LocalArchive.Open(before.SourcePath);
        using var next=LocalArchive.Open(after.SourcePath);
        var periods=after.Months.Select(x=>x.Name).ToHashSet();
        foreach(var m in before.Months.Where(m=>!periods.Contains(m.Name)))
            losses.Add(new("أشهر مفقودة",$"{m.Name} · {m.EmployeeCount} راتب · {m.DeductionCount} استقطاع"));
        // Stream both archives. Maintain multiplicity, without materialising a year of payroll.
        void CompareRows(string section,string path,Func<JsonElement,byte[][],(string Key,string Label)> row){
            var bag=new Dictionary<string,int>();
            var schema=ReadJson<byte[][]>(next,"payroll-headers.json")??[];
            Records(next,path,r=>{var key=row(r,schema).Key;bag[key]=bag.GetValueOrDefault(key)+1;});
            schema=ReadJson<byte[][]>(old,"payroll-headers.json")??[];
            Records(old,path,r=>{
                if(!periods.Contains(r.GetProperty("month").GetString()!))return;
                var (key,label)=row(r,schema);
                if(bag.GetValueOrDefault(key)>0)bag[key]--;
                else losses.Add(new(section,label));
            });
        }
        CompareRows("الرواتب","employees.jsonl",(r,h)=>{
            var e=Expanded(r,h);
            return (Digest(new{e.Month,e.Name,e.Rank,e.Net,e.Workplace}),$"{e.Month} · {e.Name} · {e.Rank} · {e.Workplace} · {e.Net}");
        });
        CompareRows("الاستقطاعات","deductions.jsonl",(r,h)=>{
            var d=r.Deserialize<A.Deduction>(IosJson)!;
            return (Digest(d),$"{d.Month} · {d.Name} · {d.Title} · {d.Amount} · {d.Note}");
        });
        var books=after.Books.ToDictionary(x=>x.Id);
        foreach(var b in before.Books){
            string path="books/"+b.Id.ToString().ToUpperInvariant()+".pdf";
            if(books.GetValueOrDefault(b.Id)==b){
                using var left=old.GetEntry(path)!.Open();
                using var right=next.GetEntry(path)!.Open();
                if(SHA256.HashData(left).SequenceEqual(SHA256.HashData(right)))continue;
            }
            losses.Add(new("الكتب وملفات PDF",b.Month+" · "+b.Title));
        }
        Check();
        return losses;
    }
    public static List<RestoreLoss> CompareInventory(A.BackupSnapshot before,A.BackupSnapshot after){
        var losses=new List<RestoreLoss>();
        void Compare<T>(string section,IEnumerable<T> old,IEnumerable<T> next,Func<T,string> describe,Func<T,string>? key=null){
            key??=Digest;
            var bag=next.GroupBy(key).ToDictionary(g=>g.Key,g=>g.Count());
            foreach(var row in old){
                string id=key(row);
                if(bag.GetValueOrDefault(id)>0)bag[id]--;
                else losses.Add(new(section,describe(row)));
            }
        }
        var a=A.SalaryTrust.ReadFromBackup(before);var b=A.SalaryTrust.ReadFromBackup(after);
        static string Id(string s)=>s.ToUpperInvariant();
        static string Label(A.SalaryTrustEntry x)=>$"{x.Name} · {x.Year}/{x.Month} · {x.Amount}";
        static string Identity(A.SalaryTrustEntry x)=>Digest(x with{Id=Id(x.Id),Payments=[],LegacyPaid=false,ImportedPaymentDate=null,
            BookIds=x.BookIds?.Select(Id).Order().ToArray(),NameReviewIds=x.NameReviewIds?.Select(Id).Order().ToArray()});
        Compare("استحقاقات الأمانات",a.Entries,b.Entries,Label,Identity);
        foreach(var list in a.CashMonths??[]){
            var replacement=b.CashMonths?.SingleOrDefault(x=>x.Period==list.Period);
            if(replacement==null)losses.Add(new("قوائم التحويل",list.Period+" · غياب القائمة المحفوظة"));
            else Compare("قوائم التحويل",list.Rows,replacement.Rows,Label,Identity);
        }
        static IEnumerable<(string Key,string Label)> Payments(A.SalaryTrustLedger ledger){
            foreach(var e in ledger.Entries){
                if(e.LegacyPaid)yield return (Digest(new{id=Id(e.Id),e.Year,e.Month,e.Amount,e.ImportedPaymentDate}),Label(e)+" · صرف قديم "+e.ImportedPaymentDate);
                foreach(var p in e.Payments)
                    yield return (Digest(new{id=Id(e.Id),e.Year,e.Month,payment=p with{Id=Id(p.Id)}}),$"{e.Name} · {e.Year}/{e.Month} · {p.Amount} · كتاب {p.BookNumber} في {p.BookDate} · {p.Note}");
            }
        }
        Compare("حركات الصرف",Payments(a),Payments(b),p=>p.Label,p=>p.Key);
        Compare("إلغاءات الصرف",a.CancelledPayments??[],b.CancelledPayments??[],c=>{
            var returned=b.Entries.Any(x=>Id(x.Id)==Id(c.EntryId)&&(c.Legacy?x.LegacyPaid:x.Payments.Any(p=>Id(p.Id)==Id(c.Payment.Id))));
            return $"{c.Name} · {c.Year}/{c.Month} · {c.Payment.Amount} · {c.Payment.BookNumber} · {c.ImportedPaymentDate??c.Payment.BookDate} · إلغاء {c.CancelledOn} · {c.Reason}"+(returned?" · سيعود الصرف الملغى":"");
        },c=>Digest(c with{EntryId=Id(c.EntryId),Payment=c.Payment with{Id=Id(c.Payment.Id)}}));
        Compare("المستفيدون",before.Accounts,after.Accounts,x=>x.Entity+" · "+Mask(x.Iban));
        var payer=A.TransferPreparation.Payer(before);
        if(payer!=A.TransferPreparation.Payer(after)&&(payer.Name!=""||payer.Iban!=""))losses.Add(new("الجهة الدافعة",payer.Name+" · "+Mask(payer.Iban)));
        Compare("اعتمادات التحويلات والملفات",MonthlyApproval.Read(before),MonthlyApproval.Read(after),x=>x.Month+" · "+x.Required+" · "+x.Files.Length+" ملف",
            x=>Digest(new{x.Id,x.Month,x.ApprovedAt,x.CancelledAt,x.Required,x.Payer,x.PayerAccount,Files=x.Files.Select(Digest).Order(),Rows=x.Rows.Select(Digest).Order(),Entries=x.Entries.Select(Digest).Order()}));
        Compare("تأكيدات الأسماء",Reviews(before.SettingsPlists).SelectMany(x=>x.Value.Select(v=>x.Key+"|"+v)),Reviews(after.SettingsPlists).SelectMany(x=>x.Value.Select(v=>x.Key+"|"+v)),x=>x.Split('|')[0]);
        static IEnumerable<string> Markers(A.BackupSnapshot s){
            foreach(var r in ContractRecords(s)){
                string prefix=r["month"]+"|"+r["id"].ToString()!.ToUpperInvariant();
                yield return prefix+"|"+r.ContainsKey("cancelledAt")+"|"+Digest(((NSData)r["compressed"]).Bytes);
                foreach(string field in new[]{"prepared","confirmed"}){
                    var map=(NSDictionary)r[field];
                    foreach(var k in map.Keys)yield return prefix+"|"+field+"|"+k+"|"+map[k];
                }
            }
        }
        Compare("فصل العقود وتجهيزه وتأكيده",Markers(before),Markers(after),x=>x.Split('|')[0]);
        var bank=A.BankReconciliation.ReadFromBackup(before);var next=A.BankReconciliation.ReadFromBackup(after);
        Compare("فترات البنك والاعتماد",bank,next,p=>p.Month+" · "+p.Start,p=>Digest(p with{Movements=[]}));
        Compare("حركات البنك",bank.SelectMany(p=>p.Movements.Select(m=>new{p.Id,m})),next.SelectMany(p=>p.Movements.Select(m=>new{p.Id,m})),x=>$"{x.m.Date} · {x.m.Amount}");
        var tax=A.BankReconciliation.SettingsKey;
        Compare("أمانات الضريبة",A.MobileTaxLedger.Read(before.SettingsPlists.GetValueOrDefault(tax)),A.MobileTaxLedger.Read(after.SettingsPlists.GetValueOrDefault(tax)),x=>x.Key.ToString());
        Compare("القوالب",LetterLibrary(before),LetterLibrary(after),x=>x.Title);
        Compare("روابط الكتب",A.IndividualLetterLinks.Read(before),A.IndividualLetterLinks.Read(after),x=>x.Value.Title);
        Compare("ربط الحسابات",A.TransferPreparation.SettingDictionary(before,"transferPayrollAccountLinks"),A.TransferPreparation.SettingDictionary(after,"transferPayrollAccountLinks"),x=>x.Key);
        foreach(var (key,item) in LetterData(before,BuiltinKey)){
            var nextItem=LetterData(after,BuiltinKey)[key];
            if(item is System.Text.Json.Nodes.JsonObject map){
                foreach(var (field,value) in map)
                    if(!System.Text.Json.Nodes.JsonNode.DeepEquals(value,nextItem?[field]))
                        losses.Add(new("تخصيص الكتب والتواقيع",key+" · "+field));
            }else if(!System.Text.Json.Nodes.JsonNode.DeepEquals(item,nextItem))losses.Add(new("تخصيص الكتب والتواقيع",key));
        }
        foreach(var (month,_) in LetterData(before,A.BankStatementCalculator.ManualSettingsKey)){
            var (prior,items)=A.BankStatementCalculator.ReadManual(before,month);
            var (updated,additions)=A.BankStatementCalculator.ReadManual(after,month);
            if(prior.AccumulatedLeave!=0&&prior.AccumulatedLeave!=updated.AccumulatedLeave)
                losses.Add(new("المبالغ اليدوية",month+" · الإجازات "+prior.AccumulatedLeave));
            if(prior.EmployeeRewards!=0&&prior.EmployeeRewards!=updated.EmployeeRewards)
                losses.Add(new("المبالغ اليدوية",month+" · المكافآت "+prior.EmployeeRewards));
            Compare("المبالغ اليدوية",items,additions,x=>month+" · "+x.Label+" · "+x.Amount);
        }
        return losses;
    }
    public void SaveRestoreCopy(string path,string stamp){
        if(stamp!=WorkspaceStamp)throw new IOException("تغيرت البيانات.");
        var temp=path+"."+Guid.NewGuid().ToString("N")+".tmp";
        try{
            using(var input=OpenWiFiExport(out var actual)){
                if(actual!=stamp)throw new IOException("تغيّرت البيانات أثناء تجهيز النسخة.");
                using var output=new FileStream(temp,FileMode.CreateNew,FileAccess.Write,FileShare.None);
                input.CopyTo(output);output.Flush(true);
            }
            using(var verified=StageWorkspace(temp,null,default)){
                if(ReviewRestore(verified,stamp).Count!=0)throw new InvalidDataException("فشلت مطابقة نسخة الرجوع.");
            }
            File.Move(temp,path,false);
        }finally{if(File.Exists(temp))File.Delete(temp);}
    }
}
