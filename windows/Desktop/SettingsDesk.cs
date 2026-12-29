using System.IO;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Media.Animation;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;

namespace AnbarPayroll.Desktop;

public partial class MainWindow
{
    int compactSettingsSection;
    (string Revision,BackupDetails Details)? backupDetailsCache;

    static StackPanel SettingsHeading(string title,string glyph)
    {
        var icon=Glyph(glyph,besideText:true);AlignBatchIcon(icon);
        icon.FontSize=icon.Width=icon.Height=24;
        var heading=new StackPanel{Orientation=Orientation.Horizontal};
        heading.Children.Add(icon);heading.Children.Add(Text(title,16,true));
        return heading;
    }

    static Border SettingsCard(bool embedded,string title,string glyph,params UIElement[] fields)
    {
        if(embedded){
            var body=DialogBody(Column(fields));
            AutomationProperties.SetName(body,title);
            return body;
        }
        var heading=SettingsHeading(title,glyph);heading.Margin=new Thickness(0,0,0,6);
        var content=Column(heading);foreach(var field in fields)content.Children.Add(field);
        var card=Box(content);card.Padding=new Thickness(10);AutomationProperties.SetName(card,title);
        return card;
    }

    static UniformGrid SettingsActions(params Button[] buttons)
    {
        var actions=new UniformGrid{Columns=buttons.Length,Rows=1,Margin=new Thickness(0,4,0,0)};
        foreach(var button in buttons)AddBatchAction(actions,button);
        return actions;
    }

    static string BackupSize(long bytes)=>bytes>=1048576 ? (bytes/1048576d).ToString("N2")+" م.ب" :
        bytes>=1024 ? (bytes/1024d).ToString("N1")+" ك.ب" : bytes.ToString("N0")+" بايت";

    static Grid StorageRow(string title,string value)
    {
        var row=new Grid{Margin=new Thickness(2,2,2,2)};
        row.ColumnDefinitions.Add(new());row.ColumnDefinitions.Add(new(){Width=GridLength.Auto});
        row.Children.Add(Text(title,13));var amount=Text(value,14,true);Grid.SetColumn(amount,1);row.Children.Add(amount);
        return row;
    }

    static readonly string[] SettingsTitles=["النسخ الاحتياطي","المظهر والأرقام","البيانات على الحاسبة","قفل التطبيق","تحديث التطبيق"];

    void ConfigureSettingsMenu()
    {
        var menu=DeskOptionsButton.Menu(SettingsShortcut);
        menu.Placement=PlacementMode.Top;
        menu.MinWidth=210;
        AutomationProperties.SetName(menu,"الوصول السريع إلى الإعدادات");
        void Add(string title,string icon,int? section){
            var item=new MenuItem{Header=title,Icon=Glyph(icon)};
            item.Click+=(_,_)=>{
                menu.IsOpen=false;
                ShowQuickSettings(section);
            };
            menu.Items.Add(item);
        }
        string[] icons=[FluentIcons.FolderOpen,FluentIcons.Color,FluentIcons.Database,FluentIcons.LockClosed,FluentIcons.ArrowSync];
        for(int i=0;i<SettingsTitles.Length;i++)Add(SettingsTitles[i],icons[i],i);
        menu.Items.Add(new Separator());
        Add("كل الإعدادات",FluentIcons.Settings,null);
        menu.Opened+=(_,_)=>{
            if(!InterfaceMotion.Enabled ||
               SettingsShortcut.Template.FindName("NavigationGlyph",SettingsShortcut) is not CenteredIcon gear)return;
            var rotation=new RotateTransform();
            gear.RenderTransformOrigin=new Point(.5,.5);
            gear.RenderTransform=rotation;
            rotation.BeginAnimation(RotateTransform.AngleProperty,
                new DoubleAnimation(0,360,TimeSpan.FromMilliseconds(420)){
                    EasingFunction=new CubicEase{EasingMode=EasingMode.EaseInOut},
                    FillBehavior=FillBehavior.Stop
                });
        };
        SettingsShortcut.ContextMenu=menu;
        SettingsShortcut.Click+=(_,_)=>{DeskOptionsButton.Open(menu,SettingsShortcut);};
    }

