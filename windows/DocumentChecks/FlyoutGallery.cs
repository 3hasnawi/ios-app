using System.IO;
using System.Reflection;
using System.Runtime.InteropServices;
using System.Text.Json;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Automation;
using System.Windows.Input;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Threading;
using AnbarPayroll;
using AnbarPayroll.Desktop;
using A=SalaryDesktop.Core;

// Open the real WPF dialogs against the disposable installer-test store and capture the composed desktop.
internal static class FlyoutGallery
{
    [DllImport("user32.dll")] static extern bool SetCursorPos(int x,int y);

    const BindingFlags Private=BindingFlags.Instance|BindingFlags.Static|BindingFlags.NonPublic;
    static readonly Type Desk=typeof(MainWindow);
    static object? Invoke(MainWindow desk,string method,params object?[] args)
        =>(Desk.GetMethod(method,Private)??throw new MissingMethodException(method)).Invoke(desk,args);
    static void Field(MainWindow desk,string name,object value)
        =>Desk.GetField(name,Private)!.SetValue(desk,value);
    static T Nested<T>(string type,params object?[] args)
        =>(T)Activator.CreateInstance(Desk.GetNestedType(type,BindingFlags.NonPublic)!,args)!;

    static IEnumerable<T> Children<T>(DependencyObject root) where T:DependencyObject
    {
        if(root is T target)yield return target;
        foreach(var child in LogicalTreeHelper.GetChildren(root).OfType<DependencyObject>())
            foreach(var match in Children<T>(child))yield return match;
    }

    static void Finish(Task task)
    {
        if(!task.IsCompleted){
            var frame=new DispatcherFrame();
            var dispatcher=Dispatcher.CurrentDispatcher;
            task.GetAwaiter().OnCompleted(()=>dispatcher.InvokeAsync(()=>frame.Continue=false));
            Dispatcher.PushFrame(frame);
        }
        task.GetAwaiter().GetResult();
    }

    sealed class PairingCheckApp : App
    {
        // نفتح نافذة بيانات الاختبار فقط كي لا يغطيها بدء التشغيل من مجلد المستخدم.
        protected override void OnStartup(StartupEventArgs e) { }
    }

