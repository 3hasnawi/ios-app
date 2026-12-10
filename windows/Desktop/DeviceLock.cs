using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Interop;
using System.Windows.Input;
using System.Windows.Threading;
using Microsoft.Win32;
using Windows.Security.Credentials.UI;

namespace AnbarPayroll.Desktop;

internal sealed class DeviceLock
{
    internal const int Manual=-2, Off=-1;
    internal static readonly int[] Delays=[Off,Manual,0,60,300,900];
    LockSettings settings;
    internal int Delay=>settings.Delay;
    internal bool Enabled=>Delay!=Off;
    readonly Dictionary<Window,WindowLockLayer> covered=[];
    AppLockScreen? screen;
    Window? host;
    readonly Action<LockSettings> save;
    readonly Func<Window,Task<bool>> verifyLegacy;
    readonly Func<Task<bool>> fingerprintAvailable;
    readonly Func<CancellationToken,Task<bool>> verifyFingerprint;
    Window? gate;
    Action? resetFields;
    bool foreground,running,forced,sessionLocked;
    long? leftAt;
    IInputElement? returnFocus;
    int session;
    HwndSource? listener;
    const int SessionChange=0x02B1,Lock=7,Unlock=8;
    [DllImport("wtsapi32.dll")] static extern bool WTSRegisterSessionNotification(IntPtr window,int flags);
    [DllImport("wtsapi32.dll")] static extern bool WTSUnRegisterSessionNotification(IntPtr window);

