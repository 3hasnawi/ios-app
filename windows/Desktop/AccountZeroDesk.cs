using System.Windows;
using System.Windows.Controls;
using A=SalaryDesktop.Core;

namespace AnbarPayroll.Desktop;

public partial class MainWindow
{
    void OpenAccountZero()
    {
        var revision=store.Active;
        try{
            var month=SelectedMonth?.Name??"";
            A.BackupSnapshot? source=null;
            AccountZeroForm? document=null;
            ReportWindow? preview=null;
            var edit=ButtonFor("تعديل",()=>{
                if(document==null || preview==null)return;
                var saved=EditAccountZero(preview,document,source);
                if(saved==null)return;
                (document,source)=saved.Value;
                preview.RefreshStatement();
            },FluentIcons.Edit);
            async Task<Statement> Prepare(){
                if(document==null){
                    source=store.Active==null?null:await Task.Run(()=>store.Snapshot());
                    document=AccountZeroForm.Open(source,month);
                }
                return document.Report();
            }
            preview=new ReportWindow(AccountZeroForm.Name,edit,Prepare){Owner=this};
            preview.ShowDialog();
        }catch(Exception ex){Error(ex);}
        finally{if(IsLoaded && store.Active!=revision){Reload(preservePeriod:true);RefreshBackgroundPage();}}
    }

    (AccountZeroForm Document,A.BackupSnapshot Source)? EditAccountZero(Window owner,AccountZeroForm document,A.BackupSnapshot? source)
    {
        var dialog=new ActionWindow{Title="تعديل تصفير حساب",Owner=owner,Width=Math.Min(760,SystemParameters.WorkArea.Width*.94),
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
        var actions=CommandRow(ButtonFor("حفظ",Save,FluentIcons.Save,true, acceptOnEnter:true),ButtonFor("إلغاء",()=>dialog.DialogResult=false));
        DockPanel.SetDock(actions,Dock.Top);layout.Children.Add(actions);
        layout.Children.Add(new ScrollViewer{VerticalScrollBarVisibility=ScrollBarVisibility.Auto,Content=Column(pick,main,new Expander{Header="تفاصيل الحساب",Content=Column(Text("عنوان الكشف"),title,grid)})});
        Load(document);dialog.Content=layout;dialog.ShowDialog();
        return result;
    }
}
