using System.IO;
using System.Text.Json.Nodes;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Input;
using A=SalaryDesktop.Core;

namespace AnbarPayroll.Desktop;
public partial class MainWindow
{
    sealed class RefundView(ActionWindow window,A.BackupSnapshot source,RefundBatch batch,RefundEntry[] history)
    {
        public readonly ActionWindow Window=window;
        public A.BackupSnapshot Source=source;
        public RefundBatch Batch=batch;
        public RefundEntry[] History=history;
        public string Month="";
        public string Revision=>Path.GetDirectoryName(Source.SourcePath)!;
        public bool Draft=>Batch.ArchiveId=="draft";
        public bool Writing;
        public bool Changed;
    }

    static string RefundMonth(RefundBatch batch,string[] available)
    {
        var saved=batch.People.FirstOrDefault()?.Month;
        if(!string.IsNullOrWhiteSpace(saved))return saved;
        return available.FirstOrDefault(m=>Arabic.Period(m)==batch.Date.Year*100+batch.Date.Month)
            ??available.FirstOrDefault()??"";
    }

    ActionWindow? refundWindow;
    void OpenRefund(A.BackupSnapshot source,RefundBatch batch,RefundEntry[] entries)
    {
        if(refundWindow is {IsVisible:true}){refundWindow.Activate();return;}
        if(Path.GetDirectoryName(source.SourcePath)!=store.Active){
            ShowPage(RefundTransfers);return;
        }
        var window=new ActionWindow{Owner=this,Title="تفاصيل الإعادة",ShowInTaskbar=false,
            Width=Math.Min(SystemParameters.WorkArea.Width*.94,1020),Height=Math.Min(SystemParameters.WorkArea.Height*.92,758),
            MinWidth=560,MinHeight=430,WindowStartupLocation=WindowStartupLocation.CenterOwner,UseLayoutRounding=true};
        var view=new RefundView(window,source,batch,entries){Month=RefundMonth(batch,RefundMonths(source))};
        window.Closing+=(_,e)=>{if(view.Writing)e.Cancel=true;};
        window.Closed+=(_,_)=>{
            refundWindow=null;
            if(IsLoaded && page==RefundTransfers && (view.Changed || store.Active!=view.Revision))ShowPage(RefundTransfers);
        };
        window.PreviewKeyDown+=(_,e)=>{
            if(e.Key==Key.Escape && !view.Writing && Keyboard.FocusedElement is not ComboBox {IsDropDownOpen:true}){
                e.Handled=true;window.Close();
            }
        };
        RefundDetails(view);
        refundWindow=window;
        window.Show();
    }

    RefundBatch? RefundMetadata(Window owner,RefundBatch batch,string title)
    {
        var source=new TextBox{Text=batch.Source};
        var date=new DatePicker{SelectedDate=batch.Date.ToDateTime(TimeOnly.MinValue)};
        var payer=new TextBox{Text=batch.Payer};
        var account=new TextBox{Text=batch.Account,FlowDirection=FlowDirection.LeftToRight};
        if(!ConfirmFormFor(owner,title,batch.ArchiveId=="draft"?"حفظ المسودة":"حفظ تعديلات الدفعة",
            Labeled("مصدر الإعادة",source,360),Labeled("تاريخ الإعادة",date,360),
            Labeled("الدافع",payer,360),Labeled("آيبان الدافع",account,360)))return null;
        return batch with{Source=source.Text.Trim(),Date=DateOnly.FromDateTime(date.SelectedDate??throw new InvalidDataException("اختر تاريخ الإعادة.")),
            Payer=payer.Text.Trim(),Account=A.TransferPreparation.NormalizeAccount(account.Text)};
    }

    async Task StartRefundDraft(A.BackupSnapshot source,RefundBatch draft)
    {
        var revision=Path.GetDirectoryName(source.SourcePath);
        RefundEntry[] entries=[];
        await Working(()=>{
            if(revision!=store.Active || store.Refunds(draftOnly:true).Count!=0)
                throw new InvalidDataException("تغيّر سجل الإعادة. افتح السجل وتحقّق من المسودة الحالية.");
            var next=store.SaveRefund(draft,revision,asDraft:true);
            source=store.Snapshot();
            entries=RefundEntries(store.Refunds());
            if(next!=store.Active)throw new IOException("تغيّرت النسخة. أعد فتح السجل.");
        },"حُفظت مسودة الإعادة.",()=>{
            refundQuery="";
            RefundHistory(source,entries);
            OpenRefund(source,entries.Single(r=>r.Draft).Batch,entries);
        });
    }

