using System.IO;
using System.Windows.Media.Imaging;
using SkiaSharp;
using Tesseract;

namespace AnbarPayroll.Desktop;

internal sealed class AdasaReader : IDisposable
{
    TesseractEngine? engine;
    TesseractEngine Engine=>engine??=new(Path.Combine(AppContext.BaseDirectory,"tessdata"),"ara+eng",EngineMode.LstmOnly);
    TesseractEngine? arabic,numeric;
    TesseractEngine Arabic=>arabic??=new(Path.Combine(AppContext.BaseDirectory,"tessdata"),"ara",EngineMode.LstmOnly);
    TesseractEngine Numbers{
        get{
            if(numeric==null){
                numeric=new(Path.Combine(AppContext.BaseDirectory,"tessdata"),"ara+eng",EngineMode.LstmOnly);
                numeric.SetVariable("tessedit_char_whitelist","0123456789٠١٢٣٤٥٦٧٨٩۰۱۲۳۴۵۶۷۸۹/-");
            }
            return numeric;
        }
    }
    public void Dispose(){engine?.Dispose();arabic?.Dispose();numeric?.Dispose();}
    enum Pass{Page,Pen,Tilted,Reference,Band}

    static IEnumerable<SKBitmap> Images(string path,int? only,CancellationToken token){
        if(path.EndsWith(".pdf",StringComparison.OrdinalIgnoreCase)){
            using var pdf=new ArchiveRasterDocument(File.ReadAllBytes(path));
            int pages=pdf.PageCount;
            for(int n=only??0;n<pages;n++){
                token.ThrowIfCancellationRequested();
                yield return pdf.RenderBitmap(n,2400,token);
                if(only.HasValue)yield break;
            }
            yield break;
        }
        if(path.EndsWith(".webp",StringComparison.OrdinalIgnoreCase)){
            token.ThrowIfCancellationRequested();
            using var source=SKBitmap.Decode(path)??throw new InvalidDataException();
            double scale=Math.Min(1,2400d/Math.Max(source.Width,source.Height));
            var output=new SKBitmap(Math.Max(1,(int)(source.Width*scale)),Math.Max(1,(int)(source.Height*scale)));
            using(var c=new SKCanvas(output)){c.Clear(SKColors.White);c.DrawBitmap(source,new SKRect(0,0,output.Width,output.Height));}
            yield return output;yield break;
        }
        using var stream=File.OpenRead(path);
        var frames=BitmapDecoder.Create(stream,BitmapCreateOptions.PreservePixelFormat,BitmapCacheOption.OnDemand).Frames;
        for(int n=only??0;n<frames.Count;n++){
            token.ThrowIfCancellationRequested();
            BitmapSource image=frames[n];
            double scale=Math.Min(1,2400d/Math.Max(image.PixelWidth,image.PixelHeight));
            if(scale<1)image=new TransformedBitmap(image,new System.Windows.Media.ScaleTransform(scale,scale));
            image=new FormatConvertedBitmap(image,System.Windows.Media.PixelFormats.Bgra32,null,0);
            using var raw=new SKBitmap(image.PixelWidth,image.PixelHeight,SKColorType.Bgra8888,SKAlphaType.Unpremul);
            image.CopyPixels(System.Windows.Int32Rect.Empty,raw.GetPixels(),raw.ByteCount,raw.RowBytes);
            var page=new SKBitmap(raw.Width,raw.Height);
            using(var c=new SKCanvas(page)){c.Clear(SKColors.White);c.DrawBitmap(raw,0,0);}
            yield return page;
            if(only.HasValue)yield break;
        }
    }
    public static BitmapSource Preview(LensHit hit,int n,LensWord[] words,bool local,CancellationToken token){
        var info=new FileInfo(hit.Path);
        if(local&&AdasaIndex.Cloud(info.Attributes))throw new IOException("نزّل الملف من OneDrive أولاً");
        if(!AdasaIndex.Unchanged(info,hit.Stamp))throw new IOException("تغيّر الملف، حدّث الفهرس");
        using var page=Images(hit.Path,n,token).First();
        using(var c=new SKCanvas(page))
        using(var paint=new SKPaint{Color=new SKColor(255,193,0,115),IsAntialias=true}){
            foreach(var w in words)c.DrawRoundRect(SKRect.Create(w.X-2,w.Y-2,w.W+4,w.H+4),4,4,paint);
        }
        using var bgra=page.Copy(SKColorType.Bgra8888);
        var image=BitmapSource.Create(page.Width,page.Height,96,96,System.Windows.Media.PixelFormats.Bgra32,null,bgra.GetPixels(),bgra.ByteCount,bgra.RowBytes);
        image.Freeze();return image;
    }
    public IEnumerable<LensPage> Read(string path,CancellationToken token){
        using var pdf=AdasaPdf.Open(path);
        int n=0;
        foreach(var bitmap in Images(path,null,token)){
            using(bitmap){
                var words=new List<LensWord>();
                var confident=new List<LensWord>();
                int line=0;
                void Recognize(SKBitmap input,SKMatrix undo,Pass pass){
                    token.ThrowIfCancellationRequested();
                    using var image=SKImage.FromBitmap(input);
                    using var png=image.Encode(SKEncodedImageFormat.Png,100);
                    using var pix=Pix.LoadFromMemory(png.ToArray());
                    bool extra=pass!=Pass.Page;
                    var reader=pass switch{Pass.Reference=>Numbers,Pass.Band=>Arabic,_=>Engine};
                    var mode=pass switch{Pass.Reference or Pass.Band=>PageSegMode.SingleLine,Pass.Page=>PageSegMode.Auto,_=>PageSegMode.SparseText};
                    using var page=reader.Process(pix,mode);
                    using var it=page.GetIterator();
                    it.Begin();line++;
                    do{
                        token.ThrowIfCancellationRequested();
                        if(it.IsAtBeginningOf(PageIteratorLevel.TextLine))line++;
                        if(!it.TryGetBoundingBox(PageIteratorLevel.Word,out var b))continue;
                        var text=it.GetText(PageIteratorLevel.Word)?.Trim();
                        if(string.IsNullOrEmpty(text))continue;
                        var key=AdasaIndex.Fold(text);
                        if(key.Length==0)continue;
                        var rect=undo.MapRect(new SKRect(b.X1,b.Y1,b.X2,b.Y2));
                        rect.Intersect(SKRect.Create(bitmap.Width,bitmap.Height));
                        if(rect.IsEmpty)continue;
                        float confidence=it.GetConfidence(PageIteratorLevel.Word);
                        if(extra){
                            bool digits=key.All(char.IsAsciiDigit);
                            if(key.Length<2 || confidence<(pass==Pass.Reference?25:35))continue;
                            if(pass==Pass.Reference && !digits)continue;
                            if(pass is Pass.Band or Pass.Tilted && !digits &&
                                (key.Length<(pass==Pass.Tilted?3:2)||key.Any(c=>c<'ء'||c>'ي')))continue;
                            if(words.Any(w=>AdasaIndex.Fold(w.Text)==key&&rect.Contains(w.X+w.W/2f,w.Y+w.H/2f)))continue;
                        }
                        var word=new LensWord(text,line,(int)rect.Left,(int)rect.Top,(int)rect.Width,(int)rect.Height,extra);
                        words.Add(word);
                        // لا تحجب القراءة الضعيفة موضعاً قد يحتوي كتابة يدوية.
                        if(confidence>=60)confident.Add(word);
                    }while(it.Next(PageIteratorLevel.Word));
                }
                Recognize(bitmap,SKMatrix.Identity,Pass.Page);
                void Retry(SKBitmap source,SKRectI region,Pass pass){
                    token.ThrowIfCancellationRequested();
                    using var crop=AdasaInk.Enlarge(source,region,out var restore,pass==Pass.Reference);
                    Recognize(crop,restore,pass);
                    if((pass==Pass.Reference || region.Bottom<=bitmap.Height*.48) &&
                        AdasaDigits.Read(crop,restore,++line) is { } candidate &&
                        !words.Any(w=>AdasaIndex.Fold(w.Text)==AdasaIndex.Fold(candidate.Text) && region.Contains(w.X+w.W/2,w.Y+w.H/2)))
                        words.Add(candidate);
                }
                var fields=AdasaInk.References(bitmap.Width,bitmap.Height,words).ToArray();
                foreach(var region in fields)
                    Retry(bitmap,region,Pass.Reference);
                using var ink=PenLayer(bitmap);
                if(ink!=null){
                    Recognize(ink,SKMatrix.Identity,Pass.Pen);
                    foreach(var band in AdasaInk.Bands(ink,confident,2,token))Retry(ink,band,Pass.Band);
                    foreach(float angle in new[]{-12f,-32f,-43f}){
                        token.ThrowIfCancellationRequested();
                        var rotate=SKMatrix.CreateRotationDegrees(angle);
                        var bounds=rotate.MapRect(SKRect.Create(ink.Width,ink.Height));
                        var matrix=SKMatrix.Concat(SKMatrix.CreateTranslation(-bounds.Left,-bounds.Top),rotate);
                        if(!matrix.TryInvert(out var undo))continue;
                        using var tilted=new SKBitmap((int)Math.Ceiling(bounds.Width),(int)Math.Ceiling(bounds.Height),SKColorType.Gray8,SKAlphaType.Opaque);
                        using(var canvas=new SKCanvas(tilted)){
                            canvas.Clear(SKColors.White);canvas.SetMatrix(matrix);
                            using var paint=new SKPaint{FilterQuality=SKFilterQuality.Medium};
                            canvas.DrawBitmap(ink,0,0,paint);
                        }
                        Recognize(tilted,undo,Pass.Tilted);
                    }
                }
                foreach(var band in AdasaInk.Bands(bitmap,confident,1,token))Retry(bitmap,band,Pass.Band);
                var embedded=AdasaPdf.Extract(pdf,n,bitmap.Width,bitmap.Height,token);
                if(embedded.Count>0){
                    var keys=words.ToLookup(w=>AdasaIndex.Fold(w.Text));
                    words.AddRange(embedded.Where(w=>!keys[AdasaIndex.Fold(w.Text)].Any(prior=>
                        Math.Abs(prior.X+prior.W/2-w.X-w.W/2)<Math.Max(w.W,prior.W)/2 &&
                        Math.Abs(prior.Y+prior.H/2-w.Y-w.H/2)<Math.Max(w.H,prior.H)/2)));
                }
                // نضيف الاحتمال في سطر مستقل بعد اكتمال القراءة الأصلية والنص المضمّن.
                foreach(var field in fields){
                    token.ThrowIfCancellationRequested();
                    bool Inside(LensWord w)=>field.Contains(w.X+w.W/2,w.Y+w.H/2);
                    // نحمي النص المطبوع، ولا نعتبر شظايا الأرقام الضعيفة قراءة كاملة.
                    bool Printed(LensWord w){
                        if(w.Possible || !Inside(w))return false;
                        var key=AdasaIndex.Fold(w.Text);
                        if(key.Length<2)return false;
                        bool reliable=confident.Contains(w);
                        if(key.All(char.IsAsciiDigit))return reliable || key.Length>=3;
                        return key.All(char.IsLetter) && key.Length>=5;
                    }
                    if(embedded.Any(Inside) || words.Any(Printed))continue;
                    bool protectText=words.Any(w=>!w.Possible && Inside(w) && AdasaIndex.Fold(w.Text).Length>=2);
                    var candidate=AdasaHandwriting.Read(bitmap,field,++line,token,protectText);
                    if(candidate!=null && !words.Any(w=>Inside(w) && AdasaIndex.Fold(w.Text)==AdasaIndex.Fold(candidate.Text)))
                        words.Add(candidate);
                }
                yield return new(n++,words.ToArray());
            }
        }
    }
    static SKBitmap? PenLayer(SKBitmap bitmap){
        if(bitmap.BytesPerPixel!=4)return null;
        var pixels=bitmap.GetPixelSpan();
        int count=0;
        static int Delta(ReadOnlySpan<byte> p)=>Math.Max(p[0],Math.Max(p[1],p[2]))-Math.Min(p[0],Math.Min(p[1],p[2]));
        for(int i=0;i+3<pixels.Length;i+=64)if(Delta(pixels[i..])>19)count++;
        if(count<=12||count>=bitmap.Width*bitmap.Height/320)return null;
        var layer=new SKBitmap(bitmap.Width,bitmap.Height,SKColorType.Gray8,SKAlphaType.Opaque);
        var values=new byte[layer.ByteCount];
        for(int y=0;y<bitmap.Height;y++)
            for(int x=0;x<bitmap.Width;x++)
                values[y*layer.RowBytes+x]=(byte)Math.Clamp(255-9*(Delta(pixels[(y*bitmap.RowBytes+4*x)..])-10),0,255);
        System.Runtime.InteropServices.Marshal.Copy(values,0,layer.GetPixels(),values.Length);
        return layer;
    }
}
