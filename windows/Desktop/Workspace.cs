using System.IO;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Input;
using System.Windows.Data;
using Microsoft.Win32;
using A=SalaryDesktop.Core;

namespace AnbarPayroll.Desktop;
public partial class MainWindow
{
    const string FundingName="المصروفات", CommandName="استقطاعات القيادة", TrustName="أمانات الرواتب", HealthName="الرعاية الصحية", FundName="صندوق الشهداء", AuditName="تدقيق الرواتب", SearchName="البحث الشامل", TransfersName="تحويلات مالية";
    const string TaxName="أمانات ضريبية";
    const string FoodName="شركة عراق الجوال";
    static readonly string[] WorkPages=[GroupAgencyName,CommandName,WorkReports.ContractGuaranteeTitle,TrustName,HealthName,FundName,FoodName,TaxName,LeaveName,BankCsvName,AuditName,SearchName,TransfersName];
    const string VarianceName="فروقات المصروفات";
    void OpenExpenseVariance()
    {
        if(SelectedMonth is not {} selected || store.Active is not {} revision){
            Status.Text="اختر شهر العمل لعرض فروقات المصروفات.";return;
        }
        var names=months.Select(m=>m.Name).ToArray();
        var from=Choices(names);var to=Choices(names);
        from.SelectedItem=months.FirstOrDefault(m=>m.Key==A.MonthNames.Previous(selected.Name))?.Name;
        to.SelectedItem=selected.Name;
        var all=new CheckBox{Content="عرض الكل",VerticalAlignment=VerticalAlignment.Center,Margin=new Thickness(8)};
        var fields=Bar(Labeled("من شهر",from,158),Labeled("إلى شهر",to,158),all);
        async Task<Statement> Prepare(){
            if(from.SelectedItem is not string first || to.SelectedItem is not string second)
                throw new InvalidDataException("اختر شهرين محفوظين للمقارنة.");
            bool includeAll=all.IsChecked==true;
            if(first==second)throw new InvalidDataException("اختر شهرين مختلفين للمقارنة.");
            var result=await Task.Run(()=>WorkReports.ExpenseVariance(store.Snapshot(first,second),first,second,includeAll));
            if(revision!=store.Active)throw new InvalidDataException("تغيّرت البيانات. أعد فتح الكشف.");
            return result;
        }
        var window=new ReportWindow(VarianceName,fields,Prepare){Owner=this};
        from.SelectionChanged+=(_,_)=>window.RefreshStatement();
        to.SelectionChanged+=(_,_)=>window.RefreshStatement();
        all.Click+=(_,_)=>window.RefreshStatement();
        window.ShowDialog();
    }
    int expenseRequest;
    async Task OpenExpenses()
    {
        if(SelectedMonth?.Name is not {} month || store.Active is not {} revision){
            Status.Text="اختر شهراً محفوظاً لعرض المصروفات.";
            return;
        }
        int request=++expenseRequest,origin=generation;
        bool Current()=>IsLoaded && request==expenseRequest && generation==origin && store.Active==revision && SelectedMonth?.Name==month;
        var pending=new Border{Child=new DataLoadingState("جارٍ تجهيز كشف المصروفات…")};
        pending.SetResourceReference(Border.BackgroundProperty,"DeskPaper");
        CanvasArea.Children.Add(pending);
        try{
            var report=await Task.Run(()=>WorkReports.Expenses(store.Snapshot(month),month));
            if(!Current())return;
            CanvasArea.Children.Remove(pending);
            Status.Text="المصروفات · "+month;
            new ReportWindow(report){Owner=this}.ShowDialog();
        }catch(Exception ex){if(Current())Error(ex);}
        finally{CanvasArea.Children.Remove(pending);}
    }
    static A.ReportAssets Fonts()
    {
        string dir=Environment.GetFolderPath(Environment.SpecialFolder.Fonts);
        return new(File.ReadAllBytes(Path.Combine(dir,"arial.ttf")),File.ReadAllBytes(Path.Combine(dir,"arialbd.ttf")),null);
    }
    Button PreviewButton(string title,Func<Task<byte[]>> prepare,Func<bool>? current=null,string caption="معاينة الكشف",Func<byte[]>? excel=null,bool primary=false,Func<string>? archiveTitle=null,Action<ReportWindow>? configurePreview=null)
    {
        Button button = ButtonFor(caption,()=>{}, FluentIcons.Eye,primary);
        button.Click += async (_,_) => {
            button.IsEnabled = false;
            try {
                await ShowPreparedPreview(button,archiveTitle?.Invoke()??title,prepare,current,excel,archiveTitle!=null,configurePreview);
            } finally {
                button.IsEnabled = true;
            }
        };
        return PrintPreviewShortcut.Enable(button,caption=="معاينة الكشف"?title:caption);
    }
    async Task ShowPreparedPreview(FrameworkElement anchor,string title,Func<Task<byte[]>> prepare,Func<bool>? current,Func<byte[]>? excel=null,bool archiveCopy=false,Action<ReportWindow>? configurePreview=null)
    {
        try{
            var bytes=await prepare();
            if(anchor.IsLoaded && (current?.Invoke()??true)){
                var preview=new ReportWindow(bytes,title,excel:excel,archiveCopy:archiveCopy){Owner=Window.GetWindow(anchor)};
                configurePreview?.Invoke(preview);
                preview.ShowDialog();
            }
        }catch(Exception ex){if(anchor.IsLoaded && (current?.Invoke()??true))Error(ex);}
    }
    async Task SaveFile(string name,string ext,Func<byte[]> generate,Action? record=null,Action? finish=null,Window? owner=null)
    {
        var dialog=new SaveFileDialog{Filter=ext+"|*."+ext,FileName=name,DefaultExt=ext};if(dialog.ShowDialog(owner??this)!=true)return;
        await Working(()=>{var bytes=generate();if(bytes.Length==0)throw new InvalidDataException("الملف فارغ.");
            string temp=dialog.FileName+"."+Guid.NewGuid().ToString("N")+".tmp";
            try{File.WriteAllBytes(temp,bytes);record?.Invoke();File.Move(temp,dialog.FileName,true);}finally{if(File.Exists(temp))File.Delete(temp);}
        },"حُفظ الملف.",finish);
    }
    Task Working(Action action,string message,Action? finish=null,string? syncNote=null,ActivityKind kind=ActivityKind.Save)
        =>Working(_=>action(),message,finish,syncNote,kind);

