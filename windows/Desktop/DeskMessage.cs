using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;

namespace AnbarPayroll.Desktop;

internal static class DeskMessage
{
    public static MessageBoxResult Show(string message, string title = "قسم الحسابات")
        => Show(null, message, title);

    public static MessageBoxResult Show(Window? owner, string message, string title,
        MessageBoxButton buttons = MessageBoxButton.OK, MessageBoxImage image = MessageBoxImage.None,
        MessageBoxResult defaultResult = MessageBoxResult.None)
    {
        owner ??= Application.Current?.Windows.OfType<Window>().FirstOrDefault(w=>w.IsActive && w.IsVisible);
        Window window = owner == null ? new Window() : new ActionWindow();
        window.Owner = owner;
        window.Title = title;
        window.ShowInTaskbar = owner == null;
        window.WindowStartupLocation = owner == null ? WindowStartupLocation.CenterScreen : WindowStartupLocation.CenterOwner;
        window.Width = Math.Min(440, SystemParameters.WorkArea.Width);
        window.SizeToContent = SizeToContent.Height;
        window.MinWidth = 290;
        window.MinHeight = 170;
        window.FlowDirection = FlowDirection.RightToLeft;
        var layout = new DockPanel { Margin = new Thickness(18) };
        var actions = new StackPanel { Orientation=Orientation.Horizontal, HorizontalAlignment = HorizontalAlignment.Right, Margin = new Thickness(0,16,0,0) };
        var strip=new CommandStrip{Content=actions};
        DockPanel.SetDock(strip, Dock.Bottom);
        layout.Children.Add(strip);
        var text = new TextBlock { Text = message, TextWrapping = TextWrapping.Wrap };
        var content = new DockPanel();
        if (image != MessageBoxImage.None) {
            var glyph = new CenteredIcon {
                Text = image == MessageBoxImage.Warning ? FluentIcons.Warning : image == MessageBoxImage.Question ? FluentIcons.QuestionCircle : FluentIcons.Info,
                FontSize = 19, Margin = new Thickness(0,0,10,0)
            };
            glyph.SetResourceReference(Control.ForegroundProperty, image == MessageBoxImage.Warning ? "SystemFillColorCautionBrush" : "DeskDim");
            content.Children.Add(glyph);
        }
        content.Children.Add(text);
        layout.Children.Add(new ScrollViewer { Content = content, VerticalScrollBarVisibility = ScrollBarVisibility.Auto });
        window.Content = layout;

        var result = buttons switch {
            MessageBoxButton.OK => MessageBoxResult.OK,
            MessageBoxButton.YesNo => MessageBoxResult.No,
            _ => MessageBoxResult.Cancel
        };
        void Add(string caption, MessageBoxResult choice) {
            bool preferred = defaultResult == choice || defaultResult == MessageBoxResult.None && actions.Children.Count == 0;
            var button = new Button { Content = caption, IsDefault = preferred, MinWidth = 76, Margin = new Thickness(3) };
            if (preferred) {
                button.SetResourceReference(Control.BackgroundProperty, "DeskPrimaryFill");
                button.SetResourceReference(Control.ForegroundProperty, "DeskPrimaryText");
                window.ContentRendered += (_,_) => button.Focus();
            }
            button.Click += (_,_) => { result = choice; window.DialogResult = true; };
            actions.Children.Add(button);
        }
        if (buttons == MessageBoxButton.OK) Add("موافق", MessageBoxResult.OK);
        else {
            Add("نعم", MessageBoxResult.Yes);
            Add("لا", MessageBoxResult.No);
            if (buttons == MessageBoxButton.YesNoCancel) Add("إلغاء", MessageBoxResult.Cancel);
        }
        window.PreviewKeyDown += (_, e) => {
            if (e.Key == Key.Escape) { e.Handled = true; window.Close(); }
            if (layout.IsVisible && e.Key == Key.C && Keyboard.Modifiers == ModifierKeys.Control) {
                e.Handled = true;
                try { Clipboard.SetText(title + Environment.NewLine + message); }
                catch (System.Runtime.InteropServices.ExternalException) { }
            }
        };
        window.ShowDialog();
        return result;
    }
}
