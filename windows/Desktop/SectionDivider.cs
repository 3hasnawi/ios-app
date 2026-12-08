using System.Windows;
using System.Windows.Controls;

namespace AnbarPayroll.Desktop;

internal sealed class SectionDivider : Border
{
    public SectionDivider()
    {
        Height = 1;
        Margin = new Thickness(0, 3, 0, 3);
        SnapsToDevicePixels = true;
        IsHitTestVisible = false;
        SetResourceReference(BackgroundProperty, "DeskSectionDivider");
        DockPanel.SetDock(this, Dock.Top);
    }

    public static DockPanel Above(UIElement results)
    {
        var panel = new DockPanel();
        panel.Children.Add(new SectionDivider());
        panel.Children.Add(results);
        return panel;
    }
}
