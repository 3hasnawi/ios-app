using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;

namespace AnbarPayroll.Desktop;

// تُحسب المحاذاة من حدود رسم Fluent، بما فيها الرموز ذات الهوامش غير المتساوية في الخط.
public sealed class CenteredIcon : Control
{
    const double DesignSize=100;
    static readonly Dictionary<(FontFamily Family,int Symbol),Geometry> outlines=new();
    public static readonly DependencyProperty TextProperty=DependencyProperty.Register(nameof(Text),typeof(string),
        typeof(CenteredIcon),new FrameworkPropertyMetadata("",FrameworkPropertyMetadataOptions.AffectsRender));
    public string Text {get=>(string)GetValue(TextProperty);set=>SetValue(TextProperty,value);}

    protected override Size MeasureOverride(Size constraint)=>new(FontSize,FontSize);

    protected override void OnPropertyChanged(DependencyPropertyChangedEventArgs e)
    {
        base.OnPropertyChanged(e);
        if(e.Property==FontFamilyProperty || e.Property==ForegroundProperty || e.Property==FontSizeProperty)InvalidateVisual();
    }

    protected override void OnRender(DrawingContext context)
    {
        if(string.IsNullOrEmpty(Text) || !System.Text.Rune.TryGetRuneAt(Text,0,out var rune))return;
        int symbol=rune.Value;
        var key=(FontFamily,symbol);
        if(!outlines.TryGetValue(key,out var outline)){
            var typeface=new Typeface(FontFamily,FontStyles.Normal,FontWeights.Normal,FontStretches.Normal);
            if(!typeface.TryGetGlyphTypeface(out var face) || !face.CharacterToGlyphMap.TryGetValue(symbol,out var index))return;
            outline=face.GetGlyphOutline(index,DesignSize,DesignSize);
            outline.Freeze();outlines.Add(key,outline);
        }
        var bounds=outline.Bounds;
        if(bounds.IsEmpty || bounds.Width==0 || bounds.Height==0)return;
        double scale=Math.Min(FontSize/DesignSize,Math.Min(RenderSize.Width/bounds.Width,RenderSize.Height/bounds.Height));
        double x=(RenderSize.Width-scale*bounds.Width)/2-scale*bounds.X;
        double y=(RenderSize.Height-scale*bounds.Height)/2-scale*bounds.Y;
        context.PushTransform(new MatrixTransform(scale,0,0,scale,x,y));
        context.DrawGeometry(Foreground,null,outline);
        context.Pop();
    }
}