    async Task Working(Action<IProgress<double>> action,string message,Action? finish=null,string? syncNote=null,ActivityKind kind=ActivityKind.Save)
    {
        if(busy || syncing){DeskMessage.Show(this,"أكمل عملية البيانات الجارية ثم أعد المحاولة.","عملية جارية");return;}
        var origin=generation;
        if(syncNote=="import")kind=ActivityKind.Import;
        var progress=BeginActivity(kind,kind switch{ActivityKind.Import=>"جارٍ استيراد البيانات…",ActivityKind.Save=>"جارٍ حفظ البيانات…",ActivityKind.Upload=>"جارٍ رفع النسخة…",_=>"جارٍ تنفيذ العملية…"});
        busy=true;
        Exception? failure=null;
        try{
            if(syncNote!=null)await MarkWorkspacePoint(syncNote);
            var measured=new Progress<double>(value=>progress.Report(progress.Label,value));
            await Task.Run(()=>action(measured));
            progress.Complete();
        }catch(OperationCanceledException ex){progress.Cancel();failure=ex;}
        catch(Exception ex){failure=ex;}finally{busy=false;progress.Dispose();}
        if(failure!=null){Error(failure);return;}
        try{
            if(origin==generation && !SearchIsOpen)finish?.Invoke();
            else if(finish!=null && !string.IsNullOrEmpty(message)){Reload(preservePeriod:true);RefreshBackgroundPage();}
            Status.Text=message;
        }catch(Exception ex){Error(ex);}
    }
    bool Form(string title,params FrameworkElement[] fields)=>ConfirmForm(title,"متابعة",fields);
    bool ConfirmForm(string title,string accept,params FrameworkElement[] fields)
        => ConfirmFormFor(this,title,accept,fields);
    bool ConfirmFormFor(Window owner,string title,string accept,params FrameworkElement[] fields)
        => ShowForm(owner,title,accept,false,fields);
    bool InputForm(string title,string accept,params FrameworkElement[] fields)
        => ShowForm(this,title,accept,true,fields);
    bool ShowForm(Window owner,string title,string accept,bool acceptOnEnter,params FrameworkElement[] fields)
    {
        var dialog=new ActionWindow{Title=title,Owner=owner,MaxHeight=SystemParameters.WorkArea.Height*.9,SizeToContent=SizeToContent.WidthAndHeight,WindowStartupLocation=WindowStartupLocation.CenterOwner,FlowDirection=FlowDirection.RightToLeft};
        var stack=new StackPanel();foreach(var f in fields)stack.Children.Add(f);
        stack.Children.Add(CommandRow(ButtonFor(accept,()=>dialog.DialogResult=true,FluentIcons.Checkmark,true,acceptOnEnter:acceptOnEnter),ButtonFor("إلغاء",()=>dialog.DialogResult=false)));
        dialog.Content=new ScrollViewer{Content=DialogBody(stack),HorizontalScrollBarVisibility=ScrollBarVisibility.Auto,VerticalScrollBarVisibility=ScrollBarVisibility.Auto};return dialog.ShowDialog()==true;
    }
    string? auditFilter;
    delegate void ResultFeedback(string text,bool searching=false);
    static ResultFeedback AddSearchResults(DockPanel dock,DataGrid list)
    {
        var results=new Grid();
        results.Children.Add(list);
        var icon=Glyph(FluentIcons.Search);
        icon.HorizontalAlignment=HorizontalAlignment.Center;
        var message=Text("",16,true);
        message.TextAlignment=TextAlignment.Center;
        message.Margin=new Thickness(0,6,0,0);
        var loading=new DataLoadingState("جارٍ البحث…"){Visibility=Visibility.Collapsed};
        results.Children.Add(loading);
        var feedback=Column(icon,message);
        feedback.HorizontalAlignment=HorizontalAlignment.Center;
        feedback.VerticalAlignment=VerticalAlignment.Center;
        feedback.IsHitTestVisible=false;
        feedback.Visibility=Visibility.Collapsed;
        results.Children.Add(feedback);
        dock.Children.Add(new SectionDivider());
        dock.Children.Add(results);
        return (text,searching)=>{
            message.Text=text;
            loading.Visibility=searching?Visibility.Visible:Visibility.Collapsed;
            feedback.Visibility=text.Length==0 || searching?Visibility.Collapsed:Visibility.Visible;
        };
    }
    TextBox SearchAll(Grid? overlay=null,Store.PersonSource scope=Store.PersonSource.All)
    {
        const string prompt="ابحث بالاسم أو اسم الأم أو الرقم الإحصائي أو الجهة أو الإضبارة";
        var dock=new DockPanel();var input=new TextBox{MinHeight=40,VerticalContentAlignment=VerticalAlignment.Center,Background=System.Windows.Media.Brushes.Transparent,BorderThickness=new Thickness(0),Padding=new Thickness(3,0,3,0)};
        System.Windows.Automation.AutomationProperties.SetName(input,prompt);
        input.ToolTip=prompt;
        var title=Text("نتائج البحث",14,true);
        title.Margin=new Thickness(16,0,8,0);
        var searchBar=new DockPanel{LastChildFill=true};
        System.Windows.Automation.AutomationProperties.SetAutomationId(searchBar,"ReportFilterRow");
        var icon=Glyph(FluentIcons.Search,besideText:true);DockPanel.SetDock(icon,Dock.Left);searchBar.Children.Add(icon);
        DockPanel.SetDock(title,Dock.Right);searchBar.Children.Add(title);searchBar.Children.Add(input);
        var top=Box(searchBar,"DeskGlassFill");
        top.CornerRadius=new CornerRadius(24);
        top.Padding=new Thickness(16,3,12,3);
        top.SetResourceReference(Border.BorderBrushProperty,"DeskGlassEdge");
        input.GotKeyboardFocus+=(_,_)=>top.SetResourceReference(Border.BorderBrushProperty,"DeskAccentInk");
        input.LostKeyboardFocus+=(_,_)=>top.SetResourceReference(Border.BorderBrushProperty,"DeskGlassEdge");
        DockPanel.SetDock(top,Dock.Top);dock.Children.Add(top);

        var list=GridViewWithAmounts([1],("مصادر المطابقة","Sources",1.15),("أمانات الرواتب","TrustText",1.15));
        list.RowHeight=double.NaN;list.MinRowHeight=52;
        void AddDetail(int index,string header,string template,string field,string copyField,double width){
            list.Columns.Insert(index,new DataGridTemplateColumn{Header=header,CellTemplate=(DataTemplate)FindResource(template),
                SortMemberPath=field,ClipboardContentBinding=new Binding(copyField),Width=new DataGridLength(width,DataGridLengthUnitType.Star)});
        }
        AddDetail(0,"المنتسب","SearchPersonCell","Name","Name",1.55);
        AddDetail(1,"الرتبة ومحل العمل","SearchJobCell","Rank","JobText",1.25);
        AddDetail(2,"حالة الملاك","SearchStatusCell","Status","StatusText",1);
        foreach(var col in list.Columns.OfType<DataGridTextColumn>()){
            var style=new Style(typeof(TextBlock),col.ElementStyle);
            style.Setters.Add(new Setter(TextBlock.TextWrappingProperty,TextWrapping.Wrap));
            style.Setters.Add(new Setter(FrameworkElement.VerticalAlignmentProperty,VerticalAlignment.Center));
            style.Setters.Add(new Setter(FrameworkElement.MarginProperty,new Thickness(8,6,8,6)));
            if(ReferenceEquals(col,list.Columns[^1]))
                style.Setters.Add(new Setter(FrameworkElement.ToolTipProperty,new Binding(nameof(Store.SearchResult.TrustDetails))));
            col.ElementStyle=style;
        }
        var trustColumn=list.Columns[^1];
        trustColumn.Visibility=Visibility.Collapsed;
        var showFeedback=AddSearchResults(dock,list);showFeedback(prompt);
        var host=overlay??CanvasArea;
        host.Children.Add(dock);
        int serial=0;
        CancellationTokenSource? pending=null;
        dock.Unloaded+=(_,_)=>pending?.Cancel();
        input.TextChanged+=async (_,_)=>{
            var q=input.Text;int current=++serial;
            pending?.Cancel();
            list.ItemsSource=null;
            title.Text="نتائج البحث";
            trustColumn.Visibility=Visibility.Collapsed;
            if(string.IsNullOrWhiteSpace(q)){
                showFeedback(prompt);
                return;
            }
            showFeedback("جارٍ البحث…",true);
            using var search=new CancellationTokenSource();
            pending=search;
            try{
                await Task.Delay(150,search.Token);
                var month=SelectedMonth?.Name;
                var hits=await Task.Run(()=>store.SearchPeople(q,search.Token,month,scope),search.Token);
                if(current!=serial||!dock.IsLoaded)return;
                var visible=hits.Take(300).ToArray();
                trustColumn.Visibility=visible.Any(h=>h.OutstandingTrust.HasValue)?Visibility.Visible:Visibility.Collapsed;
                list.ItemsSource=visible;
                showFeedback(hits.Count==0?"لا توجد نتائج":"");
                if(hits.Count>0)
                    title.Text=hits.Count>300?"تظهر أسماء أول 300 منتسب. ضيّق البحث.":$"عدد المنتسبين　{hits.Count}";
            }catch(Exception) when(search.IsCancellationRequested){
            }catch(Exception e){
                if(current!=serial||!dock.IsLoaded)return;
                showFeedback("تعذّر البحث");
                Error(e);
            }finally{if(pending==search)pending=null;}
        };
        bool opening=false;
        async Task Open(Store.SearchResult hit,bool openTrust=false){
            if(opening)return;
            opening=true;
            int version=serial;
            try{await OpenPerson(hit,current:()=>dock.IsLoaded && serial==version,openTrust:openTrust,scope:scope);}
            finally{opening=false;}
        }
        WireSearchActions(list,trustColumn,Open);
        if(overlay==null)input.Focus();
        return input;
    }

