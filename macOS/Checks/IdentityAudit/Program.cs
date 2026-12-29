using AnbarPayroll;
using Microsoft.Data.Sqlite;
using System.IO.Compression;
using System.Text.Json;
using A=SalaryDesktop.Core;

const string previous="كانون الأول 2026", current="كانون الثاني 2027";
A.Employee Pay(string month,string name,string id,int net,string job="7") =>
    new(month,name,"موظف","اختبار",net,null,JsonSerializer.SerializeToUtf8Bytes(
        new Dictionary<string,string>{{"الرقم الموحد",id},{"الرقم الوظيفي",job}}),null);

A.Employee[] pay=[
    Pay(previous,"اسم متكرر","101",100), Pay(previous,"اسم متكرر","202",200),
    Pay(current,"اسم متكرر","٢٠٢",205), Pay(current,"اسم متكرر","101",105),
    Pay(previous,"اسم منفرد","١١",300), Pay(current,"اسم منفرد","۱۲",305),
    Pay(previous,"تعارض","33",400), Pay(previous,"تعارض","33",500),
    Pay(current,"تعارض","33",405),
    Pay(previous,"غير صالح","0",600), Pay(previous,"غير صالح","12A",700),
    Pay(current,"غير صالح","0",605), Pay(current,"غير صالح","12A",705),
    Pay(current,"اسم آخر","٠١٢",800), Pay(current,"مشترك","١٢",900)
];
A.StaffMember[] staff=[new("اسم منفرد","","","333","موظف","مستمر بالخدمة","",null),
    new("اسم مستقل","","","12","ضابط","مستمر بالخدمة","",null)];
var snapshot=new A.BackupSnapshot("","",12,[new(previous,7,0),new(current,8,0)],pay,[],staff.Length,[],[],new Dictionary<string,byte[]>());
foreach(var review in new[]{A.SalaryReview.Prepare(snapshot,current,staff),A.SalaryReview.Overview(snapshot,current,staff)}){
    var pairs=review.Rows.Where(r=>r.Kind=="تغيّر الصافي").OrderBy(r=>r.Before).Select(r=>(r.Before,r.After));
    if(!pairs.SequenceEqual(new (decimal?,decimal?)[]{(100,105),(200,205),(300,305)}))
        throw new Exception("Wrong salary pairs "+string.Join(",",pairs));
    var ids=review.Rows.Where(r=>r.Kind=="رقم مكرر").Select(r=>r.Name).ToList();
    if(ids.Count!=2 || !ids.Contains("اسم منفرد") || !ids.Contains("مشترك") ||
       review.Rows.Any(r=>r.Kind=="رتبة مختلفة عن الملاك")) throw new Exception("Bad identity "+string.Join(",",ids));
}
Console.WriteLine("PASS overview and detail, exact name, reversed rows, ambiguous numbers, invalid IDs, job and staff isolation");
var root=Directory.CreateTempSubdirectory("IdentityQA-").FullName;
try {
 var store=new Store(root);
 store.ImportForReports(args[0]);
 var test="منتسب اختبار";
 foreach(var old in new[]{false,true}){
 using(var db=new SqliteConnection($"Data Source={store.Active}/lookup.db;Pooling=false")){
 db.Open();
 db.CreateFunction<string,string>("person_key",Arabic.Match,isDeterministic:true);
 void Exec(string sql){using var cmd=db.CreateCommand();cmd.CommandText=sql;cmd.ExecuteNonQuery();}
 Exec("DELETE FROM deductions;DELETE FROM months;DELETE FROM payidentity;");
 if(old) Exec("ALTER TABLE payidentity DROP COLUMN unified");
 var entries=new List<string>();
 foreach(var (month,num,dup) in new[]{("كانون الثاني 2026","123",false),("شباط 2026","123",false),("آذار 2026","456",false),("نيسان 2026","456",false),("نيسان 2026","456",true)}){
 int k=Arabic.Period(month);
 if(!dup){
 Exec($"INSERT INTO months VALUES('{month}',{k},1,1)");
 Exec($"INSERT INTO deductions VALUES(NULL,'{month}',{k},'{test}','','اختبار','','','50','','')");
 }
 var last=old?"":$",'{num}'";
 Exec($"INSERT INTO payidentity VALUES({k},'{Arabic.Match(test)}','موظف'{last})");
 entries.Add(JsonSerializer.Serialize(new{month,name=test,details=JsonSerializer.SerializeToUtf8Bytes(new Dictionary<string,string>{{"الرقم الموحد",num}})}));
 }
 if(old){
 File.Delete(store.Archive);
 using var z=ZipFile.Open(store.Archive,ZipArchiveMode.Create);
 using var w=new StreamWriter(z.CreateEntry("employees.jsonl").Open());w.WriteLine(string.Join("\n",entries));
 }
 }
 Statement Range(int a,int b)=>store.PersonStatement(test,"اختبار","",202600+a,202600+b,"");
 if(Range(1,2).Sheets.Single().Total!=100 || Range(3,3).Sheets.Single().Total!=50)throw new Exception("total");
 if(Range(1,3).Sheets.Single().Total!=150)throw new Exception("Changed number");
 foreach(var (a,b) in new[]{(1,4),(4,4)}){
 try{Range(a,b);throw new Exception("unsafe");}catch(InvalidDataException ex){Console.WriteLine(ex.Message);}
 }
 Console.WriteLine($"PASS old={old} totals 100 and 50");
 }
}finally{Directory.Delete(root,true);}
