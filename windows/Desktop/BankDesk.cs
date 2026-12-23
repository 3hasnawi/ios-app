using System.IO;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using A=SalaryDesktop.Core;
namespace AnbarPayroll.Desktop;
public partial class MainWindow
{
    bool bankLedgerSelected;
    Guid? bankPeriodId;
    Task bankLoad = Task.CompletedTask;
    const string MonthlyBank = "كشف حساب البنك", BankLedger = "مطابقة كشف المصرف";

    void Bank()
    {
        var dock = new DockPanel();
        var content = new Grid();
        CanvasArea.Children.Add(dock);
        void Select(bool ledger)
        {
            if (bankLedgerSelected == ledger) return;
            subpageBack=null;UpdateBackButton();
            bankLedgerSelected = ledger;
            BankPage();
            InterfaceMotion.Reveal(content);
        }
        void BankPage()
        {
            dock.Children.Clear();
            content.Children.Clear();
            var menu=new UniformGrid{Rows=1,Columns=2,HorizontalAlignment=HorizontalAlignment.Left,Margin=new Thickness(4)};
            AddBatchAction(menu,SectionTab(MonthlyBank,()=>Select(false),FluentIcons.BuildingBank,!bankLedgerSelected));
            AddBatchAction(menu,SectionTab(BankLedger,()=>Select(true),FluentIcons.ClipboardCheckmark,bankLedgerSelected));
            var actions=new UniformGrid{Rows=1,HorizontalAlignment=HorizontalAlignment.Right,Margin=new Thickness(4)};
            var rail=new TransferToolbarPanel();
            rail.Children.Add(SegmentGroup(menu));
            actions.VerticalAlignment=VerticalAlignment.Center;
            rail.Children.Add(actions);
            System.Windows.Automation.AutomationProperties.SetAutomationId(actions,"BankSectionActions");
            var commands=new CommandStrip{Content=rail};
            DockPanel.SetDock(commands,Dock.Top);
            dock.Children.Add(commands);
            dock.Children.Add(content);
            // Each request owns a separate host: even a quick round trip cannot display stale results.
            var host = new Grid();
            content.Children.Add(host);
            var token = pageReads.Token;
            var revision = store.Active;
            var month = SelectedMonth?.Name ?? "";
            bool Current() => CanvasArea.Children.Contains(dock) && content.Children.Contains(host) && store.Active == revision;
            if (revision == null) { host.Children.Add(SectionDivider.Above(Text("استورد نسخة احتياطية أو البيانات أولاً."))); return; }
            bankLoad = Load();
            async Task Load()
            {
                host.Children.Add(new DataLoadingState("جارٍ تحميل الكشف…"));
                try
                {
                    if (bankLedgerSelected)
                    {
                        var snapshot = await Task.Run(() => store.BankSnapshot(token),token);
                        if (!Current()) return;
                        await ShowBankPeriods(host,actions,snapshot,month,Current,token);
                    }
                    else
                    {
                        var data = await MonthFigures(revision,month);
                        if (!Current()) return;
                        host.Children.Clear();
                        if (data.summary == null)
                        {
                            host.Children.Add(SectionDivider.Above(Text("لا توجد رواتب محفوظة للشهر المختار. " + month)));
                            AddBatchAction(actions,BankSettingsButton(data.snapshot,month,null,Current));
                        }
                        else MonthlyStatement(host,actions,data.snapshot,data.summary,Current);
                    }
                }
                catch (Exception ex) { if (Current()) { actions.Children.Clear(); host.Children.Clear(); host.Children.Add(SectionDivider.Above(Text(ex.Message))); } }
            }
        }
        BankPage();
    }

    (string Revision,string Month,Task<(A.BackupSnapshot snapshot,A.BankSummary? summary)> Work,CancellationToken Token)? bankMonthCache;

    Task<(A.BackupSnapshot snapshot,A.BankSummary? summary)> MonthFigures(string revision,string month)
    {
        var token=pageReads.Token;
        if(bankMonthCache is {} hit && hit.Revision==revision && hit.Month==month && !hit.Work.IsFaulted && !hit.Work.IsCanceled && (hit.Work.IsCompletedSuccessfully || !hit.Token.IsCancellationRequested))
            return hit.Work;
        var work=Task.Run(()=>{
            var source=string.IsNullOrEmpty(month)?store.Snapshot(token):store.Snapshot(token,month);
            var summary=source.Employees.Any(e=>e.Month==month)?A.BankStatementCalculator.Calculate(source,month):null;
            return (source,summary);
        });
        bankMonthCache=(revision,month,work,token);
        return work;
    }

