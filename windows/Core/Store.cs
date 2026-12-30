using Microsoft.Data.Sqlite;
using System.Globalization;
using System.IO.Compression;
using System.Text.Json;

namespace AnbarPayroll;

public sealed partial class Store(string root,bool localSections=false)
{
    public string Root {get;}=Path.GetFullPath(root);
    private string Pointer=>Path.Combine(Root,"current");
    public string? Active
    {
        get {
            string id;
            try{ id=File.ReadAllText(Pointer); }
            catch(IOException e) when(e is FileNotFoundException or DirectoryNotFoundException){
                if(Directory.Exists(Root) && Directory.EnumerateDirectories(Root).Any(d=>Guid.TryParseExact(Path.GetFileName(d),"N",out _)))
                    throw new InvalidDataException("تعذّر تحديد النسخة النشطة. حُفظت ملفات البيانات للاستعادة.",e);
                return null;
            }
            if(!Guid.TryParseExact(id,"N",out _))throw new InvalidDataException("فهرس النسخة المحلية غير صالح.");
            return Path.Combine(Root,id);
        }
    }
    public const string BackupName="نسخة الرواتب.zip";
    static string VerifyArchive(FileStream file,string revision,CancellationToken token=default)
    {
        file.Position=0;
        var digest=Convert.ToHexString(System.Security.Cryptography.SHA256.HashDataAsync(file,token).AsTask().GetAwaiter().GetResult());
        file.Position=0;
        if(digest!=File.ReadAllText(Path.Combine(revision,"archive.sha256")))
            throw new InvalidDataException("تغيّر ملف النسخة بعد التحقق منه. أُوقفت العملية لحماية البيانات.");
        return digest;
    }
    internal static string RevisionPath(string dir){
        var local=Path.Combine(dir,LocalArchive.Catalog);
        return File.Exists(local)?local:Path.Combine(dir,BackupName);
    }
    string DataPath=>RevisionPath(Active??throw new InvalidOperationException("اختر نسخة أولاً."));
    public string Archive=>PortablePath(Active??throw new InvalidOperationException("اختر نسخة أولاً."));
    internal static void LinkOrCopy(string source,string destination,string? digest=null){
        bool linked=OperatingSystem.IsWindows()?CreateHardLinkW(destination,source,IntPtr.Zero):LinkFile(source,destination)==0;
        if(linked)return;
        File.Copy(source,destination);
        if(digest!=null && LocalArchive.Hash(destination)!=digest)
            throw new InvalidDataException("فشل التحقق من القسم المنسوخ.");
    }
    public void Import(string source,IProgress<string>? progress=null,CancellationToken token=default) => Install(source,progress,token, false,null,imported:true);
    public void RestoreAtStartup(string source)=>Install(source,null,default,false,null,imported:true,startupRecovery:true);
    // نقطة اختبار الانقطاع بعد اكتمال الملفات الدائمة وقبل تبديل المؤشر الذري.
    internal Action? BeforeActivation {get;init;}
    private string Install(string source,IProgress<string>? progress,CancellationToken token,bool checkRevision,string? expected,bool restoring=false,WorkspaceValidation? verified=null,bool imported=false,Action<string>? changeSupportingFiles=null,BackupReader.RetainedIndex? retainedIndex=null,bool startupRecovery=false,
        (string Person,SalaryDesktop.Core.SalaryTrustLedger Ledger)? trustChange=null,LocalArchive.Delta? delta=null)
    {
        Directory.CreateDirectory(Root);
        using var lease=new FileStream(Path.Combine(Root,"import.lock"),FileMode.OpenOrCreate,FileAccess.ReadWrite,FileShare.None);
        string? previous;
        bool unresolved=false;
        try{previous=Active;}
        catch(InvalidDataException) when(startupRecovery){previous=null;unresolved=true;}
        if(startupRecovery && previous!=null && !File.Exists(RevisionPath(previous)))unresolved=true;
        if(checkRevision && previous!=expected)throw new IOException("تغيرت النسخة. أعد فتح البيانات قبل الحفظ.");
        var id=Guid.NewGuid().ToString("N");
        string stage=Path.Combine(Root,id),next=Path.Combine(Root,"current."+id);
        Directory.CreateDirectory(stage);
        bool committed=false;
        try {
            var zip=Path.Combine(stage,BackupName);
            bool fromLocal=checkRevision && !restoring && expected!=null && source==RevisionPath(expected) && LocalArchive.IsLocal(source);
            string digest;
            if(fromLocal){
                using var current=LocalArchive.Open(source,verify:changeSupportingFiles==null && delta==null,token:token);
                current.CloneTo(stage);
                zip=RevisionPath(stage);
                digest=LocalArchive.Hash(zip,token);
            }else{
                using var fileHash=System.Security.Cryptography.IncrementalHash.CreateHash(System.Security.Cryptography.HashAlgorithmName.SHA256);
                progress?.Report("نسخ الأرشيف المحلي…");
                using(var input=File.OpenRead(source))
                using(var output=new FileStream(zip,FileMode.CreateNew,FileAccess.Write,FileShare.None)){
                    byte[] buffer=new byte[262144];int n;
                    while((n=input.Read(buffer))>0){token.ThrowIfCancellationRequested();output.Write(buffer,0,n);fileHash.AppendData(buffer,0,n);}
                    output.Flush(true);
                }
                digest=Convert.ToHexString(fileHash.GetHashAndReset());
            }
            if(changeSupportingFiles==null && checkRevision && !restoring && expected!=null && source==RevisionPath(expected)
                && File.Exists(Path.Combine(expected,"archive.sha256")) && digest!=File.ReadAllText(Path.Combine(expected,"archive.sha256")))
                throw new InvalidDataException("تغيّر ملف النسخة أثناء التجهيز.");
            if(delta!=null){
                if(!fromLocal)throw new InvalidDataException("تغيّر موقع أقسام النسخة المحلية.");
                delta.Apply(zip);
                digest=LocalArchive.Hash(zip,token);
            }
            if(changeSupportingFiles!=null){
                if(expected==null || digest!=File.ReadAllText(Path.Combine(expected,"archive.sha256")))
                    throw new InvalidDataException("تغيّرت بيانات النسخة أثناء الحفظ.");
                var cache=Path.Combine(expected,SupportingHashFile);
                if(File.Exists(cache))File.Copy(cache,Path.Combine(stage,SupportingHashFile));
                changeSupportingFiles(zip);
                using(var staged=LocalArchive.Open(zip))
                    BackupSettings.VerifyPartLayout(staged,ReadJson<JsonElement>(staged,"manifest.json"));
                using(var updated=trustChange==null || fromLocal ? File.OpenRead(zip)
                    : new FileStream(zip,FileMode.Open,FileAccess.ReadWrite,FileShare.Read,1024*1024,FileOptions.SequentialScan)){
                    if(trustChange!=null && !fromLocal)updated.Flush(true);
                    digest=Convert.ToHexString(System.Security.Cryptography.SHA256.HashData(updated));
                }
                // الأمانات تغيّر ملف المنتسب، بخلاف الكتب وحسابات الدليل.
                if(trustChange is {} change)StageTrustLookup(expected,stage,change.Person,change.Ledger);
                else ReuseLookup(expected,stage);
            }else if(verified!=null){
                if(digest!=File.ReadAllText(Path.Combine(verified.Revision,"archive.sha256")))
                    throw new InvalidDataException("تغيّر ملف المزامنة بعد التحقق منه.");
                File.Copy(Path.Combine(verified.Revision,"lookup.db"),Path.Combine(stage,"lookup.db"));
                var verifiedHashes=Path.Combine(verified.Revision,SupportingHashFile);
                if(File.Exists(verifiedHashes))File.Copy(verifiedHashes,Path.Combine(stage,SupportingHashFile));
            }else{
                using var db=Connect(stage,false);
                if(retainedIndex!=null){
                    using var previousIndex=Connect(expected!);
                    using var schema=previousIndex.CreateCommand();
                    schema.CommandText="PRAGMA user_version";
                    if(Convert.ToInt32(schema.ExecuteScalar())==PersonIndexWriter.Version)previousIndex.BackupDatabase(db);
                    else retainedIndex=null;
                }
                BackupReader.Index(zip,db,progress,token,localLedger:!imported && !restoring,retained:retainedIndex,unchanged:delta?.Kept);
            }
            if(!fromLocal && (localSections || previous!=null && LocalArchive.IsLocal(RevisionPath(previous)))){
                progress?.Report("فصل أقسام البيانات والتحقق من محتوياتها…");
                LocalArchive.Separate(zip,token);
                zip=RevisionPath(stage);
                digest=LocalArchive.Hash(zip,token);
            }
            LocalArchive.Durable(Path.Combine(stage,"archive.sha256"),System.Text.Encoding.ASCII.GetBytes(digest));
            if((restoring || !checkRevision) && !unresolved && previous is {} before)
                unresolved=!CheckRestoredTransfers(RevisionPath(before),zip,startupRecovery);
            token.ThrowIfCancellationRequested();
            if(!unresolved)MigrateDevicePreferences(previous);
            var receipt=Path.Combine(stage,BackupDetails.ImportReceipt);
            if(imported || restoring)
                File.WriteAllText(receipt,JsonSerializer.Serialize(DateTimeOffset.UtcNow));
            else if(previous is {} prior && File.Exists(Path.Combine(prior,BackupDetails.ImportReceipt)))
                File.Copy(Path.Combine(prior,BackupDetails.ImportReceipt),receipt);
            LocalArchive.Durable(next,System.Text.Encoding.ASCII.GetBytes(id));
            if(unresolved){
                // لا تُحذف الملفات التي تعذّر تحديدها أو قراءتها حتى بعد عمليات الحفظ التالية.
                foreach(var dir in Directory.EnumerateDirectories(Root))
                    if(dir!=stage && Guid.TryParseExact(Path.GetFileName(dir),"N",out _))
                        File.WriteAllText(Path.Combine(dir,"preserve-for-recovery"),"");
            }
            BeforeActivation?.Invoke();
            token.ThrowIfCancellationRequested();
            File.Move(next,Pointer,true);
            committed=true;
            if(imported || restoring)lastValidatedUpload=LocalArchive.IsLocal(zip)?null:digest;
        } finally {
            if(!committed)Directory.Delete(stage,true);
            if(File.Exists(next))File.Delete(next);
        }
        // Only managed snapshots are collected, and only after the new one is usable.
        foreach(var dir in Directory.EnumerateDirectories(Root))
            if(dir!=stage && Guid.TryParseExact(Path.GetFileName(dir),"N",out _) && !File.Exists(Path.Combine(dir,"preserve-for-recovery")))
                try{Directory.Delete(dir,true);}catch(IOException){}catch(UnauthorizedAccessException){}
        return stage;
    }
    [System.Runtime.InteropServices.DllImport("kernel32.dll",CharSet=System.Runtime.InteropServices.CharSet.Unicode,ExactSpelling=true)]
    static extern bool CreateHardLinkW(string link,string existing,IntPtr security);
    [System.Runtime.InteropServices.DllImport("libc",EntryPoint="link")]
    static extern int LinkFile(string existing,string link);

