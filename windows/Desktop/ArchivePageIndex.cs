using System.Globalization;
using System.IO;
using System.Security.Cryptography;
using System.Text;
using System.Text.RegularExpressions;
using Microsoft.Data.Sqlite;

namespace AnbarPayroll.Desktop;

internal sealed class ArchivePageIndex : IDisposable
{
    readonly SqliteConnection db;
    readonly bool trigram;
    readonly ArchivePageReader reader=new();

    internal ArchivePageIndex(string root)
    {
        Directory.CreateDirectory(root);
        db=new SqliteConnection(new SqliteConnectionStringBuilder{DataSource=Path.Combine(root,"archive-pages-v1.db")}.ToString());
        db.Open();
        Execute("PRAGMA journal_mode=WAL; CREATE TABLE IF NOT EXISTS books(id TEXT PRIMARY KEY, digest TEXT NOT NULL)");
        try{Execute("CREATE VIRTUAL TABLE IF NOT EXISTS pages USING fts5(id UNINDEXED, n UNINDEXED, body UNINDEXED, words, tokenize='trigram')");}
        catch(SqliteException ex) when(ex.SqliteErrorCode==1){
            Execute("CREATE TABLE IF NOT EXISTS pages(id TEXT,n INTEGER,body TEXT,words TEXT); CREATE INDEX IF NOT EXISTS page_book ON pages(id)");
        }
        using var check=Command("SELECT sql FROM sqlite_master WHERE name='pages'");
        trigram=Convert.ToString(check.ExecuteScalar())!.Contains("fts5",StringComparison.OrdinalIgnoreCase);
        using var version=Command("PRAGMA user_version");
        if(Convert.ToInt32(version.ExecuteScalar())==0){
            // نستعمل النص المفهرس للكتب المحفوظة بدلاً من تشغيل قارئ الصور مجدداً.
            db.CreateFunction<string,string>("archive_amounts",Amounts,isDeterministic:true);
            Execute("BEGIN IMMEDIATE");
            try{
                Execute("UPDATE pages SET words=archive_amounts(words) WHERE words GLOB '*[0-9]*' AND words!=archive_amounts(words)");
                Execute("PRAGMA user_version=1");Execute("COMMIT");
            }catch{Execute("ROLLBACK");throw;}
        }
    }

    SqliteCommand Command(string sql,params (string,object)[] values)
    {
        var cmd=db.CreateCommand();cmd.CommandText=sql;
        foreach(var (name,value) in values)cmd.Parameters.AddWithValue(name,value);
        return cmd;
    }
    void Execute(string sql,params (string,object)[] values){using var cmd=Command(sql,values);cmd.ExecuteNonQuery();}

    static readonly Regex Number=new(@"[0-9]+(?:[ \t]*[,،٬٫.][ \t]*[0-9]+)+");
    static readonly Regex Grouped=new(@"^[0-9]{1,3}(?:[,،٬][0-9]{3})+(?:[.٫][0-9]+)?$");
    static readonly Regex DottedGroups=new(@"^[0-9]{1,3}(?:\.[0-9]{3}){2,}(?:٫[0-9]+)?$");
    static readonly Regex DecimalNumber=new(@"^[0-9]+(?:[.٫][0-9]+|[,،][0-9]{1,2})$");
    static string Amounts(string text)=>Number.Replace(text,match=>{
        var value=match.Value.Replace(" ","").Replace("\t","");
        if(Grouped.IsMatch(value))return value.Replace(",","").Replace("،","").Replace("٬","").Replace('٫','.');
        if(DottedGroups.IsMatch(value))return value.Replace(".","").Replace('٫','.');
        if(DecimalNumber.IsMatch(value))return value.Replace(',','.').Replace('،','.').Replace('٫','.');
        return match.Value;
    });

    internal static string Fold(string s)=>Amounts(Arabic.Key(string.Concat(s.Normalize(NormalizationForm.FormKC)
        .Where(c=>CharUnicodeInfo.GetUnicodeCategory(c)!=UnicodeCategory.Format))));