    TextBox QuickSearch()
    {
        var panel=new PersonSearch();
        SearchLayer.Children.Add(panel);
        int serial=0;
        CancellationTokenSource? pending=null;
        panel.Unloaded+=(_,_)=>pending?.Cancel();
        panel.Changed+=async ()=>{
            var text=panel.Query.Text;
            int request=++serial;
            pending?.Cancel();
            if(string.IsNullOrWhiteSpace(text)){panel.Present("");return;}
            panel.Present("جارٍ البحث في جميع الأشهر…");
            using var job=new CancellationTokenSource();
            pending=job;
            try{
                await Task.Delay(80,job.Token);
                var month=SelectedMonth?.Name;
                var scope=panel.Scope;
                var hits=await Task.Run(()=>store.SearchPeople(text,job.Token,month,scope,51),job.Token);
                if(request==serial && panel.IsLoaded)
                    panel.Present(hits.Count==0?"لا توجد نتائج":"",hits);
            }catch(Exception) when(job.IsCancellationRequested){}
            catch(Exception ex){
                if(request==serial && panel.IsLoaded){panel.Present("تعذّر البحث");Error(ex);}
            }finally{if(pending==job)pending=null;}
        };
        bool opening=false;
        async Task Open(Store.SearchResult hit,bool trust){
            if(opening)return;
            opening=true;
            int version=serial;
            try{await OpenPerson(hit,current:()=>panel.IsLoaded && serial==version,openTrust:trust,scope:panel.Scope);}
            finally{opening=false;if(panel.IsLoaded)panel.Query.Focus();}
        }
        panel.Open+=hit=>_=Open(hit,false);
        WireSearchActions(panel.Matches,null,Open);
        panel.Details.Click+=(_,_)=>{
            var text=panel.Query.Text;
            pending?.Cancel();
            SearchLayer.Children.Clear();
            var frame=Box(new Grid(),"DeskPaper");
            frame.Margin=new Thickness(24);
            SearchLayer.Children.Add(frame);
            overlaySearchInput=SearchAll((Grid)frame.Child,panel.Scope);
            overlaySearchInput.Text=text;
            overlaySearchInput.CaretIndex=text.Length;
            FocusSearchInput();
        };
        return panel.Query;
    }

