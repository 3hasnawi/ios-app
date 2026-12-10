using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Media.Animation;
using System.Windows.Shapes;

namespace AnbarPayroll.Desktop;

internal sealed class AppLockScreen : Window
{
    readonly PasswordBox pin=new(){MaxLength=4,Width=150,Height=42,Opacity=0,FlowDirection=FlowDirection.LeftToRight};
    readonly Ellipse[] digits=new Ellipse[4];
    readonly TextBlock title=new(){Text="محاسبي مقفل",FontSize=26,FontWeight=FontWeights.SemiBold,HorizontalAlignment=HorizontalAlignment.Center};
    readonly TextBlock hint=new(){TextAlignment=TextAlignment.Center,TextWrapping=TextWrapping.Wrap,Margin=new Thickness(8,5,8,4)};
    readonly Button fingerprint=new(){Visibility=Visibility.Hidden,MinHeight=38,Background=Brushes.Transparent,BorderThickness=new Thickness(0)};
    readonly Grid symbol=new(){Width=76,Height=76,FlowDirection=FlowDirection.LeftToRight,Margin=new Thickness(0,0,0,12)};
    readonly Path face,check;
    readonly Grid entry=new(){Height=44,Width=150};
    readonly Func<string,string?> validate;
    readonly Func<bool> allowed;
    readonly Func<Task<bool>> available;
    readonly Func<CancellationToken,Task<bool>> verify;
    CancellationTokenSource? scanning;
    int attempt;
    bool finishing;

    internal AppLockScreen(Window? owner,Func<string,string?> validate,Func<bool> allowed,Func<Task<bool>> available,Func<CancellationToken,Task<bool>> verify)
    {
        (this.validate,this.allowed,this.available,this.verify)=(validate,allowed,available,verify);
        Owner=owner;Title="قفل التطبيق";FlowDirection=FlowDirection.RightToLeft;
        WindowStyle=WindowStyle.None;ResizeMode=ResizeMode.NoResize;ShowInTaskbar=owner==null;
        var rootOwner=owner;
        while(rootOwner?.Owner is {} parent)rootOwner=parent;
        Width=Math.Min(Math.Max(rootOwner?.ActualWidth??680,310),SystemParameters.VirtualScreenWidth);
        Height=Math.Min(Math.Max(rootOwner?.ActualHeight??440,300),SystemParameters.VirtualScreenHeight);
        WindowStartupLocation=WindowStartupLocation.CenterScreen;
        if(rootOwner?.IsVisible==true){
            var origin=rootOwner.PointToScreen(new Point(rootOwner.FlowDirection==FlowDirection.RightToLeft?rootOwner.ActualWidth:0,0));
            var target=PresentationSource.FromVisual(rootOwner)?.CompositionTarget;
            if(target!=null){var p=target.TransformFromDevice.Transform(origin);Left=p.X;Top=p.Y;WindowStartupLocation=WindowStartupLocation.Manual;}
        }
        var surface=new Grid();
        surface.Background=SystemColors.WindowBrush;surface.SetResourceReference(Panel.BackgroundProperty,"AppLockGlass");
        SetResourceReference(ForegroundProperty,"DeskInk");
        var center=new StackPanel{VerticalAlignment=VerticalAlignment.Center,HorizontalAlignment=HorizontalAlignment.Center,MaxWidth=300};
        Content=surface;surface.Children.Add(center);
        symbol.Children.Add(Stroke("M 28,7 H 18 Q 7,7 7,18 V 28 M 48,7 H 58 Q 69,7 69,18 V 28 M 7,48 V 58 Q 7,69 18,69 H 28 M 69,48 V 58 Q 69,69 58,69 H 48"));
        face=Stroke("M 23,28 V 33 M 52,28 V 33 M 39,27 V 40 Q 39,44 35,44 M 26,50 Q 38,60 50,50");
        check=Stroke("M 23,38 L 34,49 L 55,26");check.Visibility=Visibility.Hidden;
        symbol.Children.Add(face);symbol.Children.Add(check);center.Children.Add(symbol);center.Children.Add(title);
        hint.Text="أدخل رمز التطبيق";AutomationProperties.SetLiveSetting(hint,AutomationLiveSetting.Polite);
        center.Children.Add(hint);
        var dots=new StackPanel{Orientation=Orientation.Horizontal,FlowDirection=FlowDirection.LeftToRight,HorizontalAlignment=HorizontalAlignment.Center,VerticalAlignment=VerticalAlignment.Center};
        for(int i=0;i<4;i++){
            var dot=digits[i]=new Ellipse{Width=12,Height=12,Margin=new Thickness(7),StrokeThickness=1.6,Stroke=SystemColors.WindowTextBrush};
            dot.SetResourceReference(Shape.StrokeProperty,"DeskInk");dots.Children.Add(dot);
        }
        var focus=new Border{CornerRadius=new CornerRadius(8),BorderThickness=new Thickness(1),IsHitTestVisible=false,Visibility=Visibility.Hidden};
        focus.SetResourceReference(Border.BorderBrushProperty,"DeskDim");entry.Children.Add(focus);entry.Children.Add(dots);entry.Children.Add(pin);center.Children.Add(entry);
        AutomationProperties.SetName(pin,"رمز التطبيق من أربعة أرقام");
        pin.IsKeyboardFocusedChanged+=(_,_)=>focus.Visibility=pin.IsKeyboardFocused?Visibility.Visible:Visibility.Hidden;
        pin.PreviewTextInput+=(_,e)=>e.Handled=!AppPin.Digits(e.Text).All(char.IsAsciiDigit);
        pin.PasswordChanged+=(_,_)=>{
            string value=AppPin.Digits(pin.Password);
            for(int i=0;i<4;i++)digits[i].Fill=i<value.Length?digits[i].Stroke:Brushes.Transparent;
            if(value.Length!=4 || finishing || !allowed())return;
            StopScan();
            string? error=validate(value);
            if(error==null){_=Success();return;}
            pin.Clear();hint.Text=error;
        };
        var link=new StackPanel{Orientation=Orientation.Horizontal};
        var ink=Stroke("M 12,37 C 12,9 62,4 65,38 M 18,48 C 24,39 17,23 36,21 C 53,18 59,31 58,44 M 24,58 C 35,45 22,32 37,30 C 52,29 42,47 55,57 M 35,61 C 42,52 35,43 38,39 M 45,55 Q 48,62 54,65");
        var icon=new Viewbox{Width=22,Height=22,Child=new Canvas{Width=76,Height=76,Children={ink}},Margin=new Thickness(0,0,7,0)};
        link.Children.Add(icon);link.Children.Add(new TextBlock{Text="فتح بالبصمة",VerticalAlignment=VerticalAlignment.Center});
        fingerprint.Content=link;AutomationProperties.SetName(fingerprint,"فتح بالبصمة");
        fingerprint.Click+=async (_,_)=>await Scan();center.Children.Add(fingerprint);
        ContentRendered+=async (_,_)=>{
            pin.Focus();
            try{if(await available() && IsVisible && !finishing)fingerprint.Visibility=Visibility.Visible;}catch(Exception){/* PIN stays available. */}
        };
        Closed+=(_,_)=>{attempt++;StopScan();pin.Clear();};
    }

