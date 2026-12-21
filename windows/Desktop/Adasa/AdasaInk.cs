using SkiaSharp;

namespace AnbarPayroll.Desktop;

internal static class AdasaInk
{
    // موضع العدد إلى يسار العنوان في الكتب العربية، بإحداثيات الصورة من الأعلى.
    internal static IEnumerable<SKRectI> References(int width,int height,IEnumerable<LensWord> words){
        var fields=new List<SKRectI>();
        foreach(var word in words){
            if(word.Y+word.H/2>height*.48 || AdasaIndex.Fold(word.Text) is not ("العدد" or "عدد" or "الرقم" or "رقم"))continue;
            int h=Math.Max(word.H,(int)Math.Ceiling(height*.014)),mid=word.Y+word.H/2;
            var r=new SKRectI(Math.Max(0,word.X-Math.Min(14*h,width/2)),Math.Max(0,mid-h),
                Math.Min(width,word.X),Math.Min(height,mid+h*7/4));
            if(r.Width<=2*h || fields.Any(f=>f.IntersectsWith(r)))continue;
            fields.Add(r);
            if(fields.Count==2)break;
        }
        return fields;
    }

    // نبحث عن بقايا الأسطر بعد حجب النص المعروف على صورة صغيرة فقط.
    internal static IEnumerable<SKRectI> Bands(SKBitmap source,List<LensWord> known,int limit,CancellationToken token){
        float scale=Math.Min(1,640f/Math.Max(source.Width,source.Height));
        int w=(int)(source.Width*scale),h=(int)(source.Height*scale);
        if(w<24||h<24)return [];
        using var mask=new SKBitmap(w,h,SKColorType.Gray8,SKAlphaType.Opaque);
        using(var c=new SKCanvas(mask))
        using(var paint=new SKPaint{FilterQuality=SKFilterQuality.Medium,Color=SKColors.White}){
            c.DrawBitmap(source,SKRect.Create(w,h),paint);
            foreach(var s in known){
                if(AdasaIndex.Fold(s.Text).Length<2)continue;
                c.DrawRect(SKRect.Create(s.X*scale-2,s.Y*scale-2,s.W*scale+4,s.H*scale+4),paint);
            }
        }
        var bands=new List<SKRectI>();
        int top=-1,bottom=0,left=w,right=0;
        void Finish(){
            int height=bottom-top+1,width=right-left+1;
            if(top>=0 && height is >=6 and <=70 && width>=24 && width>height*1.25)
                bands.Add(new(Math.Max(0,(int)((left-7)/scale)),Math.Max(0,(int)((top-8)/scale)),
                    Math.Min(source.Width,(int)Math.Ceiling((right+8)/scale)),Math.Min(source.Height,(int)Math.Ceiling((bottom+9)/scale))));
            top=-1;left=w;right=0;
        }
        var pixels=mask.GetPixelSpan();
        for(int y=2;y<h-2;y++){
            token.ThrowIfCancellationRequested();
            if(top>=0 && y>bottom+4)Finish();
            int first=w,last=0,n=0;
            for(int x=2;x<w-2;x++)if(pixels[y*mask.RowBytes+x]<190){first=Math.Min(x,first);last=x;n++;}
            if(n<2||n>=w/2)continue;
            if(top<0)top=y;
            bottom=y;left=Math.Min(left,first);right=Math.Max(right,last);
        }
        Finish();
        return bands.OrderByDescending(b=>b.Width).Take(limit);
    }

    internal static SKBitmap Enlarge(SKBitmap source,SKRectI box,out SKMatrix undo,bool reference=true){
        float scale=Math.Min(reference?3:2,1700f/box.Width);
        scale=Math.Min(scale,600f/box.Height);
        int w=Math.Max(1,(int)(box.Width*scale)),h=Math.Max(1,(int)(box.Height*scale));
        var crop=new SKBitmap(w,h,SKColorType.Gray8,SKAlphaType.Opaque);
        using(var canvas=new SKCanvas(crop))
        using(var contrast=SKColorFilter.CreateColorMatrix(new float[]{
            2,0,0,0,-190f/255, 0,2,0,0,-190f/255, 0,0,2,0,-190f/255, 0,0,0,1,0}))
        using(var paint=new SKPaint{FilterQuality=SKFilterQuality.High,ColorFilter=reference?contrast:null})
            canvas.DrawBitmap(source,box,SKRect.Create(w,h),paint);
        undo=SKMatrix.CreateScaleTranslation((float)box.Width/w,(float)box.Height/h,box.Left,box.Top);
        return crop;
    }
}
