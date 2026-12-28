using System.IO;
using System.Windows;
using System.Windows.Threading;
using System.Windows.Input;

namespace AnbarPayroll.Desktop;
public partial class App : Application
{
    private DesktopInstance? instance;
    internal NotificationArea? Tray { get; private set; }

    protected override void OnExit(ExitEventArgs e)
    {
        try { base.OnExit(e); }
        finally { Tray?.Dispose(); instance?.Dispose(); }
    }

    internal DeviceLock DeviceLock {get;private set;}=null!;
    internal static void CloseOnEscape(object sender, KeyEventArgs e)
    {
        var window = (Window)sender;
        if (e.Key != Key.Escape || e.KeyboardDevice.Modifiers != ModifierKeys.None || window.Owner == null || !window.IsActive)
            return;
        if(window is MainWindow desk && desk.BackButton.IsEnabled)return;
        e.Handled = true;
        // نغلق بعد انتهاء حدث لوحة المفاتيح حتى لا نتخلص من عارض PDF أثناء معالجته للحدث.
        if (!e.IsRepeat)
            window.Dispatcher.InvokeAsync(() => {
                if (window.IsActive && window.IsEnabled && window.IsVisible && !(bool)window.GetValue(ActionFlyout.KeepOpenProperty)) window.Close();
            });
    }

    protected override void OnStartup(StartupEventArgs e)
    {
        base.OnStartup(e);
        InterfaceMotion.Register(this);
        FieldCopy.Register();
        EventManager.RegisterClassHandler(typeof(Window),Keyboard.PreviewKeyDownEvent,new KeyEventHandler(PrintPreviewShortcut.Handle));
        EventManager.RegisterClassHandler(typeof(Window),Keyboard.KeyDownEvent,new KeyEventHandler(AnbarPayroll.Desktop.MainWindow.QuickBackupShortcut));
        EventManager.RegisterClassHandler(typeof(Window),FrameworkElement.LoadedEvent,new RoutedEventHandler(WindowPlacement.OnLoaded));
        EventManager.RegisterClassHandler(typeof(System.Windows.Controls.TextBox),System.Windows.Controls.TextBox.TextChangedEvent,
            new System.Windows.Controls.TextChangedEventHandler(Appearance.InputDigits));
        EventManager.RegisterClassHandler(typeof(Window),System.Windows.Input.Mouse.PreviewMouseWheelEvent,
            new System.Windows.Input.MouseWheelEventHandler(PrecisionScroll.VerticalWheel));
        EventManager.RegisterClassHandler(typeof(Window),Keyboard.KeyDownEvent,new KeyEventHandler(CloseOnEscape));
        bool capture=e.Args.Length==3&&e.Args[0]=="--capture";
        string root=capture?e.Args[1]:Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),"AnbarPayroll");
        Appearance.Read(root).ApplyTheme();
        ShutdownMode=ShutdownMode.OnExplicitShutdown;
        if(!capture){
            instance = new DesktopInstance();
            if(!instance.StartOrActivate(out bool activated)){
                // لا تحتفظ محاولة الفتح الثانوية بمقبض القفل أثناء عرض الرسالة.
                instance.Dispose();
                instance = null;
                if(!activated) DeskMessage.Show("تعذّر إظهار نافذة الحسابات. إذا انتهى الحفظ أو النقل وبقيت النافذة مختفية، أنهِ AnbarPayroll.exe من إدارة المهام ثم افتح البرنامج مجدداً.");
                Shutdown();
                return;
            }
        }
        try {
            DeviceLock=new DeviceLock();
            if(!DeviceLock.Start()){Shutdown();return;}
        }catch(Exception){
            DeskMessage.Show("تعذّر التحقق من إعداد قفل التطبيق.","قفل التطبيق");
            Shutdown(1);return;
        }
        var window=new MainWindow(new Store(root,localSections:true));MainWindow=window;
        ShutdownMode=ShutdownMode.OnMainWindowClose;
        if(capture)window.Loaded+=async (_,_)=>{try{await window.Capture(e.Args[2]);Shutdown(0);}catch(Exception ex){File.WriteAllText(Path.Combine(e.Args[2],"capture-error.txt"),ex.ToString());Shutdown(1);}};
        window.Show();
        if(!capture){
            Tray = new NotificationArea(window);
            window.StartUpdateChecks();
        }
    }
}
