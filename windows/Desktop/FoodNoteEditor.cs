using System.Windows;
using System.Windows.Controls;
using A=SalaryDesktop.Core;

namespace AnbarPayroll.Desktop;

public partial class MainWindow
{
    (A.BackupSnapshot Snapshot,Dictionary<string,string> Values)? EditFoodNotes(Window owner,A.BackupSnapshot source,string month,IReadOnlyList<A.FoodContractReport.Row> rows)
    {
        var dialog=new Window { Title="تعديل الملاحظات",Owner=owner,Width=Math.Min(600,SystemParameters.WorkArea.Width*.94),
            Height=Math.Min(630,SystemParameters.WorkArea.Height*.9),WindowStartupLocation=WindowStartupLocation.CenterOwner };
        var values=FoodContractNotes.Read(source);
        var fields=Column();
        foreach(var row in rows){
            var key=FoodContractNotes.Field(month,row);
            var input=new TextBox { Text=values.GetValueOrDefault(key,row.PayrollNotes), AcceptsReturn=true,
                TextWrapping=TextWrapping.Wrap, MinHeight=44 };
            var restore=ButtonFor("استعادة ملاحظة الرواتب",()=>input.Text=row.PayrollNotes);
            restore.IsEnabled=values.ContainsKey(key);
            input.TextChanged+=(_,_)=>{
                if(input.Text==row.PayrollNotes)values.Remove(key);
                else values[key]=input.Text;
                restore.IsEnabled=values.ContainsKey(key);
            };
            fields.Children.Add(Column(Bar(Text(Arabic.Money(row.Amount)+" د.ع",16,true),restore),input));
        }
        var layout=new DockPanel { Margin=new Thickness(12) };
        (A.BackupSnapshot,Dictionary<string,string>)? result=null;
        bool saving=false;
        dialog.Closing+=(_,e)=>{if(saving)e.Cancel=true;};
        async void Save(){
            if(saving)return;
            saving=true;layout.IsEnabled=false;
            try{
                var updated=await Task.Run(()=>store.SaveFoodContractNotes(source,values));
                result=(updated,values);saving=false;dialog.DialogResult=true;
            }catch(Exception ex){DeskMessage.Show(dialog,ex.Message,dialog.Title);}
            finally{saving=false;layout.IsEnabled=true;}
        }
        var actions=Bar(Text(month),ButtonFor("حفظ",Save,FluentIcons.Save,true),ButtonFor("إلغاء",()=>dialog.DialogResult=false));
        DockPanel.SetDock(actions,Dock.Top);layout.Children.Add(actions);
        layout.Children.Add(new ScrollViewer { Content=fields,VerticalScrollBarVisibility=ScrollBarVisibility.Auto });
        dialog.Content=layout;dialog.ShowDialog();return result;
    }
}
