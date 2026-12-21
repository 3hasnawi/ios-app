using System.IO;
using System.Runtime.InteropServices;
using SkiaSharp;

namespace AnbarPayroll.Desktop;

// Windows.Data.Pdf can tear down a WARP device after the native thread pool has exited.
// Use PDFium's CPU renderer and release every page before releasing its source buffer.
internal sealed class ArchiveRasterDocument : IDisposable
{
    // PDFium requires all calls, including calls on different documents, to be serialized.
    private static readonly object NativeGate=new();
    private static int openDocuments;
    private GCHandle pinnedSource;
    private nint document;

    internal ArchiveRasterDocument(byte[] pdf)
    {
        lock(NativeGate){
            if(openDocuments==0)FPDF_InitLibrary();
            try{
                pinnedSource=GCHandle.Alloc(pdf,GCHandleType.Pinned);
                document=FPDF_LoadMemDocument64(pinnedSource.AddrOfPinnedObject(),(nuint)pdf.Length,0);
                if(document==0)throw new InvalidDataException("تعذّر فتح ملف PDF للمعاينة.");
                openDocuments++;
            }catch{
                if(pinnedSource.IsAllocated)pinnedSource.Free();
                if(openDocuments==0)FPDF_DestroyLibrary();
                throw;
            }
        }
    }

    internal byte[] Render(int index,CancellationToken token,int longestEdge=2400)
    {
        token.ThrowIfCancellationRequested();
        using var bitmap=RenderBitmap(index,longestEdge,token);
        token.ThrowIfCancellationRequested();
        using var image=SKImage.FromBitmap(bitmap);
        using var png=image.Encode(SKEncodedImageFormat.Png,100);
        return png.ToArray();
    }

    internal int PageCount { get { lock(NativeGate){
        ObjectDisposedException.ThrowIf(document==0,this);
        return FPDF_GetPageCount(document);
    } } }
    [DllImport("pdfium")] static extern int FPDF_GetPageCount(nint document);

    internal SKBitmap RenderBitmap(int index,int edge,CancellationToken token)
    {
        if(edge is <1 or >2400)throw new ArgumentOutOfRangeException(nameof(edge));
        lock(NativeGate){
            token.ThrowIfCancellationRequested();
            ObjectDisposedException.ThrowIf(document==0,this);
            var page=FPDF_LoadPage(document,index);
            if(page==0)throw new InvalidDataException("تعذّرت قراءة صفحة الكتاب.");
            try{
                double width=FPDF_GetPageWidthF(page),height=FPDF_GetPageHeightF(page);
                if(!(width>0 && height>0 && double.IsFinite(width) && double.IsFinite(height)))
                    throw new InvalidDataException("أبعاد صفحة الكتاب غير صالحة.");
                double scale=edge/Math.Max(width,height);
                int w=Math.Max(1,(int)Math.Round(width*scale)),h=Math.Max(1,(int)Math.Round(height*scale));
                var result=new SKBitmap(w,h,SKColorType.Bgra8888,SKAlphaType.Opaque);
                try{
                    result.Erase(SKColors.White);
                    var target=FPDFBitmap_CreateEx(w,h,4,result.GetPixels(),result.RowBytes); // FPDFBitmap_BGRA
                    if(target==0)throw new IOException("تعذّر تجهيز صورة الصفحة.");
                    try{FPDF_RenderPageBitmap(target,page,0,0,w,h,0,1);} // FPDF_ANNOT
                    finally{FPDFBitmap_Destroy(target);}
                    return result;
                }catch{result.Dispose();throw;}
            }finally{FPDF_ClosePage(page);}
        }
    }

    public void Dispose()
    {
        lock(NativeGate){
            if(document==0)return;
            FPDF_CloseDocument(document);
            document=0;
            pinnedSource.Free();
            if(--openDocuments==0)FPDF_DestroyLibrary();
        }
    }

    [DllImport("pdfium")] static extern void FPDF_InitLibrary();
    [DllImport("pdfium")] static extern void FPDF_DestroyLibrary();
    [DllImport("pdfium")] static extern nint FPDF_LoadMemDocument64(nint data,nuint size,nint password);
    [DllImport("pdfium")] static extern void FPDF_CloseDocument(nint document);
    [DllImport("pdfium")] static extern nint FPDF_LoadPage(nint document,int index);
    [DllImport("pdfium")] static extern void FPDF_ClosePage(nint page);
    [DllImport("pdfium")] static extern float FPDF_GetPageWidthF(nint page);
    [DllImport("pdfium")] static extern float FPDF_GetPageHeightF(nint page);
    [DllImport("pdfium")] static extern nint FPDFBitmap_CreateEx(int width,int height,int format,nint pixels,int stride);
    [DllImport("pdfium")] static extern void FPDF_RenderPageBitmap(nint bitmap,nint page,int x,int y,int width,int height,int rotation,int flags);
    [DllImport("pdfium")] static extern void FPDFBitmap_Destroy(nint bitmap);
}