    void ShowQuickSettings(int? index)
    {
        var dialog=new ActionWindow{Title=index is int i?SettingsTitles[i]:"كل الإعدادات",Owner=this,
            WindowStartupLocation=WindowStartupLocation.CenterOwner,ShowInTaskbar=false,FlowDirection=FlowDirection.RightToLeft,
            SizeToContent=SizeToContent.Height,Width=Math.Min(560,ActualWidth*.94),MinWidth=300,
            MaxHeight=SystemParameters.WorkArea.Height*.9};
        var panel=new StackPanel();
        var host=new ContentControl{HorizontalContentAlignment=HorizontalAlignment.Stretch};
        if(index==null){
            var picker=Choices(SettingsTitles);
            AutomationProperties.SetName(picker,"قسم الإعدادات");
            picker.Margin=new Thickness(16,6,16,10);
            picker.SelectionChanged+=(_,_)=>{
                if(picker.SelectedIndex>=0)host.Content=SettingsSection(picker.SelectedIndex,dialog);
            };
            panel.Children.Add(picker);panel.Children.Add(new SectionDivider());host.Content=SettingsSection(picker.SelectedIndex,dialog);
        }else host.Content=SettingsSection(index.Value,dialog);
        panel.Children.Add(host);
        dialog.Content=new ScrollViewer{Content=panel,VerticalScrollBarVisibility=ScrollBarVisibility.Auto};
        dialog.ShowDialog();
    }

    Task<BackupDetails> ReadSettingsDetails(string revision)
    {
        if(backupDetailsCache is {} cached && cached.Revision==revision)return Task.FromResult(cached.Details);
        if(pendingSettingsDetails is {} pending && pending.Revision==revision)return pending.Read;
        var read=Task.Run(()=>BackupDetails.Read(revision));
        pendingSettingsDetails=(revision,read);
        return read;
    }
    (string Revision,Task<BackupDetails> Read)? pendingSettingsDetails;

    async Task WithSettingsDetails(string revision,Action<BackupDetails> display,Action failed)
    {
        var read=ReadSettingsDetails(revision);
        try{
            var details=await read;
            if(store.Active!=revision)return;
            backupDetailsCache=(revision,details);display(details);
        }catch(Exception){if(store.Active==revision)failed();}
        finally{if(pendingSettingsDetails?.Read==read)pendingSettingsDetails=null;}
    }

