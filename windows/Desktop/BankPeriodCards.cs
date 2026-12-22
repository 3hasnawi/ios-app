using System.Windows;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Input;
using A=SalaryDesktop.Core;

namespace AnbarPayroll.Desktop;

public partial class MainWindow
{
    sealed record PeriodCard(A.BankPeriod Period,string Range,string Count,string Status,
        string Opening,string Funding,string Credits,string Debits,string Balance,string Key)
    {
        public bool CanPreview=>Period.Movements.Count>0;
        public static PeriodCard Create(A.BankPeriod p)
        {
            var totals=A.BankReconciliation.Calculate(p);
            string status=A.BankReconciliation.ConfirmedTime(p) is {} date
                ?"معتمدة · "+date.ToString("yyyy/MM/dd"):"قيد المطابقة";
            string range=FormattableString.Invariant($"{p.Start:yyyy/MM/dd} – {p.End:yyyy/MM/dd}");
            var fields=new[]{Arabic.Money(p.OpeningBalance),Arabic.Money(totals.Funding),
                Arabic.Money(totals.Credits),Arabic.Money(totals.Debits),Arabic.Money(totals.Balance)};
            var key=SearchKey(string.Join(" ",p.Month,range,status,string.Join(" ",fields)));
            return new(p,range,p.Movements.Count+" حركة",status,fields[0],fields[1],fields[2],fields[3],fields[4],key);
        }
    }

    static string SearchKey(string text)=>Arabic.Key(text.Replace(",","").Replace("٬",""));
    bool reopenPeriod;

