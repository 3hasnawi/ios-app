using System.IO;
using System.IO.Compression;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Input;
using System.Windows.Media;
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
    const string CurrentTransfers="الدفعة الشاملة",DeferredTransfers="الدفعات المؤجلة",RefundTransfers="إعادة المبالغ",CustomBooks="مسودات";
    static bool IsTransferPage(string route)=>route is CurrentTransfers or DeferredTransfers or RefundTransfers or CustomBooks;
    A.TransferGroup currentGroup=A.TransferGroup.Rafidain,deferredGroup=A.TransferGroup.Rafidain;

    readonly Dictionary<string,string> confirmedCoverageWarnings=new();
    (string Month,bool Deferred,A.TransferGroup Group)? coverageReturn;

    sealed record TransferMonth(A.BackupSnapshot Source,ContractBatch? Batch,IReadOnlyList<Store.CancelledContract> Cancelled,A.TransferSnapshot Plan,Lazy<Task<ContractBatch>> Proposal);
    (string Revision,string Month,string Book,string Entry)? savedBookSelection;
    Task<TransferMonth>? transferMonth;
    CancellationToken transferReadToken;
    (string Revision,string Month) transferMonthKey;

    Task<TransferMonth> LoadTransferMonth(string revision,string month,A.BackupSnapshot? saved=null){
        if(transferMonthKey!=(revision,month)||transferMonth==null||transferMonth.IsFaulted || transferMonth.IsCanceled || (!transferMonth.IsCompletedSuccessfully && transferReadToken.IsCancellationRequested)){
            var token=pageReads.Token;
            transferReadToken=token;
            transferMonthKey=(revision,month);
            transferMonth=Task.Run(()=>{
                token.ThrowIfCancellationRequested();
                var source=saved??store.Snapshot(token,month);
                if(Path.GetDirectoryName(source.SourcePath)!=revision)throw new IOException("تغيّرت نسخة الشهر أثناء الفتح.");
                var frozen=Store.ActiveBatch(source,month);
                return new TransferMonth(source,frozen,Store.CancelledContracts(source),frozen?.Plan(false)??A.TransferPreparation.Prepare(source,month),
                    new Lazy<Task<ContractBatch>>(()=>Task.Run(()=>Store.PrepareBatch(source,month))));
            });
        }
        return transferMonth;
    }

    static TransferRow? IndividualPreviewRow(DataGrid table,MouseButtonEventArgs e)
    {
        if(e.ChangedButton!=MouseButton.Left || DeskOptionsButton.ContainsHit(e.OriginalSource) ||
            e.OriginalSource is not DependencyObject hit ||
            ItemsControl.ContainerFromElement(table,hit) is not DataGridRow {Item:TransferRow row})return null;
        return row.Book is {NeedsLink:false,Id:not "entry_only"}?row:null;
    }

    void UpdateTransferTabs(string route)
    {
        TransferRail.ResetCaptions();
        TransferTabs.Children.Clear();
        TransferHistory.Children.Clear();
        TransferActions.Children.Clear();TransferIcons.Children.Clear();
        bool visible=IsTransferPage(route);
        TransferRail.Visibility=visible?Visibility.Visible:Visibility.Collapsed;
        if(!visible)return;
        foreach(var (name,icon) in new[]{(CurrentTransfers,FluentIcons.DocumentMultiple),(DeferredTransfers,FluentIcons.Clock),(RefundTransfers,FluentIcons.ArrowUndo),(CustomBooks,FluentIcons.Library)}){
            var tab=SectionTab(name,()=>{if(page!=name || subpageBack!=null)ShowPage(name);},icon,route==name);
            AddBatchAction(TransferTabs,tab);
        }
    }

    Button TransferTool(string title,string symbol,Action action,string? caption=null){
        var button=new Button{ToolTip=title};
        button.SetResourceReference(StyleProperty,"TransferToolButton");
        System.Windows.Automation.AutomationProperties.SetName(button,title);
        button.Click+=(_,_)=>Guard(action);
        var icon=new CenteredIcon{Text=symbol,FontSize=20};
        if(caption==null)button.Content=icon;
        else{
            var content=new StackPanel{Orientation=Orientation.Horizontal,VerticalAlignment=VerticalAlignment.Center};
            icon.Margin=new Thickness(0,0,IconLabelGap,0);
            content.Children.Add(icon);content.Children.Add(Text(caption,14,true));
            button.Content=content;
            button.Padding=new Thickness(8,0,8,0);
            button.SetResourceReference(BackgroundProperty,"DeskSelected");
            button.SetResourceReference(ForegroundProperty,"DeskSelectedText");
        }
        return button;
    }

    static Button OptionsButton(Action<ContextMenu> populate,string glyph=FluentIcons.ChevronDown)
    {
        var menu=new ContextMenu{FlowDirection=FlowDirection.RightToLeft};
        var button=ButtonFor("خيارات",()=>{
            if(menu.IsOpen)return;
            menu.Items.Clear();populate(menu);
            DeskOptionsButton.Open(menu);
        },glyph,options:true);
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
        if(!InputForm("ربط الجهة بكتاب","حفظ الربط",Text(entry.Title),Labeled("الكتاب",choices,300)))return;
        if(choices.SelectedIndex<0)throw new InvalidDataException("اختر الكتاب أولاً.");
        SaveBookLink(s,ids[choices.SelectedIndex],entry,rows);
    }

    void TransferDesk(A.BackupSnapshot s,string month,bool held,ContractBatch? batch,A.TransferSnapshot plan,ContractBatch? proposal,string? issue,IReadOnlyList<Store.CancelledContract> cancelled)
    {
        SetSectionTitle(TransfersName);
        var route=held?DeferredTransfers:CurrentTransfers;
        var head=Column();
        var dock=new DockPanel();
        DockPanel.SetDock(head,Dock.Top);dock.Children.Add(head);dock.Children.Add(new SectionDivider());CanvasArea.Children.Add(dock);
        var split=batch??proposal;
        Grid summary;
        if(held && split!=null){
            var before=split.Parts.Sum(p=>p.Entity.Group.Total)+split.Guarantee;
            summary=BatchMetrics(("قبل الفصل مع الضمان",Arabic.Money(before)),
                (batch==null?"الحالية بعد الاعتماد":"الحصة الحالية",Arabic.Money(before-split.Held)),
                (batch==null?"المقترح تأجيله":"المؤجل المعتمد",Arabic.Money(split.Held)));
        }else if(held)summary=new Grid();
        else summary=CoverageMetrics(null);
        var actions=TransferActions;
        Button? change=null;
        if(held && cancelled.Count>0){
            var history=GridViewWithAmounts([1], ("شهر الاستحقاق","Month",1.5),("المبلغ المؤجل","Amount",1.2),("تاريخ الإلغاء","Date",1.4),
                ("ملفات مجهّزة","Prepared",1),("تحويلات مؤكدة","Confirmed",1));
            history.MaxHeight=210;
            history.ItemsSource=cancelled;
            history.ContextMenuOpening+=(_,e)=>{
                var source=e.OriginalSource as DependencyObject;
                var item=e.CursorLeft<0 ? history.SelectedItem as Store.CancelledContract :
                    source!=null && ItemsControl.ContainerFromElement(history,source) is DataGridRow row ? row.Item as Store.CancelledContract : null;
                e.Handled=true;
                if(item==null)return;
                history.SelectedItem=item;
                var menu=DeskOptionsButton.Menu(history);
                if(e.CursorLeft>=0)menu.Placement=PlacementMode.MousePoint;
                MenuAction(menu,"حذف الدفعة الملغاة",()=>{
                    if(!Form("حذف الدفعة الملغاة؟",Text(item.Month+"　·　"+item.Date+"　·　"+item.Amount),
                        Text("تُحذف من القائمة وتُحفظ إثباتات التنفيذ.")))return;
                    _=Working(()=>store.DeleteCancelledContract(s,item.Id),"حُذفت الدفعة الملغاة من السجل.",()=>ShowPage(DeferredTransfers),kind:ActivityKind.Execute);
                });
                FieldCopy.AddCellAction(menu,e.CursorLeft<0?FieldCopy.CurrentCellValue(history):FieldCopy.ValueAt(source),history);
                DeskOptionsButton.Open(menu);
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
                else dock.Children.Add(Text(issue??"لا توجد حصة عقود قابلة للفصل."));
                return;
            }
        }
        void CheckSource(){
            if(store.Active!=Path.GetDirectoryName(s.SourcePath))throw new IOException("تغيّرت بيانات الدفعة. أعد فتحها.");
            if(batch!=null&&s.Months.Single(m=>m.Name==month).ImportedAt!=batch.ImportedAt)
                throw new InvalidDataException("تغير استيراد الشهر بعد اعتماد الفصل. راجع المبالغ في الدفعات المؤجلة.");
        }
        var group=Choices(["الرافدين","الرشيد والمصارف الأخرى","فرع الانبار",held?"جهات تحتاج مراجعة":"جهات تحتاج مراجعة · مطابقة الكتب"]);
        group.SelectedIndex=(int)(held?deferredGroup:currentGroup);
        var fields=BatchField("المجموعة",group);
        var summaryHost=new Grid();summaryHost.Children.Add(summary);
        head.Children.Insert(0,BatchToolbar(fields,summaryHost,null,205,held?315:530,fitField:true));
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
        var live=new Lazy<A.TransferSnapshot>(()=>batch==null?plan:A.TransferPreparation.Prepare(s,month));
        var assessed=new Lazy<BookCoverage>(()=>MonthlyCoverage(bank.Value,live.Value,batch,branchBooks.Value,s,hasPayroll,items.Value,
            batch!=null && s.Months.Single(m=>m.Name==month).ImportedAt!=batch.ImportedAt));
        var warning=Text("",14,true);
        warning.TextWrapping=TextWrapping.Wrap;
        warning.SetResourceReference(TextBlock.ForegroundProperty,"SystemFillColorCriticalBrush");
        var warningText=new ScrollViewer{Content=warning,MaxHeight=122,VerticalScrollBarVisibility=ScrollBarVisibility.Auto};
        var warningPanel=Column(warningText);
        warningPanel.Visibility=Visibility.Collapsed;
        var reviewWarning=ButtonFor("مراجعة الفروقات",()=>Guard(()=>{
            coverageReturn=(month,held,(A.TransferGroup)group.SelectedIndex);
            if(held){
                currentGroup=A.TransferGroup.Unresolved;
                ShowPage(CurrentTransfers);
            }else group.SelectedIndex=(int)A.TransferGroup.Unresolved;
        }),FluentIcons.Search);
        var confirmWarning=ButtonFor("تأكيد الكتب",()=>{
            confirmedCoverageWarnings[month]=warning.Text;
            warningPanel.Visibility=Visibility.Collapsed;
            if(!held && group.SelectedIndex==(int)A.TransferGroup.Unresolved){
                var origin=coverageReturn;
                coverageReturn=null;
                if(origin is {} previous && previous.Month==month && previous.Deferred){
                    currentGroup=A.TransferGroup.Rafidain;
                    deferredGroup=previous.Group;
                    ShowPage(DeferredTransfers);
                }else group.SelectedIndex=(int)(origin?.Month==month?origin.Value.Group:A.TransferGroup.Rafidain);
            }
        },FluentIcons.Checkmark);
        var warningActions=new StackPanel{Orientation=Orientation.Horizontal};
        warningActions.Children.Add(reviewWarning);
        warningActions.Children.Add(confirmWarning);
        warningPanel.Children.Add(new CommandStrip{Content=warningActions});
        head.Children.Add(warningPanel);
        async void ShowCoverageWarning(object sender,RoutedEventArgs e){
            head.Loaded-=ShowCoverageWarning;
            try{
                var result=await Task.Run(()=>(Report:assessed.Value,Warning:CoverageWarning(assessed.Value,month)));
                if(!head.IsLoaded)return;
                if(!held){
                    summaryHost.Children.Clear();
                    var metrics=CoverageMetrics(result.Report);
                    var badge=ApprovalBadge(false,()=>{});
                    badge.Click+=async (_,_)=>{
                        if(!head.IsLoaded || !badge.IsEnabled)return;
                        badge.IsEnabled=false;
                        try{
                            CheckSource();
                            var checks=await Task.Run(()=>Store.PendingNames(s,month));
                            if(checks.FirstOrDefault(x=>x.Fingerprint!=null) is {} name){
                                if(ConfirmForm("تأكيد مجموع "+name.Name,"تأكيد المجموع فقط",new ScrollViewer{MaxWidth=600,MaxHeight=400,
                                    Content=Text(name.Details+"\nلا يوزّع التأكيد الاستقطاعات على الأشخاص ولا يعتمد الدفعة.")}))
                                    await Working(()=>store.ConfirmDeductionName(s,month,name.Fingerprint!),"تم تأكيد الاسم. أعد فحص الاعتماد.",()=>ShowPage(CurrentTransfers));
                                return;
                            }
                            if(checks.Length>0)throw new InvalidDataException("صحح المصدر وأعد استيراد الشهر.\n"+string.Join("\n",checks.Take(20).Select(x=>$"{x.Name} · {x.Reason} · المصارف {x.Banks} · الجهات {x.Agencies}")));
                            MonthlyApproval pending;
                            using(var activity=BeginActivity(ActivityKind.Execute,"جارٍ تجهيز اعتماد الدفعة…")){
                                pending=await Task.Run(()=>CaptureApproval(s,plan,batch,bank.Value,result.Report,branchBooks.Value));
                                activity.Complete();
                            }
                            if(!head.IsLoaded||Path.GetDirectoryName(s.SourcePath)!=store.Active)return;
                            if(pending.Warnings.Length>0){
                                var message=string.Join("\n",new[]{result.Warning}.Concat(pending.Warnings).Where(v=>v.Length>0));
                                if(!ConfirmForm("مراجعة اعتماد الدفعة","اعتماد مع التنبيهات",new ScrollViewer{MaxWidth=540,MaxHeight=260,
                                    Content=Text(message.Length>0?message:"توجد بنود تحتاج مراجعة.")})){
                                    group.SelectedIndex=(int)A.TransferGroup.Unresolved;return;
                                }
                            }
                            await Working(()=>store.ChangeApproval(s,pending,false),"اعتُمدت الدفعة الشاملة.",()=>ShowPage(CurrentTransfers));
                        }catch(Exception ex){Error(ex);}finally{badge.IsEnabled=true;}
                    };
                    AddApprovalBadge(metrics,badge);summaryHost.Children.Add(metrics);
                }
                warning.Text=result.Warning;
            }
            catch(Exception ex){
                if(!head.IsLoaded)return;
                if(!held){summaryHost.Children.Clear();summaryHost.Children.Add(Text("تعذّرت مطابقة مبالغ الشهر",14,true));}
                Status.Text="تعذّرت مطابقة كتب "+month+" · "+ex.Message;return;
            }
            if(!head.IsLoaded || confirmedCoverageWarnings.GetValueOrDefault(month)==warning.Text)return;
            confirmedCoverageWarnings.Remove(month);
            warningPanel.Visibility=warning.Text.Length>0?Visibility.Visible:Visibility.Collapsed;
        }
        head.Loaded+=ShowCoverageWarning;
        void Draw(){
            var g=(A.TransferGroup)group.SelectedIndex;
            if(held)deferredGroup=g;else currentGroup=g;
            var bankGroup=g is A.TransferGroup.Rafidain or A.TransferGroup.OtherBanks;
            var marker=(held?"deferred":"current")+"|group|"+System.Text.Json.JsonNamingPolicy.CamelCase.ConvertName(g.ToString());
            var rows=plan.Entries.Where(e=>e.Group==g).ToArray();
            bool branch=g==A.TransferGroup.Anbar;
            body.Children.Clear();
            var table=GridViewWithAmounts([3,4], (branch?"الكتاب / الجهة":"الجهة","Title",1.8),("مصدر المبلغ","Source",1.6),("المصرف","Entry.Account.Branch",1.35),
                ("قبل الفصل","Original",.9),("مبلغ الدفعة","Amount",.9),("المراجعة","Issues",1.45));
            if(batch==null)table.Columns.RemoveAt(3);
            if(!branch)table.Columns.RemoveAt(1);
            body.Children.Add(table);
            actions.Children.Clear();TransferIcons.Children.Clear();
            if(change!=null)AddBatchAction(actions,change);

            bool coverage=!held && g==A.TransferGroup.Unresolved;
            reviewWarning.Visibility=coverage?Visibility.Collapsed:Visibility.Visible;
            info.ClearValue(TextBlock.ForegroundProperty);
            if(coverage){
                body.Children.Clear();
                CoverageDesk(body,info,s,month,batch,branchBooks.Value,live.Value,bank.Value,assessed.Value);
                return;
            }
            async void ReviewContracts(){
                try{CheckSource();await ReviewContractAmount(s,bank.Value,true);}
                catch(OperationCanceledException){}
                catch(Exception ex){Error(ex);}
            }
            void CheckGroup(){
                CheckSource();
                if(batch==null)foreach(var item in plan.Entries.Where(x=>x.Group==g))
                    Store.RequireExclusive(s,item,plan);
            }
            void PreviewBook(IndividualBook book){
                CheckSource();
                if(book.Id=="contracts" && batch==null && !held &&
                    (bank.Value.ContractOverrideStale || bank.Value.UnreviewedContractNominal>0)){
                    ReviewContracts();return;
                }
                OpenIndividual(s,plan,batch,held,book,BookCommand.Preview);
            }
            var accountLinks=A.TransferPreparation.SettingDictionary(s,"transferPayrollAccountLinks");
            if(branch){
                var list=branchBooks.Value.Select(book=>BookRow(book,s,month,batch,originals,hasPayroll,bank,items)).ToArray();
                table.ItemsSource=list;
                IndividualBook? SelectedBook()=>(table.SelectedItem as TransferRow)?.Book is {NeedsLink:false,Id:not "entry_only"} book?book:null;
                PrintPreviewShortcut.Enable(table,"معاينة الكتاب المحدد",()=>{
                    if(SelectedBook() is {} book)Guard(()=>PreviewBook(book));
                },()=>SelectedBook()!=null);
                System.Windows.Automation.AutomationProperties.SetName(table,"كتب فردية");
                info.Text="عدد الجهات والكتب　"+list.Length+"　·　مجموع مبالغ المجموعة　"+Arabic.Money(list.DistinctBy(row=>row.Entry?.Id??row.Book?.Id).Sum(row=>row.Value??0));
                var withoutAmount=list.Count(row=>row.Value==null);
                if(withoutAmount>0)info.Text+="　·　بلا مبلغ محدّد　"+withoutAmount;
                table.MouseDoubleClick+=(_,e)=>{
                    var clicked=IndividualPreviewRow(table,e);
                    if(clicked?.Book is not {} book)return;
                    table.SelectedItem=clicked;
                    e.Handled=true;
                    Guard(()=>PreviewBook(book));
                };
            }else{
                table.ItemsSource=rows.Select(e=>{
                    var notes=A.TransferPreparation.Issues(e).ToList();
                    if(e.Account is {} account && accountLinks.ContainsKey(A.TransferPreparation.AccountLinkKey(e)) &&
                        A.PayrollAnalysis.Normalize(e.Title)!=A.PayrollAnalysis.Normalize(account.Entity))
                        notes.Add("الحساب المرتبط: "+account.Entity);
                    return new TransferRow(e,null,e.Title,"",originals.GetValueOrDefault(e.Id,e.Amount),e.Amount,string.Join("، ",notes));
                }).ToArray();
                info.Text="عدد الجهات والبنود　"+rows.Length+"　·　مجموع المجموعة　"+Arabic.Money(rows.Sum(e=>e.Amount));
            }
            void OpenActions(DataGridRow row,PlacementMode placement,Button? trigger=null,string? cellValue=null){
                if(row.Item is not TransferRow transferRow || ItemsControl.ItemsControlFromItemContainer(row)!=table)return;
                table.SelectedItem=row.Item;
                var menu=new ContextMenu{FlowDirection=FlowDirection.RightToLeft,PlacementTarget=row,Placement=placement};
                var book=transferRow.Book;
                if(book!=null && book.Id!="entry_only"){
                    bool contracts=book.Id=="contracts" && batch==null && !held && bank.Value.ContractCount>0;
                    bool needsReview=contracts && (bank.Value.ContractOverrideStale || bank.Value.UnreviewedContractNominal>0);
                    if(contracts)MenuAction(menu,bank.Value.ApprovedContractTotal.HasValue?"تعديل المبلغ ومعاينة الكتاب":"اعتماد المبلغ ومعاينة الكتاب",ReviewContracts);
                    if(!needsReview)MenuAction(menu,"معاينة الكتاب",()=>PreviewBook(book),!book.NeedsLink);
                    MenuAction(menu,"تصدير الكتاب",()=>{CheckSource();OpenIndividual(s,plan,batch,held,book,BookCommand.Export);},!book.NeedsLink && !needsReview);
                    if(book.Id=="split")
                        MenuAction(menu,"تعديل وتصدير كتاب هذه الدفعة",()=>{CheckSource();OpenIndividual(s,plan,batch,held,book,BookCommand.EditForExport);});
                    else MenuAction(menu,"تعديل الكتاب",()=>{CheckSource();OpenIndividual(s,plan,batch,held,book,BookCommand.Edit);});
                }
                if(batch==null && book!=null && LinkableBooks.Contains(book.Id))
                    MenuAction(menu,"ربط جهة بالكتاب",()=>LinkBook(s,book,rows,book.Entry));
                if(batch==null && book?.Entry is {} entry && entry.Id.StartsWith("deduction|"))
                    MenuAction(menu,"ربط الجهة بكتاب",()=>ChooseBookForEntry(s,entry,rows));
                if(batch==null && book is {Id:"entry_only",Entry:{Account:not null} candidate} && A.TransferPreparation.Issues(candidate).Count==0)
                    MenuAction(menu,"إنشاء كتاب لهذه الجهة",()=>{CheckSource();CreateBeneficiaryLetter(s,plan,candidate);});
                if(batch==null && transferRow.Entry is {} linkedEntry &&
                    accountLinks.TryGetValue(A.TransferPreparation.AccountLinkKey(linkedEntry),out var linked))
                    MenuAction(menu,"فك ربط الحساب",()=>{CheckSource();UnlinkAccount(s,linkedEntry,linked,route);});
                if(!held && transferRow.Entry is {} accountEntry)
                    MenuAction(menu,batch==null?"تعديل الحساب وربط الجهة":"حساب الجهة للتحويلات اللاحقة",()=>{
                        var live=batch==null?plan:A.TransferPreparation.Prepare(s,month);
                        TransferAccounts(s,live,live.Entries.SingleOrDefault(e=>e.Id==accountEntry.Id),batch!=null);
                    });
                FieldCopy.AddCellAction(menu,cellValue,row);
                if(menu.Items.Count==0)return;
                row.ContextMenu=menu;
                menu.Closed+=(_,_)=>{if(ReferenceEquals(row.ContextMenu,menu))row.ClearValue(ContextMenuProperty);};
                DeskOptionsButton.Open(menu,trigger);
            }
            DeskOptionsButton.AddTo(table,(row,anchor)=>OpenActions(row,PlacementMode.Bottom,anchor));
            DataGridCell? pressedCell=null;
            TransferRow? pressedItem=null;
            Point pressPoint=default;
            DataGridCell? HitCell(DependencyObject? hit){
                for(var element=hit;element!=null && element!=table;element=ElementTree.Parent(element))
                    if(element is DeskOptionsButton)return null;
                    else if(element is DataGridCell cell)return cell;
                return null;
            }
            table.AddHandler(Mouse.PreviewMouseDownEvent,new MouseButtonEventHandler((_,e)=>{
                if(e.ChangedButton!=MouseButton.Right)return;
                pressPoint=e.GetPosition(table);
                pressedCell=HitCell(e.OriginalSource as DependencyObject);
                pressedItem=pressedCell?.DataContext as TransferRow;
            }),true);
            table.AddHandler(Mouse.MouseUpEvent,new MouseButtonEventHandler((_,e)=>{
                if(e.ChangedButton!=MouseButton.Right || pressedCell==null)return;
                var cell=pressedCell;var clicked=pressedItem;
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
                    table.CurrentCell=new DataGridCellInfo(clicked,cell.Column);
                    OpenActions(row,PlacementMode.MousePoint,cellValue:FieldCopy.ValueAt(cell));
                },System.Windows.Threading.DispatcherPriority.Input);
            }),true);
            table.ContextMenuOpening+=(_,e)=>{
                if(e.CursorLeft<0 && table.SelectedItem!=null && table.ItemContainerGenerator.ContainerFromItem(table.SelectedItem) is DataGridRow row){
                    e.Handled=true;OpenActions(row,PlacementMode.Bottom,cellValue:FieldCopy.CurrentCellValue(table));
                }else if(HitCell(e.OriginalSource as DependencyObject)!=null)e.Handled=true;
            };
            table.PreviewKeyDown+=(_,e)=>{
                if(e.Key==Key.Enter && table.SelectedItem!=null && table.ItemContainerGenerator.ContainerFromItem(table.SelectedItem) is DataGridRow row){
                    e.Handled=true;OpenActions(row,PlacementMode.Bottom);
                }
            };
            if(batch!=null){
                var category=System.Text.Json.JsonNamingPolicy.CamelCase.ConvertName(g.ToString());
                var before=(categoryBefore?.GetValueOrDefault(category)??0)+(branch?batch.Guarantee:0);
                var portion=rows.Sum(e=>e.Amount)+(branch&&held?batch.Guarantee:0);
                info.Text="قبل الفصل　"+Arabic.Money(before)+"　·　"+(held?"المؤجل":"الحالي")+"　"+Arabic.Money(portion)+
                    (branch?"　·　قيود التحويل وضمان العقود":"");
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
            var groupTools=new StackPanel{Orientation=Orientation.Horizontal};
            if(bankGroup && rows.Length>0){
                var export=TransferTool("CSV",FluentIcons.Save,()=>{
                    CheckGroup();
                    var portion=held?DeferredTransfers:batch==null?CurrentTransfers:"الدفعة الحالية";
                    var filename=$"تحويل {group.SelectedItem} - {portion} - {month}";
                    DateTimeOffset exportedAt=default;
                    byte[] Generate(){
                        exportedAt=DateTimeOffset.UtcNow;
                        return A.GroupLetterPreparation.Prepare(plan,g,A.BankReconciliation.BaghdadDay(exportedAt)).Csv;
                    }
                    _=SaveFile(filename,"csv",Generate,
                        batch==null?null:()=>store.UpdateBatch(s,month,prepared:marker,date:exportedAt.UtcDateTime),
                        batch==null?null:()=>ShowPage(route));
                },caption:"CSV");
                export.ToolTip="تصدير ملف CSV للمجموعة";
                groupTools.Children.Add(export);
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
                var gear=TransferTool(label,FluentIcons.Settings,()=>{
                    var live=batch==null?plan:A.TransferPreparation.Prepare(s,month);
                    var selected=(table.SelectedItem as TransferRow)?.Entry;
                    TransferAccounts(s,live,live.Entries.FirstOrDefault(e=>e.Id==selected?.Id),batch!=null);
                });
                groupTools.Children.Add(gear);
            }
            var linkedLetters=Store.LetterLibrary(s).Where(t=>t.TransferLink!=null && rows.Any(e=>A.TemplateLetterPdf.MatchesBeneficiary(t,e) && (t.TransferLink.EntryId==null || t.TransferLink.EntryId==e.Id))).ToArray();
            if(linkedLetters.Length>0){
                var linkedMenu=OptionsButton(menu=>{
                    foreach(var letter in linkedLetters){
                        MenuAction(menu,letter.Title,()=>{
                            CheckSource();
                            OpenIndividual(s,plan,batch,held,new IndividualBook(letter.Title,"beneficiary",null,letter),BookCommand.Preview);
                        });
                    }
                },FluentIcons.Link);
                linkedMenu.ToolTip="الكتب المرتبطة";System.Windows.Automation.AutomationProperties.SetName(linkedMenu,"الكتب المرتبطة");
                AddBatchAction(actions,linkedMenu,"الكتب المرتبطة");
            }
            if(bankGroup){
                var id=g==A.TransferGroup.Rafidain?"rafidain_group":"other_banks_group";
                var preview=TransferTool("معاينة كتاب المجموعة",FluentIcons.Eye,()=>{
                    CheckGroup();
                    var source=s;
                    byte[] Render(A.LetterTemplate book)=>A.GroupLetterPdf.Generate(A.GroupLetterPreparation.Prepare(plan,g,A.BankReconciliation.BaghdadDay(DateTimeOffset.UtcNow)),
                        book.Style(),LetterFont(),Fonts().Bold,Logo());
                    _=PreviewTransferLetter(BookTitles[id],()=>Render(Builtin(source,id)),edit:async ()=>{
                        source=await SaveEditedLetter(source,month,id,render:Render)??source;
                    });
                });
                PrintPreviewShortcut.Enable(preview);
                preview.IsEnabled=rows.Length>0;groupTools.Children.Add(preview);
            }
            if(groupTools.Children.Count>0){
                var frame=new Border{Child=groupTools,CornerRadius=new CornerRadius(21),Padding=new Thickness(2),
                    BorderThickness=new Thickness(1),VerticalAlignment=VerticalAlignment.Center,SnapsToDevicePixels=true};
                frame.SetResourceReference(Border.BackgroundProperty,"DeskGlassFill");
                frame.SetResourceReference(Border.BorderBrushProperty,"DeskTransferTabOutline");
                TransferIcons.Children.Add(frame);
            }
        }
        group.SelectionChanged+=(_,_)=>Guard(Draw);
        Draw();
    }

    void ShowSplitReview(DockPanel dock,StackPanel head,ContractBatch proposal){
        head.Children.Add(Text("الكتب المتأثرة بفصل العقود",16,true));
        var impacts=ContractLetterImpact.For(proposal);
        var letters=GridViewWithAmounts([1,2,3], ("الكتاب","Title",1.7),("قبل الفصل","Original",1),("المؤجل","Held",1),("بعد الفصل","Current",1));
        var impactRows=impacts.Select(i=>new{Impact=i,i.Title,Original=Arabic.Money(i.Before),Held=Arabic.Money(i.Deferred),Current=Arabic.Money(i.Current)}).ToArray();
        letters.ItemsSource=impactRows;
        System.Windows.Automation.AutomationProperties.SetName(letters,"الكتب المتأثرة بفصل العقود");
        var recipients=GridViewWithAmounts([1], ("الجهة أو البند","Title",2),("حصتها المؤجلة","Value",1));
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
        if(!InputForm("ربط جهة بالكتاب","حفظ الربط",Text(BookTitles[book.Id],16,true),Labeled("جهة التنفيذ",list,350)))return;
        if(list.SelectedItem is not A.TransferEntry entity)throw new InvalidDataException("اختر جهة التنفيذ.");
        SaveBookLink(s,book.Id,entity,rows);
    }

    void SaveBookLink(A.BackupSnapshot source,string book,A.TransferEntry entry,A.TransferEntry[] rows){
        string revision="";
        var previous=Store.LinkedBooks(source,entry,rows).Where(x=>x.Id!=book).ToArray();
        if(previous.Length>0 && !ConfirmForm("استبدال الكتاب المرتبط","استبدال",Text(entry.Title+" · "+Arabic.Money(entry.Amount)),
                Text(string.Join("، ",previous.Select(x=>BookTitles.GetValueOrDefault(x.Id,x.Title)))+" ← "+BookTitles[book])))return;
        _=Working(()=>revision=store.LinkIndividual(source,book,entry,rows,previous.Length>0),"جارٍ تحديث كتب الشهر…",()=>{
            savedBookSelection=(revision,entry.Month,book,entry.Id);
            ShowPage(CurrentTransfers);
        });
    }

    void UnlinkAccount(A.BackupSnapshot s,A.TransferEntry entry,string linked,string route){
        var name=entry.Account?.Entity??s.Accounts.FirstOrDefault(a=>A.PayrollAnalysis.Normalize(a.Entity)==linked)?.Entity??linked;
        if(!ConfirmForm("فك ربط الحساب","فك الربط",
            Text("مصدر المبلغ: "+entry.Title),Text("الحساب المرتبط: "+name),
            Text("سيُعاد تحديد الحساب من اسم المصدر. إذا لم يوجد حساب مطابق، يظهر القيد للمراجعة.")))return;
        _=Working(()=>store.UnlinkTransferAccount(s,entry,linked),"فُكّ الربط وأُعيد توزيع القيود.",()=>ShowPage(route));
    }

    async void CreateBeneficiaryLetter(A.BackupSnapshot source,A.TransferSnapshot plan,A.TransferEntry entry){
        if(entry.Group!=A.TransferGroup.Anbar || entry.Account is not {} account || A.TransferPreparation.Issues(entry).Count!=0)
            throw new InvalidDataException("راجع بيانات الجهة وحسابها في فرع الأنبار.");
        Store.RequireExclusive(source,entry,plan);
        if(Store.LinkedBooks(source,entry,plan.Entries).Count>0)throw new InvalidDataException("يوجد كتاب مرتبط بالفعل بهذا البند.");
        var number=string.IsNullOrWhiteSpace(account.Iban)?A.TransferPreparation.LocalAccount(account)!:account.Iban;
        var defaults=Store.LetterDefaults(source,account.Entity,number);
        var standard=Builtin(source,"rafidain_group");
        var formats=new[]{standard}.Concat(Store.LetterLibrary(source)).ToArray();
        var picker=Choices(new[]{"قالب الكتاب المعتمد"}.Concat(formats.Skip(1).Select(t=>t.Title)).ToArray());
        picker.SelectedIndex=0;
        if(!InputForm("إنشاء كتاب لهذه الجهة","فتح المحرّر",Text(entry.Title),Labeled("تنسيق الكتاب",picker,320)))return;
        var style=formats[picker.SelectedIndex];
        var book=new A.LetterTemplate{
            Title=entry.Title,Recipient=account.Branch,Body=A.LetterTemplate.LinkedBody,Account=number,
            TransferLink=new(account.Entity,account.Branch,entry.Id,IndividualOnly:true),Header=picker.SelectedIndex==0?Store.CustomLetterHeading(source,new A.LetterTemplate()).Header:style.Header,Number=standard.Number,
            FirstSigner=style.FirstSigner,SecondSigner=style.SecondSigner,ThirdSigner=style.ThirdSigner,
            Footer=defaults?.Copies??standard.Footer,Attachments=defaults?.Attachments,
            BodyAlignment=style.BodyAlignment,BodySpacing=style.BodySpacing,BodyKashida=style.BodyKashida,BodyBold=style.BodyBold,
            FontSizes=style.FontSizes,SignatureVerticalOffset=style.SignatureVerticalOffset,SignatureHorizontalOffset=style.SignatureHorizontalOffset,
            OpeningText=style.OpeningText,ClosingText=style.ClosingText
        };
        try{
            await SaveEditedLetter(source,plan.Month,"custom",book,t=>A.TemplateLetterPdf.Custom(t,source,plan.Month,DocumentFonts(),plan),checkPdf:true);
        }catch(Exception ex){Error(ex);}
    }

    void TransferAccounts(A.BackupSnapshot s,A.TransferSnapshot plan,A.TransferEntry? selected,bool frozen)
    {
        var payer=A.TransferPreparation.Payer(s);
        if(string.IsNullOrWhiteSpace(payer.Name)||!A.TransferPreparation.ValidIban(payer.Iban)){
            if(ConfirmForm("بيانات الدافع ناقصة","إعدادات كشف البنك",Text("أكمل اسم الجهة الدافعة وآيبانها قبل الربط."))){
                var edit=EditBankSettings(plan.Month,payer.Name,payer.Iban,A.GroupLetterSettingsReader.BankCommittee(s),null,[],null);
                if(edit is {} values){
                    var (who,ibanValue,names,_,_)=values;
                    _=Working(()=>store.SaveBankStatementSettings(s,plan.Month,null,who,ibanValue,names),"حُفظ الدافع. أعد اختيار المستفيد.",()=>ShowPage(CurrentTransfers));
                }
            }
            return;
        }
        var name=new TextBox{Text=payer.Name,IsReadOnly=true};var iban=new TextBox{Text=payer.Iban,IsReadOnly=true};
        var saved=new ComboBox{ItemsSource=s.Accounts,DisplayMemberPath="Entity"};var entity=new TextBox();var branch=new TextBox();var bic=new TextBox();var beneficiary=new TextBox();var local=new TextBox();
        saved.SelectionChanged+=(_,_)=>{if(saved.SelectedItem is A.ExecutionAccount a){entity.Text=a.Entity;branch.Text=a.Branch;bic.Text=a.Swift;beneficiary.Text=a.Iban;local.Text=a.LocalAccount??"";}};
        var entries=plan.Entries;var link=new ComboBox{ItemsSource=entries,DisplayMemberPath="Title"};
        link.SelectedItem=selected;
        if(selected?.Account!=null)saved.SelectedItem=s.Accounts.FirstOrDefault(a=>a.Entity==selected.Account.Entity);
        if(!InputForm(frozen?"تعديل الحساب للدفعات اللاحقة · الدفعة المفصولة محفوظة":"تعديل الحساب وربط الجهة","متابعة",Bar(Labeled("الجهة الدافعة",name,250),Labeled("آيبان الجهة الدافعة",iban,250)),
            FilterBar(("اختيار حساب محفوظ",saved,1),("ربط ببند أو جهة",link,1)),Bar(Labeled("اسم حساب المستفيد",entity,250),Labeled("المصرف والفرع",branch,250)),Bar(Labeled("آيبان المستفيد",beneficiary,240),Labeled("SWIFT",bic,120),Labeled("الحساب المحلي",local,145))))return;
        if(link.SelectedItem!=null&&string.IsNullOrWhiteSpace(entity.Text))throw new InvalidDataException("اختر حساباً محفوظاً أو أدخل بيانات حساب المستفيد للربط.");
        var accounts=s.Accounts.ToList();Dictionary<string,string>? links=null;
        if(entity.Text.Trim().Length>0){
            var a=AccountDirectory.Account(entity.Text,branch.Text,beneficiary.Text,bic.Text,local.Text);
            if(saved.SelectedItem is A.ExecutionAccount old&&old.Entity!=a.Entity)throw new InvalidDataException("احتفظ باسم الحساب لتعديل بياناته.");
            var group=A.TransferPreparation.Classify(a);if(group==A.TransferGroup.Unresolved||(group==A.TransferGroup.Anbar?A.TransferPreparation.LocalAccount(a)==null:!A.TransferPreparation.ValidIban(a.Iban)||!A.TransferPreparation.ValidSwift(a.Swift)))throw new InvalidDataException("راجع الفرع ورموز الحساب.");
            accounts.RemoveAll(x=>A.PayrollAnalysis.Normalize(x.Entity)==A.PayrollAnalysis.Normalize(a.Entity));accounts.Add(a);
            if(link.SelectedItem is A.TransferEntry item)links=new(){{A.TransferPreparation.AccountLinkKey(item),A.PayrollAnalysis.Normalize(a.Entity)}};
        }
        var edits=accounts.Except(s.Accounts).Select(a=>new Store.AccountEdit(s.Accounts.SingleOrDefault(x=>A.PayrollAnalysis.Normalize(x.Entity)==A.PayrollAnalysis.Normalize(a.Entity)),a)).ToArray();
        if(edits.Length>0 && !ReviewAccounts(s,edits))return;
        _=Working(()=>store.SaveAccountEdits(s,edits,links),"حُفظت الحسابات.",()=>ShowPage(CurrentTransfers));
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