    async Task ChangeRefund(RefundView view,RefundBatch updated,int tab=0,bool finish=false,bool remove=false,
        A.LetterTemplate? template=null,bool raf=false)
    {
        if(view.Writing || !view.Window.IsVisible)return;
        if(busy || syncing){DeskMessage.Show(view.Window,"أكمل العملية الجارية ثم أعد المحاولة.","إعادة المبالغ");return;}
        view.Writing=true;
        view.Window.IsEnabled=false;
        busy=true;
        bool close=false;
        using var activity=BeginActivity(ActivityKind.Save,"حفظ دفعة الإعادة…");
        try{
            if(remove)await MarkWorkspacePoint("delete");
            var result=await Task.Run(()=>{
                var revision=view.Revision;
                var draft=view.Draft && !finish;
                if(finish){
                    // Older backups may contain a draft and a saved batch with the same internal ID.
                    if(view.History.Any(r=>!r.Draft && string.Equals(r.Batch.ArchiveId,updated.Id,StringComparison.OrdinalIgnoreCase)))
                        updated=updated with{Id=Guid.NewGuid().ToString().ToUpperInvariant()};
                    foreach(bool bank in updated.Groups().Select(g=>g.Code=="RAFB").Distinct())
                        updated=updated.WithLetter(bank,RefundStyle(updated,bank,view.Source));
                }
                string next=template!=null
                    ? store.SaveRefundTemplate(updated,revision,raf,template).Revision
                    : store.SaveRefund(updated,revision,remove:remove,asDraft:draft);
                if(remove)return (Next:next,Value:(RefundBatch?)null);
                var entry=store.Refunds(archiveId:finish?updated.Id:updated.ArchiveId).Single();
                return (Next:next,Value:(RefundBatch?)entry);
            });
            view.Changed=true;
            if(result.Next!=store.Active)throw new IOException("تغيّرت النسخة. أعد فتح السجل.");
            if(result.Value is {} value){
                var old=view.Batch.ArchiveId;
                view.Source=view.Source with{SourcePath=Path.Combine(result.Next,Path.GetFileName(view.Source.SourcePath)),
                    SourceDigest=File.ReadAllText(Path.Combine(result.Next,"archive.sha256"))};
                view.Batch=value;
                view.History=RefundEntries(view.History.Select(r=>r.Batch.ArchiveId==old?value:r.Batch));
                RefundDetails(view,tab);
            }else close=true;
            Status.Text=remove?"حُذفت الدفعة.":view.Draft?"حُفظت تغييرات المسودة.":"حُفظت الدفعة بتاريخها.";
            activity.Complete();
        }catch(Exception ex){
            activity.Cancel();
            view.Window.IsEnabled=true;
            DeskMessage.Show(view.Window,ex.Message,"إعادة المبالغ",MessageBoxButton.OK,MessageBoxImage.Warning);
            close=view.Revision!=store.Active;
        }finally{
            busy=false;view.Writing=false;view.Window.IsEnabled=true;
            if(close)view.Window.Close();
        }
    }

    async Task AddRefundPerson(RefundView view)
    {
        var batch=view.Batch;
        string month=view.Month;
        try{
            var candidates=await Task.Run(()=>store.RefundPayroll(month).Employees
                .Select(p=>(Person:p,Key:Arabic.Match(p.Name+" "+p.Workplace))).ToArray());
            if(!view.Window.IsVisible || view.Batch!=batch || view.Month!=month)return;
            if(store.Active!=view.Revision)throw new IOException("تغيّرت النسخة. أعد فتح السجل.");
            var search=new TextBox();
            var list=GridView(("المنتسب","Name",1.65),("الرتبة","Rank",.85),("محل العمل","Workplace",1.5));
            list.Width=Math.Min(560,SystemParameters.WorkArea.Width*.8);list.Height=245;
            void Filter(){
                var key=Arabic.Match(search.Text);
                list.ItemsSource=candidates.Where(c=>c.Key.Contains(key)).Select(c=>c.Person).ToArray();
                if(list.Items.Count==1)list.SelectedIndex=0;
            }
            search.TextChanged+=(_,_)=>Filter();Filter();
            if(!ConfirmFormFor(view.Window,"اختيار منتسب","اختيار",Labeled("بحث في رواتب "+month,search,420),list))return;
            if(list.SelectedItem is not A.Employee chosen)throw new InvalidDataException("اختر المنتسب من النتائج.");
            var p=RefundBatch.Employee(chosen);
            var prior=batch.People.FirstOrDefault(x=>x.Iban==p.Iban);
            var amount=new TextBox{Text=prior?.Amount.ToString()??""};
            if(!ConfirmFormFor(view.Window,p.Name,prior==null?"إضافة":"تحديث المبلغ",Text(p.Workplace),
                Text(p.Iban+"  ·  "+p.Bic),Labeled("المبلغ بالدينار",amount,350)))return;
            long value=RefundBatch.ParseAmount(amount.Text);
            RefundBatch changed;
            if(view.Draft)changed=batch.SetSearchAmount(p,value);
            else{
                if(prior!=null)throw new InvalidDataException("الحساب موجود في الدفعة. استخدم تعديل مبلغ المنتسب.");
                changed=batch with{People=[..batch.People,p with{Amount=value}]};
            }
            await ChangeRefund(view,changed,1);
        }catch(Exception ex){if(view.Window.IsVisible)DeskMessage.Show(view.Window,ex.Message,"إضافة منتسب");}
    }

    void EditRefundPerson(RefundView view,RefundPayee p,bool remove)
    {
        var batch=view.Batch;
        var people=batch.People.ToList();
        int i=people.IndexOf(p);
        if(i<0)return;
        if(remove){
            if(!ConfirmFormFor(view.Window,"إزالة المنتسب","إزالة",Text(p.Name),Text(p.Iban)))return;
            people.RemoveAt(i);
        }else{
            var value=new TextBox{Text=p.Amount.ToString()};
            var bank=new TextBox{Text=p.Bank};
            var bic=new TextBox{Text=p.Bic,FlowDirection=FlowDirection.LeftToRight};
            if(!ConfirmFormFor(view.Window,p.Name,"حفظ",Text(p.Month+" · "+p.Iban),Labeled("المبلغ بالدينار",value,350),
                Labeled("المصرف",bank,350),Labeled("سويفت الفرع",bic,350)))return;
            var swift=A.TransferPreparation.NormalizeAccount(bic.Text);
            var original=p.Original?.DeepClone().AsObject();
            if(original?["candidate"]?["person"] is JsonObject info){
                info["bank"]=bank.Text.Trim();
                info["payrollBIC"]=new JsonObject{["value"]=new JsonObject{["_0"]=swift}};
            }
            people[i]=p with{Amount=RefundBatch.ParseAmount(value.Text),Bank=bank.Text.Trim(),Bic=swift,BicState="value",Original=original};
        }
        _=ChangeRefund(view,batch with{People=people},1);
    }
}
