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
            var before=store.Active!;
            var previous=store.Books();
            var months=store.Months();
            var receipt=BackupDetails.Read(before).Imported;
            store.SaveWorkPreferences(before,new(){{"appNumerals","arabicIndic"}});
            store.ArchivePdf(before,"كتاب تجريبي",month,null,BookImport.Read([ready]),number:"٠٠٧/ت");
            check(store.Months().SequenceEqual(months) && previous.All(store.Books().Contains) &&
                BackupDetails.Read(store.Active!).Imported==receipt && store.ReadWorkPreferences()["appNumerals"]=="arabicIndic",
                "book-only commit preserves existing records, pending preferences and import time");
            try{store.ArchivePdf(before,"كتاب قديم",month,null,pdf);throw new Exception("accepted stale archive");}catch(IOException){}
            // نفحص النسخة مباشرة قبل أن يدمج التصدير أي تفضيلات معلقة.
            var verified=new Store(FileAt("verified"));
            verified.Import(store.Archive);
            check(verified.Books().Count==previous.Count+1,"standalone book passes full backup integrity verification");
            var verifiedRevision=verified.Active!;
            using(var damaged=File.Open(verified.Archive,FileMode.Append))damaged.WriteByte(0);
            try{verified.ArchivePdf(verifiedRevision,"كتاب اختباري",month,null,pdf);throw new Exception("accepted modified local archive");}catch(InvalidDataException){}
            check(verified.Active==verifiedRevision && Directory.GetDirectories(verified.Root).Length==1,
                "failed verification publishes no partial book or staging revision");
            string backup=FileAt("backup.zip");
            store.ExportBackup(backup);
            var restored=new Store(FileAt("restore"));
            restored.Import(backup);
            var book=restored.Books().Single(b=>b.Number=="٠٠٧/ت");
            check(book.Title=="كتاب تجريبي" && book.Month==month && book.Pages==4 && restored.ReadBook(book).SequenceEqual(pdf),
                "number, title, month and original multi-page PDF survive backup and restore");
            var revision=restored.Active!;
            var original=restored.Snapshot().Books.Single(b=>b.Id==book.Id);
            var otherMonth=months.Last().Name;
            restored.EditBook(revision,book.Id,"عنوان مصحح",otherMonth,"جهة تجريبية","٠٠٨/ت");
            var edited=restored.Snapshot().Books.Single(b=>b.Id==book.Id);
            check(edited==original with{Title="عنوان مصحح",Month=otherMonth,Entity="جهة تجريبية",Number="٠٠٨/ت"}
                && restored.ReadBook(book).SequenceEqual(pdf),"editing only changes the four book fields and preserves its identity and PDF");
            try{restored.EditBook(revision,book.Id,"عنوان قديم",month,"","");throw new Exception("accepted stale metadata edit");}catch(IOException){}
            var current=restored.Active!;
            try{restored.EditBook(current,Guid.NewGuid(),"كتاب مفقود",month,"","");throw new Exception("edited missing book");}catch(InvalidDataException){}
            check(restored.Active==current,"failed edit preserves the current revision");
            restored.EditBook(current,book.Id,edited.Title,otherMonth,"","");
            restored.ExportBackup(backup);
            verified.Import(backup);
            var exported=verified.Snapshot().Books.Single(b=>b.Id==book.Id);
            check(exported==edited with{Entity=null,Number=null} && verified.Books().Count==previous.Count+1
                && verified.ReadBook(book).SequenceEqual(pdf),"cleared optional fields and unchanged document survive backup and restore");
            var single=BookImport.Read([paths[0]]);
            var one=BookImport.Append(pdf,4,single);
            var many=BookImport.Append(one.Pdf,5,pdf);
            check(one.AddedPages==1 && many.AddedPages==4 && verified.ReadBook(book).SequenceEqual(pdf),
                "preparing successive JPG and PDF additions leaves the stored book unchanged");
            verified.EditBook(verified.Active!,book.Id,"عنوان مع مرفق",otherMonth,"جهة تجريبية","٩",many.Pdf);
            verified.ExportBackup(backup);
            restored.Import(backup);
            var expanded=restored.Books().Single(b=>b.Id==book.Id);
            var bytes=restored.ReadBook(expanded);
            using var pages=PdfDocument.Open(bytes);
            check(expanded.Pages==9 && expanded.Title=="عنوان مع مرفق" && bytes.SequenceEqual(many.Pdf) &&
                pages.NumberOfPages==9 && pages.GetPages().All(p=>p.GetImages().Count()==1) &&
                pages.GetPages().Where(p=>p.Width>p.Height).Select(p=>p.Number).SequenceEqual(new[]{1,6}),
                "appended pages follow originals in order and restore under the same book ID");
            check(ReferenceEquals(bytes,BookImport.Reorder(bytes,Enumerable.Range(1,9).ToArray())),
                "unchanged page order preserves the original PDF bytes");
            var reordered=BookImport.Reorder(bytes,[9,6,2,3,4,5,7,8,1]);
            restored.EditBook(restored.Active!,expanded.Id,expanded.Title,expanded.Month,expanded.Agency,expanded.Number??"",reordered);
            restored.ExportBackup(backup);
            verified.Import(backup);
            var saved=verified.Books().Single(b=>b.Id==book.Id);
            using var revised=PdfDocument.Open(verified.ReadBook(saved));
            check(saved.Pages==9 && revised.GetPages().Where(p=>p.Width>p.Height).Select(p=>p.Number).SequenceEqual(new[]{2,9}),
                "original and appended pages retain their new positions after save and restore");
            try{BookImport.Reorder(bytes,[1,1,3,4,5,6,7,8,9]);throw new Exception("accepted duplicate page");}
            catch(InvalidDataException){}
        }finally{scratch.Delete(true);}
    }
}
