using System.Windows;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Media;
using System.Windows.Threading;
using AnbarPayroll.Desktop;

internal static class InterfaceChecks
{
    // Reuse the application resources without launching the payroll workspace or its startup lock.
    sealed class TestApp : App
    {
        protected override void OnStartup(StartupEventArgs e) { }
    }

    static void Require(bool result, string detail)
    {
        if (!result) throw new InvalidOperationException(detail);
    }

    public static void Run()
    {
        var app = new TestApp { ShutdownMode = ShutdownMode.OnExplicitShutdown };
        app.InitializeComponent();
        InterfaceMotion.Register(app);

        var buttons = new StackPanel();
        var check = new CheckBox { Content = "تحديد", IsThreeState = true };
        var combo = new ComboBox { ItemsSource = new[] {"اسم تجريبي"} };
        var password = new PasswordBox();
        var menu = new ContextMenu();
        var action = new MenuItem { Header = "نسخ", IsCheckable = true, IsChecked = true };
        menu.Items.Add(action);
        var trigger = new Button { Content = "خيارات", ContextMenu = menu };
        foreach (var control in new Control[]{trigger, check, combo, password}) buttons.Children.Add(control);
        var owner = new Window { Content = buttons, Width = 360, Height = 240 };
        owner.Show();
        try {
            owner.UpdateLayout();
            Require(trigger.Template.FindName("Tint", trigger) is Border, "Button did not use the shared glass template");
            check.IsChecked = null;
            Require(check.Template.FindName("Mark", check) is TextBlock { Text: "−", IsVisible: true }, "Missing indeterminate checkbox");
            Require(password.Template.FindName("PART_ContentHost", password) is ScrollViewer, "PIN entry lost its editing host");
            combo.IsDropDownOpen = true;
            var popup = (Popup)combo.Template.FindName("PART_Popup", combo);
            Require(popup.IsOpen && popup.PopupAnimation.Equals(app.Resources["DeskPopupAnimation"]), "Chooser did not use the current motion preference");
            combo.IsDropDownOpen = false;
            menu.PlacementTarget = trigger;
            menu.IsOpen = true;
            menu.UpdateLayout();
            action.ApplyTemplate();
            Require(action.Template.FindName("MenuCheck", action) is TextBlock { Visibility: Visibility.Visible }, "Checked menu action lost its indicator");
            menu.IsOpen = false;

            foreach (var answer in new string?[] {null, "لا", "نعم"}) {
                app.Dispatcher.InvokeAsync(() => {
                    var dialog = app.Windows.OfType<Window>().Single(w => w.Owner == owner);
                    var actions = ((DockPanel)dialog.Content).Children.OfType<WrapPanel>().Single().Children.OfType<Button>().ToList();
                    Require(actions.Single(b => b.IsDefault).Content.Equals("لا"), "Unsafe replacement confirmation default");
                    if (answer == null) dialog.Close();
                    else actions.Single(b => b.Content.Equals(answer)).RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
                }, DispatcherPriority.ApplicationIdle);
                var result = DeskMessage.Show(owner, "استبدال بيانات وهمية؟", "اختبار التأكيد", MessageBoxButton.YesNo, MessageBoxImage.Question, MessageBoxResult.No);
                Require(result == (answer == "نعم" ? MessageBoxResult.Yes : MessageBoxResult.No), "Incorrect confirmation result");
            }
            Console.WriteLine("PASS shared Windows templates, popup motion and safe confirmation results");
        }
        finally { owner.Close(); }
    }
}
