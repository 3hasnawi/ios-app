using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Media.Animation;

namespace AnbarPayroll.Desktop;

internal sealed class DataLoadingState : StackPanel
{
    public DataLoadingState(string message="جارٍ إعداد البيانات…")
    {
        HorizontalAlignment=HorizontalAlignment.Center;
        VerticalAlignment=VerticalAlignment.Center;
        IsHitTestVisible=false;
        var rotation=new RotateTransform();
        var ring=new ProgressBar{Width=32,Height=32,FlowDirection=FlowDirection.LeftToRight,
            RenderTransformOrigin=new Point(.5,.5),RenderTransform=rotation};
        ring.SetResourceReference(StyleProperty,"DataLoadingRing");
        AutomationProperties.SetName(ring,message);
        var caption=new TextBlock{Text=message,Margin=new Thickness(0,8,0,0),TextAlignment=TextAlignment.Center,
            TextWrapping=TextWrapping.Wrap,FontWeight=FontWeights.Normal};
        caption.SetResourceReference(TextBlock.FontSizeProperty,Appearance.FontKey(12));
        caption.SetResourceReference(TextBlock.ForegroundProperty,"DeskDim");
        Children.Add(ring);Children.Add(caption);
        IsVisibleChanged+=(_,_)=>{
            ring.IsIndeterminate=IsVisible;
            rotation.BeginAnimation(RotateTransform.AngleProperty,IsVisible && InterfaceMotion.Enabled
                ? new DoubleAnimation(0,360,TimeSpan.FromSeconds(1.4)){RepeatBehavior=RepeatBehavior.Forever}
                : null);
        };
    }
}
