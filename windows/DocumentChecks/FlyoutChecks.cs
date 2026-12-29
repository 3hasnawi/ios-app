using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Interop;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Threading;
using AnbarPayroll.Desktop;

internal static class FlyoutChecks
{
    [StructLayout(LayoutKind.Sequential)] struct ScreenPoint { public int X,Y; }
    [DllImport("user32.dll")] static extern IntPtr WindowFromPoint(ScreenPoint point);
    [DllImport("user32.dll")] static extern IntPtr SendMessage(IntPtr hwnd,int message,IntPtr wParam,IntPtr lParam);

    static void CheckOutline(Window window) {
        Check(window is ActionWindow && window.AllowsTransparency && window.Background==Brushes.Transparent,
            "Flyout host is opaque");
        FlyoutPreview.Verify(window);
    }

    static void CheckOpenPalette(Window owner, Window flyout)
    {
        var picker=(ComboBox)flyout.Content;
        var edge=(FlyoutSurface)flyout.Template.FindName("FlyoutEdge",flyout);
        var caption=(TextBlock)flyout.Template.FindName("FlyoutCaption",flyout);
        void ColorMatches(Brush actual,string expected,string surface)
        {
            Check(actual is SolidColorBrush solid && solid.Color==(Color)ColorConverter.ConvertFromString(expected),
                $"Unexpected {surface} colour. Expected {expected}, got {actual}");
        }
        foreach(bool dark in new[]{true,false})
        {
            new Appearance(Theme:dark?"dark":"light").Apply();
            Drain();
            picker.IsDropDownOpen=true;Drain();
            var list=(Border)picker.Template.FindName("ChoicePopupSurface",picker);
            var shade=HwndSource.FromHwnd(BackdropAt(owner))?.RootVisual as Border;
            Check(shade!=null,"Missing live modal backdrop");
            ColorMatches(shade!.Background,dark?"#740A0C0E":"#30262D33","backdrop");
            ColorMatches(edge.Background,dark?"#343D46":"#FFFFFF","open flyout");
            Check(caption.Background==null && caption.TextAlignment==TextAlignment.Center &&
                  caption.Text==flyout.Title && caption.IsVisible,"Flyout title must share the body surface");
            ColorMatches(caption.Foreground,dark?"#F5F6F7":"#1C1E22","flyout heading");
            ColorMatches(list.Background,dark?"#343D46":"#FFFFFF","open dropdown");
            ColorMatches(picker.Foreground,dark?"#F5F6F7":"#1C1E22","field text");
            foreach (var surface in new FrameworkElement[] { caption, picker, list })
                Check(TextOptions.GetTextRenderingMode(surface) == TextRenderingMode.Grayscale,
                    $"Unexpected text rendering in {surface.GetType().Name}");
            Check(picker.Background is LinearGradientBrush {IsFrozen:true} fill && fill.GradientStops.Count==3 &&
                  fill.GradientStops[0].Color==(Color)ColorConverter.ConvertFromString(dark?"#45535F":"#F8FBFC") &&
                  fill.GradientStops[2].Color==(Color)ColorConverter.ConvertFromString(dark?"#35424D":"#DFE8EC"),
                  "Open picker lost its shared glass gradient");
            picker.IsDropDownOpen=false;Drain();
        }
    }

    static int HitAt(Window window,double x,double y){
        var point=window.PointToScreen(new Point(x,y));
        int packed=(ushort)(int)point.X | ((ushort)(int)point.Y<<16);
        return (int)SendMessage(new WindowInteropHelper(window).Handle,0x84,0,packed);
    }

