using SkiaSharp;

namespace AnbarPayroll.Desktop;

// مقارنة محلية لأشكال الأرقام المشرقية المتباعدة داخل حقل العدد فقط.
internal static class AdasaDigits
{
    const int Side=20;
    static readonly (char Digit,int[] Points)[] Shapes=[
        ('١',[2,0, 5,10, 6,20]),('١',[3,0, 3,20]),
        ('٢',[6,20, 0,0, 4,8, 8,7, 12,4, 12,0]),
        ('٢',[5,20, 0,0, 2,6, 8,6, 11,3, 11,0]),
        ('٢',[5,20, 1,2, 4,6, 10,4, 12,0]),
        ('٣',[4,20, 0,0, 2,5, 6,5, 8,0, 8,5, 12,5, 15,0]),
        ('٤',[10,0, 1,6, 8,10, 0,15, 10,20]),
        ('٥',[6,0, 1,6, 0,12, 4,16, 10,16, 13,12, 12,6, 6,0]),
        ('٦',[0,0, 10,1, 12,20]),
        ('٧',[0,0, 7,20, 14,0]),
        ('٨',[0,20, 7,0, 14,20]),
        ('٩',[11,20, 9,4, 6,0, 1,2, 0,7, 4,10, 10,8])
    ];
    static readonly (char Digit,int[] Ink)[] Samples=Shapes.Select(s=>(s.Digit,Draw(s.Points))).ToArray();
    static int[] Draw(int[] points){
        var dots=new HashSet<int>();
        for(int i=2;i<points.Length;i+=2)
            for(int k=0;k<=Side;k++){
                int x=(points[i-2]*(Side-k)+points[i]*k)/Side;
                int y=(points[i-1]*(Side-k)+points[i+1]*k)/Side;
                dots.Add(y*64+x);
            }
        return Normalize(dots.Select(v=>(v%64,v/64)));
    }
    static int[] Normalize(IEnumerable<(int X,int Y)> input){
        var pts=input.ToArray();
        int x=pts.Min(p=>p.X),y=pts.Min(p=>p.Y);
        double scale=Side/(double)Math.Max(1,Math.Max(pts.Max(p=>p.X)-x,pts.Max(p=>p.Y)-y));
        return pts.Select(p=>(int)Math.Round((p.Y-y)*scale)*32+(int)Math.Round((p.X-x)*scale)).Distinct().ToArray();
    }
    static double Distance(int[] a,int[] b){
        int total=0;
        foreach(int v in a){
            int nearest=100;
            foreach(int u in b){
                int dx=v%32-u%32,dy=v/32-u/32;
                nearest=Math.Min(nearest,dx*dx+dy*dy);
                if(nearest==0)break;
            }
            total+=nearest;
        }
        return total/(double)a.Length;
    }
    static char Match(List<(int X,int Y)> points){
        var ink=Normalize(points);
        var candidates=Samples.Select(s=>(s.Digit,Score:Distance(ink,s.Ink)+Distance(s.Ink,ink)))
            .OrderBy(s=>s.Score).ToArray();
        var best=candidates[0];
        if(best.Score>5 || candidates.First(c=>c.Digit!=best.Digit).Score<best.Score+1.2)return '?';
        return best.Digit;
    }
    internal static LensWord? Read(SKBitmap gray,SKMatrix undo,int line){
        var data=gray.GetPixelSpan();
        int width=gray.Width,height=gray.Height;
        var parts=new List<SKRectI>();
        int start=-1,top=height,bottom=0;
        for(int x=0;x<=width;x++){
            bool ink=false;
            if(x<width)for(int y=0;y<height;y++){
                if(data[y*gray.RowBytes+x]>=145)continue;
                top=Math.Min(top,y);bottom=Math.Max(bottom,y);ink=true;
            }
            if(ink){if(start<0)start=x;continue;}
            if(start<0)continue;
            if(x-start>=2&&bottom-top>=2)parts.Add(new(start,top,x,bottom+1));
            start=-1;top=height;bottom=0;
        }
        if(parts.Count is <2 or >12)return null;
        int h=parts.Max(r=>r.Height);
        if(h<14||h<height*.16)return null;
        var digits=new List<char>();
        foreach(var r in parts){
            if(r.Width>h*1.1 || r.Height<h*.42 && (r.Height>h*.27||r.Width>h*.27))return null;
            if(digits.Count>0 && r.Left-parts[digits.Count-1].Right>h*.85)return null;
            if(r.Height<h*.27){digits.Add('٠');continue;}
            var dots=new List<(int,int)>();
            for(int y=r.Top;y<r.Bottom;y++)
                for(int x=r.Left;x<r.Right;x++)if(data[y*gray.RowBytes+x]<145)dots.Add((x,y));
            char digit=Match(dots);
            if(digit=='?')return null;
            digits.Add(digit);
        }
        // نرفض الخطوط العمودية وحدها كي لا تتحول حدود الجداول إلى أرقام.
        if(digits.All(c=>c is '٠' or '١'))return null;
        var box=undo.MapRect(new SKRect(parts[0].Left,parts.Min(r=>r.Top),parts[^1].Right,parts.Max(r=>r.Bottom)));
        return new(new string(digits.ToArray()),line,(int)box.Left,(int)box.Top,(int)box.Width,(int)box.Height,true);
    }
}
