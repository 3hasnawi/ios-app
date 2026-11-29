using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Threading;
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
    static void Submit(params string[] inputs){
        var panel=(StackPanel)Gate().Content;
        var boxes=panel.Children.OfType<PasswordBox>().ToArray();
        Check(inputs.Length==boxes.Length,"expected masked fields");
        for(int i=0;i<inputs.Length;i++)boxes[i].Password=inputs[i];
        panel.Children.OfType<Button>().Single().RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
    }
    static void Drain(){
        var frame=new DispatcherFrame();
        Next(()=>frame.Continue=false);Dispatcher.PushFrame(frame);
    }
    [STAThread]
    static int Main(){
        var app=new Application{ShutdownMode=ShutdownMode.OnExplicitShutdown};
        const string pin="012345",replacement="123456";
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
        var protector=new DeviceLock(protectedState,s=>protectedState=s,_=>throw new Exception("Unexpected Hello request"));
        Next(()=>{
            Submit("010101");
            Check(Gate().IsVisible && protectedState.Pin!.Failures==1,"wrong PIN cannot unlock");
            Submit("٠١٢٣٤٥");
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
            Submit("012349");Check(Gate().IsVisible && !body.IsVisible,"wrong resume PIN keeps reports covered");
            var input=((StackPanel)Gate().Content).Children.OfType<PasswordBox>().Single();input.Password=pin;
            SendMessage(listener,0x02B1,7,0);Check(input.Password=="","new lock clears partly entered PIN");
            Submit(pin);Check(Gate().IsVisible,"no unlock while session locked");
            SendMessage(listener,0x02B1,8,0);Submit(pin);
        });
        Drain();
        Check(body.IsVisible && reportBody.IsVisible && report.Title=="report","verified resume restores original windows");
        Next(()=>{Submit("012349",replacement,replacement);Check(Gate().IsVisible,"wrong PIN cannot replace credential");Submit(pin,replacement,replacement);});
        Check(protector.Change(report,900,true) && protectedState.Pin!.Matches(replacement),"authenticated PIN change");
        Next(()=>{Submit(pin);Check(Gate().IsVisible,"old PIN rejected");Submit(replacement);});
        Check(protector.Change(report,-1) && protectedState==new LockSettings(-1,null),"verified disable clears credential");
        Next(()=>{Submit(pin,"111111");Check(Gate().IsVisible && protectedState.Pin==null,"confirmation required");Submit(pin,pin);});
        Check(protector.Change(report,0) && protectedState.Pin!.Matches(pin),"enable without Hello");
        var throttled=protectedState.Pin!;
        for(int i=0;i<5;i++)throttled=throttled.Rejected(100);
        Check(throttled.RetryAfter==130,"incorrect attempts trigger a timed delay");
        app.Shutdown();return 0;
    }
}
