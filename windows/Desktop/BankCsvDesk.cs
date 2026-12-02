using System.IO;
using System.Windows;
using System.Windows.Controls;
using Microsoft.Win32;
using A = SalaryDesktop.Core;

namespace AnbarPayroll.Desktop;

public partial class MainWindow
{
    const string BankCsvName = "csv";

    void BankCsvDesk()
    {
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
        void Refresh() => export.IsEnabled = rows.Count > 0 && new[] { payer.Text, account.Text, information.Text }.All(s => !string.IsNullOrWhiteSpace(s));
        foreach (var field in new[] { payer, account, information }) field.TextChanged += (_, _) => Refresh();
        var import = ButtonFor("استيراد Excel", async () => {
            if (busy || syncing) return;
            var dialog = new OpenFileDialog { Filter = "Excel (*.xlsx)|*.xlsx" };
            if (dialog.ShowDialog(this) != true) return;
            var path = dialog.FileName;
            var opened = generation;
            rows = []; grid.ItemsSource = null; filename.Text = Path.GetFileName(path); Refresh();
            await Working(() => {
                var parsed = A.BankCsvWorkbook.Read(path);
                var summary = parsed.GroupBy(r => r.BankCode).OrderBy(g => g.Key).Select(g => new {
                    Code = g.Key, Bank = g.First().Bank.Split('/')[0].Trim(), Count = g.Count(), Total = Arabic.Money(g.Sum(r => (decimal)r.Amount))
                }).ToList();
                Dispatcher.Invoke(() => {
                    if (opened != generation) return;
                    rows = parsed; grid.ItemsSource = summary; Refresh();
                });
            }, "اكتملت قراءة ملف الحوالات.", kind: ActivityKind.Import);
        }, FluentIcons.DocumentArrowDown);
        Refresh();
        var panel = new DockPanel();
        var head = Column(Bar(import, export), filename, FilterBar(("اسم الجهة الدافعة", payer, 1), ("رقم حساب الدافع (IBAN)", account, 1.2), ("بيانات الحوالة", information, 1.3)));
        DockPanel.SetDock(head, Dock.Top); panel.Children.Add(head); panel.Children.Add(grid); CanvasArea.Children.Add(panel);
    }
}