    // تطبع بعض مولّدات PDF الحروف العربية بأشكالها البصرية بدءاً من اليسار.
    internal static string SearchablePdfText(string text)
    {
        var alternate=new List<string>();
        foreach(string line in text.Split('\n')){
            if(!line.Any(c=>c is >= '\uFB50' and <= '\uFDFF' or >= '\uFE70' and <= '\uFEFC'))continue;
            string reversed=string.Concat(line.Normalize(NormalizationForm.FormKC).EnumerateRunes().Reverse());
            alternate.Add(Regex.Replace(reversed,@"[a-zA-Z0-9٠-٩۰-۹]+",m=>string.Concat(m.Value.Reverse())));
        }
        return alternate.Count==0?text:string.Join("\n",alternate)+"\n"+text;
    }

    internal async Task<string> Prepare(ArchivedBook book,byte[] bytes,CancellationToken token,Action<int,int> progress)
    {
        string id=book.Id.ToString(), digest=Convert.ToHexString(SHA256.HashData(bytes));
        using(var cached=Command("SELECT digest FROM books WHERE id=$id",("$id",id))){
            if(Equals(cached.ExecuteScalar(),digest))return digest;
        }
        var pages=await Task.Run(()=>reader.Read(bytes,book.Pages,token,progress),token);
        token.ThrowIfCancellationRequested();
        Execute("BEGIN IMMEDIATE");
        try{
            Execute("DELETE FROM pages WHERE id=$id",("$id",id));
            for(int i=0;i<pages.Count;i++){
                token.ThrowIfCancellationRequested();
                Execute("INSERT INTO pages(id,n,body,words) VALUES($id,$n,$body,$words)",("$id",id),("$n",i+1),("$body",pages[i]),("$words",Fold(pages[i])));
            }
            Execute("INSERT OR REPLACE INTO books VALUES($id,$digest)",("$id",id),("$digest",digest));
            Execute("COMMIT");
        }catch{Execute("ROLLBACK");throw;}
        return digest;
    }

    internal sealed record Hit(Guid Id,string Digest,int Page,string Snippet);
    internal List<Hit> Search(string term,CancellationToken token)
    {
        var results=new List<Hit>();
        if(term.Length==0)return results;
        bool fts=trigram && term.EnumerateRunes().Count()>=3;
        var filter=fts?"words MATCH $match":"instr(words,$term)>0";
        using var cmd=Command("SELECT pages.id,digest,n,substr(body,max(1,instr(words,$term)-25),length($term)+64),substr(words,max(1,instr(words,$term)-25),length($term)+64) FROM pages JOIN books USING(id) WHERE "+filter+" ORDER BY pages.id,n",("$term",term));
        if(fts)cmd.Parameters.AddWithValue("$match","\""+term.Replace("\"","\"\"")+"\"");
        using var stop=token.Register(cmd.Cancel);
        using var rows=cmd.ExecuteReader();
        while(rows.Read()){
            token.ThrowIfCancellationRequested();
            string excerpt=rows.GetString(3).Trim();
            excerpt=excerpt.Split('\n').FirstOrDefault(line=>Fold(line).Contains(term))?.Trim() ?? excerpt;
            if(!Fold(excerpt).Contains(term))excerpt=rows.GetString(4).Trim();
            results.Add(new(Guid.Parse(rows.GetString(0)),rows.GetString(1),rows.GetInt32(2),excerpt));
        }
        return results;
    }
    internal void Prune(HashSet<Guid> current)
    {
        var stale=new List<string>();
        using(var cmd=Command("SELECT id FROM books"))using(var rows=cmd.ExecuteReader()){
            while(rows.Read())if(!current.Contains(Guid.Parse(rows.GetString(0))))stale.Add(rows.GetString(0));
        }
        foreach(var id in stale){
            Execute("BEGIN IMMEDIATE");
            try{Execute("DELETE FROM pages WHERE id=$id",("$id",id));Execute("DELETE FROM books WHERE id=$id",("$id",id));Execute("COMMIT");}
            catch{Execute("ROLLBACK");throw;}
        }
    }
    public void Dispose(){reader.Dispose();db.Dispose();}
}
