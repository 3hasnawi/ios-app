using System.Globalization;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Data;
using A = SalaryDesktop.Core;

namespace AnbarPayroll.Desktop;

public partial class MainWindow
{
    sealed class AuditLedgerEntry(A.SalaryReviewRow row)
    {
        public A.SalaryReviewRow Source => row;
        public string Name => row.Name;
        public string Kind => row.Kind;
        public string Category { get; } = ReviewTitle(row.Kind);
        public string SearchName { get; } = A.PayrollAnalysis.Normalize(row.Name);
        public bool Important => PayrollPriority(Kind) == ReviewPriority.High;
        public decimal? Difference => Kind is "تغيّر الصافي" or "حساب الصافي" or "مجموع الاستقطاعات" or "مطابقة استقطاعات المنتسبين"
            ? row.After - row.Before : null;
        public string DisplayDifference => Difference?.ToString("+#,##0.############;-#,##0.############;0", CultureInfo.InvariantCulture) ?? "—";

        public string Detail
        {
            get
            {
                var (before, after) = Kind switch
                {
                    "حساب الصافي" => ("الصافي المتوقع", "الصافي المسجّل"),
                    "مجموع الاستقطاعات" or "مطابقة استقطاعات المنتسبين" => ("استقطاعات المصارف", "مجموع الجهات"),
                    "استقطاع بلا راتب" or "الرعاية الصحية" => ("", "مبلغ الاستقطاع"),
                    _ => ("صافي الراتب السابق", "صافي الراتب الحالي")
                };
                var parts = new List<string>();
                if (!string.IsNullOrWhiteSpace(row.Detail)) parts.Add(row.Detail);
                if (row.Before is decimal previous) parts.Add(before + " " + A.ReportSheet.Money(previous));
                if (row.After is decimal current) parts.Add(after + " " + A.ReportSheet.Money(current));
                return string.Join("　·　", parts);
            }
        }
    }

