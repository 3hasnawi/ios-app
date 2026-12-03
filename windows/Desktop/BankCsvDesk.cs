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
        void Refresh() => save.IsEnabled = export.IsEnabled = rows.Count > 0 && new[] { payer.Text, account.Text, information.Text }.All(s => !string.IsNullOrWhiteSpace(s));
        void ShowRows(){
            grid.ItemsSource=rows.GroupBy(r=>r.BankCode).OrderBy(g=>g.Key).Select(g=>new{
                Code=g.Key,Bank=g.First().Bank.Split('/')[0].Trim(),Count=g.Count(),Total=Arabic.Money(g.Sum(r=>(decimal)r.Amount))
            }).ToArray();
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
        void ChooseAccount(){
            if(busy || syncing)return;
            var saved=source?.Accounts.Where(a=>A.TransferPreparation.ValidIban(a.Iban)).OrderBy(a=>a.Entity).ToArray()??[];
            var choices=Choices(saved.Select(a=>a.Entity+" · "+a.Iban));choices.SelectedIndex=-1;
            if(ConfirmForm("حساب الدافع","اختيار",Labeled("الحسابات المحفوظة",choices,360)) && choices.SelectedIndex>=0){
                var selected=saved[choices.SelectedIndex];account.Text=selected.Iban;
                if(string.IsNullOrWhiteSpace(payer.Text))payer.Text=selected.Entity;
            }
        }
        void EditPayments()=>Guard(()=>{
            if(busy || syncing || rows.Count==0)return;
            var payments=GridView(("المستفيد","Beneficiary",2),("المبلغ","Amount",1),("المصرف","Bank",1.5));
            payments.Height=300;payments.MinWidth=500;payments.ItemsSource=rows;payments.SelectedIndex=0;
            if(!ConfirmForm("حوالات الدفعة","تعديل",payments) || payments.SelectedIndex<0)return;
            var i=payments.SelectedIndex;var r=rows[i];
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
            var options=OptionsButton(menu=>{
                MenuAction(menu,"اختيار حساب دافع محفوظ",ChooseAccount,source?.Accounts.Any(a=>A.TransferPreparation.ValidIban(a.Iban))==true);
                MenuAction(menu,"تعديل الحوالات",EditPayments,rows.Count>0);
                if(savedSection){
                    MenuAction(menu,"استبدال ملف Excel",()=>_=Import());
                    MenuAction(menu,"حذف الدفعة",()=>_=Remove());
                }
            });
            options.IsEnabled=!savedSection || current!=null;
            toolbar.Children.Add(options);toolbar.Children.Add(save);toolbar.Children.Add(export);
        }
        var strip=new ScrollViewer{Content=toolbar,HorizontalScrollBarVisibility=ScrollBarVisibility.Auto,VerticalScrollBarVisibility=ScrollBarVisibility.Disabled};
        DockPanel.SetDock(strip,Dock.Top);panel.Children.Add(strip);
        var fields=Column(filename,FilterBar(("اسم الجهة الدافعة",payer,1),("رقم حساب الدافع (IBAN)",account,1.2),("بيانات الحوالة",information,1.3)));
        DockPanel.SetDock(fields,Dock.Top);details.Children.Add(fields);details.Children.Add(grid);
        var content=new Grid();content.Children.Add(details);content.Children.Add(empty);panel.Children.Add(content);
        Open(null);RenderToolbar();CanvasArea.Children.Add(panel);
    }
}
