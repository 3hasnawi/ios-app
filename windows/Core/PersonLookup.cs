using System.IO.Compression;
using System.Text.Json;
using Microsoft.Data.Sqlite;
using A=SalaryDesktop.Core;

namespace AnbarPayroll;

// فهرس محلي لحقول الملف الشخصي فقط. لا تُنسخ أعمدة Excel الخام إلى الفهرس.
internal sealed class PersonIndexWriter:IDisposable
{
    internal const int Version=5;
    internal const string SearchIndexSql="CREATE INDEX IF NOT EXISTS search_pay_name ON people(profile_key(person)) WHERE kind='راتب'; PRAGMA user_version=5";
    readonly SqliteCommand insert;
    readonly CashIndexWriter? cash;
    internal PersonIndexWriter(SqliteConnection db,SqliteTransaction transaction,bool existing=false){
        using var schema=db.CreateCommand();schema.Transaction=transaction;
        schema.CommandText="CREATE TABLE profile_rows (person TEXT NOT NULL,kind TEXT NOT NULL,payload BLOB NOT NULL)";
        if(!existing){schema.ExecuteNonQuery();cash=new(db,transaction);}
        insert=db.CreateCommand();insert.Transaction=transaction;
        insert.CommandText="INSERT INTO profile_rows VALUES($person,$kind,$payload)";
        foreach(string key in new[]{"$person","$kind","$payload"})insert.Parameters.Add(new SqliteParameter(key,DBNull.Value));
    }
    public void Payroll(JsonElement row){
        string Text(string k)=>row.GetProperty(k).GetString()!;
        byte[]? Bytes(string k)=>row.TryGetProperty(k,out var v)&&v.ValueKind!=JsonValueKind.Null?v.GetBytesFromBase64():null;
        var pay=new A.Employee(Text("month"),Text("name"),Text("rank"),Text("workplace"),
            row.TryGetProperty("net",out var net)&&net.ValueKind!=JsonValueKind.Null?net.GetDecimal():null,Bytes("items"),Bytes("details"),null);
        cash?.Add(row);
        Add(pay.Name,"pay",pay);
    }
    public void Leave(A.LeavePayment row)=>Add(row.Name,"leave",row);
    public void Staff(JsonElement row)=>Add(row.GetProperty("name").GetString()!,"staff",row);
    public void Trust(A.SalaryTrustLedger ledger){
        using var meta=insert.Connection!.CreateCommand();meta.Transaction=insert.Transaction;
        meta.CommandText="INSERT INTO meta VALUES('profileTrustVersion',$version),('profileTrustOpening',$opening)";
        meta.Parameters.AddWithValue("$version",ledger.Version.ToString());meta.Parameters.AddWithValue("$opening",ledger.OpeningImported?"1":"0");meta.ExecuteNonQuery();
        foreach(var entry in ledger.Entries)Add(entry.Name,"trust",entry);
    }
    internal void ReplaceTrustPerson(string person,A.SalaryTrustLedger ledger){
        var entries=ledger.Entries.Where(e=>A.PersonProfiles.Key(e.Name)==person).ToArray();
        using var remove=insert.Connection!.CreateCommand();remove.Transaction=insert.Transaction;
        remove.CommandText="DELETE FROM profile_rows WHERE person=$person AND kind='trust'";
        remove.Parameters.AddWithValue("$person",person);
        if(entries.Length==0 || remove.ExecuteNonQuery()!=entries.Length)
            throw new InvalidDataException("فهرس أمانات المنتسب غير مطابق للدفتر.");
        foreach(var entry in entries)Add(entry.Name,"trust",entry);
    }
    void Add<T>(string name,string kind,T value){
        using var bytes=new MemoryStream();
        using(var compressed=new BrotliStream(bytes,CompressionLevel.Fastest,true))JsonSerializer.Serialize(compressed,value);
        insert.Parameters[0].Value=A.PersonProfiles.Key(name);insert.Parameters[1].Value=kind;insert.Parameters[2].Value=bytes.ToArray();insert.ExecuteNonQuery();
    }
    public void Finish(){
        using var cmd=insert.Connection!.CreateCommand();cmd.Transaction=insert.Transaction;
        cmd.CommandText="CREATE INDEX IF NOT EXISTS profile_name ON profile_rows(person); "+SearchIndexSql;cmd.ExecuteNonQuery();
    }
    public void Dispose(){cash?.Dispose();insert.Dispose();}
}

public sealed record EmployeeFile(string Name,A.ProfileMonth[] Months,List<Deduction> Deductions,List<A.StaffMember> Staff,A.SalaryTrustLedger Trust,string Header,IReadOnlyList<A.LeavePayment> Leave);