    static void Check(bool value,string message) { if(!value)throw new InvalidOperationException(message); }
    static void Drain() {
        var frame=new DispatcherFrame();
        Dispatcher.CurrentDispatcher.InvokeAsync(()=>frame.Continue=false,DispatcherPriority.ApplicationIdle);
        Dispatcher.PushFrame(frame);
    }
    static IntPtr BackdropAt(Window owner){
        // ApplicationIdle can precede the first composition of a transparent HWND.
        var point=owner.PointToScreen(new Point(50,85));
        var screen=new ScreenPoint{X=(int)point.X,Y=(int)point.Y};
        InterfaceChecks.WaitUntil(()=>HwndSource.FromHwnd(WindowFromPoint(screen))?.RootVisual is Border);
        return WindowFromPoint(screen);
    }
    internal static void ClickBackdrop(Window owner){
        var hwnd=BackdropAt(owner);
        Check(HwndSource.FromHwnd(hwnd)?.RootVisual is Border,"Outside hit did not land on the backdrop");
        SendMessage(hwnd,0x0201,1,0);SendMessage(hwnd,0x0202,0,0);Drain();
    }
    static void CheckDataLoading(MainWindow main)
    {
        InterfaceChecks.WaitUntil(()=>main.SidePanel.IsEnabled);
        var transfers=main.Nav.Children.OfType<Button>().Single(b=>Equals(b.Content,"تحويلات مالية"));
        var click=main.Dispatcher.InvokeAsync(()=>transfers.RaiseEvent(new RoutedEventArgs(Button.ClickEvent)));
        var area=main.CanvasArea;
        InterfaceChecks.WaitUntil(()=>click.Task.IsCompleted && !area.Children.OfType<DataLoadingState>().Any());
        click.Task.GetAwaiter().GetResult();
        area.Children.Clear();
        var loading=new DataLoadingState();
        area.Children.Add(loading);Drain();
        var ring=(ProgressBar)loading.Children[0];
        var caption=(TextBlock)loading.Children[1];
        var bounds=loading.TransformToAncestor(area).TransformBounds(new Rect(loading.RenderSize));
        Check(Math.Abs(bounds.Left+bounds.Width/2-area.ActualWidth/2)<=1 &&
            Math.Abs(bounds.Top+bounds.Height/2-area.ActualHeight/2)<=1,"Loading state is off-center");
        Check(ring.IsIndeterminate && caption.TranslatePoint(new Point(),loading).Y>=ring.ActualHeight &&
            caption.FontWeight==FontWeights.Normal,"Missing loading icon or caption");
        FlyoutPreview.CaptureWindow(main,"page-loading.png");
        area.Children.Remove(loading);Drain();
        Check(!ring.IsIndeterminate,"Detached indicator is still running");
    }

    static void CheckContractMonthPicker(MainWindow main)
    {
        var area=main.CanvasArea;
        area.Children.Clear();
        int selected=0;
        var picker=MainWindow.ContractMonthPicker(2,n=>n switch{
            1 or 2=>MainWindow.ContractMonthState.Approved,
            3=>MainWindow.ContractMonthState.InSettlement,
            12=>MainWindow.ContractMonthState.NoData,
            _=>MainWindow.ContractMonthState.Pending
        },n=>selected=n);
        picker.HorizontalAlignment=HorizontalAlignment.Center;
        picker.VerticalAlignment=VerticalAlignment.Top;
        area.Children.Add(picker);Drain();
        var menu=picker.ContextMenu!;
        try{
            picker.RaiseEvent(new RoutedEventArgs(Button.ClickEvent));Drain();
            var rows=menu.Items.Cast<MenuItem>().ToArray();
            var center=menu.PointToScreen(new Point(menu.ActualWidth/2,0));
            var anchor=picker.PointToScreen(new Point(picker.ActualWidth/2,0));
            Check(menu.IsOpen && Math.Abs(center.X-anchor.X)<=2,$"Month menu center {center.X} != field center {anchor.X}");
            Check(rows.Length==12 && rows.Count(r=>r.IsChecked)==1 && rows[1].IsChecked,"Current month selection missing");
            for(int i=0;i<rows.Length;i++){
                var content=(Grid)rows[i].Header;
                var badge=(StackPanel)content.Children[1];
                var caption=(TextBlock)badge.Children[badge.Children.Count-1];
                Check((badge.Children[0] is Border)==(i<2) &&
                    Equals(caption.Foreground,menu.FindResource(i<2?"DeskActivitySuccess":"DeskDim")),"Incorrect month certification");
            }
            FlyoutPreview.CaptureMenu(main,picker,menu,"contract-months.png");
            rows[2].RaiseEvent(new RoutedEventArgs(MenuItem.ClickEvent));
            Check(selected==3,"Selecting a different month did not navigate");
        }finally{menu.IsOpen=false;area.Children.Remove(picker);}
    }

