using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Input;
using System.Windows.Media;

namespace AnbarPayroll.Desktop;

internal static class PrintPreviewShortcut
{
    sealed record Target(string Title,Action Open,Func<bool>? Available);
    static readonly DependencyProperty TargetProperty=DependencyProperty.RegisterAttached(
        "PreviewTarget",typeof(Target),typeof(PrintPreviewShortcut),new PropertyMetadata(null));

    internal static Button Enable(Button button,string? title=null)
    {
        Enable(button,title??AutomationProperties.GetName(button),
            ()=>button.RaiseEvent(new RoutedEventArgs(Button.ClickEvent,button)));
        return button;
    }

    internal static void Enable(FrameworkElement source,string title,Action open,Func<bool>? available=null)
    {
        source.SetValue(TargetProperty,new Target(title,open,available));
        AutomationProperties.SetAcceleratorKey(source,"Ctrl+P");
    }

    internal static void Handle(object sender,KeyEventArgs e)
    {
        if(e.Key!=Key.P || Keyboard.Modifiers!=ModifierKeys.Control || sender is not Window {IsActive:true} window)return;
        e.Handled=TryOpen(window,e.IsRepeat);
    }

    static IEnumerable<FrameworkElement> Find(DependencyObject root)
    {
        if(root is UIElement {IsVisible:false} or UIElement {IsEnabled:false})yield break;
        if(root is FrameworkElement element && element.GetValue(TargetProperty) is Target target){
            if(target.Available?.Invoke()!=false)yield return element;
            yield break;
        }
        if(root is DataGrid or ComboBox or TextBoxBase or ButtonBase)yield break;
        for(int i=0;i<VisualTreeHelper.GetChildrenCount(root);i++)
            foreach(var item in Find(VisualTreeHelper.GetChild(root,i)))yield return item;
    }

    internal static bool TryOpen(Window window,bool repeat=false)
    {
        if(window is MainWindow { SearchIsOpen:true })return false;
        var choices=Find(window).ToArray();
        if(choices.Length==0)return false;
        if(repeat)return true;
        void Open(FrameworkElement source){
            if(source.IsVisible && source.IsEnabled && Window.GetWindow(source)==window &&
               source.GetValue(TargetProperty) is Target target && target.Available?.Invoke()!=false)target.Open();
        }
        var focused=choices.FirstOrDefault(c=>c.IsKeyboardFocusWithin);
        if(choices.Length==1 || focused!=null){Open(focused??choices[0]);return true;}
        var menu=new ContextMenu{PlacementTarget=choices[0],Placement=PlacementMode.Bottom,FlowDirection=FlowDirection.RightToLeft};
        foreach(var source in choices){
            var option=new MenuItem{Header=((Target)source.GetValue(TargetProperty)).Title};
            option.Click+=(_,_)=>Open(source);
            menu.Items.Add(option);
        }
        menu.Opened+=(_,_)=>((MenuItem)menu.Items[0]).Focus();
        menu.IsOpen=true;
        return true;
    }
}
