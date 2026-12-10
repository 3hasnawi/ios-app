using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Threading;

namespace AnbarPayroll.Desktop;

internal static class WindowPlacement
{
    [StructLayout(LayoutKind.Sequential)]
    private struct NativeRect { public int Left,Top,Right,Bottom; }
    [StructLayout(LayoutKind.Sequential)]
    private struct MonitorInfo { public int Size; public NativeRect Monitor,Work; public int Flags; }
    [DllImport("user32.dll")] private static extern IntPtr MonitorFromWindow(IntPtr window,uint flag);
    [DllImport("user32.dll",CharSet=CharSet.Unicode)] private static extern bool GetMonitorInfo(IntPtr monitor,ref MonitorInfo info);
    [DllImport("user32.dll")] private static extern bool GetWindowRect(IntPtr window,out NativeRect bounds);
    [DllImport("user32.dll")] private static extern bool SetWindowPos(IntPtr window,IntPtr after,int x,int y,int width,int height,uint flags);

    // اتجاهات WM_NCHITTEST في إحداثيات الشاشة الفيزيائية، بصرف النظر عن اتجاه نص النافذة.
    internal static int ResizeHit(IntPtr hwnd,Point point,DpiScale dpi,Thickness border)
    {
        if(!GetWindowRect(hwnd,out var r) || point.X<r.Left || point.X>=r.Right ||
           point.Y<r.Top || point.Y>=r.Bottom)return 0;
        double left=(point.X-r.Left)/dpi.DpiScaleX, right=(r.Right-1-point.X)/dpi.DpiScaleX;
        double top=(point.Y-r.Top)/dpi.DpiScaleY, bottom=(r.Bottom-1-point.Y)/dpi.DpiScaleY;
        bool nearLeft=left<border.Left, nearRight=right<border.Right;
        bool nearTop=top<border.Top, nearBottom=bottom<border.Bottom;
        if(!nearLeft && !nearRight && !nearTop && !nearBottom)return 0;
        if((nearTop && left<2*border.Left) || (nearLeft && top<2*border.Top))return 13; // HTTOPLEFT
        if((nearTop && right<2*border.Right) || (nearRight && top<2*border.Top))return 14;
        if((nearBottom && left<2*border.Left) || (nearLeft && bottom<2*border.Bottom))return 16;
        if((nearBottom && right<2*border.Right) || (nearRight && bottom<2*border.Bottom))return 17;
        if(nearLeft)return 10;
        if(nearRight)return 11;
        return nearTop?12:15;
    }

    internal static void CenterFlyout(Window window)
    {
        if(!window.IsVisible || window.Owner is not {} owner)return;
        var handle=new WindowInteropHelper(window).Handle;
        var parent=new WindowInteropHelper(owner).Handle;
        var info=new MonitorInfo{Size=Marshal.SizeOf<MonitorInfo>()};
        if(!GetMonitorInfo(MonitorFromWindow(parent,2),ref info) || !GetWindowRect(parent,out var frame) ||
           !GetWindowRect(handle,out var bounds))return;
        var area=info.Work;
        int width=bounds.Right-bounds.Left,height=bounds.Bottom-bounds.Top;
        int x=Math.Clamp(frame.Left+(frame.Right-frame.Left-width)/2,area.Left,Math.Max(area.Left,area.Right-width));
        int y=Math.Clamp(frame.Top+(frame.Bottom-frame.Top-height)/2,area.Top,Math.Max(area.Top,area.Bottom-height));
        var dpi=VisualTreeHelper.GetDpi(window);
        if(x!=bounds.Left)window.Left=(double)x/dpi.DpiScaleX;
        if(y!=bounds.Top)window.Top=(double)y/dpi.DpiScaleY;
    }