    Button BankSettingsButton(A.BackupSnapshot source,string month,A.BankManualAmounts? manual,Func<bool> current)
    {
        return ButtonFor("إعدادات الكشف",()=>Guard(()=>{
            if(!current())return;
            var payer=A.TransferPreparation.Payer(source);
            var name=new TextBox{Text=payer.Name};
            var iban=new TextBox{Text=payer.Iban,FlowDirection=FlowDirection.LeftToRight};
            var fields=Column(Text("الجهة الدافعة · لكل الأشهر",16,true),
                Labeled("اسم الجهة الدافعة",name,330),Labeled("آيبان الجهة الدافعة",iban,330));
            var committee=A.GroupLetterSettingsReader.BankCommittee(source);
            fields.Children.Add(Text("تواقيع كتب الدفعات الشاملة والإعادات",16,true));
            TextBox Signer(string label,string? value){
                var field=new TextBox{Text=value??"",AcceptsReturn=true,TextWrapping=TextWrapping.Wrap,MaxLength=500,MaxHeight=90,VerticalScrollBarVisibility=ScrollBarVisibility.Auto};
                fields.Children.Add(Labeled(label,field,330));
                return field;
            }
            var first=Signer("التوقيع الأول",committee?.First);
            var second=Signer("التوقيع الثاني",committee?.Second);
            var third=Signer("التوقيع الثالث",committee?.Third);
            TextBox AmountField(string label,decimal value){
                var field=new TextBox{Text=Arabic.Money(value)};
                fields.Children.Add(Labeled(label,field,330));
                return field;
            }
            A.BankManualAmounts? edited=null;
            if(manual!=null){
                fields.Children.Add(Text("المبالغ المضافة · "+month,16,true));
                var leave=AmountField("الإجازات المتراكمة",manual.AccumulatedLeave);
                var rewards=AmountField("مكافآت المنتسبين",manual.EmployeeRewards);
                var single=AmountField("القائمة المفردة",manual.SingleList);
                if(!InputForm("إعدادات كشف حساب البنك","حفظ",fields))return;
                decimal Read(TextBox field,string label)=>A.PayrollSpreadsheet.ParseMoney(field.Text)
                    ??throw new InvalidDataException("راجع مبلغ "+label+"، وأدخل صفراً إذا لم يوجد مبلغ.");
                edited=new(Read(leave,"الإجازات"),Read(rewards,"المكافآت"),Read(single,"القائمة المفردة"));
            }else if(!InputForm("إعدادات كشف حساب البنك","حفظ",fields))return;
            if(!current())return;
            string payerName=name.Text,accountNumber=iban.Text;
            string Signature(TextBox box)=>box.Text.ReplaceLineEndings("\n").Trim();
            var names=new A.GroupLetterSettingsReader.Committee(Signature(first),Signature(second),Signature(third));
            bool sameAccount=payerName.Trim()==payer.Name.Trim() &&
                A.TransferPreparation.NormalizeAccount(accountNumber)==A.TransferPreparation.NormalizeAccount(payer.Iban);
            if(sameAccount && edited==manual && names==(committee??new("","","")))return;
            A.BackupSnapshot? refreshed=null;
            _=Working(()=>{
                store.SaveBankStatementSettings(source,month,edited,payerName,accountNumber,names);
                if(sameAccount && edited==manual)refreshed=store.Snapshot() with{Employees=source.Employees,Deductions=source.Deductions};
            },
                "حُفظت إعدادات كشف حساب البنك.",()=>{
                    if(refreshed!=null && bankMonthCache is {} cache && cache.Revision==Path.GetDirectoryName(source.SourcePath)
                       && cache.Month==month && cache.Work.IsCompletedSuccessfully && store.Active is {} revision)
                        bankMonthCache=(revision,month,Task.FromResult((refreshed,cache.Work.Result.summary)),cache.Token);
                    ShowPage("كشف البنك");
                });
        }),FluentIcons.Settings);
    }

