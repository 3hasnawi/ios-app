using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Threading;
using System.Windows.Media;
using System.Security.Cryptography;
using AnbarPayroll.Desktop;

internal static class Program
{
    [DllImport("user32.dll",CharSet=CharSet.Unicode)] static extern IntPtr FindWindow(string? type,string title);
    [DllImport("user32.dll")] static extern IntPtr SendMessage(IntPtr window,int message,IntPtr wParam,IntPtr lParam);
    static void Check(bool condition,string name){
        if(!condition)throw new InvalidOperationException(name);
        Console.WriteLine("PASS "+name);
    }
    static Window Gate()=>Application.Current.Windows.OfType<Window>().Single(w=>w.Title=="قفل التطبيق");
    static void Next(Action action)=>Application.Current.Dispatcher.InvokeAsync(action,DispatcherPriority.ApplicationIdle);
    static IEnumerable<T> Children<T>(DependencyObject parent) where T:DependencyObject{
        for(int i=0;i<VisualTreeHelper.GetChildrenCount(parent);i++){
            var child=VisualTreeHelper.GetChild(parent,i);
            if(child is T match)yield return match;
            foreach(var item in Children<T>(child))yield return item;
        }
    }
    static void Submit(params string[] inputs){
        var dialog=Gate();
        var boxes=Children<PasswordBox>(dialog).ToArray();
        Check(inputs.Length==boxes.Length,"expected masked fields");
        for(int i=0;i<inputs.Length;i++)boxes[i].Password=inputs[i];
        if(dialog is not AppLockScreen)Children<Button>(dialog).Single(b=>b.IsDefault).RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
    }
    static void Drain(){
        var frame=new DispatcherFrame();
        Next(()=>frame.Continue=false);Dispatcher.PushFrame(frame);
    }
    [STAThread]
    static int Main(){
        var app=new Application{ShutdownMode=ShutdownMode.OnExplicitShutdown};
        const string pin="0123",replacement="1234";
        Check(!AppPin.Valid("012345") && !AppPin.Valid("123") && AppPin.Valid(pin),"new PIN is exactly four digits");
        var protectedState=new LockSettings(900,AppPin.Create(pin));
        var rejected=new DeviceLock(protectedState,_=>throw new Exception(),_=>throw new Exception());
        Next(()=>Gate().Close());
        Check(!rejected.Start(),"closing startup gate denies access");
        bool legacyAllowed=false;
        var legacyState=new LockSettings(60,null);
        var migrate=new DeviceLock(legacyState,s=>legacyState=s,_=>Task.FromResult(legacyAllowed));
        Next(()=>{
            Submit(pin,pin);
            Check(Gate().IsVisible && legacyState.Pin==null,"legacy owner verification required before enrolling");
            Gate().Close();
        });
        Check(!migrate.Start(),"cancelled migration preserves legacy lock");
        var oldSalt=RandomNumberGenerator.GetBytes(16);
        var oldPin=new AppPin(oldSalt,Rfc2898DeriveBytes.Pbkdf2("012345",oldSalt,600000,HashAlgorithmName.SHA256,32));
        Check(oldPin.Matches("012345") && !oldPin.Matches(pin),"original longer PIN requires full verification");
        bool fingerprintMatches=false;
        var protector=new DeviceLock(protectedState,s=>protectedState=s,_=>throw new Exception("Unexpected legacy request"),
            ()=>Task.FromResult(true),_=>Task.FromResult(fingerprintMatches));
        Next(()=>{
            Submit("0101");
            Check(Gate().IsVisible && protectedState.Pin!.Failures==1,"wrong PIN cannot unlock");
            Submit("٠١٢٣");
        });
        Check(protector.Start() && protectedState.Pin!.Failures==0,"correct PIN including a leading zero works without Hello");
        var body=new TextBlock{Text="fictional payroll"};
        var main=new Window{Content=body,Title="workspace"};app.MainWindow=main;main.Show();
        var reportBody=new TextBlock{Text="fictional report"};
        var report=new Window{Content=reportBody,Owner=main,Title="report"};report.Show();
        protector.LeftApplication();
        Check(!body.IsVisible && !reportBody.IsVisible,"hide payroll and reports in background");
        protector.ReturnedToApplication();Drain();
        Check(body.IsVisible && reportBody.IsVisible,"ordinary switch observes grace period");

        var listener=FindWindow(null,"AnbarPayroll.Session");
        Check(listener!=IntPtr.Zero,"dedicated Windows session listener");
        SendMessage(listener,0x02B1,7,0);
        Check(protector.SyncLocked && !body.IsVisible && !reportBody.IsVisible,"session lock immediately covers every open window");
        protector.ReturnedToApplication();Drain();
        SendMessage(listener,0x02B1,8,0);
        Next(()=>{
            Check(!body.IsVisible && !reportBody.IsVisible,"Win+L overrides 15-minute grace period");
            Submit("0129");Check(Gate().IsVisible && !body.IsVisible,"wrong resume PIN keeps reports covered");
            var input=Children<PasswordBox>(Gate()).Single();input.Password="01";
            SendMessage(listener,0x02B1,7,0);Check(input.Password=="","new lock clears partly entered PIN");
            Submit(pin);Check(Gate().IsVisible,"no unlock while session locked");
            SendMessage(listener,0x02B1,8,0);Submit(pin);
        });
        Drain();
        Check(body.IsVisible && reportBody.IsVisible && report.Title=="report","verified resume restores original windows");
        Next(()=>{Submit("0129",replacement,replacement);Check(Gate().IsVisible,"wrong PIN cannot replace credential");Submit(pin,replacement,replacement);});
        Check(protector.Change(report,900,true) && protectedState.Pin!.Matches(replacement),"authenticated PIN change");
        Next(()=>{Submit(pin);Check(Gate().IsVisible,"old PIN rejected");Submit(replacement);});
        Check(protector.Change(report,-1) && protectedState==new LockSettings(-1,null),"verified disable clears credential");
        Next(()=>{Submit(pin,"1111");Check(Gate().IsVisible && protectedState.Pin==null,"confirmation required");Submit(pin,pin);});
        Check(protector.Change(report,0) && protectedState.Pin!.Matches(pin),"enable without Hello");
        Next(()=>Submit(pin));
        Check(protector.Change(report,DeviceLock.Manual),"manual locking can be selected");
        protector.LeftApplication();Check(body.IsVisible,"manual mode keeps workspace on ordinary switch");
        protector.ReturnedToApplication();protector.LockNow(report);
        Next(()=>{
            var gate=Gate();
            Check(!body.IsVisible && !reportBody.IsVisible,"manual lock covers both windows");
            var scan=Children<Button>(gate).Single(b=>System.Windows.Automation.AutomationProperties.GetName(b)=="فتح بالبصمة");
            scan.RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
            Check(gate.IsVisible && !body.IsVisible,"unmatched fingerprint keeps content covered");
            fingerprintMatches=true;
            scan.RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
        });
        Drain();
        Check(body.IsVisible && reportBody.IsVisible,"verified fingerprint restores workspace");
        var throttled=protectedState.Pin!;
        for(int i=0;i<5;i++)throttled=throttled.Rejected(100);
        Check(throttled.RetryAfter==130,"incorrect attempts trigger a timed delay");
        app.Shutdown();return 0;
    }
}