    public static void OnLoaded(object sender,RoutedEventArgs args)
    {
        var window=(Window)sender;
        if(!ReferenceEquals(args.OriginalSource,window))return;
        if(window.ReadLocalValue(Window.FontSizeProperty)==DependencyProperty.UnsetValue)window.SetResourceReference(Window.FontSizeProperty,"UiFont15");
        var hwnd=new WindowInteropHelper(window).Handle;
        var source=HwndSource.FromHwnd(hwnd);
        if(source==null)return;
        ActionFlyout.Attach(window);
        double minWidth=window.MinWidth,minHeight=window.MinHeight;
        double maxWidth=window.MaxWidth,maxHeight=window.MaxHeight;
        bool autoSize=window.SizeToContent!=SizeToContent.Manual;
        var lastMonitor=MonitorFromWindow(hwnd,2);
        void Fit(bool openingMainWindow = false)
        {
            if(!window.IsVisible||window.WindowState!=WindowState.Normal)return;
            var info=new MonitorInfo{Size=Marshal.SizeOf<MonitorInfo>()};
            lastMonitor=MonitorFromWindow(hwnd,2);
            if(!GetMonitorInfo(lastMonitor,ref info)||!GetWindowRect(hwnd,out var bounds))return;
            var area=info.Work;
            var dpi=VisualTreeHelper.GetDpi(window);
            int width=area.Right-area.Left,height=area.Bottom-area.Top;
            window.MinWidth=Math.Min(minWidth,width/dpi.DpiScaleX);
            window.MinHeight=Math.Min(minHeight,height/dpi.DpiScaleY);
            if(autoSize){
                window.MaxWidth=Math.Min(maxWidth,width/dpi.DpiScaleX);
                window.MaxHeight=Math.Min(maxHeight,height/dpi.DpiScaleY);
            }
            // إحداثيات الشاشة وإطار النافذة بوحدات البكسل الفعلية وعلى الشاشة نفسها.
            int w=Math.Min(bounds.Right-bounds.Left,width),h=Math.Min(bounds.Bottom-bounds.Top,height);
            int x=Math.Clamp(bounds.Left,area.Left,area.Right-w),y=Math.Clamp(bounds.Top,area.Top,area.Bottom-h);
            if(openingMainWindow){
                w=StartupLength(width,window.MinWidth,dpi.DpiScaleX,0.81);
                h=StartupLength(height,window.MinHeight,dpi.DpiScaleY,0.905);
                x=area.Left+(width-w)/2;
                y=area.Top+(height-h)/2;
            }
            if(x!=bounds.Left||y!=bounds.Top||w!=bounds.Right-bounds.Left||h!=bounds.Bottom-bounds.Top)
                SetWindowPos(hwnd,IntPtr.Zero,x,y,w,h,0x14); // SWP_NOZORDER | SWP_NOACTIVATE
        }
        bool queued=false;
        void QueueFit(){
            if(queued)return;
            queued=true;
            window.Dispatcher.InvokeAsync(()=>{queued=false;Fit();},DispatcherPriority.Loaded);
        }
        IntPtr MonitorChanges(IntPtr handle,int message,IntPtr wParam,IntPtr lParam,ref bool handled){
            const int mouseHorizontalWheel=0x020E;
            if(message==mouseHorizontalWheel){
                if(!handled)handled=PrecisionScroll.HorizontalWheel(window,wParam,lParam);
                return IntPtr.Zero;
            }
            bool changedWorkArea=message==0x001A&&wParam.ToInt64()==47;
            bool movedToAnotherScreen=message==0x0232&&MonitorFromWindow(hwnd,2)!=lastMonitor;
            if(message is 0x02E0 or 0x007E || changedWorkArea||movedToAnotherScreen)QueueFit();
            return IntPtr.Zero;
        }
        source.AddHook(MonitorChanges);
        window.StateChanged+=(_,_)=>{if(window.WindowState==WindowState.Normal)QueueFit();};
        Fit(window is MainWindow && ReferenceEquals(window,Application.Current.MainWindow));
    }

    private static int StartupLength(int workPixels,double minimumDip,double dpiScale,double fraction)
    {
        int preferred=(int)Math.Round(workPixels*fraction);
        int minimum=(int)Math.Ceiling(minimumDip*dpiScale);
        return Math.Min(workPixels,Math.Max(preferred,minimum));
    }
}
