using AnbarPayroll;
using SkiaSharp;
using UglyToad.PdfPig;

static class ArchiveBookChecks
{
    public static void Run(string fixtures,Action<bool,string> check)
    {
        var scratch=Directory.CreateTempSubdirectory();
        try{
            string FileAt(string name)=>Path.Combine(scratch.FullName,name);
            var paths=new[]{10,2,11,1}.Select(n=>FileAt($"page{n}.JpG")).ToArray();
            foreach(var path in paths){
                bool wide=path==paths[1];
                using var bitmap=new SKBitmap(wide?160:100,wide?100:160);
                bitmap.Erase(SKColors.DarkGreen);
                using var image=SKImage.FromBitmap(bitmap);
                using var jpeg=image.Encode(SKEncodedImageFormat.Jpeg,90);
                File.WriteAllBytes(path,jpeg.ToArray());
            }
            var order=BookImport.PageOrder(paths);
            check(order.SequenceEqual(new[]{paths[3],paths[1],paths[0],paths[2]}),"numeric archive page order");
            // Put the landscape scan first, as if the user moved it above the cover.
            (order[0],order[1])=(order[1],order[0]);
            using(var wide=SKBitmap.Decode(BookImport.Thumbnail(order[0])))
            using(var tall=SKBitmap.Decode(BookImport.Thumbnail(order[1])))
                check(wide.GetPixel(4,71).Alpha>0 && wide.GetPixel(71,4).Alpha==0 &&
                    tall.GetPixel(4,71).Alpha==0 && tall.GetPixel(71,4).Alpha>0,
                    "thumbnail orientation follows the reordered landscape and portrait pages");
            var pdf=BookImport.Read(order);
            using(var document=PdfDocument.Open(pdf))
                check(document.NumberOfPages==4 && document.GetPages().All(p=>p.GetImages().Count()==1) &&
                    document.GetPage(1).Width>document.GetPage(1).Height && document.GetPage(2).Width<document.GetPage(2).Height,
                    "four photos produce four manually reordered pages with portrait and landscape preserved");
            string ready=FileAt("ready.PDF");
            File.WriteAllBytes(ready,pdf);
            check(BookImport.Read([ready]).SequenceEqual(pdf) && !BookImport.Accepts([ready,paths[0]]) &&
                !BookImport.Accepts([ready,ready]),"ready PDF bytes preserved and mixed selections rejected");
            File.WriteAllText(paths[1],"bad scan");
            try{BookImport.Read(order);throw new Exception("accepted corrupt page");}catch(InvalidDataException){}
            var store=new Store(FileAt("store"));
            store.Import(Path.Combine(fixtures,"valid.zip"));
            var month=store.Months().First().Name;
            store.ArchivePdf(store.Snapshot(),"كتاب تجريبي",month,null,BookImport.Read([ready]),number:"٠٠٧/ت");
            string backup=FileAt("backup.zip");
            store.ExportBackup(backup);
            var restored=new Store(FileAt("restore"));
            restored.Import(backup);
            var book=restored.Books().Single(b=>b.Number=="٠٠٧/ت");
            check(book.Title=="كتاب تجريبي" && book.Month==month && book.Pages==4 && restored.ReadBook(book).SequenceEqual(pdf),
                "number, title, month and original multi-page PDF survive backup and restore");
        }finally{scratch.Delete(true);}
    }
}