    Border SettingsSection(int index,Window? dialog=null)
    {
        var active=store.Active;
        Action? leave=dialog==null?null:dialog.Close;
        switch(index){
            case 0:
                var metrics=new Grid();
                var actions=SettingsActions(BackupLocationButton(true,leave),BackupLocationButton(false,leave));
                var backup=dialog==null
                    ? BatchToolbar(SettingsHeading(SettingsTitles[0],FluentIcons.FolderOpen),metrics,actions,150,335)
                    : DialogBody(Column(metrics,actions));
                AutomationProperties.SetName(backup,SettingsTitles[0]);
                metrics.Children.Add(active==null?Text("تظهر تفاصيل النسخة بعد إنشائها أو استيرادها.",13):new DataLoadingState("جارٍ قراءة تفاصيل النسخة…"));
                if(active!=null)_=WithSettingsDetails(active,result=>{
                    metrics.Children.Clear();
                    metrics.Children.Add(BatchMetrics(("حجم البيانات المحلية",BackupSize(result.Total)),
                        ("تاريخ الإنشاء",result.Created?.LocalDateTime.ToString("g")??"غير مسجّل"),
                        ("آخر استيراد",result.Imported?.LocalDateTime.ToString("g")??"غير مسجّل")));
                },()=>{metrics.Children.Clear();metrics.Children.Add(Text("تعذّرت قراءة تفاصيل البيانات المحلية.",13));});
                return backup;
            case 1:return AppearanceSettings(dialog);
            case 2:
                BackupDetails? details=null;
                var space=ButtonFor("تفصيل المساحة",()=>{if(details!=null)ShowStorageBreakdown(details,dialog??this);},FluentIcons.DataPie);
                space.ToolTip="تفصيل حجم محتويات النسخة الاحتياطية";space.IsEnabled=false;
                var size=StorageRow("ملفات البيانات المحلية",active==null?"—":"…");
                if(active!=null)_=WithSettingsDetails(active,result=>{
                    details=result;space.IsEnabled=true;
                    ((TextBlock)size.Children[1]).Text=BackupSize(result.Total);
                },
                    ()=>space.ToolTip="تعذّرت قراءة تفاصيل البيانات المحلية.");
                return SettingsCard(dialog!=null,SettingsTitles[2],FluentIcons.Database,
                    size,
                    StorageRow("فهرس البحث المحلي",active==null?"—":BackupSize(new FileInfo(Path.Combine(active,"lookup.db")).Length)),
                    SettingsActions(space,ButtonFor("استيراد ملف بيانات",()=>{leave?.Invoke();_=ImportDataFile(dialog!=null);},FluentIcons.DocumentArrowDown)));
            case 3:return SecuritySettings(dialog??this);
            case 4:
                var feedback=Text("",13);
                var check=ButtonFor("التحقق من تحديث",()=>{},FluentIcons.ArrowSync);
                check.Click+=async (_,_)=>{
                    check.IsEnabled=false;
                    try{await CheckForUpdate(true,dialog,feedback);}finally{check.IsEnabled=true;}
                };
                feedback.Visibility=dialog==null?Visibility.Collapsed:Visibility.Visible;
                return SettingsCard(dialog!=null,SettingsTitles[4],FluentIcons.ArrowSync,
                StorageRow("الإصدار المثبّت",WindowsRelease.DisplayVersion(InstalledVersion)),
                SettingsActions(check),feedback);
            default:throw new ArgumentOutOfRangeException(nameof(index));
        }
    }

    Border SecuritySettings(Window owner)
    {
        var deviceLock=((App)Application.Current).DeviceLock;
        var lockTime=Choices(["متوقف","يدوياً · Ctrl+L","فوراً","بعد دقيقة","بعد 5 دقائق","بعد 15 دقيقة"]);
        AutomationProperties.SetName(lockTime,"قفل التطبيق");
        lockTime.SelectedIndex=Array.IndexOf(DeviceLock.Delays,deviceLock.Delay);
        string LockHelp()=>!deviceLock.Enabled?"اختر طريقة القفل وعيّن رمز محاسبي من أربعة أرقام.":
            "يقفل Ctrl+L محاسبي. افتحه برمز التطبيق أو ببصمة مسجّلة عند توفر قارئ متوافق.";
        var lockStatus=Text(LockHelp(),14);
        var changePin=ButtonFor("تغيير رمز التطبيق",()=>Guard(()=>deviceLock.Change(owner,deviceLock.Delay,true)),FluentIcons.LockClosed);
        changePin.IsEnabled=deviceLock.Enabled;
        lockTime.SelectionChanged+=(_,_)=>{
            if(lockTime.SelectedIndex<0 || !lockTime.IsEnabled)return;
            int seconds=DeviceLock.Delays[lockTime.SelectedIndex];
            if(seconds==deviceLock.Delay)return;
            lockTime.IsEnabled=false;
            try{
                deviceLock.Change(owner,seconds);
                lockStatus.Text=LockHelp();
            }catch(Exception){lockStatus.Text="تعذّر حفظ إعداد القفل على هذا الجهاز.";}
            finally{
                lockTime.SelectedIndex=Array.IndexOf(DeviceLock.Delays,deviceLock.Delay);
                changePin.IsEnabled=deviceLock.Enabled;lockTime.IsEnabled=true;
            }
        };
        return SettingsCard(owner!=this,SettingsTitles[3],FluentIcons.LockClosed,lockTime,changePin,lockStatus);
    }