    void ShowAuditLedger(A.SalaryReviewResult result, string? initial)
    {
        const string all = "كل الحالات";
        var entries = result.Rows.Select(r => new AuditLedgerEntry(r)).OrderByDescending(r => r.Important).ToList();
        var filter = Choices(new[] { all }.Concat(entries.Select(r => r.Category).Distinct()));
        if (initial != null && filter.Items.Contains(initial)) filter.SelectedItem = initial;
        var search = new TextBox();
        bool Shared() => Equals(filter.SelectedItem, ReviewTitle("رقم مكرر"));
        var groups = GridView(("نوع الرقم", "Label", 1), ("الرقم المكرّر", "Printed", 1.3),
            ("عدد الأسماء", "Names.Length", 0.8), ("الأسماء المشتركة", "NameList", 2.5));
        AutomationProperties.SetName(groups, "الأرقام المشتركة");
        groups.RowHeight = double.NaN;
        foreach (var column in groups.Columns.OfType<DataGridTextColumn>())
        {
            var style = new Style(typeof(TextBlock), column.ElementStyle);
            style.Setters.Add(new Setter(TextBlock.TextWrappingProperty, TextWrapping.Wrap));
            column.ElementStyle = style;
        }
        var table = GridViewWithAmounts([2], ("المنتسب", "Name", 2), ("الحالة", "Kind", 1.55), ("الفرق", "DisplayDifference", 1));
        AutomationProperties.SetName(table, "سجل تدقيق الرواتب");
        table.Columns[2].SortMemberPath = nameof(AuditLedgerEntry.Difference);
        var kindColumn = (DataGridTextColumn)table.Columns[1];
        var severity = new Style(typeof(TextBlock), kindColumn.ElementStyle);
        var important = new DataTrigger { Binding = new Binding(nameof(AuditLedgerEntry.Important)), Value = true };
        important.Setters.Add(new Setter(TextBlock.ForegroundProperty, new DynamicResourceExtension("SystemFillColorCriticalBrush")));
        important.Setters.Add(new Setter(TextBlock.FontWeightProperty, FontWeights.SemiBold));
        severity.Triggers.Add(important);
        kindColumn.ElementStyle = severity;

        var dock = new DockPanel();
        void DockElement(UIElement element, Dock side)
        {
            DockPanel.SetDock(element, side);
            dock.Children.Add(element);
        }
        var preview = ButtonFor("معاينة الكشف", () => Guard(() =>
        {
            if (Shared())
            {
                var selectedGroups = groups.Items.Cast<AuditStatements.SharedNumber>().ToArray();
                var report = AuditStatements.SharedNumberReport(ReportHeader(),
                    "الأرقام الوظيفية والموحّدة المكرّرة · " + result.Month, selectedGroups);
                new ReportWindow(report) { Owner = this }.ShowDialog();
                return;
            }
            var rows = table.Items.Cast<AuditLedgerEntry>().Select(r => r.Source).ToArray();
            string period = result.PreviousMonth is {} previous ? previous+" ← "+result.Month : result.Month;
            string title = AuditName + " · " + filter.SelectedItem + " · " + period;
            if (!string.IsNullOrWhiteSpace(search.Text)) title += " · " + search.Text.Trim();
            new ReportWindow(AuditStatements.Payroll(ReportHeader(),title,rows,showStatus:filter.SelectedItem is all or "IBAN")) { Owner = this }.ShowDialog();
        }), FluentIcons.Eye, primary: true);
        PrintPreviewShortcut.Enable(preview);

        var comparison = Text(result.ComparisonNote ?? ("شهر المقارنة · " + result.PreviousMonth), 13);
        comparison.SetResourceReference(TextBlock.ForegroundProperty, "DeskDim");
        var header = new DockPanel { Margin = new Thickness(7, 2, 7, 6) };
        DockPanel.SetDock(preview, Dock.Right);
        header.Children.Add(preview);
        header.Children.Add(Column(Text(result.Month, 20, true), comparison));
        DockElement(header, Dock.Top);
        DockElement(FilterBar(("بحث بالاسم أو الرقم المكرّر", search, 1.5), ("نوع الحالة", filter, 1)), Dock.Top);

        if (result.Notes.Count > 0)
        {
            var notes = new Expander
            {
                Header = "ملاحظات التدقيق (" + result.Notes.Count + ")",
                Margin = new Thickness(6, 2, 6, 2),
                Content = new ScrollViewer { MaxHeight = 108, VerticalScrollBarVisibility = ScrollBarVisibility.Auto,
                    Content = Text(string.Join(Environment.NewLine, result.Notes), 13) }
            };
            DockElement(notes, Dock.Bottom);
        }

        var description = Text("", 14);
        var details = Box(description, "DeskSoft");
        details.Padding = new Thickness(10, 6, 10, 6);
        details.Visibility = Visibility.Collapsed;
        DockElement(details, Dock.Bottom);
        table.CurrentCellChanged += (_, _) =>
        {
            var entry = table.CurrentCell.Item as AuditLedgerEntry;
            description.Text = entry == null ? "" : entry.Name + "　·　" + entry.Detail;
            details.Visibility = entry == null ? Visibility.Collapsed : Visibility.Visible;
        };

        var empty = Text("", 15);
        empty.HorizontalAlignment = HorizontalAlignment.Center;
        empty.IsHitTestVisible = false;
        var surface = new Grid();
        surface.Children.Add(table);
        surface.Children.Add(groups);
        surface.Children.Add(empty);
        var frame = Box(surface);
        frame.Padding = new Thickness(5);
        table.BorderThickness = new Thickness(0);
        dock.Children.Add(new SectionDivider());
        dock.Children.Add(frame);
        CanvasArea.Children.Add(dock);

        void FilterRows()
        {
            groups.Visibility = Shared() ? Visibility.Visible : Visibility.Collapsed;
            table.Visibility = Shared() ? Visibility.Collapsed : Visibility.Visible;
            if (Shared())
            {
                var matches = AuditStatements.SharedNumbers(result.Rows, search.Text);
                groups.ItemsSource = matches;
                preview.IsEnabled = matches.Length > 0;
                empty.Text = "لا توجد أرقام مكرّرة تطابق البحث.";
                empty.Visibility = matches.Length == 0 ? Visibility.Visible : Visibility.Collapsed;
                details.Visibility = Visibility.Collapsed;
                Status.Text = $"عدد الأرقام المكرّرة {matches.Length:N0}";
                return;
            }
            string name = A.PayrollAnalysis.Normalize(search.Text);
            var rows = entries.Where(r => (filter.SelectedIndex == 0 || Equals(r.Category, filter.SelectedItem))
                && r.SearchName.Contains(name, StringComparison.Ordinal)).ToList();
            table.ItemsSource = rows;
            details.Visibility = Visibility.Collapsed;
            preview.IsEnabled = rows.Count != 0;
            empty.Text = entries.Count == 0 ? "لا توجد حالات تدقيق لهذا الشهر." : "لا توجد حالات تطابق البحث والتصفية.";
            empty.Visibility = rows.Count == 0 ? Visibility.Visible : Visibility.Collapsed;
            Status.Text = $"الحالات المعروضة {rows.Count:N0} من {entries.Count:N0}";
        }
        filter.SelectionChanged += (_, _) => FilterRows();
        search.TextChanged += (_, _) => FilterRows();
        FilterRows();
    }
}