    async Task ReviewContractAmount(A.BackupSnapshot source,A.BankSummary summary,bool preview)
    {
        if(store.Active!=Path.GetDirectoryName(source.SourcePath))throw new InvalidDataException("تغيّرت بيانات الشهر. أعد فتح الشاشة.");
        var amount=new TextBox{Text=summary.ContractContribution.ToString("0")};
        if(!InputForm("اعتماد الضمان الاجتماعي للعقود",preview?"اعتماد ومعاينة الكتاب":"اعتماد المبلغ",
            Text(summary.Month+"　·　المحتسب "+Arabic.Money(summary.CalculatedContractContribution)),
            Text("عدد العقود "+summary.ContractCount+(summary.MissingContractNominal>0?"　·　بلا راتب اسمي "+summary.MissingContractNominal:"")),
            Text("المبلغ النهائي يُعتمد في كشف البنك وكتاب ضمان العقود لهذا الشهر.",13),
            Labeled("المبلغ النهائي بعد المراجعة",amount,360)))return;
        var total=A.PayrollSpreadsheet.ParseMoney(amount.Text)??throw new InvalidDataException("راجع المبلغ النهائي.");
        if(preview && total<=0)throw new InvalidDataException("مبلغ كتاب ضمان العقود يجب أن يكون موجباً.");
        string? revision=null;
        bool finished=false;
        await Working(()=>revision=store.ApproveContract(source,summary.Month,total),"اعتُمد ضمان العقود لهذا الشهر.",()=>{
            ShowPage(preview?CurrentTransfers:"كشف البنك");
            finished=true;
        });
        if(!preview || !finished || revision==null || revision!=store.Active)return;
        var origin=generation;
        await workPageLoad;
        if(origin!=generation || revision!=store.Active || SelectedMonth?.Name!=summary.Month || page!=CurrentTransfers)return;
        var data=await LoadTransferMonth(revision,summary.Month);
        if(origin!=generation || revision!=store.Active || data.Batch!=null || SearchIsOpen)return;
        if(A.BankStatementCalculator.Calculate(data.Source,summary.Month).ApprovedContractTotal!=total)
            throw new InvalidDataException("لم يتطابق المبلغ المعتمد مع كشف البنك.");
        OpenIndividual(data.Source,data.Plan,null,false,new IndividualBook(BookTitles["contracts"],"contracts"),BookCommand.Preview);
    }