    static void CheckTrayTransfer(MainWindow main) {
        using var tray=new NotificationArea(main);
        var idle=tray.CurrentIcon;
        Check(tray.HideOnClose(main),"Windows did not register the notification icon");
        Drain();
        Check(!main.IsVisible,"Window did not hide to the tray");
        nint syncIcon;
        using(var sync=main.BeginActivity(MainWindow.ActivityKind.Sync,"اختبار المزامنة")){
            syncIcon=tray.CurrentIcon;
            Check(syncIcon!=0 && syncIcon!=idle && tray.Tip.Contains("المزامنة") && !tray.Tip.Contains('٪'),"Missing hidden sync state");
            sync.Report("مزامنة",0.63);
            using(var transfer=main.BeginActivity(MainWindow.ActivityKind.Upload,"رفع")){
                using(var note=main.BeginActivity(MainWindow.ActivityKind.Sync,"تحديث السجل")){
                    Check(tray.Tip.Contains("رفع"),"Sync note obscured the active upload");
                    note.Complete();
                }
                transfer.Complete();
            }
            Check(tray.CurrentIcon==syncIcon && tray.Tip.Contains(DisplayNumerals.Format("63٪")),"Sync progress not restored");
            sync.Complete();
        }
        Check(tray.CurrentIcon==idle && tray.Tip=="محاسبي","Sync did not restore idle state");
        nint uploadIcon;
        using(var upload=main.BeginActivity(MainWindow.ActivityKind.Upload,"اختبار الرفع")){
            upload.Report("اختبار",0.42);
            uploadIcon=tray.CurrentIcon;
            Check(uploadIcon!=0 && uploadIcon!=syncIcon && uploadIcon!=idle && tray.Tip.Contains("رفع") &&
                tray.Tip.Contains(DisplayNumerals.Format("42٪")),"Hidden upload icon or percentage missing");
            upload.Complete();
        }
        Check(tray.CurrentIcon==idle && tray.Tip=="محاسبي","Upload did not restore the idle icon");
        using(var download=main.BeginActivity(MainWindow.ActivityKind.Download,"اختبار التنزيل")){
            var downloadIcon=tray.CurrentIcon;
            Check(downloadIcon!=0 && downloadIcon!=uploadIcon && downloadIcon!=syncIcon && downloadIcon!=idle &&
                tray.Tip.Contains("تنزيل") && !tray.Tip.Contains('٪'),"Incorrect indeterminate download");
            using(var import=main.BeginActivity(MainWindow.ActivityKind.Import,"اختبار التحقق")){
                download.Report("اختبار",0.75);
                Check(tray.CurrentIcon==downloadIcon && tray.Tip.Contains(DisplayNumerals.Format("75٪")),"Nested import hid download progress");
                import.Complete();
            }
            download.Cancel();
        }
        Check(tray.CurrentIcon==idle && tray.Tip=="محاسبي","Cancelled transfer left a badge");
        tray.Open();Drain();
        Check(main.IsVisible,"Could not reopen after a hidden transfer");
    }

    static void CheckLetterBreaks(){
        var field=new TextBox{Text="متن الكتاب",AcceptsReturn=true,FlowDirection=FlowDirection.RightToLeft};
        field.Select(3,1);
        Check(!LetterWindow.TryManualBreak(field,Key.Return,ModifierKeys.None) && field.Text=="متن الكتاب",
            "Regular Return must be left to the paragraph editor");
        Check(LetterWindow.TryManualBreak(field,Key.Return,ModifierKeys.Shift) &&
              field.Text=="متن\u2028الكتاب" && field.CaretIndex==4 && field.SelectionLength==0,
            "Shift+Return must replace only the selection and advance the caret");
        field.CaretIndex=field.Text.Length;
        Check(LetterWindow.TryManualBreak(field,Key.Return,ModifierKeys.Shift) &&
              SalaryDesktop.Core.LetterTemplate.EditorBody(field.Text)=="متن\u2028الكتاب\u2028",
            "Manual break missing at the end of the letter");
        field.IsReadOnly=true;
        Check(!LetterWindow.TryManualBreak(field,Key.Return,ModifierKeys.Shift),
            "Read-only letters must not handle Shift+Return");
        Console.WriteLine("PASS WPF Shift+Return selection, caret, trailing break and read-only letter");
    }