    public static void CheckQuickPairing(string fixture,bool upload=true)
    {
        var app=new PairingCheckApp{ShutdownMode=ShutdownMode.OnExplicitShutdown};
        EventManager.RegisterClassHandler(typeof(Window),Keyboard.KeyDownEvent,new KeyEventHandler(App.CloseOnEscape));
        app.Resources.MergedDictionaries.Add(new ResourceDictionary{Source=new Uri("/AnbarPayroll;component/DeskTheme.xaml",UriKind.Relative)});
        typeof(App).GetProperty("DeviceLock",Private)!.SetValue(app,new DeviceLock());
        EventManager.RegisterClassHandler(typeof(Window),FrameworkElement.LoadedEvent,new RoutedEventHandler(WindowPlacement.OnLoaded));
        var store=new Store(Path.Combine(fixture,"quick-pairing-store"));
        store.Import(Path.Combine(fixture,"valid.zip"));
        var main=new MainWindow(store);
        SynchronizationContext.SetSynchronizationContext(new DispatcherSynchronizationContext(main.Dispatcher));
        main.WindowState=WindowState.Maximized;
        main.Show();main.Activate();
        main.Dispatcher.Invoke(()=>{},DispatcherPriority.ApplicationIdle);
        async Task WaitUntil(Func<bool> condition)
        {
            var until=DateTime.UtcNow.AddSeconds(25);
            while(!condition()){
                if(DateTime.UtcNow>until)throw new TimeoutException("Pairing UI did not reach the expected state");
                await Task.Delay(60);
            }
        }
        async Task Exercise()
        {
            // A second run must start after cancelling the pending host and releasing the archive.
            var revision=store.Active;
            for(int attempt=0;attempt<2;attempt++){
                Invoke(main,"ShowQuickBackup",main,upload);
                var window=app.Windows.OfType<ActionWindow>().Single(w=>w.IsVisible);
                Button Find(string label)=>Children<Button>(window).Single(b=>AutomationProperties.GetName(b)==label);
                Find("واي فاي").RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
                await WaitUntil(()=>Children<Image>(window).Any(i=>i.IsVisible && i.Source!=null));
                window.UpdateLayout();
                var qr=Children<Image>(window).Single(i=>i.IsVisible && i.Source!=null);
                var symbol=qr.TransformToAncestor(window).TransformBounds(new Rect(qr.RenderSize));
                var caption=(FrameworkElement)window.Template.FindName("FlyoutCaption",window);
                if(symbol.Width<150 || Math.Abs(symbol.Height-symbol.Width)>1 ||
                    Math.Abs(window.ActualHeight-window.ActualWidth)>2 || symbol.Top<0 ||
                    symbol.Left<0 || symbol.Right>window.ActualWidth || symbol.Bottom>window.ActualHeight ||
                    caption.IsVisible || Children<TextBlock>(window).Any(t=>t.IsVisible) || Children<Button>(window).Any(b=>b.IsVisible))
                    throw new InvalidOperationException($"Expected only the full square code: {symbol}, {window.RenderSize}");
                if(attempt==0){
                    await Task.Delay(500);
                    FlyoutPreview.Verify(window,upload?"wifi-quick-upload.png":null);
                    window.RaiseEvent(new KeyEventArgs(Keyboard.PrimaryDevice,PresentationSource.FromVisual(window),0,Key.Escape)
                        {RoutedEvent=Keyboard.KeyDownEvent});
                }else FlyoutChecks.ClickBackdrop(main);
                await WaitUntil(()=>!window.IsVisible && !main.HasActiveWorkspaceOperation);
                if(store.Active!=revision)throw new InvalidOperationException("Cancellation changed active data");
            }
        }
        try{Finish(Exercise());Console.WriteLine($"PASS QR-only {(upload?"upload":"import")}, Escape, backdrop dismissal and immediate retry");}
        finally{
            foreach(var window in app.Windows.OfType<ActionWindow>().ToArray())window.Close();
            Finish(WaitUntil(()=>!main.HasActiveWorkspaceOperation));
            main.Close();
        }
    }

