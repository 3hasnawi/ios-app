using Microsoft.Win32;
using System.Diagnostics;
using System.IO;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Threading;

namespace AnbarPayroll.Desktop;

public partial class AdasaDesk : UserControl, IDisposable
{
    readonly DispatcherTimer timer=new(){Interval=TimeSpan.FromMinutes(5)};
    AdasaIndex? index;
    LensScope scope=new([]);
    LensFolder[] roots=[];
    CancellationTokenSource? scan,search,preview;
    Task running=Task.CompletedTask;
    List<LensMark> marks=[];
    int position;
    double zoom=1;
    bool paused,disposed,binding;
    bool Active=>roots.Length>0;
    public AdasaDesk():this(null) {}
    internal AdasaDesk(string? indexRoot){
        InitializeComponent();
        try{
            index=new AdasaIndex(indexRoot??AdasaIndex.Home(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData)));
            scope=index.Load();
        }catch{State.Text="تعذّر فتح فهرس عدسة المحلي";IsEnabled=false;return;}
        LoadFolders();
        Query.TextChanged+=(_,_)=>Lookup();
        Folders.SelectionChanged+=(_,_)=>Lookup();
        Kind.SelectionChanged+=(_,_)=>Lookup();
        Dates.SelectionChanged+=(_,_)=>Lookup();
        timer.Tick+=(_,_)=>{if(!paused&&Active&&running.IsCompleted)Start();};
        Loaded+=(_,_)=>{Lookup();Query.Focus();};
        Unloaded+=(_,_)=>{search?.Cancel();preview?.Cancel();Photo.Source=null;};
        timer.Start();Start();
    }
    void LoadFolders(){
        roots=scope.Folders.Where(f=>f.Enabled).ToArray();
        Folders.ItemsSource=new[]{"كل المجلدات"}.Concat(roots.Select(r=>Path.GetFileName(r.Path) is {Length:>0} name?name:r.Path)).ToArray();
        Folders.SelectedIndex=0;
        Refresh.IsEnabled=Active;
    }
    void Start(){
        if(disposed||index==null)return;
        scan?.Cancel();scan=new();paused=false;
        Refresh.Content="إيقاف مؤقت";State.Text="جارٍ حصر الملفات…";Progress.IsIndeterminate=true;
        running=Run(running,index,scope,scan.Token);
    }
    async Task Run(Task previous,AdasaIndex db,LensScope current,CancellationToken token){
        try{
            await previous;
            token.ThrowIfCancellationRequested();
            var stamp=Stopwatch.StartNew();
            var live=new Progress<LensProgress>(s=>{
                if(token.IsCancellationRequested)return;
                Progress.IsIndeterminate=false;Progress.Maximum=Math.Max(1,s.Total);Progress.Value=s.Done;
                State.Text=$"المفهرس {s.Indexed:N0}  ·  تمت معالجة {s.Done:N0} من {s.Total:N0}  ·  المتبقي {s.Total-s.Done:N0}";
                if(stamp.Elapsed.TotalSeconds>=5&&IsLoaded){stamp.Restart();Lookup();}
            });
            var final=await Task.Run(()=>{
                using var reader=new AdasaReader();
                var throttle=Stopwatch.StartNew();
                return db.Scan(current,reader.Read,s=>{
                    if(s.Done==0||throttle.ElapsedMilliseconds>=350){((IProgress<LensProgress>)live).Report(s);throttle.Restart();}
                },token);
            },token);
            if(token.IsCancellationRequested)return;
            State.Text=!Active?"اختر مجلداً للبدء":$"المفهرس {final.Indexed:N0} ملف  ·  جديد أو معدّل {final.Changed:N0}"+
                (final.Skipped>0?$"  ·  متخطّى {final.Skipped:N0}":"")+(final.Errors>0?$"  ·  تعذّرت قراءة {final.Errors:N0}":"");
            if(IsLoaded)Lookup();
        }catch(OperationCanceledException){}
        catch{if(!token.IsCancellationRequested)State.Text="تعذّرت الفهرسة، راجع صلاحيات المجلدات وأعد المحاولة";}
        finally{if(!token.IsCancellationRequested){Progress.IsIndeterminate=false;Progress.Value=0;Refresh.Content="تحديث الفهرس";}}
    }
    void RefreshClick(object sender,RoutedEventArgs e){
        if(running.IsCompleted||paused){Start();return;}
        scan?.Cancel();paused=true;State.Text="الفهرسة متوقفة مؤقتاً";Refresh.Content="استئناف";Progress.IsIndeterminate=false;
        Lookup();
    }
    async void Lookup(){
        if(disposed||index==null||!IsLoaded)return;
        search?.Cancel();search=new();var token=search.Token;
        string text=Query.Text;
        string? dir=roots.ElementAtOrDefault(Folders.SelectedIndex-1)?.Path;
        int kind=Kind.SelectedIndex,days=new[]{0,1,7,30,365}.ElementAtOrDefault(Dates.SelectedIndex);
        var current=scope;
        try{
            await Task.Delay(160,token);
            var items=await Task.Run(()=>index.Search(current,text,dir,kind,days,token),token);
            token.ThrowIfCancellationRequested();
            Count.Text=$"{(text.Length>0?"نتائج البحث":"الملفات")}   {items.Count:N0}";
            var old=Results.SelectedItem as LensHit;
            var chosen=items.FirstOrDefault(i=>i.Path==old?.Path)??items.FirstOrDefault();
            binding=true;
            try{Results.ItemsSource=items;Results.SelectedItem=chosen;}finally{binding=false;}
            if(chosen!=null)Results.ScrollIntoView(chosen);
            if(chosen==null||chosen!=old||Photo.Source==null||shownQuery!=text)Select();
        }catch(OperationCanceledException){}
        catch{if(!token.IsCancellationRequested)Count.Text="تعذّر البحث في الفهرس";}
    }
    string shownQuery="";
    void Changed(object sender,SelectionChangedEventArgs e){if(!binding)Select();}
    void Select(){
        marks=[];position=0;shownQuery=Query.Text;Display(true);
    }
    async void Display(bool load){
        preview?.Cancel();preview=new();var token=preview.Token;
        Photo.Source=null;Tools.Visibility=Visibility.Collapsed;Empty.Visibility=Visibility.Visible;
        Pick.Visibility=Active?Visibility.Collapsed:Visibility.Visible;
        Commands.Visibility=Visibility.Collapsed;
        if(Results.SelectedItem is not LensHit hit||index==null){
            Message.Text=Active?"لا توجد نتائج مطابقة":"ابحث داخل الصور وملفات PDF\nاختر مجلدات محلية أو من OneDrive";return;
        }
        Message.Text="جارٍ تجهيز المعاينة…";
        string text=shownQuery;
        try{
            if(load){
                var list=await Task.Run(()=>index.Marks(hit,text,token),token);
                token.ThrowIfCancellationRequested();marks=list;
            }
            if(marks.Count==0){Message.Text="حدّث الفهرس لإظهار المعاينة";return;}
            var mark=marks[position];
            bool local=scope.LocalOnly;
            var image=await Task.Run(()=>AdasaReader.Preview(hit,mark.Page,mark.Words,local,token),token);
            token.ThrowIfCancellationRequested();
            Photo.Source=image;zoom=1;FitImage();Viewport.ScrollToHome();
            Empty.Visibility=Visibility.Collapsed;Commands.Visibility=Tools.Visibility=Visibility.Visible;
            Position.Text=$"{position+1} من {marks.Count} · ص {mark.Page+1}"+(mark.Words.Any(w=>w.Possible)?" · محتمل":"");
            Prev.IsEnabled=position>0;Next.IsEnabled=position+1<marks.Count;
        }catch(OperationCanceledException){}
        catch{if(!token.IsCancellationRequested){Message.Text="تعذّرت المعاينة. تحقق من توفر الملف وحدّث الفهرس.";Commands.Visibility=Visibility.Visible;}}
    }
    void Move(object sender,RoutedEventArgs e){if(marks.Count==0)return;position=Math.Clamp(position+(sender==Next?1:-1),0,marks.Count-1);Display(false);}
    void Fit(object sender,SizeChangedEventArgs e)=>FitImage();
    void FitImage(){
        if(Photo.Source is not {} image)return;
        double ratio=Math.Max(.001,Math.Min((Viewport.ActualWidth-8)/image.Width,(Viewport.ActualHeight-8)/image.Height))*zoom;
        Photo.Width=image.Width*ratio;Photo.Height=image.Height*ratio;Ratio.Content=$"{zoom:P0}";
    }
    void Zoom(double z){zoom=Math.Clamp(z,1,5);FitImage();}
    void Reset(object sender,RoutedEventArgs e)=>Zoom(1);
    void ZoomIn(object sender,RoutedEventArgs e)=>Zoom(zoom+.25);
    void ZoomOut(object sender,RoutedEventArgs e)=>Zoom(zoom-.25);
    void Pinch(object sender,ManipulationDeltaEventArgs e){Zoom(zoom*e.DeltaManipulation.Scale.X);e.Handled=true;}
    void Wheel(object sender,MouseWheelEventArgs e){if(Keyboard.Modifiers==ModifierKeys.Control){Zoom(zoom+Math.Sign(e.Delta)*.25);e.Handled=true;}}
    void QueryKey(object sender,KeyEventArgs e){
        if(e.Key is Key.Up or Key.Down&&Results.Items.Count>0){
            Results.SelectedIndex=Math.Clamp(Results.SelectedIndex+(e.Key==Key.Down?1:-1),0,Results.Items.Count-1);
            Results.ScrollIntoView(Results.SelectedItem);e.Handled=true;
        }
    }
    void PhotoClick(object sender,MouseButtonEventArgs e){if(e.ClickCount==2)Reveal(sender,e);}
    void OpenFile(object sender,RoutedEventArgs e)=>Open(false);
    void Reveal(object sender,RoutedEventArgs e){
        if(sender==Results && (e.OriginalSource is not DependencyObject origin || ItemsControl.ContainerFromElement(Results,origin) is not ListBoxItem))return;
        Open(true);
    }
    void Open(bool reveal){
        if(Results.SelectedItem is not LensHit hit)return;
        try{
            var info=new FileInfo(hit.Path);
            if(!info.Exists||!AdasaIndex.Unchanged(info,hit.Stamp))throw new IOException();
            if(reveal)Process.Start(new ProcessStartInfo(Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.Windows),"explorer.exe"),"/select,\""+hit.Path+"\""));
            else if(scope.LocalOnly&&AdasaIndex.Cloud(info.Attributes))State.Text="نزّل الملف من OneDrive أولاً";
            else Process.Start(new ProcessStartInfo(hit.Path){UseShellExecute=true});
        }catch{State.Text="تعذّر فتح الملف، حدّث الفهرس";}
    }
    void FoldersClick(object sender,RoutedEventArgs e){
        Draft.Children.Clear();foreach(var f in scope.Folders)AddRow(f);
        LocalOnly.IsChecked=scope.LocalOnly;Recursive.IsChecked=scope.Recursive;Options.Visibility=Visibility.Visible;
        foreach(UIElement child in ((Grid)Content).Children)if(child!=Options)child.Visibility=Visibility.Collapsed;
    }
    void Cancel(object sender,RoutedEventArgs e){
        foreach(UIElement child in ((Grid)Content).Children)child.Visibility=child==Options?Visibility.Collapsed:Visibility.Visible;
        Query.Focus();
    }
    void AddRow(LensFolder folder){
        if(Draft.Children.Cast<DockPanel>().Any(p=>string.Equals((string)p.Tag,folder.Path,StringComparison.OrdinalIgnoreCase)))return;
        var row=new DockPanel{Tag=folder.Path,Margin=new Thickness(2,5,2,5)};
        var remove=new Button{Content="إزالة"};remove.Click+=(_,_)=>Draft.Children.Remove(row);
        DockPanel.SetDock(remove,Dock.Left);row.Children.Add(remove);
        row.Children.Add(new CheckBox{IsChecked=folder.Enabled,Content=new TextBlock{Text=folder.Path,FlowDirection=FlowDirection.LeftToRight,TextTrimming=TextTrimming.CharacterEllipsis},ToolTip=folder.Path,VerticalAlignment=VerticalAlignment.Center});
        Draft.Children.Add(row);
    }
    void Add(object sender,RoutedEventArgs e){
        var pick=new OpenFolderDialog{Multiselect=true,Title="اختر مجلدات البحث"};
        if(pick.ShowDialog(Window.GetWindow(this))==true)foreach(var dir in pick.FolderNames)AddRow(new(dir));
    }
    void Apply(object sender,RoutedEventArgs e){
        if(index==null)return;
        var draft=new LensScope(Draft.Children.Cast<DockPanel>().Select(p=>new LensFolder((string)p.Tag,((CheckBox)p.Children[1]).IsChecked==true)).ToArray(),Recursive.IsChecked==true,LocalOnly.IsChecked==true);
        try{index.Save(draft);}
        catch{MessageBox.Show(Window.GetWindow(this),"تعذّر حفظ المجلدات","عدسة");return;}
        search?.Cancel();preview?.Cancel();scope=draft;LoadFolders();Results.ItemsSource=null;
        Cancel(sender,e);Start();Lookup();
    }
    public void Dispose(){disposed=true;timer.Stop();scan?.Cancel();search?.Cancel();preview?.Cancel();}
}
