using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Interop;
using System.Windows.Threading;
using Microsoft.Win32;
using Windows.Security.Credentials.UI;

namespace AnbarPayroll.Desktop;

internal sealed class DeviceLock
{
    internal static readonly int[] Delays=[-1,0,60,300,900];
    LockSettings settings;
    internal int Delay=>settings.Delay;
    readonly Dictionary<Window,(UIElement Body,Visibility Visibility,string Title)> covered=[];
    readonly Action<LockSettings> save;
    readonly Func<Window,Task<bool>> verifyLegacy;
    Window? gate;
    Action? resetFields;
    bool foreground,running,forced,sessionLocked;
    long? leftAt;
    int session;
    HwndSource? listener;
    const int SessionChange=0x02B1,Lock=7,Unlock=8;
    [DllImport("wtsapi32.dll")] static extern bool WTSRegisterSessionNotification(IntPtr window,int flags);
    [DllImport("wtsapi32.dll")] static extern bool WTSUnRegisterSessionNotification(IntPtr window);

    internal bool SyncLocked=>gate!=null || leftAt.HasValue || (sessionLocked && Delay>=0);
    public DeviceLock():this(LockSettings.Read(),s=>s.Save(),VerifyLegacy){}
    internal DeviceLock(LockSettings settings,Action<LockSettings> save,Func<Window,Task<bool>> verifyLegacy)
        =>(this.settings,this.save,this.verifyLegacy)=(settings,save,verifyLegacy);

    static async Task<bool> VerifyLegacy(Window owner){
        if(!OperatingSystem.IsWindowsVersionAtLeast(10,0,22000))return false;
        return await UserConsentVerifierInterop.RequestVerificationForWindowAsync(new WindowInteropHelper(owner).EnsureHandle(),
            "تحقّق مرة واحدة لنقل القفل السابق إلى رمز PIN خاص بالتطبيق.")==UserConsentVerificationResult.Verified;
    }
    void Store(LockSettings next){save(next);settings=next;}

    public bool Start(){
        var app=Application.Current;
        listener=new HwndSource(new HwndSourceParameters("AnbarPayroll.Session"){Width=0,Height=0,WindowStyle=0});
        listener.AddHook(SessionMessage);
        bool registered=WTSRegisterSessionNotification(listener.Handle,0); // NOTIFY_FOR_THIS_SESSION
        if(!registered)SystemEvents.SessionSwitch+=SessionChanged;
        void Stop(){
            if(registered)WTSUnRegisterSessionNotification(listener.Handle);
            else SystemEvents.SessionSwitch-=SessionChanged;
            listener.Dispose();
        }
        if(Delay>=0 && !Prompt(null,Delay)){Stop();return false;}
        app.Exit+=(_,_)=>Stop();
        foreground=true;running=true;
        app.Deactivated+=(_,_)=>LeftApplication();
        app.Activated+=(_,_)=>ReturnedToApplication();
        EventManager.RegisterClassHandler(typeof(Window),FrameworkElement.LoadedEvent,new RoutedEventHandler((sender,e)=>{
            if(sender is Window w && ReferenceEquals(w,e.OriginalSource) && leftAt.HasValue)Cover(w);
        }));
        return true;
    }

    IntPtr SessionMessage(IntPtr hwnd,int msg,IntPtr reason,IntPtr data,ref bool handled){
        if(msg==SessionChange && reason.ToInt32() is Lock or Unlock)SessionTransition(reason.ToInt32()==Lock);
        return IntPtr.Zero;
    }
    void SessionChanged(object sender,SessionSwitchEventArgs e){
        if(e.Reason is SessionSwitchReason.SessionLock or SessionSwitchReason.SessionUnlock)
            Application.Current?.Dispatcher.InvokeAsync(()=>SessionTransition(e.Reason==SessionSwitchReason.SessionLock),DispatcherPriority.Send);
    }
    internal void SessionTransition(bool locked){
        session++;sessionLocked=locked;
        resetFields?.Invoke();
        if(Delay<0)return;
        forced=true;Conceal();
        if(!locked){
            foreground=foreground || Application.Current.Windows.OfType<Window>().Any(w=>w.IsActive);
            ResumeSoon();
        }
    }
    internal void LeftApplication(){foreground=false;if(Delay>=0)Conceal();}
    internal void ReturnedToApplication(){foreground=true;ResumeSoon();}
    void Cover(Window window){
        if(window==gate || covered.ContainsKey(window) || window.Content is not UIElement body)return;
        covered.Add(window,(body,body.Visibility,window.Title));
        body.SetCurrentValue(UIElement.VisibilityProperty,Visibility.Hidden);
        window.SetCurrentValue(Window.TitleProperty,"تطبيق الرواتب مقفل");
    }
    void Conceal(){
        leftAt??=Stopwatch.GetTimestamp();
        foreach(Window w in Application.Current.Windows)Cover(w);
    }
    void Reveal(){
        foreach(var (window,saved) in covered){
            saved.Body.SetCurrentValue(UIElement.VisibilityProperty,saved.Visibility);
            window.SetCurrentValue(Window.TitleProperty,saved.Title);
        }
        covered.Clear();leftAt=null;
    }
    void ResumeSoon(){
        if(running && leftAt.HasValue && !sessionLocked)
            Application.Current.Dispatcher.InvokeAsync(Resume,DispatcherPriority.Input);
    }
    void Resume(){
        if(!foreground || sessionLocked || gate!=null || leftAt is not {} since)return;
        if(Delay>=0 && (forced || Stopwatch.GetElapsedTime(since)>=TimeSpan.FromSeconds(Delay))){
            var windows=Application.Current.Windows.OfType<Window>();
            var owner=windows.FirstOrDefault(w=>w.IsActive && w.IsEnabled)??windows.LastOrDefault(w=>w.IsVisible && w.IsEnabled);
            if(owner==null)return;
            if(!Prompt(owner,Delay)){Application.Current.Shutdown();return;}
        }
        if(!sessionLocked && foreground){forced=false;Reveal();}
    }

