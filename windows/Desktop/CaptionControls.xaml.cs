using System.Windows;
using System.Windows.Controls;

namespace AnbarPayroll.Desktop;

public partial class CaptionControls : UserControl
{
    public CaptionControls()=>InitializeComponent();
    void CloseClick(object sender,RoutedEventArgs e)=>SystemCommands.CloseWindow(Window.GetWindow(this));
    void MinClick(object sender,RoutedEventArgs e)=>SystemCommands.MinimizeWindow(Window.GetWindow(this));
    void MaxClick(object sender,RoutedEventArgs e)
    {
        var window=Window.GetWindow(this);
        if(window.WindowState==WindowState.Maximized)SystemCommands.RestoreWindow(window);
        else SystemCommands.MaximizeWindow(window);
    }
}
