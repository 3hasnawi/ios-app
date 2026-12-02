using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Shell;

namespace AnbarPayroll.Desktop;

public partial class CaptionControls : UserControl
{
    const int NcHitTest=0x84, NcMouseMove=0xA0, NcMouseLeave=0x2A2, MaxButton=9;
    const int NcLeftDown=0xA1, NcLeftUp=0xA2, NcLeftDoubleClick=0xA3, ClientMouseMove=0x200, LeftUp=0x202;
    const int CancelMode=0x1F, CaptureChanged=0x215;
    const uint TrackNonClientLeave=0x10|0x02;
    [StructLayout(LayoutKind.Sequential)]
    struct MouseTracking {public uint Size,Flags; public IntPtr Window; public uint HoverTime;}
    [DllImport("dwmapi.dll")] static extern bool DwmDefWindowProc(IntPtr hwnd,int message,IntPtr wParam,IntPtr lParam,out IntPtr result);
    [DllImport("user32.dll")] static extern bool TrackMouseEvent(ref MouseTracking request);

    [StructLayout(LayoutKind.Sequential)]
    struct PixelPoint {public int X,Y;}
    [DllImport("user32.dll")] static extern bool ClientToScreen(IntPtr hwnd,ref PixelPoint point);
    [DllImport("user32.dll")] static extern IntPtr SetCapture(IntPtr hwnd);
    [DllImport("user32.dll")] static extern IntPtr GetCapture();
    [DllImport("user32.dll")] static extern bool ReleaseCapture();

    bool pressingMaximize;
    HwndSource? source;
    Window? owner;
    public CaptionControls()
    {
        InitializeComponent();
        Loaded+=(_,_)=>{
            if(source!=null)return;
            owner=Window.GetWindow(this);
            source=PresentationSource.FromVisual(this) as HwndSource;
            source?.AddHook(FrameInput);
        };
        Unloaded+=(_,_)=>{
            if(source is {IsDisposed:false}){
                EndPress(source.Handle);
                source.RemoveHook(FrameInput);
            }
            source=null;owner=null;
            MaximizeButton.ClearValue(TagProperty);
        };
    }

    IntPtr FrameInput(IntPtr hwnd,int message,IntPtr wParam,IntPtr lParam,ref bool handled)
    {
        if(message is CancelMode or CaptureChanged){
            if(pressingMaximize)EndPress(hwnd);
            return IntPtr.Zero;
        }
        if(owner==null || owner.ResizeMode is not (ResizeMode.CanResize or ResizeMode.CanResizeWithGrip))
            return IntPtr.Zero;

        // يبقى اختبار الموضع أصلياً لتخطيطات ويندوز، ويتولى الزر المخصص النقرة كاملة.
        if((message is NcLeftDown or NcLeftDoubleClick) && wParam==new IntPtr(MaxButton)){
            handled=true;
            SetCapture(hwnd);
            pressingMaximize=GetCapture()==hwnd;
            if(pressingMaximize)MaximizeButton.Tag="SnapPressed";
            return IntPtr.Zero;
        }
        if(pressingMaximize && (message is ClientMouseMove or NcMouseMove or LeftUp or NcLeftUp)){
            handled=true;
            var point=Coordinates(lParam);
            bool valid=(message is NcMouseMove or NcLeftUp) || ClientToScreen(hwnd,ref point);
            bool inside=valid && OverMaximize(new Point(point.X,point.Y));
            if(message is LeftUp or NcLeftUp){
                EndPress(hwnd);
                if(inside)ToggleMaximize();
            }else if(inside)MaximizeButton.Tag="SnapPressed";
            else MaximizeButton.ClearValue(TagProperty);
            return IntPtr.Zero;
        }
        if(message==NcMouseMove && wParam==new IntPtr(MaxButton)){
            if(MaximizeButton.Tag==null){
                var request=new MouseTracking{Size=(uint)Marshal.SizeOf<MouseTracking>(),Flags=TrackNonClientLeave,Window=hwnd};
                if(TrackMouseEvent(ref request))MaximizeButton.Tag="SnapHover";
            }
            // يظل تحويم النظام متاحاً من دون رسم زر تقليدي فوق الرموز المخصصة.
            DwmDefWindowProc(hwnd,message,wParam,lParam,out var result);
            handled=true;return result;
        }else if((message is NcMouseMove or NcMouseLeave or ClientMouseMove) && MaximizeButton.Tag!=null){
            MaximizeButton.ClearValue(TagProperty);
        }
        if(message!=NcHitTest)
            return IntPtr.Zero;

        var hit=Coordinates(lParam);
        var screen=new Point(hit.X,hit.Y);
        if(owner.WindowState==WindowState.Normal && WindowChrome.GetWindowChrome(owner) is {} chrome){
            int edge=WindowPlacement.ResizeHit(hwnd,screen,VisualTreeHelper.GetDpi(owner),chrome.ResizeBorderThickness);
            if(edge!=0){handled=true;return new IntPtr(edge);}
        }
        if(OverMaximize(screen)){
            handled=true;return new IntPtr(MaxButton);
        }
        return IntPtr.Zero;
    }

    static PixelPoint Coordinates(IntPtr value)
    {
        long packed=value.ToInt64();
        return new PixelPoint{X=unchecked((short)packed),Y=unchecked((short)(packed>>16))};
    }

    bool OverMaximize(Point screen)=>MaximizeButton.IsVisible && MaximizeButton.IsEnabled &&
        new Rect(MaximizeButton.RenderSize).Contains(MaximizeButton.PointFromScreen(screen));

    void EndPress(IntPtr hwnd)
    {
        if(!pressingMaximize)return;
        pressingMaximize=false;
        MaximizeButton.ClearValue(TagProperty);
        if(GetCapture()==hwnd)ReleaseCapture();
    }

    void CloseClick(object sender,RoutedEventArgs e)=>SystemCommands.CloseWindow(Window.GetWindow(this));
    void MinClick(object sender,RoutedEventArgs e)=>SystemCommands.MinimizeWindow(Window.GetWindow(this));
    void MaxClick(object sender,RoutedEventArgs e)=>ToggleMaximize();
    void ToggleMaximize()
    {
        var window=Window.GetWindow(this);
        if(window.WindowState==WindowState.Maximized)SystemCommands.RestoreWindow(window);
        else SystemCommands.MaximizeWindow(window);
    }
}
