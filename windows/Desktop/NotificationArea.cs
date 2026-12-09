using System.IO;
using ActivityKind = AnbarPayroll.Desktop.MainWindow.ActivityKind;
using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Interop;
using System.Windows.Threading;

namespace AnbarPayroll.Desktop;

// Shell callbacks arrive on the main WPF dispatcher, including when the window is hidden.
internal sealed class NotificationArea : IDisposable
{
    const int TrayMessage = 0x8002;
    const uint OpenCommand = 1, LogoutCommand = 2;
    readonly MainWindow window;
    readonly HwndSource source;
    readonly uint taskbarCreated = RegisterWindowMessage("TaskbarCreated");
    readonly nint uploadIcon, downloadIcon, syncIcon;
    nint appIcon;
    ActivityKind? shownKind;
    NotifyIconData data;
    DispatcherOperation? pendingHide;
    bool registered, version4, signingOut, inTray;

    internal NotificationArea(MainWindow window)
    {
        this.window = window;
        var handle = new WindowInteropHelper(window).Handle;
        source = HwndSource.FromHwnd(handle)!;
        data = new NotifyIconData {
            Size = (uint)Marshal.SizeOf<NotifyIconData>(), Window = handle, Id = 1,
            Flags = 1 | 2 | 4 | 0x80, Callback = TrayMessage, Tip = "محاسبي"
        };
        uploadIcon = LoadTransferIcon("upload");
        downloadIcon = LoadTransferIcon("download");
        syncIcon = LoadTransferIcon("sync");
        source.AddHook(OnMessage);
        Register();
        MainWindow.TrayActivityChanged += RefreshActivity;
        RefreshActivity();
    }

    static nint LoadTransferIcon(string name) => LoadImage(0,
        Path.Combine(AppContext.BaseDirectory,"Tray",name+".ico"),1,
        GetSystemMetrics(49),GetSystemMetrics(50),0x10); // IMAGE_ICON, SM_CX/CYSMICON, LR_LOADFROMFILE

    internal string Tip => data.Tip;
    internal nint CurrentIcon => shownKind switch {
        ActivityKind.Upload when uploadIcon != 0 => uploadIcon,
        ActivityKind.Download or ActivityKind.UpdateDownload when downloadIcon != 0 => downloadIcon,
        ActivityKind.Sync when syncIcon != 0 => syncIcon,
        _ => appIcon
    };

    void RefreshActivity()
    {
        var activity=window.TrayActivity;
        foreach(var other in Application.Current.Windows.OfType<MainWindow>()){
            if(activity?.Kind is ActivityKind.Upload or ActivityKind.Download or ActivityKind.UpdateDownload)break;
            if(other!=window && other.TrayActivity is {} candidate &&
                (activity==null || candidate.Kind!=ActivityKind.Sync))activity=candidate;
        }
        string tip = activity?.Kind switch {
            ActivityKind.Upload => "محاسبي · رفع نسخة احتياطية",
            ActivityKind.Download => "محاسبي · تنزيل نسخة احتياطية",
            ActivityKind.UpdateDownload => "محاسبي · تنزيل تحديث التطبيق",
            ActivityKind.Sync => "محاسبي · المزامنة جارية",
            _ => "محاسبي"
        };
        if(activity?.Percent is int percent)tip += " · "+DisplayNumerals.Format($"{percent}٪");
        if(data.Tip==tip && shownKind==activity?.Kind)return;
        shownKind=activity?.Kind;
        data.Tip = tip;
        data.Icon = CurrentIcon;
        if (!registered || !Shell_NotifyIcon(1,ref data)) Register();
    }

    void Register()
    {
        // WPF owns the icon. Fetch the current handle when Explorer recreates the tray.
        appIcon = SendMessage(data.Window, 0x007F, 0, 0); // WM_GETICON / ICON_SMALL
        if (appIcon == 0) appIcon = SendMessage(data.Window, 0x007F, 1, 0);
        data.Icon = CurrentIcon;
        registered = Shell_NotifyIcon(0, ref data) || Shell_NotifyIcon(1, ref data); // add or refresh
        if (!registered) return;
        data.Version = 4;
        version4 = Shell_NotifyIcon(4, ref data); // NIM_SETVERSION
    }

    internal bool HideOnClose(MainWindow closingWindow)
    {
        if (closingWindow != window || signingOut || !registered) return false;
        if (pendingHide?.Status != DispatcherOperationStatus.Pending)
            pendingHide = window.Dispatcher.InvokeAsync(() => {
                if (!window.IsVisible || !registered || source.IsDisposed) return;
                // Minimizing the owner also hides its owned report windows.
                window.WindowState = WindowState.Minimized;
                window.Hide();
                inTray = true;
            });
        return true;
    }