    public bool Change(Window owner,int seconds,bool replace=false){
        if(!Delays.Contains(seconds))throw new ArgumentOutOfRangeException(nameof(seconds));
        if(SyncLocked)return false;
        bool ok=Prompt(owner,seconds,replace);
        if(ok && !sessionLocked && foreground){forced=false;Reveal();}
        ResumeSoon();
        return ok;
    }

    internal bool IsPrompt(Window window) => window == gate;

    bool Prompt(Window? owner,int seconds,bool replace=false){
        bool legacy=Delay>=0 && settings.Pin==null;
        bool enrolling=Delay<0 || replace || legacy;
        bool existing=settings.Pin!=null;
        var panel=new StackPanel{Margin=new Thickness(22)};
        var dialog=new Window{Owner=owner,Title="قفل التطبيق",Content=new ScrollViewer{Content=panel,VerticalScrollBarVisibility=ScrollBarVisibility.Auto},FlowDirection=FlowDirection.RightToLeft,
            Width=364,SizeToContent=SizeToContent.Height,MinWidth=285,MinHeight=180,ShowInTaskbar=owner==null,
            WindowStartupLocation=owner==null?WindowStartupLocation.CenterScreen:WindowStartupLocation.CenterOwner};
        string heading=enrolling?"تعيين رمز التطبيق":seconds==Delay?"تطبيق الرواتب مقفل":"تأكيد تغيير إعداد القفل";
        panel.Children.Add(new TextBlock{Text=heading,FontSize=20,FontWeight=FontWeights.SemiBold});
        PasswordBox Field(string label){
            panel.Children.Add(new TextBlock{Text=label,Margin=new Thickness(0,12,0,3)});
            var box=new PasswordBox{MaxLength=12,MinHeight=34,FlowDirection=FlowDirection.LeftToRight,
                HorizontalContentAlignment=HorizontalAlignment.Center,VerticalContentAlignment=VerticalAlignment.Center};
            System.Windows.Automation.AutomationProperties.SetName(box,label);
            panel.Children.Add(box);return box;
        }
        var current=existing?Field("رمز التطبيق PIN"):null;
        var next=enrolling?Field("الرمز الجديد (6 إلى 12 رقماً)"):null;
        var repeat=enrolling?Field("تأكيد الرمز الجديد"):null;
        var message=new TextBlock{Text=legacy?"قفل Windows Hello مفعّل. أكّد هويتك مرة واحدة لاعتماد الرمز الجديد.":"",
            TextWrapping=TextWrapping.Wrap,Margin=new Thickness(0,7,0,7)};
        var submit=new Button{Content=enrolling?"حفظ الرمز":seconds==Delay?"فتح التطبيق":"تأكيد",IsDefault=true,MinHeight=36};
        panel.Children.Add(message);panel.Children.Add(submit);
        bool approved=false;
        void Clear(){current?.Clear();next?.Clear();repeat?.Clear();}
        gate=dialog;
        resetFields=()=>{Clear();message.Text="أدخل الرمز بعد العودة إلى جلسة ويندوز.";};
        dialog.ContentRendered+=(_,_)=>{(current??next)?.Focus();};
        submit.Click+=async (_,_)=>{
            if(sessionLocked || !submit.IsEnabled)return;
            submit.IsEnabled=false;
            try {
                int started=session;
                if(existing){
                    var pin=settings.Pin!;
                    long now=DateTimeOffset.UtcNow.ToUnixTimeSeconds();
                    if(pin.RetryAfter>now){message.Text=$"أعد المحاولة بعد {pin.RetryAfter-now} ثانية.";return;}
                    if(!pin.Matches(AppPin.Digits(current!.Password))){
                        Store(settings with{Pin=pin.Rejected(now)});current.Clear();current.Focus();message.Text="رمز التطبيق غير صحيح.";return;
                    }
                }
                var credential=settings.Pin;
                if(enrolling){
                    var digits=AppPin.Digits(next!.Password);
                    if(!AppPin.Valid(digits)){message.Text="أدخل رمزاً من 6 إلى 12 رقماً.";return;}
                    if(digits!=AppPin.Digits(repeat!.Password)){message.Text="تأكيد الرمز غير مطابق.";repeat.Clear();return;}
                    if(legacy && !await verifyLegacy(dialog)){message.Text="يلزم التحقق من القفل السابق لحفظ الرمز.";return;}
                    if(!dialog.IsVisible || started!=session || sessionLocked)return;
                    credential=AppPin.Create(digits);
                }else if(credential is {Failures:>0})credential=credential with{Failures=0,RetryAfter=0};
                if(seconds<0)credential=null;
                var accepted=new LockSettings(seconds,credential);
                if(accepted!=settings)Store(accepted);
                Clear();approved=true;dialog.DialogResult=true;
            }catch(Exception){message.Text="تعذّر إكمال التحقق أو حفظ إعداد القفل.";}
            finally{submit.IsEnabled=true;}
        };
        try{return dialog.ShowDialog()==true && approved;}
        finally{Clear();resetFields=null;gate=null;}
    }
}
