using System.Windows;
using System.Windows.Controls;

namespace AnbarPayroll.Desktop;

// Children are the tab strip at the RTL leading edge and commands at the trailing edge.
public sealed class TransferToolbarPanel : Panel
{
    const double Gap = 8;
    bool separateRows;

    protected override Size MeasureOverride(Size available)
    {
        if (InternalChildren.Count != 2) return default;
        var tabs = InternalChildren[0];
        var commands = InternalChildren[1];
        var natural = new Size(double.PositiveInfinity, double.PositiveInfinity);
        tabs.Measure(natural);
        commands.Measure(natural);
        double gap = commands.DesiredSize.Width > 0 && tabs.DesiredSize.Width > 0 ? Gap : 0;
        double required = tabs.DesiredSize.Width + gap + commands.DesiredSize.Width;
        separateRows = required > available.Width && gap > 0;
        var row = new Size(available.Width, double.PositiveInfinity);
        tabs.Measure(row);
        commands.Measure(row);
        return separateRows
            ? new Size(Math.Max(tabs.DesiredSize.Width, commands.DesiredSize.Width),
                       tabs.DesiredSize.Height + Gap + commands.DesiredSize.Height)
            : new Size(Math.Min(available.Width, required), Math.Max(tabs.DesiredSize.Height, commands.DesiredSize.Height));
    }

    protected override Size ArrangeOverride(Size finalSize)
    {
        if (InternalChildren.Count != 2) return finalSize;
        var tabs = InternalChildren[0];
        var commands = InternalChildren[1];
        double tabHeight = separateRows ? tabs.DesiredSize.Height : finalSize.Height;
        tabs.Arrange(new Rect(0, 0, tabs.DesiredSize.Width, tabHeight));
        double commandY = separateRows ? tabHeight + Gap : 0;
        commands.Arrange(new Rect(finalSize.Width - commands.DesiredSize.Width, commandY,
                                  commands.DesiredSize.Width, Math.Max(0, finalSize.Height - commandY)));
        return finalSize;
    }
}