    void Settings()
    {
        var section=Choices(SettingsTitles);
        section.SelectedIndex=compactSettingsSection;
        AutomationProperties.SetName(section,"قسم الإعدادات");
        section.Margin=new Thickness(4,0,4,3);
        var cards=Enumerable.Range(0,SettingsTitles.Length).Select(i=>SettingsSection(i)).ToArray();
        var layout=new Grid();
        layout.ColumnDefinitions.Add(new(){Width=new GridLength(1.15,GridUnitType.Star)});
        layout.ColumnDefinitions.Add(new());
        for(int i=0;i<4;i++)layout.RowDefinitions.Add(new(){Height=GridLength.Auto});
        var sectionHeader=Column(section,new SectionDivider());
        layout.Children.Add(sectionHeader);Grid.SetColumnSpan(sectionHeader,2);
        foreach(var card in cards)layout.Children.Add(card);
        void Arrange(){
            double scale=appearance.LayoutScale;
            bool compact=layout.ActualWidth<780*scale || layout.ActualHeight<380*scale;
            sectionHeader.Visibility=compact?Visibility.Visible:Visibility.Collapsed;
            for(int i=0;i<cards.Length;i++){
                var card=cards[i];
                card.Visibility=!compact || section.SelectedIndex==i ? Visibility.Visible : Visibility.Collapsed;
                Grid.SetRow(card,compact||i==0?1:2+(i-1)/2);
                Grid.SetColumn(card,compact||i==0?0:(i-1)%2);
                Grid.SetColumnSpan(card,compact||i==0?2:1);
            }
        }
        section.SelectionChanged+=(_,_)=>{compactSettingsSection=section.SelectedIndex;Arrange();};
        layout.SizeChanged+=(_,_)=>Arrange();
        Arrange();CanvasArea.Children.Add(layout);
    }

    static Grid StorageRing(long total, List<(long Bytes, string ColorKey)> slices)
    {
        const double diameter=158, radius=70, center=diameter/2;
        var ring=new Grid{Width=diameter,Height=diameter,VerticalAlignment=VerticalAlignment.Center};
        Point Position(double share)=>new(center+radius*Math.Sin(share*Math.Tau),center-radius*Math.Cos(share*Math.Tau));
        long consumed=0;
        foreach(var slice in slices){
            if(slice.Bytes<=0 || total<=0)continue;
            Geometry geometry;
            if(slice.Bytes==total)geometry=new EllipseGeometry(new Point(center,center),radius,radius);
            else{
                var start=Position((double)consumed/total);
                consumed+=slice.Bytes;
                var arc=new StreamGeometry();
                using(var context=arc.Open()){
                    context.BeginFigure(start,false,false);
                    context.ArcTo(Position((double)consumed/total),new Size(radius,radius),0,
                        slice.Bytes>total/2,SweepDirection.Clockwise,true,false);
                }
                geometry=arc;
            }
            geometry.Freeze();
            var segment=new System.Windows.Shapes.Path{Data=geometry,StrokeThickness=diameter-2*radius,
                FlowDirection=FlowDirection.LeftToRight,IsHitTestVisible=false};
            segment.SetResourceReference(System.Windows.Shapes.Shape.StrokeProperty,slice.ColorKey);
            ring.Children.Add(segment);
        }
        var label=Text("حجم النسخة",13);
        var size=Text(BackupSize(total),21,true);
        label.TextAlignment=size.TextAlignment=TextAlignment.Center;
        var caption=Column(label,new Viewbox{StretchDirection=StretchDirection.DownOnly,Child=size});
        caption.Width=116;caption.VerticalAlignment=VerticalAlignment.Center;
        ring.Children.Add(caption);
        return ring;
    }