    static async Task CheckTreasury(MainWindow main,Store store,string fixture)
    {
        const string month="كانون الأول 2026",id="treasury_guarantee";
        var filePath=Path.Combine(store.Root,"missing-nominal.xlsx");
        Directory.CreateDirectory(store.Root);
        using(var workbook=new ClosedXML.Excel.XLWorkbook(Path.Combine(fixture,"monthly.xlsx"))){
            workbook.Worksheet("الرواتب").Cell(2,9).Clear();
            workbook.SaveAs(filePath);
        }
        var pay=store.PreviewExcel(filePath,month,ImportData.Salaries|ImportData.Deductions);
        store.ApplyExcel(pay with{Deductions=[..pay.Deductions,..pay.Employees.Select(e=>new A.Deduction(month,e.Name,"تضمين",9,"ملاحظة تجريبية",e.Rank))]},store.Active);
        store.SaveAccounts(store.Snapshot(month),"جهة تجريبية","IQ20RAFB000000000000001",
            [new("تضمين","IQ90RAFB000000000000002","مصرف الرافدين / فرع الأنبار","RAFBIQBA111",null)]);
        store.SaveBankStatementSettings(store.Snapshot(month),month,null,"جهة تجريبية","IQ20RAFB000000000000001",
            new("مدقق\r\nاسم تجريبي\r\nالمصروفات","عميد\r\nاسم تجريبي\r\nمدير الحسابات","لواء\r\nاسم تجريبي\r\nقائد الشرطة"));
        var template=(A.LetterTemplate)Invoke(main,"Builtin",store.Snapshot(month),id)!;
        store.SaveLetterTemplate(store.Snapshot(month),id,template);
        var snapshot=store.Snapshot(month);
        if(A.TemplateLetterPdf.Summary(snapshot,month)["تضمين"]!=new A.TemplateLetterPdf.ItemSummary(3,27))
            throw new InvalidDataException("Unexpected fixture amounts");
        var live=A.TransferPreparation.Prepare(snapshot,month);
        var books=Invoke(main,"BranchBooks",snapshot,live,null,false)!;
        var coverage=(BookCoverage)Invoke(main,"MonthlyCoverage",A.BankStatementCalculator.Calculate(snapshot,month),
            live,null,books,snapshot,true,A.TemplateLetterPdf.Summary(snapshot,month),false)!;
        var line=coverage.Rows.Single(r=>r.Key=="deduction|تضمين");
        if(line.Expected!=27 || line.Current!=27 || !line.Books.SequenceEqual(new[]{"كتاب التضمين"}) ||
            coverage.Rows.Any(r=>r.Key.StartsWith(id+"|") || r.Key=="bank-difference"))
            throw new InvalidDataException("Guarantee allocation counted twice or not linked to its book");
        Console.WriteLine("PASS branch link and coverage count treasury once");
        var preview=Enum.Parse(Desk.GetNestedType("BookCommand",BindingFlags.NonPublic)!,"Preview");
        var opening=main.Dispatcher.InvokeAsync(()=>Invoke(main,"TreasuryBook",snapshot,month,id,preview));
        var until=DateTime.UtcNow.AddSeconds(30);
        Window? window=null;
        while(window==null && DateTime.UtcNow<until){
            await Task.Delay(60);
            if(opening.Task.IsFaulted)await opening;
            window=main.OwnedWindows.OfType<Window>().FirstOrDefault(w=>w.IsVisible);
        }
        try{
            if(window is not ReportWindow report)
                throw new InvalidDataException("Expected direct preview, got "+window?.Title);
            if(!await report.Ready.WaitAsync(TimeSpan.FromSeconds(30)))
                throw new InvalidDataException("Preview failed "+string.Join(" ",Children<TextBlock>(report).Where(t=>t.IsVisible).Select(t=>t.Text)));
            var file=Path.Combine(fixture,"guarantee.pdf");
            await report.PrintPdf(file);
            using var pdf=UglyToad.PdfPig.PdfDocument.Open(file);
            var text=string.Concat(pdf.GetPage(1).Letters.Select(l=>l.Value));
            if(pdf.NumberOfPages!=1 || text.Contains('{') || text.Contains('}') || !text.Contains("٢٧"))
                throw new InvalidDataException("Guarantee preview fields, total or page count");
        }finally{window?.Close();}
        Console.WriteLine("PASS December guarantee preview without prompts, saved template, one page, total 27");
        await CheckContractPreview(main,store,month,fixture);
    }

