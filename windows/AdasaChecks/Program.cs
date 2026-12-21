using SkiaSharp;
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
    var anchor=new LensWord("العدد:",1,410,40,60,22);
    var field=AdasaInk.References(500,640,[anchor,anchor,anchor with{Y=600}]).Single();
    Check(typeof(AdasaHandwriting).Assembly.GetManifestResourceNames().Contains("Adasa.Digits"));
    using(var blank=new SKBitmap(500,640)){
        using var c=new SKCanvas(blank);
        c.Clear(SKColors.White);
        Check(AdasaHandwriting.Read(blank,field,1,default)==null);
        using var border=new SKPaint{Color=SKColors.Black,StrokeWidth=3,Style=SKPaintStyle.Stroke};
        c.DrawOval(new SKRect(230,43,305,75),border);
        Check(AdasaHandwriting.Read(blank,field,1,default)==null);
    }
    foreach(string number in new[]{"١٢٧","٧١٢","١١١"}){
        using var src=new SKBitmap(500,640);
        using(var c=new SKCanvas(src))
        using(var pen=new SKPaint{Color=SKColors.Blue,StrokeWidth=3,Style=SKPaintStyle.Stroke}){
            c.Clear(SKColors.White);
            int x=228;
            foreach(char digit in number){
                SKPoint[] points=digit switch {
                    '١'=>[new(4,0),new(7,15),new(9,30)],
                    '٢'=>[new(0,0),new(5,12),new(8,30),new(5,12),new(10,11),new(16,8),new(16,2)],
                    _=>[new(0,2),new(10,30),new(19,0)]};
                using var path=new SKPath();
                path.AddPoly(points,false);
                path.Offset(x,56);c.DrawPath(path,pen);
                x+=24;
            }
        }
        using var crop=AdasaInk.Enlarge(src,field,out var map);
        var candidate=AdasaDigits.Read(crop,map,1);
        var neural=AdasaHandwriting.Read(src,field,1,default);
        if(neural!=null)Check(neural.Possible && neural.Text==number && field.Contains(neural.X,neural.Y));
        if(number=="١١١")Check(candidate==null);
        else Check(candidate is {Possible:true} && candidate.Text==number && Math.Abs(candidate.Y-56)<=2);
    }
    Check(field.Contains(300,50)&&!field.Contains(460,50));
    using(var sheet=new SKBitmap(500,640)){
        using(var canvas=new SKCanvas(sheet))
        using(var pen=new SKPaint{Color=SKColors.Black,StrokeWidth=3}){
            canvas.Clear(SKColors.White);
            canvas.DrawLine(410,40,465,60,pen);
            for(int x=160;x<260;x+=12)canvas.DrawLine(x,300,x+6,320,pen);
        }
        var band=AdasaInk.Bands(sheet,[anchor],1,default).Single();
        Check(band.Contains(180,310));
        using var crop=AdasaInk.Enlarge(sheet,band,out var undo);
        var rect=undo.MapRect(SKRect.Create(crop.Width,crop.Height));
        Check(Math.Abs(rect.Left-band.Left)<.01&&Math.Abs(rect.Bottom-band.Bottom)<.01);
        Check(crop.GetPixel(0,0).Red>245&&crop.GetPixel((163-band.Left)*3,(310-band.Top)*3).Red<30);
    }
    Scan();Verify();
    using(var db=new Microsoft.Data.Sqlite.SqliteConnection(new Microsoft.Data.Sqlite.SqliteConnectionStringBuilder{DataSource=Path.Combine(home,"Index.sqlite"),Pooling=false}.ToString())){
        db.Open();
        using var cmd=db.CreateCommand();
        cmd.CommandText="UPDATE doc SET stamp='2-' || substr(stamp,3)";
        Check(cmd.ExecuteNonQuery()==1);
    }
    var legacy=index.Search(scope,"123",null,0,0,default).Single();
    Check(AdasaIndex.Unchanged(new FileInfo(image),legacy.Stamp));
    Check(AdasaIndex.Unchanged(new FileInfo(image),"1-"+legacy.Stamp[2..]));
    Check(!AdasaIndex.Unchanged(new FileInfo(image),"4-"+legacy.Stamp[2..]));
    if(OperatingSystem.IsWindows()){
        var attrs=File.GetAttributes(image);
        try{
            File.SetAttributes(image,attrs|FileAttributes.Offline);
            if(AdasaIndex.Cloud(File.GetAttributes(image))){
                var deferred=index.Scan(scope with{LocalOnly=false},OCR,_=>{},default);
                Check(deferred.Skipped==1 && reads==1 && deferred.Indexed==1);Verify();
            }
        }finally{File.SetAttributes(image,attrs);}
    }
    Check(index.Scan(scope,(_,_)=>throw new IOException(),_=>{},default).Errors==1);
    Verify();
    Scan();Scan();Check(reads==2);Verify();
    Check(index.Search(scope,"۱۲۳",null,0,0,default).Single().Stamp==AdasaIndex.Stamp(new FileInfo(image)));
    Console.WriteLine("PASS reference field, dark handwriting crop, highlight geometry and one-time reindex");

    string Hash()=>string.Join("/",Directory.GetFiles(home).Order().Select(p=>Convert.ToHexString(SHA256.HashData(File.ReadAllBytes(p)))));
    var before=Hash();
    store.Import(args[1]);Check(store.Active!=original&&Hash()==before);Verify();
    var backup=Path.Combine(local,"export.zip");store.ExportBackup(backup);
    using(var zip=ZipFile.OpenRead(backup))Check(!zip.Entries.Any(e=>e.Name is "Index.sqlite" or "Folders.json" or "one.jpg"));
    try{store.Import(args[2]);throw new Exception("damaged backup accepted");}catch(Exception e) when(e is InvalidDataException or System.Text.Json.JsonException or IOException){}
    Check(Hash()==before);Verify();
    Scan();Check(reads==2);
    Directory.Move(folder,folder+"-offline");
    try{
        var offline=index.Scan(scope,OCR,_=>{},default);
        Check(offline.Errors>0 && offline.Indexed==1);Verify();
    }finally{Directory.Move(folder+"-offline",folder);}
    File.AppendAllText(image,"modified");
    var rejected=index.Scan(scope,(_,_)=>throw new InvalidDataException(),_=>{},default);
    Check(rejected.Errors==1);Verify();
    Scan();Check(reads==3);
    File.Delete(image);Scan();Check(index.Search(scope,"",null,0,0,default).Count==0);
    Console.WriteLine("PASS restore, rejected backup, export, local index integrity, positions, Arabic search, incremental changes");
}finally{Microsoft.Data.Sqlite.SqliteConnection.ClearAllPools();temp.Delete(true);}