    void ShowStorageBreakdown(BackupDetails details,Window owner)
    {
        var items=new List<(string Name,long Bytes)>{
            ("الأرشيف (الكتب والمرفقات)",details.Books),("الرواتب",details.Payroll),("الملاك",details.Staff),
            ("الإعدادات والدفاتر",details.Settings),("الاستقطاعات",details.Deductions),("حسابات الجهات",details.Accounts),
            ("دفعات إعادة المبالغ",details.Refunds),("بيانات الأشهر",details.Months),("فهرس النسخة وبنية ZIP",details.Other)
        };
        if(details.Trust is {} trust)items.Add(("أمانات الرواتب",trust));
        var sorted=items.OrderByDescending(item=>item.Bytes).ToList();
        var legend=new StackPanel{VerticalAlignment=VerticalAlignment.Center};
        var slices=new List<(long Bytes,string ColorKey)>();
        void AddSlice(string name,long bytes){
            var colorKey="DeskStorage"+slices.Count;
            slices.Add((bytes,colorKey));
            var row=new DockPanel{Margin=new Thickness(0,3,0,3)};
            var swatch=new Border{Width=9,Height=9,CornerRadius=new CornerRadius(3),
                VerticalAlignment=VerticalAlignment.Center,Margin=new Thickness(0,0,7,0)};
            swatch.SetResourceReference(Border.BackgroundProperty,colorKey);row.Children.Add(swatch);
            row.Children.Add(StorageRow(name,BackupSize(bytes)));
            legend.Children.Add(row);
        }
        foreach(var item in sorted.Take(5))AddSlice(item.Name,item.Bytes);
        var remaining=sorted.Skip(5).ToList();
        AddSlice("بنود أخرى",remaining.Sum(item=>item.Bytes));
        var ring=StorageRing(details.Total,slices);
        var chart=new DockPanel();
        chart.Children.Add(ring);chart.Children.Add(legend);
        void Arrange(double width){
            bool compact=width<445;
            DockPanel.SetDock(ring,compact?Dock.Top:Dock.Right);
            ring.Margin=compact?new Thickness(0,0,0,12):new Thickness(18,0,0,0);
        }
        double width=Math.Min(580,Math.Min(owner.ActualWidth-24,SystemParameters.WorkArea.Width));
        Arrange(width-36);
        chart.SizeChanged+=(_,e)=>Arrange(e.NewSize.Width);
        var extraRows=new StackPanel();
        foreach(var item in remaining)extraRows.Children.Add(StorageRow(item.Name,BackupSize(item.Bytes)));
        if(details.Trust==null && details.TrustBeforeCompression>0)
            extraRows.Children.Add(Text("من الإعدادات · أمانات الرواتب قبل الضغط   "+BackupSize(details.TrustBeforeCompression),13));
        var more=new Expander{Header="تفاصيل البنود الأخرى",Content=extraRows,Margin=new Thickness(0,10,0,8)};
        var content=Column(chart,more);
        content.Margin=new Thickness(16,10,16,12);
        content.Children.Add(Text("يُنقل ملف النسخة عند الحفظ. يُنشأ فهرس البحث محلياً عند فتح النسخة.",13));
        var dialog=new ActionWindow{Title="تفصيل المساحة",Owner=owner,FlowDirection=FlowDirection.RightToLeft,
            WindowStartupLocation=WindowStartupLocation.CenterOwner,SizeToContent=SizeToContent.Height,
            Width=Math.Max(300,width),MinWidth=300,MaxHeight=SystemParameters.WorkArea.Height*.9};
        var close=ButtonFor("إغلاق",()=>dialog.Close(),FluentIcons.Dismiss);close.IsCancel=true;
        close.HorizontalAlignment=HorizontalAlignment.Left;close.Margin=new Thickness(0,8,0,0);
        content.Children.Add(close);dialog.Content=new ScrollViewer{Content=content,VerticalScrollBarVisibility=ScrollBarVisibility.Auto};dialog.ShowDialog();
    }
}