    internal bool SyncLocked=>gate!=null || leftAt.HasValue || (sessionLocked && Delay>=0);
    public DeviceLock():this(LockSettings.Read(),s=>s.Save(),VerifyLegacy){}
    internal DeviceLock(LockSettings settings,Action<LockSettings> save,Func<Window,Task<bool>> verifyLegacy,
        Func<Task<bool>>? fingerprintAvailable=null,Func<CancellationToken,Task<bool>>? verifyFingerprint=null){
        (this.settings,this.save,this.verifyLegacy)=(settings,save,verifyLegacy);
        this.fingerprintAvailable=fingerprintAvailable??Fingerprint.Available;
        this.verifyFingerprint=verifyFingerprint??Fingerprint.Verify;
    }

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
        if(Enabled && settings.Pin is not {Length:4} && !Prompt(null,Delay,replace:true)){Stop();return false;}
        if(Enabled){forced=true;leftAt=Stopwatch.GetTimestamp();}
        app.Exit+=(_,_)=>{screen?.Pause();InputManager.Current.PreProcessInput-=FilterKeys;Stop();};
        InputManager.Current.PreProcessInput+=FilterKeys;
        foreground=true;running=true;
        EventManager.RegisterClassHandler(typeof(Window),Keyboard.PreviewKeyDownEvent,new KeyEventHandler((sender,e)=>{
            if(e.Key!=Key.L || Keyboard.Modifiers!=ModifierKeys.Control || sender is not Window w || !w.IsActive)return;
            e.Handled=true;
            if(!e.IsRepeat && gate==null)w.Dispatcher.InvokeAsync(()=>LockNow(w),DispatcherPriority.Input);
        }),true);
        app.Deactivated+=(_,_)=>LeftApplication();
        app.Activated+=(_,_)=>ReturnedToApplication();
        EventManager.RegisterClassHandler(typeof(Window),FrameworkElement.LoadedEvent,new RoutedEventHandler((sender,e)=>{
            if(sender is not Window w || !ReferenceEquals(w,e.OriginalSource) || w==gate)return;
            w.Activated-=WindowActivated;w.Activated+=WindowActivated;
            if(leftAt.HasValue){Cover(w);ResumeSoon();}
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
    void FilterKeys(object sender,PreProcessInputEventArgs e)
    {
        if(!leftAt.HasValue || gate!=null || e.StagingItem.Input is not KeyEventArgs key)return;
        // لا تنفّذ اختصارات القسم ولا زر الحفظ الافتراضي خلف القفل.
        bool editing=screen?.IsKeyboardFocusWithin==true && Keyboard.Modifiers is ModifierKeys.None &&
            (key.Key is >= Key.D0 and <= Key.D9 or >= Key.NumPad0 and <= Key.NumPad9 or Key.Back or Key.Delete or Key.ImeProcessed);
        if(!editing && !(key.Key==Key.F4 && Keyboard.Modifiers==ModifierKeys.Alt))e.Cancel();
    }

    internal void SessionTransition(bool locked){
        session++;sessionLocked=locked;
        resetFields?.Invoke();
        screen?.Pause();
        if(Delay<0 && !forced)return;
        forced=true;Conceal();
        if(!locked){
            foreground=foreground || Application.Current.Windows.OfType<Window>().Any(w=>w.IsActive);
            ResumeSoon();
        }
    }

    void WindowActivated(object? sender,EventArgs e)
    {
        if(sender is Window window && window!=gate && leftAt.HasValue){
            if(host!=window)screen?.Pause();
            ResumeSoon();
        }
    }
    internal void LeftApplication(){
        foreground=false;
        screen?.Pause();
        if(Delay>=0)Conceal();
    }
    internal void ReturnedToApplication(){foreground=true;ResumeSoon();}
    void Cover(Window window){
        if(window==gate || covered.ContainsKey(window) || !window.IsLoaded)return;
        var layer=WindowLockLayer.Attach(window);
        covered.Add(window,layer);
        window.Closed+=ClosedWhileCovered;
    }
    void ClosedWhileCovered(object? sender,EventArgs args){
        if(sender is not Window window)return;
        window.Closed-=ClosedWhileCovered;
        if(covered.Remove(window,out var layer))layer.Remove();
        if(window==host){screen?.Pause();host=null;ResumeSoon();}
    }
    void Conceal(){
        if(!leftAt.HasValue){returnFocus=Keyboard.FocusedElement;leftAt=Stopwatch.GetTimestamp();}
        foreach(var w in Application.Current.Windows.OfType<Window>().ToArray())Cover(w);
    }
    void Reveal(){
        screen?.Pause();
        screen=null;host=null;forced=false;
        foreach(var (window,layer) in covered){
            window.Closed-=ClosedWhileCovered;
            layer.Remove();
        }
        covered.Clear();leftAt=null;
        if(returnFocus is UIElement {IsVisible:true,IsEnabled:true} element && Window.GetWindow(element)?.IsActive==true)element.Focus();
        returnFocus=null;
    }
    void ResumeSoon(){
        if(running && leftAt.HasValue && !sessionLocked)
            Application.Current.Dispatcher.InvokeAsync(Resume,DispatcherPriority.Input);
    }
    void Resume(){
        if(!foreground || sessionLocked || gate!=null || leftAt is not {} since)return;
        if(!forced && (Delay<0 || Stopwatch.GetElapsedTime(since)<TimeSpan.FromSeconds(Delay))){Reveal();return;}
        forced=true;
        var owner=Application.Current.Windows.OfType<Window>().FirstOrDefault(w=>w.IsActive && w.IsEnabled && w.IsVisible);
        if(owner!=null)Present(owner);
    }
    void Present(Window owner){
        Cover(owner);
        if(!covered.TryGetValue(owner,out var layer))return;
        screen??=new AppLockScreen(value=>{
            try{return VerifyPin(value);}catch(Exception){return "تعذّر التحقق من رمز التطبيق.";}
        },()=>{if(foreground && !sessionLocked && host?.IsActive==true)Reveal();},fingerprintAvailable,verifyFingerprint);
        if(host!=owner){screen.Pause();host=owner;layer.Show(screen);}
        screen.Listen();
    }

    internal void LockNow(Window owner){
        if(!running || sessionLocked || gate!=null || !owner.IsVisible || forced)return;
        if(!Enabled && !Change(owner,Manual))return;
        forced=true;Conceal();
        if(foreground && owner.IsActive)Present(owner);
        ResumeSoon();
    }

    string? VerifyPin(string value){
        var pin=settings.Pin!;
        long now=DateTimeOffset.UtcNow.ToUnixTimeSeconds();
        if(pin.RetryAfter>now)return $"أعد المحاولة بعد {pin.RetryAfter-now} ثانية.";
        if(!pin.Matches(value)){Store(settings with{Pin=pin.Rejected(now)});return "رمز التطبيق غير صحيح.";}
        if(pin.Failures!=0)Store(settings with{Pin=pin with{Failures=0,RetryAfter=0}});
        return null;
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
        bool legacy=Enabled && settings.Pin==null;
        bool enrolling=!Enabled || replace || legacy;
        bool existing=settings.Pin!=null;
        var panel=new StackPanel{Margin=new Thickness(22)};
        var dialog=new Window{Owner=owner,Title="قفل التطبيق",Content=new ScrollViewer{Content=panel,VerticalScrollBarVisibility=ScrollBarVisibility.Auto},FlowDirection=FlowDirection.RightToLeft,
            Width=364,SizeToContent=SizeToContent.Height,MinWidth=285,MinHeight=180,ShowInTaskbar=owner==null,
            WindowStartupLocation=owner==null?WindowStartupLocation.CenterScreen:WindowStartupLocation.CenterOwner};
        string heading=enrolling?"تعيين رمز التطبيق":seconds==Delay?"تطبيق الرواتب مقفل":"تأكيد تغيير إعداد القفل";
        panel.Children.Add(new TextBlock{Text=heading,FontSize=20,FontWeight=FontWeights.SemiBold});
        PasswordBox Field(string label,int length){
            panel.Children.Add(new TextBlock{Text=label,Margin=new Thickness(0,12,0,3)});
            var box=new PasswordBox{MaxLength=length,MinHeight=34,FlowDirection=FlowDirection.LeftToRight,
                HorizontalContentAlignment=HorizontalAlignment.Center,VerticalContentAlignment=VerticalAlignment.Center};
            System.Windows.Automation.AutomationProperties.SetName(box,label);
            panel.Children.Add(box);return box;
        }
        var current=existing?Field("رمز التطبيق الحالي",settings.Pin!.Length==4?4:12):null;
        var next=enrolling?Field("الرمز الجديد (٤ أرقام)",4):null;
        var repeat=enrolling?Field("تأكيد الرمز الجديد",4):null;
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
                    if(VerifyPin(AppPin.Digits(current!.Password)) is {} error){
                        current.Clear();current.Focus();message.Text=error;return;
                    }
                }
                var credential=settings.Pin;
                if(enrolling){
                    var digits=AppPin.Digits(next!.Password);
                    if(!AppPin.Valid(digits)){message.Text="أدخل رمزاً من أربعة أرقام.";return;}
                    if(digits!=AppPin.Digits(repeat!.Password)){message.Text="تأكيد الرمز غير مطابق.";repeat.Clear();return;}
                    if(legacy && !await verifyLegacy(dialog)){message.Text="يلزم التحقق من القفل السابق لحفظ الرمز.";return;}
                    if(!dialog.IsVisible || started!=session || sessionLocked)return;
                    credential=AppPin.Create(digits);
                }else if(credential is {Failures:>0})credential=credential with{Failures=0,RetryAfter=0};
                if(seconds==Off)credential=null;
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
