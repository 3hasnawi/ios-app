using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media.Animation;

namespace AnbarPayroll.Desktop;

public partial class MainWindow
{
    Window? quickBackup;
    Action<bool>? selectBackupMode;

    internal static void QuickBackupShortcut(object sender, KeyEventArgs e)
    {
        if (e.Key is not (Key.S or Key.O) || Keyboard.Modifiers != ModifierKeys.Control || sender is not Window active || !active.IsActive)
            return;
        Window? owner = active;
        while (owner != null && owner is not MainWindow) owner = owner.Owner;
        if (owner is not MainWindow desk || ((App)Application.Current).DeviceLock.SyncLocked) return;
        e.Handled = true;
        if (e.IsRepeat) return;
        var existing = Application.Current.Windows.OfType<MainWindow>().FirstOrDefault(w => w.quickBackup?.IsVisible == true);
        bool upload = e.Key == Key.S;
        if (existing != null)
        {
            existing.quickBackup!.Activate();
            existing.selectBackupMode?.Invoke(upload);
            return;
        }
        if (desk.CanStartQuickBackup()) desk.Guard(() => desk.ShowQuickBackup(active, upload));
    }

    bool CanStartQuickBackup() => !startupBlocked && !((App)Application.Current).DeviceLock.SyncLocked &&
        !Application.Current.Windows.OfType<MainWindow>().Any(w => w.syncing || w.busy || w.wifiDialog != null || w.syncDialog != null);

    void ShowQuickBackup(Window owner, bool upload)
    {
        var window = new ActionWindow
        {
            Owner = owner, Width = 296, SizeToContent = SizeToContent.Height,
            ShowFlyoutCaption = false,
            ResizeMode = ResizeMode.NoResize, ShowInTaskbar = false,
            WindowStartupLocation = WindowStartupLocation.CenterOwner,
            UseLayoutRounding = true
        };
        var title = Text("", 14, true);
        title.TextAlignment = TextAlignment.Center;
        title.Margin = new Thickness(0, 0, 0, 8);
        var choices = new Grid();
        choices.ColumnDefinitions.Add(new ColumnDefinition());
        choices.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(8) });
        choices.ColumnDefinitions.Add(new ColumnDefinition());
        var body = Column(title, choices);
        body.Margin = new Thickness(16, 9, 16, 14);
        window.Content = body;
        bool choosing = true;
        var cloud = MakeButton("ون درايف", FluentIcons.Cloud, 0);
        var wifi = MakeButton("واي فاي", FluentIcons.Wifi, 2);
        void SelectMode(bool send)
        {
            if (!choosing) return;
            upload = send;
            window.Title = title.Text = upload ? "رفع نسخة" : "استيراد نسخة";
        }
        SelectMode(upload);

        Button MakeButton(string label, string icon, int column)
        {
            var glyph = Glyph(icon);
            glyph.FontSize = 25;
            glyph.HorizontalAlignment = HorizontalAlignment.Center;
            if (column == 0) glyph.SetResourceReference(Control.ForegroundProperty, "DeskAccentInk");
            var caption = Text(label, 14);
            caption.TextAlignment = TextAlignment.Center;
            caption.Margin = new Thickness(0, 5, 0, 0);
            var button = new Button { Content = Column(glyph, caption), MinHeight = 74,
                HorizontalContentAlignment = HorizontalAlignment.Center, VerticalContentAlignment = VerticalAlignment.Center };
            AutomationProperties.SetName(button, label);
            button.GotKeyboardFocus += (_, _) => button.SetResourceReference(Control.BackgroundProperty, "DeskSelected");
            button.LostKeyboardFocus += (_, _) => button.ClearValue(Control.BackgroundProperty);
            button.Click += async (_, _) =>
            {
                if (!choosing) return;
                choosing = false;
                if (column == 0 && InterfaceMotion.Enabled)
                {
                    var duration = TimeSpan.FromMilliseconds(140);
                    body.BeginAnimation(OpacityProperty, new DoubleAnimation(1, 0, duration));
                    await Task.Delay(duration);
                }
                if (!window.IsVisible) return;
                if (!CanStartQuickBackup()) { window.Close(); return; }
                Guard(() =>
                {
                    if (column == 0)
                    {
                        window.Close();
                        if (upload)
                        {
                            cloudUpload = true;
                            _ = WorkspaceRun("backup-upload");
                        }
                        else OpenWorkspaceSync(false);
                    }
                    else
                    {
                        try { OpenWiFiBackup(upload, window); }
                        catch { if (window.IsVisible) window.Close(); throw; }
                    }
                });
            };
            Grid.SetColumn(button, column);
            choices.Children.Add(button);
            return button;
        }

        window.PreviewKeyDown += (_, e) =>
        {
            if (!choosing) return;
            if (e.Key is Key.Left or Key.Down) { wifi.Focus(); e.Handled = true; }
            if (e.Key is Key.Right or Key.Up) { cloud.Focus(); e.Handled = true; }
        };
        window.ContentRendered += (_, _) => { if (choosing) cloud.Focus(); };
        window.Closed += (_, _) => { quickBackup = null; selectBackupMode = null; };
        selectBackupMode = SelectMode;
        quickBackup = window;
        window.Show();
    }

}
