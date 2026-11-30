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
            using var stream=File.OpenRead(path);
            using var codec=SKCodec.Create(stream);
            if(codec==null || codec.EncodedFormat!=SKEncodedImageFormat.Jpeg)throw BadPhoto(path);
            // A4 at about 300 dpi keeps scans readable and bounds the decoded image per page.
            float scale=Math.Min(1f,3508f/Math.Max(codec.Info.Width,codec.Info.Height));
            var size=codec.GetScaledDimensions(scale);
            using var bitmap=new SKBitmap(new SKImageInfo(size.Width,size.Height,SKColorType.Bgra8888,SKAlphaType.Opaque));
            if(bitmap.GetPixels()==IntPtr.Zero || codec.GetPixels(bitmap.Info,bitmap.GetPixels())!=SKCodecResult.Success)
                throw BadPhoto(path);
            var origin=codec.EncodedOrigin;
            bool sideways=origin is SKEncodedOrigin.LeftTop or SKEncodedOrigin.RightTop or SKEncodedOrigin.RightBottom or SKEncodedOrigin.LeftBottom;
            int width=sideways?bitmap.Height:bitmap.Width,height=sideways?bitmap.Width:bitmap.Height;
            float pageWidth=width>height?842:595,pageHeight=width>height?595:842;
            var canvas=pdf.BeginPage(pageWidth,pageHeight);
            canvas.Clear(SKColors.White);
            canvas.Translate(pageWidth/2,pageHeight/2);
            canvas.Scale(Math.Min(pageWidth/width,pageHeight/height));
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
            pdf.EndPage();
            if(output.Length>MaxBytes)throw TooLarge();
        }
        pdf.Close();
        if(output.Length>MaxBytes)throw TooLarge();
        return output.ToArray();
    }

    static InvalidDataException TooLarge()=>new("تجاوز حجم ملف الكتاب 60 ميغابايت.");
    static InvalidDataException BadPhoto(string path)=>new("تعذّرت قراءة صورة الكتاب: "+Path.GetFileName(path));
}
