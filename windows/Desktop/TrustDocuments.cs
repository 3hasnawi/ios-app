using System.IO;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Data;
using System.Globalization;
using A=SalaryDesktop.Core;

namespace AnbarPayroll.Desktop;

public partial class MainWindow
{
    void TrustDocument(A.BackupSnapshot source,A.SalaryTrustEntry[] entries,Window? owner=null,Action<Action,string>? commit=null){
        owner??=this;
        commit??=(work,message)=>{_=Working(work,message,()=>ShowPage(TrustName));};
        if(entries.Length==0)throw new InvalidDataException("اختر قيود الأمانات التي تريد ربطها.");
        var ids=entries.Select(e=>e.Id).ToHashSet();
        var books=source.Books.OrderByDescending(b=>b.CreatedAt).ToArray();
        var choice=Choices(new[]{"مسح كتاب جديد بالسكنر"}.Concat(books.Select(b=>b.Title+" · "+b.Month)));
        choice.SelectedIndex=books.Length>0?1:0;
        if(!ConfirmFormFor(owner,"ربط كتاب بالأمانات","متابعة",Text("عدد القيود المحددة　"+ids.Count),Labeled("الكتاب",choice,390)))return;
        if(choice.SelectedIndex>0){
            var book=books[choice.SelectedIndex-1];
            commit(()=>store.UpdateTrustBook(source,ids,book.Id),"رُبط الكتاب بالقيود المحددة.");
            return;
        }
        var title=new TextBox{Text="كتاب أمانات الرواتب"};
        var periods=entries.Select(e=>A.SalaryTrust.MonthLabel(e.Year,e.Month)).Concat(source.Months.Select(m=>m.Name)).Distinct();
        var month=Choices(periods);var agency=new TextBox();
        if(!ConfirmFormFor(owner,"أرشفة كتاب الأمانات","متابعة",Labeled("عنوان الكتاب",title,360),Labeled("الشهر",month,360),Labeled("الجهة (اختياري)",agency,360)))return;
        var name=title.Text.Trim();if(name.Length==0)throw new InvalidDataException("أدخل عنوان الكتاب.");
        var period=(string)month.SelectedItem;var entity=agency.Text.Trim();
        if(ArchiveScanner.Scan(owner) is not {} pdf)return;
        commit(()=>store.ArchivePdf(source,name,period,entity.Length==0?null:entity,pdf,ids),"حُفظ الكتاب ورُبط بالقيود المحددة.");
    }

