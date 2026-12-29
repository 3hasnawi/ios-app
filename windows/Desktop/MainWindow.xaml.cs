using System.IO;
using System.Text.Json;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Data;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Media.Animation;
using System.Windows.Media.Imaging;
using System.Windows.Threading;
using Microsoft.Win32;

namespace AnbarPayroll.Desktop;

public partial class MainWindow : Window
{
    private readonly Store store;
    private CancellationTokenSource pageReads=new();
    private readonly TaskCompletionSource<bool> workspaceReady=new(TaskCreationOptions.RunContinuationsAsynchronously);
    private bool startupBlocked;

    private (string? Revision,string Month,Task<SalaryDesktop.Core.SalaryReviewResult> Work,CancellationToken Token)? auditCache;
    Task<SalaryDesktop.Core.SalaryReviewResult> Audit(string month)
    {
        var revision=store.Active;
        var token=pageReads.Token;
        if(auditCache is {} hit&&hit.Revision==revision&&hit.Month==month&&!hit.Work.IsFaulted&&!hit.Work.IsCanceled&&(hit.Work.IsCompletedSuccessfully||!hit.Token.IsCancellationRequested))return hit.Work;
        var prev=months.FirstOrDefault(m=>m.Key==SalaryDesktop.Core.MonthNames.Previous(month))?.Name??"";
        var task=Task.Run(()=>SalaryDesktop.Core.SalaryReview.Prepare(store.Snapshot(token,month,prev),month),token);
        auditCache=(revision,month,task,token);return task;
    }
    private bool initializing=true,windowBusy;
    readonly MainWindow? reportOwner;
    bool busy {get=>windowBusy || reportOwner?.busy==true;set=>windowBusy=value;}
    internal bool HasActiveWorkspaceOperation => Application.Current.Windows.OfType<MainWindow>()
        .Any(workspace => workspace.windowBusy || workspace.windowSyncing || workspace.activities.Count > 0);
    private string page="الرئيسية";
    private List<MonthInfo> months=[];
    private List<string> agencies=[];
    private MonthInfo? SelectedMonth=>Period.SelectedItem as MonthInfo;
    private const string DeductionsName="الاستقطاعات", AgencyPage="جهات التنفيذ", EmployeePage="كشف استقطاعات منتسب", HistoryPage="بحث الاستقطاعات";
    const string AdasaName="عدسة";
    AdasaDesk? adasaDesk;
    const string ArchiveName="الأرشيف";
    private static readonly (string Name,string Icon,string Filled)[] Sections=[
        ("الرئيسية",FluentIcons.Home,FluentIcons.HomeFilled),
        (DeductionsName,FluentIcons.ReceiptMoney,FluentIcons.ReceiptMoneyFilled),
        (TransfersName,FluentIcons.ArrowSwap,FluentIcons.ArrowSwapFilled),
        ("كشف البنك",FluentIcons.BuildingBank,FluentIcons.BuildingBankFilled),
        (ArchiveName,FluentIcons.FolderOpen,FluentIcons.FolderOpenFilled),
        (DirectoryName,FluentIcons.Payment,FluentIcons.PaymentFilled),
        (AdasaName,FluentIcons.Search,FluentIcons.Search)];
    private static readonly (string Name,string Desc,string Icon,string Tone)[] Cards=[
        (AgencyPage,"القيود والمبالغ حسب الجهة",FluentIcons.Scales,"Amber"),
        (EmployeePage,"الجهة والإضبارة والمبلغ والفترة",FluentIcons.PersonMoney,"Blue"),
        (HistoryPage,"البحث والتصفية في سجل القيود",FluentIcons.DocumentSearch,"Blue"),
        ("كشف البنك","فترات المطابقة المحفوظة",FluentIcons.BuildingBank,"Teal"),
        (TransfersName,"كتب المصارف ودفعات الشهر",FluentIcons.ArrowSwap,"Teal"),
        (AuditName,"حالات المراجعة والتغييرات",FluentIcons.ClipboardCheckmark,"Teal"),
        (TrustName,"المنتسبون وحالات الصرف",FluentIcons.Vault,"Violet"),
        (FundingName,"مصروفات الشهر حسب الجهة أو البند",FluentIcons.MoneyHand,"Blue"),
        (VarianceName,"مقارنة مصروفات شهرين",FluentIcons.ChartMultiple,"Blue"),
        (WorkReports.ContractGuaranteeTitle,"حصة 12٪ والتوقيفات الفعلية لكل عقد",FluentIcons.DocumentBriefcase,"Teal"),
        (CommandName,"استقطاعات القيادة للشهر",FluentIcons.ReceiptMoney,"Blue"),
        (HealthName,"المشتركون والمبالغ غير المنتظمة",FluentIcons.HeartPulse,"Rose"),
        (FundName,"الاستقطاعات حسب الفئة",FluentIcons.ShieldPerson,"Amber"),
        (GroupAgencyName,"جهات الكتب أو مديريات التنفيذ من الاستقطاعات",FluentIcons.Gavel,"Amber"),
        (FoodName,"عقد الإطعام وتفاصيل النسبة",FluentIcons.Phone,"Violet"),
        (TaxName,"سجل أمانات عقد الإطعام",FluentIcons.MoneyCalculator,"Blue"),
        (LeaveName,"دفعات الإجازات المتراكمة",FluentIcons.CalendarClock,"Violet"),
        (AccountZeroForm.Name,"بيانات الحساب ورصيده وحركاته الأخيرة",FluentIcons.DocumentData,"Teal"),
        (BankCsvName,"ملفات الحوالات حسب المصرف",FluentIcons.DocumentCsv,"Teal")];
    private List<string> pins=Cards.Take(4).Select(x=>x.Name).ToList();
    private readonly DispatcherTimer debounce=new(){Interval=TimeSpan.FromMilliseconds(220)};
    private int generation,offset;private const int PageSize=150;
    private TextBox? search;private ComboBox? agency,year,monthFilter;
    private DataGrid? grid;private TextBlock? footer;private Button? next,previous;
    readonly Stack<string> pageHistory=new();
    Action? subpageBack;
    IInputElement? focusBeforeSearch;
    TextBox? overlaySearchInput;
    internal bool SearchIsOpen=>SearchLayer.Visibility==Visibility.Visible;

    void UpdateBackButton()=>BackButton.IsEnabled=SearchIsOpen || subpageBack!=null || pageHistory.Count>0;

    void SetSubpageBack(Action back){subpageBack=back;UpdateBackButton();}

    void BackClick(object sender,RoutedEventArgs e)=>NavigateBack();

    void NavigateBack()
    {
        if(SearchIsOpen){CloseKeyboardSearch();return;}
        if(subpageBack!=null){Guard(subpageBack);return;}
        if(pageHistory.TryPop(out var previous))ShowPage(previous,goingBack:true);
    }

    void HandleBackKey(object sender,KeyEventArgs e)
    {
        if(e.Key is not (Key.Back or Key.Escape) || e.KeyboardDevice.Modifiers!=ModifierKeys.None ||
           !BackButton.IsEnabled)return;
        for(var item=e.OriginalSource as DependencyObject;item!=null;item=ElementTree.Parent(item)){
            if(item is MenuBase or System.Windows.Interop.HwndHost ||
               item is ComboBox {IsDropDownOpen:true} or DatePicker {IsDropDownOpen:true})return;
            if(e.Key==Key.Back && item is (TextBoxBase or PasswordBox or ComboBox {IsEditable:true} or DataGridCell {IsEditing:true}))return;
        }
        e.Handled=true;
        if(!e.IsRepeat)NavigateBack();
    }

    void FindPersonClick(object sender,RoutedEventArgs e)=>OpenKeyboardSearch();

    void SearchBackdrop(object sender,MouseButtonEventArgs e)
    {
        if(!ReferenceEquals(e.OriginalSource,SearchLayer))return;
        e.Handled=true;
        CloseKeyboardSearch();
    }

    void OpenKeyboardSearch()
    {
        if(SearchIsOpen){FocusSearchInput();return;}
        focusBeforeSearch=Keyboard.FocusedElement;

        SearchLayer.Visibility=Visibility.Visible;
        UpdateBackButton();
        overlaySearchInput=QuickSearch();
        FocusSearchInput();
        InterfaceMotion.Reveal(SearchLayer);
    }

    void FocusSearchInput()
    {
        if(overlaySearchInput is not {} input || input.IsKeyboardFocused)return;
        // لا ترتبط خانة البحث بالشجرة المرئية إلا بعد تطبيق قالب لوحة البحث.
        if(!input.IsVisible)SearchLayer.UpdateLayout();
        if(input.Focus())return;
        var previous=Keyboard.FocusedElement;
        Dispatcher.InvokeAsync(()=>{
            if(IsActive && SearchIsOpen && overlaySearchInput==input && input.IsVisible &&
               Keyboard.FocusedElement==previous)input.Focus();
        },DispatcherPriority.Loaded);
    }

    bool refreshAfterSearch;
    void RefreshBackgroundPage()
    {
        if(SearchIsOpen)refreshAfterSearch=true;
        else ShowPage(page);
    }

    void CloseKeyboardSearch(bool navigating=false)
    {
        if(!SearchIsOpen)return;
        overlaySearchInput=null;
        SearchLayer.Children.Clear();SearchLayer.Visibility=Visibility.Collapsed;

        UpdateBackButton();
        if(focusBeforeSearch is UIElement {IsVisible:true,IsEnabled:true} target)target.Focus();
        focusBeforeSearch=null;
        if(refreshAfterSearch){
            refreshAfterSearch=false;
            if(!navigating)ShowPage(page);
        }
    }
    public MainWindow(Store source):this(source,null,null) {}

    MainWindow(Store source,MainWindow? owner,string? reportName)
    {
        store=source;
        reportOwner=owner;
        appearance=owner?.appearance??Appearance.Read(store.Root);
        if(owner==null)appearance.Apply();
        InitializeComponent();
        if(owner==null){
            foreach(var section in Sections){
                var button=new Button{Content=section.Name,DataContext=new { section.Icon, section.Filled }};
                AutomationProperties.SetName(button,section.Name);
                button.Click+=(_,_)=>ShowPage(section.Name);
                Nav.Children.Add(button);
            }
            SettingsShortcut.DataContext=new { Icon=FluentIcons.Settings, Filled=FluentIcons.SettingsFilled };
            ConfigureSettingsMenu();
        }else{
            Owner=owner;
            Title=reportName!;
            ShowInTaskbar=false;
            WindowStartupLocation=WindowStartupLocation.CenterOwner;
            Width=Math.Clamp(owner.ActualWidth-80,MinWidth,1180);
            Height=Math.Clamp(owner.ActualHeight-72,MinHeight,780);
            SidePanel.Visibility=SidebarToggle.Visibility=Visibility.Collapsed;
            ((Panel)SyncTransferIndicator.Parent).Children.Remove(SyncTransferIndicator);
            PeriodTools.Children.Insert(0,SyncTransferIndicator);
            ActivityCaption.SetResourceReference(TextBlock.ForegroundProperty,"DeskDim");
        }
        Closing+=(_,e)=>{
            if((reportOwner??this).exitingForUpdate)return;
            if((Application.Current as App)?.Tray?.HideOnClose(this)==true){e.Cancel=true;return;}
            if(!windowBusy && !windowSyncing && (reportOwner==null || activities.Count==0))return;
            e.Cancel=true;
            DeskMessage.Show(this,"توجد عملية بيانات جارية. يمكنك متابعة استخدام التطبيق إلى أن تكتمل.","عملية جارية");
        };
        activityResultTimer.Tick+=HideActivityResult;
        Closed+=(_,_)=>{
            activityResultTimer.Stop();
            pageReads.Cancel();
            pageReads.Dispose();
            if(reportOwner==null)return;
            page=string.Empty;
            debounce.Stop();
            query?.Cancel();
            generation++;
            CanvasArea.Children.Clear();
        };
        SizeChanged+=(_,_)=>AdaptNavigation();
        debounce.Tick+=async (_,_)=>{debounce.Stop();await LoadGrid();};
        PreviewKeyDown+=(_,e)=>{
            if(startupBlocked)return;
            if(e.Key is (Key.K or Key.F) && Keyboard.Modifiers==ModifierKeys.Control){OpenKeyboardSearch();e.Handled=true;}
        };
        KeyDown+=HandleBackKey;
        Loaded+=InitializeWorkspace;
        async void InitializeWorkspace(object sender,RoutedEventArgs args){
            Loaded-=InitializeWorkspace;
            if(owner!=null){
                months=owner.months;
                agencies=owner.agencies;
                workPreferences=new(owner.workPreferences);
                Period.ItemsSource=months;
                Period.SelectedItem=owner.SelectedMonth;
                initializing=false;
                Guard(()=>ShowPage(reportName!,goingBack:true));
                return;
            }
            await OpenWorkspace();
        }
    }

    async Task OpenWorkspace()
    {
        startupBlocked=true;
        SidePanel.IsEnabled=false;PeriodTools.IsEnabled=false;
        CanvasArea.Children.Clear();
        CanvasArea.Children.Add(new DataLoadingState("جارٍ فتح البيانات وتجهيز الفهرس…"));
        string? revision;
        try{
            var data=await Task.Run(()=>{
                store.UpgradeIndex();
                return (Revision:store.Active,Preferences:store.ReadWorkPreferences(),Months:store.Months(),Agencies:store.Agencies());
            });
            revision=data.Revision;
            if(!IsLoaded)return;
            LoadWorkPreferences(data.Preferences);
            ApplyPeriods(data.Months,data.Agencies,null);
            startupBlocked=false;
            SidePanel.IsEnabled=true;PeriodTools.IsEnabled=true;
            ShowPage("الرئيسية");
            workspaceReady.TrySetResult(true);
        }catch(Exception ex){
            if(!IsLoaded)return;
            startupBlocked=true;
            SidePanel.IsEnabled=false;PeriodTools.IsEnabled=false;
            workspaceReady.TrySetResult(false);
            CanvasArea.Children.Clear();
            var recovery=Column();
            CanvasArea.Children.Add(recovery);
            recovery.Children.Add(Text("تعذّر فتح البيانات. "+ex.Message,16));
            recovery.Children.Add(CommandRow(ButtonFor("إعادة المحاولة",async ()=>await OpenWorkspace(),FluentIcons.ArrowSync),
                ButtonFor("استعادة نسخة محفوظة",async ()=>{
                var file=new OpenFileDialog{Filter="نسخة احتياطية (*.zip)|*.zip"};
                if(file.ShowDialog(this)!=true)return;
                if(DeskMessage.Show(this,"اعتماد النسخة المختارة لاستعادة بيانات التطبيق؟","استعادة نسخة",MessageBoxButton.YesNo,MessageBoxImage.Question,MessageBoxResult.No)!=MessageBoxResult.Yes)return;
                CanvasArea.IsEnabled=false;
                try{await Task.Run(()=>store.RestoreAtStartup(file.FileName));await OpenWorkspace();}
                catch(Exception error){Error(error);}
                finally{CanvasArea.IsEnabled=true;}
            },FluentIcons.FolderOpen)));
            return;
        }
        try{
            if(revision!=null)await Task.Run(()=>store.PreparePersonIndex(revision));
        }catch(Exception ex){if(IsLoaded)Status.Text="تعذّر تجهيز فهرس البحث. "+ex.Message;}
    }
    void Guard(Action work){try{work();}catch(Exception e){Error(e);}}
    string? captureDirectory;
    void Error(Exception e){
        if(captureDirectory!=null){
            File.WriteAllText(Path.Combine(captureDirectory,"capture-error.txt"),e.ToString());
            Application.Current.Shutdown(1);
            return;
        }
        if(reportOwner!=null && !IsLoaded)return;Status.Text="تعذّر إكمال العملية. "+e.Message;DeskMessage.Show(this,e.Message,"قسم الحسابات",MessageBoxButton.OK,MessageBoxImage.Warning);}
    void Reload(bool preservePeriod=false){
        var key=preservePeriod?SelectedMonth?.Key:null;
        LoadWorkPreferences(store.ReadWorkPreferences());
        ApplyPeriods(store.Months(),store.Agencies(),key);
    }
    void ApplyPeriods(List<MonthInfo> savedMonths,List<string> savedAgencies,int? key){
        initializing=true;
        try{
            months=savedMonths;agencies=savedAgencies;
            Period.ItemsSource=months;
            Period.SelectedItem=months.FirstOrDefault(m=>m.Key==key)??months.FirstOrDefault();
        }finally{initializing=false;}
    }
    static TextBlock Text(string s,double size=15,bool bold=false){
        var text=new DisplayText{Text=s,FontWeight=bold?FontWeights.SemiBold:FontWeights.Normal,TextWrapping=TextWrapping.Wrap,VerticalAlignment=VerticalAlignment.Center};
        text.SetResourceReference(TextBlock.FontSizeProperty,Appearance.FontKey(size));return text;
    }
    const double IconLabelGap=8;
    static CenteredIcon Glyph(string s,bool besideText=false){
        var glyph=new CenteredIcon{Text=s,FontSize=20,Margin=new Thickness(0,0,besideText?IconLabelGap:0,0)};
        glyph.SetResourceReference(Control.ForegroundProperty,"DeskDim");
        return glyph;
    }
    internal static Button ButtonFor(string title,Action click,string glyph="",bool primary=false,bool options=false,bool acceptOnEnter=false)
    {
        var label=new StackPanel{Orientation=Orientation.Horizontal};if(glyph!=""){
            var symbol=Glyph(glyph,besideText:true);
            if(primary)symbol.SetResourceReference(Control.ForegroundProperty,"DeskPrimaryText");
            label.Children.Add(symbol);
        }
        label.Children.Add(Text(title,14,true));
        Button b=options?new DeskOptionsButton():new Button();
        if(acceptOnEnter){b.IsDefault=true;AutomationProperties.SetAcceleratorKey(b,"Enter");}
        if(options)b.SetResourceReference(StyleProperty,typeof(Button));
        b.Content=label;b.Margin=new Thickness(3);b.HorizontalContentAlignment=HorizontalAlignment.Center;
        if(primary){b.SetResourceReference(BackgroundProperty,"DeskPrimaryFill");b.SetResourceReference(ForegroundProperty,"DeskPrimaryText");}
        AutomationProperties.SetName(b,title);b.Click+=(_,_)=>click();return b;
    }
    static void SetButtonIcon(Button button,string glyph,double size,double iconSize=20)
    {
        button.SetResourceReference(StyleProperty,"DeskIconButton");
        button.Width=button.Height=size;
        button.Content=new CenteredIcon{Text=glyph,FontSize=iconSize};
    }
    // DialogSurface already supplies the rounded outline. The form only needs insets.
    static Border DialogBody(UIElement content)=>new(){Child=content,Padding=new Thickness(16,6,16,14)};