public sealed partial class Store
{
    readonly object profileIndexLock=new();
    void StageTrustLookup(string previous,string stage,string person,A.SalaryTrustLedger ledger){
        // Never write through ReuseLookup's hard link into the active revision.
        using var db=Connect(stage,false);
        lock(profileIndexLock){
            using var read=Connect(previous);
            using var version=read.CreateCommand();version.CommandText="PRAGMA user_version";
            if(Convert.ToInt32(version.ExecuteScalar())!=PersonIndexWriter.Version){
                BackupReader.Index(RevisionPath(stage),db,null,default,localLedger:true);
                return;
            }
            read.BackupDatabase(db);
        }
        using var tx=db.BeginTransaction();
        using var writer=new PersonIndexWriter(db,tx,existing:true);
        writer.ReplaceTrustPerson(person,ledger);
        tx.Commit();
    }
    public void PreparePersonIndex(string dir){
        lock(profileIndexLock)EnsurePersonIndex(dir);
    }
    static void EnsurePersonIndex(string dir){
        static int Version(SqliteConnection db,SqliteTransaction? tx=null){
            using var cmd=db.CreateCommand();cmd.Transaction=tx;cmd.CommandText="PRAGMA user_version";
            return Convert.ToInt32(cmd.ExecuteScalar());
        }
        using(var read=Connect(dir)){if(Version(read)>=PersonIndexWriter.Version)return;}
        using var db=Connect(dir,false);using var tx=db.BeginTransaction();
        int version=Version(db,tx);
        if(version>=PersonIndexWriter.Version)return;
        if(version is 3 or 4){
            using var archive=LocalArchive.Open(RevisionPath(dir));
            using var cash=new CashIndexWriter(db,tx);
            Records(archive,"employees.jsonl",cash.Add);
            using var index=db.CreateCommand();index.Transaction=tx;index.CommandText=PersonIndexWriter.SearchIndexSql;
            index.ExecuteNonQuery();tx.Commit();return;
        }
        // ترقية الفهرس السابق في معاملة واحدة وبقاء النسخة وتخصيصاتها في موضعها.
        using var zip=LocalArchive.Open(RevisionPath(dir));using var writer=new PersonIndexWriter(db,tx);
        Records(zip,"employees.jsonl",writer.Payroll);Records(zip,"staff.jsonl",writer.Staff);
        var settings=ReadLedgerSettings(zip,ReadJson<JsonElement>(zip,"manifest.json").GetProperty("version").GetInt32());
        if(settings?.TryGetValue(A.SalaryTrust.SettingsKey,out var raw)==true && PlistData.Unwrap(raw) is {Length:>0} data)
            writer.Trust(A.SalaryTrust.Decode(data));
        writer.Finish();tx.Commit();
    }

    public EmployeeFile EmployeeDetails(string name){
        string dir=Active??throw new InvalidOperationException("اختر نسخة أولاً.");
        PreparePersonIndex(dir);
        using var db=Connect(dir);using var query=db.CreateCommand();
        query.CommandText="SELECT kind,payload FROM profile_rows WHERE person=$name";
        string key=A.PersonProfiles.Key(name);query.Parameters.AddWithValue("$name",key);
        var leave=new List<A.LeavePayment>();var payroll=new List<A.Employee>();var staff=new List<A.StaffMember>();var trusts=new List<A.SalaryTrustEntry>();
        using(var rows=query.ExecuteReader())while(rows.Read()){
            using var buffer=rows.GetStream(1);using var payload=new BrotliStream(buffer,CompressionMode.Decompress);
            T Read<T>()=>JsonSerializer.Deserialize<T>(payload,IosJson)??throw new InvalidDataException("تعذّر فتح بيانات المنتسب.");
            switch(rows.GetString(0)){
                case "pay":payroll.Add(Read<A.Employee>());break;
                case "leave":leave.Add(Read<A.LeavePayment>());break;
                case "staff":staff.Add(Read<A.StaffMember>());break;
                case "trust":trusts.Add(Read<A.SalaryTrustEntry>());break;
            }
        }
        var records=Find(db,new(Person:name)).Where(d=>A.PersonProfiles.Key(d.Name)==key).OrderByDescending(d=>d.Period).ToList();
        var cuts=records.Select(d=>new A.Deduction(d.Month,d.Name,d.Agency,d.Amount,d.Status.Length==0?d.Reference:"⟦حالة الاستقطاع:"+d.Status+"⟧"+d.Reference,d.Rank));
        var months=A.PersonProfiles.GroupMonths(payroll,cuts).Where(m=>m.Employees.Count>0).ToArray();
        string Meta(string field){using var cmd=db.CreateCommand();cmd.CommandText="SELECT value FROM meta WHERE key=$key";
            cmd.Parameters.AddWithValue("$key",field);return cmd.ExecuteScalar() as string??"";}
        string header=Meta("header").Trim();
        var trust=new A.SalaryTrustLedger(Meta("profileTrustVersion")=="2"?2:1,trusts.OrderByDescending(t=>t.Year*100+t.Month).ToArray(),Meta("profileTrustOpening")=="1");
        return new(months.FirstOrDefault()?.Employees.First().Name??staff.FirstOrDefault()?.Name??name,months,records,staff,trust,
            header.Length>0?header:A.ReportSheet.DefaultHeader,leave);
    }
}
