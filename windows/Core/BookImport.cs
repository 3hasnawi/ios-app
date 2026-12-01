using System.Globalization;
using SkiaSharp;

namespace AnbarPayroll;

public static class BookImport
{
    const int MaxBytes=60_000_000;
    static bool IsPdf(string path)=>Path.GetExtension(path).Equals(".pdf",StringComparison.OrdinalIgnoreCase);
    static bool IsPhoto(string path)=>Path.GetExtension(path).ToLowerInvariant() is ".jpg" or ".jpeg";
    public static bool Accepts(string[] paths)=>paths.Length>0 && (paths.All(IsPhoto) || paths.Length==1 && IsPdf(paths[0]));

    public static string[] PageOrder(string[] paths)=>paths.OrderBy(Path.GetFileName,
        StringComparer.Create(CultureInfo.InvariantCulture,CompareOptions.NumericOrdering|CompareOptions.IgnoreCase)).ToArray();

    public static byte[] Read(string[] paths)
    {
        if(!Accepts(paths))throw new InvalidDataException("اختر ملف PDF واحداً أو صور JPG لكتاب واحد.");
        if(IsPdf(paths[0])){
            using var input=File.OpenRead(paths[0]);
            if(input.Length>MaxBytes)throw TooLarge();
            var data=new byte[(int)input.Length];
            input.ReadExactly(data);
            return data;
        }

        using var output=new MemoryStream();
        var options=SKDocumentPdfMetadata.Default;
        options.EncodingQuality=94;
        using var pdf=SKDocument.CreatePdf(output,options)??throw new IOException("تعذّر إنشاء ملف الكتاب.");
        foreach(string path in paths){
            DrawPhoto(path,3508,(w,h)=>pdf.BeginPage(w,h));
            pdf.EndPage();
            if(output.Length>MaxBytes)throw TooLarge();
        }
        pdf.Close();
        if(output.Length>MaxBytes)throw TooLarge();
        return output.ToArray();
    }

    public static (byte[] Pdf,int AddedPages) Append(byte[] original,int expectedPages,byte[] extra)
    {
        using var before=UglyToad.PdfPig.PdfDocument.Open(original);
        using var after=UglyToad.PdfPig.PdfDocument.Open(extra);
        if(before.NumberOfPages!=expectedPages)throw new InvalidDataException("عدد صفحات الكتاب لا يطابق بيانات الأرشيف.");
        if(before.NumberOfPages<1 || after.NumberOfPages<1)throw new InvalidDataException("ملف الكتاب لا يحتوي على صفحات.");
        int count=checked(before.NumberOfPages+after.NumberOfPages);
        var merged=UglyToad.PdfPig.Writer.PdfMerger.Merge(new[]{original,extra});
        if(merged.Length>MaxBytes)throw TooLarge();
        using var result=UglyToad.PdfPig.PdfDocument.Open(merged);
        if(result.NumberOfPages!=count)throw new InvalidDataException("تعذّر إلحاق الصفحات بالكتاب.");
        return (merged,after.NumberOfPages);
    }

    public static byte[] Reorder(byte[] pdf,IReadOnlyList<int> order)
    {
        using var document=UglyToad.PdfPig.PdfDocument.Open(pdf);
        int count=document.NumberOfPages;
        if(count<1 || order.Count!=count || order.Any(n=>n<1 || n>count) || order.Distinct().Count()!=count)
            throw new InvalidDataException("ترتيب الصفحات لا يطابق صفحات الكتاب.");
        if(order.SequenceEqual(Enumerable.Range(1,count)))return pdf;
        var builder=new UglyToad.PdfPig.Writer.PdfDocumentBuilder();
        foreach(int page in order)builder.AddPage(document,page);
        var result=builder.Build();
        if(result.Length>MaxBytes)throw TooLarge();
        return result;
    }

    // Both views use the same page proportions, crop and camera orientation.
    public static byte[] Thumbnail(string path)
    {
        using var surface=new SKBitmap(142,142);
        using var canvas=new SKCanvas(surface);
        surface.Erase(SKColors.Transparent);
        DrawPhoto(path,142,(width,height)=>{
            float scale=142f/Math.Max(width,height);
            canvas.Translate((142-width*scale)/2,(142-height*scale)/2);
            canvas.Scale(scale);
            canvas.ClipRect(SKRect.Create(width,height));
            return canvas;
        });
        using var image=SKImage.FromBitmap(surface);
        using var png=image.Encode(SKEncodedImageFormat.Png,100);
        return png.ToArray();
    }

    static void DrawPhoto(string path,int longestEdge,Func<int,int,SKCanvas> beginPage)
    {
        using var stream=File.OpenRead(path);
        using var codec=SKCodec.Create(stream);
        if(codec==null || codec.EncodedFormat!=SKEncodedImageFormat.Jpeg)throw BadPhoto(path);
        float scale=Math.Min(1f,(float)longestEdge/Math.Max(codec.Info.Width,codec.Info.Height));
        var size=codec.GetScaledDimensions(scale);
        using var bitmap=new SKBitmap(new SKImageInfo(size.Width,size.Height,SKColorType.Bgra8888,SKAlphaType.Opaque));
        if(bitmap.GetPixels()==IntPtr.Zero || codec.GetPixels(bitmap.Info,bitmap.GetPixels())!=SKCodecResult.Success)
            throw BadPhoto(path);
        var origin=codec.EncodedOrigin;
        bool sideways=origin is SKEncodedOrigin.LeftTop or SKEncodedOrigin.RightTop or SKEncodedOrigin.RightBottom or SKEncodedOrigin.LeftBottom;
        int width=sideways?bitmap.Height:bitmap.Width,height=sideways?bitmap.Width:bitmap.Height;
        int pageWidth=width>height?842:595,pageHeight=width>height?595:842;
        var canvas=beginPage(pageWidth,pageHeight);
        canvas.Clear(SKColors.White);
        canvas.Translate(pageWidth/2f,pageHeight/2f);
        canvas.Scale(Math.Min((float)pageWidth/width,(float)pageHeight/height));
        switch(origin){
            case SKEncodedOrigin.TopRight: canvas.Scale(-1,1);break;
            case SKEncodedOrigin.BottomRight: canvas.RotateDegrees(180);break;
            case SKEncodedOrigin.BottomLeft: canvas.Scale(1,-1);break;
            case SKEncodedOrigin.LeftTop: canvas.RotateDegrees(90);canvas.Scale(1,-1);break;
            case SKEncodedOrigin.RightTop: canvas.RotateDegrees(90);break;
            case SKEncodedOrigin.RightBottom: canvas.RotateDegrees(90);canvas.Scale(-1,1);break;
            case SKEncodedOrigin.LeftBottom: canvas.RotateDegrees(-90);break;
        }
        canvas.DrawBitmap(bitmap,-bitmap.Width/2f,-bitmap.Height/2f);
    }

    static InvalidDataException TooLarge()=>new("تجاوز حجم ملف الكتاب 60 ميغابايت.");
    static InvalidDataException BadPhoto(string path)=>new("تعذّرت قراءة صورة الكتاب: "+Path.GetFileName(path));
}
