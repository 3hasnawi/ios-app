using System.IO;
using System.Numerics;
using System.Reflection;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Media;
using AnbarPayroll;
using AnbarPayroll.Desktop;

internal static class RefundChecks
{
    static string Iban(string code,int n){
        string bban=code+n.ToString("D15");
        string digits=string.Concat((bban+"IQ00").Select(c=>char.IsAsciiLetter(c)?(c-'A'+10).ToString():c.ToString()));
        return "IQ"+(98-(int)(BigInteger.Parse(digits)%97)).ToString("D2")+bban;
    }
    static IEnumerable<T> Children<T>(DependencyObject node) where T:DependencyObject{
        if(node is T match)yield return match;
        for(int i=0;i<VisualTreeHelper.GetChildrenCount(node);i++)
            foreach(var child in Children<T>(VisualTreeHelper.GetChild(node,i)))yield return child;
    }
    static void Require(bool condition,string message){if(!condition)throw new InvalidDataException(message);}
    public static async Task Run(MainWindow main,Store store,Action<FrameworkElement,string> capture)
    {
        const BindingFlags flags=BindingFlags.NonPublic|BindingFlags.Instance;
        async Task Register(){
            typeof(MainWindow).GetMethod("ShowPage",flags)!.Invoke(main,["إعادة المبالغ",null,true]);
            await (Task)typeof(MainWindow).GetField("workPageLoad",flags)!.GetValue(main)!;
            await Task.Delay(330);main.UpdateLayout();
        }
        static string Name(DependencyObject b)=>AutomationProperties.GetName(b);
        static void Click(Button b)=>b.RaiseEvent(new RoutedEventArgs(Button.ClickEvent,b));
        Button[] Cards()=>Children<Button>(main.CanvasArea).Where(b=>AutomationProperties.GetAutomationId(b).StartsWith("RefundBatch-")).ToArray();
        static Button Action(DependencyObject node,string label)=>Children<Button>(node).First(b=>Name(b)==label);
        static void OneRow(Window win,params string[] captions){
            win.UpdateLayout();
            var buttons=captions.Select(n=>Action(win,n)).ToArray();
            var positions=buttons.Select(b=>b.TranslatePoint(new Point(b.ActualWidth/2,b.ActualHeight/2),win)).ToArray();
            Require(positions.Max(p=>p.Y)-positions.Min(p=>p.Y)<3 &&
                buttons.Select((b,i)=>b.IsVisible && b.ActualWidth>35 && positions[i].X>=b.ActualWidth/2-1 &&
                    positions[i].X+b.ActualWidth/2<=win.ActualWidth+1).All(x=>x),"Action row "+string.Join(" ",buttons.Select((b,i)=>Name(b)+" "+positions[i]+" width "+b.ActualWidth)));
        }
        static async Task Preview(Window owner,Button button,Func<ReportWindow,Task>? verify=null){
            _=owner.Dispatcher.InvokeAsync(()=>Click(button));
            ReportWindow? viewer=null;
            for(int i=0;i<200 && viewer==null;i++){
                await Task.Delay(60);
                viewer=owner.OwnedWindows.OfType<ReportWindow>().FirstOrDefault(w=>w.IsVisible);
            }
            if(viewer==null)throw new InvalidDataException("Preview did not open "+Name(button));
            try{
                if(!await viewer.Ready.WaitAsync(TimeSpan.FromSeconds(30)))
                    throw new InvalidDataException("Preview failed "+Name(button)+" "+string.Join(" ",Children<TextBlock>(viewer).Where(t=>t.IsVisible).Select(t=>t.Text)));
                if(verify!=null)await verify(viewer);
            }
            finally{viewer.Close();}
            await Task.Delay(120);
            Console.WriteLine("PASS preview "+Name(button));
        }
        var root=(FrameworkElement)main.Content;
        await Register();
        Require(Cards().Length==0 && Action(main,"مسودة جديدة").IsVisible && Action(main,"استرجاع CSV").IsVisible,"Empty register");
        capture(root,"empty-light");
        new Appearance(Theme:"dark").Apply();await Register();capture(root,"empty-dark");
        var first=new RefundPayee("منتسب تجريبي أول","موظف","قسم تجريبي","تشرين الثاني 2026",Iban("RAFB",1),"الرافدين","RAFBIQBA111",125000);
        var second=first with{Name="منتسب تجريبي ثان",Workplace="WORKPLACE42",Iban=Iban("RDBA",2),Bic="RDBAIQBA101",Bank="مصرف الرشيد",Amount=75000};
        RefundBatch Batch(string source,int year,int month,int day,params RefundPayee[] people)=>new(
            Guid.NewGuid().ToString().ToUpperInvariant(),source,new DateOnly(year,month,day),"قسم الحسابات التجريبي",Iban("RAFB",30),people.ToList());
        var latest=Batch("إعادة استقطاعات شهر تشرين الثاني",2026,12,14,first,second);
        var draft=Batch("تسوية الفروقات",2026,12,14,first) with{ArchiveId="draft",Id=latest.Id};
        foreach(var row in new[]{latest,Batch("إعادة مبالغ مكررة",2026,11,26,first),Batch("فروقات الرواتب",2026,11,5,first),
            Batch("تسوية دفعة سابقة",2025,12,15,first),draft})
            store.SaveRefund(row,store.Active,asDraft:row==draft);
        var revision=store.Active;
        foreach(var mode in new[]{"light","dark"}){
            new Appearance(Theme:mode).Apply();
            await Register();
            Require(Cards().Length==5 && AutomationProperties.GetAutomationId(Cards()[0])=="RefundBatch-draft","Draft order");
            Require(!Children<Button>(main.CanvasArea).Any(b=>Name(b)=="مسودة جديدة"),"Second draft allowed");
            capture(root,"register-"+mode);
            var search=Children<TextBox>(main.CanvasArea).Single(t=>Name(t)=="بحث بالمصدر أو المستفيد أو التاريخ");
            foreach(var q in new[]{"١٤/١٢/٢٠٢٦","٢٠٢٦-١٢-١٤","تشرين الثاني 2026","دفعة سابقة","200,000","تجريبي ثان"}){
                search.Text=q;main.UpdateLayout();
                Require(Cards().Length==(q=="تشرين الثاني 2026"?2:q.Contains('١')?2:1),"Search "+q+" returned "+Cards().Length);
            }
            capture(root,"beneficiary-"+mode);
            if(mode=="light")await Preview(main,Action(main,"معاينة الدفعات الظاهرة وطباعتها"));
            Click(Cards().Single());await Task.Delay(480);
            var win=main.OwnedWindows.OfType<ActionWindow>().Single(w=>w.IsVisible);
            var edge=(FrameworkElement)win.Template.FindName("FlyoutEdge",win);
            var tabs=Children<TabControl>(win).Single();
            Require(tabs.Items.Count==3 && tabs.SelectedIndex==0,"Tabs");
            Require(Children<DataGrid>(win).Single(g=>g.IsVisible).Items.Count==2,"Missing bank");
            capture(edge,"banks-"+mode);
            tabs.SelectedIndex=1;await Task.Delay(150);
            var roster=Children<DataGrid>(win).Single(t=>Name(t)=="منتسبو الدفعة");
            var filter=Children<TextBox>(win).Single(t=>Name(t)=="بحث بالاسم أو الآيبان");
            Require(roster.Items.Count==2,"Roster");
            string[] commands=["إضافة منتسب","معاينة الكشف وطباعته","تصدير قائمة المنتسبين إلى Excel"];
            capture(edge,"statement-"+mode);OneRow(win,commands);
            double width=win.Width,height=win.Height;
            win.Width=750;win.Height=680;await Task.Delay(170);
            capture(edge,"small-"+mode);OneRow(win,commands);
            win.Width=width;win.Height=height;await Task.Delay(170);
            Require(roster.Columns.Sum(c=>c.ActualWidth)>roster.ActualWidth*.9,"Roster column widths");
            Require(Children<Button>(roster).Any(b=>Equals(b.Tag,"EditPayee") && b.ActualWidth>30),"Missing row actions");
            filter.Text=second.Iban;
            Require(roster.Items.Count==1 && Action(win,"تصدير قائمة المنتسبين إلى Excel").IsEnabled,"Roster filter");
            capture(edge,"roster-filter-"+mode);
            await Preview(win,Action(win,"معاينة الكشف وطباعته"),async preview=>{
                var option=Children<CheckBox>(preview).Single(c=>Equals(c.Content,"محل العمل بدل المصرف"));
                var web=Children<Microsoft.Web.WebView2.Wpf.WebView2>(preview).Single();
                var save=Action(preview,"حفظ Excel");
                async Task CheckColumn(bool workplace){
                    for(int i=0;i<300 && !option.IsEnabled;i++)await Task.Delay(50);
                    Require(option.IsVisible && option.IsEnabled && option.IsChecked==workplace && save.IsEnabled &&
                        web.IsVisible,"Refund column toolbar");
                    using var doc=UglyToad.PdfPig.PdfDocument.Open(new Uri(web.CoreWebView2.Source).LocalPath);
                    var page=doc.GetPage(1);
                    var text=string.Concat(page.Letters.Select(l=>l.Value));
                    Require(doc.NumberOfPages==1 && page.Height>page.Width && text.Contains(first.Iban) &&
                        text.Contains(second.Iban) && text.Contains("200,000") && text.Contains(second.Workplace)==workplace,
                        "Incorrect refund preview column or filtered rows");
                }
                await CheckColumn(false);
                foreach(bool workplace in new[]{true,false}){
                    option.IsChecked=workplace;
                    option.RaiseEvent(new RoutedEventArgs(CheckBox.ClickEvent,option));
                    await CheckColumn(workplace);
                    capture((FrameworkElement)option.Parent,"preview-"+(workplace?"workplace-":"bank-")+mode);
                }
            });
            tabs.SelectedIndex=2;await Task.Delay(150);
            Require(Children<Button>(win).Count(b=>Name(b).StartsWith("تصدير CSV"))==2 &&
                    Children<Button>(win).Count(b=>Name(b).StartsWith("معاينة كتاب إعادة مبالغ"))==2,"Missing files");
            OneRow(win,"إضافة منتسب","تصدير جميع الملفات");
            capture(edge,"documents-"+mode);
            if(mode=="light")foreach(var letter in Children<Button>(win).Where(b=>Name(b).StartsWith("معاينة كتاب إعادة مبالغ")).ToArray())
                await Preview(win,letter);
            var picker=Children<ComboBox>(win).Single(t=>Name(t)=="الدفعات المحفوظة");
            picker.SelectedIndex=1;await Task.Delay(100);
            Require(win.Title.Contains("2026/11/26"),"Saved batch picker");
            win.Close();main.UpdateLayout();
            Require(search.Text=="تجريبي ثان" && Cards().Length==1,"Search state lost");
            search.Clear();main.UpdateLayout();
            main.Width=830;main.Height=580;await Task.Delay(220);capture(root,"compact-"+mode);
            main.Width=1280;main.Height=800;await Task.Delay(220);
            Click(Cards()[0]);await Task.Delay(430);
            win=main.OwnedWindows.OfType<ActionWindow>().Single(w=>w.IsVisible);
            edge=(FrameworkElement)win.Template.FindName("FlyoutEdge",win);
            Require(Children<ComboBox>(win).Single(t=>Name(t)=="شهر رواتب الإضافة").SelectedItem?.ToString()==first.Month,"Refund date changed payroll month");
            capture(edge,"draft-"+mode);
            Children<TabControl>(win).Single().SelectedIndex=1;await Task.Delay(150);
            win.Width=750;await Task.Delay(180);
            OneRow(win,[..commands,"حفظ وفتح ملفات الدفعة"]);
            capture(edge,"draft-statement-"+mode);
            win.Width=width;await Task.Delay(180);
            Require(store.Active==revision,"Read-only navigation wrote data");
            if(mode=="dark"){
                var edit=Children<Button>(win).Single(b=>Equals(b.Tag,"EditPayee"));
                _=win.Dispatcher.InvokeAsync(()=>Click(edit));
                await Task.Delay(300);
                var editor=win.OwnedWindows.OfType<ActionWindow>().Single(w=>w.IsVisible);
                Children<TextBox>(editor).Single(t=>Name(t)=="المبلغ بالدينار").Text="145000";
                Click(Action(editor,"حفظ"));
                for(int i=0;i<200 && store.Active==revision;i++)await Task.Delay(60);
                for(int i=0;i<200 && !win.IsEnabled;i++)await Task.Delay(60);
                await Task.Delay(220);win.UpdateLayout();
                Require(store.Refunds(draftOnly:true).Single().People.Single().Amount==145000,"Draft edit");
                Click(Action(win,"حفظ وفتح ملفات الدفعة"));
                for(int i=0;i<200 && win.IsVisible && !win.IsEnabled;i++)await Task.Delay(60);
                await Task.Delay(350);win.UpdateLayout();
                var final=store.Refunds();
                Require(final.Count==5 && final.All(r=>r.ArchiveId!="draft") &&
                    final.Single(r=>r.Id==latest.Id).People.Count==2,"Finalizing draft damaged saved batch");
                Require(Children<TabControl>(win).Single().SelectedIndex==2,"Files did not open");
            }
            win.Close();
            Console.WriteLine("PASS refund UI "+mode+" register, search, banks, people, documents, draft and payroll month");
        }
        foreach(var mode in new[]{"dark","light"}){
            new Appearance(Theme:mode).Apply();await Register();
            Require(Cards().Length==5 && Action(main,"مسودة جديدة").IsVisible,"Missing saved register");
            capture(root,"saved-"+mode);
            Click(Cards()[0]);await Task.Delay(430);
            var win=main.OwnedWindows.OfType<ActionWindow>().Single(w=>w.IsVisible);
            var tabs=Children<TabControl>(win).Single();
            for(int tab=0;tab<tabs.Items.Count;tab++){
                tabs.SelectedIndex=tab;await Task.Delay(180);
                Require(!Children<Button>(win).Any(b=>Name(b)=="مسودة جديدة"),"Draft creation inside batch tab "+tab);
                Require(Action(win,"إضافة منتسب").IsVisible && Action(win,"تعديل الدفعة").IsVisible,"Missing batch actions");
                if(tab==1)OneRow(win,"إضافة منتسب","معاينة الكشف وطباعته","تصدير قائمة المنتسبين إلى Excel");
            }
            win.Close();
        }
        Console.WriteLine("PASS draft promotion and original archived batch retained");
    }
}
