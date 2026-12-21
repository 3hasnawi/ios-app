using System.IO;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using AnbarPayroll.Desktop;

internal static class ContractSearchChecks
{
    public static void Run(){
        static void Check(bool pass,string step){if(!pass)throw new InvalidDataException(step);}
        var input=new TextBox();
        var grid=new DataGrid{AutoGenerateColumns=false,IsReadOnly=true,CanUserAddRows=false,SelectionMode=DataGridSelectionMode.Single};
        for(int i=0;i<4;i++)grid.Columns.Add(new DataGridTextColumn{Binding=new System.Windows.Data.Binding($"[{i}]"),Width=140});
        string[][] rows=[["1","عقود","أحمد تجريبي","100"],["2","عقود","احمد تجريبي","200"],["3","عقود","هُدى مثال","300"]];
        grid.ItemsSource=rows;
        var opened=new List<string>();
        MainWindow.BindContractRows(grid,input,opened.Add);
        var host=new Window{Content=grid,Width=750,Height=400,ShowActivated=false,ShowInTaskbar=false,
            WindowStyle=WindowStyle.None,Opacity=0,Left=-20000,Top=-20000};
        host.Show();
        try{
            void Layout(){
                grid.Dispatcher.Invoke(()=>{},System.Windows.Threading.DispatcherPriority.ApplicationIdle);
                grid.Measure(new Size(750,400));grid.Arrange(new Rect(0,0,750,400));grid.UpdateLayout();
            }
            Layout();
            input.Text="احمدتجريبي";Check(grid.Items.Count==2,"variants");
            input.Text="هدى";Check(grid.Items.Count==1 && grid.SelectedItem==rows[2],"unique");
            input.Text="غائب";Check(grid.Items.Count==0 && grid.SelectedItem==null,"empty");
            input.Clear();Layout();
            Check(grid.Items.Count==3 && opened.Count==0,"restore");
            DataGridCell Cell(int index,int column){
                DependencyObject? hit=grid.Columns[column].GetCellContent(rows[index]);
                while(hit!=null && hit is not DataGridCell)hit=VisualTreeHelper.GetParent(hit);
                return (DataGridCell)(hit??throw new InvalidDataException("cell"));
            }
            void Double(int col)=>grid.RaiseEvent(new MouseButtonEventArgs(Mouse.PrimaryDevice,0,MouseButton.Left){
                RoutedEvent=Control.MouseDoubleClickEvent,Source=Cell(0,col)});
            Double(3);Check(opened.Count==0,"amount");
            Double(2);Check(opened.SequenceEqual([rows[0][2]]),"double click");
            grid.SelectedItem=rows[0];
            var args=(ContextMenuEventArgs)Activator.CreateInstance(typeof(ContextMenuEventArgs),
                System.Reflection.BindingFlags.Instance|System.Reflection.BindingFlags.NonPublic,null,
                [Cell(1,2),true,20d,20d],null)!;
            Cell(1,2).RaiseEvent(args);
            var menu=grid.ContextMenu!;
            Check(menu.Items.Count==2 && grid.SelectedItem==rows[1],"menu and copy");
            ((MenuItem)menu.Items[0]).RaiseEvent(new RoutedEventArgs(MenuItem.ClickEvent));
            Check(opened.SequenceEqual([rows[0][2],rows[1][2]]),"right click target");
            Console.WriteLine("PASS contract search, exact selection, name double-click, context target and copy");
        }finally{host.Close();}
    }
}
