using System.IO;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Automation;
using System.Windows.Input;
using A=SalaryDesktop.Core;

namespace AnbarPayroll.Desktop;

public partial class MainWindow
{
    static Grid ContractSearchField(TextBox search)
    {
        const string prompt="بحث باسم المنتسب";
        var box=new Grid{Width=220,Margin=new Thickness(4,3,4,3),VerticalAlignment=VerticalAlignment.Center};
        search.Padding=new Thickness(8,4,34,4);
        search.ToolTip="ابحث في الشهر الحالي، ثم انقر مرتين على الاسم لفتح الكشف";
        AutomationProperties.SetName(search,prompt);
        var icon=Glyph(FluentIcons.Search);
        icon.HorizontalAlignment=HorizontalAlignment.Right;icon.Margin=new Thickness(0,0,8,0);
        icon.IsHitTestVisible=false;
        var hint=Text(prompt,14);hint.Margin=new Thickness(6,0,34,0);
        hint.HorizontalAlignment=HorizontalAlignment.Right;hint.VerticalAlignment=VerticalAlignment.Center;
        hint.SetResourceReference(TextBlock.ForegroundProperty,"DeskDim");hint.IsHitTestVisible=false;
        box.Children.Add(search);box.Children.Add(icon);box.Children.Add(hint);
        search.TextChanged+=(_,_)=>hint.Visibility=search.Text.Length==0?Visibility.Visible:Visibility.Collapsed;
        return box;
    }

    internal static void BindContractRows(DataGrid table,TextBox search,Action<string> show)
    {
        // تطبيع الاسم للبحث فقط. يبقى الصف الأصلي مرجع الكشف والأرقام المعروضة.
        var keys=table.ItemsSource.Cast<string[]>().ToDictionary(row=>row,row=>Arabic.Match(row[2]));
        void Open(string[] row){if(!string.IsNullOrWhiteSpace(row[2]))show(row[2].Trim());}
        search.TextChanged+=(_,_)=>{
            var term=Arabic.Match(search.Text);
            table.Items.Filter=term.Length==0?null:item=>item is string[] row && keys[row].Contains(term,StringComparison.Ordinal);
            table.SelectedIndex=table.Items.Count==1?0:-1;
            if(table.Items.Count>0)table.ScrollIntoView(table.Items[0]);
        };
        search.PreviewKeyDown+=(_,e)=>{
            if(e.Key==Key.Escape && search.Text.Length>0){search.Clear();e.Handled=true;}
            else if(e.Key==Key.Enter && !e.IsRepeat && table.Items.Count==1 && table.Items[0] is string[] row){
                e.Handled=true;Open(row);
            }
        };
        table.Columns[2].CellStyle=new Style(typeof(DataGridCell),table.CellStyle??table.TryFindResource(typeof(DataGridCell)) as Style){
            Setters={new Setter(FrameworkElement.CursorProperty,Cursors.Hand),new Setter(FrameworkElement.ToolTipProperty,"انقر مرتين لفتح كشف التسديدات")}};
        table.MouseDoubleClick+=(_,e)=>{
            if(e.ChangedButton!=MouseButton.Left)return;
            for(var hit=e.OriginalSource as DependencyObject;hit!=null && hit!=table;hit=ElementTree.Parent(hit)){
                if(hit is not DataGridCell cell)continue;
                if(cell.Column==table.Columns[2] && cell.DataContext is string[] row){e.Handled=true;Open(row);}
                break;
            }
        };
        GridEnter.OnSelectedRow<string[]>(table,Open);
        var menu=new ContextMenu{FlowDirection=FlowDirection.RightToLeft};
        table.ContextMenu=menu;
        table.ContextMenuOpening+=(_,e)=>{
            menu.Items.Clear();
            var hit=e.OriginalSource as DependencyObject;
            var row=e.CursorLeft<0?table.SelectedItem as string[]:
                hit!=null && ItemsControl.ContainerFromElement(table,hit) is DataGridRow target?target.Item as string[]:null;
            if(row==null){e.Handled=true;return;}
            table.SelectedItem=row;
            var action=new MenuItem{Header="كشف تسديدات المنتسب"};
            action.Click+=(_,_)=>Open(row);menu.Items.Add(action);
            FieldCopy.AddCellAction(menu,e.CursorLeft<0?FieldCopy.CurrentCellValue(table):FieldCopy.ValueAt(hit),table);
        };
    }

