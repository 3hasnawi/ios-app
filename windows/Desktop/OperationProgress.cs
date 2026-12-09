using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Media.Animation;
using System.Windows.Threading;

namespace AnbarPayroll.Desktop;

public partial class MainWindow
{
    internal enum ActivityKind { Save, Import, Upload, Download, UpdateDownload, Sync, Execute }

    internal sealed class DeskActivity(MainWindow host,ActivityKind kind,string label):IDisposable
    {
        public ActivityKind Kind {get;}=kind;
        public string Label {get;private set;}=label;
        public double? Fraction {get;private set;}
        public int? Percent => Fraction is double f ? (f>=1 ? 100 : Math.Min(99,(int)(100*(decimal)f))) : null;
        public bool ShowsInTray => Kind is ActivityKind.Upload or ActivityKind.Download or ActivityKind.UpdateDownload or ActivityKind.Sync;

        public void Report(string label,double? fraction=null)
        {
            Label=label;
            Fraction=fraction.HasValue?Math.Clamp(fraction.Value,0,1):null;
            if(host.activities.LastOrDefault()==this)host.DrawActivity();
            if(ShowsInTray)NotifyTrayChanged();
        }

        // An exception leaving the scope must never display a success mark.
        public bool? Succeeded {get;private set;}=false;
        public void Complete()=>Succeeded=true;
        public void Cancel()=>Succeeded=null;
        public void Dispose()=>host.EndActivity(this);
    }

    internal static event Action? TrayActivityChanged;
    static void NotifyTrayChanged() => TrayActivityChanged?.Invoke();

    readonly List<DeskActivity> activities=[];
    internal (ActivityKind Kind,int? Percent)? TrayActivity {
        get {
            var activity=activities.LastOrDefault(a=>a.Kind is ActivityKind.Upload or ActivityKind.Download or ActivityKind.UpdateDownload)
                ?? activities.LastOrDefault(a=>a.Kind==ActivityKind.Sync);
            return activity==null ? null : (activity.Kind,activity.Percent);
        }
    }
    (ActivityKind? Kind,int? Percent,bool? Succeeded)? ringState;
    (ActivityKind Kind,bool Succeeded)? activityResult;
    readonly DispatcherTimer activityResultTimer=new(){Interval=TimeSpan.FromSeconds(3)};

    void HideActivityResult(object? sender,EventArgs e)
    {
        activityResultTimer.Stop();
        activityResult=null;
        DrawActivity();
    }

    void EndActivity(DeskActivity activity)
    {
        if(!activities.Remove(activity))return;
        if(activity.ShowsInTray)NotifyTrayChanged();
        if(activity.Succeeded==false || (activities.Count==0 && activityResult==null && activity.Succeeded==true))
            activityResult=(activity.Kind,activity.Succeeded.Value);
        if(activities.Count==0 && activityResult!=null)activityResultTimer.Start();
        DrawActivity();
    }

    internal DeskActivity BeginActivity(ActivityKind kind,string label)
    {
        var activity=new DeskActivity(this,kind,label);
        if(activities.Count==0){
            activityResultTimer.Stop();
            activityResult=null;
        }
        activities.Add(activity);
        if(activity.ShowsInTray)NotifyTrayChanged();
        DrawActivity();
        return activity;
    }

    async Task<T> InspectImport<T>(Func<T> read)
    {
        using var activity=BeginActivity(ActivityKind.Import,"جارٍ فحص ملف الاستيراد…");
        try{
            var result=await Task.Run(read);
            activity.Cancel(); // The file has only been inspected. Import still needs confirmation.
            return result;
        }catch(OperationCanceledException){activity.Cancel();throw;}
    }

    void DrawActivity()
    {
        var current=activities.LastOrDefault();
        bool active=current!=null;
        var result=active?null:activityResult;
        var kind=current?.Kind??result?.Kind;
        bool visible=kind.HasValue;
        string operation=kind switch{
            ActivityKind.Save=>"حفظ", ActivityKind.Import=>"استيراد", ActivityKind.Upload=>"رفع نسخة",
            ActivityKind.Download=>"تنزيل نسخة", ActivityKind.UpdateDownload=>"تحديث", ActivityKind.Sync=>"مزامنة", ActivityKind.Execute=>"تنفيذ", _=>""
        };
        string label=current?.Label??(result is {} finished?operation+(finished.Succeeded?" · اكتملت العملية":" · تعذّرت العملية"):"لا توجد عملية جارية");
        SyncTransferIndicator.Visibility=visible?Visibility.Visible:Visibility.Collapsed;
        StatusBand.Visibility=visible?Visibility.Collapsed:Visibility.Visible;
        int? percent=current?.Percent;
        SyncPercent.Text=active ? (percent.HasValue?$"{percent}%":"…") : "";
        string description=percent.HasValue?label+" · "+SyncPercent.Text:label;
        SyncTransferIndicator.ToolTip=description;
        AutomationProperties.SetItemStatus(SyncTransferIndicator,description);
        var state=(kind,percent,result?.Succeeded);
        if(ringState==state)return;
        ringState=state;
        SyncTransferRotation.BeginAnimation(RotateTransform.AngleProperty,null);
        SyncArc.BeginAnimation(OpacityProperty,null);
        ActivityCaption.Text=operation;
        SyncPercent.SetResourceReference(TextBlock.ForegroundProperty,result?.Succeeded switch{
            true=>reportOwner==null?"DeskRailResultSuccess":"DeskActivitySuccess",
            false=>reportOwner==null?"DeskRailResultFailure":"DeskActivityFailure",
            _=>reportOwner==null?"DeskBrandSecondaryText":"DeskDim"
        });
        ActivityResultMark.Text=result?.Succeeded switch{true=>FluentIcons.Checkmark,false=>FluentIcons.Dismiss,_=>""};
        double center=ActivityDial.Width/2, radius=center-SyncArc.StrokeThickness/2;
        if(current==null){
            SyncArc.Data=result.HasValue?new EllipseGeometry(new Point(center,center),radius,radius):null;
            return;
        }
        if(percent==0){SyncArc.Data=null;return;}
        if(percent==100){SyncArc.Data=new EllipseGeometry(new Point(center,center),radius,radius);return;}
        double fraction=(percent??28)/100d;
        bool reverse=current.Kind is ActivityKind.Download or ActivityKind.UpdateDownload;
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
