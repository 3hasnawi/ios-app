using System.IO;
using SkiaSharp;

namespace AnbarPayroll.Desktop;

// قارئ محلي للأرقام المشرقية المنفصلة. الفئة الأخيرة مخصصة لرفض الطباعة.
internal static class AdasaHandwriting
{
    const int Side=20, Hidden=128, Small=64, Classes=11;
    static readonly Lazy<float[]?> Weights=new(Load);
    static float[]? Load(){
        using var stream=typeof(AdasaHandwriting).Assembly.GetManifestResourceStream("Adasa.Digits");
        const int count=2*((Side*Side+1)*Hidden+(Hidden+1)*Small+(Small+1)*Classes);
        if(stream==null || stream.Length!=count*sizeof(float))return null;
        var data=new float[count];
        stream.ReadExactly(System.Runtime.InteropServices.MemoryMarshal.AsBytes(data.AsSpan()));
        return data;
    }

    static int Layer(float[] model,int offset,ReadOnlySpan<float> input,Span<float> output,bool rectify){
        int bias=offset+input.Length*output.Length;
        for(int i=0;i<output.Length;i++){
            float sum=model[bias+i];
            foreach(float x in input)sum+=x*model[offset++];
            output[i]=rectify?Math.Max(0,sum):sum;
        }
        return bias+output.Length;
    }

    static int Identify(SKBitmap mask,SKRectI box,float[] model){
        double scale=18d/Math.Max(box.Width,box.Height);
        int w=Math.Max(1,(int)Math.Round(scale*box.Width)),h=Math.Max(1,(int)Math.Round(scale*box.Height));
        Span<float> input=stackalloc float[Side*Side];
        input.Clear();
        var gray=mask.GetPixelSpan();
        // نأخذ متوسط مساحة البكسل كي لا تضيع الخطوط الرفيعة عند التصغير.
        for(int y=0;y<h;y++)for(int x=0;x<w;x++){
            double value=0;
            for(int v=0;v<4;v++)for(int u=0;u<4;u++){
                int ix=box.Left+(int)((x+(u+.5)/4)*box.Width/w);
                int iy=box.Top+(int)((y+(v+.5)/4)*box.Height/h);
                value+=255-gray[iy*mask.RowBytes+ix];
            }
            input[(y+(Side-h)/2)*Side+x+(Side-w)/2]=(float)Math.Min(1,value/(16*230));
        }
        // نجمع تقديرين، أحدهما تدرّب بإزاحات صغيرة لتقليل حساسية القص.
        Span<float> first=stackalloc float[Hidden],second=stackalloc float[Small],scores=stackalloc float[Classes],raw=stackalloc float[Classes];
        scores.Clear();
        int pos=0,previous=-1;
        for(int pass=0;pass<2;pass++){
            pos=Layer(model,pos,input,first,true);
            pos=Layer(model,pos,first,second,true);
            pos=Layer(model,pos,second,raw,false);
            int winner=0;
            for(int i=1;i<Classes;i++)if(raw[i]>raw[winner])winner=i;
            if(winner==10)return -1;
            if(pass==1 && previous!=winner && raw[winner]-raw[previous]>2 &&
                (scores[previous]-scores[winner])*2>2)return -1;
            previous=winner;
            for(int i=0;i<Classes;i++)scores[i]+=raw[i]*.5f;
        }
        int best=0;
        for(int i=1;i<Classes;i++)if(scores[i]>scores[best])best=i;
        double sum=0;
        foreach(float s in scores)sum+=Math.Exp(s-scores[best]);
        return best<10 && sum<=1/.76?best:-1;
    }

    internal static LensWord? Read(SKBitmap page,SKRectI field,int line,CancellationToken token,bool protectText=false){
        if(field.Width<12 || field.Height<12 || Weights.Value is not {} model)return null;
        using var mask=new SKBitmap(field.Width,field.Height,SKColorType.Gray8,SKAlphaType.Opaque);
        using(var canvas=new SKCanvas(mask)){
            canvas.Clear(SKColors.White);
            canvas.DrawBitmap(page,-field.Left,-field.Top);
        }
        var pixels=mask.GetPixelSpan();
        var parts=new List<SKRectI>();
        int start=-1,top=mask.Height,bottom=-1;
        for(int x=0;x<=mask.Width;x++){
            bool ink=false;
            if(x<mask.Width)for(int y=0;y<mask.Height;y++){
                if(pixels[y*mask.RowBytes+x]>=149)continue;
                ink=true;top=Math.Min(top,y);bottom=Math.Max(bottom,y);
            }
            if(ink){if(start<0)start=x;continue;}
            if(start<0)continue;
            if(x-start>=2 && bottom-top>=2)parts.Add(new(start,top,x,bottom+1));
            if(parts.Count>12)return null;
            start=-1;top=mask.Height;bottom=-1;
        }
        if(parts.Count<2)return null;
        int height=parts.Max(b=>b.Height);
        if(height<10 || height<field.Height*.15 || height>field.Height*.88)return null;
        // عند وجود كلمة معروفة نرفض الحروف المتقاربة حتى لو شابهت أشكال الأرقام.
        int gaps=parts[^1].Right-parts[0].Left-parts.Sum(b=>b.Width);
        if(gaps<(protectText ? .25 : .20)*height*(parts.Count-1))return null;
        var digits=new char[parts.Count];
        for(int i=0;i<parts.Count;i++){
            token.ThrowIfCancellationRequested();
            var b=parts[i];
            if(b.Left==0 || b.Right==mask.Width || b.Top==0 || b.Bottom==mask.Height ||
               b.Width>height*1.4 || (i>0 && b.Left-parts[i-1].Right>height*1.65))return null;
            int d=Identify(mask,b,model);
            if(d<0 || (b.Height<height*.35 && d!=0))return null;
            digits[i]=(char)('٠'+d);
        }
        if(digits.All(c=>c is '٠' or '١'))return null;
        int y0=parts.Min(b=>b.Top);
        return new(new string(digits),line,field.Left+parts[0].Left,field.Top+y0,
            parts[^1].Right-parts[0].Left,parts.Max(b=>b.Bottom)-y0,true);
    }
}
