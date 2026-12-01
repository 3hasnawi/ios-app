using System.IO;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using System.Windows.Threading;

namespace AnbarPayroll.Desktop;

public partial class MainWindow
{
    static ScrollViewer ArchivePageOrder(string[] paths)
    {
        const double rowHeight=70;
        var rows=new StackPanel();
        var view=new ScrollViewer{Content=rows,MaxHeight=rowHeight*3.5,AllowDrop=true,
            CanContentScroll=false,VerticalScrollBarVisibility=ScrollBarVisibility.Auto};
        var previews=new List<(string Path,Image Image)>();
        var numbers=new Dictionary<Border,TextBlock>();
        void Renumber(){
            for(int i=0;i<rows.Children.Count;i++){
                var row=(Border)rows.Children[i];
                paths[i]=(string)row.Tag;
                numbers[row].Text="صفحة "+(i+1);
            }
        }
        var attach=ArchivePageDrag(view,rows,rowHeight,Renumber);
        foreach(string path in paths){
            var line=new Grid{Margin=new Thickness(4,0,4,0)};
            line.ColumnDefinitions.Add(new(){Width=new GridLength(66)});
            line.ColumnDefinitions.Add(new(){Width=new GridLength(1,GridUnitType.Star)});
            line.ColumnDefinitions.Add(new(){Width=GridLength.Auto});
            var row=new Border{Child=line,Tag=path,Height=rowHeight,Background=Brushes.Transparent};
            var picture=new Image{Width=60,Height=60,Stretch=Stretch.Uniform,FlowDirection=FlowDirection.LeftToRight};
            RenderOptions.SetBitmapScalingMode(picture,BitmapScalingMode.HighQuality);
            line.Children.Add(picture);
            previews.Add((path,picture));
            var number=Text("",14,true);
            var name=Text(Path.GetFileName(path),12);
            name.TextTrimming=TextTrimming.CharacterEllipsis;name.TextWrapping=TextWrapping.NoWrap;
            name.ToolTip=Path.GetFileName(path);
            name.SetResourceReference(TextBlock.ForegroundProperty,"TextFillColorSecondaryBrush");
            var labels=Column(number,name);labels.Margin=new Thickness(8,0,8,0);
            labels.VerticalAlignment=VerticalAlignment.Center;
            Grid.SetColumn(labels,1);line.Children.Add(labels);
            numbers.Add(row,number);
            var grip=new CenteredIcon{Text=FluentIcons.Navigation};
            var handle=new Button{Content=grip,Width=36,Height=36,Padding=new Thickness(0),
                HorizontalContentAlignment=HorizontalAlignment.Center,
                Cursor=Cursors.SizeNS,VerticalAlignment=VerticalAlignment.Center,ToolTip="اسحب لتغيير الترتيب، أو استخدم السهمين ↑ و ↓"};
            AutomationProperties.SetName(handle,"تغيير ترتيب "+Path.GetFileName(path));
            Grid.SetColumn(handle,2);line.Children.Add(handle);
            attach(row,handle);
            rows.Children.Add(row);
        }
        Renumber();
        async void LoadThumbnails(object sender,RoutedEventArgs e){
            view.Loaded-=LoadThumbnails;
            foreach(var (path,image) in previews){
                if(!view.IsLoaded)break;
                try{
                    var bytes=await Task.Run(()=>BookImport.Thumbnail(path));
                    using var stream=new MemoryStream(bytes);
                    var thumb=new BitmapImage();
                    thumb.BeginInit();thumb.CacheOption=BitmapCacheOption.OnLoad;thumb.StreamSource=stream;thumb.EndInit();
                    thumb.Freeze();image.Source=thumb;
                }catch(Exception ex) when(ex is IOException or InvalidDataException or UnauthorizedAccessException){
                    image.ToolTip=ex.Message;
                }
            }
        }
        view.Loaded+=LoadThumbnails;
        return view;
    }

