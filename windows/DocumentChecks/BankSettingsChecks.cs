using System.IO;
using System.Reflection;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Media;
using AnbarPayroll;
using AnbarPayroll.Desktop;
using A=SalaryDesktop.Core;

internal static class BankSettingsChecks
{
    static IEnumerable<T> Controls<T>(DependencyObject node) where T:DependencyObject{
        if(node is T item)yield return item;
        for(int i=0;i<VisualTreeHelper.GetChildrenCount(node);i++)
            foreach(var child in Controls<T>(VisualTreeHelper.GetChild(node,i)))yield return child;
    }
    static void Require(bool valid,string reason){if(!valid)throw new InvalidDataException(reason);}
    static string Name(DependencyObject element)=>AutomationProperties.GetName(element);
    static void Click(DependencyObject root,string title){
        var button=Controls<Button>(root).First(x=>x.IsVisible && Name(x)==title);
        Require(button.IsEnabled,title);
        button.RaiseEvent(new RoutedEventArgs(Button.ClickEvent,button));
    }
    public static async Task Run(MainWindow main,Store store,Action<FrameworkElement,string> capture)
    {
        var keyFolder=Directory.CreateTempSubdirectory("upload-key-");
        try{
            var key=MainWindow.UploadSessionKey(keyFolder.FullName);
            var saved=File.ReadAllBytes(Path.Combine(keyFolder.FullName,"upload-key.dpapi"));
            Require(key.Length==32 && !saved.SequenceEqual(key) && key.SequenceEqual(MainWindow.UploadSessionKey(keyFolder.FullName)),
                "upload key not protected or cannot be reloaded");
            Console.WriteLine("PASS Windows protected upload key persists across retries");
        }finally{keyFolder.Delete(true);}
        const BindingFlags flags=BindingFlags.Instance|BindingFlags.NonPublic;
        var month=store.Snapshot().Months.Single(x=>x.EmployeeCount>0).Name;
        A.BankSummary Summary()=>A.BankStatementCalculator.Calculate(store.Snapshot(month),month);
        var original=Summary();
        async Task OpenBank(){
            typeof(MainWindow).GetMethod("ShowPage",flags)!.Invoke(main,["كشف البنك",null,true]);
            await (Task)typeof(MainWindow).GetField("bankLoad",flags)!.GetValue(main)!;
            await Task.Delay(300);main.UpdateLayout();
        }
        async Task<ActionWindow> OpenSettings(){
            _=main.Dispatcher.InvokeAsync(()=>Click(main.CanvasArea,"إعدادات الكشف"));
            for(int i=0;i<60;i++){
                await Task.Delay(60);
                if(main.OwnedWindows.OfType<ActionWindow>().FirstOrDefault(x=>x.IsVisible) is {} dialog){
                    await Task.Delay(320);dialog.UpdateLayout();return dialog;
                }
            }
            throw new TimeoutException("Missing bank settings");
        }
        foreach(var mode in new[]{"light","dark"}){
            new Appearance(Theme:mode).Apply();
            await OpenBank();
            var before=store.Active;
            var win=await OpenSettings();
            TextBox Field(string name,int n=0)=>Controls<TextBox>(win).Where(x=>Name(x)==name).ElementAt(n);
            async Task Tap(string name){Click(win,name);await Task.Delay(120);win.UpdateLayout();}
            try{
                Require(Field("التوقيع الأول").IsVisible,"signer fields");
                if(mode=="light"){
                    Field("اسم الجهة الدافعة").Text="دائرة تجريبية";
                    Field("التوقيع الأول").Text="صفة تجريبية\nاسم تجريبي\nمنصب تجريبي";
                    Field("التوقيع الثاني").Text="العضو الثاني\nاسم تجريبي\nالحسابات";
                    Field("التوقيع الثالث").Text="العضو الثالث\nاسم تجريبي\nالتدقيق";
                }
                win.UpdateLayout();
                capture((FrameworkElement)VisualTreeHelper.GetChild(win,0),"payer-"+mode);
                await Tap("المبالغ المضافة");
                var leave=Field("الإجازات المتراكمة");
                var oldLeave=leave.Text;
                leave.Text="12.5";
                await Tap("حفظ");
                Require(win.IsVisible && store.Active==before,"fractional leave saved or window closed");
                Require(Controls<TextBlock>(win).Any(x=>x.IsVisible && x.Text.Contains("دون كسور")),"missing warning");
                leave.Text=oldLeave;
                Require(!Controls<TextBlock>(win).Any(x=>x.IsVisible && x.Text.Contains("دون كسور")),"stale warning");
                Require(!Controls<TextBox>(win).Any(x=>Name(x)=="القائمة المفردة"),"fixed single list still exists");
                if(mode=="light"){
                    await Tap("إضافة مبلغ");
                    Field("عنوان البند").Text="أجور نقل";Field("التصنيف (اختياري)").Text="خدمات";
                    Field("المبلغ بالدينار").Text="١٢٬٥٠٠";
                    await Tap("إضافة مبلغ");
                    Field("عنوان البند",1).Text="أجور إضافية";Field("المبلغ بالدينار",1).Text="500";
                }
                Require(Field("عنوان البند",1).Text=="أجور إضافية","two rows");
                await Tap("الحساب والتواقيع");
                Require(Field("التوقيع الأول").Text.ReplaceLineEndings("\n").Contains("اسم تجريبي"),"signature lost on tab change");
                await Tap("المبالغ المضافة");
                Require(Field("عنوان البند").Text=="أجور نقل","amount tab lost fields");
                capture((FrameworkElement)VisualTreeHelper.GetChild(win,0),"items-"+mode);
                await Tap("إضافة مبلغ");
                Require(Controls<TextBox>(win).Count(x=>Name(x)=="عنوان البند")==3,"missing third line");
                var remove=Controls<Button>(win).Last(x=>Name(x)=="حذف البند");
                remove.RaiseEvent(new RoutedEventArgs(Button.ClickEvent,remove));
                Require(Controls<TextBox>(win).Count(x=>Name(x)=="عنوان البند")==2,"row not removed");
                if(mode=="dark"){
                    Field("المبلغ بالدينار").Text="0";await Tap("حفظ");
                    Require(win.IsVisible && store.Active==before,"zero saved");
                    Field("المبلغ بالدينار").Text="850";
                    Click(win,"إلغاء");
                }else Click(win,"حفظ");
            }finally{if(win.IsVisible)win.Close();}
            for(int i=0;i<150 && mode=="light" && store.Active==before;i++)await Task.Delay(100);
            await Task.Delay(450);
            if(mode=="dark")Require(store.Active==before,"cancel changed revision");
            var now=Summary();
            var savedSource=store.Snapshot(month);
            var bank=A.GroupLetterSettingsReader.BankCommittee(savedSource)!;
            // Exercise the same capture routine the approval button uses. A
            // failed second group must never reach the warnings confirmation.
            var captureApproval=typeof(MainWindow).GetMethod("CaptureApproval",flags)!;
            var books=Activator.CreateInstance(captureApproval.GetParameters()[5].ParameterType);
            var coverage=new BookCoverage();
            coverage.Warnings.Add("تنبيه عادي");
            var stamp=store.Active;
            object? Capture(string bic){
                var a=new A.ExecutionAccount("المجموعة الأولى","IQ07RAFB123000000000002","الرافدين / فرع آخر","RAFBIQBA",null);
                var b=new A.ExecutionAccount("المجموعة الثانية","IQ96RDBA123000000000001","مصرف الرشيد",bic,null);
                var plan=new A.TransferSnapshot(month,"دافع تجريبي","IQ34RAFB123000000000001",[
                    new("a",month,a.Entity,25000,1,0,a,A.TransferGroup.Rafidain,null,false),
                    new("b",month,b.Entity,25000,1,0,b,A.TransferGroup.OtherBanks,null,false)],[]);
                var payroll=savedSource with{Employees=[new A.Employee(month,"اسم تجريبي","شرطي","مركز",1000,null,
                    System.Text.Json.JsonSerializer.SerializeToUtf8Bytes(new Dictionary<string,string>{{"طريقة الدفع","بطاقة"}}),null)]};
                return captureApproval.Invoke(main,[payroll,plan,null,now,coverage,books]);
            }
            try{Capture("RAFBIQBA123");throw new InvalidDataException("conflict became an overridable warning");}
            catch(TargetInvocationException e) when(e.InnerException is InvalidDataException reason &&
                reason.Message.Contains("المجموعة الثانية") && reason.Message.Contains("SWIFT")){}
            try{Capture("RDBAIQBA123");throw new Exception("ordinary warning accepted");}
            catch(TargetInvocationException e) when(e.InnerException is InvalidDataException reason && reason.Message.Contains("تنبيه عادي")){}
            coverage.Warnings.Clear();
            var valid=(MonthlyApproval)Capture("RDBAIQBA123")!;
            Require(store.Active==stamp && valid.Files.Count(f=>f.Ext=="csv")==2 && valid.Files.Count(f=>f.Ext=="pdf")==2,
                "capture must retain files for both complete groups");
            Console.WriteLine("PASS "+mode+" capture blocks non-cash warnings and retains CSV and PDF for two valid groups");
            foreach(var kind in new[]{"rafidain_group","other_banks_group","contracts","treasury_guarantee","refund","custom"}){
                var template=new A.LetterTemplate{Title="تجربة",FirstSigner="يدوي",SecondSigner="ثان",ThirdSigner="ثالث"};
                var editor=new LetterWindow(template,kind,savedSource,false,_=>{},_=>[],month);
                try{
                    var fields=(Dictionary<string,TextBox>)typeof(LetterWindow).GetField("fields",flags)!.GetValue(editor)!;
                    var boxes=new[]{fields["first"],fields["second"],fields["third"]};
                    var expected=kind=="custom"?new[]{"يدوي","ثان","ثالث"}:new[]{bank.First,bank.Second,bank.Third};
                    Require(boxes.All(b=>b.IsReadOnly==(kind!="custom")) &&
                        boxes.Select(b=>b.Text.ReplaceLineEndings("\n")).SequenceEqual(expected),"signer policy "+kind);
                    Require(!fields["body"].IsReadOnly && !fields["committeeDate"].IsReadOnly,"other fields still editable");
                }finally{editor.Close();}
            }
            Console.WriteLine("PASS "+mode+" only custom drafts allow manual signatures in the WPF editor");
            Require(now.Additions.Count==2 && now.BankTotal==original.BankTotal+13000,"incorrect saved total");
            await OpenBank();
            capture((FrameworkElement)main.Content,"bank-"+mode);
            Console.WriteLine("PASS "+mode+" tabs, custom items, bank signature, Arabic amount, save or cancel and reopen");
        }
    }
}
