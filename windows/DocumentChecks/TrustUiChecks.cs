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
            var state=Find<ComboBox>(canvas).Single(c=>AutomationProperties.GetName(c)=="حالة الصرف");
            for(int i=1;i<state.Items.Count;i++){
                state.SelectedIndex=i;
                Check(list.Items.Count==rows.Where(e=>A.SalaryTrust.Includes(A.SalaryTrust.Filters[i].Filter,e)).Select(e=>e.Name).Distinct().Count(),"filter "+i);
            }
            state.SelectedIndex=0;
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
            Console.WriteLine("PASS "+theme+" trust people, filters, months, selection, review, partial payments, no write");
        }
    }
}
