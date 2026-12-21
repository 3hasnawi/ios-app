using System.Diagnostics;
using System.IO;
using AnbarPayroll.Desktop;

internal static class AdasaProbe
{
    internal static void Run(string sample,string query){
        if(!File.Exists(sample)||AdasaIndex.Fold(query).Length==0)throw new ArgumentException("اختر ملفاً وعبارة بحث.");
        string path=Path.GetFullPath(sample);
        var temp=Directory.CreateTempSubdirectory();
        try{
            // مسار وهمي حتى لا يطابق البحث اسم الملف أو يقرأ بقية المجلد.
            var folder=temp.CreateSubdirectory("sample");
            File.WriteAllBytes(Path.Combine(folder.FullName,"_.png"),[]);
            var db=new AdasaIndex(Path.Combine(temp.FullName,"index"));
            var scope=new LensScope([new(folder.FullName)]);
            using var reader=new AdasaReader();
            var clock=Stopwatch.StartNew();
            int pages=0;
            IEnumerable<LensPage> Read(string _,CancellationToken token){
                foreach(var page in reader.Read(path,token)){pages++;yield return page;}
            }
            var result=db.Scan(scope,Read,_=>{},default);
            clock.Stop();
            if(result.Errors!=0||pages==0)throw new InvalidDataException("تعذّرت قراءة العينة. تحقّق من المحرك وملفات اللغة.");
            var hits=db.Search(scope,query,null,0,0,default);
            var marks=hits.SelectMany(h=>db.Marks(h,query,default)).Where(m=>m.Words.Any()).ToArray();
            using var process=Process.GetCurrentProcess();
            Console.WriteLine($"pages={pages} marks={marks.Length} possible={marks.Count(m=>m.Words.Any(w=>w.Possible))} elapsed_ms={clock.ElapsedMilliseconds} peak_MiB={process.PeakWorkingSet64/1048576}");
            if(marks.Length==0)Environment.ExitCode=2;
        }finally{temp.Delete(true);}
    }
}
