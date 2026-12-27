using System.Globalization;
using System.IO;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Data;
using A = SalaryDesktop.Core;

namespace AnbarPayroll.Desktop;

public partial class MainWindow
{
    sealed class CsvEditRow(int index, A.BankCsvPayment payment)
    {
        public int Index { get; } = index;
        public string Beneficiary { get; set; } = payment.Beneficiary;
        public string Amount { get; set; } = payment.Amount.ToString(CultureInfo.InvariantCulture);
        public string Iban { get; set; } = payment.Iban;
        public string Bank { get; set; } = payment.Bank;
        public string Bic { get; set; } = payment.Bic;

        public A.BankCsvPayment Read()
        {
            var amount = A.PayrollSpreadsheet.ParseMoney(Amount);
            if (amount is null or <= 0 or > 999999999999999 || decimal.Truncate(amount.Value) != amount.Value)
                throw new InvalidDataException("أدخل المبلغ بالدينار كعدد صحيح موجب.");
            var row = new A.BankCsvPayment(Beneficiary.Trim(), (long)amount.Value, Bank.Trim(),
                Bic.Trim().ToUpperInvariant(), A.TransferPreparation.NormalizeAccount(Iban));
            row.ValidateForTransfer();
            return row;
        }
    }

    IReadOnlyList<A.BankCsvPayment>? EditBankRows(CsvBankTotal bank, IReadOnlyList<A.BankCsvPayment> original, bool canSave)
    {
        var entries = original.Select((payment, index) => (payment, index))
            .Where(item => item.payment.BankCode == bank.Code)
            .Select(item => new CsvEditRow(item.index, item.payment)).ToArray();
        if (entries.Length == 0) return null;

        var window = new ActionWindow {
            Owner = this, Title = bank.Bank + " · " + bank.Code, FlowDirection = FlowDirection.RightToLeft,
            Width = Math.Min(1080, SystemParameters.WorkArea.Width * .94),
            Height = Math.Min(530, SystemParameters.WorkArea.Height * .86), WindowStartupLocation = WindowStartupLocation.CenterOwner
        };
        var table = new DataGrid { IsReadOnly = false, AutoGenerateColumns = false, CanUserAddRows = false,
            CanUserDeleteRows = false, ItemsSource = entries };
        void Add(string title, string field, double width, bool latin = false)
        {
            var column = new DataGridTextColumn { Header = title, Width = new DataGridLength(width, DataGridLengthUnitType.Star),
                MinWidth = field == nameof(CsvEditRow.Iban) ? 218 : latin ? 125 : 90, Binding = new Binding(field) { Mode = BindingMode.TwoWay, UpdateSourceTrigger = UpdateSourceTrigger.PropertyChanged } };
            bool isAmount = field == nameof(CsvEditRow.Amount);
            var display = new Style(typeof(TextBlock), (Style)table.FindResource(isAmount ? "GridAmountText" : "GridValueText"));
            if (latin || isAmount) {
                var editor = new Style(typeof(TextBox), (Style)table.FindResource(typeof(TextBox)));
                if (latin) {
                    display.Setters.Add(new Setter(FlowDirectionProperty, FlowDirection.LeftToRight));
                    editor.Setters.Add(new Setter(FlowDirectionProperty, FlowDirection.LeftToRight));
                }
                if (isAmount) editor.Setters.Add(new Setter(FontWeightProperty, FontWeights.SemiBold));
                column.EditingElementStyle = editor;
            }
            column.ElementStyle = display;
            table.Columns.Add(column);
        }
        Add("اسم المستفيد", nameof(CsvEditRow.Beneficiary), 2);
        Add("المبلغ", nameof(CsvEditRow.Amount), 1);
        Add("رقم الحساب (IBAN)", nameof(CsvEditRow.Iban), 2.2, true);
        Add("المصرف", nameof(CsvEditRow.Bank), 1.4);
        Add("SWIFT", nameof(CsvEditRow.Bic), 1.1, true);

        IReadOnlyList<A.BankCsvPayment>? result = null;
        var feedback = Text("");
        feedback.Visibility = Visibility.Collapsed;
        void Accept()
        {
            if (!table.CommitEdit(DataGridEditingUnit.Cell, true) || !table.CommitEdit(DataGridEditingUnit.Row, true)) return;
            var edited = original.ToArray();
            foreach (var entry in entries) {
                try { edited[entry.Index] = entry.Read(); }
                catch (InvalidDataException ex) {
                    table.SelectedItem = entry;
                    table.ScrollIntoView(entry);
                    feedback.Text = $"الحوالة «{original[entry.Index].Beneficiary}» · {ex.Message}";
                    feedback.Visibility = Visibility.Visible;
                    return;
                }
            }
            result = edited;
            window.DialogResult = true;
        }
        GridEnter.OnSelectedRow<CsvEditRow>(table, _ => Accept());
        var body = new DockPanel { Margin = new Thickness(12) };
        var actions = Column(feedback, CommandRow(ButtonFor(canSave ? "حفظ" : "تطبيق على الدفعة", Accept, FluentIcons.Save, true, acceptOnEnter:true),
            ButtonFor("إلغاء", () => window.DialogResult = false)));
        DockPanel.SetDock(actions, Dock.Bottom);
        body.Children.Add(actions);
        body.Children.Add(table);
        window.Content = body;
        return window.ShowDialog() == true ? result : null;
    }
}
