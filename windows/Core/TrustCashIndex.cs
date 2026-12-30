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
    public sealed record CashCheck(A.SalaryTrustLedger Report,HashSet<string> Excluded,List<string> Warnings);
    public CashCheck CheckTrust(A.SalaryTrustLedger ledger,IReadOnlyList<A.PayrollMonth> months){
        var rows=A.SalaryTrust.Periods(ledger).SelectMany(p=>A.SalaryTrust.StatementRows(ledger,p)).ToArray();
        var amounts=rows.ToDictionary(e=>(e.Year,e.Month,e.Id),e=>e.Amount);
        var warnings=new List<string>();
        foreach(var e in ledger.Entries.Where(e=>e.CashDetached==true || A.SalaryTrust.PendingName(e))){
            string label=A.SalaryTrust.MonthLabel(e.Year,e.Month)+" · "+e.Name+" · ";
            if(A.SalaryTrust.PendingName(e))warnings.Add(label+"يلزم حسم تطابق الاسم قبل الصرف.");
            else{
                long paid=A.SalaryTrust.Paid(e);
                bool found=amounts.TryGetValue((e.Year,e.Month,e.Id),out long value);
                warnings.Add(label+(found?"تغيّر الاستحقاق":"خارج قائمة الشهر")+" · المصروف "+Arabic.Money(paid)+
                    " · الاستحقاق الحالي "+Arabic.Money(value)+" · الفرق "+Arabic.Money(value-paid));
            }
        }
        return new(ledger with{Entries=rows},[],warnings);
    }
}