    Path Stroke(string geometry){
        var path=new Path{Data=Geometry.Parse(geometry),StrokeThickness=3.2,Stroke=SystemColors.WindowTextBrush,
            StrokeStartLineCap=PenLineCap.Round,StrokeEndLineCap=PenLineCap.Round,StrokeLineJoin=PenLineJoin.Round};
        path.SetResourceReference(Shape.StrokeProperty,"DeskInk");return path;
    }
    void StopScan(){scanning?.Cancel();scanning=null;fingerprint.IsEnabled=true;}
    internal void Reset(){
        attempt++;StopScan();finishing=false;pin.Clear();pin.IsEnabled=true;
        face.BeginAnimation(OpacityProperty,null);entry.Opacity=1;fingerprint.Opacity=1;
        face.Visibility=Visibility.Visible;check.Visibility=Visibility.Hidden;
        foreach(Path part in symbol.Children)part.SetResourceReference(Shape.StrokeProperty,"DeskInk");
        title.Text="محاسبي مقفل";hint.Text="أدخل رمز التطبيق";pin.Focus();
    }
    async Task Scan(){
        if(!allowed() || finishing || scanning!=null)return;
        using var job=new CancellationTokenSource(TimeSpan.FromSeconds(25));scanning=job;
        fingerprint.IsEnabled=false;hint.Text="المس قارئ البصمة";pin.Focus();
        bool matched=false;
        try{matched=await verify(job.Token);}catch(Exception){/* Cancelled, unavailable or rejected. */}
        if(scanning!=job || !IsVisible)return;
        scanning=null;fingerprint.IsEnabled=true;
        if(matched && !job.IsCancellationRequested && allowed()){await Success();return;}
        hint.Text="تعذّر التحقق بالبصمة. أدخل الرمز أو حاول مجدداً.";
    }
    async Task Success(){
        if(finishing || !allowed())return;
        finishing=true;int generation=++attempt;pin.Clear();pin.IsEnabled=false;fingerprint.IsEnabled=false;
        check.Visibility=Visibility.Visible;
        entry.Opacity=0;fingerprint.Opacity=0;
        foreach(Path part in symbol.Children)part.SetResourceReference(Shape.StrokeProperty,"SystemFillColorSuccessBrush");
        title.Text="تم الفتح";hint.Text="";
        if(SystemParameters.ClientAreaAnimation && !SystemParameters.HighContrast){
            var scale=new ScaleTransform(1,1);symbol.RenderTransformOrigin=new Point(.5,.5);symbol.RenderTransform=scale;
            var ease=new DoubleAnimation(.88,1,TimeSpan.FromMilliseconds(240)){EasingFunction=new CubicEase{EasingMode=EasingMode.EaseOut}};
            scale.BeginAnimation(ScaleTransform.ScaleXProperty,ease);scale.BeginAnimation(ScaleTransform.ScaleYProperty,ease);
            face.BeginAnimation(OpacityProperty,new DoubleAnimation(1,0,TimeSpan.FromMilliseconds(95)));
            check.StrokeDashArray=new DoubleCollection{18,18};
            check.BeginAnimation(Shape.StrokeDashOffsetProperty,new DoubleAnimation(18,0,TimeSpan.FromMilliseconds(260)));
            check.BeginAnimation(OpacityProperty,new DoubleAnimation(0,1,TimeSpan.FromMilliseconds(160)));
            await Task.Delay(420);
        }else face.Visibility=Visibility.Hidden;
        if(attempt==generation && IsVisible && allowed())DialogResult=true;
    }
}