    void WireSearchActions(DataGrid list,DataGridColumn? trustColumn,Func<Store.SearchResult,bool,Task> Open)
    {
        var refundMenu=new ContextMenu{FlowDirection=FlowDirection.RightToLeft};
        var refundAction=new MenuItem{Header="إضافة أو تعديل مبلغ في دفعة الإعادة"};
        var trustAction=new MenuItem{Header="عرض أمانات الرواتب"};
        trustAction.Click+=async (_,_)=>{if(list.SelectedItem is Store.SearchResult hit)await Open(hit,true);};
        refundMenu.Items.Add(trustAction);refundMenu.Items.Add(refundAction);
        string? copyValue=null;
        var copy=new MenuItem{Header="نسخ قيمة الحقل",InputGestureText="Ctrl+C"};refundMenu.Items.Add(copy);
        copy.Click+=(_,_)=>{if(copyValue!=null)Guard(()=>Clipboard.SetText(copyValue));};
        list.ContextMenuOpening+=(_,e)=>{
            copyValue=e.CursorLeft<0?FieldCopy.CurrentCellValue(list):FieldCopy.ValueAt(e.OriginalSource as DependencyObject);copy.IsEnabled=!string.IsNullOrEmpty(copyValue);
            if(e.OriginalSource is DependencyObject el && ItemsControl.ContainerFromElement(list,el) is DataGridRow row)
                list.SelectedItem=row.Item;
            else if(e.CursorLeft>=0){e.Handled=true;return;}
            trustAction.Visibility=list.SelectedItem is Store.SearchResult {OutstandingTrust:not null}?Visibility.Visible:Visibility.Collapsed;
            if(list.SelectedItem is not Store.SearchResult)e.Handled=true;
        };
        refundAction.Click+=async (_,_)=>{if(list.SelectedItem is Store.SearchResult hit)await SearchRefund(hit.Name,null,this);};
        list.ContextMenu=refundMenu;
        Store.SearchResult? Hit(Point point)=>list.InputHitTest(point) is DependencyObject element &&
            ItemsControl.ContainerFromElement(list,element) is DataGridRow {Item:Store.SearchResult hit} ? hit : null;
        Store.SearchResult? pressed=null;
        Point origin=default;
        bool Dragged(Point p)=>Math.Abs(p.X-origin.X)>=SystemParameters.MinimumHorizontalDragDistance ||
            Math.Abs(p.Y-origin.Y)>=SystemParameters.MinimumVerticalDragDistance;
        list.PreviewMouseLeftButtonDown+=(_,e)=>{
            origin=e.GetPosition(list);
            pressed=Hit(origin);
        };
        list.PreviewMouseMove+=(_,e)=>{
            if(pressed!=null && (e.LeftButton!=MouseButtonState.Pressed || Dragged(e.GetPosition(list))))pressed=null;
        };
        list.AddHandler(Mouse.PreviewMouseWheelEvent,new MouseWheelEventHandler((_,_)=>pressed=null),true);
        list.MouseLeave+=(_,_)=>pressed=null;
        list.PreviewMouseLeftButtonUp+=async (_,e)=>{
            var started=pressed;
            pressed=null;
            var point=e.GetPosition(list);
            if(started!=null && !Dragged(point) && ReferenceEquals(started,Hit(point)))await Open(started,started.OutstandingTrust.HasValue && trustColumn!=null && list.CurrentCell.Column==trustColumn);
        };
        list.PreviewKeyDown+=async (_,e)=>{
            if(e.Key==System.Windows.Input.Key.Enter && list.SelectedItem is Store.SearchResult hit){e.Handled=true;await Open(hit,hit.OutstandingTrust.HasValue && trustColumn!=null && list.CurrentCell.Column==trustColumn);}
        };

    }
    Task workPageLoad=Task.CompletedTask;
    async Task WorkPage(string key)
    {
        if(key==SearchName){SearchAll();return;}
        var token=pageReads.Token;
        var requestGeneration=generation;string CurrentMonth()=>key==WorkReports.ContractGuaranteeTitle?ContractPeriod:(SelectedMonth?.Name??"");
        var month=CurrentMonth();var revision=store.Active;var loading=new DataLoadingState();
        CanvasArea.Children.Add(loading);
        try{
            if(key==BankCsvName){await BankCsvDesk();return;}
            if(key==LeaveName){await LeaveDesk();return;}
            if(key==TaxName){await MobileTaxDesk();return;}
            if(key==WorkReports.ContractGuaranteeTitle && store.Active==null){CanvasArea.Children.Add(ContractImportButton());return;}
            if(store.Active==null){CanvasArea.Children.Add(Text("استورد نسخة احتياطية أو ملف Excel من الإعدادات."));return;}
            if(key==AuditName){
                string? initial=auditFilter;auditFilter=null;var result=await Audit(month);
                if(requestGeneration!=generation||page!=key||revision!=store.Active||CurrentMonth()!=month)return;
                ShowAuditLedger(result,initial);
                return;
            }
            if(key==CustomBooks){
                var source=await Task.Run(()=>store.Snapshot(token));
                if(!CanvasArea.Children.Contains(loading)||requestGeneration!=generation || revision!=store.Active)return;
                TemplatesDesk(source,month);
                return;
            }
            if(key==RefundTransfers){
                var saved=await Task.Run(()=>(Source:store.Snapshot(token),Entries:RefundEntries(store.Refunds())),token);
                if(requestGeneration!=generation || page!=key || revision!=store.Active || !CanvasArea.Children.Contains(loading))return;
                RefundHistory(saved.Source,saved.Entries);
                return;
            }
            if(key==GroupAgencyName){
                var data=await LoadTransferMonth(revision!,month);
                if(requestGeneration!=generation || revision!=store.Active)return;
                AgencyBookDesk(data);
                return;
            }
            if(key is CurrentTransfers or DeferredTransfers){
                bool held=key==DeferredTransfers;
                A.BackupSnapshot? source=null;
                if(!held){
                    var archive=await Task.Run(()=>{
                        var saved=store.Snapshot(token,month);
                        return (saved,records:MonthlyApproval.Read(saved));
                    });
                    if(requestGeneration!=generation||page!=key||revision!=store.Active)return;
                    source=archive.saved;
                    if(archive.records.Count>0){
                        var history=OptionsButton(menu=>{
                            foreach(var r in archive.records.AsEnumerable().Reverse()){
                                MenuAction(menu,r.Month+" · "+(r.CancelledAt==null?"معتمدة":"أُلغي الاعتماد")+" · "+ApprovalStamp(r.ApprovedAt),
                                    ()=>ApprovedDesk(archive.saved,r));
                            }
                        },FluentIcons.Clock);
                        history.Content=ButtonFor("سجل الاعتماد",()=>{},FluentIcons.Clock).Content;
                        System.Windows.Automation.AutomationProperties.SetName(history,"سجل الاعتماد");
                        AddBatchAction(TransferHistory,history);
                    }
                    if(archive.records.LastOrDefault(r=>r.Month==month && r.CancelledAt==null) is {} active){
                        ApprovedDesk(archive.saved,active);return;
                    }
                    if(month.Length==0){CanvasArea.Children.Add(Text("اختر شهراً أو افتح سجل اعتماد الدفعات."));return;}
                }
                var data=await LoadTransferMonth(revision!,month,source);
                ContractBatch? proposal=null;string? issue=null;
                if(held && data.Batch==null){
                    try{proposal=await data.Proposal.Value;}
                    catch(System.IO.InvalidDataException error){issue=error.Message;}
                }
                if(!CanvasArea.Children.Contains(loading)||page!=key||revision!=store.Active||CurrentMonth()!=month)return;
                TransferDesk(data.Source,month,held,data.Batch,held&&data.Batch!=null?data.Batch.Plan(true):data.Plan,proposal,issue,data.Cancelled);
                return;
            }
            var snapshot=await Task.Run(()=>key==TrustName?store.Snapshot(token):key==WorkReports.ContractGuaranteeTitle?store.ContractYearSnapshot(month,token):store.Snapshot(token,month));
            if(key==WorkReports.ContractGuaranteeTitle)revision=Path.GetDirectoryName(snapshot.SourcePath);
            if(!CanvasArea.Children.Contains(loading)||page!=key||revision!=store.Active||CurrentMonth()!=month)return;
            if(key==FoodName){
                var rows=await Task.Run(()=>A.FoodContractReport.RowsForMonth(snapshot,month));
                if(!CanvasArea.Children.Contains(loading)||page!=key||revision!=store.Active||SelectedMonth?.Name!=month)return;
                FoodDesk(snapshot,month,rows);
                return;
            }
            if(key==TrustName){TrustDesk(snapshot);return;}
            if(key==HealthName||key==FundName){SpecialDesk(snapshot,month,key==HealthName);return;}
            var contracts = key == WorkReports.ContractGuaranteeTitle;
            var book=contracts?await Task.Run(()=>new ContractPaymentBook(snapshot),token):null;
            if(requestGeneration!=generation||page!=key||revision!=store.Active||CurrentMonth()!=month)return;
            if(contracts && month.Length>0){
                var existing=book!.Ledger.Keys
                    .FirstOrDefault(name=>Arabic.Period(name)==Arabic.Period(month));
                if(existing!=null && existing!=month){contractMonth=existing;ShowPage(key);return;}
            }
            if(contracts && month.Length==0){
                var archive=book!.Archive;
                var ledger=book.Ledger;
                month=ledger.Keys.Union(archive.Sources.Keys).Union(archive.Approvals.Keys).OrderByDescending(Arabic.Period).FirstOrDefault()??"";
                if(month.Length==0){CanvasArea.Children.Add(ContractImportButton());return;}
                contractMonth=month;
            }
            ContractBankMonth? link=null;
            ContractSettlement.Suggestion? suggestion=null;
            var report=await Task.Run(()=>contracts ? WorkReports.ContractGuarantee(book!,month,out link,out suggestion) : WorkReports.Command(snapshot,month));
            if(requestGeneration!=generation||page!=key||revision!=store.Active||CurrentMonth()!=month)return;
            var panel=new DockPanel();
            var search=contracts?new TextBox():null;
            var reportBar=contracts ? ContractActions(book!,month,link!,report.Sheets[0],suggestion,search!) : CommandRow(Text(month,18,true),
                PrintPreviewShortcut.Enable(ButtonFor("معاينة الكشف",()=>new ReportWindow(report){Owner=this}.ShowDialog(),FluentIcons.Eye,true)));
            DockPanel.SetDock(reportBar,Dock.Top);panel.Children.Add(reportBar);
            if(contracts && !contractPeriodNames.ContainsKey(Arabic.Period(month))){
                CanvasArea.Children.Add(panel);
                return;
            }
            var tabs=new TabControl();
            foreach(var sheet in report.Sheets){
                var visible=contracts && link?.Record?.Entries.Count is not >0 ? sheet.Columns.Take(6) : sheet.Columns;
                var columns=visible.Select((name,i)=>(name,"["+i+"]",sheet.CompactWidths![i])).ToArray();
                var table=GridViewWithAmounts(contracts ? Enumerable.Range(3,columns.Length-3).ToArray() : [sheet.AmountColumn], columns);
                var rows=sheet.Rows.AsEnumerable();
                if(contracts)rows=rows.Where(row=>row[0]!=null);
                table.ItemsSource=rows.Select(row=>row.Select(v=>v is decimal amount?Arabic.Money(amount):v?.ToString()??"").ToArray()).ToList();
                if (contracts) {
                    table.CanUserSortColumns=false;
                    BindContractRows(table,search!,name=>OpenContractStatement(book!,month,name,token));
                    var details=sheet.Rows.Where(row=>row[0]==null).ToArray();
                    if(details.Length>0){
                        var list=Column();
                        foreach(var row in details){
                            var amounts=string.Join("　·　",row.Skip(3).Select((v,i)=>(v,i)).Where(pair=>pair.v!=null)
                                .Select(pair=>sheet.Columns[pair.i+3]+" "+(pair.v is decimal n?Arabic.Money(n):pair.v)));
                            list.Children.Add(Bar(Text(row[2]?.ToString()??"",14,true),Text("　"+amounts,14)));
                        }
                        var drawer=new Expander{Header="تفاصيل المطابقة والتسويات",Content=new ScrollViewer{
                            MaxHeight=145,VerticalScrollBarVisibility=ScrollBarVisibility.Auto,Content=list}};
                        DockPanel.SetDock(drawer,Dock.Bottom);panel.Children.Add(drawer);
                    }
                    var empty=Text("لا يوجد اسم مطابق في هذا الشهر",15);
                    empty.HorizontalAlignment=HorizontalAlignment.Center;
                    empty.Visibility=Visibility.Collapsed;
                    empty.IsHitTestVisible=false;
                    search!.TextChanged+=(_,_)=>empty.Visibility=search.Text.Length>0 && table.Items.Count==0
                        ?Visibility.Visible:Visibility.Collapsed;
                    panel.Children.Add(SectionDivider.Above(new Grid{Children={table,empty}}));
                } else {
                    tabs.Items.Add(new TabItem{Header=sheet.Name,Content=SectionDivider.Above(table)});
                }
            }
            if(!contracts)panel.Children.Add(tabs);
            CanvasArea.Children.Add(panel);
        }catch(OperationCanceledException) when(token.IsCancellationRequested){}
        catch(Exception e){if(generation==requestGeneration && page==key && revision==store.Active){CanvasArea.Children.Clear();CanvasArea.Children.Add(Text(e.Message,16));}}
        finally{CanvasArea.Children.Remove(loading);}
    }
    void FoodDesk(A.BackupSnapshot snapshot,string month,IReadOnlyList<A.FoodContractReport.Row> rows)
    {
        var tax=ButtonFor(TaxName,()=>Activate(TaxName),FluentIcons.Document);
        if(rows.Count==0){
            CanvasArea.Children.Add(Column(tax,new SectionDivider(),Text("لا توجد استقطاعات لشركة عراق الجوال في رواتب "+month+".")));
            return;
        }
        var title=A.FoodContractReport.Title(snapshot,month);
        var name=A.FoodContractReport.FileName(month);
        var split=new A.FoodContractReport.Split(rows.Sum(r=>r.Total));
        var dock=new DockPanel();
        var content=new ContentControl { Content=dock, HorizontalContentAlignment=HorizontalAlignment.Stretch, VerticalContentAlignment=VerticalAlignment.Stretch };
        void WrapNotes(DataGrid table,int index)
        {
            var column=(DataGridTextColumn)table.Columns[index];
            var style=new Style(typeof(TextBlock),column.ElementStyle);
            style.Setters.Add(new Setter(TextBlock.TextWrappingProperty,TextWrapping.Wrap));
            column.ElementStyle=style;
            table.RowHeight=double.NaN;
            table.SetResourceReference(DataGrid.MinRowHeightProperty,"TableRowHeight");
        }
        void ShowSummary()
        {
            content.Content=dock;
            SetSectionTitle(FoodName);
            subpageBack=null;
            UpdateBackButton();
        }
        void OpenSubscribers()
        {
            var picker=Choices(rows.Select(r=>Arabic.Money(r.Amount)));
            var detail=new DockPanel();
            var table=GridViewWithAmounts([3], ("الاسم الكامل","Name",2),("محل العمل","Workplace",2),
                ("ملاحظات التسوية","Note",2),("مبلغ الاستقطاع","Deduction",1));
            WrapNotes(table,2);
            const double controlHeight=36;
            picker.Height=controlHeight;
            var field=BatchField("مبلغ الاستقطاع",picker);
            var metrics=new Grid{VerticalAlignment=VerticalAlignment.Bottom};
            TextBlock AddMetric(string caption)
            {
                var value=Text("",16,true);
                var line=new Border{Height=controlHeight,Child=value,Margin=new Thickness(0,2,0,0)};
                var item=Column(Text(caption,12,true),line);
                item.Margin=new Thickness(12,0,12,0);
                Grid.SetColumn(item,metrics.ColumnDefinitions.Count);
                metrics.ColumnDefinitions.Add(new ColumnDefinition{Width=GridLength.Auto});
                metrics.Children.Add(item);
                return value;
            }
            var count=AddMetric("عدد المشتركين");
            var total=AddMetric("المجموع");
            var previewActions=new UniformGrid{Rows=1,HorizontalAlignment=HorizontalAlignment.Right};
            var commands=BatchToolbar(field,metrics,previewActions,156,260,fitField:true);
            DockPanel.SetDock(commands,Dock.Top);
            detail.Children.Add(commands);
            detail.Children.Add(new SectionDivider());
            detail.Children.Add(table);
            void SelectAmount()
            {
                if(picker.SelectedIndex<0)return;
                var row=rows[picker.SelectedIndex];
                table.ItemsSource=row.People.Select(p=>new{p.Name,p.Workplace,p.Note,Deduction=Arabic.Money(p.Amount)}).ToList();
                count.Text=Arabic.Money(row.Count);
                total.Text=Arabic.Money(row.Total);
                A.ReportSheet Sheet()=>A.FoodContractReport.SubscriberSheet(A.ReportSheet.HeaderFor(snapshot),month,row);
                var preview=PreviewButton("منتسبو عقد الإطعام - "+month+" - "+Arabic.Money(row.Amount),
                    ()=>Task.Run(()=>A.ReportPdf.Generate([Sheet()],Fonts(),DateTime.Now)),excel:()=>A.XlsxReport.Generate(Sheet()));
                preview.Height=controlHeight;
                previewActions.Children.Clear();
                AddBatchAction(previewActions,preview);
            }
            picker.SelectionChanged+=(_,_)=>SelectAmount();
            SelectAmount();
            content.Content=detail;
            SetSectionTitle("منتسبو عقد الإطعام");
            SetSubpageBack(ShowSummary);
        }
        var sourceRows=rows;
        string leaveNote=A.FoodContractReport.DefaultLeaveNote;
        int leaveSize=A.FoodContractReport.DefaultLeaveSize;
        var leaveText=Text(leaveNote,14,true);
        leaveText.TextWrapping=TextWrapping.Wrap;
        var grid=GridViewWithAmounts([2,3], ("ت","Serial",0.5),("عدد المشتركين","Count",1),("مبلغ الاستقطاع","Amount",1),("المجموع","Total",1),("ملاحظات","Notes",2));
        WrapNotes(grid,4);
        void ApplyNotes(Dictionary<string,string> values)
        {
            leaveNote=values.GetValueOrDefault(FoodContractNotes.LeaveField(month,sourceRows[0].Item),A.FoodContractReport.DefaultLeaveNote);
            leaveSize=FoodContractNotes.LeaveSize(values,month,sourceRows[0].Item);
            leaveText.FontSize=leaveSize*96.0/72.0;
            leaveText.Text=leaveNote;
            leaveText.Visibility=string.IsNullOrWhiteSpace(leaveNote)?Visibility.Collapsed:Visibility.Visible;
            rows=sourceRows.Select(r=>r with { CustomNote=values.GetValueOrDefault(FoodContractNotes.Field(month,r)) }).ToArray();
            grid.ItemsSource=rows.Select((r,index)=>new{Serial=index+1,r.Count,Amount=Arabic.Money(r.Amount),Total=Arabic.Money(r.Total),r.Notes}).ToList();
        }
        ApplyNotes(FoodContractNotes.Read(snapshot));
        Task<byte[]> Pdf()=>Task.Run(()=>A.FoodContractReport.Pdf(rows,A.ReportSheet.HeaderFor(snapshot),month,Fonts(),DateTime.Now,leaveNote,leaveSize));
        byte[] Excel()=>A.FoodContractReport.Excel(rows,title,leaveNote,leaveSize);
        var actions=CommandRow(ButtonFor("المنتسبون حسب مبلغ الاستقطاع",OpenSubscribers),
            PreviewButton(name,Pdf,excel:Excel,configurePreview:preview=>preview.AddNoteEditor(async ()=>{
                var edited=EditFoodNotes(preview,snapshot,month,sourceRows);
                if(edited==null)return null;
                snapshot=edited.Value.Snapshot;
                ApplyNotes(edited.Value.Values);
                return await Pdf();
            })),
            ButtonFor("تصدير Excel",()=>_=SaveFile(name,"xlsx",Excel)),tax);
        DockPanel.SetDock(actions,Dock.Top);dock.Children.Add(actions);
        var totals=Text($"عدد المشتركين {rows.Sum(r=>r.Count)}　·　مجموع الاستقطاع {Arabic.Money(split.Total)}　·　صندوق الشهداء {Arabic.Money(split.Fund)}　·　الضريبة {Arabic.Money(split.Tax)}　·　حصة الشركة {Arabic.Money(split.Company)}",14);
        totals.TextWrapping=TextWrapping.Wrap;
        var summary=Column(totals,leaveText);
        DockPanel.SetDock(summary,Dock.Bottom);dock.Children.Add(summary);
        dock.Children.Add(new SectionDivider());dock.Children.Add(grid);CanvasArea.Children.Add(content);
    }
    void SpecialDesk(A.BackupSnapshot s,string month,bool health)
    {
        var items=s.Employees.Where(e=>e.Month==month).SelectMany(e=>e.Items==null?[]:System.Text.Json.JsonSerializer.Deserialize<Dictionary<string,decimal>>(e.Items)!.Keys.AsEnumerable())
            .Distinct().Where(t=>health?A.HealthCareReport.Applies(t):A.FundReport.Applies(t)).ToArray();
        if(items.Length==0){CanvasArea.Children.Add(Text("لم يُعثر على بند لهذا الكشف في رواتب الشهر."));return;}
        var picker=Choices(items);var dock=new DockPanel();var top=Column(FilterBar(("بند الرواتب",picker,1)));DockPanel.SetDock(top,Dock.Top);dock.Children.Add(top);
        var rows=GridViewWithAmounts([2], ("الاسم أو الفئة","Name",2),("الحالة أو العدد","State",1.4),("المبلغ","Value",1));dock.Children.Add(new SectionDivider());dock.Children.Add(rows);CanvasArea.Children.Add(dock);
        var actions=new StackPanel{Orientation=Orientation.Horizontal};top.Children.Add(new CommandStrip{Content=actions});
        void Draw(){
            string item=(string)picker.SelectedItem;actions.Children.Clear();Func<byte[]> excel,pdf;string name;
            if(health){
                var data=A.HealthCareReport.Build(s,month,item);var title=A.HealthCareReport.Title(s,month,false);var other=A.HealthCareReport.Title(s,month,true);name=A.HealthCareReport.FileName(month);
                rows.ItemsSource=data.Subscribers.Select(r=>new{Name=r.Name,State=A.HealthCareReport.IsExact(r.Amount)?"مشترك":"مبلغ غير منتظم",Value=Arabic.Money(r.Amount)}).Concat(data.Others.Select(r=>new{Name=r.Name,State="غير مشترك",Value="—"})).ToList();
                excel=()=>A.HealthCareReport.Excel(data,title,other);pdf=()=>A.HealthCareReport.Pdf(data,title,other,Fonts(),DateTime.Now);
            }else{
                var data=A.FundReport.Summary(s,month,item);string title=A.FundReport.Title(s,month);name=A.FundReport.FileName(month);
                rows.ItemsSource=data.Select(r=>new{Name=r.Category.Name,State=r.Count,Value=Arabic.Money(r.Total)});excel=()=>A.FundReport.Excel(data,title);pdf=()=>A.FundReport.Pdf(data,title,Fonts(),DateTime.Now);
            }
            actions.Children.Add(PreviewButton(name,()=>Task.Run(pdf),excel:excel));actions.Children.Add(ButtonFor("تصدير Excel",()=>_=SaveFile(name,"xlsx",excel)));
        }
        picker.SelectionChanged+=(_,_)=>Guard(Draw);Draw();
    }
    void TrustDesk(A.BackupSnapshot s)
    {
        var ledger=A.SalaryTrust.ReadFromBackup(s);
        var dock=new DockPanel();var q=new TextBox();var g=GridViewWithAmounts([2,3], ("الاسم","Name",2),("عدد القيود","Count",1),("المجموع","Total",1),("المتبقي المؤكد","Remaining",1));
        var periods=ledger.Entries.Select(e=>(e.Year,e.Month)).Distinct().OrderByDescending(m=>m.Year).ThenByDescending(m=>m.Month).ToArray();
        var month=Choices(new[]{"كل الأشهر"}.Concat(periods.Select(m=>A.SalaryTrust.MonthLabel(m.Year,m.Month))));
        var status=Choices(A.SalaryTrust.Filters.Select(f=>f.Title));
        var top=Column(FilterBar(("بحث عن منتسب",q,1),("الشهر",month,0),("حالة الصرف",status,0)));
        DockPanel.SetDock(top,Dock.Top);dock.Children.Add(top);dock.Children.Add(new SectionDivider());dock.Children.Add(g);CanvasArea.Children.Add(dock);
        A.SalaryTrustEntry[] Visible(){
            var key=Arabic.Match(q.Text);
            var filter=A.SalaryTrust.Filters[status.SelectedIndex].Filter;
            return ledger.Entries.Where(e=>Arabic.Match(e.Name).Contains(key)&&A.SalaryTrust.Includes(filter,e)&&
                (month.SelectedIndex<=0 || (e.Year,e.Month)==periods[month.SelectedIndex-1])).OrderByDescending(e=>e.Year).ThenByDescending(e=>e.Month).ToArray();
        }
        var pdf=new ContentControl();
        var monthlyPdf=new ContentControl();
        void Draw(){
            if(month.SelectedItem is not string period || month.SelectedIndex>periods.Length)return;
            var entries=Visible();
            g.ItemsSource=entries.GroupBy(e=>A.PersonProfiles.Key(e.Name)).Select(group=>new TrustPerson(group.Key,group.First().Name,group.Count(),
                Arabic.Money(group.Sum(e=>e.Amount)),Arabic.Money(A.SalaryTrust.Outstanding(group)))).ToList();
            var selectedMonth=month.SelectedIndex>0 ? periods[month.SelectedIndex-1] : default;
            var monthLedger=ledger;
            var header=A.ReportSheet.HeaderFor(s);
            var monthly=PreviewButton("كشف أمانات الرواتب · "+period,()=>Task.Run(()=>A.ReportPdf.Generate(
                [A.SalaryTrustReports.MonthlySheet(monthLedger,selectedMonth.Year,selectedMonth.Month,header)],Fonts(),DateTime.Now)),caption:"كشف شهري");
            monthly.IsEnabled=month.SelectedIndex>0;
            monthly.ToolTip=monthly.IsEnabled?"عرض كل قيود "+period:"اختر شهراً لمعاينة الكشف";
            monthlyPdf.Content=monthly;
            string state=(string)status.SelectedItem, query=q.Text;
            var sheet=new Lazy<A.ReportSheet>(()=>A.SalaryTrustReports.Sheet(ledger,entries,A.ReportSheet.HeaderFor(s),period,state,query));
            pdf.Content=PreviewButton(TrustName,()=>Task.Run(()=>A.SalaryTrustReports.Pdf(sheet.Value,Fonts(),DateTime.Now)),
                excel:()=>A.SalaryTrustReports.Excel(sheet.Value,entries));
        }
        q.TextChanged+=(_,_)=>Draw();month.SelectionChanged+=(_,_)=>Draw();status.SelectionChanged+=(_,_)=>Draw();Draw();
        var excel=ButtonFor("تصدير كل الأمانات إلى Excel",()=>{
            var all=A.SalaryTrustReports.Filtered(ledger.Entries,0,A.SalaryTrustFilter.All,"");
            var header=A.ReportSheet.HeaderFor(s);var current=ledger;var books=s.Books;
            _=SaveFile(TrustName,"xlsx",()=>A.SalaryTrustReports.Excel(A.SalaryTrustReports.Sheet(current,all,header,"كل الأشهر","كل الحالات",""),all,true,books));
        });
        excel.IsEnabled=ledger.Entries.Count>0;
        A.SalaryTrustEntry[] SelectedPeople(){
            var keys=g.SelectedItems.Cast<TrustPerson>().Select(p=>p.Key).ToHashSet();
            return Visible().Where(e=>keys.Contains(A.PersonProfiles.Key(e.Name))).ToArray();
        }
        g.SelectionMode=DataGridSelectionMode.Extended;g.SelectionUnit=DataGridSelectionUnit.FullRow;
        TrustSelectionMenu(g,()=>{
            var entries=SelectedPeople();
            var selectedLedger=ledger;
            var header=A.ReportSheet.HeaderFor(s);
            _=ShowPreparedPreview(g,"الأمانات المحددة",()=>Task.Run(()=>A.SalaryTrustReports.Pdf(
                A.SalaryTrustReports.Sheet(selectedLedger,entries,header,"القيود المحددة","",""),Fonts(),DateTime.Now)),null);
        });
        top.Children.Add(CommandRow(pdf,excel,monthlyPdf));
        void OpenTrust(TrustPerson person){
            TrustDetails(s,person.Key,person.Name,updated=>{
                s=updated;ledger=A.SalaryTrust.ReadFromBackup(s);
                var scroller=g.Template.FindName("DG_ScrollViewer",g) as ScrollViewer;
                var offset=scroller?.VerticalOffset??0;
                var oldMonth=month.SelectedItem as string;
                periods=ledger.Entries.Select(e=>(e.Year,e.Month)).Distinct().OrderByDescending(m=>m.Year).ThenByDescending(m=>m.Month).ToArray();
                var labels=new[]{"كل الأشهر"}.Concat(periods.Select(m=>A.SalaryTrust.MonthLabel(m.Year,m.Month))).ToArray();
                month.ItemsSource=labels;month.SelectedItem=labels.Contains(oldMonth)?oldMonth:labels[0];
                excel.IsEnabled=ledger.Entries.Count>0;
                Draw();
                g.SelectedItem=g.Items.Cast<TrustPerson>().FirstOrDefault(p=>p.Key==person.Key);
                g.UpdateLayout();scroller?.ScrollToVerticalOffset(offset);
            });
        }
        GridEnter.OnSelectedRow<TrustPerson>(g,OpenTrust);
        g.MouseDoubleClick+=(_,e)=>{
            if(DeskOptionsButton.ContainsHit(e.OriginalSource))return;
            if(e.OriginalSource is DependencyObject el && ItemsControl.ContainerFromElement(g,el) is DataGridRow{Item:TrustPerson person})
                OpenTrust(person);
        };
        DeskOptionsButton.AddTo(g,(row,anchor)=>{
            if(row.Item is not TrustPerson person)return;
            var menu=DeskOptionsButton.Menu(anchor);
            MenuAction(menu,"تفاصيل الأمانات وتعديل الصرف",()=>OpenTrust(person));
            DeskOptionsButton.Open(menu);
        });

    }
    record TrustPerson(string Key,string Name,int Count,string Total,string Remaining);
}
