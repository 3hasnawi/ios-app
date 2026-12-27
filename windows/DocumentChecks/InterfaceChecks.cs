using System.Windows;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Media;
using System.Windows.Input;
using System.Windows.Threading;
using AnbarPayroll.Desktop;

internal static class InterfaceChecks
{
    static void Require(bool result, string detail)
    {
        if (!result) throw new InvalidOperationException(detail);
    }

    static IEnumerable<T> Descendants<T>(DependencyObject parent) where T : DependencyObject
    {
        for (int i = 0; i < VisualTreeHelper.GetChildrenCount(parent); i++) {
            var child = VisualTreeHelper.GetChild(parent, i);
            if (child is T match) yield return match;
            foreach (var item in Descendants<T>(child)) yield return item;
        }
    }

    public static void Run()
    {
        var app = new Application { ShutdownMode = ShutdownMode.OnExplicitShutdown };
#pragma warning disable WPF0001
        app.ThemeMode = ThemeMode.System;
#pragma warning restore WPF0001
        app.Resources.MergedDictionaries.Add(new ResourceDictionary {
            Source = new Uri("/AnbarPayroll;component/DeskTheme.xaml", UriKind.Relative)
        });
        InterfaceMotion.Register(app);

        var buttons = new StackPanel();
        var check = new CheckBox { Content = "تحديد", IsThreeState = true };
        var combo = new ComboBox { ItemsSource = new[] {"اسم تجريبي"} };
        var password = new PasswordBox();
        var date = new DatePicker { DisplayDate = new DateTime(2026, 11, 15), SelectedDate = new DateTime(2026, 11, 15) };
        var menu = new ContextMenu();
        var action = new MenuItem { Header = "نسخ", IsCheckable = true, IsChecked = true };
        menu.Items.Add(action);
        var trigger = new Button { Content = "خيارات", ContextMenu = menu };
        foreach (var control in new Control[]{trigger, check, combo, password, date}) buttons.Children.Add(control);
        var owner = new Window { Content = buttons, Width = 360, Height = 240 };
        owner.Show();
        try {
            owner.UpdateLayout();
            Require(trigger.Template.FindName("Tint", trigger) is Border, "Button did not use the shared glass template");
            check.IsChecked = null;
            Require(check.Template.FindName("Mark", check) is CenteredIcon { Text: "−", IsVisible: true }, "Missing indeterminate checkbox");
            Require(password.Template.FindName("PART_ContentHost", password) is ScrollViewer, "PIN entry lost its editing host");
            combo.IsDropDownOpen = true;
            var popup = (Popup)combo.Template.FindName("PART_Popup", combo);
            Require(popup.IsOpen && popup.PopupAnimation.Equals(app.Resources["DeskPopupAnimation"]), "Chooser did not use the current motion preference");
            combo.IsDropDownOpen = false;
            date.IsDropDownOpen = true;
            var calendarPopup = (Popup)date.Template.FindName("PART_Popup", date);
            var calendar = (Calendar)calendarPopup.Child;
            calendar.UpdateLayout();
            var day = Descendants<CalendarDayButton>(calendar).First(b => b.IsSelected);
            day.ApplyTemplate();
            Require(day.Template.FindName("Tint", day) is Border && day.Content != null, "Selected calendar day lost its glass action");
            date.IsDropDownOpen = false;
            menu.PlacementTarget = trigger;
            menu.IsOpen = true;
            menu.UpdateLayout();
            action.ApplyTemplate();
            Require(action.Template.FindName("MenuCheck", action) is CenteredIcon { Visibility: Visibility.Visible }, "Checked menu action lost its indicator");
            menu.IsOpen = false;

            var payer = new TextBox();
            var account = new TextBox();
            buttons.Children.Add(payer);
            buttons.Children.Add(account);
            const string first = "IQ14DEMO000000000000001", second = "IQ84DEMO000000000000002";
            CsvPayerLookup.Attach(payer, account, [
                new("إدارة تجريبية",first,"أ","",""), new("إدارة تجريبية",second,"ب","",""),
                new("إدارة تجريبية","invalid","ج","","")], () => false);
            void Press(TextBox field, Key key) => field.RaiseEvent(new KeyEventArgs(Keyboard.PrimaryDevice,
                PresentationSource.FromVisual(field), 0, key) { RoutedEvent = Keyboard.PreviewKeyDownEvent });
            owner.UpdateLayout();
            account.Focus();
            account.Text = "ادارة";
            Press(account, Key.Down);
            Press(account, Key.Down);
            Press(account, Key.Enter);
            Require(account.Text == second && payer.Text == "إدارة تجريبية", "CSV lookup picked the wrong account for a repeated name");
            account.Text = "تجريبيه";
            Press(account, Key.Escape);
            Require(account.Text == second, "Cancelling CSV account search lost the previous IBAN");
            account.Text = first;
            Press(account, Key.Enter);
            Require(account.Text == first, "CSV lookup changed a manually entered IBAN");
            buttons.Children.Remove(account);
            buttons.Children.Remove(payer);
            Console.WriteLine("PASS Windows CSV payer search, explicit selection, cancellation and manual IBAN");

            var preview=new Button();
            buttons.Children.Add(preview);
            var opened=new List<string>();
            combo.ItemsSource=new[]{"جهة أ","جهة ب"};
            preview.Click+=(_,_)=>opened.Add((string)combo.SelectedItem);
            PrintPreviewShortcut.Enable(preview,"معاينة الكشف");
            owner.UpdateLayout();
            combo.SelectedIndex=0;
            Require(PrintPreviewShortcut.TryOpen(owner) && opened.Single()=="جهة أ","Preview shortcut did not use the active selection");
            combo.SelectedIndex=1;
            Require(PrintPreviewShortcut.TryOpen(owner) && opened.Last()=="جهة ب","Preview shortcut used a stale selection");
            Require(PrintPreviewShortcut.TryOpen(owner,true) && opened.Count==2,"Repeated shortcut opened a duplicate preview");
            preview.IsEnabled=false;
            Require(!PrintPreviewShortcut.TryOpen(owner),"Disabled preview was invoked");
            preview.IsEnabled=true;preview.Visibility=Visibility.Collapsed;
            Require(!PrintPreviewShortcut.TryOpen(owner),"Hidden preview was invoked");
            buttons.Children.Remove(preview);

            var rows = new DataGrid { ItemsSource = new[] {"أ", "ب"}, IsReadOnly = true };
            var selected = new List<string>();
            GridEnter.OnSelectedRow<string>(rows, selected.Add);
            buttons.Children.Add(rows);
            owner.UpdateLayout();
            void PressRowEnter() => rows.RaiseEvent(new KeyEventArgs(Keyboard.PrimaryDevice,
                PresentationSource.FromVisual(rows), 0, Key.Enter) { RoutedEvent = Keyboard.PreviewKeyDownEvent });
            rows.SelectedIndex = -1;
            PressRowEnter();
            rows.SelectedIndex = 1;
            PressRowEnter();
            Require(selected.SequenceEqual(new[] {"ب"}), "Enter must accept exactly the selected row");
            buttons.Children.Remove(rows);

            foreach (var answer in new string?[] {null, "لا", "نعم"}) {
                var click = app.Dispatcher.InvokeAsync(() => {
                    var dialog = app.Windows.OfType<Window>().Single(w => w.Owner == owner && w.IsVisible);
                    try {
                        var actions = Descendants<Button>(dialog).Where(b=>b.Content is "نعم" or "لا").ToList();
                        Require(actions.Single(b => b.IsDefault).Content.Equals("لا"), "Unsafe replacement confirmation default");
                        if (answer != null) actions.Single(b => b.Content.Equals(answer)).RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
                    } finally {
                        if (dialog.IsVisible) dialog.Close();
                    }
                }, DispatcherPriority.ApplicationIdle);
                var result = DeskMessage.Show(owner, "استبدال بيانات وهمية؟", "اختبار التأكيد", MessageBoxButton.YesNo, MessageBoxImage.Question, MessageBoxResult.No);
                click.Task.GetAwaiter().GetResult();
                Require(result == (answer == "نعم" ? MessageBoxResult.Yes : MessageBoxResult.No), "Incorrect confirmation result");
            }
            Console.WriteLine("PASS shared Windows templates, popup motion and safe confirmation results");
        }
        finally { owner.Close(); }

        var root=System.IO.Directory.CreateTempSubdirectory("payroll-startup-check-");
        try {
            string pointer=System.IO.Path.Combine(root.FullName,"current");
            System.IO.File.WriteAllText(pointer,"invalid-revision");
            var main=new MainWindow(new AnbarPayroll.Store(root.FullName));
            main.Show();
            try {
                Button? Retry()=>Descendants<Button>(main).FirstOrDefault(b=>System.Windows.Automation.AutomationProperties.GetName(b)=="إعادة المحاولة");
                WaitUntil(()=>Retry()!=null);
                Require(System.IO.File.ReadAllText(pointer)=="invalid-revision" && !main.SidePanel.IsEnabled,"Startup failure changed the pointer or enabled navigation");
                System.IO.File.Delete(pointer);
                app.Dispatcher.InvokeAsync(()=>Retry()!.RaiseEvent(new RoutedEventArgs(Button.ClickEvent)));
                WaitUntil(()=>main.SidePanel.IsEnabled && Retry()==null);
                Console.WriteLine("PASS Windows startup shows recovery controls and reopens the workspace on retry");
            } finally { main.Close(); }
        } finally { root.Delete(true); }
    }

    internal static void WaitUntil(Func<bool> ready)
    {
        var elapsed=System.Diagnostics.Stopwatch.StartNew();
        while(!ready() && elapsed.Elapsed<TimeSpan.FromSeconds(15)){
            var frame=new DispatcherFrame();
            var tick=new DispatcherTimer(TimeSpan.FromMilliseconds(20),DispatcherPriority.Background,
                (_,_)=>frame.Continue=false,Dispatcher.CurrentDispatcher);
            try { Dispatcher.PushFrame(frame); } finally { tick.Stop(); }
        }
        Require(ready(),"Timed out while waiting for the workspace");
    }
}