    void ReuseLookup(string previous,string stage)
    {
        lock(profileIndexLock){
            string source=Path.Combine(previous,"lookup.db"),destination=Path.Combine(stage,"lookup.db");
            using var read=Connect(previous);
            using var version=read.CreateCommand();version.CommandText="PRAGMA user_version";
            // الفهرس المكتمل يُقرأ فقط. تحتفظ كل مراجعة باسم مستقل للملف نفسه.
            if(Convert.ToInt32(version.ExecuteScalar())==PersonIndexWriter.Version){
                LinkOrCopy(source,destination);
                return;
            }
            using var copy=Connect(stage,false);
            read.BackupDatabase(copy);
        }
    }

    internal static SqliteConnection Connect(string dir,bool read=true)
    {
        var db=new SqliteConnection(new SqliteConnectionStringBuilder{DataSource=Path.Combine(dir,"lookup.db"),Pooling=false,
            Mode=read?SqliteOpenMode.ReadOnly:SqliteOpenMode.ReadWriteCreate}.ToString());
        db.Open();
        db.CreateCollation("ARABIC",(a,b)=>CultureInfo.GetCultureInfo("ar-IQ").CompareInfo.Compare(a,b,CompareOptions.None));
        db.CreateFunction<string,string>("person_key",Arabic.Match,isDeterministic:true);
        db.CreateFunction<string,string>("profile_key",SalaryDesktop.Core.PersonProfiles.Key,isDeterministic:true);
        db.CreateFunction<string,string>("agency_category",Arabic.Category,isDeterministic:true);
        // الرتب والأشهر والحالات تتكرر آلاف المرات في الاستعلام نفسه.
        var labels=new Dictionary<(string,string,string),string>();
        db.CreateFunction<string,string,string,string>("ledger_labels",(rank,month,status)=>{
            var key=(rank,month,status);
            if(labels.TryGetValue(key,out var label))return label;
            label=Arabic.Key(rank+" "+month+" "+status);
            if(labels.Count<2048)labels[key]=label;
            return label;
        },isDeterministic:true);
        return db;
    }
    private SqliteConnection Open()=>Connect(Active??throw new InvalidOperationException("استورد نسخة احتياطية أو ملف بيانات أولاً."));
    internal static void Exec(SqliteConnection db,string sql){using var cmd=db.CreateCommand();cmd.CommandText=sql;cmd.ExecuteNonQuery();}
    public bool HasPayroll(string month){
        using var db=Open();using var query=db.CreateCommand();query.CommandText="SELECT EXISTS(SELECT 1 FROM payidentity WHERE period=$key)";query.Parameters.AddWithValue("$key",Arabic.Period(month));return Convert.ToInt32(query.ExecuteScalar())!=0;
    }
    public List<MonthInfo> Months()
    {
        if(Active==null)return [];
        using var db=Open();using var cmd=db.CreateCommand();cmd.CommandText="SELECT name,key,expected,actual FROM months ORDER BY key DESC,name";
        using var r=cmd.ExecuteReader();var result=new List<MonthInfo>();while(r.Read())result.Add(new(r.GetString(0),r.GetInt32(1),r.GetInt32(2),r.GetInt32(3)));return result;
    }
    public IEnumerable<Deduction> Find(Filters f,int limit=-1,int offset=0)
    {
        if(Active==null)yield break;
        using var db=Open();
        foreach(var row in Find(db,f,limit,offset))yield return row;
    }
    static IEnumerable<Deduction> Find(SqliteConnection db,Filters f,int limit=-1,int offset=0)
    {
        using var cmd=db.CreateCommand();
        var filter=Predicate(cmd,f);
        cmd.CommandText="SELECT month,period,person,rank,agency,reference,amount,status FROM deductions "+filter+
            " ORDER BY person COLLATE ARABIC,period,agency,reference,id LIMIT $limit OFFSET $offset";
        cmd.Parameters.AddWithValue("$limit",limit);cmd.Parameters.AddWithValue("$offset",offset);
        using var r=cmd.ExecuteReader();
        while(r.Read())yield return new(r.GetString(0),r.GetInt32(1),r.GetString(2),r.GetString(3),r.GetString(4),r.GetString(5),
            r.IsDBNull(6)?null:decimal.Parse(r.GetString(6),CultureInfo.InvariantCulture),r.GetString(7));
    }
    public (int Count,decimal Total) Summary(Filters f,CancellationToken token=default)
    {
        var result=DeductionTotals(f,false,token);
        return (result.Count,result.Total);
    }
    public (int Count,decimal Total,int People) DeductionTotals(Filters f,bool countPeople=true,CancellationToken token=default)
    {
        if(Active==null)return (0,0,0);
        using var db=Open();using var cmd=db.CreateCommand();
        cmd.CommandText=(countPeople?"SELECT amount,person FROM deductions ":"SELECT amount FROM deductions ")+Predicate(cmd,f);
        using var rows=cmd.ExecuteReader();int count=0;decimal total=0;
        var names=new HashSet<string>(StringComparer.Ordinal);
        while(rows.Read()){
            token.ThrowIfCancellationRequested();count++;
            if(!rows.IsDBNull(0))total+=decimal.Parse(rows.GetString(0),CultureInfo.InvariantCulture);
            if(countPeople)names.Add(rows.GetString(1));
        }
        int people=names.Select(Arabic.Match).Where(k=>k.Length>0).Distinct(StringComparer.Ordinal).Count();
        return (count,total,people);
    }
    private static string Predicate(SqliteCommand cmd,Filters f)
    {
        var clauses=new List<string>();
        void Where(string expression,string name,object value){clauses.Add(expression);cmd.Parameters.AddWithValue(name,value);}
        if(f.Year!=0)Where("period / 100 = $y","$y",f.Year);
        if(f.Month!=0)Where("period % 100 = $m","$m",f.Month);
        if(f.Agency.Length>0)Where("agency=$e","$e",f.Agency);
        if(f.Category.Length>0)Where("agency_category(agency)=$g","$g",f.Category);
        if(f.Person.Length>0)Where("person_key(person)=$p","$p",Arabic.Match(f.Person));
        if(f.Reference.Length>0)Where(f.ExactReference?"casekey=$c":"instr(casekey,$c)>0","$c",Arabic.CaseKey(f.Reference));
        int i=0;
        foreach(var word in Arabic.Key(f.Search).Split(' ',StringSplitOptions.RemoveEmptyEntries)){
            var key="$q"+i++;
            if(f.SearchField==DeductionSearchField.Employee){Where($"instr(person_key(person),{key})>0",key,word);continue;}
            var expression=$"instr(search,{key})>0 OR instr(ledger_labels(rank,month,status),{key})>0 OR instr(casekey,{key})>0";
            var numeric=word.Replace(",","").Replace("٬","").Replace('٫','.');
            if(numeric.Length>0 && char.IsDigit(numeric[0])){
                var numberKey=key+"n";
                expression+=$" OR instr(amount,{numberKey})>0 OR instr(CAST(period AS TEXT),{numberKey})>0";
                cmd.Parameters.AddWithValue(numberKey,numeric);
            }
            Where("("+expression+")",key,word);
        }
        return clauses.Count==0?"":"WHERE "+string.Join(" AND ",clauses);
    }
    public List<string> Agencies()
    {
        if(Active==null)return [];
        using var db=Open();using var cmd=db.CreateCommand();cmd.CommandText="SELECT DISTINCT agency FROM deductions ORDER BY agency COLLATE ARABIC";
        using var r=cmd.ExecuteReader();var a=new List<string>();while(r.Read())a.Add(r.GetString(0));return a;
    }
    public List<Review> Reviews(MonthInfo month)
    {
        var previous=Months().FirstOrDefault(m=>m.Key>0&&m.Key<month.Key);
        if(previous is null||!month.Verified||!previous.Verified)return [];
        using var db=Open();
        Dictionary<string,string> Set(string name)
        {
            using var cmd=db.CreateCommand();
            cmd.CommandText="SELECT DISTINCT agency FROM deductions WHERE month=$m AND amount IS NOT NULL AND CAST(amount AS REAL)>0 ORDER BY agency COLLATE ARABIC";
            cmd.Parameters.AddWithValue("$m",name);
            using var rows=cmd.ExecuteReader();var result=new Dictionary<string,string>();
            while(rows.Read()){var title=rows.GetString(0);result.TryAdd(Arabic.Key(title),title);}
            return result;
        }
        var curr=Set(month.Name);var prev=Set(previous.Name);
        return curr.Keys.Except(prev.Keys).Select(e=>new Review("جهات جديدة",curr[e],month.Name))
            .Concat(prev.Keys.Except(curr.Keys).Select(e=>new Review("جهات غائبة عن الشهر",prev[e],previous.Name))).ToList();
    }
    public int[] ConflictingPayrollMonths(string person)
    {
        using var db=Open();using var cmd=db.CreateCommand();
        cmd.CommandText="SELECT period FROM payidentity WHERE personkey=$p GROUP BY period HAVING count(*)>1 ORDER BY period";
        cmd.Parameters.AddWithValue("$p",Arabic.Match(person));
        using var rows=cmd.ExecuteReader();
        var periods=new List<int>();
        while(rows.Read())periods.Add(rows.GetInt32(0));
        return periods.ToArray();
    }
    public Statement PersonStatement(string person,string agency,string reference,int start,int end,string header,decimal? amount=null)
    {
        using var db=Open();using var cmd=db.CreateCommand();
        cmd.CommandText="SELECT count(*),max(rank),period FROM payidentity WHERE personkey=$p AND period BETWEEN $a AND $b GROUP BY period ORDER BY period DESC";
        cmd.Parameters.AddWithValue("$p",Arabic.Match(person));cmd.Parameters.AddWithValue("$a",start);cmd.Parameters.AddWithValue("$b",end);
        using var rows=cmd.ExecuteReader();string? rank=null;
        while(rows.Read()){
            if(rows.GetInt32(0)>1){
                int period=rows.GetInt32(2);
                throw new InvalidDataException($"تكرّر الاسم في سجلات رواتب {period%100}/{period/100}. اختر فترة بلا تعارض.");
            }
            rank??=rows.GetString(1);
        }
        var statement=Statement.Employee(Find(new(Person:person)),Months(),person,agency,reference,start,end,header,amount);
        return string.IsNullOrEmpty(rank)?statement:statement with {Rank=rank};
    }
    public void UpgradeIndex()
    {
        if(Active is not {} revision)return;
        var path=RevisionPath(revision);
        if(LocalArchive.IsLocal(path)){
            using var verified=LocalArchive.Open(path,verify:true);
        }
        if(File.Exists(Path.Combine(revision,"archive.sha256"))){
            using(var input=File.OpenRead(path))VerifyArchive(input,revision);
            try{
                using var db=Connect(revision);
                using var cmd=db.CreateCommand();
                cmd.CommandText="PRAGMA user_version";
                if(Convert.ToInt32(cmd.ExecuteScalar())>=2 && (!localSections || LocalArchive.IsLocal(path)))return;
            }catch(SqliteException ex) when(ex.SqliteErrorCode is 11 or 26 || !File.Exists(Path.Combine(revision,"lookup.db"))){
                // يمكن إعادة إنشاء الفهرس من الأرشيف الذي تحقّقنا منه.
            }
        }
        Install(path,null,default,true,revision);
    }
    public enum PersonSource { All, Payroll, Deductions, Staff, Trust, Leave }
    public record SearchResult(string Name,bool Payroll,bool Deductions,bool Staff,bool Trust,bool Leave=false)
    {
        public string Rank {get;init;}="";
        public string Workplace {get;init;}="";
        public string Mother {get;init;}="";
        public string Status {get;init;}="";
        public string StatusDate {get;init;}="";
        public bool HighlightStatus {get;init;}
        public SalaryDesktop.Core.StaffProfileFacts.ServiceState Service=>SalaryDesktop.Core.StaffProfileFacts.Classify(Status);
        public bool AlertBadge=>HighlightStatus || Service is SalaryDesktop.Core.StaffProfileFacts.ServiceState.Deceased or SalaryDesktop.Core.StaffProfileFacts.ServiceState.Resigned;
        public long? OutstandingTrust {get;init;}
        public long TrustForReview {get;init;}
        public long TrustPaid {get;init;}
        public int TrustMonths {get;init;}
        public string TrustDetails=>OutstandingTrust.HasValue?$"عدد الأشهر · {TrustMonths}\nالمصروف · {Arabic.Money(TrustPaid)}":"";
        public string MotherLabel=>Mother.Length==0?"":"اسم الأم · "+Mother;
        public string Summary=>string.Join(" · ",new[]{Rank,Workplace, MotherLabel, TrustText}.Where(s=>s.Length>0));
        public string JobText=>string.Join("\n",new[]{Rank,Workplace}.Where(s=>s.Length>0));
        public string StatusText=>StatusDate.Length==0?Status:Status+"\n"+StatusDate;
        public string TrustText=>OutstandingTrust is not {} amount?"":string.Join(" · ",new[]{
            amount>0?"المتبقي "+Arabic.Money(amount):TrustForReview>0?"":"مصروفة بالكامل",
            TrustForReview>0?"قيد المراجعة "+Arabic.Money(TrustForReview):""}.Where(s=>s.Length>0));
        public string Sources=>string.Join(" · ",new[]{Payroll?"الرواتب":null,Deductions?"الاستقطاعات":null,Staff?"الملاك":null,Trust?"أمانات الرواتب":null,Leave?"الإجازات المتراكمة":null}.Where(s=>s!=null));
    }
    public List<SearchResult> SearchPeople(string query,CancellationToken token=default,string? month=null,PersonSource? scope=null,int limit=301)
    {
        var words=Arabic.Key(query).Split(' ',StringSplitOptions.RemoveEmptyEntries).Distinct().OrderByDescending(w=>w.Length).ToArray();
        if(words.Length==0||Active is not {} dir)return [];
        token.ThrowIfCancellationRequested();
        PreparePersonIndex(dir);
        using var db=Connect(dir);using var cmd=db.CreateCommand();
        using var cancellation=token.Register(()=>SQLitePCL.raw.sqlite3_interrupt(db.Handle));
        token.ThrowIfCancellationRequested();
        string where=string.Join(" AND ",words.Select((w,i)=>"instr(search,$w"+i+")>0"));
        for(int i=0;i<words.Length;i++)cmd.Parameters.AddWithValue("$w"+i,words[i]);
        cmd.Parameters.AddWithValue("$name",SalaryDesktop.Core.PersonProfiles.Key(query));
        // قبل حد النتائج نختبر وجود الملف في المصدر حتى عند مطابقة حقل من مصدر آخر مثل اسم الأم.
        string InSource(PersonSource source)=>source switch{
            PersonSource.All=>"1",
            PersonSource.Deductions=>"EXISTS(SELECT 1 FROM deductions d WHERE person_key(d.person)=person_key(p.name) AND profile_key(d.person)=p.identity)",
            _=>"EXISTS(SELECT 1 FROM profile_rows r WHERE r.person=p.identity AND r.kind='"+(source switch{
                PersonSource.Payroll=>"pay",PersonSource.Staff=>"staff",PersonSource.Trust=>"trust",
                PersonSource.Leave=>"leave",_=>throw new ArgumentOutOfRangeException(nameof(scope))})+"')"
        };
        cmd.Parameters.AddWithValue("$limit",Math.Clamp(limit,1,301));
        cmd.CommandText=scope==null?$"""
            WITH matches(person,kind) AS (
                SELECT DISTINCT person,kind FROM people WHERE {where}
                UNION ALL
                SELECT DISTINCT person,'استقطاع' FROM deductions WHERE {where}
            ), keyed AS (
                SELECT person,kind,profile_key(person) AS identity FROM matches LIMIT -1 OFFSET 0
            )
            SELECT min(person),max(kind='راتب'),max(kind='استقطاع'),max(kind='ملاك'),max(kind='أمانات'),max(kind='إجازات')
            FROM keyed WHERE identity<>''
            GROUP BY identity
            ORDER BY (identity=$name) DESC,(instr(identity,$name)>0) DESC,
                     min(person) COLLATE ARABIC,min(person) LIMIT $limit
            """:$"""
            WITH matches(person) AS (
                SELECT person FROM people WHERE {where}
                UNION
                SELECT person FROM deductions WHERE {where}
            ), keyed AS (
                SELECT person,profile_key(person) AS identity FROM matches LIMIT -1 OFFSET 0
            ), persons AS (
                SELECT min(person) AS name,identity FROM keyed WHERE identity<>'' GROUP BY identity
            ), limited AS (
                SELECT name,identity FROM persons p WHERE {InSource(scope.Value)}
                ORDER BY (identity=$name) DESC,(instr(identity,$name)=1) DESC,(instr(identity,$name)>0) DESC,
                         name COLLATE ARABIC,name LIMIT $limit OFFSET 0
            )
            SELECT name,{InSource(PersonSource.Payroll)},{InSource(PersonSource.Deductions)},
                   {InSource(PersonSource.Staff)},{InSource(PersonSource.Trust)},{InSource(PersonSource.Leave)}
            FROM limited p
            """;
        var hits=new List<SearchResult>();
        using(var rows=cmd.ExecuteReader())while(rows.Read())hits.Add(new(rows.GetString(0),rows.GetBoolean(1),rows.GetBoolean(2),rows.GetBoolean(3),rows.GetBoolean(4),rows.GetBoolean(5)));
        if(hits.Count>0)LoadSearchSummaries(db,hits,month,token);
        return hits;
    }
    public List<ArchivedBook> Books()
    {
        if(Active==null)return [];
        using var zip=LocalArchive.Open(DataPath);
        var index=zip.GetEntry("books/index.json");
        if(index==null)return [];
        using var stream=index.Open();using var data=JsonDocument.Parse(stream);
        return data.RootElement.EnumerateArray().Select(e=>new ArchivedBook(
            e.GetProperty("id").GetGuid(),e.GetProperty("title").GetString()!,e.GetProperty("month").GetString()!,
            e.TryGetProperty("entity",out var agency)?agency.GetString()??"":"",e.GetProperty("pages").GetInt32(),
            e.TryGetProperty("number",out var number)?number.GetString():null))
            .OrderByDescending(b=>Arabic.Period(b.Month)).ThenBy(b=>b.Title).ToList();
    }
    static ZipArchiveEntry BookEntry(LocalArchive zip,ArchivedBook book)
    {
        var entry=zip.GetEntry("books/"+book.Id.ToString().ToUpperInvariant()+".pdf")??throw new InvalidDataException("ملف الكتاب غير موجود.");
        if(entry.Length is <=0 or >60_000_000)throw new InvalidDataException("حجم ملف الكتاب غير صالح.");
        return entry;
    }
    public byte[] ReadBook(ArchivedBook book)
    {
        using var zip=LocalArchive.Open(DataPath);
        var entry=BookEntry(zip,book);
        using var input=entry.Open();
        var bytes=new byte[checked((int)entry.Length)];
        input.ReadExactly(bytes);
        return bytes;
    }
    public void SaveBook(ArchivedBook book,string output)
    {
        using var zip=LocalArchive.Open(DataPath);
        var entry=BookEntry(zip,book);
        var temp=output+"."+Guid.NewGuid().ToString("N")+".tmp";
        try{using(var file=File.Create(temp)){using var input=entry.Open();input.CopyTo(file);if(file.Length!=entry.Length)throw new InvalidDataException();file.Flush(true);}File.Move(temp,output,true);}
        finally{if(File.Exists(temp))File.Delete(temp);}
    }
    public string Metadata(string key){
        if(Active==null)return "";
        // These fields can change independently of the shared read-only lookup.
        if(key=="bank"){
            using var archive=LocalArchive.Open(DataPath);
            var settings=BackupSettings.ReadBankSettings(archive,ReadJson<JsonElement>(archive,"manifest.json"));
            return settings.TryGetValue(SalaryDesktop.Core.BankReconciliation.SettingsKey,out var data)
                ?System.Text.Encoding.UTF8.GetString(PlistData.Unwrap(data)):"";
        }
        if(key is "refunds" or "format"){
            using var archive=LocalArchive.Open(DataPath);
            var manifest=ReadJson<JsonElement>(archive,"manifest.json");
            return manifest.TryGetProperty(key=="refunds"?"refundBatchCount":"version",out var field)?field.ToString():"0";
        }
        using var db=Open();using var cmd=db.CreateCommand();cmd.CommandText="SELECT value FROM meta WHERE key=$k";cmd.Parameters.AddWithValue("$k",key);return cmd.ExecuteScalar() as string??"";}
}
