using System.IO;
using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using System.Windows.Threading;
using AnbarPayroll.Desktop;

internal static class FlyoutPreview
{
    [StructLayout(LayoutKind.Sequential)]
    struct Bounds { public int Left, Top, Right, Bottom; }

    [DllImport("user32.dll")] static extern bool GetWindowRect(IntPtr hwnd,out Bounds r);
    [DllImport("user32.dll")] static extern IntPtr GetDC(IntPtr hwnd);
    [DllImport("user32.dll")] static extern int ReleaseDC(IntPtr hwnd,IntPtr dc);
    [DllImport("gdi32.dll")] static extern IntPtr CreateCompatibleDC(IntPtr dc);
    [DllImport("gdi32.dll")] static extern IntPtr CreateCompatibleBitmap(IntPtr dc,int width,int height);
    [DllImport("gdi32.dll")] static extern IntPtr SelectObject(IntPtr dc,IntPtr obj);
    [DllImport("gdi32.dll")] static extern bool BitBlt(IntPtr dst,int x,int y,int width,int height,IntPtr src,int srcX,int srcY,uint op);
    [DllImport("gdi32.dll")] static extern bool DeleteObject(IntPtr obj);
    [DllImport("gdi32.dll")] static extern bool DeleteDC(IntPtr dc);
    [DllImport("dwmapi.dll")] static extern int DwmFlush();

    static BitmapSource Screen(Bounds r,int pad)
    {
        int w=r.Right-r.Left+2*pad,h=r.Bottom-r.Top+2*pad;
        var screen=GetDC(IntPtr.Zero);
        var dc=CreateCompatibleDC(screen);
        var bmp=CreateCompatibleBitmap(screen,w,h);
        var previous=SelectObject(dc,bmp);
        try{
            if(!BitBlt(dc,0,0,w,h,screen,r.Left-pad,r.Top-pad,0x40CC0020))
                throw new InvalidOperationException("Desktop capture failed");
            var pixels=Imaging.CreateBitmapSourceFromHBitmap(bmp,IntPtr.Zero,Int32Rect.Empty,BitmapSizeOptions.FromEmptyOptions());
            return new FormatConvertedBitmap(pixels,PixelFormats.Bgr32,null,0);
        }finally{
            SelectObject(dc,previous);DeleteObject(bmp);DeleteDC(dc);ReleaseDC(IntPtr.Zero,screen);
        }
    }

    static void Present(Window window)
    {
        window.UpdateLayout();
        // Process WPF's render queue before sampling the desktop compositor.
        window.Dispatcher.Invoke(()=>{},DispatcherPriority.ApplicationIdle);
        DwmFlush();DwmFlush();
    }

    public static void Verify(Window window,string? filename=null)
    {
        Present(window);
        var edge=(FlyoutSurface)window.Template.FindName("FlyoutEdge",window);
        var hwnd=new WindowInteropHelper(window).Handle;
        if(!GetWindowRect(hwnd,out var r))throw new InvalidOperationException("Missing window bounds");
        var edgeBounds=new Rect(edge.PointToScreen(new Point()),edge.PointToScreen(new Point(edge.ActualWidth,edge.ActualHeight)));
        if(Math.Abs(edgeBounds.Left-r.Left)>1 || Math.Abs(edgeBounds.Top-r.Top)>1 ||
           Math.Abs(edgeBounds.Right-r.Right)>1 || Math.Abs(edgeBounds.Bottom-r.Bottom)>1)
            throw new InvalidOperationException($"Visible surface does not fit the HWND: {edgeBounds} vs {r.Left},{r.Top},{r.Right},{r.Bottom}");

        // Exercise anti-aliasing and fully transparent corners at multiple raster scales.
        foreach(double scale in new[]{1d,1.25,1.5,1.75,2}){
            int w=(int)Math.Ceiling(edge.ActualWidth*scale),h=(int)Math.Ceiling(edge.ActualHeight*scale);
            var layer=new RenderTargetBitmap(w,h,96*scale,96*scale,PixelFormats.Pbgra32);
            layer.Render(edge);
            byte[] pixel=new byte[4];
            byte Alpha(int x,int y){layer.CopyPixels(new Int32Rect(x,y,1,1),pixel,4,0);return pixel[3];}
            foreach(int x in new[]{1,w-3})foreach(int y in new[]{1,h-3})
                if(Alpha(x,y)!=0)throw new InvalidOperationException($"Opaque corner at {scale}x: {x},{y}");
            if(Alpha(w/2,4)!=255)throw new InvalidOperationException("Missing flyout surface");
        }
        if(filename==null)return;

        const int pad=16;
        var displayed=Screen(r,pad);
        edge.Opacity=0;
        BitmapSource backdrop;
        try{Present(window);backdrop=Screen(r,pad);}
        finally{edge.Opacity=1;Present(window);}
        int width=r.Right-r.Left,height=r.Bottom-r.Top;
        int Difference(int x,int y){
            var pos=new Int32Rect(x+pad,y+pad,1,1);var a=new byte[4];var b=new byte[4];
            displayed.CopyPixels(pos,a,4,0);backdrop.CopyPixels(pos,b,4,0);
            return Enumerable.Range(0,3).Max(i=>Math.Abs(a[i]-b[i]));
        }
        foreach(int x in new[]{1,width-2})foreach(int y in new[]{1,height-2})
            if(Difference(x,y)>3)throw new InvalidOperationException($"Desktop shows a filled corner at {x},{y}");
        if(Difference(width/2,8)<10)
            throw new InvalidOperationException("Desktop capture did not distinguish the flyout from its backdrop");
        var output=Environment.GetEnvironmentVariable("FLYOUT_PREVIEWS");
        if(output==null)return;
        Directory.CreateDirectory(output);
        var encoder=new PngBitmapEncoder();encoder.Frames.Add(BitmapFrame.Create(displayed));
        using var stream=File.Create(Path.Combine(output,filename));encoder.Save(stream);
    }
}
