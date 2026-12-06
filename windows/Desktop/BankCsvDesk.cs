using System.IO;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Automation;
using Microsoft.Win32;
using A = SalaryDesktop.Core;

namespace AnbarPayroll.Desktop;

public partial class MainWindow
{
    const string BankCsvName = "csv";

    sealed record CsvBankTotal(string Code, string Bank, int Count, string Total);
    sealed record CsvPaymentChoice(int Index, A.BankCsvPayment Payment);

    async Task BankCsvDesk()
    {
        var openedPage=generation;
        A.BackupSnapshot? source=null;
        BankCsvLibrary library;
        try{
            (source,library)=await Task.Run(()=>{
                var snapshot=store.Active==null?null:store.Snapshot();
                return (snapshot,BankCsvLibrary.Read(snapshot?.SettingsPlists.GetValueOrDefault(BankCsvLibrary.Key)));
            });
        }catch(Exception ex){if(openedPage==generation)Error(ex);return;}
        if(openedPage!=generation)return;
        var batches=Choices([]);
        batches.ItemTemplate=null;
        batches.DisplayMemberPath=nameof(BankCsvBatch.Name);
        BankCsvBatch? current=null;
        bool updating=false,dirty=false,savedSection=false;
        var panel = new DockPanel();
        var toolbar = new StackPanel { Orientation = Orientation.Horizontal, Margin = new Thickness(4) };
        var details = new DockPanel();
        var empty = Text("لا توجد دفعات محفوظة.");
        AutomationProperties.SetName(batches,"اختيار دفعة محفوظة");
        batches.Width=170;
        var payer = new TextBox();
        var account = new TextBox { FlowDirection = FlowDirection.LeftToRight };
        CsvPayerLookup.Attach(payer, account, source?.Accounts ?? [], () => updating);
        var information = new TextBox();
        var filename = Text("");
        var grid = GridView(("المصرف", "Bank", 2), ("رمز المصرف", "Code", 1), ("عدد الحوالات", "Count", 1), ("المجموع (د.ع)", "Total", 1));
        IReadOnlyList<A.BankCsvPayment> rows = [];
        var export = ButtonFor("تصدير ملفات CSV", async () => {
            if (busy || syncing) return;
            var folder = new OpenFolderDialog { Title = "اختر مكان حفظ مجلد الحوالات" };
            if (folder.ShowDialog(this) != true) return;
            var selection = rows;
            string name = payer.Text, iban = account.Text, info = information.Text, parent = folder.FolderName;
            var now = DateTimeOffset.UtcNow;
            string target = Path.Combine(parent, "CSV-" + now.ToLocalTime().ToString("yyyyMMdd-HHmmss"));
            await Working(() => {
                var files = A.BankCsvWorkbook.Files(selection, name, iban, info, A.BankReconciliation.BaghdadDay(now));
                string staging = Path.Combine(parent, ".csv-" + Guid.NewGuid().ToString("N"));
                Directory.CreateDirectory(staging);
                try {
                    foreach (var (file, data) in files) File.WriteAllBytes(Path.Combine(staging, file), data);
                    Directory.Move(staging, target);
                } finally { if (Directory.Exists(staging)) Directory.Delete(staging, true); }
            }, "حُفظت ملفات المصارف في " + target, kind: ActivityKind.Execute);
        }, FluentIcons.Document, true);
        var save = ButtonFor("حفظ", () => {}, FluentIcons.Save);
        save.Click += async (_, _) => await Save();
        void Refresh() => save.IsEnabled = export.IsEnabled = rows.Count > 0 && A.TransferPreparation.ValidIban(account.Text) && !string.IsNullOrWhiteSpace(payer.Text) && !string.IsNullOrWhiteSpace(information.Text);
        void ShowRows(){
            grid.ItemsSource=rows.GroupBy(r=>r.BankCode).OrderBy(g=>g.Key).Select(g=>new CsvBankTotal(
                g.Key, g.First().Bank.Split('/')[0].Trim(), g.Count(), Arabic.Money(g.Sum(r=>(decimal)r.Amount)))).ToArray();
            Refresh();
        }
        void Open(BankCsvBatch? batch){
            updating=true;
            current=batch; rows=batch?.Rows??[];
            filename.Text=batch?.Filename??""; payer.Text=batch?.Payer??""; account.Text=batch?.Account??""; information.Text=batch?.Information??"";
            batches.ItemsSource=library.Batches; batches.SelectedItem=batch;
            ShowRows(); dirty=false; updating=false;
            details.Visibility=savedSection && batch==null ? Visibility.Collapsed : Visibility.Visible;
            empty.Visibility=details.Visibility==Visibility.Visible ? Visibility.Collapsed : Visibility.Visible;
        }
        bool Discard()=>!dirty || ConfirmForm("تجاهل تعديلات الدفعة؟","متابعة",Text("توجد تعديلات لم تُحفظ."));
        batches.SelectionChanged+=(_,_)=>{
            if(updating)return;
            var selected=batches.SelectedItem as BankCsvBatch;
            if(busy || syncing || !Discard()){updating=true;batches.SelectedItem=current;updating=false;return;}
            Open(selected);
        };
        foreach (var field in new[] { payer, account, information }) field.TextChanged += (_, _) => { if(!updating)dirty=true;Refresh(); };
        async Task Save(){
            if(busy || syncing)return;
            var name=new TextBox{Text=current?.Name??""};
            if(!ConfirmForm("حفظ الدفعة","حفظ",Labeled("اسم الدفعة",name,330)))return;
            var batch=new BankCsvBatch(current?.Id??Guid.NewGuid(),name.Text.Trim(),filename.Text,payer.Text.Trim(),
                A.TransferPreparation.NormalizeAccount(account.Text),information.Text.Trim(),rows.ToList());
            panel.IsEnabled=false;
            try { await Working(()=>{
                var saved=store.SaveCsvBatch(source,batch.Id,batch);
                var updated=BankCsvLibrary.Read(saved.SettingsPlists[BankCsvLibrary.Key]);
                source=saved;library=updated;
            },"حُفظت الدفعة.",()=>{
                savedSection=true; Open(library.Batches.Single(b=>b.Id==batch.Id)); RenderToolbar();
            }); } finally { panel.IsEnabled=true; }
        }
        async Task Remove(){
            if(busy || syncing || current is not {} selected || !ConfirmForm("حذف الدفعة؟","حذف",Text(selected.Name)))return;
            panel.IsEnabled=false;
            try { await Working(()=>{
                var saved=store.SaveCsvBatch(source,selected.Id,null);
                library=BankCsvLibrary.Read(saved.SettingsPlists[BankCsvLibrary.Key]);source=saved;
            },"حُذفت الدفعة.",()=>{ Open(library.Batches.FirstOrDefault()); RenderToolbar(); });
            } finally { panel.IsEnabled=true; }
        }
        void EditPayment(CsvBankTotal bankTotal)=>Guard(()=>{
            if(busy || syncing)return;
            var choices=rows.Select((payment,index)=>new CsvPaymentChoice(index,payment))
                .Where(choice=>choice.Payment.BankCode==bankTotal.Code).ToArray();
            if(choices.Length==0)return;
            var selected=choices[0];
            if(choices.Length>1){
                var payments=GridView(("المستفيد","Payment.Beneficiary",2),("المبلغ","Payment.Amount",1),("المصرف","Payment.Bank",1.5));
                payments.Height=300;payments.MinWidth=500;payments.ItemsSource=choices;payments.SelectedIndex=0;
                if(!ConfirmForm("حوالات " + bankTotal.Bank,"تعديل",payments) || payments.SelectedItem is not CsvPaymentChoice choice)return;
                selected=choice;
            }
            var i=selected.Index;var r=selected.Payment;
            var who=new TextBox{Text=r.Beneficiary};var money=new TextBox{Text=r.Amount.ToString()};var bank=new TextBox{Text=r.Bank};
            var iban=new TextBox{Text=r.Iban};var bic=new TextBox{Text=r.Bic};
            if(!ConfirmForm("تعديل الحوالة","تطبيق",Labeled("المستفيد",who,320),Labeled("المبلغ",money,320),
                Labeled("المصرف",bank,320),Labeled("IBAN",iban,320),Labeled("SWIFT",bic,320)))return;
            var amount=A.PayrollSpreadsheet.ParseMoney(money.Text);
            if(amount is null or <=0 or >999999999999999 || decimal.Truncate(amount.Value)!=amount.Value)throw new InvalidDataException("راجع مبلغ الحوالة بالدينار.");
            var revised=new A.BankCsvPayment(who.Text.Trim(),(long)amount.Value,bank.Text.Trim(),bic.Text.Trim().ToUpperInvariant(),A.TransferPreparation.NormalizeAccount(iban.Text));
            revised.Validate();var paymentsList=rows.ToList();paymentsList[i]=revised;rows=paymentsList;dirty=true;ShowRows();
        });
        async Task Import(){
            if (busy || syncing) return;
            var dialog = new OpenFileDialog { Filter = "Excel (*.xlsx)|*.xlsx" };
            if (dialog.ShowDialog(this) != true) return;
            var path = dialog.FileName;
            var opened = generation;

            await Working(() => {
                var parsed = A.BankCsvWorkbook.Read(path);
                Dispatcher.Invoke(() => {
                    if (opened != generation) return;
                    rows=parsed;filename.Text=Path.GetFileName(path);dirty=true;ShowRows();
                });
            }, "اكتملت قراءة ملف الحوالات.", kind: ActivityKind.Import);
        }
        void Select(bool saved){
            if(savedSection==saved || busy || syncing || !Discard())return;
            savedSection=saved;
            Open(saved ? library.Batches.FirstOrDefault() : null);
            RenderToolbar();
        }
        void RenderToolbar(){
            toolbar.Children.Clear();
            var tabs=new UniformGrid{Rows=1,Columns=2};
            AddBatchAction(tabs,SectionTab("دفعة جديدة",()=>Select(false),FluentIcons.Add,!savedSection));
            AddBatchAction(tabs,SectionTab("دفعات محفوظة",()=>Select(true),FluentIcons.FolderOpen,savedSection));
            toolbar.Children.Add(tabs);
            if(savedSection){
                batches.IsEnabled=library.Batches.Count>0;
                toolbar.Children.Add(batches);
            }else{
                toolbar.Children.Add(ButtonFor("استيراد Excel",()=>_=Import(),FluentIcons.DocumentArrowDown));
            }
            toolbar.Children.Add(save);toolbar.Children.Add(export);
        }
        void AddBatchActions(ContextMenu menu){
            if(!savedSection || current==null)return;
            MenuAction(menu,"استبدال ملف Excel",()=>_=Import());
            MenuAction(menu,"حذف الدفعة",()=>_=Remove());
        }
        var bankMenu=new ContextMenu{FlowDirection=FlowDirection.RightToLeft};
        grid.ContextMenu=bankMenu;
        grid.ContextMenuOpening+=(_,e)=>{
            bankMenu.Items.Clear();
            var hit=e.OriginalSource as DependencyObject;
            var bank=e.CursorLeft<0 ? grid.CurrentItem as CsvBankTotal :
                hit!=null && ItemsControl.ContainerFromElement(grid,hit) is DataGridRow row ? row.Item as CsvBankTotal : null;
            if(bank!=null) MenuAction(bankMenu,"تعديل الحوالة",()=>EditPayment(bank));
            var value=e.CursorLeft<0 ? FieldCopy.CurrentCellValue(grid) : FieldCopy.ValueAt(hit);
            FieldCopy.AddCellAction(bankMenu,value,grid);
            AddBatchActions(bankMenu);
            if(bankMenu.Items.Count==0)e.Handled=true;
        };
        var batchMenu=new ContextMenu{FlowDirection=FlowDirection.RightToLeft};
        batches.ContextMenu=batchMenu;
        batches.ContextMenuOpening+=(_,e)=>{
            batchMenu.Items.Clear();
            AddBatchActions(batchMenu);
            FieldCopy.AddCellAction(batchMenu,current?.Name,batches);
            if(batchMenu.Items.Count==0)e.Handled=true;
        };
        var strip=new ScrollViewer{Content=toolbar,HorizontalScrollBarVisibility=ScrollBarVisibility.Auto,VerticalScrollBarVisibility=ScrollBarVisibility.Disabled};
        DockPanel.SetDock(strip,Dock.Top);panel.Children.Add(strip);
        var fields=Column(filename,FilterBar(("اسم الجهة الدافعة",payer,1),("رقم حساب الدافع (IBAN)",account,1.2),("بيانات الحوالة",information,1.3)));
        DockPanel.SetDock(fields,Dock.Top);details.Children.Add(fields);details.Children.Add(grid);
        var content=new Grid();content.Children.Add(details);content.Children.Add(empty);panel.Children.Add(content);
        Open(null);RenderToolbar();CanvasArea.Children.Add(panel);
    }
}