    internal bool Open()
    {
        pendingHide?.Abort();
        if (source.IsDisposed || signingOut) return false;
        if (inTray) {
            inTray = false;
            window.Show();
        }
        return DesktopInstance.ActivateWindow(window);
    }

    void SignOut()
    {
        pendingHide?.Abort();
        if (window.HasActiveWorkspaceOperation) {
            Open();
            DeskMessage.Show(window,"أكمل عملية البيانات الجارية ثم اختر تسجيل الخروج.","عملية جارية");
            return;
        }
        signingOut = true;
        try { window.Close(); }
        finally { signingOut = false; }
    }

    nint OnMessage(nint hwnd, int message, nint wParam, nint lParam, ref bool handled)
    {
        if (taskbarCreated != 0 && message == taskbarCreated) {
            Register();
            return 0;
        }
        if (message != TrayMessage) return 0;
        handled = true;
        int action = (int)(lParam.ToInt64() & 0xffff);
        if (version4 ? action is 0x400 or 0x401 : action == 0x202) Open(); // NIN_SELECT / NIN_KEYSELECT or WM_LBUTTONUP
        if (action == (version4 ? 0x007B : 0x205)) { // WM_CONTEXTMENU or WM_RBUTTONUP
            GetCursorPos(out var point);
            if (action == 0x007B && wParam != -1) {
                point.X = unchecked((short)wParam.ToInt64());
                point.Y = unchecked((short)(wParam.ToInt64() >> 16));
            }
            ShowMenu(hwnd, point);
        }
        return 0;
    }

    void ShowMenu(nint hwnd, NativePoint point)
    {
        var menu = CreatePopupMenu();
        if (menu == 0) return;
        uint command;
        try {
            AppendMenu(menu, 0, OpenCommand, "فتح محاسبي");
            AppendMenu(menu, 0, LogoutCommand, "تسجيل الخروج");
            SetForegroundWindow(hwnd);
            const uint flags = 0x100 | 0x8 | 0x2 | 0x8000; // return command, right align/button, RTL
            command = TrackPopupMenuEx(menu, flags, point.X, point.Y, hwnd, 0);
            PostMessage(hwnd, 0, 0, 0); // Complete shell menu dismissal.
        } finally { DestroyMenu(menu); }
        if (command == OpenCommand) Open();
        if (command == LogoutCommand) window.Dispatcher.InvokeAsync(SignOut);
    }

    public void Dispose()
    {
        pendingHide?.Abort();
        MainWindow.TrayActivityChanged -= RefreshActivity;
        Shell_NotifyIcon(2, ref data); // NIM_DELETE
        if (!source.IsDisposed) source.RemoveHook(OnMessage);
        if (uploadIcon != 0) DestroyIcon(uploadIcon);
        if (downloadIcon != 0) DestroyIcon(downloadIcon);
        if (syncIcon != 0) DestroyIcon(syncIcon);
        registered = false;
    }

    [StructLayout(LayoutKind.Sequential)]
    struct NativePoint { public int X, Y; }

    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    struct NotifyIconData
    {
        public uint Size;
        public nint Window;
        public uint Id, Flags, Callback;
        public nint Icon;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] public string Tip;
        public uint State, StateMask;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 256)] public string Info;
        public uint Version;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 64)] public string InfoTitle;
        public uint InfoFlags;
        public Guid Guid;
        public nint BalloonIcon;
    }

    [DllImport("user32.dll", CharSet=CharSet.Unicode)] static extern nint LoadImage(nint instance,string path,uint type,int width,int height,uint flags);
    [DllImport("user32.dll")] static extern int GetSystemMetrics(int index);
    [DllImport("user32.dll")] static extern bool DestroyIcon(nint icon);
    [DllImport("shell32.dll", CharSet = CharSet.Unicode)] static extern bool Shell_NotifyIcon(uint message, ref NotifyIconData data);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern uint RegisterWindowMessage(string name);
    [DllImport("user32.dll")] static extern nint SendMessage(nint window, uint message, nint wParam, nint lParam);
    [DllImport("user32.dll")] static extern bool PostMessage(nint window, uint message, nint wParam, nint lParam);
    [DllImport("user32.dll")] static extern bool SetForegroundWindow(nint window);
    [DllImport("user32.dll")] static extern bool GetCursorPos(out NativePoint point);
    [DllImport("user32.dll")] static extern nint CreatePopupMenu();
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern bool AppendMenu(nint menu, uint flags, nuint id, string title);
    [DllImport("user32.dll")] static extern uint TrackPopupMenuEx(nint menu, uint flags, int x, int y, nint owner, nint parameters);
    [DllImport("user32.dll")] static extern bool DestroyMenu(nint menu);
}
