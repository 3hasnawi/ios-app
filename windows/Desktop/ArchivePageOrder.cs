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
        var view=new ScrollViewer{Content=rows,MaxHeight=rowHeight*3.5,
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
            var handle=new Button{Cursor=Cursors.SizeNS,VerticalAlignment=VerticalAlignment.Center,ToolTip="اسحب لتغيير الترتيب، أو استخدم السهمين ↑ و ↓"};
            SetButtonIcon(handle,FluentIcons.Navigation,36,17);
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
                    var thumb=await Task.Run(()=>{
                        using var stream=new MemoryStream(BookImport.Thumbnail(path));
                        var bitmap=BitmapFrame.Create(stream,BitmapCreateOptions.None,BitmapCacheOption.OnLoad);
                        bitmap.Freeze();
                        return bitmap;
                    });
                    if(!view.IsLoaded)break;
                    image.Source=thumb;
                }catch(Exception ex){
                    image.ToolTip=ex.Message;
                }
            }
        }
        view.Loaded+=LoadThumbnails;
        return view;
    }

    static void MoveArchivePage(StackPanel rows,Border row,int index,Action renumber){
        int from=rows.Children.IndexOf(row);
        if(from<0 || from==index || index<0 || index>=rows.Children.Count)return;
        rows.Children.RemoveAt(from);
        rows.Children.Insert(index,row);
        renumber();
        row.BringIntoView();
        InterfaceMotion.Reveal(row);
    }

    static Action<Border,Button> ArchivePageDrag(ScrollViewer view,StackPanel rows,double rowHeight,Action renumber)
    {
        Border? pressed=null;
        Point start=default;
        bool dragging=false;
        var markers=new Dictionary<Border,Border>();
        Border? visibleMarker=null;
        var scroll=new DispatcherTimer{Interval=TimeSpan.FromMilliseconds(70)};

        bool Inside(Point point)=>point.X>=0 && point.X<=view.ActualWidth && point.Y>=0 && point.Y<=view.ViewportHeight;
        int Slot()=>Math.Clamp((int)Math.Floor(Mouse.GetPosition(rows).Y/rowHeight+.5),0,rows.Children.Count);
        void Mark(int slot){
            Border? next=null;
            if(slot>=0 && rows.Children.Count>0){
                bool last=slot==rows.Children.Count;
                next=markers[(Border)rows.Children[last?slot-1:slot]];
                next.VerticalAlignment=last?VerticalAlignment.Bottom:VerticalAlignment.Top;
            }
            if(visibleMarker==next)return;
            if(visibleMarker!=null)visibleMarker.Visibility=Visibility.Collapsed;
            visibleMarker=next;
            if(next!=null)next.Visibility=Visibility.Visible;
        }
        void End(){
            scroll.Stop();
            Mark(-1);
            if(pressed!=null)pressed.Opacity=1;
            pressed=null;
            dragging=false;
            if(view.IsMouseCaptured)view.ReleaseMouseCapture();
        }
        scroll.Tick+=(_,_)=>{
            var point=Mouse.GetPosition(view);
            if(!Inside(point))return;
            int step=point.Y<22?-18:point.Y>view.ViewportHeight-22?18:0;
            if(step!=0){
                view.ScrollToVerticalOffset(view.VerticalOffset+step);
                Mark(Slot());
            }
        };
        view.PreviewMouseMove+=(_,e)=>{
            if(pressed==null)return;
            if(e.LeftButton!=MouseButtonState.Pressed){End();return;}
            var point=e.GetPosition(view);
            if(!dragging){
                if(Math.Abs(point.Y-start.Y)<SystemParameters.MinimumVerticalDragDistance)return;
                dragging=true;
                pressed.Opacity=SystemParameters.HighContrast?1:.75;
                scroll.Start();
            }
            Mark(Inside(point)?Slot():-1);
            e.Handled=true;
        };
        view.PreviewMouseLeftButtonUp+=(_,e)=>{
            if(pressed is not {} row)return;
            int slot=dragging && Inside(e.GetPosition(view))?Slot():-1;
            int from=rows.Children.IndexOf(row);
            End();
            if(slot>=0)MoveArchivePage(rows,row,slot>from?slot-1:slot,renumber);
            e.Handled=true;
        };
        view.LostMouseCapture+=(_,e)=>{if(ReferenceEquals(e.OriginalSource,view))End();};
        view.Unloaded+=(_,_)=>End();
        view.PreviewKeyDown+=(_,e)=>{
            if(pressed!=null && e.Key==Key.Escape){End();e.Handled=true;}
        };

        return (row,handle)=>{
            var marker=new Border{Height=2,CornerRadius=new CornerRadius(1),IsHitTestVisible=false,Visibility=Visibility.Collapsed};
            marker.SetResourceReference(Border.BackgroundProperty,"AccentTextFillColorPrimaryBrush");
            Grid.SetColumnSpan(marker,3);
            ((Grid)row.Child).Children.Add(marker);
            markers.Add(row,marker);
            handle.PreviewMouseLeftButtonDown+=(_,e)=>{
                handle.Focus();
                if(!view.CaptureMouse())return;
                pressed=row;
                start=e.GetPosition(view);
                e.Handled=true;
            };
            handle.PreviewKeyDown+=(_,e)=>{
                if(e.Key is not (Key.Up or Key.Down))return;
                MoveArchivePage(rows,row,rows.Children.IndexOf(row)+(e.Key==Key.Up?-1:1),renumber);
                handle.Focus();e.Handled=true;
            };
        };
    }
}
