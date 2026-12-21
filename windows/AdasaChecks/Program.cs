using AnbarPayroll;
using AnbarPayroll.Desktop;
using System.Security.Cryptography;
using System.IO.Compression;
if(OperatingSystem.IsMacOS())
    System.Runtime.InteropServices.NativeLibrary.SetDllImportResolver(typeof(SQLitePCL.SQLite3Provider_winsqlite3).Assembly,
        (name,_,_)=>name=="winsqlite3"?System.Runtime.InteropServices.NativeLibrary.Load("/usr/lib/libsqlite3.dylib"):IntPtr.Zero);
var temp=Directory.CreateTempSubdirectory();
try{
    var local=temp.FullName;
    if(args.Length>3){
        using var pdf=AdasaPdf.Open(args[3]);
        var words=AdasaPdf.Extract(pdf,0,1200,875,default);
        if(!words.Any(w=>w.W>0 && w.H>0 && AdasaIndex.Fold(w.Text).Contains("123")))throw new InvalidDataException("PDF text extraction");
    }
    var home=AdasaIndex.Home(local);
    var store=new Store(Path.Combine(local,"AnbarPayroll"));
    store.Import(args[0]);
    string? original=store.Active;
    var folder=Directory.CreateDirectory(Path.Combine(local,"OneDrive")).FullName;
    string image=Path.Combine(folder,"one.jpg");
    File.WriteAllText(image,"fixture");
    var index=new AdasaIndex(home);
    index.Save(new([new(folder)]));
    var scope=index.Load();
    int reads=0;
    IEnumerable<LensPage> OCR(string path,CancellationToken token){
        reads++;
        yield return new(0,[new("المَدائـن",1,5,10,60,21),new("١٢٣",1,80,10,30,21),new("الهندية",2,80,51,110,20,true)]);
    }
    void Check(bool value){if(!value)throw new InvalidDataException();}
    void Scan()=>index.Scan(scope,OCR,_=>{},default);
    void Verify(){
        var fresh=new AdasaIndex(home);
        var results=fresh.Search(fresh.Load(),"المدائن 123",null,0,0,default);
        Check(results.Count==1&&fresh.Marks(results.Single(),"123",default).Single().Words.Single().X==80);
        Check(fresh.Search(scope,"الهنديه",null,1,0,default).Single().Possible);
        Check(!fresh.Search(scope,"المدائن الهندية",null,0,0,default).Any());
    }
    Scan();Verify();
    string Hash()=>string.Join("/",Directory.GetFiles(home).Order().Select(p=>Convert.ToHexString(SHA256.HashData(File.ReadAllBytes(p)))));
    var before=Hash();
    store.Import(args[1]);Check(store.Active!=original&&Hash()==before);Verify();
    var backup=Path.Combine(local,"export.zip");store.ExportBackup(backup);
    using(var zip=ZipFile.OpenRead(backup))Check(!zip.Entries.Any(e=>e.Name is "Index.sqlite" or "Folders.json" or "one.jpg"));
    try{store.Import(args[2]);throw new Exception("damaged backup accepted");}catch(Exception e) when(e is InvalidDataException or System.Text.Json.JsonException or IOException){}
    Check(Hash()==before);Verify();
    Scan();Check(reads==1);
    Directory.Move(folder,folder+"-offline");
    try{
        var offline=index.Scan(scope,OCR,_=>{},default);
        Check(offline.Errors>0 && offline.Indexed==1);Verify();
    }finally{Directory.Move(folder+"-offline",folder);}
    File.AppendAllText(image,"modified");
    var rejected=index.Scan(scope,(_,_)=>throw new InvalidDataException(),_=>{},default);
    Check(rejected.Errors==1);Verify();
    Scan();Check(reads==2);
    File.Delete(image);Scan();Check(index.Search(scope,"",null,0,0,default).Count==0);
    Console.WriteLine("PASS restore, rejected backup, export, local index integrity, positions, Arabic search, incremental changes");
}finally{Microsoft.Data.Sqlite.SqliteConnection.ClearAllPools();temp.Delete(true);}
