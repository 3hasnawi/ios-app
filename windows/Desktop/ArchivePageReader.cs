using System.IO;
using PdfText = UglyToad.PdfPig.PdfDocument;
using PdfRaster = Windows.Data.Pdf.PdfDocument;
using Windows.Data.Pdf;
using Windows.Graphics.Imaging;
using Windows.Storage.Streams;
using Tesseract;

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
            // بعض الكتب تجمع ترويسة نصية مع صورة الصفحة الممسوحة.
            if(string.IsNullOrWhiteSpace(body) || page.GetImages().Any(image=>
                Math.Abs(image.Bounds.Area)>.20*page.Width*page.Height || Math.Max(image.WidthInSamples,image.HeightInSamples)>=600)){
                raster??=await PdfRaster.LoadFromStreamAsync(stream);
                using var scanned=raster.GetPage((uint)n-1);
                double scale=2400/Math.Max(scanned.Size.Width,scanned.Size.Height);
                using var pixels=new InMemoryRandomAccessStream();
                await scanned.RenderToStreamAsync(pixels,new PdfPageRenderOptions{
                    DestinationWidth=(uint)Math.Max(1,Math.Round(scanned.Size.Width*scale)),
                    DestinationHeight=(uint)Math.Max(1,Math.Round(scanned.Size.Height*scale)),
                    BitmapEncoderId=BitmapEncoder.PngEncoderId});
                token.ThrowIfCancellationRequested();
                pixels.Seek(0);
                using var buffer=new MemoryStream();
                using(var input=pixels.AsStreamForRead())await input.CopyToAsync(buffer,token);
                engine??=new TesseractEngine(Path.Combine(AppContext.BaseDirectory,"tessdata"),"ara+eng",EngineMode.LstmOnly);
                using var pix=Pix.LoadFromMemory(buffer.ToArray());
                using var result=engine.Process(pix);
                body=(body+"\n"+result.GetText()).Trim();
            }
            pages.Add(ArchivePageIndex.SearchablePdfText(body));
        }
        return pages;
    }
    public void Dispose()=>engine?.Dispose();
}