    void OpenContractStatement(ContractPaymentBook book,string month,string name,CancellationToken pageToken)
    {
        bool Current()=>!pageToken.IsCancellationRequested && page==WorkReports.ContractGuaranteeTitle &&
            ContractPeriod==month && store.Active==Path.GetDirectoryName(book.Source.SourcePath);
        if(!Current())return;
        var periods=book.Ledger.Where(p=>p.Value.ApprovedRows!=null).Select(p=>Arabic.Period(p.Key)).Order().ToArray();
        var months=new List<int>();
        if(periods.Length>0 && periods[0]>=100001 && periods[^1]<=999912)
            for(int k=periods[0];k<=periods[^1];k=k%100==12?k+89:k+1)months.Add(k);
        var from=Choices(months.Select(ContractPaymentPerson.Label));
        var to=Choices(months.Select(ContractPaymentPerson.Label));
        var range=new CheckBox{Content="فترة محددة",VerticalAlignment=VerticalAlignment.Center,Margin=new Thickness(6)};
        var split=new CheckBox{Content="تفصيل ٥٪ و١٢٪",VerticalAlignment=VerticalAlignment.Center,Margin=new Thickness(6)};
        var dates=Bar(Labeled("من",from,154),Labeled("إلى",to,154));
        dates.Visibility=Visibility.Collapsed;
        var fields=Bar(range,dates,split);
        using var lifetime=CancellationTokenSource.CreateLinkedTokenSource(pageToken);
        var token=lifetime.Token;
        ContractPaymentPerson? person=null;
        Statement? cached=null;
        int cachedStart=0,cachedEnd=0;
        async Task<Statement> Prepare(){
            if(!Current())throw new IOException("تغيّرت البيانات. أعد فتح الكشف.");
            if(person==null){
                person=await Task.Run(()=>store.ContractPerson(book,name,token),token)
                    ??throw new InvalidDataException("لا توجد تسديدات معتمدة لهذا المنتسب.");
                token.ThrowIfCancellationRequested();
                from.SelectedIndex=months.IndexOf(person.Payments.Keys.First());
                to.SelectedIndex=months.IndexOf(person.Payments.Keys.Last());
            }
            bool limited=range.IsChecked==true;
            if(limited && (from.SelectedIndex<0 || to.SelectedIndex<from.SelectedIndex))
                throw new InvalidDataException("راجع بداية الفترة ونهايتها.");
            int start=limited?months[from.SelectedIndex]:0,end=limited?months[to.SelectedIndex]:0;
            if(cached==null || start!=cachedStart || end!=cachedEnd){
                cached=await Task.Run(()=>store.ContractPersonReport(book,person,start,end,token),token);
                cachedStart=start;cachedEnd=end;
            }
            if(!Current())throw new IOException("تغيّرت البيانات. أعد فتح الكشف.");
            return split.IsChecked==true?cached.SeparateContractShares():cached;
        }
        var dialog=new ReportWindow(ContractPaymentPerson.Title+" · "+name,fields,Prepare,offerPdf:true){Owner=this};
        dialog.Closed+=(_,_)=>lifetime.Cancel();
        range.Click+=(_,_)=>{
            dates.Visibility=range.IsChecked==true?Visibility.Visible:Visibility.Collapsed;
            dialog.RefreshStatement();
        };
        from.SelectionChanged+=(_,_)=>{if(range.IsChecked==true)dialog.RefreshStatement();};
        to.SelectionChanged+=(_,_)=>{if(range.IsChecked==true)dialog.RefreshStatement();};
        split.Click+=(_,_)=>dialog.RefreshStatement();
        dialog.ShowDialog();
    }