    static Border Box(UIElement content,string background="DeskReviewSurface"){
        var card=new Border{Child=content,Padding=new Thickness(17),BorderThickness=new Thickness(1),CornerRadius=new CornerRadius(14),Margin=new Thickness(4)};
        card.SetResourceReference(System.Windows.Documents.TextElement.ForegroundProperty,"DeskInk");
        card.SetResourceReference(Border.BackgroundProperty,background);
        card.SetResourceReference(Border.BorderBrushProperty,"DeskLine");
        return card;
    }
    static WrapPanel Bar(params UIElement[] items){var b=new WrapPanel();foreach(var item in items)b.Children.Add(item);return b;}
    static FrameworkElement Labeled(string title,FrameworkElement input,double width=160){var p=new StackPanel{Width=width,HorizontalAlignment=HorizontalAlignment.Right,Margin=new Thickness(4)};p.Children.Add(Text(title,12,true));input.Margin=new Thickness(0,4,0,0);AutomationProperties.SetName(input,title);p.Children.Add(input);return p;}
    static Border FilterBar(params (string Label,Control Input,double Weight)[] fields)
    {
        var row=new Grid();
        AutomationProperties.SetAutomationId(row,"ReportFilterRow");
        int inputCount=fields.Count(f=>f.Input is not Button);
        foreach(var (label,input,weight) in fields){
            int index=row.ColumnDefinitions.Count;
            var width=weight>0?new GridLength(weight,GridUnitType.Star):GridLength.Auto;
            row.ColumnDefinitions.Add(new ColumnDefinition{Width=width,MaxWidth=inputCount==1?440:double.PositiveInfinity});
            FrameworkElement cell;
            if(input is Button){
                input.VerticalAlignment=VerticalAlignment.Bottom;
                cell=input;
            }else{
                var caption=Text(label,12,true);
                caption.TextWrapping=TextWrapping.NoWrap;
                caption.TextTrimming=TextTrimming.CharacterEllipsis;
                caption.ToolTip=label;
                input.MinHeight=30;input.Padding=new Thickness(5,2,5,2);
                input.Margin=new Thickness(0,2,0,0);
                AutomationProperties.SetName(input,label);
                if(input is ComboBox combo){
                    string path=string.IsNullOrEmpty(combo.DisplayMemberPath)?"SelectedItem":"SelectedItem."+combo.DisplayMemberPath;
                    combo.SetBinding(ToolTipProperty,new Binding(path){Source=combo});
                }
                cell=Column(caption,input);
            }
            cell.Margin=new Thickness(3,0,3,0);
            Grid.SetColumn(cell,index);row.Children.Add(cell);
        }
        var border=Box(row);border.Padding=new Thickness(5);return border;
    }
    static ComboBox Choices(IEnumerable<string> values){var c=new ComboBox{ItemsSource=values.ToList(),ItemTemplate=(DataTemplate)Application.Current.FindResource("DisplayNumberItem"),SelectedIndex=0};return c;}
    static StackPanel Column(params UIElement[] items){var p=new StackPanel();foreach(var i in items)p.Children.Add(i);return p;}
    static DataGrid GridView(params (string Title,string Field,double Width)[] cols)
        => GridViewWithAmounts([], cols);

    static DataGrid GridViewWithAmounts(int[] amountColumns, params (string Title,string Field,double Width)[] cols)
    {
        var grid=new DataGrid();
        var textStyle=(Style)grid.FindResource("GridValueText");
        var amountStyle=(Style)grid.FindResource("GridAmountText");
        var numerals=(DisplayNumberConverter)grid.FindResource("NumeralConverter");
        for(int i=0;i<cols.Length;i++){
            var column=cols[i];
            grid.Columns.Add(new DataGridTextColumn{
                ElementStyle=amountColumns.Contains(i)?amountStyle:textStyle,
                Header=column.Title,
                Binding=new Binding(column.Field){Mode=BindingMode.OneWay,Converter=numerals},
                Width=new DataGridLength(column.Width,DataGridLengthUnitType.Star),MinWidth=65
            });
        }
        return grid;
    }
    void PeriodChanged(object s,SelectionChangedEventArgs e)
    {
        if(initializing)return;
        contractMonth=null;
        bankPeriodId=null;
        if(page!=DirectoryName)ShowPage(page);
    }
    void SetSectionTitle(string title)
    {
        if(PageTitle.Text==title)return;
        PageTitle.Text=title;
        if(PageTitle.IsVisible)InterfaceMotion.RevealSectionTitle(PageTitle);
    }

    void SectionTitleVisibilityChanged(object sender,DependencyPropertyChangedEventArgs e)
    {
        if(e.NewValue is true && sender is TextBlock title && title.Text.Length>0)
            InterfaceMotion.RevealSectionTitle(title);
    }

    void ShowPage(string name,Review? review=null,bool goingBack=false)
    {
        if(startupBlocked)return;
        if(name==VarianceName){OpenExpenseVariance();return;}
        if(name==FundingName){workPageLoad=OpenExpenses();return;}
        if(name is TransfersName or "التحويلات" or "ملفات التحويل")name=CurrentTransfers;
        if(name is DeductionsName or EmployeePage or HistoryPage)name=AgencyPage;
        LedgerPeriodHeader.Visibility=name==AgencyPage?Visibility.Visible:Visibility.Collapsed;
        ContractYearHeader.Visibility=name==WorkReports.ContractGuaranteeTitle?Visibility.Visible:Visibility.Collapsed;
        Period.Visibility=name==RefundTransfers || name==AdasaName || name==AgencyPage || name==WorkReports.ContractGuaranteeTitle?Visibility.Collapsed:Visibility.Visible;
        CloseKeyboardSearch(navigating:true);
        if(name!=RefundTransfers)refundQuery="";
        if(name=="الرئيسية")pageHistory.Clear();
        else if(page!=name && !goingBack)pageHistory.Push(page);
        subpageBack=null;UpdateBackButton();
        pageReads.Cancel();pageReads.Dispose();pageReads=new();
        query?.Cancel();generation++;debounce.Stop();page=name;
        SetSectionTitle(name switch{AgencyPage when reportOwner!=null && Title is (AgencyPage or EmployeePage or HistoryPage)=>Title,AgencyPage=>DeductionsName,CurrentTransfers or DeferredTransfers=>TransfersName,DirectoryName=>DirectoryTitle,_=>name});CanvasArea.Children.Clear();grid=null;
        bool fitViewport=name is RefundTransfers or AdasaName or "الرئيسية" or "الإعدادات" or AgencyPage;
        CanvasArea.MinWidth=fitViewport || name==FoodName?0:628;
        CanvasArea.MinHeight=fitViewport?0:400;
        UpdateTransferTabs(name);
        string active=name switch{AgencyPage=>DeductionsName,TransfersName or CurrentTransfers or DeferredTransfers or RefundTransfers or CustomBooks=>TransfersName,_=>name};
        foreach(var button in Nav.Children.OfType<Button>().Append(SettingsShortcut)){
            bool current=Equals(button.Content,active);
            button.Style=(Style)FindResource(current?"CurrentNavigationRow":"NavigationRow");
            AutomationProperties.SetItemStatus(button,current?"القسم الحالي":"");
        }
        AdaptNavigation();
        Status.Text=store.Active==null?"استورد نسخة احتياطية أو ملف بيانات من الإعدادات لبدء العمل.":"تُعرض البيانات من النسخة المحفوظة محلياً";
        if(name==AdasaName){
            if(adasaDesk==null){
                adasaDesk=new AdasaDesk();
                Closed+=(_,_)=>adasaDesk.Dispose();
            }
            CanvasArea.Children.Add(adasaDesk);
            Status.Text="عدسة · فهرس محلي مستقل عن النسخ الاحتياطية";
            return;
        }
        if(name=="الرئيسية")homeLoad=Home();else if(name=="الإعدادات")Settings();else if(name==DirectoryName)workPageLoad=ShowAccountDirectory();else if(name=="كشف البنك")Bank();else if(WorkPages.Contains(name)||IsTransferPage(name))workPageLoad=WorkPage(name);else if(name==ArchiveName)Books();else if(name==AgencyPage)DeductionGrid(review);
        InterfaceMotion.Reveal(CanvasArea);
    }
    bool wideSidebarCollapsed, narrowSidebarExpanded;
    bool NarrowWindow=>ActualWidth<1050;
    bool SidebarCollapsed=>NarrowWindow?!narrowSidebarExpanded:wideSidebarCollapsed;

    void ToggleSidebar(object sender,RoutedEventArgs e)
    {
        if(NarrowWindow)narrowSidebarExpanded=!narrowSidebarExpanded;
        else wideSidebarCollapsed=!wideSidebarCollapsed;
        AdaptNavigation(animate:true);
    }

    void AdaptNavigation(bool animate=false)
    {
        bool compact=SidebarCollapsed;
        double target=compact?62:194;
        if((double)SidePanel.GetAnimationBaseValue(WidthProperty)!=target){
            double from=SidePanel.Width;
            SidePanel.Width=target;
            DoubleAnimation? transition=null;
            if(animate && IsLoaded && InterfaceMotion.Enabled){
                double milliseconds=Math.Clamp(220*Math.Abs(target-from)/132,70,220);
                transition=new DoubleAnimation(from,target,TimeSpan.FromMilliseconds(milliseconds)){
                    EasingFunction=new CubicEase{EasingMode=EasingMode.EaseOut}, FillBehavior=FillBehavior.Stop
                };
            }
            SidePanel.BeginAnimation(WidthProperty,transition);
        }
        var action=compact?"توسيع القائمة الجانبية":"طي القائمة الجانبية";
        SidebarToggle.ToolTip=action;
        AutomationProperties.SetName(SidebarToggle,action);
        NavScroller.VerticalScrollBarVisibility=compact?ScrollBarVisibility.Hidden:ScrollBarVisibility.Auto;
        bool shortWindow=ActualHeight<500;
        StatusBand.Padding=shortWindow?new Thickness(8,1,8,1):new Thickness(25,6,25,6);
        BodyViewport.Margin=shortWindow?new Thickness(6,1,6,1):NarrowWindow?new Thickness(6):new Thickness(26,22,26,10);
        foreach(var button in Nav.Children.OfType<Button>()){
            button.ToolTip=compact?AutomationProperties.GetName(button):null;
        }
    }
    void OpenReportCard(string name)
    {
        // هذان الكشفان يفتحان عارضهما مباشرة.
        Guard(()=>{
            if(name==AccountZeroForm.Name){OpenAccountZero();return;}
            if(name is FundingName or VarianceName){
                if(SelectedMonth==null || store.Active==null)DeskMessage.Show(this,"اختر شهراً محفوظاً لعرض الكشف.",name);
                else ShowPage(name);
                return;
            }
            var revision=store.Active;
            var report=new MainWindow(store,this,name);
            report.ShowDialog();
            if(store.Active!=revision){
                Reload(preservePeriod:true);
                RefreshBackgroundPage();
            }
        });
    }

