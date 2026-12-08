using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Interop;
using System.Windows.Threading;
using AnbarPayroll.Desktop;

internal static class FlyoutChecks
{
    [StructLayout(LayoutKind.Sequential)] struct ScreenPoint { public int X,Y; }
    [DllImport("user32.dll")] static extern IntPtr WindowFromPoint(ScreenPoint point);
    [DllImport("user32.dll")] static extern IntPtr SendMessage(IntPtr hwnd,int message,IntPtr wParam,IntPtr lParam);

    static void Check(bool value,string message) { if(!value)throw new InvalidOperationException(message); }
    static void Drain() {
        var frame=new DispatcherFrame();
        Dispatcher.CurrentDispatcher.InvokeAsync(()=>frame.Continue=false,DispatcherPriority.ApplicationIdle);
        Dispatcher.PushFrame(frame);
    }
    public static void Run() {
        var app=new Application{ShutdownMode=ShutdownMode.OnExplicitShutdown};
        app.Resources.MergedDictionaries.Add(new ResourceDictionary{Source=new Uri("/AnbarPayroll;component/DeskTheme.xaml",UriKind.Relative)});
        EventManager.RegisterClassHandler(typeof(Window),FrameworkElement.LoadedEvent,new RoutedEventHandler(WindowPlacement.OnLoaded));
        var owner=new Window{Title="المحاسبة",Left=10,Top=10,Width=780,Height=540};
        var input=new TextBox{Text="قيد تجريبي"};
        owner.Content=input;
        owner.Show();Drain();
        Window Make(Window parent,int w,int h) => new(){Owner=parent,Title="اختيار",Width=w,Height=h,
            WindowStartupLocation=WindowStartupLocation.CenterOwner,Content=new ComboBox{ItemsSource=new[]{"أ","ب"},SelectedIndex=0}};
        void Outside(){
            var point=owner.PointToScreen(new Point(50,85));
            var hwnd=WindowFromPoint(new ScreenPoint{X=(int)point.X,Y=(int)point.Y});
            Check(HwndSource.FromHwnd(hwnd)?.RootVisual is Border,"Outside hit did not land on the backdrop");
            SendMessage(hwnd,0x0201,1,0);SendMessage(hwnd,0x0202,0,0);Drain();
        }
        var first=Make(owner,430,230);
        Exception? failure=null;
        first.ContentRendered+=(_,_)=>first.Dispatcher.InvokeAsync(()=>{
            try{
                Check(first.WindowStyle==WindowStyle.None && first.Template.FindName("DialogCaption",first)==null,"Unexpected window caption");
                var combo=(ComboBox)first.Content;
                combo.IsDropDownOpen=true;Drain();combo.SelectedIndex=1;combo.IsDropDownOpen=false;
                Check(first.IsVisible && combo.SelectedIndex==1,"Selection dismissed flyout");
                var child=Make(first,300,160);
                child.ContentRendered+=(_,_)=>child.Dispatcher.InvokeAsync(()=>{
                    try{Outside();Check(!child.IsVisible,"Nested backdrop did not dismiss child");}
                    catch(Exception ex){failure=ex;if(child.IsVisible)child.Close();}
                });
                Check(child.ShowDialog()!=true && first.IsVisible && failure==null,"Nested cancellation failed: "+failure);
                first.SetValue(ActionFlyout.KeepOpenProperty,true);Outside();
                Check(first.IsVisible,"Active operation dismissed");
                first.ClearValue(ActionFlyout.KeepOpenProperty);Outside();
                Check(!first.IsVisible,"Modal backdrop did not dismiss flyout");
            }catch(Exception ex){failure=ex;if(first.IsVisible)first.Close();}
        });
        Check(first.ShowDialog()!=true && failure==null,"Flyout failed: "+failure);
        Drain();
        Check(input.Text=="قيد تجريبي" && owner.IsEnabled,"Owner state was not restored");
        var modeless=Make(owner,320,170);modeless.Show();Drain();Outside();Check(!modeless.IsVisible,"Modeless flyout remained open");
        owner.Close();
        Console.WriteLine("PASS modal, modeless, nested report, dropdown, busy work and original owner");
    }
}
