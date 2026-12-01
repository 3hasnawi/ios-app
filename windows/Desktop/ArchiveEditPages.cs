using System.IO;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using Microsoft.Win32;
using PdfRaster=Windows.Data.Pdf.PdfDocument;

namespace AnbarPayroll.Desktop;

public partial class MainWindow
{
    sealed record ArchiveEditorPage(int PdfNumber,TextBlock Label,Button Grip);

    static Button ArchiveIconButton(string icon,string title)
    {
        var button=new Button{Content=new CenteredIcon{Text=icon,FontSize=17},Width=34,Height=34,MinHeight=0,
            Padding=new Thickness(0),Margin=new Thickness(2),HorizontalContentAlignment=HorizontalAlignment.Center,
            VerticalContentAlignment=VerticalAlignment.Center,ToolTip=title};
        AutomationProperties.SetName(button,title);
        return button;
    }

    FrameworkElement ArchiveEditPages(ArchivedBook book,out Func<Func<byte[]>?> preparePages)
    {
        const double rowHeight=78;
        var rows=new StackPanel();
        var plus=ArchiveIconButton(FluentIcons.Add,"إضافة صفحة");
        plus.HorizontalAlignment=HorizontalAlignment.Center;
        plus.IsEnabled=false;
        var view=new ScrollViewer{Content=Column(rows,plus),MaxHeight=375,AllowDrop=true,
            VerticalScrollBarVisibility=ScrollBarVisibility.Auto,HorizontalScrollBarVisibility=ScrollBarVisibility.Disabled};
        byte[]? currentPdf=null;
        var lifetime=new CancellationTokenSource();
        var token=lifetime.Token;
        view.Unloaded+=(_,_)=>lifetime.Cancel();
        preparePages=()=>{
            if(currentPdf is not {} pdf)return null;
            var order=rows.Children.Cast<Border>().Select(row=>((ArchiveEditorPage)row.Tag).PdfNumber).ToArray();
            if(order.Length==book.Pages && order.SequenceEqual(Enumerable.Range(1,book.Pages)))return null;
            return ()=>BookImport.Reorder(pdf,order);
        };

        void Renumber(){
            for(int i=0;i<rows.Children.Count;i++){
                var page=(ArchiveEditorPage)((Border)rows.Children[i]).Tag;
                string label="صفحة "+(i+1);
                page.Label.Text=label;
                page.Grip.IsEnabled=rows.Children.Count>1;
                AutomationProperties.SetName(page.Grip,label+" · "+page.Grip.ToolTip);
            }
        }
        var attach=ArchivePageDrag(view,rows,rowHeight,Renumber);
        async Task AddRows(byte[] pdf,int count){
            var images=new List<Image>();
            for(int i=0;i<count;i++){
                var line=new Grid{Margin=new Thickness(4,0,4,0)};
                line.ColumnDefinitions.Add(new(){Width=new GridLength(57)});
                line.ColumnDefinitions.Add(new(){Width=new GridLength(1,GridUnitType.Star)});
                line.ColumnDefinitions.Add(new(){Width=GridLength.Auto});
                var picture=new Image{Width=47,Height=61,Stretch=Stretch.Uniform,FlowDirection=FlowDirection.LeftToRight};
                RenderOptions.SetBitmapScalingMode(picture,BitmapScalingMode.HighQuality);
                images.Add(picture);line.Children.Add(picture);
                var label=Text("",14,true);
                label.Margin=new Thickness(6,0,6,0);label.VerticalAlignment=VerticalAlignment.Center;
                Grid.SetColumn(label,1);line.Children.Add(label);
                var grip=ArchiveIconButton(FluentIcons.Navigation,"اسحب لتغيير الترتيب، أو استخدم السهمين ↑ و ↓");
                grip.Cursor=Cursors.SizeNS;
                grip.VerticalAlignment=VerticalAlignment.Center;
                Grid.SetColumn(grip,2);line.Children.Add(grip);
                var row=new Border{Child=line,Height=rowHeight,BorderThickness=new Thickness(0,0,0,1),
                    Tag=new ArchiveEditorPage(rows.Children.Count+1,label,grip)};
                row.SetResourceReference(Border.BorderBrushProperty,"DeskLine");
                attach(row,grip);rows.Children.Add(row);
            }
            Renumber();
            try{
                using var stream=new MemoryStream(pdf,false).AsRandomAccessStream();
                var document=await PdfRaster.LoadFromStreamAsync(stream);
                for(int i=0;i<images.Count;i++){
                    token.ThrowIfCancellationRequested();
                    var png=await ArchivePageReader.RenderPage(document,i,token,180);
                    using var imageStream=new MemoryStream(png,false);
                    var bitmap=BitmapFrame.Create(imageStream,BitmapCreateOptions.None,BitmapCacheOption.OnLoad);
                    bitmap.Freeze();images[i].Source=bitmap;
                }
            }catch(OperationCanceledException) when(token.IsCancellationRequested){}
            catch(Exception ex){if(!token.IsCancellationRequested)view.ToolTip="تعذّرت معاينة الصور المصغرة. "+ex.Message;}
        }
        async void Load(object sender,RoutedEventArgs args){
            view.Loaded-=Load;
            try{
                currentPdf=await Task.Run(()=>store.ReadBook(book),token);
                token.ThrowIfCancellationRequested();
                plus.IsEnabled=true;
                await AddRows(currentPdf,book.Pages);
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
                int count=rows.Children.Count;
                var (extra,merged)=await Task.Run(()=>{
                    var added=BookImport.Read(paths);
                    return (added,BookImport.Append(original,count,added));
                },token);
                token.ThrowIfCancellationRequested();
                currentPdf=merged.Pdf;
                thumbnails=AddRows(extra,merged.AddedPages);
                view.UpdateLayout();view.ScrollToEnd();
            }catch(Exception ex){if(!token.IsCancellationRequested){owner.IsEnabled=true;DeskMessage.Show(owner,ex.Message,"تعذّرت إضافة الصفحات");}}
            finally{if(!token.IsCancellationRequested)owner.IsEnabled=true;}
            if(thumbnails!=null)await thumbnails;
        };
        return view;
    }
}
