using System.Diagnostics;
using System.IO;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using System.Windows.Threading;
using AnbarPayroll.Desktop;

internal static class Program
{
    [DllImport("user32.dll",CharSet=CharSet.Unicode)] static extern IntPtr FindWindow(string? type,string title);
    [DllImport("user32.dll")] static extern IntPtr SendMessage(IntPtr window,int message,IntPtr wParam,IntPtr lParam);
    static void Check(bool ok,string label){
        if(!ok)throw new InvalidOperationException(label);
        Console.WriteLine("PASS "+label);
    }
    static Window Dialog()=>Application.Current.Windows.OfType<Window>().Single(w=>w.Title=="قفل التطبيق");
    static void Next(Action action)=>Application.Current.Dispatcher.InvokeAsync(action,DispatcherPriority.ApplicationIdle);
    static IEnumerable<T> Children<T>(DependencyObject parent) where T:DependencyObject{
        for(int i=0;i<VisualTreeHelper.GetChildrenCount(parent);i++){
            var child=VisualTreeHelper.GetChild(parent,i);
            if(child is T match)yield return match;
            foreach(var item in Children<T>(child))yield return item;
        }
    }
    static void Submit(params string[] inputs){
        var dialog=Dialog();
        var boxes=Children<PasswordBox>(dialog).ToArray();
        Check(inputs.Length==boxes.Length,"expected settings fields");
        for(int i=0;i<inputs.Length;i++)boxes[i].Password=inputs[i];
        Children<Button>(dialog).Single(b=>b.IsDefault).RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
    }
    static void Wait(Func<bool> condition){
        var clock=Stopwatch.StartNew();
        do {
            var frame=new DispatcherFrame();
            Next(()=>frame.Continue=false);
            Dispatcher.PushFrame(frame);
            if(condition())return;
            Thread.Sleep(15);
        }while(clock.Elapsed<TimeSpan.FromSeconds(8));
        throw new TimeoutException("Timed out awaiting inline lock state");
    }
    static void Capture(Window window){
        if(Environment.GetEnvironmentVariable("FLYOUT_PREVIEWS") is not {} dir)return;
        Directory.CreateDirectory(dir);
        var bitmap=new RenderTargetBitmap((int)window.ActualWidth,(int)window.ActualHeight,96,96,PixelFormats.Pbgra32);
        bitmap.Render(window);
        var encoder=new PngBitmapEncoder();
        encoder.Frames.Add(BitmapFrame.Create(bitmap));
        using var file=File.Create(Path.Combine(dir,"app-lock-inline.png"));
        encoder.Save(file);
    }
    static Grid ReportBody(){
        var grid=new Grid{Background=new SolidColorBrush(Color.FromRgb(31,36,40)),FlowDirection=FlowDirection.RightToLeft};
        grid.ColumnDefinitions.Add(new ColumnDefinition{Width=new GridLength(135)});
        grid.ColumnDefinitions.Add(new ColumnDefinition());
        var rail=new StackPanel{Background=new SolidColorBrush(Color.FromRgb(19,26,33))};
        foreach(string label in new[]{"محاسبي","الرئيسية","كشف البنك","التحويلات","الإعدادات"})
            rail.Children.Add(new TextBlock{Text=label,Foreground=Brushes.LightGray,Margin=new Thickness(12)});
        grid.Children.Add(rail);
        var rows=new StackPanel{Margin=new Thickness(30)};
        rows.Children.Add(new TextBlock{Text="سجل التحويلات",FontSize=24,Foreground=Brushes.White});
        for(int i=0;i<6;i++)rows.Children.Add(new Border{Height=31,Margin=new Thickness(0,8,0,0),
            Background=new SolidColorBrush(Color.FromRgb(51,66,70)),Child=new TextBlock{Text="دفعة تجريبية",Foreground=Brushes.White}});
        Grid.SetColumn(rows,1);grid.Children.Add(rows);return grid;
    }
    [STAThread]
    static int Main(){
        var app=new Application{ShutdownMode=ShutdownMode.OnExplicitShutdown};
        app.Resources["DeskPaper"]=new SolidColorBrush(Color.FromRgb(26,32,37));
        app.Resources["DeskInk"]=Brushes.WhiteSmoke;
        app.Resources["SystemFillColorSuccessBrush"]=Brushes.MediumAquamarine;
        const string pin="0123",replacement="1234";
        Check(!AppPin.Valid("012345") && !AppPin.Valid("123") && AppPin.Valid(pin),"four digits");
        var legacyState=new LockSettings(60,null);
        var migrate=new DeviceLock(legacyState,s=>legacyState=s,_=>Task.FromResult(false));
        Next(()=>{Submit(pin,pin);Check(legacyState.Pin==null,"legacy verification required");Dialog().Close();});
        Check(!migrate.Start(),"cancelled migration preserves legacy lock");
        var salt=RandomNumberGenerator.GetBytes(16);
        Check(new AppPin(salt,Rfc2898DeriveBytes.Pbkdf2("012345",salt,600000,HashAlgorithmName.SHA256,32)).Matches("012345"),"legacy PIN");
        var settings=new LockSettings(900,AppPin.Create(pin));
        var reads=new List<TaskCompletionSource<bool>>();
        bool sensor=true;
        Task<bool> Verify(CancellationToken token){
            var read=new TaskCompletionSource<bool>(TaskCreationOptions.RunContinuationsAsynchronously);
            reads.Add(read);
            // نحاكي قارئاً قد يرسل نتيجة قديمة حتى بعد إلغاء الطلب.
            return read.Task;
        }
        var protector=new DeviceLock(settings,s=>settings=s,_=>throw new Exception(),()=>Task.FromResult(sensor),Verify);
        Check(protector.Start() && protector.SyncLocked,"startup locked before first window");
        var body=new TextBox{Text="fictional workspace"};
        var main=new Window{Title="workspace",Content=body,Width=780,Height=430};
        app.MainWindow=main;main.Show();main.Activate();
        AppLockScreen? Overlay(Window w)=>Children<AppLockScreen>(w).SingleOrDefault();
        void Type(Window w,string value)=>Children<PasswordBox>(Overlay(w)!).Single().Password=value;
        Wait(()=>Overlay(main)!=null && reads.Count==1);
        Check(!body.IsVisible && app.Windows.Count==1,"startup uses the existing window");
        Type(main,"0101");Check(!body.IsVisible && settings.Pin!.Failures==1,"wrong PIN keeps cover");
        Type(main,"٠١٢٣");Wait(()=>body.IsVisible);
        Check(settings.Pin!.Failures==0 && main.Title=="workspace","PIN works while the sensor waits");
        reads[0].SetResult(true);
        var reportBody=ReportBody();
        var report=new Window{Content=reportBody,Owner=main,Title="report",Width=780,Height=430};
        report.Show();report.Activate();Wait(()=>report.IsActive);
        protector.LeftApplication();Check(!body.IsVisible && !reportBody.IsVisible,"background covers both windows");
        protector.ReturnedToApplication();Wait(()=>body.IsVisible && reportBody.IsVisible);
        var listener=FindWindow(null,"AnbarPayroll.Session");Check(listener!=IntPtr.Zero,"session listener");
        void Session(int reason)=>SendMessage(listener,0x02B1,reason,0);
        Session(7);Check(protector.SyncLocked && !reportBody.IsVisible,"session lock overrides grace period");
        Session(8);protector.ReturnedToApplication();Wait(()=>Overlay(report)!=null && reads.Count==2);
        Type(report,"01");Session(7);
        Check(Children<PasswordBox>(Overlay(report)!).Single().Password.Length==0,"session change wipes PIN");
        reads[1].SetResult(true);Session(8);Wait(()=>reads.Count==3);
        Check(!reportBody.IsVisible,"stale successful scan cannot unlock");
        reads[2].SetResult(false);Wait(()=>reads.Count==4);
        Check(!reportBody.IsVisible && app.Windows.Count==2,"automatic retry after a nonmatch");
        reads[3].SetResult(true);Wait(()=>reportBody.IsVisible && body.IsVisible);
        Check(report.Title=="report" && ReferenceEquals(report.Content,reportBody),"fingerprint restores the same report");
        Next(()=>{Submit("0129",replacement,replacement);Check(Dialog().IsVisible,"wrong PIN cannot replace credential");Submit(pin,replacement,replacement);});
        Check(protector.Change(report,900,true) && settings.Pin!.Matches(replacement),"authenticated PIN change");
        Next(()=>{Submit(pin);Check(Dialog().IsVisible,"old PIN rejected");Submit(replacement);});
        Check(protector.Change(report,DeviceLock.Off) && settings.Pin==null,"verified disable");
        Next(()=>{Submit(pin,"1111");Check(Dialog().IsVisible,"confirmation required");Submit(pin,pin);});
        Check(protector.Change(report,DeviceLock.Manual),"manual mode");
        sensor=false;
        report.Activate();Wait(()=>report.IsActive);
        protector.LockNow(report);Wait(()=>Overlay(report)!=null);
        Check(!body.IsVisible && !reportBody.IsVisible && app.Windows.Count==2,"Ctrl+L path adds no window");
        Check(!Children<Button>(Overlay(report)!).Any(),"no fingerprint button");
        report.UpdateLayout();Capture(report);
        main.Activate();Wait(()=>Overlay(main)!=null);
        Check(!reportBody.IsVisible,"switching windows keeps previous report covered");
        Type(main,pin);Wait(()=>body.IsVisible && reportBody.IsVisible);
        protector.LeftApplication();Check(body.IsVisible,"manual-only grace policy");
        var throttled=settings.Pin!;
        for(int i=0;i<5;i++)throttled=throttled.Rejected(100);
        Check(throttled.RetryAfter==130,"incorrect attempts throttled");
        app.Shutdown();return 0;
    }
}