    sealed class TrustMonthRow(A.SalaryTrustEntry entry,string month,string amount,string remaining,string status,string fileStatus,string date,string note) {
        public A.SalaryTrustEntry Entry { get; }=entry;
        public string Month { get; }=month;
        public string Amount { get; }=amount;
        public string Remaining { get; }=remaining;
        public string Status { get; }=status;
        public string FileStatus { get; }=fileStatus;
        public string Date { get; }=date;
        public string Note { get; }=note;
        public bool Payable=>!Entry.ReviewPending && A.SalaryTrust.Remaining(Entry)>0;
        public string Payment { get; set; }="";
    }
    void TrustDetails(A.BackupSnapshot source,string key,string name,Action<A.BackupSnapshot> refreshed){
        var dialog=new Window{Title="أمانات المنتسب · "+name,Owner=this,WindowStartupLocation=WindowStartupLocation.CenterOwner,
            Width=Math.Min(1020,ActualWidth*.94),Height=Math.Min(660,ActualHeight*.9),FlowDirection=FlowDirection.RightToLeft};
        bool saving=false,changed=false;
        Dictionary<string,string>? draftAfterDelete=null;
        dialog.Closing+=(_,e)=>e.Cancel=saving;
        async void Commit(Action work,string message){
            if(saving)return;
            saving=true;dialog.IsEnabled=false;
            try{
                using var activity=BeginActivity(ActivityKind.Save,"حفظ القيد…");
                await Task.Run(work);changed=true;
                source=await Task.Run(()=>store.Snapshot());
                Display();Status.Text=message;activity.Complete();
            }catch(Exception ex){DeskMessage.Show(dialog,ex.Message,"تعذّر الحفظ");}
            finally{draftAfterDelete=null;saving=false;dialog.IsEnabled=true;}
        }
        void Display(){
            var ledger=A.SalaryTrust.ReadFromBackup(source);
            var entries=ledger.Entries.Where(e=>A.PersonProfiles.Key(e.Name)==key).OrderByDescending(e=>e.Year).ThenByDescending(e=>e.Month).ToArray();
            if(entries.Length==0 && changed){saving=false;dialog.Close();return;}
            var sheet=A.SalaryTrustReports.Sheet(ledger,entries,A.ReportSheet.HeaderFor(source),"كل الأشهر","كل الحالات",name);
            var grid=GridView(("الشهر","Month",1),("المبلغ","Amount",.85),("المتبقي","Remaining",.85),("حالة الصرف","Status",1),("الحالة بالملف","FileStatus",1),("تاريخ الصرف","Date",1),("الملاحظات","Note",1.5));
            grid.SelectionMode=DataGridSelectionMode.Extended;grid.SelectionUnit=DataGridSelectionUnit.FullRow;
            grid.ItemsSource=entries.Select(e=>new TrustMonthRow(e,A.SalaryTrust.MonthLabel(e.Year,e.Month),Arabic.Money(e.Amount),e.ReviewPending?"—":Arabic.Money(A.SalaryTrust.Remaining(e)),A.SalaryTrust.PaymentStatus(e),
                e.ImportedStatus,A.SalaryTrust.PaymentDates(e),
                string.Join(" · ",new[]{e.CaseStatus,e.Note}.Where(x=>x.Length>0).Distinct()))).ToList();
            var rows=(List<TrustMonthRow>)grid.ItemsSource;
            if(draftAfterDelete!=null)
                foreach(var row in rows)row.Payment=draftAfterDelete.GetValueOrDefault(row.Entry.Id,"");
            A.SalaryTrustEntry[] Selected()=>grid.SelectedItems.Cast<TrustMonthRow>().Select(r=>r.Entry).ToArray();
            var link=ButtonFor("ربط الأشهر المحددة بكتاب",()=>Guard(()=>TrustDocument(source,Selected(),dialog,Commit)),FluentIcons.Link);
            var linked=new ComboBox{DisplayMemberPath="Title",MinWidth=160};
            var preview=PreviewButton("الكتاب المرتبط",()=>{
                var b=(A.ArchiveBook)linked.SelectedItem;
                return Task.Run(()=>store.ReadBook(new(b.Id,b.Title,b.Month,b.Entity??"",b.Pages)));
            },archiveTitle:()=>((A.ArchiveBook)linked.SelectedItem).Title);
            var unlink=ButtonFor("إزالة الارتباط",()=>Guard(()=>{
                var b=(A.ArchiveBook)linked.SelectedItem;var ids=Selected().Select(e=>e.Id).ToHashSet();
                if(ConfirmFormFor(dialog,"إزالة ارتباط الكتاب بالأشهر المحددة","تأكيد",Text(b.Title)))
                    Commit(()=>store.UpdateTrustBook(source,ids,b.Id,unlink:true),"أُزيل ارتباط الكتاب بالقيود المحددة.");
            }));
            var edit=ButtonFor("تعديل القيد والصرف",()=>Guard(()=>EditTrustEntry(source,Selected().Single(),dialog,Commit)));
            var delete=ButtonFor("حذف القيد",()=>Guard(()=>{
                if(grid.SelectedItems.Count!=1 || grid.SelectedItem is not TrustMonthRow row)return;
                if(!ConfirmFormFor(dialog,"حذف قيد الأمانة؟","حذف القيد",
                    Text(row.Entry.Name+" · "+row.Month,16,true),
                    Text("مبلغ القيد　"+row.Amount+" د.ع"),
                    Text("يُحذف قيد هذا الشهر مع دفعاته المسجّلة.")))return;
                draftAfterDelete=rows.Where(r=>r.Payment.Length>0).ToDictionary(r=>r.Entry.Id,r=>r.Payment);
                Commit(()=>store.DeleteTrustEntry(source,row.Entry.Id),"حُذف قيد "+row.Month+" من أمانات "+row.Entry.Name+".");
            }),FluentIcons.Delete);
            delete.SetResourceReference(Control.ForegroundProperty,"SystemFillColorCriticalBrush");
            void Draw(){
                var selected=Selected();link.IsEnabled=selected.Length>0;edit.IsEnabled=delete.IsEnabled=selected.Length==1;
                var ids=selected.SelectMany(e=>e.BookIds??[]).Select(Guid.Parse).ToHashSet();
                linked.ItemsSource=source.Books.Where(b=>ids.Contains(b.Id)).ToArray();linked.SelectedIndex=0;
                linked.IsEnabled=preview.IsEnabled=unlink.IsEnabled=linked.SelectedItem!=null;
            }
            grid.SelectionChanged+=(_,_)=>Draw();grid.SelectedIndex=0;Draw();
            var field=new FrameworkElementFactory(typeof(TextBox));
            field.SetBinding(TextBox.TextProperty,new Binding("Payment"){Mode=BindingMode.TwoWay,UpdateSourceTrigger=UpdateSourceTrigger.PropertyChanged,NotifyOnSourceUpdated=true});
            field.SetBinding(IsEnabledProperty,new Binding("Payable"));
            field.SetValue(TextBox.MaxLengthProperty,24);
            grid.Columns.Insert(3,new DataGridTemplateColumn{Header="يصرف الآن",CellTemplate=new DataTemplate{VisualTree=field},MinWidth=95});
            var total=Text("",16,true);
            var amounts=new Dictionary<string,long>();
            var review=ButtonFor("مراجعة الصرف",()=>{
                var reviewed=new Dictionary<string,long>(amounts);
                var labels=rows.Where(r=>reviewed.ContainsKey(r.Entry.Id)).Select(r=>Text(r.Month+"　"+Arabic.Money(reviewed[r.Entry.Id]))).ToList();
                labels.Add(Text("مجموع الصرف　"+Arabic.Money(reviewed.Values.Sum()),17,true));
                if(ConfirmFormFor(dialog,"مراجعة صرف "+name,"تأكيد الصرف",labels.ToArray()))
                    Commit(()=>store.PayTrustMonths(source,key,reviewed),"حُفظت دفعات الأشهر.");
            });
            void Calculate(){
                amounts.Clear();
                foreach(var row in rows.Where(r=>r.Payable && !string.IsNullOrWhiteSpace(r.Payment))){
                    var raw=Arabic.Digits(row.Payment.Trim()).Replace('٬',',');
                    if(!System.Text.RegularExpressions.Regex.IsMatch(raw,@"^(?:[0-9]+|[0-9]{1,3}(?:,[0-9]{3})+)$") ||
                       !long.TryParse(raw.Replace(",",""),NumberStyles.None,CultureInfo.InvariantCulture,out var value) || value>A.SalaryTrust.Remaining(row.Entry)){
                        total.Text="راجع مبلغ الصرف والمتبقي لكل شهر.";review.IsEnabled=false;return;
                    }
                    if(value>0)amounts.Add(row.Entry.Id,value);
                }
                total.Text="مجموع الصرف الآن　"+Arabic.Money(amounts.Values.Sum());review.IsEnabled=amounts.Count>0;
            }
            Binding.AddSourceUpdatedHandler(grid,(_,_)=>Calculate());
            var all=ButtonFor("صرف كامل المتبقي لكل الأشهر",()=>{
                foreach(var r in rows.Where(r=>r.Payable))r.Payment=A.SalaryTrust.Remaining(r.Entry).ToString(CultureInfo.InvariantCulture);
                grid.Items.Refresh();Calculate();
            });all.IsEnabled=rows.Any(r=>r.Payable);
            Calculate();
            var selectedPreview=ButtonFor("معاينة الأشهر المحددة PDF",()=>Guard(()=>{
                var selected=Selected();
                if(selected.Length==0)return;
                var report=A.SalaryTrustReports.Sheet(ledger,selected,A.ReportSheet.HeaderFor(source),"الأشهر المحددة","",name);
                _=ShowPreparedPreview(grid,TrustName+" - "+name,()=>Task.Run(()=>A.SalaryTrustReports.Pdf(report,Fonts(),DateTime.Now)),null);
            }));
            selectedPreview.IsEnabled=Selected().Length>0;
            grid.SelectionChanged+=(_,_)=>selectedPreview.IsEnabled=Selected().Length>0;
            var actions=Bar(Text("المجموع　"+Arabic.Money(entries.Sum(e=>e.Amount)),16,true),
                PreviewButton(TrustName+" - "+name,()=>Task.Run(()=>A.SalaryTrustReports.Pdf(sheet,Fonts(),DateTime.Now)),excel:()=>A.SalaryTrustReports.Excel(sheet,entries)),selectedPreview,edit,delete,link);
            var top=Column(actions,Bar(Text("الكتب المرتبطة"),linked,preview,unlink));var dock=new DockPanel();
            DockPanel.SetDock(top,Dock.Top);dock.Children.Add(top);
            var footer=Bar(all,total,review,ButtonFor("إغلاق",dialog.Close));DockPanel.SetDock(footer,Dock.Bottom);dock.Children.Add(footer);dock.Children.Add(grid);
            dialog.Content=dock;
        }
        Display();dialog.ShowDialog();if(changed)refreshed(source);
    }
    void EditTrustEntry(A.BackupSnapshot source,A.SalaryTrustEntry entry,Window owner,Action<Action,string> commit) {
        var state=new TextBox{Text=entry.CaseStatus};
        var note=new TextBox{Text=entry.Note};
        var amount=new TextBox();
        var number=new TextBox();
        var date=new TextBox();
        var memo=new TextBox();
        var fields=new List<FrameworkElement>{Text(entry.Name+" · "+A.SalaryTrust.MonthLabel(entry.Year,entry.Month),16,true),
            Text("الاستحقاق　"+Arabic.Money(entry.Amount)+"　 ·　"+A.SalaryTrust.PaymentStatus(entry)),
            Labeled("الحالة",state,340),Labeled("ملاحظات القيد",note,340)};
        var resolution=Choices(new[]{"يبقى للمراجعة","اعتماد غير مصروف","اعتماد مصروف بالكامل"});
        if(entry.ReviewPending) fields.Add(Labeled("حسم حالة المراجعة",resolution,340));
        else if(A.SalaryTrust.Remaining(entry)>0) {
            fields.Add(Labeled("مبلغ الصرف (المتبقي "+Arabic.Money(A.SalaryTrust.Remaining(entry))+")",amount,340));
            fields.Add(Labeled("رقم الكتاب (اختياري)",number,340));
            fields.Add(Labeled("تاريخ الكتاب (YYYY-MM-DD، اختياري)",date,340));
            fields.Add(Labeled("ملاحظة الصرف (اختياري)",memo,340));
        }
        if(entry.Payments.Count>0){
            var history=Choices(entry.Payments.Select(p=>string.Join(" · ",new[]{Arabic.Money(p.Amount),p.BookNumber,p.BookDate,p.Note}.Where(x=>x.Length>0))));
            fields.Add(Labeled("دفعات الصرف المسجلة",history,340));
        }
        if(!ConfirmFormFor(owner,"تعديل الأمانة","حفظ",fields.ToArray()))return;
        var updated=entry with {CaseStatus=state.Text.Trim(),Note=note.Text.Trim()};
        if(entry.ReviewPending && resolution.SelectedIndex>0)
            updated=updated with {ReviewPending=false,LegacyPaid=resolution.SelectedIndex==2};
        if(!string.IsNullOrWhiteSpace(amount.Text)){
            var paid=A.PayrollSpreadsheet.ParseMoney(amount.Text);
            if(paid is not decimal value || value<=0 || value>A.SalaryTrust.Remaining(entry) || decimal.Truncate(value)!=value)
                throw new InvalidDataException("أدخل مبلغ صرف صحيحاً لا يتجاوز المتبقي.");
            var payment=new A.SalaryTrustPayment(Guid.NewGuid().ToString(),(long)value,number.Text.Trim(),Arabic.Digits(date.Text.Trim()),memo.Text.Trim());
            updated=updated with {Payments=entry.Payments.Append(payment).ToArray()};
        } else if(number.Text.Trim().Length+date.Text.Trim().Length+memo.Text.Trim().Length>0) throw new InvalidDataException("أدخل مبلغ الصرف.");
        commit(()=>store.EditTrust(source,updated),"حُفظ قيد الأمانة.");
    }

}
