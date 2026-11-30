using System.IO;
using System.IO.Compression;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Input;
using A=SalaryDesktop.Core;

namespace AnbarPayroll.Desktop;
public partial class MainWindow
{
    static byte[] Package(Dictionary<string,byte[]> files){
        using var memory=new MemoryStream();
        using(var zip=new ZipArchive(memory,ZipArchiveMode.Create,true))foreach(var (name,bytes) in files){
            using var output=zip.CreateEntry(name,CompressionLevel.Optimal).Open();output.Write(bytes);
        }
        return memory.ToArray();
    }
    static byte[] Logo()=>File.ReadAllBytes(Path.Combine(AppContext.BaseDirectory,"IraqEmblem.png"));
    static byte[] LetterFont()=>File.ReadAllBytes(Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.Fonts),"timesbd.ttf"));
    const string CurrentTransfers="الدفعة الشاملة",DeferredTransfers="الدفعات المؤجلة",RefundTransfers="إعادة المبالغ",CustomBooks="كتب مخصصة";
    static bool IsTransferPage(string route)=>route is CurrentTransfers or DeferredTransfers or RefundTransfers or CustomBooks;
    readonly Dictionary<string,DateTime> transferDates=new();
    A.TransferGroup currentGroup=A.TransferGroup.Rafidain,deferredGroup=A.TransferGroup.Rafidain;

    sealed record TransferMonth(A.BackupSnapshot Source,ContractBatch? Batch,IReadOnlyList<Store.CancelledContract> Cancelled,A.TransferSnapshot Plan,Lazy<Task<ContractBatch>> Proposal);
    (string Revision,string Month,string Book,string Entry)? savedBookSelection;
    Task<TransferMonth>? transferMonth;
    (string Revision,string Month) transferMonthKey;

    Task<TransferMonth> LoadTransferMonth(string revision,string month){
        if(transferMonthKey!=(revision,month)||transferMonth==null||transferMonth.IsFaulted){
            transferMonthKey=(revision,month);
            transferMonth=Task.Run(()=>{
                var source=store.Snapshot(month);
                if(Path.GetDirectoryName(source.SourcePath)!=revision)throw new IOException("تغيّرت نسخة الشهر أثناء الفتح.");
                var frozen=Store.ActiveBatch(source,month);
                return new TransferMonth(source,frozen,Store.CancelledContracts(source),frozen?.Plan(false)??A.TransferPreparation.Prepare(source,month),
                    new Lazy<Task<ContractBatch>>(()=>Task.Run(()=>Store.PrepareBatch(source,month))));
            });
        }
        return transferMonth;
    }

    void UpdateTransferTabs(string route)
    {
        TransferTabs.Children.Clear();
        TransferActions.Children.Clear();TransferIcons.Children.Clear();
        bool visible=IsTransferPage(route);
        TransferRail.Visibility=visible?Visibility.Visible:Visibility.Collapsed;
        if(!visible)return;
        foreach(var (name,icon) in new[]{(CurrentTransfers,FluentIcons.Document),(DeferredTransfers,FluentIcons.Clock),(RefundTransfers,FluentIcons.ArrowSwap),(CustomBooks,FluentIcons.Library)}){
            var tab=ButtonFor(name,()=>{if(page!=name || subpageBack!=null)ShowPage(name);},icon,route==name);
            AddBatchAction(TransferTabs,tab);
        }
        FitTransferTabs();
    }

    void TransferRailResized(object sender,SizeChangedEventArgs e)=>FitTransferTabs();
    void FitTransferTabs(){
        if(TransferTabs==null)return;
        bool compact=TransferRail.ActualWidth<880;
        foreach(Button tab in TransferTabs.Children){
            var content=(Grid)tab.Content;
            var title=System.Windows.Automation.AutomationProperties.GetName(tab);
            content.Children[0].Visibility=compact?Visibility.Collapsed:Visibility.Visible;
            content.ColumnDefinitions[0].Width=new GridLength(compact?0:26);
            ((TextBlock)content.Children[1]).Text=compact?title switch{
                CurrentTransfers=>"الشاملة",DeferredTransfers=>"المؤجلة",RefundTransfers=>"الإعادة",_=>"الكتب"
            }:title;
        }
    }

    Button TransferIcon(string title,string symbol,Action action){
        var button=ButtonFor(title,()=>Guard(action));
        var icon=Glyph(symbol);
        AlignBatchIcon(icon);
        button.Content=icon;
        button.Width=38;button.Padding=new Thickness(2);
        button.ToolTip=title;
        button.MinHeight=36;
        button.Margin=new Thickness(2,0,2,0);
        return button;
    }

    static Button OptionsButton(Action<ContextMenu> populate,string glyph=FluentIcons.ChevronDown)
    {
        var menu=new ContextMenu{FlowDirection=FlowDirection.RightToLeft};
        var button=ButtonFor("خيارات",()=>{
            menu.Items.Clear();populate(menu);
            menu.IsOpen=true;
        },glyph);
        menu.PlacementTarget=button;
        menu.Placement=System.Windows.Controls.Primitives.PlacementMode.Bottom;
        button.ContextMenu=menu;
        button.ContextMenuOpening+=(_,e)=>{e.Handled=true;button.RaiseEvent(new RoutedEventArgs(Button.ClickEvent));};
        return button;
    }
    void MenuAction(ContextMenu menu,string title,Action action,bool enabled=true)
    {
        var item=new MenuItem{Header=title,IsEnabled=enabled};item.Click+=(_,_)=>Guard(action);menu.Items.Add(item);
    }

    void ChooseBookForEntry(A.BackupSnapshot s,A.TransferEntry entry,A.TransferEntry[] rows)
    {
        var ids=LinkableBooks.Where(id=>id!="rafidain_anbar"||A.TransferPreparation.IsDirectAnbar(entry.Title)).ToArray();
        var choices=Choices(ids.Select(id=>BookTitles[id]));choices.SelectedIndex=-1;
        if(!ConfirmForm("ربط الجهة بكتاب","حفظ الربط",Text(entry.Title),Labeled("الكتاب",choices,300)))return;
        if(choices.SelectedIndex<0)throw new InvalidDataException("اختر الكتاب أولاً.");
        SaveBookLink(s,ids[choices.SelectedIndex],entry,rows);
    }

    void TransferDesk(A.BackupSnapshot s,string month,bool held,ContractBatch? batch,A.TransferSnapshot plan,ContractBatch? proposal,string? issue,IReadOnlyList<Store.CancelledContract> cancelled)
    {
        PageTitle.Text="التحويلات";
        var route=held?DeferredTransfers:CurrentTransfers;
        var head=Column();
        var dock=new DockPanel();
        DockPanel.SetDock(head,Dock.Top);dock.Children.Add(head);CanvasArea.Children.Add(dock);
        var split=batch??proposal;
        Grid summary;
        if(split!=null){
            var before=split.Parts.Sum(p=>p.Entity.Group.Total)+split.Guarantee;
            summary=BatchMetrics(("قبل الفصل مع الضمان",Arabic.Money(before)),
                (batch==null?"الحالية بعد الاعتماد":"الحصة الحالية",Arabic.Money(before-split.Held)),
                (batch==null?"المقترح تأجيله":"المؤجل المعتمد",Arabic.Money(split.Held)));
        }else summary=BatchMetrics(("مجموع قيود التحويل",Arabic.Money(plan.Entries.Sum(e=>e.Amount))),
            ("مجموعات بمبالغ",Arabic.Money(plan.Entries.Where(e=>e.Amount>0).Select(e=>e.Group).Distinct().Count())),
            ("جهات وبنود بمبالغ",Arabic.Money(plan.Entries.Count(e=>e.Amount>0))));
        var actions=TransferActions;
        Button? change=null;
        if(held && cancelled.Count>0){
            var history=GridView(("شهر الاستحقاق","Month",1.5),("المبلغ المؤجل","Amount",1.2),("تاريخ الإلغاء","Date",1.4),
                ("ملفات مجهّزة","Prepared",1),("تحويلات مؤكدة","Confirmed",1));
            history.MaxHeight=210;
            history.ItemsSource=cancelled;
            var menu=new ContextMenu{FlowDirection=FlowDirection.RightToLeft,PlacementTarget=history,Placement=PlacementMode.MousePoint};
            history.ContextMenu=menu;
            MenuAction(menu,"حذف الدفعة الملغاة",()=>{
                if(history.SelectedItem is not Store.CancelledContract item)return;
                if(!Form("حذف الدفعة الملغاة؟",Text(item.Month+"　·　"+item.Date+"　·　"+item.Amount),
                    Text("تُحذف من القائمة وتُحفظ إثباتات التنفيذ.")))return;
                _=Working(()=>store.DeleteCancelledContract(s,item.Id),"حُذفت الدفعة الملغاة من السجل.",()=>ShowPage(DeferredTransfers));
            });
            bool SelectClickedRow(object source){
                if(source is not DependencyObject el || ItemsControl.ContainerFromElement(history,el) is not DataGridRow { Item: Store.CancelledContract item })return false;
                history.SelectedItem=item;
                return true;
            }
            history.PreviewMouseLeftButtonUp+=(_,e)=>{
                if(!SelectClickedRow(e.OriginalSource))return;
                menu.IsOpen=true;e.Handled=true;
            };
            history.ContextMenuOpening+=(_,e)=>{
                if(e.CursorLeft>=0 ? !SelectClickedRow(e.OriginalSource) : history.SelectedItem is not Store.CancelledContract)e.Handled=true;
            };
            head.Children.Add(new Expander{Header=$"الدفعات المؤجلة الملغاة ({cancelled.Count})",Content=history});
        }else if(!held && Store.HasCancelledConfirmation(s,month)){
            head.Children.Add(Text("توجد تحويلات مؤكدة قبل إلغاء التأجيل. تحقّق من تنفيذها قبل إرسال المبلغ الشامل."));
        }
        if(held){
            void ChangeDeferral(){
                if(split==null)return;
                if(!Form(batch!=null?"إلغاء التأجيل والعودة إلى التحويل الشامل":"اعتماد فصل استقطاعات العقود",Text(month),
                    Text("استقطاعات الجهات والصندوق　"+Arabic.Money(split.Held-split.Guarantee)),Text("ضمان العقود　"+Arabic.Money(split.Guarantee))))return;
                _=Working(()=>store.UpdateBatch(s,month,proposal),"حُفظت حالة الشهر.",()=>ShowPage(batch==null?DeferredTransfers:CurrentTransfers));
            }
            change=ButtonFor(batch==null?"تأجيل استقطاعات العقود":"إلغاء التأجيل",()=>Guard(ChangeDeferral),FluentIcons.Clock,batch==null);
            change.IsEnabled=split!=null;
            if(batch==null){
                AddBatchAction(actions,change);
                var state=Column(Text("شهر الاستحقاق · الفصل غير معتمد",12),Text(month,15,true));
                head.Children.Insert(0,BatchToolbar(state,summary,null,175,300));
                if(proposal!=null)ShowSplitReview(dock,head,proposal);
                else head.Children.Add(Text(issue??"لا توجد حصة عقود قابلة للفصل."));
                return;
            }
        }
        void CheckSource(){
            if(batch!=null&&s.Months.Single(m=>m.Name==month).ImportedAt!=batch.ImportedAt)
                throw new InvalidDataException("تغير استيراد الشهر بعد اعتماد الفصل. راجع المبالغ في الدفعات المؤجلة.");
        }
        var group=Choices(["الرافدين","الرشيد والمصارف الأخرى","فرع الأنبار والكتب المنفردة",held?"جهات تحتاج مراجعة":"جهات تحتاج مراجعة · مطابقة الكتب"]);
        group.SelectedIndex=(int)(held?deferredGroup:currentGroup);
        var date=new DatePicker{SelectedDate=transferDates.GetValueOrDefault(month,DateTime.Today)};
        bool restoringDate=false;
        date.SelectedDateChanged+=(_,_)=>{if(!restoringDate && date.IsEnabled && date.SelectedDate is {} selected)transferDates[month]=selected;};
        var fields=new Grid();
        fields.ColumnDefinitions.Add(new(){Width=new GridLength(1.4,GridUnitType.Star)});
        fields.ColumnDefinitions.Add(new(){Width=new GridLength(1,GridUnitType.Star)});
        var groupField=BatchField("المجموعة",group);
        groupField.Margin=new Thickness(0,0,5,0);
        var dateField=BatchField("تاريخ التحويل",date);
        fields.Children.Add(groupField);Grid.SetColumn(dateField,1);fields.Children.Add(dateField);
        var summaryHost=new Grid();summaryHost.Children.Add(summary);
        head.Children.Insert(0,BatchToolbar(fields,summaryHost,null,307,split==null?255:315));
        var info=Text("",13,true);var footer=Box(info);footer.Padding=new Thickness(10,5,10,5);
        DockPanel.SetDock(footer,Dock.Bottom);dock.Children.Add(footer);
        var body=new Grid();dock.Children.Add(body);
        if(plan.SourceWarnings.Count>0)
            head.Children.Add(new Expander{Header="ملاحظات المراجعة ("+plan.SourceWarnings.Count+")",Content=new ScrollViewer{MaxHeight=95,VerticalScrollBarVisibility=ScrollBarVisibility.Auto,Content=Text(string.Join("\n",plan.SourceWarnings),13)}});
        var categoryBefore=batch?.Parts.GroupBy(p=>p.Entity.Category).ToDictionary(g=>g.Key,g=>g.Sum(p=>p.Entity.Group.Total));
        var originals=batch?.Parts.Select(p=>(Entry:p.Portion(held),p.Entity.Group.Total)).Where(p=>p.Entry!=null).ToDictionary(p=>p.Entry!.Id,p=>p.Total)
            ??new Dictionary<string,decimal>();
        var bank=new Lazy<A.BankSummary>(()=>A.BankStatementCalculator.Calculate(s,month));
        var items=new Lazy<Dictionary<string,A.TemplateLetterPdf.ItemSummary>>(()=>A.TemplateLetterPdf.Summary(s,month));
        var hasPayroll=s.Employees.Any(e=>e.Month==month);
        var branchBooks=new Lazy<List<IndividualBook>>(()=>BranchBooks(s,plan,batch,held));
        void Draw(){
            var g=(A.TransferGroup)group.SelectedIndex;
            if(held)deferredGroup=g;else currentGroup=g;
            var bankGroup=g is A.TransferGroup.Rafidain or A.TransferGroup.OtherBanks;
            var marker=(held?"deferred":"current")+"|group|"+System.Text.Json.JsonNamingPolicy.CamelCase.ConvertName(g.ToString());
            var prepared=batch!=null&&bankGroup?Store.PreparedDate(s,month,marker):null;
            restoringDate=true;
            date.SelectedDate=prepared??transferDates.GetValueOrDefault(month,DateTime.Today);
            restoringDate=false;
            date.IsEnabled=bankGroup&&prepared==null;
            var rows=plan.Entries.Where(e=>e.Group==g).ToArray();
            bool branch=g==A.TransferGroup.Anbar;
            body.Children.Clear();
            var table=GridView((branch?"الكتاب / الجهة":"الجهة","Title",1.8),("مصدر المبلغ","Source",1.6),("المصرف","Entry.Account.Branch",1.35),
                ("قبل الفصل","Original",.9),("مبلغ الدفعة","Amount",.9),("المراجعة","Issues",1.45));
            if(batch==null)table.Columns.RemoveAt(3);
            if(!branch)table.Columns.RemoveAt(1);
            body.Children.Add(table);
            actions.Children.Clear();TransferIcons.Children.Clear();
            if(change!=null)AddBatchAction(actions,change);

            bool coverage=!held && g==A.TransferGroup.Unresolved;
            if(summaryHost.Children.Count>1)summaryHost.Children.RemoveAt(1);
            summary.Visibility=dateField.Visibility=coverage?Visibility.Collapsed:Visibility.Visible;
            Grid.SetColumnSpan(groupField,coverage?2:1);
            info.ClearValue(TextBlock.ForegroundProperty);
            if(coverage){
                body.Children.Clear();
                CoverageDesk(body,summaryHost,info,s,month,batch,bank.Value,branchBooks.Value,
                    batch==null?plan:A.TransferPreparation.Prepare(s,month),hasPayroll);
                return;
            }
            if(branch){
                var list=branchBooks.Value.Select(book=>BookRow(book,s,month,batch,originals,hasPayroll,bank,items)).ToArray();
                table.ItemsSource=list;
                System.Windows.Automation.AutomationProperties.SetName(table,"كتب فرع الأنبار والكتب المنفردة");
                info.Text="عدد الجهات والكتب　"+list.Length+"　·　مجموع قيود التحويل　"+Arabic.Money(rows.Sum(e=>e.Amount));
                void OpenActions(DataGridRow row,PlacementMode placement){
                    if(row.Item is not TransferRow {Book:{} book} || ItemsControl.ItemsControlFromItemContainer(row)!=table)return;
                    table.SelectedItem=row.Item;
                    var menu=new ContextMenu{FlowDirection=FlowDirection.RightToLeft,PlacementTarget=row,Placement=placement};
                    if(book.Id!="entry_only"){
                        MenuAction(menu,"معاينة الكتاب",()=>{CheckSource();OpenIndividual(s,plan,batch,held,book,BookCommand.Preview);},!book.NeedsLink);
                        MenuAction(menu,"تصدير الكتاب",()=>{CheckSource();OpenIndividual(s,plan,batch,held,book,BookCommand.Export);},!book.NeedsLink);
                        if(book.Id=="split")
                            MenuAction(menu,"تعديل وتصدير كتاب هذه الدفعة",()=>{CheckSource();OpenIndividual(s,plan,batch,held,book,BookCommand.EditForExport);});
                        else MenuAction(menu,"تعديل الكتاب",()=>EditTransferTemplate(s,month,book.Id));
                    }
                    if(batch==null && LinkableBooks.Contains(book.Id))
                        MenuAction(menu,"ربط جهة بالكتاب",()=>LinkBook(s,book,rows,book.Entry));
                    if(batch==null && book.Entry is {} entry && entry.Id.StartsWith("deduction|"))
                        MenuAction(menu,"ربط الجهة بكتاب",()=>ChooseBookForEntry(s,entry,rows));
                    if(!held && book.Entry is {} accountEntry)
                        MenuAction(menu,batch==null?"تعديل الحساب وربط الجهة":"حساب الجهة للتحويلات اللاحقة",()=>{
                            var live=batch==null?plan:A.TransferPreparation.Prepare(s,month);
                            TransferAccounts(s,live,live.Entries.SingleOrDefault(e=>e.Id==accountEntry.Id),batch!=null);
                        });
                    if(menu.Items.Count==0)return;
                    row.ContextMenu=menu;
                    menu.Closed+=(_,_)=>{if(ReferenceEquals(row.ContextMenu,menu))row.ClearValue(ContextMenuProperty);};
                    menu.IsOpen=true;
                }
                DataGridCell? pressedCell=null;
                TransferRow? pressedItem=null;
                Point pressPoint=default;
                MouseButton pressedButton=default;
                DataGridCell? HitCell(DependencyObject? hit){
                    for(var element=hit;element!=null && element!=table;element=ElementTree.Parent(element))
                        if(element is DataGridCell cell)return cell;
                    return null;
                }
                table.AddHandler(Mouse.PreviewMouseDownEvent,new MouseButtonEventHandler((_,e)=>{
                    if(e.ChangedButton is not (MouseButton.Left or MouseButton.Right))return;
                    pressedButton=e.ChangedButton;
                    pressPoint=e.GetPosition(table);
                    pressedCell=HitCell(e.OriginalSource as DependencyObject);
                    pressedItem=pressedCell?.DataContext as TransferRow;
                }),true);
                table.AddHandler(Mouse.MouseUpEvent,new MouseButtonEventHandler((_,e)=>{
                    if(e.ChangedButton!=pressedButton || pressedCell==null)return;
                    var cell=pressedCell;var clicked=pressedItem;var button=e.ChangedButton;
                    pressedCell=null;pressedItem=null;
                    var point=e.GetPosition(table);
                    var hit=e.OriginalSource as DependencyObject;
                    if(hit==table)hit=table.InputHitTest(point) as DependencyObject;
                    if(clicked==null || HitCell(hit)!=cell || Math.Abs(point.X-pressPoint.X)>SystemParameters.MinimumHorizontalDragDistance ||
                        Math.Abs(point.Y-pressPoint.Y)>SystemParameters.MinimumVerticalDragDistance)return;
                    e.Handled=true;
                    Dispatcher.InvokeAsync(()=>{
                        if(!cell.IsLoaded || !ReferenceEquals(cell.DataContext,clicked) ||
                            ItemsControl.ContainerFromElement(table,cell) is not DataGridRow row)return;
                        table.SelectedItem=clicked;
                        if(button==MouseButton.Right){OpenActions(row,PlacementMode.MousePoint);return;}
                        if(FieldCopy.ValueAt(cell) is not {Length:>0} value)return;
                        var copy=FieldCopy.CreateMenu(value,cell,PlacementMode.MousePoint);
                        cell.ContextMenu=copy;
                        copy.Closed+=(_,_)=>{if(ReferenceEquals(cell.ContextMenu,copy))cell.ClearValue(ContextMenuProperty);};
                        copy.IsOpen=true;
                    },System.Windows.Threading.DispatcherPriority.Input);
                }),true);
                table.ContextMenuOpening+=(_,e)=>{
                    if(e.CursorLeft<0 && table.SelectedItem!=null && table.ItemContainerGenerator.ContainerFromItem(table.SelectedItem) is DataGridRow row){
                        e.Handled=true;OpenActions(row,PlacementMode.Bottom);
                    }else if(HitCell(e.OriginalSource as DependencyObject)!=null)e.Handled=true;
                };
                table.PreviewKeyDown+=(_,e)=>{
                    if(e.Key==Key.Enter && table.SelectedItem!=null && table.ItemContainerGenerator.ContainerFromItem(table.SelectedItem) is DataGridRow row){
                        e.Handled=true;OpenActions(row,PlacementMode.Bottom);
                    }
                };
            }else{
                table.ItemsSource=rows.Select(e=>new TransferRow(e,null,e.Title,"",originals.GetValueOrDefault(e.Id,e.Amount),e.Amount,string.Join("، ",A.TransferPreparation.Issues(e)))).ToArray();
                info.Text="عدد الجهات والبنود　"+rows.Length+"　·　مجموع المجموعة　"+Arabic.Money(rows.Sum(e=>e.Amount));
            }
            if(batch!=null){
                var category=System.Text.Json.JsonNamingPolicy.CamelCase.ConvertName(g.ToString());
                var before=(categoryBefore?.GetValueOrDefault(category)??0)+(branch?batch.Guarantee:0);
                var portion=rows.Sum(e=>e.Amount)+(branch&&held?batch.Guarantee:0);
                info.Text="قبل الفصل　"+Arabic.Money(before)+"　·　"+(held?"المؤجل":"الحالي")+"　"+Arabic.Money(portion)+
                    (branch?"　·　قيود التحويل وضمان العقود":"")+"　د.ع";
            }
            if(branch && !held && savedBookSelection is {} saved && saved.Month==month && saved.Revision==Path.GetDirectoryName(s.SourcePath)){
                savedBookSelection=null;
                var linked=table.Items.Cast<TransferRow>().FirstOrDefault(r=>r.Book?.Id==saved.Book && r.Entry?.Id==saved.Entry);
                if(linked!=null){
                    table.SelectedItem=linked;table.ScrollIntoView(linked);
                    Status.Text="تم ربط «"+linked.Title+"» بكتاب «"+BookTitles[saved.Book]+"».";
                }else Status.Text="تعذّر التحقق من الربط في جدول هذا الشهر. راجع حساب الجهة.";
            }else if(table.Items.Count>0)table.SelectedIndex=0;
            else{
                var empty=Text(g==A.TransferGroup.Unresolved?"لا توجد جهات تحتاج مراجعة.":"لا توجد قيود لهذه المجموعة.");
                empty.HorizontalAlignment=HorizontalAlignment.Center;
                empty.IsHitTestVisible=false;
                body.Children.Add(empty);
            }
            if(bankGroup && rows.Length>0){
                var export=ButtonFor("CSV",()=>Guard(()=>{
                    CheckSource();
                    var day=prepared??date.SelectedDate??throw new InvalidDataException("حدد تاريخ التحويل.");
                    var portion=held?DeferredTransfers:batch==null?CurrentTransfers:"الدفعة الحالية";
                    var filename=$"تحويل {group.SelectedItem} - {portion} - {month}";
                    _=SaveFile(filename,"csv",()=>A.GroupLetterPreparation.Prepare(plan,g,DateOnly.FromDateTime(day)).Csv,
                        batch==null?null:()=>store.UpdateBatch(s,month,prepared:marker,date:day),
                        batch==null?null:()=>ShowPage(route));
                }),FluentIcons.Save,true);
                AddBatchAction(actions,export);
            }
            if(batch!=null && g!=A.TransferGroup.Unresolved){
                var parts=batch.Parts.Where(p=>p.Portion(held)?.Group==g).ToList();
                var entities=parts.Where(p=>p.Entity.PayrollRecipient==null).ToList();
                if(entities.Count>0){
                    AddBatchAction(actions,PreviewButton("كشوف جهات التنفيذ - "+month,()=>{
                        CheckSource();
                        return Task.Run(()=>ExecutionSheetsPdf(s,entities,held));
                    },caption:"معاينة كشوف جهات التنفيذ"),"كشوف الجهات");
                }
                if(parts.FirstOrDefault(p=>p.Entity.PayrollRecipient=="fundDonations") is {} fund)
                    AddBatchAction(actions,PreviewButton("كشف صندوق الشهداء - "+month,()=>{
                        CheckSource();
                        return Task.Run(()=>SplitFundPdf(s,month,fund,held));
                    },caption:"معاينة كشف الصندوق"),"كشف الصندوق");
            }
            if(!held){
                string label=batch==null?"تعديل الحساب وربط الجهة":"حسابات وربط التحويلات اللاحقة";
                var gear=TransferIcon(label,FluentIcons.Settings,()=>{
                    var live=batch==null?plan:A.TransferPreparation.Prepare(s,month);
                    var selected=(table.SelectedItem as TransferRow)?.Entry;
                    TransferAccounts(s,live,live.Entries.FirstOrDefault(e=>e.Id==selected?.Id),batch!=null);
                });
                TransferIcons.Children.Add(gear);
            }
            if(bankGroup){
                var id=g==A.TransferGroup.Rafidain?"rafidain_group":"other_banks_group";
                var preview=TransferIcon("معاينة كتاب المجموعة",FluentIcons.Eye,()=>{
                    CheckSource();
                    var day=prepared??date.SelectedDate??throw new InvalidDataException("حدد تاريخ التحويل.");
                    var source=s;
                    byte[] Render()=>A.GroupLetterPdf.Generate(A.GroupLetterPreparation.Prepare(plan,g,DateOnly.FromDateTime(day)),
                        Builtin(source,id).Style(),LetterFont(),Fonts().Bold,Logo());
                    _=PreviewTransferLetter(BookTitles[id],Render,edit:async ()=>{
                        source=await SaveEditedLetter(source,month,id)??source;
                    });
                });
                preview.IsEnabled=rows.Length>0;TransferIcons.Children.Add(preview);
            }else if(branch){
                var preview=TransferIcon("معاينة الكتاب المحدد",FluentIcons.Eye,()=>{
                    CheckSource();
                    if(table.SelectedItem is TransferRow {Book:{} book})OpenIndividual(s,plan,batch,held,book,BookCommand.Preview);
                });
                void UpdatePreview()=>preview.IsEnabled=table.SelectedItem is TransferRow {Book:{NeedsLink:false} book} && book.Id!="entry_only";
                table.SelectionChanged+=(_,_)=>UpdatePreview();UpdatePreview();TransferIcons.Children.Add(preview);
            }
        }
        group.SelectionChanged+=(_,_)=>Guard(Draw);
        Draw();
    }

    void ShowSplitReview(DockPanel dock,StackPanel head,ContractBatch proposal){
        head.Children.Add(Text("الكتب المتأثرة بفصل العقود",16,true));
        var impacts=ContractLetterImpact.For(proposal);
        var letters=GridView(("الكتاب","Title",1.7),("قبل الفصل","Original",1),("المؤجل","Held",1),("بعد الفصل","Current",1));
        var impactRows=impacts.Select(i=>new{Impact=i,i.Title,Original=Arabic.Money(i.Before),Held=Arabic.Money(i.Deferred),Current=Arabic.Money(i.Current)}).ToArray();
        letters.ItemsSource=impactRows;
        System.Windows.Automation.AutomationProperties.SetName(letters,"الكتب المتأثرة بفصل العقود");
        var recipients=GridView(("الجهة أو البند","Title",2),("حصتها المؤجلة","Value",1));
        var detail=new Expander{Header="جهات الكتاب المحدد",Content=recipients};
        recipients.MaxHeight=140;
        letters.SelectionChanged+=(_,_)=>{
            if(letters.SelectedItem==null)return;
            var selected=impactRows.First(r=>ReferenceEquals(r,letters.SelectedItem)).Impact;
            recipients.ItemsSource=selected.Recipients.Select(e=>new{e.Title,Value=Arabic.Money(e.Amount)}).ToList();
            detail.Visibility=selected.Recipients.Count==0?Visibility.Collapsed:Visibility.Visible;
        };
        letters.SelectedIndex=0;DockPanel.SetDock(detail,Dock.Bottom);dock.Children.Add(detail);dock.Children.Add(letters);
    }

    sealed record TransferRow(A.TransferEntry? Entry,IndividualBook? Book,string Title,string Source,decimal? Before,decimal? Value,string Issues)
    {
        public string Original=>Before.HasValue?Arabic.Money(Before.Value):"—";
        public string Amount=>Value.HasValue?Arabic.Money(Value.Value):"—";
    }

    void LinkBook(A.BackupSnapshot s,IndividualBook book,A.TransferEntry[] rows,A.TransferEntry? selected){
        var candidates=rows.Where(e=>e.Id.StartsWith("deduction|") && (book.Id!="rafidain_anbar" || A.TransferPreparation.IsDirectAnbar(e.Title))).ToArray();
        if(candidates.Length==0){Status.Text="لا توجد جهة استقطاع مناسبة لهذا الكتاب في الشهر المختار.";return;}
        var list=new ComboBox{ItemsSource=candidates,DisplayMemberPath="Title",SelectedItem=selected??book.Entry};
        if(!ConfirmForm("ربط جهة بالكتاب","حفظ الربط",Text(BookTitles[book.Id],16,true),Labeled("جهة التنفيذ",list,350)))return;
        if(list.SelectedItem is not A.TransferEntry entity)throw new InvalidDataException("اختر جهة التنفيذ.");
        SaveBookLink(s,book.Id,entity,rows);
    }

    void SaveBookLink(A.BackupSnapshot source,string book,A.TransferEntry entry,A.TransferEntry[] rows){
        string revision="";
        _=Working(()=>revision=store.LinkIndividual(source,book,entry,rows),"جارٍ تحديث كتب الشهر…",()=>{
            savedBookSelection=(revision,entry.Month,book,entry.Id);
            ShowPage(CurrentTransfers);
        });
    }

    void TransferAccounts(A.BackupSnapshot s,A.TransferSnapshot plan,A.TransferEntry? selected,bool frozen)
    {
        var payer=A.TransferPreparation.Payer(s);var name=new TextBox{Text=payer.Name};var iban=new TextBox{Text=payer.Iban};
        var saved=new ComboBox{ItemsSource=s.Accounts,DisplayMemberPath="Entity"};var entity=new TextBox();var branch=new TextBox();var bic=new TextBox();var beneficiary=new TextBox();var local=new TextBox();
        saved.SelectionChanged+=(_,_)=>{if(saved.SelectedItem is A.ExecutionAccount a){entity.Text=a.Entity;branch.Text=a.Branch;bic.Text=a.Swift;beneficiary.Text=a.Iban;local.Text=a.LocalAccount??"";}};
        var entries=plan.Entries;var link=new ComboBox{ItemsSource=entries,DisplayMemberPath="Title"};
        link.SelectedItem=selected;
        if(selected?.Account!=null)saved.SelectedItem=s.Accounts.FirstOrDefault(a=>a.Entity==selected.Account.Entity);
        if(!Form(frozen?"تعديل الحساب للدفعات اللاحقة · الدفعة المفصولة محفوظة":"تعديل الحساب وربط الجهة",Bar(Labeled("الجهة الدافعة",name,250),Labeled("آيبان الجهة الدافعة",iban,250)),
            FilterBar(("اختيار حساب محفوظ",saved,1),("ربط ببند أو جهة",link,1)),Bar(Labeled("اسم حساب المستفيد",entity,250),Labeled("المصرف والفرع",branch,250)),Bar(Labeled("آيبان المستفيد",beneficiary,240),Labeled("SWIFT",bic,120),Labeled("الحساب المحلي",local,145))))return;
        if(link.SelectedItem!=null&&string.IsNullOrWhiteSpace(entity.Text))throw new InvalidDataException("اختر حساباً محفوظاً أو أدخل بيانات حساب المستفيد للربط.");
        var accounts=s.Accounts.ToList();Dictionary<string,string>? links=null;
        if(entity.Text.Trim().Length>0){
            var a=AccountDirectory.Account(entity.Text,branch.Text,beneficiary.Text,bic.Text,local.Text);
            if(saved.SelectedItem is A.ExecutionAccount old&&old.Entity!=a.Entity)throw new InvalidDataException("احتفظ باسم الحساب لتعديل بياناته.");
            var group=A.TransferPreparation.Classify(a);if(group==A.TransferGroup.Unresolved||(group==A.TransferGroup.Anbar?A.TransferPreparation.LocalAccount(a)==null:!A.TransferPreparation.ValidIban(a.Iban)||!A.TransferPreparation.ValidSwift(a.Swift)))throw new InvalidDataException("راجع الفرع ورموز الحساب.");
            accounts.RemoveAll(x=>A.PayrollAnalysis.Normalize(x.Entity)==A.PayrollAnalysis.Normalize(a.Entity));accounts.Add(a);
            if(link.SelectedItem is A.TransferEntry item)links=new(){{item.Id.StartsWith("payroll|")?item.Id[8..]:"deduction|"+A.PayrollAnalysis.Normalize(item.Title),A.PayrollAnalysis.Normalize(a.Entity)}};
        }
        string who=name.Text,value=iban.Text;_=Working(()=>store.SaveAccounts(s,who,value,accounts,links),"حُفظت الحسابات.",()=>ShowPage(CurrentTransfers));
    }

    static byte[] ExecutionSheetsPdf(A.BackupSnapshot source,List<SplitPart> parts,bool held) =>
        A.ReportPdf.Generate(parts.Select(p=>SplitSheet(source,p,held)).ToList(),Fonts(),DateTime.Now);

    static byte[] SplitFundPdf(A.BackupSnapshot source,string month,SplitPart fund,bool held)
    {
        var amounts=(held?fund.Deferred:fund.Current).ToLookup(r=>A.FundReport.CategoryOf(r.Rank));
        var data=A.FundReport.Categories.Select((cat,i)=>new A.FundReport.Row(cat,amounts[i].Count(),amounts[i].Sum(r=>r.Amount))).ToList();
        return A.FundReport.Pdf(data,A.FundReport.Title(source,month),Fonts(),DateTime.Now);
    }
}
