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
    const uint TrackNonClientLeave=0x10|0x02;
    [StructLayout(LayoutKind.Sequential)]
    struct MouseTracking {public uint Size,Flags; public IntPtr Window; public uint HoverTime;}
    [DllImport("user32.dll")] static extern bool TrackMouseEvent(ref MouseTracking request);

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
            if(source is {IsDisposed:false})source.RemoveHook(FrameInput);
            source=null;owner=null;
            MaximizeButton.ClearValue(TagProperty);
        };
    }

    IntPtr FrameInput(IntPtr hwnd,int message,IntPtr wParam,IntPtr lParam,ref bool handled)
    {
        if(message==NcMouseMove && wParam==new IntPtr(MaxButton)){
            if(MaximizeButton.Tag==null){
                var request=new MouseTracking{Size=(uint)Marshal.SizeOf<MouseTracking>(),Flags=TrackNonClientLeave,Window=hwnd};
                if(TrackMouseEvent(ref request))MaximizeButton.Tag="SnapHover";
            }
        }else if((message is NcMouseMove or NcMouseLeave or 0x200) && MaximizeButton.Tag!=null){
            MaximizeButton.ClearValue(TagProperty);
        }
        if(message!=NcHitTest || owner==null || owner.ResizeMode is not (ResizeMode.CanResize or ResizeMode.CanResizeWithGrip))
            return IntPtr.Zero;

        long coords=lParam.ToInt64();
        var screen=new Point(unchecked((short)coords),unchecked((short)(coords>>16)));
        if(owner.WindowState==WindowState.Normal && WindowChrome.GetWindowChrome(owner) is {} chrome){
            int edge=WindowPlacement.ResizeHit(hwnd,screen,VisualTreeHelper.GetDpi(owner),chrome.ResizeBorderThickness);
            if(edge!=0){handled=true;return new IntPtr(edge);}
        }
        if(MaximizeButton.IsVisible && MaximizeButton.IsEnabled &&
           new Rect(MaximizeButton.RenderSize).Contains(MaximizeButton.PointFromScreen(screen))){
            // يتولى ويندوز عرض تخطيطات المحاذاة والنقر على الجزء غير العميل منه.
            handled=true;return new IntPtr(MaxButton);
        }
        return IntPtr.Zero;
    }

    void CloseClick(object sender,RoutedEventArgs e)=>SystemCommands.CloseWindow(Window.GetWindow(this));
    void MinClick(object sender,RoutedEventArgs e)=>SystemCommands.MinimizeWindow(Window.GetWindow(this));
    void MaxClick(object sender,RoutedEventArgs e)
    {
        var window=Window.GetWindow(this);
        if(window.WindowState==WindowState.Maximized)SystemCommands.RestoreWindow(window);
        else SystemCommands.MaximizeWindow(window);
    }
}
