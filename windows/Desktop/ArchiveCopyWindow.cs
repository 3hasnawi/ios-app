using System.IO;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using System.Windows.Shapes;
using PdfRaster=Windows.Data.Pdf.PdfDocument;

namespace AnbarPayroll.Desktop;

internal sealed class ArchiveCopyWindow : Window
{
    readonly Canvas page=new(){FlowDirection=FlowDirection.LeftToRight,Cursor=Cursors.Cross};
    readonly Rectangle outline=new(){Stroke=Brushes.DodgerBlue,StrokeThickness=3,Fill=new SolidColorBrush(Color.FromArgb(40,30,144,255)),IsHitTestVisible=false};
    readonly ComboBox pages=new(){MinWidth=76,Margin=new Thickness(6)};
    readonly TextBox text=new(){MinWidth=240,Margin=new Thickness(6),MaxHeight=85,AcceptsReturn=true,TextWrapping=TextWrapping.Wrap};
    readonly TextBlock hint=new(){Margin=new Thickness(6),VerticalAlignment=VerticalAlignment.Center,TextWrapping=TextWrapping.Wrap};
    readonly CancellationTokenSource lifetime=new();
    readonly Button copy;
    PdfRaster? document;
    byte[]? image;
    Point? start;
    int generation;

    internal ArchiveCopyWindow(byte[] bytes,int initialPage)
    {
        Title="نسخ من الصفحة";Width=810;Height=730;MinHeight=360;MinWidth=440;
        WindowStartupLocation=WindowStartupLocation.CenterOwner;FlowDirection=FlowDirection.RightToLeft;
        var layout=new DockPanel{Margin=new Thickness(12)};
        var header=new WrapPanel();
        header.Children.Add(new TextBlock{Text="الصفحة",VerticalAlignment=VerticalAlignment.Center});
        header.Children.Add(pages);header.Children.Add(hint);DockPanel.SetDock(header,Dock.Top);layout.Children.Add(header);
        var footer=new DockPanel();
        copy=MainWindow.ButtonFor("نسخ",Copy,FluentIcons.Document,true);copy.IsEnabled=false;
        DockPanel.SetDock(copy,Dock.Left);footer.Children.Add(copy);footer.Children.Add(text);
        DockPanel.SetDock(footer,Dock.Bottom);layout.Children.Add(footer);
        layout.Children.Add(new Viewbox{Child=page,Stretch=Stretch.Uniform,FlowDirection=FlowDirection.LeftToRight});
        Content=layout;hint.Text="جارٍ فتح الصفحة…";text.IsEnabled=false;
        System.Windows.Automation.AutomationProperties.SetName(text,"النص المحدد · راجعه قبل النسخ");
        text.TextChanged+=(_,_)=>copy.IsEnabled=text.IsEnabled && !string.IsNullOrWhiteSpace(text.Text);
        pages.SelectionChanged+=async (_,_)=>await ShowPage();
        page.MouseLeftButtonDown+=(_,e)=>{
            if(image==null)return;
            generation++;start=e.GetPosition(page);text.Clear();text.IsEnabled=false;
            page.CaptureMouse();Draw(start.Value);
        };
        page.MouseMove+=(_,e)=>{if(start.HasValue)Draw(e.GetPosition(page));};
        page.MouseLeftButtonUp+=async (_,e)=>{
            if(!start.HasValue)return;
            var area=Draw(e.GetPosition(page));
            start=null;page.ReleaseMouseCapture();
            if(area.Width>=4 && area.Height>=4 && image is {} png)await Read(png,area);
        };
        page.LostMouseCapture+=(_,_)=>start=null;
        Closed+=(_,_)=>{generation++;lifetime.Cancel();};
        Loaded+=async (_,_)=>{
            try{
                // يحتفظ مسار العرض بالتدفق مفتوحاً طوال بقاء النافذة.
                var stream=new MemoryStream(bytes,false).AsRandomAccessStream();
                Closed+=(_,_)=>stream.Dispose();
                document=await PdfRaster.LoadFromStreamAsync(stream);
                if(lifetime.IsCancellationRequested)return;
                pages.ItemsSource=Enumerable.Range(1,(int)document.PageCount);
                pages.SelectedIndex=Math.Clamp(initialPage-1,0,(int)document.PageCount-1);
            }catch(Exception ex){if(!lifetime.IsCancellationRequested)hint.Text=ex.Message;}
        };
    }
    async Task ShowPage()
    {
        if(document==null || pages.SelectedIndex<0)return;
        int request=++generation,number=pages.SelectedIndex;
        start=null;image=null;page.Children.Clear();text.Clear();text.IsEnabled=false;
        hint.Text="جارٍ فتح الصفحة…";
        try{
            var png=await ArchivePageReader.RenderPage(document,number,lifetime.Token);
            if(request!=generation)return;
            using var input=new MemoryStream(png,false);
            var bitmap=BitmapFrame.Create(input,BitmapCreateOptions.None,BitmapCacheOption.OnLoad);
            page.Width=bitmap.PixelWidth;page.Height=bitmap.PixelHeight;
            page.Children.Add(new Image{Source=bitmap,Width=page.Width,Height=page.Height,Stretch=Stretch.Fill});
            outline.Width=outline.Height=0;page.Children.Add(outline);image=png;
            hint.Text="اسحب حول النص أو الرقم لنسخه";
        }catch(Exception ex){if(request==generation)hint.Text=ex.Message;}
    }
    Rect Draw(Point end)
    {
        var bounded=new Point(Math.Clamp(end.X,0,page.Width),Math.Clamp(end.Y,0,page.Height));
        var area=new Rect(start!.Value,bounded);
        Canvas.SetLeft(outline,area.Left);Canvas.SetTop(outline,area.Top);outline.Width=area.Width;outline.Height=area.Height;
        return area;
    }
    async Task Read(byte[] png,Rect area)
    {
        int request=++generation;
        hint.Text="قراءة التحديد…";
        try{
            var result=await Task.Run(()=>{
                using var reader=new ArchivePageReader();
                return reader.ReadRegion(png,new Tesseract.Rect((int)area.X,(int)area.Y,(int)area.Width,(int)area.Height));
            },lifetime.Token);
            if(request!=generation)return;
            text.IsEnabled=true;text.Text=result;
            hint.Text=result.Length>0?"راجع النص قبل نسخه":"تعذّرت قراءة التحديد. يمكنك إدخال الرقم يدوياً.";
        }catch(Exception ex){if(request==generation){text.IsEnabled=true;hint.Text=ex.Message;}}
    }
    void Copy()
    {
        try{Clipboard.SetText(text.Text,TextDataFormat.UnicodeText);Close();}
        catch(System.Runtime.InteropServices.ExternalException){hint.Text="الحافظة مشغولة. أعد الضغط على نسخ.";}
    }
}
