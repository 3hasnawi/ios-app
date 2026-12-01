using System.Windows;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Input;
using System.Windows.Threading;

namespace AnbarPayroll.Desktop;

public sealed class DeskOptionsButton : Button
{
    DispatcherTimer? hover;
    object? enteredItem;
    bool openingOnHover;

    protected override void OnMouseEnter(MouseEventArgs e)
    {
        base.OnMouseEnter(e);
        if (e.StylusDevice != null || Mouse.LeftButton != MouseButtonState.Released) return;
        enteredItem = DataContext;
        hover ??= new DispatcherTimer(TimeSpan.FromMilliseconds(350), DispatcherPriority.Input, OnHover, Dispatcher);
        hover.Start();
    }

    void OnHover(object? sender, EventArgs args)
    {
        hover!.Stop();
        if (IsLoaded && IsEnabled && IsMouseOver && Window.GetWindow(this)?.IsActive == true &&
            Mouse.Captured == null && Mouse.LeftButton == MouseButtonState.Released && ReferenceEquals(DataContext, enteredItem))
        {
            openingOnHover=true;
            try{OnClick();}finally{openingOnHover=false;}
        }
    }

    protected override void OnClick()
    {
        hover?.Stop();
        base.OnClick();
    }

    protected override void OnMouseLeave(MouseEventArgs e)
    {
        hover?.Stop();
        base.OnMouseLeave(e);
    }

    internal static void Open(ContextMenu menu,Button? trigger=null)
    {
        if(menu.IsOpen)return;
        if((trigger??menu.PlacementTarget as Button) is DeskOptionsButton {openingOnHover:true} button){
            var leave=new DispatcherTimer{Interval=TimeSpan.FromMilliseconds(280)};
            void Delay(object sender,MouseEventArgs e)=>leave.Start();
            void Cancel(object sender,MouseEventArgs e)=>leave.Stop();
            void CloseWhenOutside(object? sender,EventArgs e){
                leave.Stop();
                if(!button.IsMouseOver && !menu.IsMouseOver)menu.IsOpen=false;
            }
            void CloseWithAnchor(object sender,RoutedEventArgs e)=>menu.IsOpen=false;
            void Cleanup(object sender,RoutedEventArgs e){
                leave.Stop();
                button.MouseLeave-=Delay;menu.MouseLeave-=Delay;
                button.MouseEnter-=Cancel;menu.MouseEnter-=Cancel;
                button.Unloaded-=CloseWithAnchor;menu.Closed-=Cleanup;menu.PreviewKeyDown-=KeepForKeyboard;
            }
            leave.Tick+=CloseWhenOutside;
            button.MouseLeave+=Delay;menu.MouseLeave+=Delay;
            button.MouseEnter+=Cancel;menu.MouseEnter+=Cancel;
            button.Unloaded+=CloseWithAnchor;menu.Closed+=Cleanup;
            menu.PreviewKeyDown+=KeepForKeyboard;
            void KeepForKeyboard(object sender,KeyEventArgs e){
                Cleanup(menu,e);
            }

        }
        menu.IsOpen=true;
    }

    internal static bool ContainsHit(object? source)
    {
        for(var node=source as DependencyObject;node!=null;node=ElementTree.Parent(node)){
            if(node is DeskOptionsButton)return true;
            if(node is DataGridCell or DataGridRow or DataGrid)return false;
        }
        return false;
    }

    internal static void AddTo(DataGrid grid, Action<DataGridRow, Button> open)
    {
        grid.Columns.Add(new DataGridTemplateColumn {
            CellTemplate = (DataTemplate)grid.FindResource("DeskRowOptions"),
            Width = 36, CanUserSort = false, CanUserReorder = false, CanUserResize = false
        });
        grid.AddHandler(ClickEvent, new RoutedEventHandler((_, e) => {
            if (e.OriginalSource is not DeskOptionsButton button ||
                ItemsControl.ContainerFromElement(grid, button) is not DataGridRow row) return;
            e.Handled = true;
            open(row, button);
        }));
    }

    internal static ContextMenu Menu(UIElement anchor) => new() {
        PlacementTarget = anchor, Placement = PlacementMode.Bottom, FlowDirection = FlowDirection.RightToLeft
    };
}