    void MonthlyStatement(Grid host,UniformGrid actions,A.BackupSnapshot source,A.BankSummary summary,Func<bool> current)
    {
        var sheet = A.MonthlyBankReport.Sheet(source,summary);
        var dock = new DockPanel();
        host.Children.Add(dock);
        var figures=new UniformGrid{Rows=1,Columns=3};
        void Figure(string label,string amount,bool total=false)
        {
            var value=Text(amount,20,true);
            value.TextWrapping=TextWrapping.NoWrap;
            if(total)value.SetResourceReference(TextBlock.ForegroundProperty,"DeskAmountText");
            var caption=Text(label,14,true);
            caption.SetResourceReference(TextBlock.ForegroundProperty,"DeskDim");
            var fitted=new Viewbox{Child=value,StretchDirection=StretchDirection.DownOnly,HorizontalAlignment=HorizontalAlignment.Left};
            var card=Box(Column(caption,fitted));
            card.Padding=new Thickness(14,7,14,7);
            figures.Children.Add(card);
        }
        Figure("مجموع كشف البنك",Arabic.Money(summary.BankTotal),true);
        Figure("صافي الرواتب",Arabic.Money(summary.Net));
        Figure("استقطاعات المصارف",Arabic.Money(summary.BankDeductions));
        var head=Column(figures);
        if(!summary.ExecutionMatched || summary.ContractOverrideStale || summary.MissingNet>0)
            head.Children.Add(Text(string.Join("　·　", new[]{
                !summary.ExecutionMatched?summary.Treasury.Error??"مطابقة استقطاعات المصارف مع ملف التنفيذ غير مكتملة":null,
                summary.ContractOverrideStale?"تغيّر أساس ضمان العقود؛ راجع الاعتماد":null,
                summary.MissingNet>0?$"صافي الراتب مفقود في {summary.MissingNet} قيد":null
            }.Where(x=>x!=null)),13));
        async void EditContractAmount(){
            if(!current())return;
            try{
                await ReviewContractAmount(source,summary,false);
            }catch(Exception ex){Error(ex);}
        }
        if(!summary.ApprovedContractTotal.HasValue && (summary.ContractCount>0 || summary.ContractOverrideStale))
            AddBatchAction(actions,ButtonFor("اعتماد ضمان العقود",EditContractAmount,FluentIcons.Shield),"ضمان العقود");
        AddBatchAction(actions,BankSettingsButton(source,summary.Month,summary.Manual,current));
        var reportTitle=MonthlyBank+" - "+summary.Month;
        var preview=ButtonFor("معاينة الكشف",()=>Guard(()=>{
            if(current())new ReportWindow(WorkReports.MonthlyBank(sheet),reportTitle){Owner=this}.ShowDialog();
        }),FluentIcons.Eye,true);
        AddBatchAction(actions,PrintPreviewShortcut.Enable(preview,reportTitle));
        DockPanel.SetDock(head,Dock.Top);
        dock.Children.Add(head);
        var table = GridViewWithAmounts([2], ("القسم","Section",1.25),("البيان","Label",1.8),("المبلغ (دينار)","Amount",1));
        var rows=sheet.Rows.Select((r,i)=>new { Section=r[0],Label=r[1],Amount=Arabic.Money(sheet.Amounts[i]) }).ToArray();
        table.ItemsSource=rows;
        if(summary.ApprovedContractTotal.HasValue){
            var finalAmount=rows.Single(r=>r.Label=="المبلغ النهائي المستخدم");
            table.ContextMenuOpening+=(_,e)=>{
                var hit=e.OriginalSource as DependencyObject;
                var row=e.CursorLeft<0?table.ItemContainerGenerator.ContainerFromItem(table.SelectedItem) as DataGridRow:
                    hit==null?null:ItemsControl.ContainerFromElement(table,hit) as DataGridRow;
                if(row==null || !ReferenceEquals(row.Item,finalAmount))return;
                e.Handled=true;
                table.SelectedItem=row.Item;
                var menu=DeskOptionsButton.Menu(row);
                if(e.CursorLeft>=0)menu.Placement=PlacementMode.MousePoint;
                MenuAction(menu,"تعديل المبلغ",EditContractAmount);
                FieldCopy.AddCellAction(menu,e.CursorLeft<0?FieldCopy.CurrentCellValue(table):FieldCopy.ValueAt(hit),row);
                DeskOptionsButton.Open(menu);
            };
        }
        dock.Children.Add(new SectionDivider());
        dock.Children.Add(table);
    }

    sealed record SavedBankPeriodItem(string Month,string Range,bool Confirmed)
    {
        public string Status=>Confirmed?"معتمدة":"قيد المطابقة";
        public override string ToString()=>$"{Month} · {Range} · {Status}";
    }

