using System.Windows;
using System.Windows.Controls;
using A=SalaryDesktop.Core;

namespace AnbarPayroll.Desktop;

public partial class MainWindow
{
    (A.BackupSnapshot Snapshot,Dictionary<string,string> Values)? EditFoodNotes(Window owner,A.BackupSnapshot source,string month,IReadOnlyList<A.FoodContractReport.Row> rows)
    {
        var dialog=new ActionWindow { Title="تعديل الملاحظات",Owner=owner,Width=Math.Min(600,SystemParameters.WorkArea.Width*.94),
            Height=Math.Min(630,SystemParameters.WorkArea.Height*.9),WindowStartupLocation=WindowStartupLocation.CenterOwner };
        var values=FoodContractNotes.Read(source);
        var fields=Column();
        void AddField(string label,string key,string original,string restoreLabel){
            var input=new TextBox { Text=values.GetValueOrDefault(key,original), AcceptsReturn=true,
                TextWrapping=TextWrapping.Wrap, MinHeight=44 };
            var restore=ButtonFor(restoreLabel,()=>input.Text=original);
            restore.IsEnabled=values.ContainsKey(key);
            input.TextChanged+=(_,_)=>{
                if(input.Text==original)values.Remove(key);
                else values[key]=input.Text;
                restore.IsEnabled=values.ContainsKey(key);
            };
            fields.Children.Add(Column(CommandRow(Text(label,16,true),restore),input));
        }
        foreach(var row in rows)
            AddField(Arabic.Money(row.Amount),FoodContractNotes.Field(month,row),row.PayrollNotes,"استعادة ملاحظة الرواتب");
        AddField("ملاحظة أسفل احتساب حصة الشركة",FoodContractNotes.LeaveField(month,rows[0].Item),
            A.FoodContractReport.DefaultLeaveNote,"استعادة النص الأصلي");
        var sizes=Enumerable.Range(A.FoodContractReport.MinimumLeaveSize,A.FoodContractReport.MaximumLeaveSize-A.FoodContractReport.MinimumLeaveSize+1).ToArray();
        var sizePicker=new ComboBox{ItemsSource=sizes,SelectedItem=FoodContractNotes.LeaveSize(values,month,rows[0].Item),MinWidth=80};
        sizePicker.SelectionChanged+=(_,_)=>{
            if(sizePicker.SelectedItem is not int size)return;
            var key=FoodContractNotes.LeaveSizeField(month,rows[0].Item);
            if(size==A.FoodContractReport.DefaultLeaveSize)values.Remove(key);
            else values[key]=size.ToString(System.Globalization.CultureInfo.InvariantCulture);
        };
        fields.Children.Add(Labeled("حجم خط الملاحظة (نقطة)",sizePicker,180));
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
        var actions=CommandRow(Text(month),ButtonFor("حفظ",Save,FluentIcons.Save,true, acceptOnEnter:true),ButtonFor("إلغاء",()=>dialog.DialogResult=false));
        DockPanel.SetDock(actions,Dock.Top);layout.Children.Add(actions);
        layout.Children.Add(new ScrollViewer { Content=fields,VerticalScrollBarVisibility=ScrollBarVisibility.Auto });
        dialog.Content=layout;dialog.ShowDialog();return result;
    }
}