    static void MoveArchivePage(StackPanel rows,Border row,int index,Action renumber){
        int from=rows.Children.IndexOf(row);
        if(from==index || index<0 || index>=rows.Children.Count)return;
        rows.Children.RemoveAt(from);
        rows.Children.Insert(index,row);
        renumber();
        row.BringIntoView();
        InterfaceMotion.Reveal(row);
    }

    static Action<Border,Button> ArchivePageDrag(ScrollViewer view,StackPanel rows,double rowHeight,Action renumber)
    {
        Border? moving=null;
        var marker=new Border{Height=2,CornerRadius=new CornerRadius(1),IsHitTestVisible=false};
        marker.SetResourceReference(Border.BackgroundProperty,"AccentTextFillColorPrimaryBrush");
        Grid.SetColumnSpan(marker,3);

        int Slot(Point point)=>Math.Clamp((int)Math.Floor(point.Y/rowHeight+.5),0,rows.Children.Count);
        void Mark(int slot){
            bool last=slot==rows.Children.Count;
            Grid? target=slot<0 || rows.Children.Count==0?null:(Grid)((Border)rows.Children[last?slot-1:slot]).Child;
            if(marker.Parent!=target){
                (marker.Parent as Grid)?.Children.Remove(marker);
                target?.Children.Add(marker);
            }
            marker.VerticalAlignment=last?VerticalAlignment.Bottom:VerticalAlignment.Top;
        }
        var scroll=new DispatcherTimer{Interval=TimeSpan.FromMilliseconds(70)};
        scroll.Tick+=(_,_)=>{
            var point=Mouse.GetPosition(view);
            if(point.X<0 || point.X>view.ActualWidth || point.Y<0 || point.Y>view.ViewportHeight)return;
            int step=point.Y<22?-18:point.Y>view.ViewportHeight-22?18:0;
            if(step!=0){
                view.ScrollToVerticalOffset(view.VerticalOffset+step);
                Mark(Slot(Mouse.GetPosition(rows)));
            }
        };
        view.PreviewDragOver+=(_,e)=>{
            if(moving==null)return;
            Mark(Slot(e.GetPosition(rows)));e.Effects=DragDropEffects.Move;e.Handled=true;
        };
        view.DragLeave+=(_,_)=>Mark(-1);
        view.PreviewDrop+=(_,e)=>{
            if(moving==null)return;
            int slot=Slot(e.GetPosition(rows));
            int from=rows.Children.IndexOf(moving);
            MoveArchivePage(rows,moving,slot>from?slot-1:slot,renumber);
            e.Effects=DragDropEffects.Move;e.Handled=true;
        };

        return (row,handle)=>{
            Point start=default;
            handle.PreviewMouseLeftButtonDown+=(_,e)=>start=e.GetPosition(view);
            handle.PreviewMouseMove+=(_,e)=>{
                if(moving!=null || !handle.IsMouseCaptured || e.LeftButton!=MouseButtonState.Pressed)return;
                if(Math.Abs(e.GetPosition(view).Y-start.Y)<SystemParameters.MinimumVerticalDragDistance)return;
                moving=row;
                row.Opacity=SystemParameters.HighContrast?1:.75;
                try{
                    scroll.Start();
                    DragDrop.DoDragDrop(handle,new DataObject("ArchiveBookPageMove",true),DragDropEffects.Move);
                }finally{
                    scroll.Stop();Mark(-1);row.Opacity=1;moving=null;
                    if(handle.IsMouseCaptured)handle.ReleaseMouseCapture();
                }
            };
            handle.PreviewKeyDown+=(_,e)=>{
                if(e.Key is not (Key.Up or Key.Down))return;
                MoveArchivePage(rows,row,rows.Children.IndexOf(row)+(e.Key==Key.Up?-1:1),renumber);
                handle.Focus();e.Handled=true;
            };
        };
    }
}
