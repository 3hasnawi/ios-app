using System.Windows;
using System.Windows.Controls;

namespace AnbarPayroll.Desktop;

// Children are the tab strip at the RTL leading edge and commands at the trailing edge.
public sealed class TransferToolbarPanel : Panel
{
    const double Gap = 8;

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
        return new Size(required,Math.Max(tabs.DesiredSize.Height,commands.DesiredSize.Height));
    }

    protected override Size ArrangeOverride(Size finalSize)
    {
        if (InternalChildren.Count != 2) return finalSize;
        var tabs = InternalChildren[0];
        var commands = InternalChildren[1];
        tabs.Arrange(new Rect(0,0,tabs.DesiredSize.Width,finalSize.Height));
        commands.Arrange(new Rect(finalSize.Width-commands.DesiredSize.Width,0,
            commands.DesiredSize.Width,finalSize.Height));
        return finalSize;
    }
}