    void Activate(string name)
    {
        ShowPage(name);
    }
    void EditPins()
    {
        var pending=pins.ToList();var body=new StackPanel{Margin=new Thickness(15)};
        var dialog=new ActionWindow{Owner=this,Title="تخصيص كشوفي المثبتة",Content=new ScrollViewer{Content=body,VerticalScrollBarVisibility=ScrollBarVisibility.Auto,HorizontalScrollBarVisibility=ScrollBarVisibility.Auto},SizeToContent=SizeToContent.WidthAndHeight,WindowStartupLocation=WindowStartupLocation.CenterOwner};
        void Draw(){body.Children.Clear();foreach(var name in pending.Concat(Cards.Select(c=>c.Name).Except(pending)).ToArray()){
            var check=new CheckBox{Content=name,IsChecked=pending.Contains(name),Width=200,VerticalAlignment=VerticalAlignment.Center};
            check.Click+=(_,_)=>{if(check.IsChecked==true)pending.Add(name);else pending.Remove(name);Draw();};
            var up=ButtonFor("تحريك لأعلى",()=>{var i=pending.IndexOf(name);(pending[i-1],pending[i])=(pending[i],pending[i-1]);Draw();});SetButtonIcon(up,FluentIcons.ArrowUp,32);up.ToolTip="تحريك لأعلى";up.IsEnabled=pending.IndexOf(name)>0;
            var down=ButtonFor("تحريك لأسفل",()=>{var i=pending.IndexOf(name);(pending[i+1],pending[i])=(pending[i],pending[i+1]);Draw();});SetButtonIcon(down,FluentIcons.ArrowDown,32);down.ToolTip="تحريك لأسفل";down.IsEnabled=pending.Contains(name)&&pending.IndexOf(name)<pending.Count-1;body.Children.Add(CommandRow(check,up,down));}
            body.Children.Add(ButtonFor("حفظ التخصيص",()=>dialog.DialogResult=true,FluentIcons.Save,true, acceptOnEnter:true));}
        Draw();if(dialog.ShowDialog()==true)Guard(()=>{SavePins(pending);ShowPage(page);});
    }
    Button BackupLocationButton(bool upload,Action? leave=null)
    {
        var menu=new ContextMenu{FlowDirection=FlowDirection.RightToLeft,Placement=System.Windows.Controls.Primitives.PlacementMode.Bottom};
        MenuAction(menu,"OneDrive",()=>{leave?.Invoke();OpenWorkspaceSync(upload); });
        MenuAction(menu,"محلي",()=>{leave?.Invoke();if(upload)ExportBackup();else _=ImportBackup();});
        MenuAction(menu,"عبر الواي فاي",()=>{leave?.Invoke();OpenWiFiBackup(upload); });
        var button=ButtonFor(upload?"رفع نسخة":"استيراد نسخة",()=>DeskOptionsButton.Open(menu),upload?FluentIcons.ArrowUpload:FluentIcons.ArrowDownload,upload,options:true);
        menu.PlacementTarget=button;
        button.ContextMenu=menu;
        button.IsEnabled=!upload || store.Active!=null;
        return button;
    }
    void ExportBackup()
    {
        if(busy || syncing || store.Active==null)return;
        var dialog=new SaveFileDialog{Title="رفع نسخة · محلي",FileName=Store.BackupName,
            Filter="نسخة احتياطية مشتركة (*.zip)|*.zip",DefaultExt=".zip"};
        if(dialog.ShowDialog(this)!=true)return;
        _=Working(measured=>store.ExportBackup(dialog.FileName,measured),"صُدّرت النسخة. يمكنك استرجاع هذا الملف على الآيفون أو استيراده على حاسبة أخرى.",kind:ActivityKind.Save);
    }
    async Task ImportBackup()
    {
        if(busy || syncing)return;
        var d=new OpenFileDialog{Filter="نسخة احتياطية مشتركة (*.zip)|*.zip",Title="استيراد نسخة"};
        if(d.ShowDialog(this)!=true)return;
        if(store.Active!=null && DeskMessage.Show(this,
            "سيستبدل استيراد «"+Path.GetFileName(d.FileName)+"» بيانات هذه الحاسبة، بما فيها الدفعات المحفوظة. هل تريد المتابعة؟",
            "استيراد نسخة",MessageBoxButton.YesNo,MessageBoxImage.Question,MessageBoxResult.No)!=MessageBoxResult.Yes)return;
        syncing=true;
        using var activity=BeginActivity(ActivityKind.Import,"جارٍ التحقق من ملف النسخة…");
        transferActivity=activity;
        ShowSyncProgress();
        try{
            var stamp=store.WorkspaceStamp;
            SetSyncStatus("جارٍ التحقق من ملف النسخة…");
            await MarkWorkspacePoint("import");
            var progress=new Progress<string>(SetSyncStatus);
            using var verified=await Task.Run(()=>store.PrepareWorkspace(d.FileName,true,progress));
            await InstallVerifiedRestore(d.FileName,stamp,verified);
            RefreshBackgroundPage();
            SetSyncStatus("تم التحقق من النسخة واستيراد بياناتها.");
            activity.Complete();
        }catch(OperationCanceledException){activity.Cancel();SetSyncStatus("أُلغي الاسترجاع.");}
        catch(Exception ex){SetSyncStatus("تعذّر استرجاع النسخة: "+ex.Message);}
        finally{syncing=false;transferActivity=null;ShowSyncProgress();}
    }
    void Books(string? monthFilter=null,string term="",Guid? selectedId=null)
    {
        var revision=store.Active;
        var entries=store.Books();var dock=new DockPanel{Background=Brushes.Transparent};CanvasArea.Children.Add(dock);
        var picker=Choices(new[]{"كل الأشهر"}.Concat(entries.Select(b=>b.Month).Distinct()));
        if(monthFilter!=null && picker.Items.Contains(monthFilter))picker.SelectedItem=monthFilter;
        var searchBook=new TextBox{Text=term,Width=180,ToolTip="بحث في بيانات الكتاب ونص صفحاته"};
        var add=ButtonFor("إضافة كتاب",()=>Guard(ImportSigned),FluentIcons.Add,true);
        add.ToolTip="اختر ملف PDF أو صور JPG لكتاب واحد، أو اسحبها إلى الأرشيف.";
        add.IsEnabled=store.Active!=null && months.Count>0;
        bool dropPending=false;
        dock.AllowDrop=add.IsEnabled;
        dock.PreviewDragOver+=(_,e)=>{
            if(!e.Data.GetDataPresent(DataFormats.FileDrop))return;
            e.Effects=!dropPending && !busy && !syncing && e.Data.GetData(DataFormats.FileDrop) is string[] paths &&
                BookImport.Accepts(paths)?e.AllowedEffects & DragDropEffects.Copy:DragDropEffects.None;
            e.Handled=true;
        };
        dock.PreviewDrop+=(_,e)=>{
            if(e.Data.GetData(DataFormats.FileDrop) is not string[] paths)return;
            e.Handled=true;
            e.Effects=DragDropEffects.None;
            if(dropPending || busy || syncing || !e.AllowedEffects.HasFlag(DragDropEffects.Copy) || !BookImport.Accepts(paths))return;
            e.Effects=DragDropEffects.Copy;
            dropPending=true;
            // Return to Explorer before opening the modal archive form.
            Dispatcher.InvokeAsync(()=>{
                try{
                    if(dock.IsLoaded && store.Active==revision && !busy && !syncing)Guard(()=>ImportSignedFiles(paths));
                }finally{dropPending=false;}
            },DispatcherPriority.Background);
        };
        var scan=ButtonFor("مسح كتاب بالسكنر",()=>Guard(()=>{
            if(ArchiveScanner.Scan(this) is {} pdf)ArchiveSigned("كتاب موقّع",()=>pdf);
        }),FluentIcons.Scan);scan.IsEnabled=add.IsEnabled;
        picker.MinWidth=140;
        picker.MaxWidth=190;
        picker.HorizontalAlignment=HorizontalAlignment.Left;
        foreach(var action in new[]{add,scan}){
            action.MinHeight=30;
            action.Padding=new Thickness(9,3,9,3);
        }
        var top=FilterBar(("بحث في الأرشيف",searchBook,0),("شهر الكتاب",picker,1),
                          ("",add,0),("",scan,0));
        // Keep the scan command on the row when the content area is narrow.
        var scanLabel=(StackPanel)scan.Content;
        var scanIcon=(CenteredIcon)scanLabel.Children[0];
        var scanText=(TextBlock)scanLabel.Children[1];
        var iconMargin=scanIcon.Margin;
        scan.ToolTip="مسح كتاب بالسكنر";
        top.SizeChanged+=(_,_)=>{
            bool compact=top.ActualWidth<710*appearance.LayoutScale;
            scanText.Visibility=compact?Visibility.Collapsed:Visibility.Visible;
            scanIcon.Margin=compact?new Thickness(0):iconMargin;
        };
        DockPanel.SetDock(top,Dock.Top);dock.Children.Add(top);
        var list=GridView(("اسم الكتاب","Title",2.3),("رقم الكتاب","Number",1),("الجهة","Agency",1.5),("الشهر","Month",1),("الصفحات","Pages",.6),("الصفحة المطابقة","MatchPage",.8),("من نص الصفحة","Snippet",2));
        async Task EditBook(ArchivedBook book){
            if(revision==null)return;
            var pages=ArchiveEditPages(book,out var preparePages);
            if(await BookInformation(book.Title,book,pages) is not {} info)return;
            var buildPdf=preparePages();
            if(buildPdf==null && (book.Title,book.Number??"",book.Month,book.Agency)==info)return;
            await Working(()=>store.EditBook(revision,book.Id,info.Title,info.Month,info.Entity,info.Number,buildPdf?.Invoke()),
                buildPdf==null?"حُفظت معلومات الكتاب.":"حُفظ الكتاب بترتيب الصفحات المعروض.",()=>{
                    if(!list.IsLoaded){RefreshBackgroundPage();return;}
                    CanvasArea.Children.Clear();
                    Books(picker.SelectedItem as string,searchBook.Text,book.Id);
                });
        }
        bool opening=false;
        async Task PreviewBook(ArchivedBook book){
            if(opening)return;
            list.SelectedItem=book;opening=true;
            try{
                var bytes=await Task.Run(()=>store.ReadBook(book));
                if(list.IsLoaded && store.Active==revision && Equals(list.SelectedItem,book))
                    new ReportWindow(bytes,book.Title,initialPage:(book as ArchiveResult)?.MatchPage,archiveCopy:true){Owner=this}.ShowDialog();
            }catch(Exception ex){if(list.IsLoaded)Error(ex);}
            finally{opening=false;}
        }
        PrintPreviewShortcut.Enable(list,"معاينة الكتاب المحدد",()=>{
            if(list.SelectedItem is ArchivedBook book)_=PreviewBook(book);
        },()=>!opening && list.SelectedItem is ArchivedBook);
        void ShowBookMenu(ArchivedBook book,ContextMenu menu){
            if(revision==null)return;
            var edit=new MenuItem{Header="تعديل",Icon=Glyph(FluentIcons.Edit)};
            edit.Click+=async (_,_)=>{try{await EditBook(book);}catch(Exception ex){Error(ex);}};menu.Items.Insert(0,edit);DeskOptionsButton.Open(menu);
        }
        DeskOptionsButton.AddTo(list,(row,anchor)=>{
            if(row.Item is not ArchivedBook book)return;
            var menu=DeskOptionsButton.Menu(anchor);
            MenuAction(menu,"معاينة الكتاب",()=>_=PreviewBook(book));
            ShowBookMenu(book,menu);
        });
        list.ContextMenuOpening+=(_,e)=>{
            if(e.OriginalSource is not DependencyObject source)return;
            var row=ItemsControl.ContainerFromElement(list,source) as DataGridRow;
            var book=row?.Item as ArchivedBook;
            if(book==null && e.CursorLeft<0)book=list.SelectedItem as ArchivedBook;
            if(book==null || revision==null)return;
            list.SelectedItem=book;
            var target=(UIElement?)row??list;
            var placement=e.CursorLeft<0?PlacementMode.Bottom:PlacementMode.MousePoint;
            var value=e.CursorLeft<0?FieldCopy.CurrentCellValue(list):FieldCopy.ValueAt(source);
            var menu=string.IsNullOrEmpty(value)?new ContextMenu{PlacementTarget=target,Placement=placement,FlowDirection=FlowDirection.RightToLeft}
                :FieldCopy.CreateMenu(value,target,placement);
            e.Handled=true;ShowBookMenu(book,menu);
        };
        GridEnter.OnSelectedRow<ArchivedBook>(list,async book=>await PreviewBook(book));
        list.MouseDoubleClick+=async (_,e)=>{
            if(DeskOptionsButton.ContainsHit(e.OriginalSource) || e.ChangedButton!=MouseButton.Left || e.OriginalSource is not DependencyObject hit ||
                ItemsControl.ContainerFromElement(list,hit) is not DataGridRow {Item:ArchivedBook book})return;
            e.Handled=true;await PreviewBook(book);
        };
        var hint=Text("",14);
        var dropHint=Text("إفلات صور أو ملف PDF لإضافة كتاب",12);
        dropHint.SetResourceReference(TextBlock.ForegroundProperty,"DeskDim");
        var baseLine=new DockPanel();DockPanel.SetDock(dropHint,Dock.Right);baseLine.Children.Add(dropHint);baseLine.Children.Add(hint);
        var bottom=Box(baseLine);bottom.Padding=new Thickness(8);
        DockPanel.SetDock(bottom,Dock.Bottom);dock.Children.Add(bottom);
        var feedback=AddSearchResults(dock,list);
        BindArchiveSearch(dock,entries,picker,searchBook,list,hint,feedback);
        if(selectedId!=null)list.SelectedItem=list.Items.OfType<ArchivedBook>().FirstOrDefault(b=>b.Id==selectedId);

    }
    static string BankDate(JsonElement e,string key)=>new DateTimeOffset(2001,1,1,0,0,0,TimeSpan.Zero).AddSeconds(e.GetProperty(key).GetDouble()).ToOffset(TimeSpan.FromHours(3)).ToString("yyyy/MM/dd");
    public async Task Capture(string directory)
    {
        captureDirectory=directory;
        if(!await workspaceReady.Task)throw new IOException("تعذّر فتح مساحة العمل.");
        Directory.CreateDirectory(directory);
        var sample=store.Find(new()).First();
        static Rect ScreenBounds(FrameworkElement item)=>new(item.PointToScreen(new Point()),
            item.PointToScreen(new Point(item.ActualWidth,item.ActualHeight)));
        static IEnumerable<T> Controls<T>(DependencyObject root) where T:DependencyObject{
            if(root is T match)yield return match;
            foreach(var child in LogicalTreeHelper.GetChildren(root).OfType<DependencyObject>())
                foreach(var found in Controls<T>(child))yield return found;
        }
        static void CheckFrame(Window window){
            window.ApplyTemplate();
            if(window is ActionWindow){
                if(!window.AllowsTransparency || window.Template.FindName("FlyoutEdge",window) is not FlyoutSurface)
                    throw new InvalidDataException("إطار النافذة العائمة غير مكتمل: "+window.Title);
                return;
            }
            var chrome=System.Windows.Shell.WindowChrome.GetWindowChrome(window);
            bool fullFrame=window is MainWindow or ReportWindow;
            if(chrome==null || chrome.CornerRadius!=(CornerRadius)window.FindResource("DeskWindowRadius") ||
                chrome.UseAeroCaptionButtons || chrome.CaptionHeight!=(fullFrame?46:32) ||
                (window is not MainWindow && (window.Template.FindName("DialogCaption",window) is CaptionControls)!=fullFrame))
                throw new InvalidDataException("لم يظهر إطار التطبيق الموحّد في نافذة "+window.Title);
        }
        CheckFrame(this);
        Button FindAction(DependencyObject root,string label)=>Controls<Button>(root).FirstOrDefault(b=>AutomationProperties.GetName(b)==label)
            ??throw new InvalidDataException("زر غير موجود في مسار الاختبار: "+label);
        void Click(DependencyObject root,string label)=>FindAction(root,label).RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
        void PressKey(UIElement source,Key key)=>source.RaiseEvent(new KeyEventArgs(
            Keyboard.PrimaryDevice,PresentationSource.FromVisual(this)!,Environment.TickCount,key){RoutedEvent=Keyboard.KeyDownEvent});
        BatchToolbarGrid CheckBatchToolbar(params string[] requiredActions){
            UpdateLayout();
            var toolbar=Controls<BatchToolbarGrid>(CanvasArea).Single();
            foreach(string name in requiredActions)FindAction(TransferRail,name);
            var commands=(FrameworkElement)TransferIcons.Parent;
            double previousMax=TransferRail.MaxWidth;
            try{
                foreach(double width in new[]{Math.Min(previousMax,800),Math.Min(previousMax,480),previousMax}){
                    TransferRail.MaxWidth=width;
                    TransferRail.InvalidateMeasure();
                    UpdateLayout();
                    var tabs=ScreenBounds(TransferNavigation);
                    var actions=ScreenBounds(commands);
                    if(Math.Abs(tabs.Top-actions.Top)>1 || actions.Right>tabs.Left+1)
                        throw new InvalidDataException("اختل صف تبويبات التحويلات وأوامرها.");
                    foreach(Button tab in TransferTabs.Children){
                        var label=(TextBlock)((Grid)tab.Content).Children[1];
                        if((label.Text!=AutomationProperties.GetName(tab) && tab.ToolTip?.ToString()!=AutomationProperties.GetName(tab)) || label.ActualHeight>Math.Ceiling(label.FontSize*2))
                            throw new InvalidDataException("لم يظهر عنوان تبويب التحويل كاملاً في سطر واحد.");
                    }
                }
            }finally{TransferRail.MaxWidth=previousMax;UpdateLayout();}
            return toolbar;
        }
        static void CheckNativePreview(ReportWindow preview,bool expectExcel,bool? editEnabled=null,bool expectNoteEditor=false,bool expectTemplate=false){
            CheckFrame(preview);
            var root=(FrameworkElement)preview.Content;
            var viewer=Controls<Microsoft.Web.WebView2.Wpf.WebView2>(root).Single();
            var uri=new Uri(viewer.CoreWebView2.Source);
            var buttons=Controls<Button>(root).ToArray();
            var expectedActions=new Dictionary<string,bool>();
            if(expectTemplate)expectedActions.Add("تعديل القالب",true);
            if(expectExcel)expectedActions.Add("حفظ Excel",true);
            if(editEnabled.HasValue)expectedActions.Add("تعديل الكشف",editEnabled.Value);
            if(expectNoteEditor)expectedActions.Add("تعديل الملاحظات",true);
            if(!uri.IsFile || !File.Exists(uri.LocalPath) || Path.GetExtension(uri.LocalPath)!=".pdf" ||
                viewer.CoreWebView2.Settings.HiddenPdfToolbarItems!=Microsoft.Web.WebView2.Core.CoreWebView2PdfToolbarItems.None ||
                buttons.Length!=expectedActions.Count || expectedActions.Any(action=>
                    !buttons.Any(button=>AutomationProperties.GetName(button)==action.Key && button.IsEnabled==action.Value)))
                throw new InvalidDataException("أوامر معاينة الكشف لا تطابق نوع المستند.");
        }
        void TracePreview(string step)=>File.AppendAllText(Path.Combine(directory,"preview-checks.txt"),DateTime.UtcNow.ToString("O")+" "+step+Environment.NewLine);
        async Task CheckPreview(string caption="معاينة الكشف",bool expectExcel=false,Action? open=null,Action<ReportWindow>? capture=null,bool? editEnabled=null,bool expectNoteEditor=false,string? printFile=null,bool expectTemplate=false){
            TracePreview("start "+caption);
            var finished=new TaskCompletionSource<bool>(TaskCreationOptions.RunContinuationsAsynchronously);
            var probe=new DispatcherTimer{Interval=TimeSpan.FromMilliseconds(100)};
            probe.Tick+=async (_,_)=>{
                var preview=OwnedWindows.Cast<Window>().SelectMany(w=>w.OwnedWindows.Cast<Window>().Prepend(w)).OfType<ReportWindow>().FirstOrDefault();
                if(preview==null)return;
                probe.Stop();
                try{
                    if(!await preview.Ready.WaitAsync(TimeSpan.FromSeconds(40)))
                        throw new InvalidDataException("أُغلقت نافذة المعاينة قبل تحميل الملف.");
                    await Dispatcher.InvokeAsync(()=>preview.Activate(),DispatcherPriority.ApplicationIdle);
                    TracePreview("ready "+caption);
                    CheckNativePreview(preview,expectExcel,editEnabled,expectNoteEditor,expectTemplate);
                    capture?.Invoke(preview);
                    if(printFile!=null)await preview.PrintPdf(Path.Combine(directory,printFile));
                    if(preview.Owner?.Owner!=null){
                        var caption=(CaptionControls)preview.Template.FindName("DialogCaption",preview);
                        var close=Controls<Button>(caption).Single(b=>AutomationProperties.GetAutomationId(b)=="FrameClose");
                        if(!close.IsVisible || !close.IsEnabled)throw new InvalidDataException("زر إغلاق معاينة الكشف غير متاح.");
                        close.RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
                    }else{
                        var escape=new KeyEventArgs(Keyboard.PrimaryDevice,PresentationSource.FromVisual(preview)!,Environment.TickCount,Key.Escape){RoutedEvent=Keyboard.KeyDownEvent};
                        preview.RaiseEvent(escape);
                        if(!escape.Handled)throw new InvalidDataException("تعذر إغلاق نافذة المعاينة بمفتاح Escape.");
                    }
                    await Dispatcher.InvokeAsync(()=>{},DispatcherPriority.ApplicationIdle);
                    if(preview.IsVisible)throw new InvalidDataException("لم تُغلق نافذة معاينة الكشف.");
                    finished.TrySetResult(true);
                }catch(Exception ex){finished.TrySetException(ex);}
                finally{if(preview.IsVisible)preview.Close();}
            };
            probe.Start();
            try{
                await Dispatcher.InvokeAsync(()=>UpdateLayout(),DispatcherPriority.ApplicationIdle);
                if(open==null)Click(CanvasArea,caption);else open();
                await finished.Task.WaitAsync(TimeSpan.FromSeconds(60));
                TracePreview("closed "+caption);
            }finally{probe.Stop();}
        }
        void CheckBackPosition(bool enabled){
            UpdateLayout();
            var toggleBounds=ScreenBounds(SidebarToggle);
            var backBounds=ScreenBounds(BackButton);
            var sidebar=ScreenBounds(SidePanel);
            double scale=VisualTreeHelper.GetDpi(this).DpiScaleX;
            if(!BackButton.IsVisible || BackButton.IsEnabled!=enabled || Math.Abs(BackButton.ActualWidth-40)>1 ||
               Math.Abs((sidebar.Right-toggleBounds.Right)/scale-8)>1 || toggleBounds.Bottom>sidebar.Top ||
               Math.Abs((sidebar.Left-backBounds.Right)/scale-8)>1)
                throw new InvalidDataException("تغيّر موضع زر الرجوع أو حالته في شريط العنوان.");
        }
        static void CheckIconCenter(Button button,CenteredIcon glyph){
            var drawing=VisualTreeHelper.GetDrawing(glyph);
            if(drawing==null || drawing.Bounds.IsEmpty)
                throw new InvalidDataException("لم تظهر أيقونة "+AutomationProperties.GetName(button));
            var ink=glyph.TransformToAncestor(button).TransformBounds(drawing.Bounds);
            if(Math.Abs(ink.Left+ink.Width/2-button.ActualWidth/2)>1 ||
               Math.Abs(ink.Top+ink.Height/2-button.ActualHeight/2)>1)
                throw new InvalidDataException($"خرجت الأيقونة عن مركز زر {AutomationProperties.GetName(button)}: الرسم {ink}، الزر {button.RenderSize}، الرمز {glyph.RenderSize}");
        }
        void CheckNavigationRows(bool compact){
            UpdateLayout();
            var buttons=Nav.Children.OfType<Button>().ToArray();
            if(buttons.Append(SettingsShortcut).Count(b=>AutomationProperties.GetItemStatus(b)=="القسم الحالي")!=1)
                throw new InvalidDataException("تعذّر تمييز القسم الحالي في القائمة.");
            var settingsBounds=ScreenBounds(SettingsShortcut);
            var sideBounds=ScreenBounds(SidePanel);
            var dpi=VisualTreeHelper.GetDpi(this);
            var logo=ScreenBounds(BrandMark);
            if(!BrandMark.IsVisible || (BrandCaption.ActualWidth<1)!=compact ||
               Math.Abs((logo.Left+logo.Right-settingsBounds.Left-settingsBounds.Right)/(2*dpi.DpiScaleX))>1)
                throw new InvalidDataException("اختلت محاذاة الشعار مع عمود الأيقونات.");
            double sideGap=(sideBounds.Right-settingsBounds.Right)/dpi.DpiScaleX;
            if(!SettingsShortcut.IsVisible || sideGap>(compact?10:15) ||
                (sideBounds.Bottom-settingsBounds.Bottom)/dpi.DpiScaleY>16 ||
                SettingsShortcut.Template.FindName("Label",SettingsShortcut) is not TextBlock {IsVisible:false})
                throw new InvalidDataException("يجب أن يظهر ترس الإعدادات وحده في أسفل يمين القائمة.");
            CheckIconCenter(SettingsShortcut,(CenteredIcon)SettingsShortcut.Template.FindName("NavigationGlyph",SettingsShortcut));
            double? alignedIcon=null;
            foreach(var button in buttons){
                var label=(TextBlock)button.Template.FindName("Label",button);
                var icon=(Border)button.Template.FindName("IconSlot",button);
                var glyph=(CenteredIcon)icon.Child;
                if(compact)CheckIconCenter(button,glyph);
                var section=Sections.Single(row=>row.Name==(string)button.Content);
                bool selected=AutomationProperties.GetItemStatus(button)=="القسم الحالي";
                var family=(FontFamily)FindResource(selected && section.Name!=AdasaName?"FluentFilled":"FluentRegular");
                if(!glyph.FontFamily.Equals(family) || glyph.Text!=(selected?section.Filled:section.Icon) ||
                    !new Typeface(glyph.FontFamily,FontStyles.Normal,FontWeights.Normal,FontStretches.Normal).TryGetGlyphTypeface(out var face) ||
                    !face.CharacterToGlyphMap.ContainsKey(char.ConvertToUtf32(glyph.Text,0)))
                    throw new InvalidDataException("تعذّر تحميل أيقونة القسم من حزمة Fluent.");
                static double Center(FrameworkElement e)=>e.PointToScreen(new Point(e.ActualWidth/2,e.ActualHeight/2)).X;
                double mid=Center(button),iconX=Center(icon),tolerance=VisualTreeHelper.GetDpi(button).DpiScaleX;
                var viewport=(Grid)button.Template.FindName("LabelViewport",button);
                if((viewport.ActualWidth<1)!=compact || (compact?Math.Abs(iconX-mid)>tolerance:
                    label.TextAlignment!=TextAlignment.Left || iconX<=Center(label)) ||
                    alignedIcon.HasValue && Math.Abs(iconX-alignedIcon.Value)>tolerance)
                    throw new InvalidDataException("اختل توسيط عناوين القائمة أو محاذاة أيقوناتها.");
                alignedIcon=iconX;
            }
        }
        async Task ChooseMonth(int key){
            Period.ApplyTemplate();
            UpdateLayout();
            var opener=(System.Windows.Controls.Primitives.ToggleButton)Period.Template.FindName("FieldToggle",Period);
            if(opener.ClickMode!=ClickMode.Release)throw new InvalidDataException("يجب فتح قائمة الشهر عند اكتمال النقرة.");
            if(Math.Abs(opener.ActualHeight-BackButton.ActualHeight)>1)throw new InvalidDataException($"ارتفاع زر الشهر ({opener.ActualHeight}) لا يطابق زر الرجوع ({BackButton.ActualHeight}).");
            opener.SetCurrentValue(System.Windows.Controls.Primitives.ToggleButton.IsCheckedProperty,true);
            await Dispatcher.InvokeAsync(()=>UpdateLayout(),DispatcherPriority.ApplicationIdle);
            if(!Period.IsDropDownOpen)throw new InvalidDataException("تعذر فتح قائمة الأشهر.");
            var month=months.Single(m=>m.Key==key);
            Period.SelectedItem=month;Period.IsDropDownOpen=false;
            if(SelectedMonth!=month)throw new InvalidDataException("تعذر تغيير شهر العمل.");
            await workPageLoad;
        }
        foreach(var (name,file) in new[]{("الرئيسية","home"),(DeductionsName,"deductions"),(EmployeePage,"employee-search"),(TransfersName,"transfers"),("كشف البنك","bank"),("الإعدادات","settings"),(ArchiveName,"archive"),(CurrentTransfers,"transfer-files"),(FundingName,"funding"),(AuditName,"audit"),(SearchName,"search"),("إعادة المبالغ","refunds"),(TrustName,"trusts"),(DeferredTransfers,"deferred-transfers"),(HealthName,"health"),(FundName,"fund"),(FoodName,"food")}){
            if(name==DeductionsName){
                var order=Nav.Children.OfType<Button>().Select(AutomationProperties.GetName).ToList();
                if(order.Contains("الإعدادات") || order.Last()!=AdasaName || order[^2]!=DirectoryName || order[^3]!=ArchiveName || order.IndexOf(DeductionsName)!=1)throw new InvalidDataException("ترتيب قسم الاستقطاعات غير صحيح.");
                Click(Nav,DeductionsName);
                CheckBackPosition(true);
                PressKey(BackButton,Key.Back);
                if(page!="الرئيسية" || BackButton.IsEnabled)throw new InvalidDataException("تعذّر الرجوع إلى الرئيسية بمفتاح الحذف.");
                Click(Nav,DeductionsName);
                CheckNavigationRows(SidebarCollapsed);
                int latest=store.Find(new()).Select(d=>d.Period).DefaultIfEmpty().Max();
                if(Current().Year!=latest/100 || Current().Month!=latest%100 || Current().Agency!="")
                    throw new InvalidDataException("لم يفتح السجل على أحدث شهر فيه قيود استقطاع وكل الجهات.");
                year!.SelectedItem=(sample.Period/100).ToString();monthFilter!.SelectedItem=Arabic.Months[sample.Period%100-1];
                agency!.SelectedItem=sample.Agency;debounce.Stop();await LoadGrid();
                if(search==null||grid!.Items.Count==0||grid.Items.Cast<Deduction>().Any(r=>r.Agency!=sample.Agency))throw new InvalidDataException("تصفية القائمة لا تطابق الجهة المختارة.");
                UpdateLayout();
                var ledgerHeaders=grid.Columns.OfType<DataGridTextColumn>().Where(c=>c.Visibility==Visibility.Visible).OrderBy(c=>c.DisplayIndex).Select(c=>c.Header as string);
                var family=InterfaceTypography.Current.Family;
                if(!Equals(PageTitle.FontFamily,family) || !Equals(agency.FontFamily,family) ||
                    !Equals(search.FontFamily,family) || !Equals(monthFilter.FontFamily,family) || !Equals(year.FontFamily,family))
                    throw new InvalidDataException("خط أدوات سجل الاستقطاعات لا يطابق خط الواجهة.");
                foreach(var weight in new[]{FontWeights.Normal,FontWeights.SemiBold}){
                    var bundled=InterfaceTypography.Current.Plex;
                    var face=new Typeface(bundled,FontStyles.Normal,weight,FontStretches.Normal);
                    if(!face.TryGetGlyphTypeface(out var glyphs) || glyphs.Weight!=weight ||
                       !glyphs.FontUri.ToString().Contains("IBMPlexSansArabic-",StringComparison.OrdinalIgnoreCase) ||
                       !"محاسبي0123456789".All(c=>glyphs.CharacterToGlyphMap.ContainsKey(c)))
                        throw new InvalidDataException("تعذر تحميل خط الواجهة المضمّن بأحرفه العربية وأرقامه.");
                }
                if(!ledgerHeaders.SequenceEqual(new[]{"الرتبة","الاسم","المبلغ","جهة التنفيذ","رقم الإضبارة"}))
                    throw new InvalidDataException("ترتيب أعمدة سجل الاستقطاعات لا يطابق الترتيب المعتمد.");
                var firstRow=grid.Items[0];
                foreach(var column in grid.Columns.Take(3)){
                    grid.ScrollIntoView(firstRow,column);
                    grid.UpdateLayout();
                    grid.CurrentCell=new DataGridCellInfo(firstRow,column);
                    if(column.GetCellContent(firstRow) is not TextBlock displayed ||
                       FieldCopy.CurrentCellValue(grid)!=displayed.Text ||
                       FieldCopy.ValueAt(displayed)!=displayed.Text ||
                       displayed.Parent is DataGridCell cell && FieldCopy.ValueAt(cell)!=displayed.Text)
                        throw new InvalidDataException("تعذّر نسخ قيمة خلية الاستقطاع المعروضة.");
                    if(!Equals(displayed.FontFamily,family) || displayed.FontWeight!=(column==grid.Columns[2]?FontWeights.SemiBold:FontWeights.Normal))
                        throw new InvalidDataException("خط أو وزن خلية الاستقطاعات لا يطابق نوع البيانات.");
                }
                var oldSelection=grid.SelectedItem;
                try{
                    foreach(string mode in new[]{"dark","light"}){
                        (appearance with {Theme=mode}).Apply();
                        foreach(bool select in new[]{false,true}){
                            grid.SelectedItem=select?firstRow:null;
                            var nameColumn=grid.Columns.Single(c=>Equals(c.Header,"الاسم"));
                            grid.ScrollIntoView(firstRow,nameColumn);
                            await Dispatcher.InvokeAsync(UpdateLayout,DispatcherPriority.ApplicationIdle);
                            var expected=(SolidColorBrush)FindResource(select?"DeskSelectedText":"DeskInk");
                            if(nameColumn.GetCellContent(firstRow) is not TextBlock {Foreground:SolidColorBrush ink} ||
                               ink.Color!=expected.Color)
                                throw new InvalidDataException("لون اسم المنتسب لا يتبع مظهر الصف وتحديده.");
                            if(mode=="dark" && select)CaptureWindow((FrameworkElement)Content,"deductions-dark");
                        }
                    }
                }finally{grid.SelectedItem=oldSelection;appearance.Apply();}
                const string account="IQ00TEST00000000000001";
                if(FieldCopy.ValueAt(new TextBox{Text=account})!=account ||
                   FieldCopy.ValueAt(new DisplayText{Text="٠٠١٢٣"} )!=DisplayNumerals.Format("٠٠١٢٣"))
                    throw new InvalidDataException("لم يحافظ النسخ على نص الحقل وأصفاره.");
                if(page!=AgencyPage||Current().Month!=sample.Period%100)throw new InvalidDataException("تعذّر فتح استقطاعات الشهر.");
                var workMonth=SelectedMonth;
                year.SelectedIndex=0;monthFilter.SelectedIndex=0;
                debounce.Stop();await LoadGrid();
                var totals=store.DeductionTotals(new(Agency:sample.Agency));
                if(Current().Year!=0 || Current().Month!=0 || SelectedMonth!=workMonth ||
                    ledgerCount.Text!=DisplayNumerals.Format(Arabic.Money(totals.Count)) ||
                    ledgerTotal.Text!=DisplayNumerals.Format(Arabic.Money(totals.Total)))
                    throw new InvalidDataException("حصيلة كل الفترات أو شهر العمل غير صحيح.");
                if(!Equals(LedgerPeriodHeader.SelectedItem,new LedgerPeriod(0,0)))
                    throw new InvalidDataException("لم يتبع محدد الشريط اختيار كل الفترات.");
                LedgerPeriodHeader.IsDropDownOpen=true;UpdateLayout();
                if(LedgerPeriodHeader.Template.FindName("PART_Popup",LedgerPeriodHeader) is not System.Windows.Controls.Primitives.Popup {IsOpen:true})
                    throw new InvalidDataException("لم تفتح قائمة فترة الاستقطاعات.");
                LedgerPeriodHeader.SelectedItem=new LedgerPeriod(sample.Period/100,sample.Period%100);
                LedgerPeriodHeader.IsDropDownOpen=false;
                debounce.Stop();await LoadGrid();
                if(Current().Year!=sample.Period/100 || Current().Month!=sample.Period%100 || Current().Agency!=sample.Agency || SelectedMonth!=workMonth)
                    throw new InvalidDataException("لم يطبّق محدد الشريط فترة الاستقطاعات مع الحفاظ على الجهة وشهر العمل.");
            }else if(name==EmployeePage){
                search!.Text=sample.Name;
                debounce.Stop();await LoadGrid();
                if(grid!.Items.Count==0||grid.Items.Cast<Deduction>().Any(r=>r.Name!=sample.Name))throw new InvalidDataException("نتائج بحث المنتسب غير مطابقة.");
                grid.SelectedIndex=0;
                if(grid.SelectedItem is not Deduction picked)throw new InvalidDataException("تعذّر اختيار قيد المنتسب.");
                await CheckPreview(expectExcel:true,open:()=>{
                    Exception? dialogError=null;
                    _=Dispatcher.BeginInvoke(DispatcherPriority.ApplicationIdle,new Action(()=>{
                        var dialog=OwnedWindows.OfType<Window>().Single(w=>w.Title=="كشف استقطاع منتسب");
                        try{
                            ComboBox Picker(string label)=>Controls<ComboBox>(dialog).Single(c=>AutomationProperties.GetName(c)==label);
                            var from=Picker("من شهر");var to=Picker("إلى شهر");
                            var agencyField=Picker("جهة الاستقطاع");var referenceField=Picker("رقم وتاريخ الإضبارة");var amountField=Picker("مبلغ الاستقطاع");
                            dialog.UpdateLayout();
                            if(dialog.Width!=410 || dialog.Height!=410 || agencyField.ActualWidth<from.ActualWidth*1.9 ||
                                ScreenBounds(referenceField).Top<=ScreenBounds(agencyField).Top ||
                                ScreenBounds(amountField).Top<=ScreenBounds(referenceField).Top || amountField.SelectedIndex!=0 ||
                                ScreenBounds(from).Top<=ScreenBounds(amountField).Top ||
                                Math.Abs(ScreenBounds(from).Top-ScreenBounds(to).Top)>1)
                                throw new InvalidDataException("أبعاد نافذة كشف المنتسب أو ترتيب حقولها لا يطابق التصميم المربّع.");
                            var expected=store.Find(new(Person:picked.Name,Agency:picked.Agency,Reference:picked.Reference,ExactReference:true))
                                .Select(r=>r.Period).Where(k=>k>0).Distinct().Order().ToArray();
                            if(!from.Items.Cast<MonthInfo>().Select(m=>m.Key).SequenceEqual(expected) ||
                                !to.Items.Cast<MonthInfo>().Select(m=>m.Key).SequenceEqual(expected) ||
                                (from.SelectedItem as MonthInfo)?.Key!=expected.First() || (to.SelectedItem as MonthInfo)?.Key!=expected.Last())
                                throw new InvalidDataException("أشهر كشف المنتسب لا تطابق قيود الجهة والإضبارة.");
                            KeyEventArgs Enter()=>new(Keyboard.PrimaryDevice,PresentationSource.FromVisual(dialog)!,Environment.TickCount,Key.Enter){
                                RoutedEvent=Keyboard.PreviewKeyDownEvent};
                            from.IsDropDownOpen=true;
                            var choosing=Enter();
                            dialog.RaiseEvent(choosing);
                            if(choosing.Handled)throw new InvalidDataException("فُتحت المعاينة أثناء اختيار الشهر.");
                            from.IsDropDownOpen=false;
                            from.Focus();
                            var previewKey=Enter();
                            from.RaiseEvent(previewKey);
                            if(!previewKey.Handled || !dialog.IsVisible)throw new InvalidDataException("لم تعد معاينة Enter إلى خيارات المنتسب.");
                            dialog.Close();
                        }catch(Exception ex){dialogError=ex;dialog.Close();}
                    }));
                    OpenEmployee(picked);
                    if(dialogError!=null)throw dialogError;
                });
            }else if(name==TransfersName){
                Click(Nav,name);await workPageLoad;
                var names=Controls<Button>(TransferTabs).Select(AutomationProperties.GetName).ToArray();
                if(page!=CurrentTransfers||!names.SequenceEqual(new[]{CurrentTransfers,DeferredTransfers,RefundTransfers,"مسودات"})||!Controls<DataGrid>(CanvasArea).Any())throw new InvalidDataException("لم تفتح الدفعة الشاملة مع جدول الشهر وتبويبات التحويلات.");
                Click(TransferTabs,CustomBooks);await workPageLoad;
                FindAction(TransferActions,"إنشاء مسودة");
                if(page!=CustomBooks || !Controls<DataGrid>(CanvasArea).Any() ||
                    TransferActions.Children.Count!=1 || TransferIcons.Children.Count!=0)
                    throw new InvalidDataException("لم يُفتح قسم المسودات في صفحة التحويلات.");
                var books=Controls<DataGrid>(CanvasArea).Single();
                var manual=new SalaryDesktop.Core.LetterTemplate{Title="كتاب يدوي تجريبي",Source="manual",
                    Body="يرجى تحويل مبلغ 12345 لشهر {{الشهر}}.",FirstSigner="رئيس اللجنة\nاسم تجريبي\nمدير الحسابات"};
                var second=manual with{Id=Guid.NewGuid(),Title="كشف حساب تجريبي"};
                books.ItemsSource=new[]{manual,second};books.SelectedItem=manual;
                try{
                    foreach(string mode in new[]{"dark","light"}){
                        (appearance with{Theme=mode}).Apply();
                        await Dispatcher.InvokeAsync(UpdateLayout,DispatcherPriority.ApplicationIdle);
                        if(books.Parent is not Grid {Parent:Border frame} || frame.CornerRadius.TopLeft<=0 || books.BorderThickness!=new Thickness(0))
                            throw new InvalidDataException("إطار المسودات غير مستدير.");
                        foreach(var book in new[]{manual,second}){
                            var title=(TextBlock)books.Columns[0].GetCellContent(book);
                            DependencyObject? parent=title;
                            while(parent is not null and not DataGridCell)parent=VisualTreeHelper.GetParent(parent);
                            if(parent is not DataGridCell cell)throw new InvalidDataException("خلية عنوان الكتاب مفقودة.");
                            bool selected=book==manual;
                            var ink=(SolidColorBrush)FindResource(selected?"DeskSelectedText":"DeskInk");
                            var rowContainer=(DataGridRow)books.ItemContainerGenerator.ContainerFromItem(book);
                            var paper=(SolidColorBrush)FindResource(selected?"DeskSelected":rowContainer.IsMouseOver?"DeskSoft":"DeskPaper");
                            if(title.Foreground is not SolidColorBrush textBrush || cell.Background is not SolidColorBrush background ||
                               textBrush.Color!=ink.Color || background.Color!=paper.Color)
                                throw new InvalidDataException("عنوان الكتاب أو خلفيته لا يطابقان مظهر الصف.");
                        }
                        CaptureWindow((FrameworkElement)Content,"custom-books-"+mode);
                    }
                }finally{appearance.Apply();}
                books.ScrollIntoView(manual);UpdateLayout();
                var row=(DataGridRow)books.ItemContainerGenerator.ContainerFromItem(manual);
                async Task VerifyBook(){
                    var opened=OwnedWindows.OfType<Window>().Single();
                    try{
                        if(opened is not ReportWindow pdf || !await pdf.Ready.WaitAsync(TimeSpan.FromSeconds(25)))
                            throw new InvalidDataException("لم تفتح معاينة الكتاب اليدوي مباشرة من صفه.");
                        var root=(FrameworkElement)pdf.Content;
                        FindAction(root,"تعديل المسودة");
                        if(Controls<TextBox>(root).Any() || Controls<Button>(root).Any(c=>AutomationProperties.GetName(c)=="تحديث المعاينة"))
                            throw new InvalidDataException("ظهرت أدوات إدخال داخل معاينة الكتاب المحفوظ.");
                    }finally{opened.Close();}
                }
                var verifyBook=Dispatcher.InvokeAsync(VerifyBook,DispatcherPriority.ApplicationIdle);
                books.RaiseEvent(new MouseButtonEventArgs(Mouse.PrimaryDevice,Environment.TickCount,MouseButton.Left){
                    RoutedEvent=Control.MouseDoubleClickEvent,Source=row});
                await (await verifyBook);
                Click(TransferTabs,CurrentTransfers);await workPageLoad;
            }else if(name is CurrentTransfers or DeferredTransfers){
                ShowPage(TransfersName);Click(TransferTabs,name);await workPageLoad;
                if(name==CurrentTransfers){
                    await ChooseMonth(202610);
                    var group=Controls<ComboBox>(CanvasArea).Single(c=>AutomationProperties.GetName(c)=="المجموعة");
                    group.SelectedIndex=(int)SalaryDesktop.Core.TransferGroup.Rafidain;
                    UpdateLayout();
                    CheckBatchToolbar("CSV","معاينة كتاب المجموعة","تعديل الحساب وربط الجهة");
                    if(FindAction(TransferIcons,"معاينة كتاب المجموعة").Content is not CenteredIcon {Text:FluentIcons.Eye} ||
                        FindAction(TransferIcons,"تعديل الحساب وربط الجهة").Content is not CenteredIcon {Text:FluentIcons.Settings})
                        throw new InvalidDataException("لم تظهر العين والترس في شريط الدفعة.");
                    var tools=Controls<Button>(TransferIcons).ToList();
                    var csv=FindAction(TransferIcons,"CSV");
                    if(tools.Count!=3 || tools.Any(tool=>tool.Parent!=csv.Parent ||
                       Math.Abs(tool.ActualHeight-csv.ActualHeight)>1 ||
                       Math.Abs(ScreenBounds(tool).Top-ScreenBounds(csv).Top)>1))
                        throw new InvalidDataException("لم تصطف أدوات ملف المجموعة داخل إطار واحد.");
                    var transferTable=Controls<DataGrid>(CanvasArea).Single();
                    if(transferTable.Parent is not Grid tableArea || transferTable.ActualWidth<tableArea.ActualWidth-3)
                        throw new InvalidDataException("جدول التحويلات لا يشغل مساحة العرض المتاحة.");
                    await Dispatcher.InvokeAsync(()=>UpdateLayout(),DispatcherPriority.ApplicationIdle);
                    if(Controls<Label>(CanvasArea).Any(c=>AutomationProperties.GetName(c)=="تاريخ التحويل"))
                        throw new InvalidDataException("ظهر حقل التاريخ التلقائي داخل ملخص الدفعة.");
                    OpenKeyboardSearch();
                    CheckBackPosition(true);
                    if(!SearchIsOpen)throw new InvalidDataException("تعذّر فتح البحث من الدفعة.");
                    var searchInput=Controls<TextBox>(SearchLayer).Single();
                    PressKey(searchInput,Key.Back);
                    if(!SearchIsOpen)throw new InvalidDataException("أغلق مفتاح الحذف البحث أثناء تحرير النص.");
                    PressKey(searchInput,Key.Escape);
                    if(SearchIsOpen || !group.IsVisible || page!=CurrentTransfers)throw new InvalidDataException("تعذّر الرجوع إلى الدفعة من البحث.");
                    group.SelectedIndex=(int)SalaryDesktop.Core.TransferGroup.Anbar;
                    if(Controls<Button>(TransferRail).Any(b=>AutomationProperties.GetName(b)=="CSV"))throw new InvalidDataException("ظهر زر CSV لمجموعة الكتب المنفردة.");
                    if(!Equals(group.SelectedItem,"فرع الانبار") || Controls<Button>(TransferIcons).Any(b=>AutomationProperties.GetName(b)=="معاينة الكتاب المحدد"))
                        throw new InvalidDataException("تسمية فرع الانبار أو أوامر شريطه غير صحيحة.");
                    var books=Controls<DataGrid>(CanvasArea).Single(c=>AutomationProperties.GetName(c)=="كتب فردية");
                    var letters=books.Items.Cast<TransferRow>().ToArray();
                    if(!BookTitles.Keys.Where(id=>!id.EndsWith("_group") && !LinkableBooks.Contains(id)).All(id=>letters.Count(row=>row.Book?.Id==id)==1))
                        throw new InvalidDataException("جدول فرع الأنبار يفتقد كتاباً منفرداً أو يعرضه مرتين.");
                    if(letters.Any(row=>row.Entry!=null && (row.Value!=row.Entry.Amount || row.Title!=row.Entry.Title) || row.Book?.NeedsLink==true))
                        throw new InvalidDataException("مبلغ الجهة في جدول الكتب لا يطابق الربط.");
                    var selectedMonth=SelectedMonth!.Name;
                    var snapshot=store.Snapshot(selectedMonth);
                    var foodCompany=letters.Single(r=>r.Book?.Id=="food_company");
                    var foodTax=letters.Single(r=>r.Book?.Id=="food_tax");
                    if(snapshot.Employees.Any(e=>e.Month==selectedMonth)){
                        var bank=SalaryDesktop.Core.BankStatementCalculator.Calculate(snapshot,selectedMonth);
                        var food=new SalaryDesktop.Core.FoodContractReport.Split(bank.Breakdown["شركة عراق الجوال"]);
                        if(foodCompany.Value!=food.Company || foodTax.Value!=food.Tax)
                            throw new InvalidDataException("مبالغ كتب عقد الإطعام لا تطابق حصص الكشف.");
                    }else if(foodCompany.Value!=null || foodTax.Value!=null)
                        throw new InvalidDataException("ظهر مبلغ لكتاب رواتب في شهر بلا بيانات رواتب.");
                    if(Controls<Button>(CanvasArea).Any(btn=>AutomationProperties.GetName(btn) is "فتح الكتاب" or "خيارات"))
                        throw new InvalidDataException("ظهرت أوامر الكتاب خارج صفّه.");
                    async Task CheckActions(TransferRow item,bool linkable){
                        books.ScrollIntoView(item);books.UpdateLayout();
                        var row=(DataGridRow)books.ItemContainerGenerator.ContainerFromItem(item);
                        var cell=books.Columns[0].GetCellContent(row)??throw new InvalidDataException("تعذّر الوصول إلى خلية الكتاب.");
                        async Task ClickCell(MouseButton button){
                            MouseButtonEventArgs Input(RoutedEvent route)=>new(Mouse.PrimaryDevice,Environment.TickCount,button){RoutedEvent=route};
                            cell.RaiseEvent(Input(Mouse.PreviewMouseDownEvent));cell.RaiseEvent(Input(Mouse.MouseUpEvent));
                            await Dispatcher.InvokeAsync(()=>{},DispatcherPriority.ApplicationIdle);
                        }
                        await ClickCell(MouseButton.Left);
                        DependencyObject? ancestor=cell;
                        while(ancestor!=null && ancestor is not DataGridCell)ancestor=ElementTree.Parent(ancestor);
                        var gridCell=ancestor as DataGridCell ?? throw new InvalidDataException("تعذّر تحديد خلية الكتاب.");
                        if(gridCell.ContextMenu?.IsOpen==true || row.ContextMenu?.IsOpen==true)
                            throw new InvalidDataException("ظهرت قائمة عند تحديد خلية الكتاب بالنقرة اليسرى.");
                        await ClickCell(MouseButton.Right);
                        var menu=row.ContextMenu;
                        if(menu?.IsOpen!=true || menu.PlacementTarget!=row)
                            throw new InvalidDataException("تعذّر فتح أوامر كتاب "+item.Book!.Id+" من صفه بنقرة يمنى.");
                        try{
                            var commands=menu.Items.OfType<MenuItem>().ToDictionary(i=>i.Header.ToString()!);
                            if(!ReferenceEquals(books.SelectedItem,item) || !commands.ContainsKey("تعديل الكتاب") ||
                                !commands.ContainsKey("نسخ قيمة الحقل") || FieldCopy.CurrentCellValue(books)!=FieldCopy.ValueAt(cell) ||
                                commands["معاينة الكتاب"].IsEnabled==item.Book!.NeedsLink ||
                                commands["تصدير الكتاب"].IsEnabled==item.Book.NeedsLink ||
                                commands.ContainsKey("ربط جهة بالكتاب")!=linkable)
                                throw new InvalidDataException("قائمة الأوامر لا تطابق الكتاب المحدد.");
                        }finally{menu.IsOpen=false;}
                    }
                    if(letters.FirstOrDefault(row=>row.Book!=null && LinkableBooks.Contains(row.Book.Id)) is {} linkedBook)
                        await CheckActions(linkedBook,true);
                    await CheckActions(letters.Single(row=>row.Book?.Id=="cash_salary"),false);
                    books.SelectedIndex=-1;
                    var cashLetter=letters.Single(item=>item.Book?.Id=="cash_salary");
                    books.ScrollIntoView(cashLetter);books.UpdateLayout();
                    var cashRow=(DataGridRow)books.ItemContainerGenerator.ContainerFromItem(cashLetter);
                    MouseButtonEventArgs DoubleClick(object origin,MouseButton button)=>new(Mouse.PrimaryDevice,Environment.TickCount,button){
                        RoutedEvent=Control.MouseDoubleClickEvent,Source=origin};
                    var cashCell=books.Columns[0].GetCellContent(cashRow)!;
                    var optionsColumn=books.Columns.OfType<DataGridTemplateColumn>().Single();
                    books.ScrollIntoView(cashLetter,optionsColumn);books.UpdateLayout();
                    var optionsCell=(ContentPresenter)optionsColumn.GetCellContent(cashRow);
                    optionsCell.ApplyTemplate();
                    var optionsButton=(DeskOptionsButton)VisualTreeHelper.GetChild(optionsCell,0);
                    if(IndividualPreviewRow(books,DoubleClick(cashCell,MouseButton.Left))!=cashLetter ||
                        IndividualPreviewRow(books,DoubleClick(cashCell,MouseButton.Right))!=null ||
                        IndividualPreviewRow(books,DoubleClick(optionsButton,MouseButton.Left))!=null)
                        throw new InvalidDataException("تعذّر تمييز النقرتين على الكتاب عن أوامر الصف.");
                    var blankClick=DoubleClick(books,MouseButton.Left);
                    books.RaiseEvent(blankClick);
                    if(blankClick.Handled || books.SelectedIndex!=-1)throw new InvalidDataException("استجابت المعاينة لنقرة خارج صف الكتاب.");
                    books.SelectedIndex=0;
                    UpdateLayout();
                    await Dispatcher.InvokeAsync(()=>UpdateLayout(),DispatcherPriority.ApplicationIdle);
                    CaptureWindow((FrameworkElement)Content,"anbar-letters");
                    group.SelectedIndex=(int)SalaryDesktop.Core.TransferGroup.Rafidain;
                    await ChooseMonth(202611);
                }else{
                    CheckBatchToolbar("إلغاء التأجيل");
                    await ChooseMonth(202610);
                    CheckBatchToolbar("تأجيل استقطاعات العقود");
                    if(FindAction(TransferActions,"تأجيل استقطاعات العقود").IsEnabled && !Controls<DataGrid>(CanvasArea).Any(c=>AutomationProperties.GetName(c)=="الكتب المتأثرة بفصل العقود"))throw new InvalidDataException("تعذرت مراجعة الكتب قبل اعتماد الفصل.");
                    await ChooseMonth(202611);
                }
            }else if(name=="إعادة المبالغ"){
                ShowPage(TransfersName);Click(TransferTabs,RefundTransfers);await workPageLoad;
                var history=RefundEntries(store.Refunds());
                UpdateLayout();
                var register=Controls<ListBox>(CanvasArea).Single(b=>AutomationProperties.GetName(b)=="دفعات الإعادة");
                if(!register.Items.Cast<RefundEntry>().Select(r=>r.AutomationId).SequenceEqual(history.Select(r=>r.AutomationId)))
                    throw new InvalidDataException("سجل الإعادات لا يعرض كل الدفعات بترتيب التاريخ.");
                var entry=history.First(r=>!r.Draft);
                var saved=entry.Batch;
                register.ScrollIntoView(register.Items.Cast<RefundEntry>().First(r=>r.AutomationId==entry.AutomationId));
                UpdateLayout();
                var card=Controls<Button>(register).First(b=>AutomationProperties.GetAutomationId(b)==entry.AutomationId);
                card.RaiseEvent(new RoutedEventArgs(Button.ClickEvent,card));
                var detail=refundWindow??throw new InvalidDataException("لم تفتح تفاصيل الدفعة.");
                await Dispatcher.InvokeAsync(()=>detail.UpdateLayout(),DispatcherPriority.ApplicationIdle);
                var picker=Controls<ComboBox>(detail).Single(c=>AutomationProperties.GetName(c)=="الدفعات المحفوظة");
                if(picker.SelectedIndex!=0)throw new InvalidDataException("لم تفتح أحدث دفعة محفوظة.");
                FindAction(detail,"تعديل الدفعة");FindAction(detail,"حذف الدفعة");
                var expectedTotal=DisplayNumerals.Format(Arabic.Money(saved.People.Sum(p=>(decimal)p.Amount))+" د.ع");
                if(Controls<TextBlock>(detail).Single(t=>AutomationProperties.GetAutomationId(t)=="RefundTotal").Text!=expectedTotal)
                    throw new InvalidDataException("مبلغ الشريط لا يطابق الدفعة المختارة.");
                var banks=saved.Groups();
                var batchTabs=Controls<TabControl>(detail).Single();
                if(!batchTabs.Items.Cast<TabItem>().Select(t=>t.Header as string).SequenceEqual(new[]{"مصارف الدفعة","الكشف","الكتب وملفات CSV"}) ||
                    batchTabs.SelectedIndex!=0 || Controls<DataGrid>((TabItem)batchTabs.Items[0]).Single().Items.Count!=banks.Count)
                    throw new InvalidDataException("تبويبات الإعادة أو عدد المصارف غير مطابق.");
                batchTabs.SelectedIndex=1;
                await Dispatcher.InvokeAsync(()=>detail.UpdateLayout(),DispatcherPriority.ApplicationIdle);
                var roster=Controls<DataGrid>(detail).Single(t=>AutomationProperties.GetName(t)=="منتسبو الدفعة");
                var bankGrid=Controls<DataGrid>((TabItem)batchTabs.Items[1]).Single(t=>t!=roster);
                if(bankGrid.Items.Count!=banks.Count || ScreenBounds(bankGrid).Height<=0 ||
                    ScreenBounds(roster).Height<=0 || ScreenBounds(bankGrid).Bottom>=ScreenBounds(roster).Top)
                    throw new InvalidDataException("لم ينفصل ملخص المصارف عن أسماء المنتسبين.");
                FindAction(detail,"تصدير قائمة المنتسبين إلى Excel");
                await CheckPreview("معاينة الكشف وطباعته",expectExcel:true,open:()=>Click(detail,"معاينة الكشف وطباعته"));
                TracePreview("switching to refund documents");
                batchTabs.SelectedIndex=2;
                TracePreview("selected refund documents");
                await Dispatcher.InvokeAsync(()=>detail.UpdateLayout(),DispatcherPriority.ApplicationIdle);
                TracePreview("laid out refund documents");
                FindAction(detail,"تصدير جميع الملفات");
                var commands=Controls<Button>(detail).Select(AutomationProperties.GetName).ToArray();
                var letters=commands.Where(n=>n.StartsWith("معاينة كتاب إعادة مبالغ")).ToArray();
                var cards=Controls<Border>(detail);
                var letterBounds=ScreenBounds(cards.Single(c=>AutomationProperties.GetName(c)=="كتب الدفعة"));
                var csvBounds=ScreenBounds(cards.Single(c=>AutomationProperties.GetName(c)=="ملفات المصارف · CSV"));
                if(letterBounds.Height<=0 || csvBounds.Height<=0 || csvBounds.Top<letterBounds.Bottom)
                    throw new InvalidDataException("يجب أن تظهر الكتب فوق ملفات المصارف.");
                if(banks.Any(bank=>!commands.Contains("تصدير CSV · "+bank.Name+" ("+bank.Code+")")) ||
                    letters.Length!=banks.GroupBy(g=>g.Code=="RAFB").Count() || roster.Items.Count!=saved.People.Count ||
                    commands.Count(n=>n.StartsWith("تصدير CSV"))!=banks.Count)
                    throw new InvalidDataException("ملفات الدفعة أو جدول المنتسبين لا يطابقان الدفعة المحفوظة.");
                foreach(var letter in letters){
                    var button=FindAction(detail,letter);
                    if(!Controls<TextBlock>(button).Any(t=>t.Text.StartsWith("كتاب ")))
                        throw new InvalidDataException("يجب أن يظهر اسم الكتاب.");
                    await CheckPreview(letter,open:()=>Click(detail,letter),expectTemplate:true);
                }

                detail.Close();
            }else if(name==FundingName){
                await CheckPreview(expectExcel:true,open:()=>Activate(FundingName),capture:w=>CaptureWindow((FrameworkElement)w.Content,file));
                continue;
            }else{
                if(name is HealthName or FundName or FoodName){
                    initializing=true;Period.SelectedItem=months.Single(m=>m.Key==202610);initializing=false;
                }
                if(name=="الإعدادات"){
                    Click(SidePanel,name);
                    var menu=SettingsShortcut.ContextMenu;
                    if(SettingsShortcut is DeskOptionsButton || !menu.IsOpen || menu.Items.OfType<MenuItem>().Count()!=SettingsTitles.Length+1)
                        throw new InvalidDataException("تعذّر فتح قائمة الوصول السريع من ترس الإعدادات.");
                    var previousPage=page;
                    var previousContent=CanvasArea.Children[0];
                    foreach(var item in menu.Items.OfType<MenuItem>()){
                        if(!menu.IsOpen)Click(SidePanel,name);
                        var title=(string)item.Header;
                        Exception? dialogError=null;
                        var inspection=Dispatcher.BeginInvoke(DispatcherPriority.ApplicationIdle,new Action(()=>{
                            var popup=OwnedWindows.OfType<Window>().FirstOrDefault(w=>w.IsVisible);
                            try{
                                if(popup==null || popup.Title!=title)throw new InvalidDataException("لم تظهر نافذة "+title);
                                CheckFrame(popup);
                                var picker=Controls<ComboBox>((FrameworkElement)popup.Content)
                                    .FirstOrDefault(c=>AutomationProperties.GetName(c)=="قسم الإعدادات");
                                if((picker!=null)!=(title=="كل الإعدادات"))throw new InvalidDataException("اختلطت إعدادات الاختصار ببقية الأقسام.");
                                if(picker!=null){
                                    if(!Controls<Border>((FrameworkElement)popup.Content).Any(card=>AutomationProperties.GetName(card)==SettingsTitles[0]))
                                        throw new InvalidDataException("لم يظهر القسم الأول عند فتح كل الإعدادات.");
                                    picker.SelectedIndex=1;popup.UpdateLayout();
                                }
                                string expected=picker!=null?SettingsTitles[1]:title;
                                if(!Controls<Border>((FrameworkElement)popup.Content).Any(card=>AutomationProperties.GetName(card)==expected))
                                    throw new InvalidDataException("لم يظهر القسم المطلوب في نافذة الوصول السريع.");
                                if(expected==SettingsTitles[1])CaptureWindow(popup,"quick-settings-appearance");
                            }catch(Exception ex){dialogError=ex;}finally{popup?.Close();}
                        }));
                        item.RaiseEvent(new RoutedEventArgs(MenuItem.ClickEvent));
                        if(inspection.Abort())throw new InvalidDataException("لم يُفتح اختصار "+title);
                        if(dialogError!=null)throw dialogError;
                        if(page!=previousPage || CanvasArea.Children[0]!=previousContent)
                            throw new InvalidDataException("غيّر الوصول السريع الصفحة الحالية.");
                    }
                    ShowPage(name);
                }else ShowPage(name);
                if(WorkPages.Contains(name))await workPageLoad;
            }
            if(name==FoodName){
                var reportGrid=Controls<DataGrid>(CanvasArea).Single();
                if(reportGrid.Items.Count!=1 || !Names("food").SequenceEqual(new[]{FoodName}))
                    throw new InvalidDataException("لم يظهر كشف عراق الجوال المثبت للشهر المختار.");
                FindAction(CanvasArea,"تصدير Excel");
                await CheckPreview(expectExcel:true,expectNoteEditor:true);
                Click(CanvasArea,"المنتسبون حسب مبلغ الاستقطاع");
                UpdateLayout();
                var amount=Controls<ComboBox>(CanvasArea).Single();
                var preview=FindAction(CanvasArea,"معاينة الكشف");
                if(PageTitle.Text!="منتسبو عقد الإطعام" || !BackButton.IsEnabled ||
                    Controls<Button>(CanvasArea).Any(b=>AutomationProperties.GetName(b)=="رجوع") ||
                    Math.Abs(amount.ActualHeight-preview.ActualHeight)>1 ||
                    Math.Abs(ScreenBounds(amount).Bottom-ScreenBounds(preview).Bottom)>1)
                    throw new InvalidDataException("اختل شريط قائمة منتسبي عقد الإطعام.");
                await CheckPreview(expectExcel:true);
                BackButton.RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
                UpdateLayout();
                await Dispatcher.InvokeAsync(()=>{},DispatcherPriority.ApplicationIdle);
                var visibleReport=Controls<DataGrid>(CanvasArea).SingleOrDefault();
                if(PageTitle.Text!=FoodName || subpageBack!=null || visibleReport!=reportGrid || !reportGrid.IsVisible)
                    throw new InvalidDataException($"لم يُعد سهم العنوان ملخص عقد الإطعام. العنوان {PageTitle.Text}، القائمة الأصلية {visibleReport==reportGrid}، ظاهرة {reportGrid.IsVisible}، يوجد رجوع فرعي {subpageBack!=null}");
            }
            if(name=="الإعدادات"){
                UpdateLayout();
                CheckNavigationRows(SidebarCollapsed);
                var cards=CanvasArea.Children.OfType<Grid>().Single();
                var sections=cards.Children.OfType<Border>().ToArray();
                var section=Controls<ComboBox>(cards).Single(c=>AutomationProperties.GetName(c)=="قسم الإعدادات");
                void CheckSettingsFit(){
                    UpdateLayout();
                    if(BodyViewport.ScrollableHeight>1 || BodyViewport.ScrollableWidth>1)
                        throw new InvalidDataException("تجاوزت لوحة الإعدادات حدود النافذة.");
                    foreach(var control in Controls<Control>(cards).Where(c=>c.IsVisible && c is Button or ComboBox)){
                        var bounds=control.TransformToAncestor(CanvasArea).TransformBounds(new Rect(control.RenderSize));
                        if(bounds.Width<22 || bounds.Height<20 || bounds.X< -1 || bounds.Right>CanvasArea.ActualWidth+1 ||
                            bounds.Y< -1 || bounds.Bottom>CanvasArea.ActualHeight+1)
                            throw new InvalidDataException($"تعذر الوصول إلى إعداد ظاهر على الشاشة: {AutomationProperties.GetName(control)} {bounds} / {CanvasArea.RenderSize}");
                    }
                }
                if(sections.Length!=5 || section.Items.Count!=5 || (CanvasArea.ActualWidth>=820 && CanvasArea.ActualHeight>=500 &&
                    (section.IsVisible || sections.Any(c=>!c.IsVisible))))
                    throw new InvalidDataException("لم تظهر أقسام الإعدادات معاً ضمن مساحة الشاشة الكبيرة.");
                CheckSettingsFit();
                var initialWidth=Width;var initialHeight=Height;var initialSection=section.SelectedIndex;
                try{
                    Width=560;Height=390;UpdateLayout();
                    if(!section.IsVisible)throw new InvalidDataException("لم يظهر محدد أقسام الإعدادات في النافذة الصغيرة.");
                    for(int i=0;i<section.Items.Count;i++){
                        section.SelectedIndex=i;CheckSettingsFit();
                        if(sections.Count(c=>c.IsVisible)!=1 || !sections[i].IsVisible)
                            throw new InvalidDataException("لم يظهر قسم الإعدادات المختار.");
                    }
                }finally{section.SelectedIndex=initialSection;Width=initialWidth;Height=initialHeight;UpdateLayout();}
                foreach(var action in new[]{"رفع نسخة","استيراد نسخة"}){
                    var choices=FindAction(cards,action).ContextMenu!.Items.OfType<MenuItem>().Select(i=>i.Header as string);
                    if(!choices.SequenceEqual(new[]{"OneDrive","محلي","عبر الواي فاي"}))throw new InvalidDataException("خيارات مكان النسخة غير مطابقة.");
                }
                foreach(var action in new[]{"استيراد ملف بيانات","التحقق من تحديث"})
                    FindAction(cards,action);
            }
            if(name=="الرئيسية"){
                await homeLoad;
                await Dispatcher.InvokeAsync(()=>UpdateLayout(),DispatcherPriority.ApplicationIdle);
                List<Button> HomeButtons(string prefix)=>Controls<Button>(CanvasArea)
                    .Where(button=>AutomationProperties.GetAutomationId(button).StartsWith(prefix,StringComparison.Ordinal)).ToList();
                var selected=SelectedMonth!;
                var people=store.Snapshot(selected.Name).Employees.Where(e=>e.Month==selected.Name).ToArray();
                if(people.Length>0){
                    var groups=people.GroupBy(e=>HomeRankGroup(e.Rank)).ToDictionary(g=>g.Key,g=>g.Count());
                    string CountText(int value)=>DisplayNumerals.Format(Arabic.Money(value));
                    var total=Controls<TextBlock>(CanvasArea).Single(t=>AutomationProperties.GetAutomationId(t)=="HomeEmployeeCount");
                    if(total.Text!=CountText(people.Length))throw new InvalidDataException("عدد المنتسبين لا يطابق رواتب الشهر.");
                    foreach(string rankGroup in new[]{"ضباط","مفوضون","مراتب","موظفون","عقود"}){
                        var chip=FindAction(CanvasArea,"الرتب · "+rankGroup);
                        if(!Controls<TextBlock>(chip).Any(t=>t.Text==CountText(groups.GetValueOrDefault(rankGroup))))
                            throw new InvalidDataException("عدد الفئة لا يطابق رواتب الشهر: "+rankGroup);
                    }
                }
                void CheckHomeFit(){
                    CheckBackPosition(false);
                    var visiblePins=HomeButtons("HomePin-");
                    foreach(var button in Controls<Button>(CanvasArea))
                        if(button.IsVisible && button.Content is CenteredIcon glyph)CheckIconCenter(button,glyph);
                    if(BodyViewport.ScrollableHeight>1 || BodyViewport.ScrollableWidth>1 ||
                        visiblePins.Count>pins.Count || (pins.Count>0 && visiblePins.Count==0))
                        throw new InvalidDataException("لم تتكيف الرئيسية مع مساحة النافذة.");
                    foreach(string caption in new[]{"كشوفي المثبتة","حالات المراجعة"}){
                        var title=Controls<TextBlock>(CanvasArea).Single(t=>t.Text==caption);
                        var pane=(DockPanel)((Grid)title.Parent).Parent;
                        double center=title.TranslatePoint(new Point(title.ActualWidth/2,0),pane).X;
                        if(Math.Abs(center-pane.ActualWidth/2)>1 || title.TextAlignment!=TextAlignment.Center)
                            throw new InvalidDataException("اختل توسيط عنوان القسم فوق بطاقاته: "+caption);
                    }
                    foreach(var pin in visiblePins){
                        var title=Controls<TextBlock>(pin).Single(t=>t.Text==AutomationProperties.GetName(pin));
                        var center=title.TranslatePoint(new Point(title.ActualWidth/2,0),pin).X;
                        if(Math.Abs(center-pin.ActualWidth/2)>1 || title.TextAlignment!=TextAlignment.Center)
                            throw new InvalidDataException("اختل توسيط اسم الكشف داخل البطاقة.");
                    }
                    foreach(var control in visiblePins.Concat(HomeButtons("HomeReview-"))){
                        var bounds=control.TransformToAncestor(CanvasArea).TransformBounds(new Rect(control.RenderSize));
                        if(bounds.Top< -1 || bounds.Bottom>CanvasArea.ActualHeight+1 || bounds.Height<16 ||
                           bounds.Left< -1 || bounds.Right>CanvasArea.ActualWidth+1)
                            throw new InvalidDataException("خرجت إحدى بطاقات الرئيسية عن المساحة المتاحة.");
                    }
                }
                foreach(var label in new[]{"إجمالي الاستقطاعات","مجموع كشف البنك","عدد المنتسبين","ضباط","مفوضون","مراتب","موظفون","عقود","الرواتب","الاستقطاعات","جهات التنفيذ"}){
                    var pair=Controls<Panel>(CanvasArea).Single(p=>p is StackPanel or WrapPanel && p.Children.Count>=2 &&
                        p.Children[0] is CenteredIcon glyph && glyph.FontFamily.Equals(FindResource("FluentRegular")) &&
                        p.Children[1] is TextBlock caption && caption.Text==label);
                    Rect InPair(UIElement element)=>element.TransformToAncestor(pair).TransformBounds(new Rect(element.RenderSize));
                    var a=InPair(pair.Children[0]);var b=InPair(pair.Children[1]);
                    if(Math.Max(a.Left-b.Right,b.Left-a.Right)<IconLabelGap-1)
                        throw new InvalidDataException("تلاصق رمز الرئيسية وعنوانه: "+label);
                }
                CheckHomeFit();
                void CheckReviewCards(){
                    var reviewGrid=Controls<System.Windows.Controls.Primitives.UniformGrid>(CanvasArea)
                        .Single(g=>AutomationProperties.GetAutomationId(g)=="HomeReviewCards");
                    var cards=reviewGrid.Children.OfType<Border>().ToArray();
                    if(cards.Length!=3 || cards.Any(c=>c.ActualHeight<=0 || Math.Abs(c.ActualHeight-cards[0].ActualHeight)>1))
                        throw new InvalidDataException("يجب أن تظهر ثلاث بطاقات مراجعة متساوية الارتفاع.");
                    foreach(var section in new[]{"الرواتب","الاستقطاعات","جهات التنفيذ"}){
                        var next=FindAction(CanvasArea,"التالي · "+section);
                        var previous=FindAction(CanvasArea,"السابق · "+section);
                        if(next.Visibility!=previous.Visibility)throw new InvalidDataException("سهم مفقود في بطاقة "+section);
                        if(next.Visibility!=Visibility.Visible)continue;
                        var card=(Grid)next.Parent;
                        var subject=Controls<Button>(card).Single(b=>AutomationProperties.GetAutomationId(b).StartsWith("HomeReview-"));
                        string Current(){
                            if(!new[]{"أولوية عالية","تحتاج مراجعة","للاطلاع"}.Any(level=>
                                AutomationProperties.GetHelpText(subject).StartsWith(level+" · ",StringComparison.Ordinal)))
                                throw new InvalidDataException("مستوى أهمية الحالة غير متاح عند تبديل بطاقة المراجعة.");
                            return AutomationProperties.GetAutomationId(subject);
                        }
                        string first=Current();
                        var seen=new HashSet<string>{first};
                        do{
                            next.RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
                            if(Current()==first)break;
                            if(!seen.Add(Current()))throw new InvalidDataException("تكررت حالة قبل إكمال دورة المراجعة.");
                        }while(true);
                        if(seen.Count<2)throw new InvalidDataException("لم يبدّل سهم المراجعة الحالة.");
                        previous.RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
                        if(Current()==first)throw new InvalidDataException("تعذر الرجوع إلى الحالة السابقة.");
                        next.RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
                        if(Current()!=first)throw new InvalidDataException("تعذر الرجوع إلى بداية الدورة.");
                    }
                }
                CheckReviewCards();
                var originalWidth=Width;var originalHeight=Height;
                var originalAppearance=appearance;
                var originalPins=pins;
                try{
                    pins=Cards.Select(card=>card.Name).ToList();
                    Width=1280;Height=900;ShowPage("الرئيسية");await homeLoad;
                    await Dispatcher.InvokeAsync(()=>UpdateLayout(),DispatcherPriority.ApplicationIdle);
                    CheckHomeFit();
                    if(!HomeButtons("HomePin-").Select(b=>AutomationProperties.GetName(b)).SequenceEqual(pins))
                        throw new InvalidDataException("لم تظهر جميع الكشوف المثبتة بترتيبها رغم اتساع النافذة.");
                    var homeContent=CanvasArea.Children[0];
                    Exception? cardError=null;
                    var inspectReport=Dispatcher.BeginInvoke(DispatcherPriority.ApplicationIdle,new Action(()=>{
                        var popup=OwnedWindows.OfType<MainWindow>().SingleOrDefault();
                        try{
                            if(popup==null || popup.Owner!=this || popup.Title!=AgencyPage || popup.page!=AgencyPage ||
                               popup.SidePanel.IsVisible || popup.SidebarToggle.IsVisible || popup.BackButton.IsEnabled ||
                               popup.SelectedMonth?.Key!=SelectedMonth?.Key || !ReferenceEquals(homeContent,CanvasArea.Children[0]))
                                throw new InvalidDataException("لم تفتح بطاقة الكشف بنافذة مستقلة على شهر العمل.");
                            CheckFrame(popup);
                            popup.UpdateLayout();
                            if(popup.CanvasArea.Children.Count==0)throw new InvalidDataException("نافذة الكشف فارغة.");
                            CaptureWindow((FrameworkElement)popup.Content,"report-card-window");
                        }catch(Exception ex){cardError=ex;}finally{popup?.Close();}
                    }));
                    HomeButtons("HomePin-").Single(b=>AutomationProperties.GetName(b)==AgencyPage)
                        .RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
                    if(inspectReport.Abort() || page!="الرئيسية" || !ReferenceEquals(homeContent,CanvasArea.Children[0]))
                        throw new InvalidDataException("غيّر فتح بطاقة الكشف موضع الرئيسية.");
                    if(cardError!=null)throw cardError;
                    FindAction(CanvasArea,"دليل الكشوف وتخصيصها");
                    appearance=appearance with {Level=4};appearance.Apply();
                    Width=560;Height=390;ShowPage("الرئيسية");await homeLoad;
                    await Dispatcher.InvokeAsync(()=>UpdateLayout(),DispatcherPriority.ApplicationIdle);
                    CheckHomeFit();
                    CheckReviewCards();
                }finally{
                    pins=originalPins;appearance=originalAppearance;appearance.Apply();
                    Width=originalWidth;Height=originalHeight;ShowPage("الرئيسية");await homeLoad;
                    await Dispatcher.InvokeAsync(()=>UpdateLayout(),DispatcherPriority.ApplicationIdle);
                    CheckReviewCards();
                }
            }
            if(name=="الإعدادات"){
                FindAction(CanvasArea,"استيراد ملف بيانات");
                ComboBox Setting(string name)=>Controls<ComboBox>(CanvasArea).Single(c=>AutomationProperties.GetName(c)==name);
                string statementMonth=months.Single(m=>m.Key==202610).Name;
                var statement=WorkReports.Command(store.Snapshot(statementMonth),statementMonth);
                var originalPreview=statement.Html();
                var fontPicker=Setting("خط الواجهة");
                if(!fontPicker.Items.Cast<ComboBoxItem>().Select(item=>(string)item.Tag).SequenceEqual(Appearance.FontChoices) ||
                    ((ComboBoxItem)fontPicker.Items[^1]).IsEnabled!=(Appearance.InstalledSfArabic!=null))
                    throw new InvalidDataException("خيار خط الواجهة لا يطابق الخطوط المثبتة على الجهاز.");
                try{
                    (appearance with {InterfaceFont=Appearance.Sf}).Apply();
                    var expectedFont=Appearance.InstalledSfArabic??InterfaceTypography.Current.Plex;
                    if(!Equals(fontPicker.FontFamily,expectedFont) || !Equals(PageTitle.FontFamily,expectedFont))
                        throw new InvalidDataException("تعذّر تطبيق الخط المحلي أو البديل.");
                }finally{appearance.Apply();}
                int initialFont=fontPicker.SelectedIndex;
                foreach(string nameOfFont in new[]{Appearance.Noto,Appearance.Segoe,Appearance.Tahoma,Appearance.Arial,Appearance.Plex}){
                    var currentPicker=Setting("خط الواجهة");
                    currentPicker.SelectedIndex=Array.IndexOf(Appearance.FontChoices,nameOfFont);
                    await Dispatcher.InvokeAsync(UpdateLayout,DispatcherPriority.ApplicationIdle);
                    var livePicker=Setting("خط الواجهة");
                    if(Appearance.Read(store.Root).InterfaceFont!=nameOfFont ||
                       !Equals(livePicker.FontFamily,PageTitle.FontFamily))
                        throw new InvalidDataException("تعذّر تبديل خط الواجهة وحفظ الاختيار.");
                    var face=new Typeface(livePicker.FontFamily,FontStyles.Normal,FontWeights.Normal,FontStretches.Normal);
                    if(!face.TryGetGlyphTypeface(out var glyphs))
                        throw new InvalidDataException($"تعذر تحميل ملف خط {nameOfFont} من {livePicker.FontFamily.Source}.");
                    bool matches=nameOfFont switch{
                        Appearance.Noto=>glyphs.FontUri.ToString().Contains("/notosansarabic/notosansarabic-regular.ttf",StringComparison.OrdinalIgnoreCase),
                        Appearance.Plex=>glyphs.FontUri.ToString().Contains("/ibmplexsansarabic/ibmplexsansarabic-regular.ttf",StringComparison.OrdinalIgnoreCase),
                        _=>glyphs.FamilyNames.Values.Contains(nameOfFont,StringComparer.OrdinalIgnoreCase)
                    };
                    if(!matches)throw new InvalidDataException($"اختير {nameOfFont} وحُدد {InterfaceTypography.Current.Family.Source} وعرضت الواجهة {livePicker.FontFamily.Source} من {glyphs.FontUri}.");
                }
                Setting("خط الواجهة").SelectedIndex=initialFont;
                var themeAtStart=Setting("ثيم الواجهة").SelectedIndex;
                Setting("ثيم الواجهة").SelectedIndex=2;
                if(store.ReadWorkPreferences().GetValueOrDefault("appAppearance")!="dark")
                    throw new InvalidDataException("تعذّر حفظ مظهر الجهاز.");
                async Task CheckFieldTheme(){
                    var picker=Setting("ثيم الواجهة");
                    picker.ApplyTemplate();Period.ApplyTemplate();
                    if(!ReferenceEquals(picker.Template,Period.Template))
                        throw new InvalidDataException("قائمة الإعدادات لا تستخدم قالب حقل الشهر.");
                    static double Light(Color c){
                        static double Linear(byte b){double s=b/255d;return s<=.04045?s/12.92:Math.Pow((s+.055)/1.055,2.4);}
                        return .2126*Linear(c.R)+.7152*Linear(c.G)+.0722*Linear(c.B);
                    }
                    static void Readable(Brush text,Brush surface){
                        double foreground=Light(((SolidColorBrush)text).Color);
                        double[] levels=surface switch{
                            SolidColorBrush fill=>[Light(fill.Color)],
                            LinearGradientBrush gradient=>gradient.GradientStops.Select(stop=>Light(stop.Color)).ToArray(),
                            _=>throw new InvalidDataException("تعذّر قياس تباين خلفية حقل الاختيار.")
                        };
                        double dimmest=levels.Min(),brightest=levels.Max();
                        double contrast=foreground<dimmest?(dimmest+.05)/(foreground+.05):(foreground+.05)/(brightest+.05);
                        if(contrast<4.5)
                            throw new InvalidDataException("تباين النص والخلفية في حقل الاختيار ضعيف.");
                    }
                    var field=(Border)picker.Template.FindName("Surface",picker);
                    Readable(picker.Foreground,field.Background);
                    picker.IsDropDownOpen=true;
                    try{
                        await Dispatcher.InvokeAsync(()=>UpdateLayout(),DispatcherPriority.ApplicationIdle);
                        var selected=(ComboBoxItem)picker.ItemContainerGenerator.ContainerFromIndex(picker.SelectedIndex);
                        selected.ApplyTemplate();
                        var surface=(Border)selected.Template.FindName("ItemSurface",selected);
                        Readable(selected.Foreground,surface.Background);
                    }finally{picker.IsDropDownOpen=false;}
                }
                await CheckFieldTheme();
                Setting("حجم خط المحتوى").SelectedIndex=Appearance.MaxLevel-Appearance.MinLevel;Setting("شكل أرقام الواجهة").SelectedIndex=1;
                var sampleText=Controls<TextBlock>(CanvasArea).FirstOrDefault(t=>t.Text.Contains("١٢,٥٠٠"));
                if(sampleText==null||Math.Abs(sampleText.FontSize-19.2)>.1||store.ReadWorkPreferences().GetValueOrDefault("windowsContentTextLevel")!="4" || store.ReadWorkPreferences().GetValueOrDefault("appNumerals")!="arabicIndic")
                    throw new InvalidDataException("تعذّر تطبيق وحفظ حجم الخط والأرقام.");
                var options=Setting("شكل أرقام الواجهة");
                if(!options.Items.Cast<string>().SequenceEqual(new[]{"إنجليزية (123)","هندية (١٢٣)"}))
                    throw new InvalidDataException("تطابق مثالا الأرقام في القائمة.");
                if(statement.Html()!=originalPreview)throw new InvalidDataException("تغيّرت أرقام كشف القيادة عند تبديل أرقام الواجهة.");
                Setting("ثيم الواجهة").SelectedIndex=1;
                await CheckFieldTheme();
                Setting("ثيم الواجهة").SelectedIndex=themeAtStart;Setting("حجم خط المحتوى").SelectedIndex=-Appearance.MinLevel;Setting("شكل أرقام الواجهة").SelectedIndex=0;
                if(!Controls<TextBlock>(CanvasArea).Any(t=>t.Text.Contains("12,500")))throw new InvalidDataException("تعذر استرجاع الأرقام العربية.");
            }
            if(name=="كشف البنك"){
                await bankLoad;
                if(bankLedgerSelected)throw new InvalidDataException("لم يفتح كشف الشهر أولاً.");
                System.Windows.Controls.Primitives.UniformGrid CheckBankRail(params string[] names){
                    UpdateLayout();
                    var actions=Controls<System.Windows.Controls.Primitives.UniformGrid>(CanvasArea)
                        .Single(g=>AutomationProperties.GetAutomationId(g)=="BankSectionActions");
                    foreach(string label in names)FindAction(actions,label);
                    var tab=FindAction(CanvasArea,BankLedger);
                    var tabBounds=ScreenBounds(tab);
                    Point? first=null;
                    foreach(Button button in actions.Children){
                        var bounds=ScreenBounds(button);
                        var icon=(CenteredIcon)((Grid)button.Content).Children[0];
                        var offset=icon.TranslatePoint(new Point(),button);first??=offset;
                        if((Math.Abs(bounds.Top-tabBounds.Top)>1?bounds.Top<tabBounds.Bottom:bounds.Right>tabBounds.Left+1) || Math.Abs(bounds.Height-tabBounds.Height)>1 ||
                            Math.Abs(offset.X-first.Value.X)>1 || Math.Abs(offset.Y-first.Value.Y)>1 || Math.Abs(icon.ActualWidth-22)>1 || Math.Abs(icon.ActualHeight-22)>1)
                            throw new InvalidDataException("اختلت محاذاة أوامر كشف البنك وتبويباته.");
                    }
                    return actions;
                }
                CheckBankRail("معاينة الكشف","إعدادات الكشف");
                if(Controls<ComboBox>(CanvasArea).Any(box=>AutomationProperties.GetName(box)=="شهر الكشف"))
                    throw new InvalidDataException("تكرر اختيار شهر الكشف داخل الصفحة.");
                CaptureWindow((FrameworkElement)Content,"bank-month");
                await CheckPreview(expectExcel:true,printFile:"bank-month.pdf");
                Click(CanvasArea,BankLedger);
                await bankLoad;
                UpdateLayout();
                var savedCards=Controls<ListBox>(CanvasArea).Single(c=>c.SelectedItem is PeriodCard);
                var selectedCard=(PeriodCard)savedCards.SelectedItem;
                savedCards.ScrollIntoView(selectedCard);UpdateLayout();
                var container=(ListBoxItem)savedCards.ItemContainerGenerator.ContainerFromItem(selectedCard);
                var openPeriod=VisualTreeHelper.GetChildrenCount(container)>0?FindVisualButton(container,"فتح الفترة"):null;
                if(openPeriod==null)throw new InvalidDataException("تعذّر عرض بطاقة الفترة المحفوظة.");
                openPeriod.RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
                UpdateLayout();
                static Button? FindVisualButton(DependencyObject node,string name){
                    if(node is Button button && AutomationProperties.GetName(button)==name)return button;
                    for(int i=0;i<VisualTreeHelper.GetChildrenCount(node);i++)
                        if(FindVisualButton(VisualTreeHelper.GetChild(node,i),name) is {} match)return match;
                    return null;
                }
                var movements=Controls<DataGrid>(CanvasArea).Single();
                if(movements.CanUserSortColumns || !movements.Items.Cast<MovementView>().SequenceEqual(movements.ItemsSource.Cast<MovementView>()))
                    throw new InvalidDataException("يجب أن تبقى حركات المطابقة بترتيب احتساب الرصيد.");
                var toolbar=CheckBankRail("خيارات","معاينة الكشف");
                var savedPeriod=Controls<ComboBox>(CanvasArea).Single();
                if(savedPeriod.SelectedItem is SavedBankPeriodItem shown){
                    static IEnumerable<TextBlock> VisualLabels(DependencyObject node){
                        if(node is TextBlock label)yield return label;
                        for(int i=0;i<VisualTreeHelper.GetChildrenCount(node);i++)
                            foreach(var child in VisualLabels(VisualTreeHelper.GetChild(node,i)))yield return child;
                    }
                    var originalMax=CanvasArea.MaxWidth;
                    try{
                        foreach(var width in new[]{628d,840d,originalMax}){
                            CanvasArea.MaxWidth=width;UpdateLayout();
                            CheckBankRail("خيارات");
                            var label=VisualLabels(savedPeriod).Single(t=>t.Text==DisplayNumerals.Format(shown.Range));
                            var bounds=label.TransformToAncestor(savedPeriod).TransformBounds(new Rect(label.RenderSize));
                            if(savedPeriod.Template.FindName("DropDownChevron",savedPeriod) is not CenteredIcon {Text:FluentIcons.ChevronDown} arrow)
                                throw new InvalidDataException("لم يظهر سهم اختيار الفترة المحفوظة.");
                            var arrowBounds=arrow.TransformToAncestor(savedPeriod).TransformBounds(new Rect(arrow.RenderSize));
                            if(bounds.Left<0 || bounds.Right>savedPeriod.ActualWidth+1 || bounds.IntersectsWith(arrowBounds) || label.ActualWidth+1<label.DesiredSize.Width)
                                throw new InvalidDataException("مدى الفترة المحفوظة لا يظهر كاملاً في حقل الاختيار.");
                            var state=VisualLabels(savedPeriod).Single(t=>t.Text==shown.Status);
                            if(shown.Confirmed && !Equals(state.Foreground,savedPeriod.FindResource("DeskCurrentInk")))
                                throw new InvalidDataException("حالة الفترة المعتمدة لا تستخدم لون الاعتماد.");
                        }
                    }finally{CanvasArea.MaxWidth=originalMax;UpdateLayout();}
                }
                var options=FindAction(toolbar,"خيارات");
                options.RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
                var menu=options.ContextMenu!;
                var items=menu.Items.OfType<MenuItem>().ToDictionary(item=>(string)item.Header);
                bool editable=items.ContainsKey("اعتماد الفترة");
                if(editable!=Controls<Button>(toolbar).Any(btn=>AutomationProperties.GetName(btn)=="إضافة حركة") ||
                    editable!=items.ContainsKey("تعديل الفترة") || editable==items.ContainsKey("إلغاء الاعتماد") ||
                    items.Values.Any(item=>item.Icon is not CenteredIcon { Width:22,Height:22,FontSize:20 }))
                    throw new InvalidDataException("أوامر المطابقة أو أيقوناتها لا تطابق حالة الفترة.");
                menu.IsOpen=false;
                await CheckPreview(editEnabled:editable);
            }
            if(grid!=null&&name!=EmployeePage)await LoadGrid();
            await Task.Delay(280);await Dispatcher.InvokeAsync(()=>UpdateLayout(),DispatcherPriority.ApplicationIdle);
            if(name is DeductionsName or EmployeePage or CurrentTransfers or DeferredTransfers or "كشف البنك" or AuditName or SearchName or TrustName or ArchiveName or HealthName or FundName){
                static IEnumerable<Panel> FilterRows(DependencyObject root){
                    if(root is Panel row && (row is BatchToolbarGrid || AutomationProperties.GetAutomationId(row)=="ReportFilterRow")){yield return row;yield break;}
                    foreach(var child in LogicalTreeHelper.GetChildren(root).OfType<DependencyObject>())
                        foreach(var result in FilterRows(child))yield return result;
                }
                var rows=FilterRows(CanvasArea).ToArray();
                if(rows.Length!=1)throw new InvalidDataException("شريط التصفية غير موجود في "+name);
                var original=CanvasArea.MaxWidth;
                try{
                    foreach(double available in new[]{628d,original}){
                        CanvasArea.MaxWidth=available;UpdateLayout();
                        var dividers=Controls<SectionDivider>(CanvasArea).Where(d=>d.IsVisible).ToArray();
                        if(dividers.Length!=1 || dividers[0].Height!=1 || dividers[0].ActualHeight<=0 ||
                           ScreenBounds(dividers[0]).Top+1<ScreenBounds(rows[0]).Bottom)
                            throw new InvalidDataException("موضع الفاصل أسفل خيارات القسم غير صحيح في "+name);
                        foreach(var row in rows){
                            var inputs=row is BatchToolbarGrid ? Controls<Control>(row.Children[0]).Where(c=>c is ComboBox or DatePicker) : row.Children.OfType<StackPanel>().SelectMany(field=>field.Children.OfType<Control>());
                            if(name==SearchName)inputs=[row.Children.OfType<TextBox>().Single()];
                            if(name==ArchiveName){
                                var actions=row.Children.OfType<Button>().ToArray();
                                var actionNames=actions.Select(AutomationProperties.GetName).ToHashSet();
                                if(!actionNames.IsSupersetOf(new[]{"إضافة كتاب","مسح كتاب بالسكنر"}))
                                    throw new InvalidDataException("يجب عرض أوامر الأرشيف مع البحث والشهر في الشريط نفسه.");
                                var search=inputs.OfType<TextBox>().Single();
                                var month=inputs.OfType<ComboBox>().Single();
                                var fields=new FrameworkElement[]{search,month}.Concat(actions);
                                var layout=fields.Select(c=>c.TransformToAncestor(row).TransformBounds(new Rect(c.RenderSize))).OrderBy(r=>r.Left).ToArray();
                                if(Math.Abs(search.ActualWidth-180)>1 || layout[0].Left<0 || layout[^1].Right>row.ActualWidth+1 ||
                                    layout.Zip(layout.Skip(1),(a,b)=>a.Right>b.Left+1 || Math.Min(a.Bottom,b.Bottom)<=Math.Max(a.Top,b.Top)).Any(invalid=>invalid))
                                    throw new InvalidDataException($"تزاحمت حقول شريط الأرشيف أو أوامره. width={row.ActualWidth}, search={search.ActualWidth}, bounds={string.Join(" | ",layout.Select(r=>r.ToString(System.Globalization.CultureInfo.InvariantCulture)))}");
                            }
                            if(grid!=null && page==AgencyPage){
                                var ledgerFields=inputs.ToArray();
                                if(ledgerFields.Length!=4 || ledgerFields.Any(c=>Math.Abs(c.ActualHeight-38)>1))
                                    throw new InvalidDataException("اختل ارتفاع أحد عناصر شريط سجل القيود.");
                                foreach(var choice in ledgerFields.OfType<ComboBox>()){
                                    var content=(ContentPresenter)choice.Template.FindName("SelectedContent",choice);
                                    var center=content.TranslatePoint(new Point(content.ActualWidth/2,0),choice).X;
                                    if(Math.Abs(center-choice.ActualWidth/2)>1)
                                        throw new InvalidDataException("قيمة مرشّح السجل خارج وسط الحقل.");
                                }
                                inputs=ledgerFields;
                            }
                            var bounds=inputs.Select(c=>c.TransformToAncestor(CanvasArea).TransformBounds(new Rect(c.RenderSize))).OrderBy(r=>r.Left).ToArray();
                            if(bounds.Any(r=>Math.Abs(r.Top-bounds[0].Top)>1||r.Left<0||r.Right>CanvasArea.ActualWidth+1||r.Width<42)||
                                bounds.Zip(bounds.Skip(1),(a,b)=>a.Right>b.Left+1).Any(overlap=>overlap))
                                throw new InvalidDataException("عرض حقول التصفية غير مناسب في "+name);
                        }
                        if(grid!=null && grid.TranslatePoint(new Point(),CanvasArea).Y is >120 and var top)
                            throw new InvalidDataException($"شريط الاستقطاعات مرتفع ({top:0.#} عند عرض {CanvasArea.ActualWidth:0.#}).");
                    }
                }finally{CanvasArea.MaxWidth=original;UpdateLayout();}
            }
            UpdateLayout();
            var monthHeader=LedgerPeriodHeader.IsVisible?(FrameworkElement)LedgerPeriodHeader:Period;
            if(Math.Abs(SectionHeaderRow.ActualHeight-65)>1 || Math.Abs(monthHeader.ActualWidth-188)>1 ||
                Math.Abs(ScreenBounds(BackButton).Top-ScreenBounds(monthHeader).Top)>1)
                throw new InvalidDataException("تغيّرت أبعاد شريط العنوان عند فتح "+name);
            CaptureWindow((FrameworkElement)Content,file);
        }
        void CheckSidebarSyncRing()
        {
            using(var probe=BeginActivity(ActivityKind.Sync,"اختبار التقدّم")){
                probe.Report("اختبار التقدّم",.64);
                UpdateLayout();
                var ring=ScreenBounds(SyncTransferIndicator);
                var gear=ScreenBounds(SettingsShortcut);
                if(!SyncTransferIndicator.IsVisible || ActivityCaption.Text!="مزامنة" || StatusBand.IsVisible || ring.Bottom>gear.Top ||
                   Math.Abs((ring.Left+ring.Right-gear.Left-gear.Right)/2)>1 ||
                   SyncPercent.Text!=DisplayNumerals.Format("64%"))
                    throw new InvalidDataException("يجب توسيط نسبة المزامنة فوق ترس الإعدادات.");
                if(SidebarCollapsed)CaptureWindow((FrameworkElement)Content,"sidebar-sync-progress");
                using(var save=BeginActivity(ActivityKind.Save,"حفظ حساب")){
                    save.Report("حفظ حساب",0);
                    if(!SyncTransferIndicator.IsVisible || ActivityCaption.Text!="حفظ" ||
                        SyncPercent.Text!=DisplayNumerals.Format("0%") || ActivityResultMark.Text!="" || SyncPercent.Foreground!=FindResource("DeskBrandSecondaryText"))
                        throw new InvalidDataException("اختل عرض الحفظ الجاري.");
                    save.Complete();
                }
                if(ActivityCaption.Text!="مزامنة" || SyncPercent.Text!=DisplayNumerals.Format("64%"))
                    throw new InvalidDataException("اختفى تقدم المزامنة بعد انتهاء العملية المتداخلة.");
                probe.Complete();
            }
            if(!SyncTransferIndicator.IsVisible || ActivityResultMark.Text!=FluentIcons.Checkmark ||
               SyncPercent.Text!="" || SyncPercent.Foreground!=FindResource("DeskRailResultSuccess"))
                throw new InvalidDataException("لم تظهر علامة اكتمال المزامنة.");
            using(var parent=BeginActivity(ActivityKind.Download,"اختبار التنزيل")){
                using(var failed=BeginActivity(ActivityKind.Import,"اختبار فشل الاستيراد")){}
                if(ActivityResultMark.Text!="" || ActivityCaption.Text!="تنزيل نسخة")
                    throw new InvalidDataException("حجبت نتيجة العملية نسبة التنزيل الجاري.");
                parent.Complete();
            }
            if(ActivityResultMark.Text!=FluentIcons.Dismiss || SyncPercent.Foreground!=FindResource("DeskRailResultFailure"))
                throw new InvalidDataException("لم تظهر علامة فشل العملية.");
            using(var cancelled=BeginActivity(ActivityKind.Sync,"اختبار الإلغاء"))cancelled.Cancel();
            if(SyncTransferIndicator.IsVisible || ActivityResultMark.Text!="")
                throw new InvalidDataException("ظهرت نتيجة لعملية ملغاة.");
        }
        using(var release=new System.Threading.ManualResetEventSlim()){
            bool staleCallback=false;
            var import=Working(()=>release.Wait(TimeSpan.FromSeconds(10)),"اكتمل الاختبار",()=>staleCallback=true,kind:ActivityKind.Import);
            try{
                Click(Nav,DirectoryName);
                if(!IsEnabled || page!=DirectoryName || !ActivityCaption.IsVisible || ActivityCaption.Text!="استيراد" || SyncPercent.Text!="…")
                    throw new InvalidDataException("تعذّر التنقل أو عرض التقدم أثناء الاستيراد.");
            }finally{release.Set();await import;}
            if(staleCallback || busy || ActivityResultMark.Text!=FluentIcons.Checkmark)
                throw new InvalidDataException("تغيرت وجهة المستخدم عند اكتمال الاستيراد.");
        }
        await Task.Delay(activityResultTimer.Interval+TimeSpan.FromMilliseconds(200));
        if(SyncTransferIndicator.IsVisible || activityResultTimer.IsEnabled)
            throw new InvalidDataException("بقي مؤشر النتيجة ظاهراً بعد انقضاء المدة.");
        Point[] IconPositions()=>Nav.Children.OfType<Button>().Select(button=>(FrameworkElement)button.Template.FindName("NavigationGlyph",button))
            .Append(BrandMark).Append(SettingsShortcut).Select(icon=>icon.TranslatePoint(new Point(icon.ActualWidth/2,icon.ActualHeight/2),this)).ToArray();
        UpdateLayout();
        var fixedPositions=IconPositions();
        void CheckPinnedIcons(){
            UpdateLayout();
            if(IconPositions().Zip(fixedPositions,(now,start)=>(now-start).Length).Any(distance=>distance>1))
                throw new InvalidDataException("تحركت أيقونات القائمة أثناء الطي أو الفتح.");
        }
        async Task FinishSidebarMotion(){
            await Task.Delay(250);
            CheckPinnedIcons();
            CheckNavigationRows(SidebarCollapsed);
        }
        SidebarToggle.RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
        Click(Nav,DirectoryName);
        await Task.Delay(55);
        CheckPinnedIcons();
        SidebarToggle.RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
        await FinishSidebarMotion();
        CheckSidebarSyncRing();
        SidebarToggle.RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
        await FinishSidebarMotion();
        CheckSidebarSyncRing();
        SidebarToggle.RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
        await FinishSidebarMotion();
        await workPageLoad;
        var accountGrid=Controls<DataGrid>(CanvasArea).Single();
        if(page!=DirectoryName || accountGrid.Items.Count!=store.Snapshot().Accounts.Count)
            throw new InvalidDataException("لم يعرض الدليل جميع الحسابات المحفوظة.");
        FindAction(CanvasArea,"إضافة حساب");
        FindAction(CanvasArea,"تصدير Excel");
        accountGrid.SelectedIndex=accountGrid.Items.Count>0?0:-1;
        if(FindAction(CanvasArea,"تعديل الحساب").IsEnabled!=(accountGrid.SelectedItem!=null))
            throw new InvalidDataException("خيار تعديل الحساب لا يوافق الصف المحدد.");
        UpdateLayout();CaptureWindow((FrameworkElement)Content,"account-directory");
        ShowPage(DeductionsName);
        agency!.SelectedItem=sample.Agency;debounce.Stop();await LoadGrid();
        if(canPreviewLedger)await CheckPreview(open:()=>{
            if(!PrintPreviewShortcut.TryOpen(this))throw new InvalidDataException("تعذّر فتح معاينة الاستقطاعات المحددة بالاختصار.");
        },expectExcel:true);
        double savedWidth=Width,savedHeight=Height;
        try{
            Width=820;Height=560;UpdateLayout();
            await Dispatcher.InvokeAsync(()=>UpdateLayout(),DispatcherPriority.ApplicationIdle);
            if(NavColumn.ActualWidth>70||agency.SelectedItem?.ToString()!=sample.Agency||grid!.ActualHeight<80)
                throw new InvalidDataException("تعذّر تصغير نافذة الاستقطاعات مع الاحتفاظ بالجهة والجدول.");
            CheckNavigationRows(true);
            CaptureWindow((FrameworkElement)Content,"deductions-compact");
            Width=560;Height=390;UpdateLayout();
            await Dispatcher.InvokeAsync(UpdateLayout,DispatcherPriority.ApplicationIdle);
            if(BodyViewport.ScrollableWidth>1 || BodyViewport.ScrollableHeight>1 || grid.ActualHeight<36)
                throw new InvalidDataException($"لم يتكيف سجل الاستقطاعات مع النافذة الصغيرة: مساحة العرض {BodyViewport.ViewportWidth} × {BodyViewport.ViewportHeight}، التمرير {BodyViewport.ScrollableWidth} × {BodyViewport.ScrollableHeight}، ارتفاع الجدول {grid.ActualHeight}.");
            if(!LedgerPeriodHeader.IsVisible || Period.IsVisible || ScreenBounds(LedgerPeriodHeader).Bottom>ScreenBounds(CanvasArea).Top ||
                LedgerPeriodHeader.Style!=Period.Style || !Equals(LedgerPeriodHeader.SelectedItem,new LedgerPeriod(Current().Year,Current().Month)))
                throw new InvalidDataException("محدد فترة الاستقطاعات في الشريط العلوي لا يطابق التصميم أو التصفية.");
            foreach(var item in new FrameworkElement[]{search!,agency,year!,monthFilter!,ledgerTotal,ledgerPeople,ledgerCount}){
                var bounds=item.TransformToAncestor(CanvasArea).TransformBounds(new Rect(item.RenderSize));
                // الرقم المفرد يأخذ عرضه الطبيعي، أما حقول الاختيار فتحتاج مساحة للتفاعل.
                double minimumWidth=item is TextBlock number ? number.DesiredSize.Width-number.Margin.Left-number.Margin.Right : 42;
                if(!item.IsVisible || bounds.Width<=0 || bounds.Width+1<minimumWidth || bounds.Height<12 ||
                    bounds.Left< -1 || bounds.Top< -1 || bounds.Right>CanvasArea.ActualWidth+1 || bounds.Bottom>CanvasArea.ActualHeight+1){
                    CaptureWindow((FrameworkElement)Content,"deductions-small-error");
                    throw new InvalidDataException($"عنصر خارج مساحة سجل القيود: {item.GetType().Name} {AutomationProperties.GetName(item)} {bounds} / {CanvasArea.RenderSize}");
                }
            }

            // نختبر انتقال التمرير عند حافة الجدول ضمن صفحة لها تمرير خارجي فعلي.
            ShowPage(DirectoryName);await workPageLoad;UpdateLayout();
            if(BodyViewport.ScrollableWidth<=0||BodyViewport.ScrollableHeight<=0)throw new InvalidDataException("تعذّر الوصول إلى كامل دليل الحسابات في النافذة الصغيرة.");
            var inner=new ScrollViewer{Width=150,Height=90,HorizontalScrollBarVisibility=ScrollBarVisibility.Auto,
                Content=new Border{Width=400,Height=250}};
            CanvasArea.Children.Add(inner);
            try{
                UpdateLayout();
                async Task NextFrame(){
                    var rendered=new TaskCompletionSource<bool>(TaskCreationOptions.RunContinuationsAsynchronously);
                    void Frame(object? sender,EventArgs e)=>rendered.TrySetResult(true);
                    CompositionTarget.Rendering+=Frame;
                    try{await rendered.Task.WaitAsync(TimeSpan.FromSeconds(5));}
                    finally{CompositionTarget.Rendering-=Frame;}
                    await Dispatcher.InvokeAsync(UpdateLayout,DispatcherPriority.ApplicationIdle);
                }
                PrecisionScroll.Move(inner,.25,false,3);PrecisionScroll.Move(inner,.25,false,3);
                await NextFrame();
                if(Math.Abs(inner.VerticalOffset-24)>1)throw new InvalidDataException("لم تُجمع حركات التمرير القصيرة.");
                inner.ScrollToVerticalOffset(inner.ScrollableHeight-4);inner.ScrollToHorizontalOffset(25);
                BodyViewport.ScrollToTop();UpdateLayout();
                PrecisionScroll.Move(inner,.25,false,3);PrecisionScroll.Move(inner,.25,true,3);
                await NextFrame();
                if(Math.Abs(BodyViewport.VerticalOffset-8)>1 || Math.Abs(inner.HorizontalOffset-19)>1)
                    throw new InvalidDataException("اتجاه التمرير الأفقي أو انتقال الحركة عند حافة الجدول غير صحيح.");
            }finally{CanvasArea.Children.Remove(inner);}
            BodyViewport.ScrollToRightEnd();BodyViewport.ScrollToBottom();UpdateLayout();
            if(BodyViewport.VerticalOffset<=0)throw new InvalidDataException("تعذّر تمرير المحتوى.");
        }finally{Width=savedWidth;Height=savedHeight;UpdateLayout();}
        ShowPage(SearchName);
        await Dispatcher.InvokeAsync(UpdateLayout,DispatcherPriority.ApplicationIdle);
        var queryBox=Controls<TextBox>(CanvasArea).Single();
        var searchProgress=Controls<ProgressBar>(CanvasArea).Single();
        var searchList=Controls<DataGrid>(CanvasArea).Single();
        bool ShowsSearchMessage(string text)=>Controls<TextBlock>(CanvasArea).Any(t=>t.Text==text && t.IsVisible);
        async Task FinishSearch(){
            var timeout=Task.Delay(TimeSpan.FromSeconds(10));
            while(searchProgress.IsIndeterminate){
                if(timeout.IsCompleted)throw new InvalidDataException("لم يكتمل البحث التجريبي.");
                await Task.Delay(20);
            }
        }
        queryBox.Text="اسم تجريبي غير موجود 987654321";
        UpdateLayout();
        if(!searchProgress.IsVisible || !ShowsSearchMessage("جارٍ البحث…"))
            throw new InvalidDataException("لم يظهر مؤشر البحث.");
        CaptureWindow((FrameworkElement)Content,"search-busy");
        await FinishSearch();
        if(searchList.Items.Count!=0 || !ShowsSearchMessage("لا توجد نتائج"))
            throw new InvalidDataException("لم تظهر رسالة البحث الفارغ.");
        UpdateLayout();CaptureWindow((FrameworkElement)Content,"search-empty");
        queryBox.Text="بحث تجريبي آخر";
        queryBox.Text=sample.Name;
        await FinishSearch();
        if(!searchList.Items.OfType<Store.SearchResult>().Any(r=>r.Name==sample.Name) || ShowsSearchMessage("لا توجد نتائج"))
            throw new InvalidDataException("لم تظهر نتائج آخر عبارة بحث.");
        queryBox.Text="بحث قبل المسح";
        queryBox.Clear();
        if(searchProgress.IsIndeterminate || ShowsSearchMessage("لا توجد نتائج") || searchList.Items.Count!=0)
            throw new InvalidDataException("لم تُصفّر حالة البحث عند مسح العبارة.");
        var hit=store.SearchPeople(sample.Name).First(r=>r.Name==sample.Name);
        await OpenPerson(hit,target=>CaptureWindow(target,"employee-profile"));
        var editorMonth="تشرين الثاني 2026";
        var editorSource=store.Snapshot(editorMonth);
        var demoTemplate=new SalaryDesktop.Core.LetterTemplate{Title="كتاب تجريبي",Body="يرجى التفضل بمراجعة الكشف المرفق وتدقيق البيانات الواردة فيه.\u2028وإعلامنا بنتيجة المطابقة.",FirstSigner="عضو اللجنة"};
        var editor=new LetterWindow(demoTemplate,"custom",editorSource,true,t=>t.Validate(),t=>SalaryDesktop.Core.TemplateLetterPdf.Custom(t,editorSource,editorMonth,DocumentFonts()),editorMonth){Owner=this};
        editor.Show();editor.UpdateLayout();CheckFrame(editor);
        for(int i=0;i<200 && !editor.DocumentVisible;i++)await Task.Delay(100);
        if(!editor.DocumentVisible)throw new InvalidDataException("تعذّر عرض صفحات الكتاب داخل المحرر.");
        var editorTabs=editor.EditorTabs;
        if(editorTabs.Items.Count!=5 || editorTabs.SelectedIndex!=1)
            throw new InvalidDataException("لم يفتح محرر القالب على تبويب المتن.");
        for(int tabIndex=0;tabIndex<editorTabs.Items.Count;tabIndex++){
            editorTabs.SelectedIndex=tabIndex;
            editor.UpdateLayout();
            var pane=editor.PreviewSurface;
            var previewRight=pane.PointToScreen(new Point(pane.ActualWidth,0));
            if(editorTabs.SelectedContent is not ScrollViewer {IsVisible:true} ||
               pane.ActualWidth<200 || previewRight.X>editorTabs.PointToScreen(new Point()).X)
                throw new InvalidDataException("لم تظهر خيارات التحرير يمين الكتاب.");
        }
        editorTabs.SelectedIndex=1;
        editor.UpdateLayout();
        CaptureWindow(editor,"letter-editor");
        var samplePdf=SalaryDesktop.Core.TemplateLetterPdf.LayoutPreview(demoTemplate,editorMonth,DocumentFonts(),includeAccount:true);
        var letterPreview=new ReportWindow(samplePdf){Owner=editor};letterPreview.Show();
        if(!await letterPreview.Ready.WaitAsync(TimeSpan.FromSeconds(20)))throw new InvalidDataException("تعذّرت معاينة القالب في العارض المحلي.");
        letterPreview.Close();editor.Close();
        var archivePreview=new ReportWindow(samplePdf,"كتاب تجريبي.pdf",archiveCopy:true){Owner=this};
        archivePreview.Show();
        try{
            if(!await archivePreview.Ready.WaitAsync(TimeSpan.FromSeconds(20)))throw new InvalidDataException("تعذّر فتح كتاب اختبار النسخ.");
            Click((FrameworkElement)archivePreview.Content,"نسخ الملف");
        }finally{archivePreview.Close();}
        var copied=Clipboard.GetFileDropList().Cast<string>().Single();
        if(Path.GetFileName(copied)!="كتاب تجريبي.pdf" || !File.ReadAllBytes(copied).SequenceEqual(samplePdf))
            throw new InvalidDataException("لم تحتفظ الحافظة بملف الكتاب الأصلي بعد إغلاق المعاينة.");
        void CaptureWindow(FrameworkElement target,string file){
            var bitmap=new RenderTargetBitmap((int)Math.Ceiling(target.ActualWidth),(int)Math.Ceiling(target.ActualHeight),96,96,PixelFormats.Pbgra32);bitmap.Render(target);
            // RenderTargetBitmap omits the RTL transform normally supplied by the Window.
            var visual=new DrawingVisual();using(var draw=visual.RenderOpen()){
                if(target.FlowDirection==FlowDirection.RightToLeft)draw.PushTransform(new MatrixTransform(-1,0,0,1,bitmap.PixelWidth,0));
                draw.DrawImage(bitmap,new Rect(0,0,bitmap.PixelWidth,bitmap.PixelHeight));
                if(target.FlowDirection==FlowDirection.RightToLeft)draw.Pop();
            }
            var screen=new RenderTargetBitmap(bitmap.PixelWidth,bitmap.PixelHeight,96,96,PixelFormats.Pbgra32);screen.Render(visual);
            var png=new PngBitmapEncoder();png.Frames.Add(BitmapFrame.Create(screen));using var stream=File.Create(Path.Combine(directory,file+".png"));png.Save(stream);
        }
        initializing=true;Period.SelectedIndex=0;initializing=false;
        var f=new Filters(Agency:sample.Agency,Year:sample.Period/100,Month:sample.Period%100);
        var agencyStatement=Statement.Entities(store.Find(f),ReportHeader(),true);
        var employeeStatement=store.PersonStatement(sample.Name,sample.Agency,sample.Reference,months[^1].Key,months[0].Key,ReportHeader());
        var longRows=Enumerable.Range(1,180).Select(i=>sample with{Name="منتسب تجريبي "+i,Reference="إضبارة رقم "+i+" / ٢٠٢٦ بتاريخ ١٢ / ٣ / ٢٠٢٦ ضمن كتاب التنفيذ المؤرخ في ٢٥ / ١١ / ٢٠٢٦",Amount=i}).ToList();
        var longSheet=Statement.Entities(longRows,ReportHeader(),false);
        string[] refNames=["أحمد سامر محمود","باسم علي حسن","حسن فاضل ناصر","خالد سعد كريم","رائد عماد علي","سامي كاظم حسن","عادل حامد سالم","علي حسن ناصر","محمد ناصر علي","مصطفى سعد سالم","نزار حامد فاضل","يوسف سامر كريم"];
        var reference=Statement.Entities(refNames.Select((name,i)=>sample with{Month="تشرين الثاني 2026",Period=202611,Agency="جهة تجريبية",Name=name,Rank=i%2==0?"مفوض":"شرطي",Reference=(101+i)+" / ٢٠٢٦",Amount=125000+i*2500}),"قيادة شرطة محافظة الانبار",false);

        var annualRows=Enumerable.Range(0,60).Select(i=>sample with{Period=(2022+i/12)*100+i%12+1,Month=Arabic.Months[i%12]+" "+(2022+i/12),Amount=1000+i}).ToArray();
        var annual=Statement.Employee(annualRows,annualRows.Select(r=>new MonthInfo(r.Month,r.Period,1,1)).ToList(),sample.Name,sample.Agency,sample.Reference,202201,202612,ReportHeader());
        var command=WorkReports.Command(store.Snapshot(SelectedMonth!.Name),SelectedMonth.Name);
        var payments=new ContractPaymentPerson("منتسب تجريبي","عقود","قسم تجريبي","كانون الثاني 2025","كانون الثاني 2026",
            new SortedDictionary<int,decimal>{{202501,51000m},{202601,68000m}},false).StatementFor("اختبار",0,0);
        payments.ContractInfo!.Five.Add(202501,15000m);
        payments.ContractInfo.Five.Add(202601,20000m);
        foreach(var (model,file) in new[]{(payments,"contract-payments"),(payments.SeparateContractShares(),"contract-shares"),
            (agencyStatement,"agency"),(employeeStatement,"employee"),(longSheet,"agency-long"),(command,"command"),(reference,"entity-reference"),(annual,"employee-years")}){
            var preview=new ReportWindow(model){Owner=this};preview.Show();
            try{await preview.PrintPdf(Path.Combine(directory,file+".pdf"));CheckNativePreview(preview,true);model.Excel(Path.Combine(directory,file+".xlsx"));}
            finally{preview.Close();}
        }
    }
}