    void Reconciliation(Grid host,UniformGrid ops,A.BackupSnapshot source,string month,Func<bool> current,List<A.BankPeriod> periods,Action back)
    {
        var dock=new DockPanel();host.Children.Add(dock);
        var picker=new ComboBox{
            ItemsSource=periods.Select(p=>new SavedBankPeriodItem(p.Month,
                FormattableString.Invariant($"{p.Start:yyyy/MM/dd} – {p.End:yyyy/MM/dd}"),p.IsConfirmed)).ToList(),
            ItemTemplate=(DataTemplate)FindResource("SavedBankPeriodItem"),Padding=new Thickness(7,3,7,3)
        };
        var match=periods.FindIndex(p=>p.Id==bankPeriodId);if(match<0)match=periods.FindIndex(p=>p.Month==month);picker.SelectedIndex=match<0?(periods.Count>0?0:-1):match;
        A.BankPeriod? Period()=>picker.SelectedIndex>=0?periods[picker.SelectedIndex]:null;
        var detail=Text("",13);
        var metrics=new Grid();
        var head=Column(BatchToolbar(BatchField("الفترة المحفوظة",picker),metrics,null,240,410,fitField:true),detail);
        DockPanel.SetDock(head,Dock.Top);dock.Children.Add(head);
        var table=GridViewWithAmounts([3,4], ("تاريخ المصرف","Date",1),("البيان","Description",2),("الحركة","Direction",.85),("المبلغ","Value",1),("الرصيد","Balance",1));
        table.CanUserSortColumns=false;
        dock.Children.Add(new SectionDivider());
        dock.Children.Add(table);
        Task Save(A.BankPeriod updated,decimal? judicial=null)=>SaveBankPeriod(source,periods,updated,judicial);
        void Draw(){
            var p=Period();ops.Children.Clear();metrics.Children.Clear();
            void NewPeriod(){
                var editor=new ReconciliationEditor(null,month,p){Owner=this};
                if(editor.ShowDialog()==true)_=Save(editor.ResultPeriod!);
            }
            if(p==null){
                AddBatchAction(ops,ButtonFor("فترة جديدة",NewPeriod,FluentIcons.Add,true));
                metrics.Children.Add(Text("لا توجد فترات مطابقة محفوظة."));
                detail.Visibility=Visibility.Collapsed;table.ItemsSource=null;return;
            }
            bankPeriodId=p.Id;
            var totals=A.BankReconciliation.Calculate(p);
            detail.Visibility=Visibility.Visible;
            detail.Text="تمويل الفترة　"+Arabic.Money(totals.Funding)+"　·　عدد الحركات　"+p.Movements.Count;
            if(totals.Balance!=0 && totals.OutstandingRefunds.Count>0)
                detail.Text+="　·　المتبقي من المبالغ المسترجعة　"+Arabic.Money(totals.OutstandingRefunds.Sum(r=>r.Remaining));
            if(p.Movements.Count==0)detail.Text+="　·　أضف حركة لمعاينة الكشف وتصديره.";
            metrics.Children.Add(BatchMetrics(3,true,("الافتتاحي",Arabic.Money(p.OpeningBalance)),
                ("الدائن",Arabic.Money(totals.Credits)),("المدين",Arabic.Money(totals.Debits)),("الختامي",Arabic.Money(totals.Balance))));
            table.ItemsSource=totals.Lines.Select(l=>new MovementView(l.Movement,l.Movement.Date.ToString("yyyy/MM/dd"),l.Movement.Description,l.Movement.Direction==A.MovementDirection.Credit?"دائن":"مدين",Arabic.Money(l.Movement.Amount),Arabic.Money(l.Balance))).ToArray();
            void Edit(A.BankMovement? old){
                var e=new ReconciliationEditor(p,old){Owner=this};if(e.ShowDialog()!=true)return;
                var updated=e.ResultMovement!;var rows=old==null?p.Movements.Append(updated):p.Movements.Select(m=>m.Id==old.Id?updated:m);_=Save(p with{Movements=rows.ToArray()});
            }
            async Task AddSuggestion(){
                var token=pageReads.Token;
                try{
                    var suggestions=await Task.Run(()=>BankSuggestions.For(store.Snapshot(token,p.Month),p),token);
                    if(!current()||Period()?.Id!=p.Id)return;
                    if(suggestions.Count==0){Status.Text="لا توجد مبالغ متاحة للاقتراح لهذه الفترة.";return;}
                    var choice=Choices(suggestions.Select(x=>x.Title+"　·　"+Arabic.Money(x.Amount)));
                    var date=new DatePicker{SelectedDate=p.Start.ToDateTime(TimeOnly.MinValue),DisplayDateStart=p.Start.ToDateTime(TimeOnly.MinValue),DisplayDateEnd=p.End.ToDateTime(TimeOnly.MinValue)};
                    if(!InputForm("تسجيل حركة من كشف المصرف","متابعة",Labeled("المبلغ المقترح",choice,440),Labeled("تاريخ تنفيذ الحركة في المصرف",date,270)))return;
                    var item=suggestions[choice.SelectedIndex];
                    var movement=new A.BankMovement(Guid.NewGuid(),DateOnly.FromDateTime(date.SelectedDate??throw new InvalidDataException("اختر تاريخ التنفيذ.")),item.Title,item.Amount,A.MovementDirection.Debit,item.Id,item.Lines);
                    await Save(p with{Movements=p.Movements.Append(movement).ToArray()});
                }catch(OperationCanceledException) when(token.IsCancellationRequested){}
                catch(Exception e){Error(e);}
            }
            async void Confirm(){
                bool balanced=totals.Funding>0&&totals.Balance==0;
                if(Form(p.IsConfirmed?"إلغاء اعتماد الفترة":balanced?"اعتماد الفترة":"اعتماد يدوي رغم التنبيهات",Text(p.Month+"　·　الرصيد الختامي "+Arabic.Money(totals.Balance)),
                    Text(!balanced&&!p.IsConfirmed?"التمويل أو الرصيد يحتاج مراجعة. تأكد من كشف المصرف الورقي قبل المتابعة.":"راجعت حركات الفترة ورصيدها.")))
                {
                    decimal? judicial=null;
                    int key=A.MonthNames.SortKey(p.Month);
                    if(!p.IsConfirmed && key is >=202601 and <202607 &&
                        !A.MobileTaxLedger.Read(source.SettingsPlists.GetValueOrDefault(A.BankReconciliation.SettingsKey)).ContainsKey(key)){
                        bool hasFood;
                        try{hasFood=await Task.Run(()=>store.MobileTaxGross(source,p.Month).HasValue);}
                        catch(Exception ex){Error(ex);return;}
                        if(!current()||Period()?.Id!=p.Id)return;
                        if(!hasFood){await Save(A.BankReconciliation.Confirm(p,DateTime.UtcNow));return;}
                        var value=new TextBox();
                        if(!InputForm("أمانات ضريبية","متابعة",Labeled("رسم الطابع العدلي المسجّل · "+p.Month,value,300)))return;
                        judicial=A.PayrollSpreadsheet.ParseMoney(value.Text);
                        if(judicial is null or <0){Status.Text="راجع رسم الطابع العدلي.";return;}
                    }
                    _=Save(p.IsConfirmed?A.BankReconciliation.Unconfirm(p):A.BankReconciliation.Confirm(p,DateTime.UtcNow),judicial);
                }
            }
            string title=$"{BankLedger} - {p.Month} - {p.Start:yyyy-MM-dd} - {p.End:yyyy-MM-dd}";
            Task<byte[]> Prepare()=>Task.Run(()=>A.ReconciliationPdf.Statement(p,A.TransferPreparation.Account(source),
                p.IsConfirmed||totals.Funding>0&&totals.Balance==0,Fonts()));
            bool StillSelected()=>current()&&Period()?.Id==p.Id;
            void EditPeriod(){
                if(p.IsConfirmed || !StillSelected())return;
                var editor=new ReconciliationEditor(p,month){Owner=this};
                if(editor.ShowDialog()==true)_=Save(editor.ResultPeriod!);
            }
            AddBatchAction(ops,OptionsButton(menu=>{
                void Item(string label,string symbol,Action action,bool enabled=true){
                    var icon=Glyph(symbol);AlignBatchIcon(icon);
                    var item=new MenuItem{Header=label,Icon=icon,IsEnabled=enabled};
                    item.Click+=(_,_)=>{if(StillSelected())Guard(action);};menu.Items.Add(item);
                }
                Item("كل الفترات",FluentIcons.ArrowUndo,back);
                Item("فترة جديدة",FluentIcons.CalendarLtr,NewPeriod);
                if(!p.IsConfirmed){
                    Item("تعديل الفترة",FluentIcons.Edit,EditPeriod);
                    Item("المبالغ المقترحة",FluentIcons.TextBulletListLtr,()=>_=AddSuggestion());
                    Item("تعديل الحركة",FluentIcons.Edit,()=>{if(table.SelectedItem is MovementView row)Edit(row.Item);},table.SelectedItem is MovementView);
                }
                Item(p.IsConfirmed?"إلغاء الاعتماد":"اعتماد الفترة",p.IsConfirmed?FluentIcons.LockOpen:FluentIcons.Checkmark,Confirm);
            },FluentIcons.MoreHorizontal));
            if(!p.IsConfirmed)AddBatchAction(ops,ButtonFor("إضافة حركة",()=>Edit(null),FluentIcons.Add,p.Movements.Count==0));
            if(p.Movements.Count>0)AddBatchAction(ops,PreviewButton(title,Prepare,StillSelected,primary:true,
                configurePreview:preview=>preview.AddStatementEdit(p.IsConfirmed,EditPeriod)));
        }
        picker.SelectionChanged+=(_,_)=>Guard(Draw);Draw();

    }
    sealed record MovementView(A.BankMovement Item,string Date,string Description,string Direction,string Value,string Balance);
}
