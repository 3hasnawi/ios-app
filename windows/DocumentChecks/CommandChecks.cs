using System.IO;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Media;
using AnbarPayroll.Desktop;

internal static class CommandChecks
{
    static IEnumerable<T> Visuals<T>(DependencyObject node) where T:DependencyObject
    {
        if(node is T match)yield return match;
        for(int i=0;i<VisualTreeHelper.GetChildrenCount(node);i++)
            foreach(var child in Visuals<T>(VisualTreeHelper.GetChild(node,i)))yield return child;
    }

    internal static void Verify(FrameworkElement root,string name)
    {
        root.UpdateLayout();
        foreach(var strip in Visuals<CommandStrip>(root).Where(x=>x.IsVisible)){
            var buttons=CommandStrip.Buttons(strip.Content).Where(b=>b.IsVisible).ToArray();
            if(buttons.Length==0)continue;
            var bounds=buttons.Select(b=>b.TransformToAncestor(strip).TransformBounds(new Rect(b.RenderSize))).OrderBy(r=>r.X).ToArray();
            if(bounds.Any(r=>r.Width<=0 || r.Height<=0) || bounds.Max(r=>r.Top)>=bounds.Min(r=>r.Bottom) ||
                bounds.Zip(bounds.Skip(1)).Any(pair=>pair.First.Right>pair.Second.Left+1))
                throw new InvalidDataException("Misaligned commands "+name+" "+string.Join(",",buttons.Select(AutomationProperties.GetName)));
            if(strip.ScrollableWidth>1)
                Console.WriteLine($"SCROLL {name} {strip.ViewportWidth:F0}/{strip.ExtentWidth:F0}");
            Console.WriteLine($"ROW {name} {buttons.Length}");
        }
        foreach(var panel in Visuals<WrapPanel>(root).Where(p=>p.IsVisible)){
            var buttons=panel.Children.OfType<Button>().Where(b=>b.IsVisible).ToArray();
            if(buttons.Length>1 && buttons.Select(b=>b.TranslatePoint(new Point(0,b.ActualHeight/2),panel).Y).Distinct().Count()>1)
                throw new InvalidDataException("Wrapped commands "+name);
        }
    }

    internal static void Editor(Window editor,string theme)
    {
        var tabs=Visuals<TabControl>(editor).Single();
        var initial=tabs.SelectedIndex;
        if(tabs.Items.Count!=5)throw new InvalidDataException("Missing editor tabs");
        for(int active=0;active<tabs.Items.Count;active++){
            tabs.SelectedIndex=active;editor.UpdateLayout();
            foreach(TabItem item in tabs.Items){
                var header=(Panel)item.Header;
                var color=(SolidColorBrush)editor.FindResource(item.IsSelected?"DeskPrimaryText":"DeskInk");
                if(header.Children.OfType<TextBlock>().Single().Foreground is not SolidColorBrush text || text.Color!=color.Color ||
                    header.Children.OfType<CenteredIcon>().Single().Foreground is not SolidColorBrush icon || icon.Color!=color.Color)
                    throw new InvalidDataException("Letter tab contrast "+AutomationProperties.GetName(item));
            }
            var page=(StackPanel)((ScrollViewer)((TabItem)tabs.SelectedItem).Content).Content;
            var normal=(SolidColorBrush)editor.FindResource("DeskInk");
            if(page.Children.OfType<TextBlock>().Any(t=>t.Foreground is not SolidColorBrush ink || ink.Color!=normal.Color))
                throw new InvalidDataException("Letter page labels "+active);
            Verify(editor,"editor-"+active+"-"+theme);
            if(active==2){
                foreach(var toggle in Visuals<ToggleButton>(tabs).Where(t=>t.GetType()==typeof(ToggleButton) && t.Style==editor.FindResource("LetterToggle"))){
                    var expected=(SolidColorBrush)editor.FindResource(toggle.IsChecked==true?"DeskPrimaryText":"DeskInk");
                    if(toggle.Foreground is not SolidColorBrush brush || brush.Color!=expected.Color)
                        throw new InvalidDataException("Formatting control contrast");
                }
                FlyoutPreview.RenderSurface(editor,"letter-format-"+theme+".png");
            }
        }
        tabs.SelectedIndex=initial;editor.UpdateLayout();
        Console.WriteLine("PASS editor tabs and formatting "+theme);
    }
}
