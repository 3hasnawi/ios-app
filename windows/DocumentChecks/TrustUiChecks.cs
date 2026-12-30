using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Media;

using AnbarPayroll;
using AnbarPayroll.Desktop;
using A=SalaryDesktop.Core;

static class TrustUiChecks
{
    static IEnumerable<T> Find<T>(DependencyObject node) where T:DependencyObject{
        if(node is T found)yield return found;
        for(int i=0;i<VisualTreeHelper.GetChildrenCount(node);i++)
            foreach(var child in Find<T>(VisualTreeHelper.GetChild(node,i)))yield return child;
    }
    static void Check(bool pass,string key){if(!pass)throw new Exception(key);}
    public static async Task Run(MainWindow main,Store store,Action<FrameworkElement,string> capture,Action show,Func<Task> ready){
        string[] names=["أحمد مثال سالم","باسم ناصر مثال","حسن مثال كريم","خالد مثال هادي","سامر نجم مثال","سيف مثال خليل","عبد الرحمن مثال علي","فارس مثال عمر","كريم مثال عباس","محمود مثال قاسم","نادر مثال فهد","وسام مثال حسن"];
        A.SalaryTrustEntry Entry(int index,int month,int status)=>new(Guid.NewGuid().ToString(),names[index],"","",2026,month,
            825000+index*24000+month*2000,"",month==11?"ملاحظة تجريبية":"",status==1?"صرف":status==2?"تدقيق":"",status==1,status==2,[]);
        var rows=Enumerable.Range(0,names.Length).Select(i=>Entry(i,12,i%4)).Concat(new[]{Entry(0,11,1),Entry(0,10,0),Entry(0,9,2),Entry(0,8,0),Entry(0,7,0)}).ToList();
        store.ImportTrust(new(2,rows,true),store.Active);
        store.PayTrustMonths(store.Snapshot(),A.PersonProfiles.Key(names[0]),new Dictionary<string,long>{{rows[0].Id,150000}});
        store.PayTrustMonths(store.Snapshot(),A.PersonProfiles.Key(names[3]),new Dictionary<string,long>{{rows[3].Id,350000}});
        rows=A.SalaryTrust.ReadFromBackup(store.Snapshot()).Entries.ToList();var revision=store.Active;
        foreach(var theme in new[]{"light","dark"}){
            new Appearance(Theme:theme).Apply();main.Width=1280;main.Height=800;
            show();await ready();await Task.Delay(700);main.UpdateLayout();
            var canvas=main.CanvasArea;
            var list=Find<DataGrid>(canvas).Single(g=>g.IsVisible);
            var query=Find<TextBox>(canvas).First(t=>AutomationProperties.GetName(t)=="بحث باسم المنتسب");
            Button ButtonOf(DependencyObject root,string title)=>Find<Button>(root).First(b=>AutomationProperties.GetName(b)==title);
            void Click(DependencyObject root,string title){
                var b=ButtonOf(root,title);Check(b.IsEnabled,title);
                b.RaiseEvent(new RoutedEventArgs(Button.ClickEvent,b));main.UpdateLayout();
            }
            var options=Find<Button>(canvas).Single(b=>b.ToolTip as string=="الكشوف والتصدير");
            options.RaiseEvent(new RoutedEventArgs(Button.ClickEvent,options));
            await Task.Delay(150);
            var exports=options.ContextMenu!;
            var choices=exports.Items.OfType<MenuItem>().ToArray();
            Check(exports.IsOpen && choices.Any(x=>x.Header as string=="تصدير كل الأمانات إلى Excel" && x.IsEnabled),"full export");
            var year=choices.Single(x=>x.Header as string=="تصدير سنة إلى Excel");
            exports.IsOpen=false;
            var pickTask=main.Dispatcher.InvokeAsync(()=>year.RaiseEvent(new RoutedEventArgs(MenuItem.ClickEvent,year)));
            await Task.Delay(300);
            var picker=main.OwnedWindows.OfType<Window>().Single(w=>w.IsVisible);
            try{
                var years=Find<ComboBox>(picker).Single(c=>AutomationProperties.GetName(c)=="سنة الأمانات");
                Check(years.Items.Count==1 && years.SelectedItem as string=="2026","year from ledger");
            }finally{picker.Close();}
            await pickTask;
            capture((FrameworkElement)main.Content,"trust-"+theme);
            Check(list.Items.Count==names.Length && !ButtonOf(canvas,"معاينة المحدد").IsEnabled,"people");
            var all=Find<CheckBox>(list).Single(c=>AutomationProperties.GetName(c)=="تحديد كل الصفوف");
            all.IsChecked=true;all.RaiseEvent(new RoutedEventArgs(CheckBox.ClickEvent,all));
            Check(list.SelectedItems.Count==names.Length && ButtonOf(canvas,"معاينة المحدد").IsEnabled,"select all");
            query.Text="خالد";Check(list.Items.Count==1 && list.SelectedItems.Count==0,"search resets selection");
            Click(canvas,"مسح البحث");
            var filter=Find<ComboBox>(canvas).Single(c=>AutomationProperties.GetName(c)=="الشهر");
            filter.SelectedIndex=2;Check(list.Items.Count==1,"month filter");
            filter.SelectedIndex=0;
            var states=Find<System.Windows.Controls.Primitives.ToggleButton>(canvas)
                .Where(b=>b.Parent is StackPanel panel && AutomationProperties.GetName(panel)=="حالة الصرف").ToArray();
            Check(states.Select(b=>b.Content).SequenceEqual(new[]{"مصروف","غير مصروف","مصروف جزئياً"}),"three statuses");
            void Toggle(int i){
                states[i].RaiseEvent(new RoutedEventArgs(Button.ClickEvent,states[i]));main.UpdateLayout();
            }
            for(int i=0;i<states.Length;i++){
                Toggle(i);
                Check(list.Items.Count==new[]{3,4,2}[i] && states.Count(b=>b.IsChecked==true)==1,"filter "+i);
            }
            query.Text="أحمد";filter.SelectedIndex=2;Check(list.Items.Count==0,"partial outside month");
            Toggle(0);Check(list.Items.Count==1,"paid month");
            Toggle(0);Check(filter.SelectedIndex==2 && query.Text=="أحمد" && states.All(b=>b.IsChecked==false),"toggle keeps scope");
            filter.SelectedIndex=0;query.Clear();Check(list.Items.Count==names.Length,"review restored");
            main.Width=960;await Task.Delay(200);capture((FrameworkElement)main.Content,"trust-small-"+theme);
            main.Width=1280;await Task.Delay(150);
            query.Text="أحمد";list.SelectedIndex=0;main.UpdateLayout();
            var open=main.Dispatcher.InvokeAsync(()=>Click(list,"خيارات الصف"));
            await Task.Delay(230);
            var menu=PresentationSource.CurrentSources.Cast<PresentationSource>().Select(x=>x.RootVisual).Where(x=>x!=null)
                .SelectMany(x=>Find<ContextMenu>(x!)).FirstOrDefault(m=>m.IsOpen);
            await open;
            if(menu==null)throw new Exception("Missing trust options");
            var action=menu.Items.OfType<MenuItem>().Single();
            menu.IsOpen=false;
            var task=main.Dispatcher.InvokeAsync(()=>action.RaiseEvent(new RoutedEventArgs(MenuItem.ClickEvent,action)));
            await Task.Delay(400);
            var dialog=main.OwnedWindows.OfType<ActionWindow>().Single(w=>w.IsVisible);
            try{
                dialog.UpdateLayout();
                var grid=Find<DataGrid>(dialog).First();
                Check(grid.Items.Count==6,"all months");
                foreach(var i in new[]{0,1}){
                    var protectedRow=(DataGridRow)grid.ItemContainerGenerator.ContainerFromIndex(i);
                    Click(protectedRow,"خيارات الصف");await Task.Delay(180);
                    var paidMenu=PresentationSource.CurrentSources.Cast<PresentationSource>()
                        .Where(x=>x.RootVisual!=null).SelectMany(x=>Find<ContextMenu>(x.RootVisual!)).Single(m=>m.IsOpen);
                    var actions=paidMenu.Items.OfType<MenuItem>().ToArray();
                    Check(actions.Single(x=>x.Header as string=="حذف القيد").IsEnabled==false &&
                        actions.Single(x=>x.Header as string=="إلغاء حركة صرف").IsEnabled,"paid row deletion must be blocked");
                    paidMenu.IsOpen=false;
                }
                Check(store.Active==revision,"protected menus did not modify ledger");
                Console.WriteLine("PASS "+theme+" paid and partially paid trust rows block deletion and offer cancellation");
                // Try a historical row through its real menu. Cancelling the final review must leave the revision intact.
                var historic=(DataGridRow)grid.ItemContainerGenerator.ContainerFromIndex(2);
                Click(historic,"خيارات الصف");
                await Task.Delay(180);
                var optionsMenu=PresentationSource.CurrentSources.Cast<PresentationSource>()
                    .Where(x=>x.RootVisual!=null).SelectMany(x=>Find<ContextMenu>(x.RootVisual!)).Single(m=>m.IsOpen);
                var correct=optionsMenu.Items.OfType<MenuItem>().Single(m=>m.Header as string=="تصحيح شهر الاستحقاق");
                optionsMenu.IsOpen=false;
                var correction=main.Dispatcher.InvokeAsync(()=>correct.RaiseEvent(new RoutedEventArgs(MenuItem.ClickEvent,correct)));
                async Task<Window> Child(string title){
                    for(int i=0;i<50;i++){
                        await Task.Delay(60);
                        if(dialog.OwnedWindows.OfType<Window>().FirstOrDefault(w=>w.IsVisible && w.Title==title) is {} child){
                            child.UpdateLayout();return child;
                        }
                    }
                    throw new Exception("Missing dialog "+title);
                }
                var choose=await Child("تصحيح شهر الاستحقاق");
                var targets=Find<ComboBox>(choose).Single();
                Check(targets.Items.Count==7 && targets.SelectedIndex==0,"skip all occupied and payroll months");
                targets.SelectedIndex=6;
                capture(choose,"correct-month-"+theme);
                var reviewTask=main.Dispatcher.InvokeAsync(()=>Click(choose,"مراجعة"));
                var confirmation=await Child("مراجعة تصحيح شهر الاستحقاق");
                capture(confirmation,"confirm-month-"+theme);
                Click(confirmation,"إلغاء");
                await reviewTask;await correction;
                Check(store.Active==revision,"cancelled correction left ledger intact");
                if(theme=="dark"){
                    var before=A.SalaryTrust.ReadFromBackup(store.Snapshot());
                    var source=before.Entries.Single(e=>e.Name==names[0] && e.Month==10);
                    var expected=before with{Entries=before.Entries.Select(e=>e.Id==source.Id?e with{Month=6}:e).ToArray()};
                    var save=main.Dispatcher.InvokeAsync(()=>correct.RaiseEvent(new RoutedEventArgs(MenuItem.ClickEvent,correct)));
                    choose=await Child("تصحيح شهر الاستحقاق");
                    Find<ComboBox>(choose).Single().SelectedIndex=6;
                    var next=main.Dispatcher.InvokeAsync(()=>Click(choose,"مراجعة"));
                    confirmation=await Child("مراجعة تصحيح شهر الاستحقاق");
                    Click(confirmation,"تأكيد التصحيح");
                    await next;await save;
                    for(int i=0;i<200 && !dialog.IsEnabled;i++)await Task.Delay(60);
                    dialog.UpdateLayout();
                    Check(dialog.IsEnabled && store.Active!=revision &&
                        A.SalaryTrust.Encode(expected).SequenceEqual(A.SalaryTrust.Encode(A.SalaryTrust.ReadFromBackup(store.Snapshot()))),
                        "confirm saves exactly one month");
                    revision=store.Active;
                    grid=Find<DataGrid>(dialog).First();
                    Check(grid.Items.Count==6 && Find<TextBlock>(grid).Any(t=>t.Text==A.SalaryTrust.MonthLabel(2026,6)),
                        "corrected month visible without reopening");
                    Console.WriteLine("PASS confirmed month correction through UI and refreshed person detail");
                }
                grid.SelectAll();
                Check(!ButtonOf(dialog,"مراجعة الصرف").IsEnabled,"no duplicate or pending payment");
                Click(dialog,"تحديد المستحق");dialog.UpdateLayout();
                Check(grid.SelectedItems.Count==4 && ButtonOf(dialog,"مراجعة الصرف").IsEnabled,"only payable");
                capture(dialog,"months-"+theme);
                Click(dialog,"صرف جزئي");dialog.UpdateLayout();await Task.Delay(200);
                var inputs=Find<TextBox>(grid).Where(t=>t.IsEnabled && t.IsVisible).ToArray();
                Check(inputs.Length==4,"only confirmed outstanding months accept payment");
                var input=inputs[0];
                input.Text="9000000";Check(!ButtonOf(dialog,"مراجعة الصرف").IsEnabled,"overpayment");
                input.Text="٢٥٬٠٠٠";Check(ButtonOf(dialog,"مراجعة الصرف").IsEnabled,"partial");
                capture(dialog,"partial-"+theme);
            }finally{dialog.Close();}
            await task;Check(store.Active==revision,"view wrote to ledger");
            Console.WriteLine("PASS "+theme+" trust people, filters, months, correction review and cancel, selection, partial payments, no unintended writes");
        }
    }
}
