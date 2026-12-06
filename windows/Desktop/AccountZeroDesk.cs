using System.Windows;
using System.Windows.Controls;
using Microsoft.Win32;
using A=SalaryDesktop.Core;

namespace AnbarPayroll.Desktop;

public partial class MainWindow
{
    async Task OpenAccountZero()
    {
        var revision=store.Active;
        try{
            var month=SelectedMonth?.Name??"";
            var source=store.Active==null?null:await Task.Run(()=>store.Snapshot());
            var document=AccountZeroForm.Open(source,month);
            while(true){
                if(!IsLoaded)return;
                var preview=new ReportWindow(document.Report(),editable:true){Owner=this};
                preview.ShowDialog();
                if(!preview.EditRequested)return;
                var saved=EditAccountZero(document,source);
                if(saved!=null)(document,source)=saved.Value;
            }
        }catch(Exception ex){Error(ex);}
        finally{if(IsLoaded && store.Active!=revision){Reload(preservePeriod:true);RefreshBackgroundPage();}}
    }

    (AccountZeroForm Document,A.BackupSnapshot Source)? EditAccountZero(AccountZeroForm document,A.BackupSnapshot? source)
    {
        var dialog=new Window{Title="تعديل تصفير حساب",Owner=this,Width=Math.Min(760,SystemParameters.WorkArea.Width*.94),
            Height=Math.Min(690,SystemParameters.WorkArea.Height*.9),WindowStartupLocation=WindowStartupLocation.CenterOwner};
        var layout=new DockPanel{Margin=new Thickness(12)};
        var title=new TextBox();
        var month=new TextBox();
        var pick=new ComboBox{MinWidth=130};
        var main=new System.Windows.Controls.Primitives.UniformGrid{Columns=2};
        var grid=new System.Windows.Controls.Primitives.UniformGrid{Columns=2};
        var inputs=AccountZeroForm.Fields.Select((label,i)=>{
            var box=new TextBox();
            if(i is 4 or 6 or 7)box.FlowDirection=FlowDirection.LeftToRight;
            if(i is not (10 or 14 or 15))grid.Children.Add(Column(Text(label),box));
            return box;
        }).ToArray();
        main.Children.Add(Column(Text("الشهر"),month));
        foreach(var i in new[]{10,14,15})main.Children.Add(Column(Text(AccountZeroForm.Fields[i]),inputs[i]));
        List<string[]> accounts=[];
        int index=-1;
        void ApplyRow(){
            if(index>=0)accounts[index]=inputs.Select(box=>box.Text).ToArray();
        }
        pick.SelectionChanged+=(_,_)=>{
            ApplyRow();index=pick.SelectedIndex;
            if(index>=0)for(int i=0;i<inputs.Length;i++)inputs[i].Text=accounts[index][i];
        };
        void Load(AccountZeroForm form){
            index=-1;pick.ItemsSource=null;accounts=form.Accounts.Select(row=>row.ToArray()).ToList();
            title.Text=form.Title;month.Text=form.Month;
            pick.ItemsSource=accounts.Select((r,i)=>$"الحساب {i+1} · {r[3]}").ToArray();pick.SelectedIndex=0;
            pick.Visibility=accounts.Count>1?Visibility.Visible:Visibility.Collapsed;
        }
        (AccountZeroForm Document,A.BackupSnapshot Source)? result=null;
        bool running=false;
        dialog.Closing+=(_,e)=>{if(running)e.Cancel=true;};
        async void Save(){
            if(running)return;
            running=true;layout.IsEnabled=false;
            try{
                ApplyRow();
                var changed=new AccountZeroForm(title.Text.Trim(),month.Text.Trim(),accounts);
                var updated=await Task.Run(()=>store.SaveAccountZero(source,changed));
                result=(changed,updated);running=false;dialog.DialogResult=true;
            }catch(Exception ex){DeskMessage.Show(dialog,ex.Message,dialog.Title);}
            finally{running=false;layout.IsEnabled=true;}
        }
        async void Import(){
            var picker=new OpenFileDialog{Filter="Excel (*.xlsx)|*.xlsx"};
            if(running||picker.ShowDialog(dialog)!=true)return;
            running=true;layout.IsEnabled=false;
            try{var path=picker.FileName;var form=await Task.Run(()=>AccountZeroForm.Import(path));Load(form);}
            catch(Exception ex){DeskMessage.Show(dialog,ex.Message,dialog.Title);}
            finally{running=false;layout.IsEnabled=true;}
        }
        var actions=Bar(ButtonFor("حفظ",Save,FluentIcons.Save,true),ButtonFor("إلغاء",()=>dialog.DialogResult=false),
            ButtonFor("قراءة نموذج Excel",Import,FluentIcons.DocumentArrowDown));
        DockPanel.SetDock(actions,Dock.Top);layout.Children.Add(actions);
        layout.Children.Add(new ScrollViewer{VerticalScrollBarVisibility=ScrollBarVisibility.Auto,Content=Column(pick,main,new Expander{Header="تفاصيل الحساب",Content=Column(Text("عنوان الكشف"),title,grid)})});
        Load(document);dialog.Content=layout;dialog.ShowDialog();
        return result;
    }
}