    public static void Run() {
        var app=new Application{ShutdownMode=ShutdownMode.OnExplicitShutdown};
        app.Resources.MergedDictionaries.Add(new ResourceDictionary{Source=new Uri("/AnbarPayroll;component/DeskTheme.xaml",UriKind.Relative)});
        new Appearance(Theme:"light").Apply();
        CheckLetterBreaks();
        EventManager.RegisterClassHandler(typeof(Window),FrameworkElement.LoadedEvent,new RoutedEventHandler(WindowPlacement.OnLoaded));
        var owner=new Window{Title="المحاسبة",Left=10,Top=10,Width=780,Height=540};
        var input=new TextBox{Text="قيد تجريبي"};
        owner.Content=input;
        owner.Show();Drain();
        Check(owner.Template.FindName("DialogEdge",owner) is FlyoutSurface regular &&
              regular.CornerRadius==(CornerRadius)owner.FindResource("DeskWindowRadius") &&
              ReferenceEquals(regular.BorderBrush,owner.FindResource("DeskFlyoutRim")) &&
              owner.Template.FindName("DialogCaption",owner) is CaptionControls,
              "Native report and settings windows must share the rounded dialog style and keep caption controls");
        foreach(string name in new[]{Appearance.Noto,Appearance.Segoe,Appearance.Tahoma,Appearance.Arial,Appearance.Plex}){
            InterfaceTypography.Current.Select(name);Drain();
            var family=InterfaceTypography.Current.Family;
            Check(Equals(input.FontFamily,family),"Input did not adopt "+family.Source);
            foreach(var weight in new[]{FontWeights.Normal,FontWeights.SemiBold}){
                var typeface=new Typeface(family,FontStyles.Normal,weight,FontStretches.Normal);
                Check(typeface.TryGetGlyphTypeface(out var glyphs),"Missing physical face for "+family.Source);
                var effectiveWeight = weight==FontWeights.SemiBold && (name is Appearance.Tahoma or Appearance.Arial)
                    ? FontWeights.Bold : weight;
                Check(glyphs.Weight==effectiveWeight && glyphs.FamilyNames.Values.Contains(name,StringComparer.OrdinalIgnoreCase),
                    $"Expected {name} {weight}, got {glyphs.FontUri} {glyphs.Weight} ({string.Join(", ",glyphs.FamilyNames.Values)})");
            }
        }
        Window Make(Window parent,int w,int h) => new ActionWindow{Owner=parent,Title="اختيار",Width=w,Height=h,
            WindowStartupLocation=WindowStartupLocation.CenterOwner,Content=new ComboBox{ItemsSource=new[]{"أ","ب"},SelectedIndex=0}};
        void Outside()=>ClickBackdrop(owner);
        var first=Make(owner,430,230);
        Exception? failure=null;
        first.ContentRendered+=(_,_)=>first.Dispatcher.InvokeAsync(()=>{
            try{
                Check(first.WindowStyle==WindowStyle.None && first.Template.FindName("DialogCaption",first)==null,"Unexpected window caption");
                Drain(); CheckOutline(first);CheckOpenPalette(owner,first);
                Check(HitAt(first,first.ActualWidth/2,16)==2,"Caption cannot drag window");
                Check(HitAt(first,3,first.ActualHeight/2) is 10 or 11,"Missing resize edge");
                first.Width += 60; first.Height += 40; Drain(); CheckOutline(first);
                var combo=(ComboBox)first.Content;
                combo.IsDropDownOpen=true;Drain();combo.SelectedIndex=1;combo.IsDropDownOpen=false;
                Check(first.IsVisible && combo.SelectedIndex==1,"Selection dismissed flyout");
                var child=Make(first,300,160);
                child.ContentRendered+=(_,_)=>child.Dispatcher.InvokeAsync(()=>{
                    try{Outside();Check(!child.IsVisible,"Nested backdrop did not dismiss child");}
                    catch(Exception ex){failure=ex;if(child.IsVisible)child.Close();}
                });
                Check(child.ShowDialog()!=true && first.IsVisible && failure==null,"Nested cancellation failed: "+failure);
                first.SetValue(ActionFlyout.KeepOpenProperty,true);Outside();
                Check(first.IsVisible,"Active operation dismissed");
                first.ClearValue(ActionFlyout.KeepOpenProperty);Outside();
                Check(!first.IsVisible,"Modal backdrop did not dismiss flyout");
            }catch(Exception ex){failure=ex;if(first.IsVisible)first.Close();}
        });
        Check(first.ShowDialog()!=true && failure==null,"Flyout failed: "+failure);
        Drain();
        Check(input.Text=="قيد تجريبي" && owner.IsEnabled,"Owner state was not restored");
        var modeless=Make(owner,320,170);modeless.ResizeMode=ResizeMode.NoResize;modeless.Show();Drain();CheckOutline(modeless);Outside();Check(!modeless.IsVisible,"Modeless flyout remained open");
        owner.Close();
        var folder=System.IO.Directory.CreateTempSubdirectory("mahasibi-flyout");
        foreach (var name in new[] { Appearance.Tahoma, Appearance.Arial }) {
            new Appearance(Theme:"light", InterfaceFont:name).Save(folder.FullName);
            InterfaceTypography.Current.Select(Appearance.Plex);
            var reopened = new MainWindow(new AnbarPayroll.Store(folder.FullName));
            try {
                Check(reopened.PageTitle.FontFamily.Source==name && reopened.Period.FontFamily.Source==name,
                    "Window did not restore " + name);
            } finally { reopened.Close(); }
        }
        new Appearance(Theme:"light").Save(folder.FullName);
        var main=new MainWindow(new AnbarPayroll.Store(folder.FullName));
        try{
            main.Show();Drain();
            CheckTrayTransfer(main);
            CheckDataLoading(main);
            CheckContractMonthPicker(main);
            var account=new SalaryDesktop.Core.ExecutionAccount("جهة تجريبية","IQ00TEST000000000000000","فرع تجريبي","TESTIQ00","");
            void VerifyDialog(Action open,string title,SizeToContent sizing,string filename)
            {
                main.Dispatcher.InvokeAsync(()=>{
                    var dialog=main.OwnedWindows.OfType<ActionWindow>().Single(w=>w.IsVisible);
                    try{
                        Check(dialog.Title==title && dialog.SizeToContent==sizing,"Unexpected dialog geometry: "+title);
                        Check(dialog.AllowsTransparency && dialog.Background==Brushes.Transparent,"Opaque dialog host: "+title);
                        FlyoutPreview.Verify(dialog,filename);
                    }catch(Exception ex){failure=ex;}
                    finally{dialog.Close();}
                },DispatcherPriority.ApplicationIdle);
                open();
                if(failure!=null)throw failure;
            }
            var update=main.SettingsShortcut.ContextMenu.Items.OfType<MenuItem>().Single(i=>Equals(i.Header,"تحديث التطبيق"));
            var deduction=new AnbarPayroll.Deduction("تشرين الثاني 2026",202611,"اسم تجريبي","مفوض","جهة تجريبية","",150000m,"");
            foreach(string theme in new[]{"light","dark"}){
                new Appearance(Theme:theme).Apply();
                VerifyDialog(()=>main.EditDirectoryAccount(null,account),"تعديل الحساب",SizeToContent.WidthAndHeight,"account-"+theme+".png");
                VerifyDialog(()=>update.RaiseEvent(new RoutedEventArgs(MenuItem.ClickEvent,update)),
                    "تحديث التطبيق",SizeToContent.Height,"update-"+theme+".png");
                VerifyDialog(()=>main.OpenEmployee(deduction,main,[deduction]),
                    "كشف استقطاع منتسب",SizeToContent.Manual,"deductions-"+theme+".png");
            }
        }finally{main.Close();folder.Delete(true);}
        Console.WriteLine("PASS modal, modeless, nested report, dropdown, busy work and original owner");
    }
}
