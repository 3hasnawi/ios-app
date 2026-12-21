using System.IO;
using System.IO.Compression;
using System.Text;
using System.Text.Json;
using Microsoft.Data.Sqlite;

namespace AnbarPayroll.Desktop;

internal record LensFolder(string Path,bool Enabled=true);
internal record LensScope(LensFolder[] Folders,bool Recursive=true,bool LocalOnly=true)
{
    public bool Contains(string file)=>Folders.Any(f=>f.Enabled && AdasaIndex.Under(file,f.Path) &&
        (Recursive || string.Equals(Path.GetDirectoryName(file),Path.TrimEndingDirectorySeparator(f.Path),StringComparison.OrdinalIgnoreCase)));
}
internal record LensWord(string Text,int Line,int X,int Y,int W,int H,bool Possible=false);
internal record LensPage(int Number,LensWord[] Words);
internal record LensHit(string Path,string Stamp,string Snippet,bool Possible)
{
    public string Description=>(Possible?"قراءة محتملة · ":"")+Snippet;
    public string Name=>System.IO.Path.GetFileName(Path);
    public string Folder=>System.IO.Path.GetFileName(System.IO.Path.GetDirectoryName(Path))??"";
}
internal record LensMark(int Page,LensWord[] Words);
internal record LensProgress(int Done,int Total,int Skipped,int Errors,int Indexed,int Changed);
internal sealed class AdasaIndex
{
    // تخزين مستقل تماماً عن مجلدات النسخ والإصدارات المحاسبية.
    internal static string Home(string local)=>Path.Combine(local,"Mahasibi-Adasa","v1");
    readonly string config,connection;
    public AdasaIndex(string root)
    {
        Directory.CreateDirectory(root);
        config=Path.Combine(root,"Folders.json");
        connection=new SqliteConnectionStringBuilder{DataSource=Path.Combine(root,"Index.sqlite"),ForeignKeys=true,Pooling=false}.ToString();
        using var db=Open();
        Run(db,"""
            PRAGMA journal_mode=WAL;
            CREATE TABLE IF NOT EXISTS doc(path TEXT PRIMARY KEY,stamp TEXT,date INTEGER,name TEXT);
            CREATE TABLE IF NOT EXISTS page(path TEXT REFERENCES doc ON DELETE CASCADE,n INTEGER,body TEXT,boxes BLOB,PRIMARY KEY(path,n));
            """);
    }
    SqliteConnection Open(){var db=new SqliteConnection(connection);db.Open();return db;}
    static void Run(SqliteConnection db,string sql,params object[] values){
        using var c=db.CreateCommand();c.CommandText=sql;
        for(int i=0;i<values.Length;i++)c.Parameters.AddWithValue("$"+i,values[i]);
        c.ExecuteNonQuery();
    }
    public LensScope Load()=>File.Exists(config)?JsonSerializer.Deserialize<LensScope>(File.ReadAllText(config))??throw new InvalidDataException():new([]);
    public void Save(LensScope scope){
        string tmp=config+".new";
        File.WriteAllText(tmp,JsonSerializer.Serialize(scope));File.Move(tmp,config,true);
    }
    internal static bool Under(string file,string dir)=>file.StartsWith(Path.TrimEndingDirectorySeparator(dir).TrimEnd(Path.DirectorySeparatorChar)+Path.DirectorySeparatorChar,StringComparison.OrdinalIgnoreCase);
    public static bool Cloud(FileAttributes flags)=>((int)flags & (0x1000|0x40000|0x400000))!=0;
    // تظل معاينة الفهرس السابق متاحة إلى أن تنجح إعادة قراءة الملف.
    public static string Stamp(FileInfo info)=>$"3-{info.Length}-{info.LastWriteTimeUtc.Ticks}";
    internal static bool Unchanged(FileInfo info,string stamp)=>stamp==Stamp(info)||
        stamp==$"2-{info.Length}-{info.LastWriteTimeUtc.Ticks}"||stamp==$"1-{info.Length}-{info.LastWriteTimeUtc.Ticks}";
    static readonly HashSet<string> types=new(StringComparer.OrdinalIgnoreCase){".jpg",".jpeg",".png",".bmp",".webp",".tiff",".tif",".heic",".heif",".pdf"};
    public static string Fold(string value){
        var s=new StringBuilder();
        foreach(char c in value.Normalize(NormalizationForm.FormKC).ToLowerInvariant()){
            if(c=='ـ'|| !char.IsLetterOrDigit(c))continue;
            s.Append(c switch{'أ' or 'إ' or 'آ' or 'ٱ'=>'ا','ى' or 'ئ'=>'ي','ؤ'=>'و','ة'=>'ه',>= '٠' and <= '٩'=>(char)(c-'٠'+'0'),>= '۰' and <= '۹'=>(char)(c-'۰'+'0'),_=>c});
        }
        return s.ToString();
    }
    static string[] Terms(string text)=>text.Split((char[]?)null,StringSplitOptions.RemoveEmptyEntries).Select(Fold).Where(s=>s.Length>0).ToArray();
    static bool Matches(string body,string[] terms)=>terms.GroupBy(t=>t).All(g=>body.Split(g.Key,StringSplitOptions.None).Length>g.Count());
    static IEnumerable<LensWord[]> Rows(LensWord[] words)=>words.GroupBy(w=>w.Line).Select(g=>g.ToArray());
    static string Key(LensWord[] row)=>string.Concat(row.Select(w=>Fold(w.Text)));
    static byte[] Pack(LensWord[] words){
        using var stream=new MemoryStream();
        using(var zip=new BrotliStream(stream,CompressionLevel.Fastest,true))JsonSerializer.Serialize(zip,words);
        return stream.ToArray();
    }
    static LensWord[] Read(SqliteDataReader reader){
        using var zip=new BrotliStream(reader.GetStream(2),CompressionMode.Decompress);
        return JsonSerializer.Deserialize<LensWord[]>(zip)!;
    }
    static IEnumerable<LensMark> Locate(int page,LensWord[] words,string[] terms){
        foreach(var row in Rows(words)){
            var key=Key(row);
            if(!Matches(key,terms))continue;
            var boxes=new HashSet<LensWord>();
            foreach(var term in terms.Distinct()){
                for(int i=key.IndexOf(term,StringComparison.Ordinal);i>=0;i=key.IndexOf(term,i+term.Length,StringComparison.Ordinal)){
                    int pos=0;
                    foreach(var w in row){
                        int next=pos+Fold(w.Text).Length;
                        if(next>i && pos<i+term.Length)boxes.Add(w);
                        pos=next;
                    }
                    if(terms.Length==1){yield return new(page,boxes.ToArray());boxes.Clear();}
                }
            }
            if(boxes.Count>0)yield return new(page,boxes.ToArray());
        }
    }
    public List<LensHit> Search(LensScope scope,string text,string? folder,int kind,int days,CancellationToken token){
        var terms=Terms(text);
        if(terms.Length==0&&!string.IsNullOrWhiteSpace(text))return [];
        var result=new List<LensHit>();
        using var db=Open();using var c=db.CreateCommand();
        // ترشيح أولي باستعلام واحد قبل فك ضغط مواضع الكلمات.
        c.CommandText="SELECT path,stamp,name FROM doc WHERE date >= $date "+
            (terms.Length==0?"":"AND (instr(name,$key)>0 OR path IN (SELECT path FROM page WHERE instr(body,$key)>0)) ")+
            "ORDER BY date DESC,path";
        if(terms.Length>0)c.Parameters.AddWithValue("$key",terms.MaxBy(t=>t.Length)!);
        c.Parameters.AddWithValue("$date",days==0?0:DateTime.UtcNow.AddDays(-days).Ticks);
        using var d=c.ExecuteReader();
        using var pages=db.CreateCommand();
        pages.CommandText="SELECT n,body,boxes FROM page WHERE path=$path AND instr(body,$term)>0 ORDER BY n";
        var path=pages.Parameters.Add("$path",SqliteType.Text);
        pages.Parameters.AddWithValue("$term",terms.MaxBy(t=>t.Length)??"");
        while(d.Read()){
            token.ThrowIfCancellationRequested();
            string p=d.GetString(0);
            if(!scope.Contains(p)||folder!=null&&!Under(p,folder)||kind!=0&&p.EndsWith(".pdf",StringComparison.OrdinalIgnoreCase)!=(kind==2))continue;
            bool named=Matches(d.GetString(2),terms);
            LensMark? found=null;
            if(terms.Length>0){
                path.Value=p;
                using var r=pages.ExecuteReader();
                while(r.Read()){
                    token.ThrowIfCancellationRequested();
                    if(!r.GetString(1).Split('\n').Any(s=>Matches(s,terms)))continue;
                    found=Locate(r.GetInt32(0),Read(r),terms).FirstOrDefault();
                    if(found!=null)break;
                }
            }
            if(named||found!=null)result.Add(new(p,d.GetString(1),found==null?"":string.Join(" ",found.Words.Select(w=>w.Text)),found?.Words.Any(w=>w.Possible)==true));
        }
        return result;
    }
    public List<LensMark> Marks(LensHit hit,string text,CancellationToken token){
        using var db=Open();using var c=db.CreateCommand();
        c.CommandText="SELECT n,body,boxes FROM page JOIN doc USING(path) WHERE path=$p AND stamp=$s ORDER BY n";
        c.Parameters.AddWithValue("$p",hit.Path);c.Parameters.AddWithValue("$s",hit.Stamp);
        var terms=Terms(text);var marks=new List<LensMark>();var pages=new List<LensMark>();
        using var r=c.ExecuteReader();
        while(r.Read()){
            token.ThrowIfCancellationRequested();
            int n=r.GetInt32(0);pages.Add(new(n,[]));
            if(terms.Length>0&&Matches(r.GetString(1),terms))marks.AddRange(Locate(n,Read(r),terms));
        }
        return marks.Count==0?pages:marks;
    }
    public LensProgress Scan(LensScope scope,Func<string,CancellationToken,IEnumerable<LensPage>> read,Action<LensProgress> progress,CancellationToken token){
        using var db=Open();
        var old=new Dictionary<string,string>();
        using(var cmd=db.CreateCommand()){
            cmd.CommandText="SELECT path,stamp FROM doc";
            using var r=cmd.ExecuteReader();while(r.Read())old.Add(r.GetString(0),r.GetString(1));
        }
        int errors=0,skipped=0,done=0,changed=0,number=old.Count;
        bool incomplete=false;
        var seen=new HashSet<string>();
        var pending=new List<(string File,bool Remote)>();
        var dirs=new Stack<string>(scope.Folders.Where(f=>f.Enabled).Select(f=>f.Path));
        var visited=new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        while(dirs.TryPop(out var dir)){
            token.ThrowIfCancellationRequested();
            if(!visited.Add(dir))continue;
            try{
                foreach(var entry in new DirectoryInfo(dir).EnumerateFileSystemInfos()){
                    token.ThrowIfCancellationRequested();
                    bool remote=Cloud(entry.Attributes);
                    if(entry is DirectoryInfo child){
                        if(!scope.Recursive)continue;
                        if(remote&&scope.LocalOnly){skipped++;incomplete=true;continue;}
                        if(!child.Attributes.HasFlag(FileAttributes.ReparsePoint)||child.LinkTarget==null)dirs.Push(child.FullName);
                    }else if(entry is FileInfo file&&types.Contains(file.Extension)&&seen.Add(file.FullName)){
                        if(remote&&scope.LocalOnly){skipped++;continue;}
                        var previous=old.GetValueOrDefault(file.FullName);
                        if(previous==Stamp(file))continue;
                        // لا ننزّل أرشيفاً سحابياً كاملاً لمجرد ترقية المحرك.
                        if(remote && previous!=null && Unchanged(file,previous)){skipped++;continue;}
                        pending.Add((file.FullName,remote));
                    }
                }
            }catch(Exception e) when(e is IOException or UnauthorizedAccessException){errors++;}
        }
        token.ThrowIfCancellationRequested();
        // لا نعدّ انقطاع مزامنة مجلد أو غياب الإذن حذفاً للملفات.
        using(var tx=db.BeginTransaction()){
            foreach(string p in old.Keys.Where(p=>!scope.Contains(p)||errors==0&&!incomplete&&!seen.Contains(p))){
                token.ThrowIfCancellationRequested();
                using var del=db.CreateCommand();del.Transaction=tx;del.CommandText="DELETE FROM doc WHERE path=$p";del.Parameters.AddWithValue("$p",p);del.ExecuteNonQuery();number--;
            }
            tx.Commit();
        }
        LensProgress State()=>new(done,pending.Count,skipped,errors,number,changed);
        progress(State());
        foreach(var (file,remote) in pending.OrderBy(f=>old.ContainsKey(f.File)).ThenBy(f=>f.Remote)){
            token.ThrowIfCancellationRequested();
            try{
                var info=new FileInfo(file);
                if(scope.LocalOnly&&Cloud(info.Attributes)){skipped++;continue;}
                if(remote){using var stream=File.OpenRead(file);stream.ReadByte();info.Refresh();}
                var stamp=Stamp(info);
                using var tx=db.BeginTransaction();
                void Write(string sql,params object[] values){
                    using var c=db.CreateCommand();c.Transaction=tx;c.CommandText=sql;
                    for(int i=0;i<values.Length;i++)c.Parameters.AddWithValue("$"+i,values[i]);
                    c.ExecuteNonQuery();
                }
                Write("DELETE FROM doc WHERE path=$0",file);
                Write("INSERT INTO doc VALUES($0,$1,$2,$3)",file,stamp,info.LastWriteTimeUtc.Ticks,Fold(info.Name));
                int count=0;
                foreach(var page in read(file,token)){
                    token.ThrowIfCancellationRequested();
                    Write("INSERT INTO page VALUES($0,$1,$2,$3)",file,page.Number,string.Join("\n",Rows(page.Words).Select(Key)),Pack(page.Words));count++;
                }
                token.ThrowIfCancellationRequested();
                if(count==0||Stamp(new FileInfo(file))!=stamp)throw new IOException();
                tx.Commit();changed++;if(!old.ContainsKey(file))number++;
            }catch(Exception e) when(e is not OperationCanceledException and not SqliteException and not OutOfMemoryException){errors++;}
            finally{done++;progress(State());}
        }
        return State();
    }
}
