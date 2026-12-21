using System.IO;
using UglyToad.PdfPig;

namespace AnbarPayroll.Desktop;

internal static class AdasaPdf
{
    // النص المضمّن يكمّل قراءة الصورة في الكتب التي تجمع نصوصاً وصفحات ممسوحة.
    internal static PdfDocument? Open(string path)
    {
        if(!path.EndsWith(".pdf",StringComparison.OrdinalIgnoreCase))return null;
        try{return PdfDocument.Open(path);}
        catch(Exception e) when(e is not OutOfMemoryException){return null;}
    }

    internal static List<LensWord> Extract(PdfDocument? pdf,int page,int width,int height,CancellationToken token)
    {
        if(pdf==null)return [];
        try{
            var item=pdf.GetPage(page+1);
            var words=new List<LensWord>();
            double scaleX=width/item.Width,scaleY=height/item.Height;
            int line=0;
            double baseline=double.NaN;
            foreach(var w in item.GetWords()){
                token.ThrowIfCancellationRequested();
                var box=w.BoundingBox;
                if(double.IsNaN(baseline)||Math.Abs(baseline-box.Bottom)>Math.Max(1,box.Height*.5)){
                    baseline=box.Bottom;line++;
                }
                int x=Math.Clamp((int)(box.Left*scaleX),0,width),y=Math.Clamp((int)((item.Height-box.Top)*scaleY),0,height);
                int right=Math.Min(width,(int)Math.Ceiling(box.Right*scaleX)),bottom=Math.Min(height,(int)Math.Ceiling((item.Height-box.Bottom)*scaleY));
                if(right<=x||bottom<=y||AdasaIndex.Fold(w.Text).Length==0)continue;
                words.Add(new(w.Text,-line,x,y,right-x,bottom-y));
            }
            return words;
        }catch(Exception e) when(e is not OperationCanceledException and not OutOfMemoryException){
            // لا نمنع فهرسة صورة الصفحة عند تعذّر استخراج النص منها.
            return [];
        }
    }
}
