using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Media.Animation;

namespace AnbarPayroll.Desktop;

public partial class MainWindow
{
    enum ActivityKind { Save, Import, Upload, Download, Sync, Execute }

    sealed class DeskActivity(MainWindow host,ActivityKind kind,string label):IDisposable
    {
        public ActivityKind Kind {get;}=kind;
        public string Label {get;private set;}=label;
        public double? Fraction {get;private set;}

        public void Report(string label,double? fraction=null)
        {
            Label=label;
            Fraction=fraction.HasValue?Math.Clamp(fraction.Value,0,1):null;
            if(host.activities.LastOrDefault()==this)host.DrawActivity();
        }

        public void Dispose()
        {
            if(host.activities.Remove(this))host.DrawActivity();
        }
    }

    readonly List<DeskActivity> activities=[];
    (ActivityKind? Kind,int? Percent)? ringState;
    DeskActivity BeginActivity(ActivityKind kind,string label)
    {
        var activity=new DeskActivity(this,kind,label);
        activities.Add(activity);
        DrawActivity();
        return activity;
    }

    async Task<T> InspectImport<T>(Func<T> read)
    {
        using var activity=BeginActivity(ActivityKind.Import,"جارٍ فحص ملف الاستيراد…");
        return await Task.Run(read);
    }

    void DrawActivity()
    {
        var current=activities.LastOrDefault();
        bool active=current!=null;
        string label=current?.Label??"لا توجد عملية جارية";
        SyncTransferIndicator.Visibility=active?Visibility.Visible:Visibility.Collapsed;
        StatusBand.Visibility=active?Visibility.Collapsed:Visibility.Visible;
        int? percent=null;
        if(current?.Fraction is double f)percent=f>=1?100:Math.Min(99,(int)(100*(decimal)f));
        SyncPercent.Text=active ? (percent.HasValue?$"{percent}%":"…") : "";
        string description=active && percent.HasValue?label+" · "+SyncPercent.Text:label;
        SyncTransferIndicator.ToolTip=description;
        AutomationProperties.SetItemStatus(SyncTransferIndicator,description);
        var state=(current?.Kind,percent);
        if(ringState==state)return;
        ringState=state;
        SyncTransferRotation.BeginAnimation(RotateTransform.AngleProperty,null);
        SyncArc.BeginAnimation(OpacityProperty,null);
        if(current==null){
            ActivityCaption.Text="";
            SyncArc.Data=null;
            return;
        }
        ActivityCaption.Text=current.Kind switch{
            ActivityKind.Save=>"حفظ", ActivityKind.Import=>"استيراد", ActivityKind.Upload=>"رفع نسخة",
            ActivityKind.Download=>"تنزيل نسخة", ActivityKind.Sync=>"مزامنة", _=>"تنفيذ"
        };
        SyncPercent.SetResourceReference(TextBlock.ForegroundProperty,"DeskActivity"+current.Kind);
        double center=ActivityDial.Width/2, radius=center-SyncArc.StrokeThickness/2;
        if(percent==0){SyncArc.Data=null;return;}
        if(percent==100){SyncArc.Data=new EllipseGeometry(new Point(center,center),radius,radius);return;}
        double fraction=(percent??28)/100d;
        bool reverse=current.Kind==ActivityKind.Download;
        double angle=2*Math.PI*fraction*(reverse?-1:1);
        var arc=new StreamGeometry();
        using(var path=arc.Open()){
            path.BeginFigure(new Point(center,center-radius),false,false);
            path.ArcTo(new Point(center+radius*Math.Sin(angle),center-radius*Math.Cos(angle)),
                new Size(radius,radius),0,fraction>.5,reverse?SweepDirection.Counterclockwise:SweepDirection.Clockwise,true,false);
        }
        arc.Freeze();SyncArc.Data=arc;
        if(percent.HasValue || !InterfaceMotion.Enabled)return;
        if(current.Kind is ActivityKind.Execute or ActivityKind.Save){
            SyncArc.BeginAnimation(OpacityProperty,new DoubleAnimation(.35,1,TimeSpan.FromSeconds(.7)){AutoReverse=true,RepeatBehavior=RepeatBehavior.Forever});
        }else{
            var rotation=new DoubleAnimation(0,reverse?-360:360,TimeSpan.FromSeconds(current.Kind==ActivityKind.Sync?1.2:1.6)){RepeatBehavior=RepeatBehavior.Forever};
            if(current.Kind==ActivityKind.Import)rotation.EasingFunction=new SineEase{EasingMode=EasingMode.EaseInOut};
            SyncTransferRotation.BeginAnimation(RotateTransform.AngleProperty,rotation);
        }
    }
}
