using System.Windows;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Input;

namespace AnbarPayroll.Desktop;

internal static class GridEnter
{
    internal static void OnSelectedRow<T>(DataGrid grid, Action<T> accept)
    {
        grid.PreviewKeyDown += (_, e) => {
            if (e.Key != Key.Enter || Keyboard.Modifiers != ModifierKeys.None || grid.SelectedItem is not T selected)
                return;
            for (var item = e.OriginalSource as DependencyObject; item != null && item != grid; item = ElementTree.Parent(item)) {
                if (item is ButtonBase or TextBoxBase or ComboBox or DatePicker or
                    DataGridCell { IsEditing: true } or DataGridRow { IsEditing: true })
                    return;
            }
            e.Handled = true;
            if (!e.IsRepeat) accept(selected);
        };
    }
}