    async Task ShowBankPeriods(Grid host,UniformGrid ops,A.BackupSnapshot source,string month,Func<bool> current,CancellationToken token)
    {
        var rows=await Task.Run(()=>A.BankReconciliation.ReadFromBackup(source)
            .OrderByDescending(p=>p.Start).Select(p=>{token.ThrowIfCancellationRequested();return PeriodCard.Create(p);}).ToList(),token);
        if(!current())return;
        var periods=rows.Select(r=>r.Period).ToList();
        var pane=new DockPanel();
        var scope=Choices(["كل الفترات","فترات الشهر","غير المطابق","المقترحات","كل الحركات","المعتمدة","قيد المطابقة"]);
        scope.Width=166;
        var filter=new TextBox{MinHeight=36,Padding=new Thickness(36,4,12,4),Width=248,ToolTip="الشهر أو التاريخ أو الحالة أو المبلغ"};
        System.Windows.Automation.AutomationProperties.SetName(filter,"البحث في الفترات");
        var search=new Grid{Margin=new Thickness(8,0,0,0)};
        var icon=Glyph(FluentIcons.Search);
        icon.HorizontalAlignment=HorizontalAlignment.Left;
        icon.Margin=new Thickness(11,0,0,0);
        icon.FontSize=17;
        var hint=Text("بحث في الفترات",14);
        hint.IsHitTestVisible=false;hint.Margin=new Thickness(36,0,12,0);
        hint.SetResourceReference(TextBlock.ForegroundProperty,"DeskDim");
        search.Children.Add(filter);search.Children.Add(icon);search.Children.Add(hint);
        System.Windows.Automation.AutomationProperties.SetName(scope,"عرض المطابقة");
        scope.MinHeight=36;
        var tools=Bar(scope,search);
        tools.Margin=new Thickness(6);
        DockPanel.SetDock(tools,Dock.Top);pane.Children.Add(tools);
        pane.Children.Add(new SectionDivider());
        var body=new Grid();pane.Children.Add(body);
        var list=new ListBox{Background=System.Windows.Media.Brushes.Transparent,BorderThickness=new Thickness(0),
            ItemTemplate=(DataTemplate)FindResource("PeriodCard"),ItemContainerStyle=(Style)FindResource("DraftCard"),
            HorizontalContentAlignment=HorizontalAlignment.Stretch};
        VirtualizingPanel.SetIsVirtualizing(list,true);
        VirtualizingPanel.SetVirtualizationMode(list,VirtualizationMode.Recycling);
        VirtualizingPanel.SetScrollUnit(list,ScrollUnit.Pixel);
        ScrollViewer.SetHorizontalScrollBarVisibility(list,ScrollBarVisibility.Disabled);
        var empty=Text("",15);
        empty.HorizontalAlignment=HorizontalAlignment.Center;
        int request=0;
        Task<A.BackupSnapshot>? monthData=null;
        async void Filter(){
            int id=++request;
            if(!current() || !host.Children.Contains(pane))return;
            int index=scope.SelectedIndex;
            var query=SearchKey(filter.Text);
            hint.Visibility=filter.Text.Length==0?Visibility.Visible:Visibility.Collapsed;
            hint.Text=index is 2 or 3 or 4?"بحث في حركات الشهر":"بحث في الفترات";
            body.Children.Clear();
            try{
                if(index is 2 or 3 or 4){
                    body.Children.Add(new DataLoadingState());
                    await Task.Delay(140,token);
                    if(id!=request || !current())return;
                    A.BackupSnapshot? monthly=null;
                    if(index==3 && periods.Any(p=>!p.IsConfirmed && p.Month==month)){
                        if(monthData==null || monthData.IsFaulted)
                            monthData=Task.Run(()=>store.Snapshot(token,month),token);
                        monthly=await monthData;
                        if(!current() || request!=id)return;
                    }
                    var entries=await Task.Run(()=>{
                        var lines=new List<(A.BankPeriod Period,string Date,string Text,string Amount,string State)>();
                        foreach(var p in periods.Where(p=>p.Month==month)){
                            token.ThrowIfCancellationRequested();
                            if(index==3){
                                if(!p.IsConfirmed)foreach(var item in BankSuggestions.For(monthly!,p))
                                    lines.Add((p,p.Start.ToString("yyyy/MM/dd"),item.Title,Arabic.Money(item.Amount),"مقترح"));
                            }else foreach(var m in p.Movements.Where(m=>index==4 || !m.Matched))
                                lines.Add((p,m.Date.ToString("yyyy/MM/dd"),m.Description,Arabic.Money(m.Amount),m.Matched?"مطابق":"غير مطابق"));
                        }
                        return lines.Where(x=>query.Length==0 || SearchKey(x.Date+" "+x.Text+" "+x.Amount+" "+x.State).Contains(query))
                            .Select(x=>new{x.Period,x.Date,x.Text,x.Amount,x.State}).ToArray();
                    },token);
                    if(id!=request || !current())return;
                    body.Children.Clear();
                    if(entries.Length>0){
                        var grid=GridViewWithAmounts([2],("التاريخ","Date",1),("البيان","Text",2),("المبلغ","Amount",1),("الحالة","State",1));
                        grid.ItemsSource=entries;
                        grid.MouseDoubleClick+=(_,e)=>{
                            if(e.ChangedButton==MouseButton.Left && e.OriginalSource is DependencyObject hit &&
                               ItemsControl.ContainerFromElement(grid,hit) is DataGridRow row){
                                var item=entries.FirstOrDefault(x=>ReferenceEquals(x,row.Item));
                                if(item!=null)Open(item.Period);
                            }
                        };
                        body.Children.Add(grid);return;
                    }
                    empty.Text="لا توجد نتائج للشهر المحدد.";
                }else{
                    var visible=rows.Where(x=>(index switch{1=>x.Period.Month==month,5=>x.Period.IsConfirmed,6=>!x.Period.IsConfirmed,_=>true})
                        && x.Key.Contains(query)).ToList();
                    if(visible.Count>0){
                        list.ItemsSource=visible;
                        list.SelectedItem=visible.FirstOrDefault(x=>x.Period.Id==bankPeriodId)??visible[0];
                        body.Children.Add(list);
                        list.ScrollIntoView(list.SelectedItem);
                        return;
                    }
                    empty.Text=periods.Count==0?"لا توجد فترات مطابقة محفوظة.":"لا توجد فترات تطابق البحث.";
                }
                body.Children.Add(empty);
            }catch(OperationCanceledException) when(token.IsCancellationRequested){}
            catch(Exception ex){if(current() && request==id){body.Children.Clear();body.Children.Add(Text(ex.Message));}}
        }
        void ShowList(){
            subpageBack=null;UpdateBackButton();
            ops.Children.Clear();host.Children.Clear();host.Children.Add(pane);
            AddBatchAction(ops,ButtonFor("فترة جديدة",()=>{
                var prior=(list.SelectedItem as PeriodCard)?.Period??periods.FirstOrDefault();
                var editor=new ReconciliationEditor(null,month,prior){Owner=this};
                if(editor.ShowDialog()==true)_=SaveBankPeriod(source,periods,editor.ResultPeriod!);
            },FluentIcons.Add,true));
            Filter();
        }
        void Open(A.BankPeriod p){
            if(!current())return;
            request++;bankPeriodId=p.Id;
            host.Children.Clear();ops.Children.Clear();
            SetSubpageBack(ShowList);
            int version=request;
            Reconciliation(host,ops,source,month,()=>current() && version==request,periods,ShowList);
        }
        bool preparing=false;
        async Task Preview(PeriodCard card){
            if(!current()||!card.CanPreview||preparing)return;
            preparing=true;
            try{
                var p=card.Period;
                int version=request;
                var title=$"{BankLedger} - {p.Month} - {p.Start:yyyy-MM-dd} - {p.End:yyyy-MM-dd}";
                await ShowPreparedPreview(list,title,()=>Task.Run(()=>{
                    var totals=A.BankReconciliation.Calculate(p);
                    return A.ReconciliationPdf.Statement(p,A.TransferPreparation.Account(source),p.IsConfirmed||totals.Funding>0&&totals.Balance==0,Fonts());
                }),()=>current() && version==request && host.Children.Contains(pane));
            }finally{preparing=false;}
        }
        list.AddHandler(Button.ClickEvent,new RoutedEventHandler((_,e)=>{
            if(e.OriginalSource is not Button {DataContext:PeriodCard card} button)return;
            e.Handled=true;list.SelectedItem=card;
            if(button.Tag is "open")Open(card.Period);else _=Preview(card);
        }));
        list.PreviewKeyDown+=(_,e)=>{
            if(e.Key==Key.Enter && Keyboard.FocusedElement is ListBoxItem && list.SelectedItem is PeriodCard card){
                e.Handled=true;Open(card.Period);
            }
        };
        PrintPreviewShortcut.Enable(list,"معاينة الكشف",()=>{if(list.SelectedItem is PeriodCard card)_=Preview(card);},
            ()=>list.SelectedItem is PeriodCard {CanPreview:true});
        // Keep the period query when returning from a movement search.
        string periodQuery="",movementQuery="";
        bool searchingMovements=false;
        scope.SelectionChanged+=(_,_)=>{
            bool next=scope.SelectedIndex is 2 or 3 or 4;
            if(next!=searchingMovements){
                if(searchingMovements)movementQuery=filter.Text;else periodQuery=filter.Text;
                searchingMovements=next;
                string restore=next?movementQuery:periodQuery;
                if(filter.Text!=restore){filter.Text=restore;return;}
            }
            Filter();
        };
        filter.TextChanged+=(_,_)=>Filter();
        var saved=rows.FirstOrDefault(r=>r.Period.Id==bankPeriodId);
        if(reopenPeriod && saved!=null)Open(saved.Period);else ShowList();
        reopenPeriod=false;
    }

    async Task SaveBankPeriod(A.BackupSnapshot source,List<A.BankPeriod> periods,A.BankPeriod updated,decimal? judicial=null)
    {
        var after=periods.Where(p=>p.Id!=updated.Id).Append(updated).ToList();
        await Working(()=>store.SaveBank(source,after,judicial),"حُفظت المطابقة ضمن النسخة.",()=>{
            bankPeriodId=updated.Id;reopenPeriod=true;ShowPage("كشف البنك");
        });
    }
}
