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

    static void WaitForComposition(Window window)
    {
        var frame=new DispatcherFrame();
        var timer=new DispatcherTimer(DispatcherPriority.Background,window.Dispatcher){Interval=TimeSpan.FromMilliseconds(350)};
        timer.Tick+=(_,_)=>{timer.Stop();frame.Continue=false;};
        timer.Start();Dispatcher.PushFrame(frame);DwmFlush();
    }

    static void Save(BitmapSource bitmap,string file){
        var output=Environment.GetEnvironmentVariable("FLYOUT_PREVIEWS");
        if(output==null)return;
        Directory.CreateDirectory(output);
        var encoder=new PngBitmapEncoder();encoder.Frames.Add(BitmapFrame.Create(bitmap));
        using var stream=File.Create(Path.Combine(output,file));encoder.Save(stream);
    }

    internal static void CaptureWindow(Window window,string filename)
    {
        Present(window);
        WaitForComposition(window);
        if(!GetWindowRect(new WindowInteropHelper(window).Handle,out var bounds))
            throw new InvalidOperationException("Missing window bounds");
        Save(Screen(bounds,0),filename);
    }

    internal static void CaptureMenu(Window owner,FrameworkElement anchor,FrameworkElement menu,string filename)
    {
        Present(owner);WaitForComposition(owner);
        Rect BoundsOnScreen(FrameworkElement e)=>new(e.PointToScreen(new Point()),e.PointToScreen(new Point(e.ActualWidth,e.ActualHeight)));
        var bounds=Rect.Union(BoundsOnScreen(anchor),BoundsOnScreen(menu));
        Save(Screen(new Bounds{Left=(int)Math.Floor(bounds.Left),Top=(int)Math.Floor(bounds.Top),
            Right=(int)Math.Ceiling(bounds.Right),Bottom=(int)Math.Ceiling(bounds.Bottom)},6),filename);
    }

    internal static bool DocumentPainted(LetterWindow editor)
    {
        // Navigation can finish before the PDF paints. Sample inside the page,
        // excluding viewer chrome, and require the fixture's gold emblem and ink.
        var viewer=editor.PreviewSurface;
        if(!viewer.IsVisible || viewer.ActualWidth<100 || viewer.ActualHeight<150)return false;
        var rect=new Rect(viewer.PointToScreen(new Point()),viewer.PointToScreen(new Point(viewer.ActualWidth,viewer.ActualHeight)));
        var pane=new Bounds{Left=(int)(rect.Left+rect.Width*.12),Right=(int)(rect.Right-rect.Width*.12),
            Top=(int)(rect.Top+rect.Height*.15),Bottom=(int)(rect.Bottom-rect.Height*.1)};
        return HasDocumentContent(Screen(pane,0));
    }

    internal static async Task<bool> BrowserPainted(LetterWindow editor)
    {
        var viewer=(Microsoft.Web.WebView2.Wpf.WebView2CompositionControl)editor.PreviewSurface;
        if(!viewer.IsVisible || viewer.ActualWidth<100 || viewer.ActualHeight<150)return false;
        using var stream=new MemoryStream();
        await viewer.CoreWebView2.CapturePreviewAsync(Microsoft.Web.WebView2.Core.CoreWebView2CapturePreviewImageFormat.Png,stream);
        stream.Position=0;
        var raw=BitmapFrame.Create(stream,BitmapCreateOptions.None,BitmapCacheOption.OnLoad);
        var crop=new Int32Rect((int)(raw.PixelWidth*.12),(int)(raw.PixelHeight*.15),
            (int)(raw.PixelWidth*.76),(int)(raw.PixelHeight*.75));
        return HasDocumentContent(new FormatConvertedBitmap(new CroppedBitmap(raw,crop),PixelFormats.Bgr32,null,0));
    }

    static bool HasDocumentContent(BitmapSource frame)
    {
        int stride=frame.PixelWidth*4;
        var pixels=new byte[stride*frame.PixelHeight];
        frame.CopyPixels(pixels,stride,0);
        int samples=0,white=0,ink=0,gold=0;
        for(int y=0;y<frame.PixelHeight;y+=2)for(int x=0;x<frame.PixelWidth;x+=2){
            int i=y*stride+4*x;
            int b=pixels[i],g=pixels[i+1],r=pixels[i+2];
            if(b>247 && g>247 && r>247)white++;
            if(r>170 && g>90 && b<90)gold++;
            if(y>frame.PixelHeight/2 && r<130 && g<130 && b<130)ink++;
            samples++;
        }
        return white>samples/2 && gold>10 && ink>30;
    }

    // نرسم محتوى نافذة الاختبار وحدها دون التقاط أي جزء من سطح المكتب.
    internal static void RenderSurface(Window window,string filename)
    {
        Verify(window);
        var edge=(FlyoutSurface)window.Template.FindName("FlyoutEdge",window);
        int w=(int)Math.Ceiling(edge.ActualWidth),h=(int)Math.Ceiling(edge.ActualHeight);
        var layer=new RenderTargetBitmap(w,h,96,96,PixelFormats.Pbgra32);
        layer.Render(edge);
        var frame=new DrawingVisual();
        using(var draw=frame.RenderOpen()){
            if(edge.FlowDirection==FlowDirection.RightToLeft)draw.PushTransform(new MatrixTransform(-1,0,0,1,w,0));
            draw.DrawImage(layer,new Rect(0,0,w,h));
        }
        var image=new RenderTargetBitmap(w,h,96,96,PixelFormats.Pbgra32);
        image.Render(frame);Save(image,filename);
    }

    public static void Verify(Window window,string? filename=null)
    {
        Present(window);
        var edge=(FlyoutSurface)window.Template.FindName("FlyoutEdge",window);
        // قد يصل ContentRendered قبل نهاية حركة الفتح. نقيس الحدود بعد استقرار الحجم والشفافية.
        if(edge.Opacity<1 || !edge.RenderTransform.Value.IsIdentity)WaitForComposition(window);
        if (!ReferenceEquals(edge.BorderBrush, window.FindResource("DeskFlyoutRim")) || edge.BorderThickness != new Thickness(1))
            throw new InvalidOperationException("Unexpected flyout rim");
        var title=(System.Windows.Controls.TextBlock)window.Template.FindName("FlyoutCaption",window);
        if(window is ActionWindow flyout && (title.IsVisible!=flyout.ShowFlyoutCaption ||
            title.IsVisible && (title.TextAlignment!=TextAlignment.Center || title.Background!=null ||
                Math.Abs(title.ActualWidth-edge.ActualWidth+2)>2 || title.Text!=flyout.Title)))
            throw new InvalidOperationException("Unexpected separate or misaligned flyout caption");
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
        WaitForComposition(window);
        var displayed=Screen(r,pad);
        edge.Opacity=0;
        BitmapSource backdrop;
        try{WaitForComposition(window);backdrop=Screen(r,pad);}
        finally{edge.Opacity=1;WaitForComposition(window);}
        int width=r.Right-r.Left,height=r.Bottom-r.Top;
        int stride=displayed.PixelWidth*4;
        var visiblePixels=new byte[stride*displayed.PixelHeight];
        var backgroundPixels=new byte[visiblePixels.Length];
        displayed.CopyPixels(visiblePixels,stride,0);
        backdrop.CopyPixels(backgroundPixels,stride,0);
        int Difference(int x,int y){
            int offset=(y+pad)*stride+(x+pad)*4;
            int difference=0;
            for(int i=offset;i<offset+3;i++)
                difference=Math.Max(difference,Math.Abs(visiblePixels[i]-backgroundPixels[i]));
            return difference;
        }
        foreach(int x in new[]{1,width-2})foreach(int y in new[]{1,height-2})
            if(Difference(x,y)>3)throw new InvalidOperationException($"Desktop shows a filled corner at {x},{y}");
        Save(displayed,filename);
        // A flat title can match the background in dark mode. Sample the actual controls as well.
        int changedSamples=0;
        for(int y=8;y<height-8;y+=8)
            for(int x=8;x<width-8;x+=8)
                if(Difference(x,y)>=20)changedSamples++;
        if(changedSamples<5){
            Save(backdrop,"baseline-"+filename);
            throw new InvalidOperationException($"Only {changedSamples} desktop samples distinguish the window from its backdrop");
        }
    }
}