    static async Task CheckContractPreview(MainWindow main,Store store,string month,string fixture)
    {
        using var refs=new MemoryStream();
        using(var zip=new System.IO.Compression.ZipArchive(refs,System.IO.Compression.ZipArchiveMode.Create,true)){
            var manifest=new List<object>();
            foreach(var id in new[]{"rafidain_group","other_banks_group","food_company","food_tax","cash_salary","contracts","tax_social","housing","ramadi","water","rafidain_anbar"}){
                var pdf=new UglyToad.PdfPig.Writer.PdfDocumentBuilder();
                int pages=id.EndsWith("_group")?2:1;
                var page=pdf.AddPage(UglyToad.PdfPig.Content.PageSize.A4);
                if(pages==2)pdf.AddPage(UglyToad.PdfPig.Content.PageSize.A4);
                if(id=="contracts"){
                    var font=pdf.AddTrueTypeFont(File.ReadAllBytes(Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.Fonts),"arial.ttf")));
                    page.AddText("IQ20RAFB000000000000001",9,new(130,497),font);
                    page.AddText(" / IQ90RAFB000000000000002",9,new(130,450),font);
                }
                var data=pdf.Build();var path="templates/"+id+".pdf";
                using(var stream=zip.CreateEntry(path).Open())stream.Write(data);
                manifest.Add(new{id,path,pages,sha256=Convert.ToHexString(System.Security.Cryptography.SHA256.HashData(data))});
            }
            using var idx=zip.CreateEntry("manifest.json").Open();
            JsonSerializer.Serialize(idx,new{version=1,templates=manifest});
        }
        store.ImportReferences(refs.ToArray(),store.Active);
        var source=store.Snapshot(month);
        var summary=A.BankStatementCalculator.Calculate(source,month);
        if(summary.UnreviewedContractNominal!=1)throw new InvalidDataException("Expected one missing nominal");
        Invoke(main,"Reload",false);
        Field(main,"currentGroup",A.TransferGroup.Anbar);
        Invoke(main,"ShowPage","الدفعة الشاملة",null,false);
        await (Task)Desk.GetField("workPageLoad",Private)!.GetValue(main)!;
        async Task<Window> NextWindow(){
            for(int i=0;i<400;i++){
                await Task.Delay(75);
                if(main.OwnedWindows.OfType<Window>().FirstOrDefault(w=>w.IsVisible) is {} window)return window;
            }
            throw new TimeoutException("Missing contract review or preview");
        }
        foreach(bool save in new[]{false,true}){
            var review=main.Dispatcher.InvokeAsync(()=>(Task)Invoke(main,"ReviewContractAmount",source,summary,true)!).Task.Unwrap();
            var dialog=await NextWindow();
            Children<TextBox>(dialog).Single().Text="12345";
            var label=save?"اعتماد ومعاينة الكتاب":"إلغاء";
            Children<Button>(dialog).Single(b=>AutomationProperties.GetName(b)==label).RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
            await review;
            if(!save && store.Archive!=source.SourcePath)throw new InvalidDataException("Cancel wrote an approval");
        }
        var preview=await NextWindow();
        try{
            if(preview is not ReportWindow viewer || !await viewer.Ready.WaitAsync(TimeSpan.FromSeconds(30)))
                throw new InvalidDataException("Contract preview failed "+string.Join(" ",Children<TextBlock>(preview).Select(t=>t.Text)));
            var path=Path.Combine(fixture,"contracts-reviewed.pdf");
            await viewer.PrintPdf(path);
            using var doc=UglyToad.PdfPig.PdfDocument.Open(path);
            var digits=string.Concat(doc.GetPage(1).Letters.SelectMany(l=>l.Value).Where(char.IsDigit).Select(char.GetNumericValue));
            var updated=A.BankStatementCalculator.Calculate(store.Snapshot(month),month);
            if(updated.ApprovedContractTotal!=12345 || updated.UnreviewedContractNominal!=0 ||
                A.IndividualLetterPreparation.PayrollFigures("contracts",updated).Total!=12345 || !digits.Contains("12345"))
                throw new InvalidDataException("Contract amount differs from bank statement");
            Console.WriteLine("PASS cancel, approve missing nominal, bank and preview agree on 12345");
        }finally{preview.Close();}
    }

    public static void Run(string fixture,bool renderDirectly=false,bool treasuryOnly=false)
    {
        var app=new PairingCheckApp{ShutdownMode=ShutdownMode.OnExplicitShutdown};
        InterfaceMotion.Register(app);
        EventManager.RegisterClassHandler(typeof(Window),Keyboard.KeyDownEvent,new KeyEventHandler(App.CloseOnEscape));
        app.Resources.MergedDictionaries.Add(new ResourceDictionary{Source=new Uri("/AnbarPayroll;component/DeskTheme.xaml",UriKind.Relative)});
        typeof(App).GetProperty("DeviceLock",Private)!.SetValue(app,new DeviceLock());
        EventManager.RegisterClassHandler(typeof(Window),FrameworkElement.LoadedEvent,new RoutedEventHandler(WindowPlacement.OnLoaded));
        var store=new Store(Path.Combine(fixture,treasuryOnly?"treasury-"+Guid.NewGuid().ToString("N"):"print-source"));
        var main=new MainWindow(store);
        SynchronizationContext.SetSynchronizationContext(new DispatcherSynchronizationContext(main.Dispatcher));
        main.WindowState=WindowState.Maximized;
        main.Show();
        if(!renderDirectly)SetCursorPos(1,1);
        main.Dispatcher.Invoke(()=>{},DispatcherPriority.ApplicationIdle);
        if(treasuryOnly){
            try{Finish(CheckTreasury(main,store,fixture));}
            finally{main.Close();}
            return;
        }
        string month="تشرين الثاني 2026";
        var snapshot=store.Snapshot(month);
        var period=A.BankReconciliation.ReadFromBackup(snapshot).First();
        var trust=A.SalaryTrust.ReadFromBackup(snapshot).Entries.First();
        var refund=store.Refunds().First().People.First();
        var row=store.Find(new Filters()).First();
        var account=snapshot.Accounts.First();
        var person=store.SearchPeople(refund.Name).First(x=>x.Name==refund.Name);
        var plan=A.TransferPreparation.Prepare(snapshot,month);
        var entry=plan.Entries.First(e=>e.Id.StartsWith("deduction|"));
        var review=new List<DeductionReviewLine>{new(row.Name,row.Agency,row.Reference,100000,150000)};
        var food=new A.FoodContractReport.Row[]{new(6000,[new("اسم تجريبي","قسم تجريبي","إجازة مرضية",6000)]){Item="عقد الإطعام"}};
        var book=store.Books().FirstOrDefault()??new ArchivedBook(Guid.NewGuid(),"كتاب تجريبي",month,entry.Title,1,"١٢٣");
        var manifest=new List<object>();
        var failures=new List<string>();
        var output=Environment.GetEnvironmentVariable("FLYOUT_PREVIEWS")??throw new InvalidOperationException("Missing output directory");
        Directory.CreateDirectory(output);
        object? Call(string name,params object?[] args)=>Invoke(main,name,args);
        void Open(string name,params object?[] args)=>Call(name,args);
        void Click(Button button)=>button.RaiseEvent(new RoutedEventArgs(Button.ClickEvent,button));

        foreach(string theme in new[]{"light","dark"}){
            new Appearance(Theme:theme).Apply();
            void Shot(string id,string label,Action open, Action<ActionWindow>? ready=null,string? title=null,Func<ActionWindow,bool>? loaded=null)
            {
                var frame=new DispatcherFrame();
                var start=DateTime.UtcNow;
                var timer=new DispatcherTimer(DispatcherPriority.ApplicationIdle,main.Dispatcher){Interval=TimeSpan.FromMilliseconds(150)};
                Exception? failure=null;
                bool captured=false;
                var file=id+"-"+theme+".png";
                timer.Tick+=(_,_)=>{
                    var win=app.Windows.OfType<ActionWindow>().Where(w=>w.IsVisible).OrderByDescending(w=>w.Title==title).ThenByDescending(w=>w.IsActive).FirstOrDefault();
                    // A nested confirmation may still be opening above its owner.
                    bool waiting=DateTime.UtcNow-start<TimeSpan.FromSeconds(25);
                    if((win==null || (title!=null && title!=win.Title)) && waiting)return;
                    timer.Stop();
                    try{
                        if(win==null)throw new InvalidOperationException("Dialog did not open");
                        if(title!=null && title!=win.Title)throw new InvalidOperationException("Unexpected window: "+win.Title);
                        // Keep every corner and its surrounding pixels on the CI monitor.
                        var area=SystemParameters.WorkArea;
                        const double margin=20;
                        win.MaxWidth=Math.Min(win.MaxWidth,Math.Max(win.MinWidth,area.Width-2*margin));
                        win.MaxHeight=Math.Min(win.MaxHeight,Math.Max(win.MinHeight,area.Height-2*margin));
                        win.UpdateLayout();
                        win.Left=area.Left+(area.Width-win.ActualWidth)/2;
                        win.Top=area.Top+(area.Height-win.ActualHeight)/2;
                        if(loaded?.Invoke(win)==false){
                            if(!waiting)throw new InvalidOperationException("The dialog did not finish loading");
                            timer.Start();
                            return;
                        }
                        ready?.Invoke(win);
                        if(renderDirectly){
                            CommandChecks.Verify(win,id+"-"+theme);
                            if(id=="letter-editor")CommandChecks.Editor(win,theme);
                        }
                        if(renderDirectly)FlyoutPreview.RenderSurface(win,file);
                        else FlyoutPreview.Verify(win,file);
                        manifest.Add(new{id,label,theme,file,title=win.Title});
                        captured=true;
                    }catch(Exception ex){failure=ex;}
                    finally{if(!timer.IsEnabled){win?.Close();frame.Continue=false;}}
                };
                try{
                    timer.Start();
                    open();
                    if(frame.Continue)Dispatcher.PushFrame(frame);
                    if(failure!=null)throw failure;
                    if(!captured)throw new InvalidOperationException("No capture");
                    Console.WriteLine("PASS gallery "+id+" "+theme);
                }catch(Exception ex){failures.Add(id+" "+theme+": "+ex.GetBaseException().Message);Console.WriteLine("FAIL "+failures.Last());}
                finally{
                    timer.Stop();
                    File.WriteAllText(Path.Combine(output,"gallery.json"),JsonSerializer.Serialize(manifest));
                    File.WriteAllLines(Path.Combine(output,"results.txt"),failures);
                }
            }

            void NetworkDialog(string method,bool upload)
            {
                // The gallery exercises the displayed connection choices with no account, transfer or pairing.
                if(method=="OpenWorkspaceSync" && upload){
                    Field(main,"cloudUpload",true);Field(main,"cloudFailed",true);
                    Field(main,"syncStatus","تعذّر الاتصال بـ OneDrive.");
                }
                if(method=="OpenWiFiBackup")Open(method,upload,null);else Open(method,upload);
                Field(main,"windowSyncing",true);
            }

            Shot("account-edit","تعديل الحساب",()=>main.EditDirectoryAccount(snapshot,account),title:"تعديل الحساب");
            Shot("account-new","إضافة حساب",()=>main.EditDirectoryAccount(snapshot,null),title:"إضافة حساب");
            Shot("account-zero","تعديل تصفير حساب",()=>Open("EditAccountZero",main,AccountZeroForm.Open(snapshot,month),snapshot));
            Shot("bank-settings","إعدادات كشف حساب البنك",()=>Click((Button)Call("BankSettingsButton",snapshot,month,A.BankStatementCalculator.Manual(snapshot,month),(Func<bool>)(()=>true))!));
            Shot("period-new","فترة مطابقة جديدة",()=>new ReconciliationEditor(null,month,period){Owner=main}.ShowDialog());
            Shot("period-edit","تعديل الفترة واللجنة",()=>new ReconciliationEditor(period,month){Owner=main}.ShowDialog());
            Shot("movement-new","حركة مصرفية جديدة",()=>new ReconciliationEditor(period,(A.BankMovement?)null){Owner=main}.ShowDialog());
            Shot("movement-edit","تعديل الحركة المصرفية",()=>new ReconciliationEditor(period,period.Movements.First()){Owner=main}.ShowDialog());
            var payment=new A.BankCsvPayment(refund.Name,150000,refund.Bank,refund.Bic,refund.Iban);
            Shot("bank-csv","تعديل مستفيدي ملف المصرف",()=>Open("EditBankRows",Nested<object>("CsvBankTotal",payment.BankCode,payment.Bank,1,"150,000"),new[]{payment},true));
            Shot("transfer-link","تعديل الحساب وربط الجهة",()=>Open("TransferAccounts",snapshot,plan,entry,false));
            Shot("transfer-unlink","فك ربط الحساب",()=>Open("UnlinkAccount",snapshot,entry,account.Entity,""));
            Shot("book-link","ربط جهة بالكتاب",()=>Open("LinkBook",snapshot,Nested<object>("IndividualBook","كتاب تجريبي","rafidain_group",null,null),plan.Entries.ToArray(),entry));
            Shot("deductions","كشف استقطاع منتسب",()=>main.OpenEmployee(row));
            Shot("case-reference","توحيد رقم الإضبارة",()=>Open("UnifyCaseReference",row));
            Shot("review","تفاصيل مراجعة الاستقطاعات",()=>Open("DeductionReviewDetails","الاستقطاعات الجديدة",month,review));
            Open("ShowPage","البحث الشامل",null,false);
            Shot("employee","معلومات المنتسب",()=>Open("OpenPerson",person,null,null,false,Store.PersonSource.All),title:"ملف المنتسب",
                loaded:w=>Children<TabControl>(w).Any());
            Shot("refund","مبلغ الإعادة",()=>Open("SearchRefund",refund.Name,refund.Month,main),title:"مبلغ الإعادة");
            Open("ShowPage","الرئيسية",null,false);
            Shot("trust","أمانات المنتسب",()=>Open("TrustDetails",snapshot,A.PersonProfiles.Key(trust.Name),trust.Name,(Action<A.BackupSnapshot>)(_=>{})));
            Shot("trust-edit","تعديل الأمانة",()=>Open("EditTrustEntry",snapshot,trust,main,(Action<Action,string>)((_,_)=>{})));
            Shot("food-notes","ملاحظات عقد الإطعام",()=>Open("EditFoodNotes",main,snapshot,month,food));
            Shot("archive-new","إضافة كتاب إلى الأرشيف",()=>Open("BookInformation","كتاب تجريبي",null,null));
            Shot("archive-edit","تعديل معلومات الكتاب",()=>Open("BookInformation",book.Title,book,
                Call("ArchivePageOrder",(object)new[]{Path.Combine(fixture,"original-book.pdf")})));
            Shot("payroll-import","استيراد ملف الرواتب والاستقطاعات",()=>Open("ReviewPayrollFile",Path.Combine(fixture,"monthly.xlsx"),ImportData.Salaries|ImportData.Deductions));
            var template=new A.LetterTemplate{Title="كتاب تجريبي",Body="يرجى التفضل بمراجعة الكشف المرفق وتدقيق البيانات الواردة فيه\u2028وإعلامنا بنتيجة المطابقة.",FirstSigner="عضو اللجنة"};
            var fonts=(A.LetterFonts)Call("DocumentFonts")!;
            Task<bool>? painted=null;
            bool LetterReady(ActionWindow window)
            {
                if(window is not LetterWindow {DocumentVisible:true} editor)return false;
                if(!renderDirectly)return FlyoutPreview.DocumentPainted(editor);
                if(painted is {IsCompleted:false})return false;
                if(painted?.GetAwaiter().GetResult()==true)return true;
                painted=FlyoutPreview.BrowserPainted(editor);
                return false;
            }
            Shot("letter-editor","محرّر الكتب",()=>new LetterWindow(template,"custom",snapshot,true,t=>t.Validate(),
                t=>A.TemplateLetterPdf.Custom(t,snapshot,month,fonts),month){Owner=main}.ShowDialog(),loaded:LetterReady);
            Shot("agency-name","توحيد تسمية جهة التنفيذ",()=>Open("RenameAgency",entry.Title));
            Shot("choose-book","ربط الجهة بكتاب",()=>Open("ChooseBookForEntry",snapshot,entry,plan.Entries.ToArray()));
            Shot("review-agency","اختيار جهة التنفيذ للمراجعة",()=>Open("AgencyReview",(object)new[]{new Review("جهات جديدة",entry.Title,month),new Review("جهات جديدة","جهة تجريبية",month)}));
            var edit=Enum.Parse(Desk.GetNestedType("BookCommand",BindingFlags.NonPublic)!,"Edit");
            // The guarantee letter no longer has a source-selection dialog. CheckTreasury exercises it directly.
            Shot("treasury-schools","إعداد كتاب رسم الطابع وبناء المدارس",()=>Open("TreasuryBook",snapshot,month,"treasury_schools",edit));
            Shot("leave-payment","إضافة دفعة إجازات متراكمة",()=>{
                Finish((Task)Call("LeaveDesk")!);
                var add=Children<Button>(main.CanvasArea).Last(b=>AutomationProperties.GetName(b)=="إضافة دفعة");
                Click(add);
            },title:"دفعة إجازات متراكمة");
            Open("ShowPage","الرئيسية",null,false);
            Shot("contract-approval","اعتماد ضمان العقود",()=>{
                var actions=new UniformGrid();
                var summary=A.BankStatementCalculator.Calculate(snapshot,month) with{ManualContractOverride=null,ContractCount=1};
                Open("MonthlyStatement",new Grid(),actions,snapshot,summary,(Func<bool>)(()=>true));
                Click(Children<Button>(actions).Single(b=>AutomationProperties.GetName(b)=="اعتماد ضمان العقود"));
            });
            void TrustAction(string caption,bool full=false){
                main.Dispatcher.InvokeAsync(()=>{
                    var parent=app.Windows.OfType<ActionWindow>().Single(w=>w.IsVisible);
                    parent.UpdateLayout();
                    try{
                        Button ButtonNamed(string name)=>Children<Button>(parent).First(b=>AutomationProperties.GetName(b)==name);
                        if(full)Click(ButtonNamed("تحديد المستحق"));else Children<DataGrid>(parent).First().SelectedIndex=0;
                        Click(ButtonNamed(caption));
                    }finally{parent.Close();}
                },DispatcherPriority.Loaded);
                Open("TrustDetails",snapshot,A.PersonProfiles.Key(trust.Name),trust.Name,(Action<A.BackupSnapshot>)(_=>{}));
            }
            Shot("trust-delete","حذف قيد الأمانة",()=>TrustAction("حذف القيد"),title:"حذف قيد الأمانة؟");
            Shot("trust-pay","مراجعة صرف الأمانات",()=>TrustAction("مراجعة الصرف",true),title:"مراجعة صرف "+trust.Name);
            Shot("transfer-frozen","تعديل حساب الدفعات اللاحقة",()=>Open("TransferAccounts",snapshot,plan,entry,true),title:"تعديل الحساب للدفعات اللاحقة · الدفعة المفصولة محفوظة");
            var localEntry=new A.TransferEntry("deduction|تجريبي",month,"مديرية تجريبية",150000,1,0,
                new A.ExecutionAccount("جهة تجريبية","","الرافدين / فرع الانبار","","000000000123456"),A.TransferGroup.Anbar,"جهة تجريبية",false);
            Shot("beneficiary-letter","إنشاء كتاب لجهة التحويل",()=>Open("CreateBeneficiaryLetter",snapshot,plan,localEntry),title:"إنشاء كتاب لهذه الجهة");
            Shot("pinned","تخصيص كشوفي المثبتة",()=>Open("EditPins"));
            string[] settings={"النسخ الاحتياطي","المظهر والأرقام","البيانات على الحاسبة","قفل التطبيق","تحديث التطبيق","كل الإعدادات"};
            foreach(var (label,index) in settings.Select((label,index)=>(label,index))){
                Shot("settings-"+index,label,()=>Open("ShowQuickSettings",index==5?null:(object)index),title:label);
            }
            Shot("storage","تفصيل مساحة النسخة",()=>Open("ShowStorageBreakdown",BackupDetails.Read(store.Active!),main));
            Shot("release","تفاصيل تحديث محاسبي",()=>Open("ShowUpdate",new WindowsRelease(new Version(6,7,0),"بيانات توضيحية لمعاينة نافذة التحديث.",64000000,""),main));
            Shot("backup","النسخ الاحتياطي السريع",()=>Open("ShowQuickBackup",main,true));
            Shot("restore","استيراد نسخة",()=>Open("ShowQuickBackup",main,false));
            foreach(var upload in new[]{true,false}){
                string verb=upload?"رفع":"استيراد";
                Shot("wifi-"+(upload?"send":"receive"),verb+" نسخة عبر الواي فاي",()=>NetworkDialog("OpenWiFiBackup",upload));
                Field(main,"windowSyncing",false);
                Shot("cloud-"+(upload?"send":"receive"),verb+" نسخة عبر OneDrive",()=>NetworkDialog("OpenWorkspaceSync",upload),win=>{
                    Field(main,"windowSyncing",false);
                    Field(main,"cloudFailed",true);
                    Call("SetSyncStatus","تعذّر الاتصال بـ OneDrive.");
                    Call("DrawWorkspaceSync");
                });
                Field(main,"windowSyncing",false);
            }
            Shot("confirmation","رسالة التأكيد",()=>DeskMessage.Show(main,"هل تريد استيراد النسخة التجريبية؟","استيراد نسخة",MessageBoxButton.YesNo,MessageBoxImage.Question,MessageBoxResult.No));
        }
        File.WriteAllText(Path.Combine(output,"gallery.json"),JsonSerializer.Serialize(manifest));
        File.WriteAllLines(Path.Combine(output,"results.txt"),failures);
        main.Close();
        if(failures.Count!=0)throw new InvalidOperationException(string.Join(Environment.NewLine,failures));
    }
}
