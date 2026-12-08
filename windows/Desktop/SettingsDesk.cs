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

    static Border SettingsCard(string title,string glyph,params UIElement[] fields)
    {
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
        var panel=new StackPanel{Margin=new Thickness(8)};
        var host=new ContentControl();
        if(index==null){
            var picker=Choices(SettingsTitles);
            AutomationProperties.SetName(picker,"قسم الإعدادات");
            picker.Margin=new Thickness(4);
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
                var backup=BatchToolbar(SettingsHeading(SettingsTitles[0],FluentIcons.FolderOpen),metrics,
                    SettingsActions(BackupLocationButton(true,leave),BackupLocationButton(false,leave)),150,335);
                AutomationProperties.SetName(backup,SettingsTitles[0]);
                metrics.Children.Add(Text(active==null?"تظهر تفاصيل النسخة بعد إنشائها أو استيرادها.":"جارٍ قراءة تفاصيل النسخة…",13));
                if(active!=null)_=WithSettingsDetails(active,result=>{
                    metrics.Children.Clear();
                    metrics.Children.Add(BatchMetrics(("حجم النسخة",BackupSize(result.Total)),
                        ("تاريخ الإنشاء",result.Created?.LocalDateTime.ToString("g")??"غير مسجّل"),
                        ("آخر استيراد",result.Imported?.LocalDateTime.ToString("g")??"غير مسجّل")));
                },()=>{metrics.Children.Clear();metrics.Children.Add(Text("تعذّرت قراءة تفاصيل ملف النسخة.",13));});
                return backup;
            case 1:return AppearanceSettings(dialog);
            case 2:
                BackupDetails? details=null;
                var space=ButtonFor("تفصيل المساحة",()=>{if(details!=null)ShowStorageBreakdown(details,dialog??this);},FluentIcons.DataPie);
                space.ToolTip="تفصيل حجم محتويات النسخة الاحتياطية";space.IsEnabled=false;
                if(active!=null)_=WithSettingsDetails(active,result=>{details=result;space.IsEnabled=true;},
                    ()=>space.ToolTip="تعذّرت قراءة تفاصيل ملف النسخة.");
                return SettingsCard(SettingsTitles[2],FluentIcons.Database,
                    StorageRow("ملف النسخة الاحتياطية",active==null?"—":BackupSize(new FileInfo(store.Archive).Length)),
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
                return SettingsCard(SettingsTitles[4],FluentIcons.ArrowSync,
                StorageRow("الإصدار المثبّت",WindowsRelease.DisplayVersion(InstalledVersion)),
                SettingsActions(check),feedback);
            default:throw new ArgumentOutOfRangeException(nameof(index));
        }
    }

    Border SecuritySettings(Window owner)
    {
        var deviceLock=((App)Application.Current).DeviceLock;
        var lockTime=Choices(["متوقف","فوراً","بعد دقيقة","بعد 5 دقائق","بعد 15 دقيقة"]);
        AutomationProperties.SetName(lockTime,"قفل التطبيق");
        lockTime.SelectedIndex=Array.IndexOf(DeviceLock.Delays,deviceLock.Delay);
        string LockHelp()=>deviceLock.Delay<0?"اختر مدة لتفعيل القفل وتعيين رمز PIN خاص بالتطبيق.":
            "يتطلب فتح التطبيق والعودة بعد Win+L رمز التطبيق. المدة تخص الانتقال إلى تطبيق آخر.";
        var lockStatus=Text(LockHelp(),14);
        var changePin=ButtonFor("تغيير رمز التطبيق",()=>Guard(()=>deviceLock.Change(owner,deviceLock.Delay,true)),FluentIcons.LockClosed);
        changePin.IsEnabled=deviceLock.Delay>=0;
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
                changePin.IsEnabled=deviceLock.Delay>=0;lockTime.IsEnabled=true;
            }
        };
        return SettingsCard(SettingsTitles[3],FluentIcons.LockClosed,lockTime,changePin,lockStatus);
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
            double scale=1+appearance.Level*.05;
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

    void ShowStorageBreakdown(BackupDetails details,Window owner)
    {
        var rows=new UniformGrid{Columns=2};
        void Add(string title,long value){
            var row=StorageRow(title,BackupSize(value));row.Margin=new Thickness(6,4,6,4);rows.Children.Add(row);
        }
        Add("الرواتب",details.Payroll);Add("الاستقطاعات",details.Deductions);Add("الملاك",details.Staff);
        Add("الكتب والمرفقات",details.Books);Add("حسابات الجهات",details.Accounts);Add("دفعات إعادة المبالغ",details.Refunds);
        Add("بيانات الأشهر",details.Months);Add("الإعدادات والدفاتر",details.Settings);Add("فهرس النسخة وبنية ZIP",details.Other);
        if(details.Trust is {} trust)Add("أمانات الرواتب",trust);
        var content=Column(SettingsHeading("تفصيل المساحة",FluentIcons.DataPie),StorageRow("حجم النسخة الحالية",BackupSize(details.Total)),rows);
        if(details.Trust==null && details.TrustBeforeCompression>0)
            content.Children.Add(Text("من الإعدادات · أمانات الرواتب قبل الضغط   "+BackupSize(details.TrustBeforeCompression),13));
        content.Children.Add(Text("يُنقل ملف النسخة عند الحفظ. يُنشأ فهرس البحث محلياً عند فتح النسخة.",13));
        var dialog=new ActionWindow{Title="تفصيل المساحة",Owner=owner,FlowDirection=FlowDirection.RightToLeft,
            WindowStartupLocation=WindowStartupLocation.CenterOwner,SizeToContent=SizeToContent.Height,
            Width=Math.Min(580,Math.Min(ActualWidth-24,SystemParameters.WorkArea.Width)),MinWidth=300,MinHeight=180};
        var close=ButtonFor("إغلاق",()=>dialog.Close(),FluentIcons.Dismiss);close.IsCancel=true;
        content.Children.Add(SettingsActions(close));dialog.Content=new ScrollViewer{Content=Box(content),VerticalScrollBarVisibility=ScrollBarVisibility.Auto};dialog.ShowDialog();
    }
}
