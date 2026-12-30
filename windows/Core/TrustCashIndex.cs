using A=SalaryDesktop.Core;
using Microsoft.Data.Sqlite;
using System.Text.Json;

namespace AnbarPayroll;

// Derived locally from verified payroll. No changes to the portable archive format.
internal sealed class CashIndexWriter : IDisposable
{
    readonly SqliteCommand insert;
    public CashIndexWriter(SqliteConnection db,SqliteTransaction tx){
        using var schema=db.CreateCommand();schema.Transaction=tx;
        schema.CommandText="DROP TABLE IF EXISTS trustcash; CREATE TABLE trustcash(period INTEGER,name TEXT,rank TEXT,place TEXT,amount INTEGER); CREATE INDEX cash_period ON trustcash(period); CREATE INDEX IF NOT EXISTS pay_period ON payidentity(period,personkey)";
        schema.ExecuteNonQuery();
        insert=db.CreateCommand();insert.Transaction=tx;
        insert.CommandText="INSERT INTO trustcash VALUES($p,$n,$r,$w,$v)";
        foreach(var key in new[]{"$p","$n","$r","$w","$v"})insert.Parameters.Add(new SqliteParameter(key,DBNull.Value));
    }
    public void Add(JsonElement row){
        string Text(string key)=>row.GetProperty(key).GetString()!;
        int period=Arabic.Period(Text("month"));
        if(period<A.SalaryTrust.FirstCashMonth)return;
        decimal? net=row.TryGetProperty("net",out var value) && value.ValueKind==JsonValueKind.Number &&
            value.TryGetDecimal(out var amount)?amount:null;
        try{
            var fields=row.TryGetProperty("details",out var data) && data.ValueKind!=JsonValueKind.Null
                ? JsonSerializer.Deserialize<Dictionary<string,string>>(data.GetBytesFromBase64()) : null;
            if(!A.SalaryTrust.CashMethod(fields?.GetValueOrDefault("طريقة الدفع")??"",net))return;
        }catch(InvalidDataException){
            // Allow restoring ambiguous historical payroll but block its official reports.
            net=-1;
        }
        insert.Parameters[0].Value=period;
        insert.Parameters[1].Value=Text("name");
        insert.Parameters[2].Value=Text("rank");
        insert.Parameters[3].Value=Text("workplace");
        insert.Parameters[4].Value=(long)net!.Value;
        insert.ExecuteNonQuery();
    }
    public void Dispose()=>insert.Dispose();
}

public sealed partial class Store
{
    // Only the disposable, verified payroll index. Never write a report projection to the ledger.
    public sealed record CashCheck(A.SalaryTrustLedger Report, HashSet<string> Excluded, List<string> Warnings, HashSet<int> Invalid);
    public CashCheck CheckTrust(A.SalaryTrustLedger ledger, IReadOnlyList<A.PayrollMonth> months)
    {
        var report=ledger.Entries.ToList();
        var hidden=new HashSet<string>();
        var warnings=new List<string>();
        var invalid=new HashSet<int>();
        var groups=months.GroupBy(m=>Arabic.Period(m.Name)).Where(g=>g.Key>=A.SalaryTrust.FirstCashMonth && g.Any(m=>m.EmployeeCount>0)).ToArray();
        if(groups.Length==0)return new(ledger,hidden,warnings,invalid);
        using var db=Open();
        foreach(var group in groups){
            var period=group.Key;
            var label=A.SalaryTrust.MonthLabel(period/100,period%100);
            using var cmd=db.CreateCommand();
            cmd.Parameters.AddWithValue("$p",period);
            cmd.CommandText="SELECT count(*) FROM payidentity WHERE period=$p";
            var valid=group.Count()==1 && Convert.ToInt32(cmd.ExecuteScalar())==group.First().EmployeeCount;
            cmd.CommandText="SELECT name,rank,place,amount FROM trustcash WHERE period=$p";
            var cash=new Dictionary<string,A.SalaryTrustEntry>();
            using(var r=cmd.ExecuteReader()){
                while(r.Read()){
                    var e=new A.SalaryTrustEntry(Guid.NewGuid().ToString(),r.GetString(0),r.GetString(1),r.GetString(2),
                        period/100,period%100,r.GetInt64(3),"","","",false,false,[]);
                    if(e.Amount<=0 || string.IsNullOrWhiteSpace(e.Name) || !cash.TryAdd(A.SalaryTrust.Key(e),e))valid=false;
                }
            }
            cmd.CommandText="SELECT personkey FROM payidentity WHERE period=$p GROUP BY personkey HAVING count(*)>1";
            var keys=cash.Values.Select(e=>Arabic.Match(e.Name)).ToHashSet();
            using(var duplicates=cmd.ExecuteReader())
                while(duplicates.Read())if(keys.Contains(duplicates.GetString(0)))valid=false;
            if(valid){
                try{A.SalaryTrust.Validate(new(1,cash.Values.ToArray(),false));}
                catch(InvalidDataException){valid=false;}
            }
            if(!valid){
                invalid.Add(period);
                warnings.Add(label+" · راجع اكتمال الرواتب وطريقة الدفع وتكرار أسماء الكاش قبل التصدير.");
                continue;
            }
            var saved=ledger.Entries.Where(e=>e.Year*100+e.Month==period).ToDictionary(A.SalaryTrust.Key);
            foreach(var (key,e) in saved){
                if(cash.TryGetValue(key,out var row) && e.Amount==row.Amount)continue;
                if(!cash.ContainsKey(key) && A.SalaryTrust.CanReconcileCash(e)) hidden.Add(e.Id);
                warnings.Add(label+" · "+e.Name+" · "+(cash.ContainsKey(key)?"اختلاف المبلغ":"غير وارد في الكاش")+
                    (A.SalaryTrust.Paid(e)>0?" · الصرف محفوظ":hidden.Contains(e.Id)?" · مستبعد من الرصيد":" · راجع القيد المحفوظ"));
            }
            int missing=cash.Keys.Count(k=>!saved.ContainsKey(k));
            if(missing>0)warnings.Add(label+" · قيود كاش غير مسجلة بالدفتر: "+missing+"، راجع استيراد الشهر.");
            report.RemoveAll(e=>e.Year*100+e.Month==period);
            report.AddRange(cash.Values);
        }
        return new(ledger with {Entries=report},hidden,warnings,invalid);
    }
}
