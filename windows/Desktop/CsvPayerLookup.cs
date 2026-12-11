using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Input;
using A = SalaryDesktop.Core;

namespace AnbarPayroll.Desktop;

internal static class CsvPayerLookup
{
    sealed record Choice(string Entity, string Iban, string Branch)
    {
        public string Label => Entity + (string.IsNullOrWhiteSpace(Branch) ? "" : " · " + Branch) + "\n\u2066" + Iban + "\u2069";
    }

    internal static void Attach(TextBox payer, TextBox account, IEnumerable<A.ExecutionAccount> accounts, Func<bool> updating)
    {
        var saved = accounts.Where(a => A.TransferPreparation.ValidIban(a.Iban))
            .Select(a => new Choice(a.Entity, A.TransferPreparation.NormalizeAccount(a.Iban), a.Branch))
            .Distinct().OrderBy(a => a.Entity).ThenBy(a => a.Branch).ToArray();
        var results = new ListBox { MaxHeight = 230, Focusable = false, DisplayMemberPath = nameof(Choice.Label),
            FlowDirection = FlowDirection.RightToLeft };
        results.SetResourceReference(Control.BackgroundProperty, "DeskReviewSurface");
        results.SetResourceReference(Control.ForegroundProperty, "DeskInk");
        results.SetResourceReference(Control.BorderBrushProperty, "DeskLine");
        AutomationProperties.SetName(results, "الحسابات المحفوظة المطابقة");
        var popup = new Popup { Child = results, Placement = PlacementMode.Bottom, Focusable = false };
        Window? owner = null;
        void OutsideClick(object sender, MouseButtonEventArgs e)
        {
            if (!popup.PlacementTarget.IsMouseOver && !results.IsMouseOver) popup.IsOpen = false;
        }
        void Deactivate(object? sender, EventArgs e) => popup.IsOpen = false;
        popup.Opened += (_, _) => {
            owner = Window.GetWindow(account);
            if (owner == null) return;
            owner.PreviewMouseDown += OutsideClick;
            owner.Deactivated += Deactivate;
        };
        popup.Closed += (_, _) => {
            if (owner == null) return;
            owner.PreviewMouseDown -= OutsideClick;
            owner.Deactivated -= Deactivate;
            owner = null;
        };
        bool choosing = false;
        string priorAccount = "";
        account.ToolTip = "اكتب اسم الجهة للبحث أو أدخل رقم الحساب يدويًا.";
        account.GotKeyboardFocus += (_, _) => priorAccount = account.Text;

        void Choose(Choice item)
        {
            var field = (TextBox)popup.PlacementTarget;
            choosing = true;
            popup.IsOpen = false;
            account.Text = priorAccount = item.Iban;
            if (field == payer || string.IsNullOrWhiteSpace(payer.Text)) payer.Text = item.Entity;
            field.CaretIndex = field.Text.Length;
            choosing = false;
        }

        results.PreviewMouseLeftButtonDown += (_, e) => {
            if (e.OriginalSource is DependencyObject hit &&
                ItemsControl.ContainerFromElement(results, hit) is ListBoxItem { Content: Choice choice })
            {
                e.Handled = true;
                Choose(choice);
            }
        };
        foreach (var field in new[] { payer, account })
        {
            field.TextChanged += (_, _) => {
                if (choosing || updating() || !field.IsKeyboardFocused) return;
                var query = Arabic.Match(field.Text);
                if (query.Length == 0 || (field == account && A.TransferPreparation.ValidIban(field.Text)))
                {
                    popup.IsOpen = false;
                    if (field == account && query.Length > 0) priorAccount = field.Text;
                    return;
                }
                var number = A.TransferPreparation.NormalizeAccount(field.Text);
                var matches = saved.Where(a => Arabic.Match(a.Entity).Contains(query) ||
                    (number.Length > 0 && a.Iban.Contains(number, StringComparison.Ordinal))).ToArray();
                results.ItemsSource = matches;
                results.SelectedIndex = -1;
                results.Width = field.ActualWidth;
                popup.PlacementTarget = field;
                popup.IsOpen = matches.Length > 0;
            };
            field.PreviewKeyDown += (_, e) => {
                if (!popup.IsOpen || popup.PlacementTarget != field) return;
                switch (e.Key)
                {
                    case Key.Escape:
                        popup.IsOpen = false;
                        if (field == account)
                        {
                            choosing = true;
                            account.Text = priorAccount;
                            account.SelectAll();
                            choosing = false;
                        }
                        break;
                    case Key.Down:
                    case Key.Up:
                        results.SelectedIndex = Math.Clamp(results.SelectedIndex + (e.Key == Key.Down ? 1 : -1), 0, results.Items.Count - 1);
                        results.ScrollIntoView(results.SelectedItem);
                        break;
                    case Key.Enter when results.SelectedItem is Choice selected:
                        Choose(selected);
                        break;
                    default: return;
                }
                e.Handled = true;
            };
            field.LostKeyboardFocus += (_, _) => popup.IsOpen = false;
            field.Unloaded += (_, _) => popup.IsOpen = false;
        }
    }
}
