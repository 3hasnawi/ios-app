using System.IO;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using Microsoft.Win32;
using PdfRaster=Windows.Data.Pdf.PdfDocument;

namespace AnbarPayroll.Desktop;

public partial class MainWindow
{
    ScrollViewer ArchiveEditPages(ArchivedBook book,Action<byte[]> stage)
    {
        var rows=new StackPanel();
        var plus=new Button{Content=new CenteredIcon{Text=FluentIcons.Add},Width=40,Height=40,Padding=new Thickness(0),
            Margin=new Thickness(0,5,0,4),HorizontalAlignment=HorizontalAlignment.Center,
            HorizontalContentAlignment=HorizontalAlignment.Center,ToolTip="إضافة صفحة",IsEnabled=false};
        AutomationProperties.SetName(plus,"إضافة صفحة");
        var view=new ScrollViewer{Content=Column(rows,plus),MaxHeight=250,
            VerticalScrollBarVisibility=ScrollBarVisibility.Auto,HorizontalScrollBarVisibility=ScrollBarVisibility.Disabled};
        var lifetime=new CancellationTokenSource();
        var token=lifetime.Token;
        view.Unloaded+=(_,_)=>lifetime.Cancel();
        byte[]? currentPdf=null;

        async Task Thumbnails(byte[] pdf,int start,int count){
            using var stream=new MemoryStream(pdf,false).AsRandomAccessStream();
            var document=await PdfRaster.LoadFromStreamAsync(stream);
            for(int i=0;i<count;i++){
                token.ThrowIfCancellationRequested();
                var png=await ArchivePageReader.RenderPage(document,i,token,224);
                using var imageStream=new MemoryStream(png,false);
                var bitmap=BitmapFrame.Create(imageStream,BitmapCreateOptions.None,BitmapCacheOption.OnLoad);
                bitmap.Freeze();
                var row=(StackPanel)rows.Children[start+i];
                ((Image)row.Children[0]).Source=bitmap;
            }
        }
        async Task ThumbnailsForNewRows(byte[] pdf,int count){
            int start=rows.Children.Count;
            for(int i=0;i<count;i++){
                var row=new StackPanel{Orientation=Orientation.Horizontal,Margin=new Thickness(3)};
                row.Children.Add(new Image{Width=108,Height=86,Stretch=Stretch.Uniform,FlowDirection=FlowDirection.LeftToRight});
                row.Children.Add(Text("صفحة "+(start+i+1),14,true));
                rows.Children.Add(row);
            }
            try{await Thumbnails(pdf,start,count);}
            catch(OperationCanceledException) when(token.IsCancellationRequested){}
            catch(Exception ex){if(!token.IsCancellationRequested)view.ToolTip="تعذرت معاينة الصور المصغرة. "+ex.Message;}
        }
        async void Load(object sender,RoutedEventArgs args){
            view.Loaded-=Load;
            try{
                currentPdf=await Task.Run(()=>store.ReadBook(book),token);
                token.ThrowIfCancellationRequested();
                plus.IsEnabled=true;
                await ThumbnailsForNewRows(currentPdf,book.Pages);
            }catch(Exception ex){if(!token.IsCancellationRequested)DeskMessage.Show(Window.GetWindow(view),ex.Message,"تعذّر فتح صفحات الكتاب");}
        }
        view.Loaded+=Load;
        plus.Click+=async (_,_)=>{
            if(currentPdf==null || Window.GetWindow(view) is not {} owner)return;
            var picker=new OpenFileDialog{Title="إضافة صفحات إلى الكتاب",Multiselect=true,
                Filter="صور JPEG أو ملف PDF|*.jpg;*.jpeg;*.pdf|صور JPEG|*.jpg;*.jpeg|ملف PDF|*.pdf"};
            if(picker.ShowDialog(owner)!=true)return;
            Task? thumbnails=null;
            owner.IsEnabled=false;
            try{
                var paths=BookImport.PageOrder(picker.FileNames);
                var original=currentPdf;
                int pageCount=rows.Children.Count;
                var (extra,merged)=await Task.Run(()=>{
                    var added=BookImport.Read(paths);
                    return (added,BookImport.Append(original,pageCount,added));
                },token);
                token.ThrowIfCancellationRequested();
                currentPdf=merged.Pdf;
                stage(currentPdf);
                thumbnails=ThumbnailsForNewRows(extra,merged.AddedPages);
                view.UpdateLayout();view.ScrollToEnd();

            }catch(Exception ex){if(!token.IsCancellationRequested){owner.IsEnabled=true;DeskMessage.Show(owner,ex.Message,"تعذّرت إضافة الصفحات");}}
            finally{if(!token.IsCancellationRequested)owner.IsEnabled=true;}
            if(thumbnails!=null)await thumbnails;
        };
        return view;
    }
}
