using System.Windows;
using System.Windows.Controls;
using Microsoft.Win32;
using A=SalaryDesktop.Core;

namespace AnbarPayroll.Desktop;
public partial class MainWindow
{
    const string LeaveName="الإجازات المتراكمة";

    async Task LeaveDesk()
    {
        int opened=generation;
        try{
            var source=store.Active==null?null:await Task.Run(()=>store.Snapshot());
            var ledger=await Task.Run(()=>A.LeaveRegister.Read(source?.SettingsPlists.GetValueOrDefault(A.LeaveRegister.Key)));
            if(opened!=generation)return;
            var search=new TextBox();
            var count=Text("",14);
            var grid=GridViewWithAmounts([2], ("الاسم","Name",1.8),("الرتبة","Rank",.8),("المبلغ المستلم (د.ع)","Money",1),("الشهر","Month",1),("السنة","Year",.6),("الملاحظات","Note",1.2));
            void Draw(){
                var words=Arabic.Key(search.Text).Split(' ',StringSplitOptions.RemoveEmptyEntries);
                var rows=ledger.Rows.Where(r=>words.All(Arabic.Key(r.Name).Contains)).OrderByDescending(r=>r.Year).ToArray();
                grid.ItemsSource=rows.Select(r=>new{r.Name,r.Rank,Money=Arabic.Money(r.Amount),r.Month,r.Year,r.Note});
                count.Text=$"عدد الدفعات　{rows.Length:N0}　 ·　 المجموع　{Arabic.Money(rows.Sum(r=>(decimal)r.Amount))} د.ع";
            }
            Task Save(IReadOnlyList<A.LeavePayment> rows,bool replace=false,ActivityKind kind=ActivityKind.Save)=>Working(()=>store.SaveLeavePayments(source,rows,replace),"حُفظت دفعات الإجازات المتراكمة.",()=>ShowPage(LeaveName),kind:kind);
            var import=ButtonFor("استيراد Excel",async ()=>{
                var file=new OpenFileDialog{Filter="Excel (*.xlsx)|*.xlsx"};
                if(file.ShowDialog(this)!=true)return;
                try{
                    var rows=await InspectImport(()=>A.LeaveRegister.Import(file.FileName));
                    var ids=ledger.Rows.Select(r=>r.Id).ToHashSet();
                    var fileIds=rows.Select(r=>r.Id).ToHashSet();
                    int additions=fileIds.Count(id=>!ids.Contains(id));
                    int removals=ids.Count(id=>!fileIds.Contains(id));
                    var mode=Choices(["إضافة","استبدال"]);
                    var impact=Text("");
                    void UpdateImpact()=>impact.Text=mode.SelectedIndex==1
                        ?$"بعد الاستبدال: {rows.Count:N0} دفعة. عدد الدفعات الحالية التي ستُزال: {removals:N0}."
                        :$"دفعات جديدة: {additions:N0}. الدفعات المحفوظة مسبقاً: {rows.Count-additions:N0}.";
                    mode.SelectionChanged+=(_,_)=>UpdateImpact();
                    UpdateImpact();
                    if(!ConfirmForm("استيراد الإجازات المتراكمة","تنفيذ الاستيراد",Text(System.IO.Path.GetFileName(file.FileName)),
                        Labeled("طريقة الاستيراد",mode,320),impact))return;
                    bool replace=mode.SelectedIndex==1;
                    if(!replace && additions==0){Status.Text="كل دفعات الملف محفوظة مسبقاً.";return;}
                    await Save(rows,replace,ActivityKind.Import);
                }catch(Exception ex){Error(ex);}
            },FluentIcons.DocumentArrowDown);
            var add=ButtonFor("إضافة دفعة",async ()=>{
                try{
                    var name=new TextBox();var rank=new TextBox();var amount=new TextBox();var month=new TextBox();var year=new TextBox();var note=new TextBox();
                    if(ConfirmForm("دفعة إجازات متراكمة","حفظ",Labeled("الاسم",name,300),Labeled("الرتبة",rank,300),
                        Labeled("المبلغ المستلم بالدينار",amount,300),Labeled("الشهر",month,300),Labeled("السنة",year,300),Labeled("الملاحظات",note,300)))
                        await Save([A.LeavePayment.Create(name.Text,rank.Text,amount.Text,month.Text,year.Text,note.Text)]);
                }catch(Exception ex){Error(ex);}
            },FluentIcons.Add,true);
            search.TextChanged+=(_,_)=>Draw();
            var panel=new DockPanel();
            var head=Column(Bar(add,import),FilterBar(("بحث باسم المنتسب",search,1)));
            DockPanel.SetDock(head,Dock.Top);panel.Children.Add(head);
            panel.Children.Add(new SectionDivider());
            DockPanel.SetDock(count,Dock.Bottom);panel.Children.Add(count);
            panel.Children.Add(grid);CanvasArea.Children.Add(panel);Draw();
        }catch(Exception ex){if(opened==generation)Error(ex);}
    }
}
