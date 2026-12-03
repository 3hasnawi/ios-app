using System.IO;
using PdfText = UglyToad.PdfPig.PdfDocument;
using PdfRaster = Windows.Data.Pdf.PdfDocument;
using Windows.Data.Pdf;
using Windows.Graphics.Imaging;
using Windows.Storage.Streams;
using Tesseract;
using SkiaSharp;

namespace AnbarPayroll.Desktop;

internal sealed class ArchivePageReader : IDisposable
{
    TesseractEngine? engine;
    internal async Task<List<string>> Read(byte[] bytes,int expectedPages,CancellationToken token,Action<int,int> progress)
    {
        using var text=PdfText.Open(bytes);
        if(text.NumberOfPages!=expectedPages)throw new InvalidDataException("عدد صفحات الكتاب لا يطابق بيانات الأرشيف.");
        using var stream=new MemoryStream(bytes,false).AsRandomAccessStream();
        PdfRaster? raster=null;
        var pages=new List<string>();
        for(int n=1;n<=text.NumberOfPages;n++){
            token.ThrowIfCancellationRequested();
            progress(n,text.NumberOfPages);
            var page=text.GetPage(n);
            string body=UglyToad.PdfPig.DocumentLayoutAnalysis.TextExtractor.ContentOrderTextExtractor.GetText(page);
            raster??=await PdfRaster.LoadFromStreamAsync(stream);
            var image=await RenderPage(raster,n-1,token);
            var cells=ArchiveTableCells.Find(image,token);
            if(cells.Count>0 || string.IsNullOrWhiteSpace(body) || page.GetImages().Any(image=>
                Math.Abs(image.Bounds.Area)>.20*page.Width*page.Height || Math.Max(image.WidthInSamples,image.HeightInSamples)>=600)){
                using var pix=Pix.LoadFromMemory(image);
                using(var result=Engine.Process(pix)) body=(body+"\n"+result.GetText()).Trim();
                var folded=ArchivePageIndex.Fold(body);
                var supplements=new List<string>();
                var seen=new HashSet<string>();
                foreach(var cell in cells){
                    token.ThrowIfCancellationRequested();
                    ReadCell(PageSegMode.SingleBlock);
                    if(cell.Width>2*cell.Height)ReadCell(PageSegMode.RawLine);
                    void ReadCell(PageSegMode mode){
                        using var result=Engine.Process(pix,cell,mode);
                        var value=result.GetText().Trim();
                        var key=ArchivePageIndex.Fold(value);
                        if(key.Length>0 && !folded.Contains(key) && seen.Add(key))supplements.Add(value);
                    }
                }
                if(supplements.Count>0)body+="\n"+string.Join("\n",supplements);
            }
            pages.Add(ArchivePageIndex.SearchablePdfText(body));
        }
        return pages;
    }
    TesseractEngine Engine=>engine??=new TesseractEngine(Path.Combine(AppContext.BaseDirectory,"tessdata"),"ara+eng",EngineMode.LstmOnly);
    internal string ReadRegion(byte[] image,Rect area)
    {
        // قراءة الصفحة كاملة توفّر سياق الرقم، ثم نأخذ الكلمات المحاطة بالتحديد فقط.
        using(var whole=Pix.LoadFromMemory(image))
        using(var page=Engine.Process(whole,PageSegMode.Auto))
        using(var words=page.GetIterator()){
            words.Begin();
            var selected=new System.Text.StringBuilder();
            bool partial=false;
            do{
                if(!words.TryGetBoundingBox(PageIteratorLevel.Word,out var box))continue;
                int w=Math.Max(0,Math.Min(area.X2,box.X2)-Math.Max(area.X1,box.X1));
                int h=Math.Max(0,Math.Min(area.Y2,box.Y2)-Math.Max(area.Y1,box.Y1));
                double coverage=(double)w*h/Math.Max(1,box.Width*box.Height);
                if(coverage<.1)continue;
                if(coverage<.9){partial=true;break;}
                var word=words.GetText(PageIteratorLevel.Word)?.Trim();
                if(string.IsNullOrEmpty(word))continue;
                if(selected.Length>0)selected.Append(words.IsAtBeginningOf(PageIteratorLevel.TextLine)?'\n':' ');
                selected.Append(word);
            }while(words.Next(PageIteratorLevel.Word));
            if(!partial && selected.Length>0)return selected.ToString();
        }
        // الهامش الأبيض يمنع القارئ من إهمال رقم قريب من حافة التحديد.
        using var original=SKBitmap.Decode(image);
        const int pad=12;
        using var part=new SKBitmap(area.Width+2*pad,area.Height+2*pad);
        using(var canvas=new SKCanvas(part)){
            canvas.Clear(SKColors.White);
            canvas.DrawBitmap(original,SKRect.Create(area.X1,area.Y1,area.Width,area.Height),
                SKRect.Create(pad,pad,area.Width,area.Height));
        }
        using var crop=SKImage.FromBitmap(part);
        using var data=crop.Encode(SKEncodedImageFormat.Png,100);
        using var pix=Pix.LoadFromMemory(data.ToArray());
        using var result=Engine.Process(pix,PageSegMode.SingleBlock);
        return result.GetText().Trim().Trim('\u200e','\u200f','\u061c').Trim();
    }
    internal static async Task<byte[]> RenderPage(PdfRaster raster,int pageIndex,CancellationToken token,int longestEdge=2400)
    {
        using var scanned=raster.GetPage((uint)pageIndex);
        double scale=longestEdge/Math.Max(scanned.Size.Width,scanned.Size.Height);
        using var pixels=new InMemoryRandomAccessStream();
        await scanned.RenderToStreamAsync(pixels,new PdfPageRenderOptions{
            DestinationWidth=(uint)Math.Max(1,Math.Round(scanned.Size.Width*scale)),
            DestinationHeight=(uint)Math.Max(1,Math.Round(scanned.Size.Height*scale)),
            BitmapEncoderId=BitmapEncoder.PngEncoderId});
        token.ThrowIfCancellationRequested();
        pixels.Seek(0);
        using var buffer=new MemoryStream();
        using(var input=pixels.AsStreamForRead())await input.CopyToAsync(buffer,token);
        return buffer.ToArray();
    }

    public void Dispose()=>engine?.Dispose();
}
