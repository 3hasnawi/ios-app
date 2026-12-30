using System.Diagnostics;
using System.IO;
using System.Reflection;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using System.Windows.Threading;
using AnbarPayroll;
using A=SalaryDesktop.Core;
using AnbarPayroll.Desktop;

internal static class GlassChecks
{
    sealed class TestApp : App { protected override void OnStartup(StartupEventArgs e) {} }

    public static void Run(string fixture,string output,bool refunds=false,bool rows=false,bool focus=false,bool bankSettings=false,bool auditGroups=false,bool agencyGroups=false,bool employeeAmounts=false,bool trust=false,bool sizes=false,bool identity=false)
    {
        var app=new TestApp { ShutdownMode=ShutdownMode.OnExplicitShutdown };
#pragma warning disable WPF0001
        app.ThemeMode=ThemeMode.System;
#pragma warning restore WPF0001
        app.Resources.MergedDictionaries.Add(new ResourceDictionary{Source=new Uri("/AnbarPayroll;component/DeskTheme.xaml",UriKind.Relative)});
        InterfaceMotion.Register(app);
        const BindingFlags flags=BindingFlags.Instance|BindingFlags.NonPublic;
        typeof(App).GetProperty("DeviceLock",flags)!.SetValue(app,new DeviceLock());
        Directory.CreateDirectory(output);
        var store=new Store(Path.Combine(output,"store-"+Guid.NewGuid().ToString("N")));
        store.Import(Path.Combine(fixture,"valid.zip"));
        string[] states=["مطرود","متقاعد","هارب","مستمر بالخدمة","مستقيل","متوفى","غير متقاعد"];
        string[] names=["أول","ثاني","ثالث","رابع","خامس","سادس","سابع"];
        store.ImportStaff(states.Select((state,i)=>StaffInput.Member(new Dictionary<string,string>{
            {"الاسم الكامل","منتسب افتراضي "+names[i]},{"الرقم الاحصائي",(700001+i).ToString()},
            {i==2?"حالة الخدمة":"الحالة الوظيفية",state},{"القسم","قسم تجريبي"},{"الرتبة","موظف"}})).ToList(),
            "test.accdb",store.Active);
        const string twoLoans="منتسب تجريبي باستقطاعين",bankName="مصرف تجريبي";
        if(employeeAmounts){
            const string first="تشرين الأول 2026",second="تشرين الثاني 2026";
            A.Deduction Loan(string month,int amount,string agency=bankName,string reference="")=>new(month,twoLoans,agency,amount,reference,"مفوض");
            store.ApplyExcel(new(first,[],[Loan(first,25000),Loan(first,50000),Loan(first,15000,"جهة ثانية","قيد ١"),
                Loan(first,20000,"جهة ثانية","قيد ٢")],[]),store.Active);
            store.ApplyExcel(new(second,[],[Loan(second,25000)],[]),store.Active);
        }
        if(agencyGroups){
            var month=store.Snapshot().Months.Single(x=>x.EmployeeCount>0).Name;
            var cuts=store.Snapshot(month).Deductions.Where(x=>x.Month==month).ToList();
            cuts.Add(new(month,"منتسب تجريبي","مديرية تنفيذ النور",25000,"٣ / ٢٠٢٦","رقيب"));
            store.ApplyExcel(new(month,[],cuts,[]),store.Active);
        }
        const string repeated="منتسب اختبار مكرر",dec="كانون الأول 2026",jan="كانون الثاني 2027";
        if(identity){
            A.Employee Pay(string period,string number,int amount)=>new(period,repeated,"موظف","قسم تجريبي",amount,null,
                System.Text.Json.JsonSerializer.SerializeToUtf8Bytes(new Dictionary<string,string>{{"الرقم الموحد",number}}),null);
            store.ApplyExcel(new(dec,[Pay(dec,"٠٠١٢٣",2000)],[new(dec,repeated,bankName,50,"","موظف")],[]),store.Active);
            store.ApplyExcel(new(jan,[Pay(jan,"345",2500),Pay(jan,"678",3000)],[new(jan,repeated,bankName,75,"","موظف")],[]),store.Active);
        }
        if(auditGroups){
            var month=store.Snapshot().Months.Single(x=>x.EmployeeCount>0).Name;
            A.Employee Employee(string name,string label,string number)=>new(month,name,"موظف","قسم",1000,null,
                System.Text.Json.JsonSerializer.SerializeToUtf8Bytes(new Dictionary<string,string>{{label,number},{"طريقة الدفع","بطاقة"},{"مجموع استقطاعات المصارف","0"}}),null);
            store.ApplyExcel(new(month,[
                Employee("علي مثال","الرقم الموحد","00123"),Employee("زيد مثال","الرقم الموحد","٠٠١٢٣"),
                Employee("اسم ثالث","الرقم الموحد","123"),Employee("اسم رابع","الرقم الموحد","123"),
                Employee("وظيفي أول","الرقم الوظيفي","123"),Employee("وظيفي ثان","الرقم الوظيفي","123")],[],[]),store.Active);
        }
        var main=new MainWindow(store){WindowStartupLocation=WindowStartupLocation.Manual,WindowState=WindowState.Normal,
            ShowInTaskbar=false,ShowActivated=false,Left=-10000,Top=-10000,Width=1280,Height=800};
        var type=typeof(MainWindow);
        SynchronizationContext.SetSynchronizationContext(new DispatcherSynchronizationContext(main.Dispatcher));
        using var lens=new AdasaDesk(Path.Combine(output,"test-index"));
        type.GetField("adasaDesk",flags)!.SetValue(main,lens);
        object? Get(string key)=>type.GetField(key,flags)!.GetValue(main);
        void Call(string method,params object?[] args)=>type.GetMethod(method,flags)!.Invoke(main,args);
        var pages=new (string Id,string Name)[]{
            ("home","الرئيسية"),("ledger","الاستقطاعات"),("transfers","تحويلات مالية"),
            ("deferred","الدفعات المؤجلة"),("refund","إعادة المبالغ"),("drafts","مسودات"),
            ("bank","كشف البنك"),("archive","الأرشيف"),("iban","حسابات IBAN"),("search","البحث الشامل"),("adasa","عدسة"),("settings","الإعدادات")};
        void Save(FrameworkElement root,RenderTargetBitmap shot,string id)
        {
            var image=new DrawingVisual();
            using(var context=image.RenderOpen()){
                if(root is not Window && root.FlowDirection==FlowDirection.RightToLeft && root.TemplatedParent is not ActionWindow)
                    context.PushTransform(new MatrixTransform(-1,0,0,1,shot.PixelWidth,0));
                context.DrawImage(shot,new Rect(0,0,shot.PixelWidth,shot.PixelHeight));
            }
            var screen=new RenderTargetBitmap(shot.PixelWidth,shot.PixelHeight,96,96,PixelFormats.Pbgra32);
            screen.Render(image);
            var enc=new PngBitmapEncoder();enc.Frames.Add(BitmapFrame.Create(screen));
            using var file=File.Create(Path.Combine(output,id+".png"));enc.Save(file);
        }
        void Capture(FrameworkElement root,string id){
            root.UpdateLayout();
            var frame=new RenderTargetBitmap((int)root.ActualWidth,(int)root.ActualHeight,96,96,PixelFormats.Pbgra32);
            frame.Render(root);Save(root,frame,id);
        }
        static IEnumerable<T> Children<T>(DependencyObject node) where T:DependencyObject
        {
            if(node is T match)yield return match;
            for(int i=0;i<VisualTreeHelper.GetChildrenCount(node);i++)
                foreach(var child in Children<T>(VisualTreeHelper.GetChild(node,i)))yield return child;
        }
        void Click(string name){
            var button=Children<Button>(main).First(b=>b.IsVisible && System.Windows.Automation.AutomationProperties.GetName(b)==name);
            button.RaiseEvent(new RoutedEventArgs(Button.ClickEvent));main.UpdateLayout();
        }
        async Task RunPages()
        {
            main.Show();
            if(!await ((TaskCompletionSource<bool>)Get("workspaceReady")!).Task.WaitAsync(TimeSpan.FromSeconds(25)))throw new InvalidOperationException();
            if(identity){
                var revision=store.Active;
                var hit=store.SearchPeople(repeated).Single();
                foreach(var theme in new[]{"light","dark"}){
                    new Appearance(Theme:theme).Apply();
                    bool seen=false;
                    void Inspect(FrameworkElement page){
                        var tabs=Children<TabControl>(page).First();
                        void Select(string title){
                            tabs.SelectedItem=tabs.Items.Cast<TabItem>().Single(x=>Equals(x.Header,title));
                            page.UpdateLayout();
                        }
                        bool Has(string value)=>Children<TextBlock>(page).Any(t=>t.IsVisible && t.Text.Contains(value));
                        if(!Has("تكرّر الاسم") || !Has(DisplayNumerals.Format("00123")))throw new Exception("Missing conflict or ID");
                        Capture(Window.GetWindow(page),"identity-"+theme);
                        Select("الراتب");
                        var month=Children<ComboBox>(page).First(b=>b.IsVisible && b.Items.Contains(jan));
                        var image=Children<Button>(page).Single(b=>System.Windows.Automation.AutomationProperties.GetName(b)=="قسيمة راتب");
                        month.SelectedItem=jan;page.UpdateLayout();
                        if(image.IsEnabled || !Has("لا يمكن إسناد") || !Has(DisplayNumerals.Format("678")))throw new Exception("Duplicate salary UI");
                        Capture(Window.GetWindow(page),"conflict-"+theme);
                        month.SelectedItem=dec;page.UpdateLayout();
                        if(!image.IsEnabled)throw new Exception("Safe salary unavailable");
                        Select("الاستقطاعات");
                        var grid=Children<DataGrid>(page).Single(g=>g.IsVisible);
                        if(grid.Items.Count!=1 || !Has("لم تُنسب"))throw new Exception("Ambiguous history");
                        seen=true;
                    }
                    await (Task)type.GetMethod("OpenPerson",flags)!.Invoke(main,[hit,(Action<FrameworkElement>)Inspect,
                        (Func<bool>)(()=>true),false,Store.PersonSource.All])!;
                    if(!seen || store.Active!=revision)throw new Exception("Unexpected profile revision");
                    var row=store.Find(new(Person:repeated,Agency:bankName)).First();
                    var open=main.Dispatcher.InvokeAsync(()=>main.OpenEmployee(row));
                    await Task.Delay(420);
                    var picker=main.OwnedWindows.OfType<ActionWindow>().Single(x=>x.IsVisible);
                    try{
                        if(!Children<TextBlock>(picker).Any(t=>t.Text.Contains("تكرّر الاسم في رواتب")) ||
                            Children<TextBlock>(picker).Any(t=>t.Text==DisplayNumerals.Format("125")))throw new Exception("Mixed amount");
                        var until=Children<ComboBox>(picker).Single(x=>System.Windows.Automation.AutomationProperties.GetName(x)=="إلى شهر");
                        until.SelectedIndex=0;picker.UpdateLayout();
                        if(!Children<TextBlock>(picker).Any(t=>t.Text==DisplayNumerals.Format("50")))throw new Exception("Valid amount missing");
                    }finally{picker.Close();}
                    await open;
                    Console.WriteLine("PASS "+theme+" trusted number, separate salaries, blocked payslip, conflict range and clean history");
                }
                main.Close();return;
            }
            if(sizes){
                var revision=store.Active;
                ComboBox Picker() => Children<ComboBox>(main.CanvasArea).Single(c=>
                    System.Windows.Automation.AutomationProperties.GetName(c)=="حجم خط المحتوى");
                Call("LoadWorkPreferences",new Dictionary<string,string>{{"appTextSize","0"}});
                Call("ShowPage","الإعدادات",null,true);
                main.UpdateLayout();
                if(Picker().Items.Count!=9 || Picker().SelectedIndex!=4)
                    throw new InvalidDataException("Legacy preferences must keep the default 100% size.");
                foreach(int percent in new[]{80,85,90,95,100,105,110,115,120,100}){
                    int index=(percent-80)/5;
                    Picker().SelectedIndex=index;
                    main.UpdateLayout();
                    var saved=store.ReadWorkPreferences();
                    Call("LoadWorkPreferences",saved);
                    Call("ShowPage","الإعدادات",null,true);
                    main.UpdateLayout();
                    var fontSample=Children<TextBlock>(main.CanvasArea).Single(t=>t.Text.Contains("12,500"));
                    if(Picker().SelectedIndex!=index || Math.Abs(fontSample.FontSize-16*percent/100d)>.001 ||
                       store.Active!=revision || (double)main.FindResource("TableRowHeight")<34)
                        throw new InvalidDataException($"Text size {percent}% failed to survive reload");
                    if(percent is 80 or 120)Capture(main,"settings-"+percent);
                    Console.WriteLine($"PASS {percent}% sample size, preference reload and unchanged data revision");
                }
                main.Close();return;
            }
            if(trust){
                await TrustUiChecks.Run(main,store,Capture,()=>Call("ShowPage","أمانات الرواتب",null,true),()=> (Task)Get("workPageLoad")!);
                main.Close();return;
            }
            if(employeeAmounts){
                var revision=store.Active;
                var row=store.Find(new(Person:twoLoans,Agency:bankName)).First();
                foreach(var theme in new[]{"light","dark"}){
                    new Appearance(Theme:theme).Apply();
                    var open=main.Dispatcher.InvokeAsync(()=>main.OpenEmployee(row));
                    await Task.Delay(420);
                    var picker=main.OwnedWindows.OfType<ActionWindow>().Single(x=>x.IsVisible);
                    try{
                        ComboBox Field(string name)=>Children<ComboBox>(picker).Single(x=>System.Windows.Automation.AutomationProperties.GetName(x)==name);
                        var amount=Field("مبلغ الاستقطاع");var from=Field("من شهر");var to=Field("إلى شهر");
                        var agency=Field("جهة الاستقطاع");var file=Field("رقم وتاريخ الإضبارة");
                        void Verify(int count,string total){
                            picker.UpdateLayout();
                            if(from.Items.Count!=count || to.Items.Count!=count || !Children<TextBlock>(picker).Any(t=>t.Text==DisplayNumerals.Format(total)))
                                throw new Exception("Wrong period choices or total for "+total);
                        }
                        if(amount.SelectedIndex!=0 || file.IsEnabled || !amount.Items.Cast<object>().Select(x=>x.ToString()).SequenceEqual(["كل المبالغ","25,000","50,000"]))
                            throw new Exception("Unexpected amount choices without a case");
                        Verify(2,"100,000");
                        amount.SelectedIndex=2;
                        Verify(1,"50,000");
                        await Task.Delay(180);
                        Capture(picker,"employee-amount-"+theme);
                        var preview=picker.Dispatcher.InvokeAsync(()=>PrintPreviewShortcut.TryOpen(picker));
                        ReportWindow? viewer=null;
                        for(int attempt=0;attempt<100 && viewer==null;attempt++){
                            await Task.Delay(50);
                            viewer=picker.OwnedWindows.OfType<ReportWindow>().SingleOrDefault(x=>x.IsVisible);
                        }
                        if(viewer==null)throw new Exception("Employee preview did not open");
                        try{
                            var pdf=Path.Combine(output,"employee-amount-"+theme+".pdf");
                            await viewer.PrintPdf(pdf);
                            using var doc=UglyToad.PdfPig.PdfDocument.Open(pdf);
                            if(doc.NumberOfPages!=1 || doc.GetPage(1).Text.Contains("25,000"))
                                throw new Exception("Unexpected employee amount in the PDF");
                        }finally{viewer.Close();}
                        if(!await preview || amount.SelectedIndex!=2 || !picker.IsVisible)throw new Exception("Lost amount after preview");
                        Verify(1,"50,000");
                        amount.SelectedIndex=1;
                        Verify(2,"50,000");
                        from.SelectedIndex=1;Verify(2,"25,000");
                        amount.SelectedIndex=0;
                        Verify(2,"100,000");
                        agency.SelectedItem="جهة ثانية";
                        file.SelectedIndex=1;
                        if(amount.SelectedIndex!=0 || amount.Items.Count!=2 || amount.Items[1].ToString()!="15,000")
                            throw new Exception("Amount choices leaked across agencies or cases");
                        amount.SelectedIndex=1;Verify(1,"15,000");
                        agency.SelectedItem=bankName;
                        if(amount.SelectedIndex!=0 || store.Active!=revision)throw new Exception("Stale selection or changed store");
                        Verify(2,"100,000");
                        Console.WriteLine("PASS "+theme+" employee deduction amount, all, month, agency and case changes");
                    }finally{picker.Close();}
                    await open;
                }
                main.Close();return;
            }
            if(agencyGroups){
                var revision=store.Active;
                foreach(var theme in new[]{"light","dark"}){
                    new Appearance(Theme:theme).Apply();
                    Call("Activate","تنفيذات مجمعة");
                    await (Task)Get("workPageLoad")!;
                    var book=Children<ComboBox>(main.CanvasArea).Single(x=>x.Items.Contains("كل مديريات التنفيذ"));
                    if(book.Items.Count!=3 || book.SelectedIndex!=0)throw new Exception("Book choices changed");
                    book.SelectedIndex=1;
                    book.SelectedIndex=2;
                    var excel=Children<Button>(main.CanvasArea).Single(x=>System.Windows.Automation.AutomationProperties.GetName(x)=="تصدير Excel");
                    for(int i=0;i<100 && !excel.IsEnabled;i++)await Task.Delay(50);
                    await Task.Delay(180);main.UpdateLayout();
                    var scope=Children<ComboBox>(main.CanvasArea).Single(x=>x.Items.Contains("استقطاعات الشهر"));
                    if(scope.IsEnabled || scope.Items.Count!=1)throw new Exception("Unexpected batch selector for ledger report");
                    var boxes=Children<CheckBox>(main.CanvasArea).Where(x=>x.IsVisible).ToArray();
                    if(boxes.Length!=2 || !excel.IsEnabled || boxes.Any(x=>x.IsChecked!=true ||
                        !A.StandardReports.IsExecutionDirectorate(System.Windows.Automation.AutomationProperties.GetName(x))))
                        throw new Exception("Incorrect directorate selection");
                    Capture((FrameworkElement)main.Content,"directorates-"+theme);
                    var detail=Children<DataGridRow>(main.CanvasArea).First(x=>x.IsVisible && x.GetIndex()==1);
                    if(detail.Background is not SolidColorBrush background ||
                        (background.Color.R>150)!=(theme=="light"))throw new Exception("Incorrect directorate row background");
                    foreach(var box in boxes){box.IsChecked=false;box.RaiseEvent(new RoutedEventArgs(Button.ClickEvent,box));}
                    if(excel.IsEnabled)throw new Exception("Empty workbook export enabled");
                    boxes[0].IsChecked=true;boxes[0].RaiseEvent(new RoutedEventArgs(Button.ClickEvent,boxes[0]));
                    if(!excel.IsEnabled || store.Active!=revision)throw new Exception("Selection or revision changed");
                    Console.WriteLine("PASS "+theme+" directorates picker, rapid switching and export availability");
                    Call("Activate","الرئيسية");
                }
                main.Close();return;
            }
            if(auditGroups){
                var revision=store.Active;
                foreach(var theme in new[]{"light","dark"}){
                    new Appearance(Theme:theme).Apply();
                    Call("Activate","الرئيسية");
                    await (Task)Get("homeLoad")!;
                    type.GetField("auditFilter",flags)!.SetValue(main,"تكرار الرقم الموحّد");
                    Call("Activate","تدقيق الرواتب");
                    await (Task)Get("workPageLoad")!;
                    await Task.Delay(250);
                    main.UpdateLayout();
                    var groups=Children<DataGrid>(main.CanvasArea).Single(x=>x.IsVisible &&
                        System.Windows.Automation.AutomationProperties.GetName(x)=="الأرقام المشتركة");
                    var search=Children<TextBox>(main.CanvasArea).First(x=>x.IsVisible && !x.IsReadOnly);
                    search.Text="علي";
                    await Task.Delay(250);
                    var group=groups.Items.Cast<AuditStatements.SharedNumber>().Single();
                    if(!group.Names.Contains("زيد مثال") || !group.Printed.Contains("00123"))throw new Exception("Missing peer or leading zeros");
                    search.Text="١٢٣";
                    await Task.Delay(250);
                    if(groups.Items.Count!=2 || store.Active!=revision)throw new Exception("Merged types or changed data");
                    Capture((FrameworkElement)main.Content,"audit-"+theme);
                    Console.WriteLine("PASS "+theme+" payroll audit initial filter, name and number searches preserve groups");
                }
                main.Close();return;
            }
            if(bankSettings){await BankSettingsChecks.Run(main,store,Capture);main.Close();return;}
            if(focus){
                var revision=store.Active;
                await SearchFocusChecks.Run(main,Capture);
                if(store.Active!=revision)throw new Exception("Shortcut changed active backup");
                main.Close();return;
            }
            if(rows){
                var more=new (string Id,string Name)[]{
                    ("agency","تنفيذات مجمعة"),("command","استقطاعات القيادة"),("contracts","ضمان العقود 17٪"),
                    ("trust-ledger","أمانات الرواتب"),("health","الرعاية الصحية"),("fund","صندوق الشهداء"),
                    ("food","شركة عراق الجوال"),("tax","أمانات ضريبية"),("leave","الإجازات المتراكمة"),
                    ("csv","csv"),("audit","تدقيق الرواتب")};
                foreach(string theme in new[]{"light","dark"}){
                    new Appearance(Theme:theme).Apply();
                    foreach(var (id,name) in pages.Concat(more)){
                        main.Width=1280;main.Height=800;
                        if(id=="search")Call("OpenKeyboardSearch");
                        else Call("ShowPage",name,null,true);
                        foreach(string key in new[]{"homeLoad","workPageLoad","bankLoad"})
                            if(Get(key) is Task task)await task.WaitAsync(TimeSpan.FromSeconds(20));
                        foreach(int width in new[]{1280,820}){
                            main.Width=width;main.Height=width==1280?800:650;
                            await Task.Delay(260);
                            await main.Dispatcher.InvokeAsync(()=>{},DispatcherPriority.ApplicationIdle);
                            var root=(FrameworkElement)main.Content;
                            var key=id+(width==1280?"":"-narrow")+"-"+theme;
                            CommandChecks.Verify(root,key);
                            Capture(root,key);
                            Console.WriteLine("PASS page "+key);
                        }
                    }
                }
                main.Close();return;
            }
            if(refunds){
                await RefundChecks.Run(main,store,Capture);
                main.Close();return;
            }
            foreach(string theme in new[]{"light","dark"}){
                new Appearance(Theme:theme).Apply();
                for(int pass=0;pass<4;pass++){
                    foreach(var (id,name) in pages){
                        var clock=Stopwatch.StartNew();
                        if(id=="search")Call("OpenKeyboardSearch");
                        else Call("ShowPage",name,null,true);
                        foreach(string key in new[]{"homeLoad","workPageLoad","bankLoad"})
                            if(Get(key) is Task task)await task.WaitAsync(TimeSpan.FromSeconds(20));
                        await main.Dispatcher.InvokeAsync(()=>{},DispatcherPriority.ApplicationIdle);
                        main.UpdateLayout();
                        var layout=clock.Elapsed.TotalMilliseconds;
                        if(pass==0)await Task.Delay(350);
                        var root=(FrameworkElement)main.Content;
                        main.UpdateLayout();
                        var shot=new RenderTargetBitmap((int)root.ActualWidth,(int)root.ActualHeight,96,96,PixelFormats.Pbgra32);
                        clock.Restart();
                        shot.Render(root);
                        double render=clock.Elapsed.TotalMilliseconds;
                        if(pass==0){
                            Save(root,shot,id+"-"+theme);
                        }
                        Console.WriteLine(FormattableString.Invariant($"{theme},{pass},{id},{layout:F2},{render:F2}"));
                    }
                }
            }
            var source=store.Snapshot();
            foreach(var title in new[]{"كشف حساب","تحويل الرواتب","إشعار تسوية","طلب تأييد"})
                source=store.SaveLetterTemplate(source,null,new SalaryDesktop.Core.LetterTemplate{Title=title,Body="نص تجريبي",Subject=title+" لشهر تشرين الثاني"});
            var sample=store.Find(new Filters()).First().Name;
            var periods=A.BankReconciliation.ReadFromBackup(source).ToList();
            var template=periods.First();
            var previous=template with{Id=Guid.NewGuid(),Month="تشرين الأول 2026",
                Start=template.Start.AddMonths(-1),End=template.End.AddMonths(-1),
                Movements=template.Movements.Select(m=>m with{Id=Guid.NewGuid(),Date=m.Date.AddMonths(-1)}).ToArray()};
            periods.Add(A.BankReconciliation.Confirm(previous,new DateTime(2026,10,31,22,30,0,DateTimeKind.Utc)));
            periods.Add(template with{Id=Guid.NewGuid(),Month="أيلول 2026",Movements=[],
                Start=template.Start.AddMonths(-2),End=template.End.AddMonths(-2)});
            store.SaveBank(source,periods);
            foreach(var mode in new[]{"light","dark"}){
                new Appearance(Theme:mode).Apply();
                Call("ShowPage","مسودات",null,true);
                await (Task)Get("workPageLoad")!;
                await Task.Delay(350);
                Capture((FrameworkElement)main.Content,"cards-"+mode);
                Click("عرض القائمة");
                if(!Children<DataGrid>(main.CanvasArea).Any(g=>g.IsVisible && g.Items.Count>=4))throw new InvalidOperationException("Draft list is missing");
                Click("عرض البطاقات");
                if(!Children<ListBox>(main.CanvasArea).Any(g=>g.IsVisible && g.Items.Count>=4))throw new InvalidOperationException("Draft cards are missing");
                Click("بحث عن منتسب");
                var quick=(PersonSearch)main.SearchLayer.Children[0];
                quick.Query.Text="غير موجود";
                quick.Query.Text=sample;
                async Task WaitHit(){
                    var deadline=Task.Delay(6000);
                    while(quick.Matches.Items.Count==0){
                        if(deadline.IsCompleted)throw new InvalidOperationException("Search timed out: "+quick.Feedback.Text);
                        await Task.Delay(40);
                    }
                    await Task.Delay(180);
                }
                await WaitHit();
                if(quick.Matches.SelectedItem is not Store.SearchResult hit || hit.Name!=sample)throw new InvalidOperationException("Stale result");
                Capture((FrameworkElement)main.Content,"people-"+mode);
                Action<FrameworkElement> capture=root=>{
                    Capture(root,"profile-"+mode);
                    var tabs=Children<TabControl>(root).First();
                    if(tabs.SelectedItem is not TabItem {Header:"نظرة عامة"})throw new InvalidOperationException("Missing overview");
                    var card=Children<Button>(root).First(b=>System.Windows.Automation.AutomationProperties.GetName(b)=="الاستقطاعات");
                    card.RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
                    if(tabs.SelectedItem is not TabItem {Header:"الاستقطاعات"})throw new InvalidOperationException("Overview navigation");
                    Capture(root,"person-deductions-"+mode);
                };
                await (Task)type.GetMethod("OpenPerson",flags)!.Invoke(main,new object?[]{hit,capture,null,false,Store.PersonSource.All})!;
                void Press(System.Windows.Input.Key key){
                    quick.Query.RaiseEvent(new System.Windows.Input.KeyEventArgs(System.Windows.Input.Keyboard.PrimaryDevice,
                        PresentationSource.FromVisual(main),0,key){RoutedEvent=System.Windows.Input.Keyboard.PreviewKeyDownEvent});
                }
                Press(System.Windows.Input.Key.Tab);Press(System.Windows.Input.Key.Left);
                await WaitHit();
                if(quick.Scope!=Store.PersonSource.Deductions || quick.Matches.Items.OfType<Store.SearchResult>().Any(h=>!h.Deductions))
                    throw new InvalidOperationException("Incorrect scope");
                Capture((FrameworkElement)main.Content,"scoped-"+mode);
                Press(System.Windows.Input.Key.Escape);
                if(quick.Scope!=Store.PersonSource.All)throw new InvalidOperationException("Scope was not reset");
                quick.Query.Clear();
                if(quick.Matches.Items.Count!=0)throw new InvalidOperationException("Clear failed");
                quick.Query.Text="منتسب افتراضي";
                await WaitHit();
                void CheckBadges(string id){
                    main.UpdateLayout();
                    Capture((FrameworkElement)main.Content,id+"-"+mode);
                    var labels=Children<TextBlock>(main.SearchLayer).Where(t=>t.IsVisible && t.Name=="ServiceLabel").ToList();
                    foreach(string state in states){
                        var badge=labels.SingleOrDefault(t=>t.Text==state)??throw new InvalidOperationException("Missing status "+state+" in "+id+" "+string.Join(",",labels.Select(t=>t.Text)));
                        string ink=state switch{"مستمر بالخدمة"=>"DeskCurrentInk","غير متقاعد"=>"DeskDim",_=>"DeskAlertInk"};
                        if(!Equals(badge.Foreground,main.FindResource(ink)))throw new InvalidOperationException("Wrong status color "+state+" in "+id+" "+badge.Foreground);
                    }
                }
                for(int i=0;i<100 && Children<TextBlock>(quick.Matches).Count(t=>t.IsVisible && t.Name=="ServiceLabel")<states.Length;i++)await Task.Delay(50);
                CheckBadges("badges");
                quick.Details.RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
                for(int i=0;i<100 && !Children<DataGrid>(main.SearchLayer).Any(g=>g.IsVisible && g.Items.Count==states.Length);i++)await Task.Delay(50);
                await Task.Delay(200);
                if(!Children<DataGrid>(main.SearchLayer).Any(g=>g.IsVisible && g.Items.Count==states.Length))throw new InvalidOperationException("Full table missing");
                CheckBadges("badges-table");
                Console.WriteLine("PASS "+mode+" staff service badges in quick search and full table");
                Call("CloseKeyboardSearch",false);
                type.GetField("bankLedgerSelected",flags)!.SetValue(main,false);
                Call("ShowPage","كشف البنك",null,true);
                await (Task)Get("bankLoad")!;
                main.Width=820;main.Height=570;
                await Task.Delay(300);
                Capture((FrameworkElement)main.Content,"compact-"+mode);
                Click("مطابقة كشف المصرف");await (Task)Get("bankLoad")!;
                await Task.Delay(300);Capture((FrameworkElement)main.Content,"periods-"+mode);
                main.Width=1280;main.Height=800;
                await Task.Delay(220);
                Capture((FrameworkElement)main.Content,"period-cards-"+mode);
                var scope=Children<ComboBox>(main.CanvasArea).Single(c=>System.Windows.Automation.AutomationProperties.GetName(c)=="عرض المطابقة");
                var periodSearch=Children<TextBox>(main.CanvasArea).Single(c=>System.Windows.Automation.AutomationProperties.GetName(c)=="البحث في الفترات");
                periodSearch.Text="أيلول";main.UpdateLayout();
                if(!Children<TextBlock>(main.CanvasArea).Any(c=>c.IsVisible && c.Text=="أضف حركة لعرض الكشف") ||
                   Children<Button>(main.CanvasArea).Any(b=>b.IsVisible && Equals(b.Tag,"preview")))
                    throw new InvalidOperationException("Empty period should show guidance without preview");
                periodSearch.Clear();
                scope.SelectedIndex=5;main.UpdateLayout();
                var list=Children<ListBox>(main.CanvasArea).Single(b=>b.IsVisible);
                if(list.Items.Count!=1 || !Children<TextBlock>(list).Any(label=>label.Text.Contains("معتمدة · 2026/11/01")))
                    throw new InvalidOperationException("Approval filter or Baghdad day incorrect");
                Capture((FrameworkElement)main.Content,"approved-"+mode);
                Click("فتح الفترة");
                if(Children<Button>(main.CanvasArea).Any(b=>System.Windows.Automation.AutomationProperties.GetName(b)=="إضافة حركة"))
                    throw new InvalidOperationException("Locked period is editable");
                await Task.Delay(300);
                Capture((FrameworkElement)main.Content,"approved-detail-"+mode);
                Call("NavigateBack");main.UpdateLayout();
                scope.SelectedIndex=6;main.UpdateLayout();
                if(list.Items.Count!=2)throw new InvalidOperationException("Unconfirmed list incorrect");
                periodSearch.Text="تشرين";main.UpdateLayout();
                if(list.Items.Count!=1)throw new InvalidOperationException("Period name filter incorrect");
                Click("فتح الفترة");
                if(!Children<DataGrid>(main.CanvasArea).Any(grid=>grid.IsVisible))throw new InvalidOperationException("Missing movements");
                Call("NavigateBack");
                await Task.Delay(150);
                if(!Children<ListBox>(main.CanvasArea).Any(list=>list.IsVisible))throw new InvalidOperationException("Period list did not return");
                scope.SelectedIndex=4;
                if(periodSearch.Text.Length!=0)throw new InvalidOperationException("Period search leaked into movements");
                for(int i=0;i<60 && !Children<DataGrid>(main.CanvasArea).Any(g=>g.Items.Count==template.Movements.Count);i++)await Task.Delay(50);
                if(!Children<DataGrid>(main.CanvasArea).Any(g=>g.Items.Count==template.Movements.Count))
                    throw new InvalidOperationException("Missing monthly movement list");
                scope.SelectedIndex=6;main.UpdateLayout();
                if(periodSearch.Text!="تشرين" || list.Items.Count!=1)throw new InvalidOperationException("Period search was lost");
                Console.WriteLine("PASS "+mode+" period cards, Baghdad time, locked and open filters, movements and back");
                Console.WriteLine("PASS "+mode+" drafts, person overview, live search, source navigation and clearing");
            }
            main.Close();
        }
        Exception? error=null;
        app.Dispatcher.InvokeAsync(async ()=>{try{await RunPages();}catch(Exception e){error=e;}finally{app.Shutdown();}});
        app.Run();
        if(error!=null)System.Runtime.ExceptionServices.ExceptionDispatchInfo.Capture(error).Throw();
    }
}