    async void ShowContractPayments(A.BackupSnapshot source,string month)
    {
        try{
            var people=await Task.Run(()=>store.ContractPeople(source));
            bool IsCurrent()=>page==WorkReports.ContractGuaranteeTitle && ContractPeriod==month && store.Active==Path.GetDirectoryName(source.SourcePath);
            if(!IsCurrent())return;
            var dialog=new ActionWindow{Title="كشف تسديدات منتسب · ضمان العقود ١٧٪",Owner=this,SizeToContent=SizeToContent.WidthAndHeight,
                MaxHeight=SystemParameters.WorkArea.Height*.9,WindowStartupLocation=WindowStartupLocation.CenterOwner,FlowDirection=FlowDirection.RightToLeft};
            var search=new TextBox();
            var index=people.Select(p=>new {Person=p,Key=Arabic.Match(p.Name),Caption=p.Name+"  ·  "+p.Workplace}).ToList();
            var entries=index;
            var list=new ListBox{Height=186,DisplayMemberPath="Caption"};
            var range=new RadioButton{Content="فترة محددة",Margin=new Thickness(10)};
            var all=new RadioButton{Content="كل السنوات",Margin=new Thickness(10),IsChecked=true};
            var keys=people.SelectMany(p=>p.Payments.Keys).Distinct().Order().ToList();
            var months=new List<int>();
            if(keys.Count>0)
                for(int k=keys.First();k<=keys.Last();k=k%100==12?k+89:k+1)months.Add(k);
            var from=Choices(months.Select(ContractPaymentPerson.Label));
            var to=Choices(months.Select(ContractPaymentPerson.Label));
            var dates=Bar(Labeled("من",from,220),Labeled("إلى",to,220));
            var summary=Text("",15,true);
            ContractPaymentPerson? Selected()=>list.SelectedIndex<0?null:entries[list.SelectedIndex].Person;
            int Start()=>range.IsChecked==true && from.SelectedIndex>=0?months[from.SelectedIndex]:0;
            int End()=>range.IsChecked==true && to.SelectedIndex>=0?months[to.SelectedIndex]:0;
            bool busy=false;
            Button preview=null!;
            preview=ButtonFor("معاينة الكشف",Preview,FluentIcons.Search,primary:true);
            void Refresh(){
                bool limited=range.IsChecked==true;
                dates.Visibility=limited?Visibility.Visible:Visibility.Collapsed;
                preview.IsEnabled=false;
                if(Selected() is not {} person){summary.Text=list.Items.Count==0?"لا توجد نتائج معتمدة":"اختر اسم المنتسب";return;}
                if(person.Ambiguous){summary.Text="تكرّر الاسم في الشهر نفسه. راجع القيود.";return;}
                if(limited && (Start()==0 || End()==0 || Start()>End())){summary.Text="راجع بداية الفترة ونهايتها";return;}
                var paid=person.Payments.Where(p=>!limited || (p.Key>=Start() && p.Key<=End())).ToList();
                summary.Text=paid.Count==0?"لا توجد تسديدات معتمدة في هذه الفترة":
                    "الأشهر المعتمدة  "+paid.Count+"     ·     المجموع  "+Arabic.Money(paid.Sum(p=>p.Value))+" د.ع";
                preview.IsEnabled=!busy && paid.Count>0;
            }
            async void Preview(){
                if(busy || Selected() is not {} person)return;
                var start=Start();var end=End();
                busy=true;Refresh();
                try{
                    var report=await Task.Run(()=>store.ContractPersonReport(source,person,start,end));
                    if(dialog.IsVisible && IsCurrent() && Selected()==person && Start()==start && End()==end)
                    {
                        var window=ReportWindow.ContractPreview(report);
                        window.Owner=dialog;
                        window.ShowDialog();
                    }
                }catch(Exception ex){if(dialog.IsVisible)Error(ex);}
                finally{busy=false;Refresh();}
            }
            void Filter(){
                list.SelectedIndex=-1;
                string term=Arabic.Match(search.Text);
                entries=index.Where(e=>e.Key.Contains(term)).ToList();
                list.ItemsSource=entries;
                if(entries.Count==1)list.SelectedIndex=0;
                Refresh();
            }
            list.SelectionChanged+=(_,_)=>{
                if(Selected() is {} p){
                    from.SelectedIndex=months.IndexOf(p.Payments.Keys.First());
                    to.SelectedIndex=months.IndexOf(p.Payments.Keys.Last());
                }
                Refresh();
            };
            search.TextChanged+=(_,_)=>Filter();
            from.SelectionChanged+=(_,_)=>Refresh();to.SelectionChanged+=(_,_)=>Refresh();
            range.Checked+=(_,_)=>Refresh();range.Unchecked+=(_,_)=>Refresh();
            var stack=Column(Text("الأشهر المعتمدة فقط",14),
                Labeled("بحث بالاسم",search,460),list,Bar(all,range),dates,summary,preview);
            stack.Width=490;
            dialog.Content=new ScrollViewer{Content=DialogBody(stack),VerticalScrollBarVisibility=ScrollBarVisibility.Auto};
            dialog.Loaded+=(_,_)=>search.Focus();
            Filter();dialog.ShowDialog();
        }catch(Exception ex){Error(ex);}
    }
}
