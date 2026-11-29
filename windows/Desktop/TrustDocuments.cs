using System.IO;
using System.Windows;
using System.Windows.Controls;
using A=SalaryDesktop.Core;

namespace AnbarPayroll.Desktop;

public partial class MainWindow
{
    void TrustDocument(A.BackupSnapshot source,A.SalaryTrustEntry[] entries){
        if(entries.Length==0)throw new InvalidDataException("اختر قيود الأمانات التي تريد ربطها.");
        var ids=entries.Select(e=>e.Id).ToHashSet();
        var books=source.Books.OrderByDescending(b=>b.CreatedAt).ToArray();
        var choice=Choices(new[]{"مسح كتاب جديد بالسكنر"}.Concat(books.Select(b=>b.Title+" · "+b.Month)));
        choice.SelectedIndex=books.Length>0?1:0;
        if(!Form("ربط كتاب بالأمانات",Text("عدد القيود المحددة　"+ids.Count),Labeled("الكتاب",choice,390)))return;
        if(choice.SelectedIndex>0){
            var book=books[choice.SelectedIndex-1];
            _=Working(()=>store.UpdateTrustBook(source,ids,book.Id),"رُبط الكتاب بالقيود المحددة.",()=>ShowPage(TrustName));
            return;
        }
        var title=new TextBox{Text="كتاب أمانات الرواتب"};
        var periods=entries.Select(e=>A.SalaryTrust.MonthLabel(e.Year,e.Month)).Concat(source.Months.Select(m=>m.Name)).Distinct();
        var month=Choices(periods);var agency=new TextBox();
        if(!Form("أرشفة كتاب الأمانات",Labeled("عنوان الكتاب",title,360),Labeled("الشهر",month,360),Labeled("الجهة (اختياري)",agency,360)))return;
        var name=title.Text.Trim();if(name.Length==0)throw new InvalidDataException("أدخل عنوان الكتاب.");
        var period=(string)month.SelectedItem;var entity=agency.Text.Trim();
        if(ArchiveScanner.Scan(this) is not {} pdf)return;
        _=Working(()=>store.ArchivePdf(source,name,period,entity.Length==0?null:entity,pdf,ids),"حُفظ الكتاب ورُبط بالقيود المحددة.",()=>ShowPage(TrustName));
    }

    sealed record TrustMonthRow(A.SalaryTrustEntry Entry,string Month,string Amount,string Remaining,string Status,string FileStatus,string Date,string Note);
    void TrustDetails(A.BackupSnapshot source,string name,A.SalaryTrustEntry[] entries,A.ReportSheet sheet){
        CanvasArea.Children.Clear();PageTitle.Text=name;SetSubpageBack(()=>ShowPage(TrustName));
        var grid=GridView(("الشهر","Month",1),("المبلغ","Amount",.85),("المتبقي","Remaining",.85),("حالة الصرف","Status",1),("الحالة بالملف","FileStatus",1),("تاريخ الصرف","Date",1),("الملاحظات","Note",1.5));
        grid.SelectionMode=DataGridSelectionMode.Extended;grid.SelectionUnit=DataGridSelectionUnit.FullRow;
        grid.ItemsSource=entries.Select(e=>new TrustMonthRow(e,A.SalaryTrust.MonthLabel(e.Year,e.Month),Arabic.Money(e.Amount),e.ReviewPending?"—":Arabic.Money(A.SalaryTrust.Remaining(e)),A.SalaryTrust.PaymentStatus(e),
            e.ImportedStatus,A.SalaryTrust.PaymentDates(e),
            string.Join(" · ",new[]{e.CaseStatus,e.Note}.Where(x=>x.Length>0).Distinct()))).ToList();
        A.SalaryTrustEntry[] Selected()=>grid.SelectedItems.Cast<TrustMonthRow>().Select(r=>r.Entry).ToArray();
        var link=ButtonFor("ربط الأشهر المحددة بكتاب",()=>Guard(()=>TrustDocument(source,Selected())),"\uE71B");
        var linked=new ComboBox{DisplayMemberPath="Title",MinWidth=160};
        var preview=PreviewButton("الكتاب المرتبط",()=>{
            var b=(A.ArchiveBook)linked.SelectedItem;
            return Task.Run(()=>store.ReadBook(new(b.Id,b.Title,b.Month,b.Entity??"",b.Pages)));
        });
        var unlink=ButtonFor("إزالة الارتباط",()=>Guard(()=>{
            var b=(A.ArchiveBook)linked.SelectedItem;var ids=Selected().Select(e=>e.Id).ToHashSet();
            if(Form("إزالة ارتباط الكتاب بالأشهر المحددة",Text(b.Title)))
                _=Working(()=>store.UpdateTrustBook(source,ids,b.Id,unlink:true),"أُزيل ارتباط الكتاب بالقيود المحددة.",()=>ShowPage(TrustName));
        }));
        var edit=ButtonFor("تعديل القيد والصرف",()=>Guard(()=>EditTrustEntry(source,Selected().Single())));
        void Draw(){
            var selected=Selected();link.IsEnabled=selected.Length>0;edit.IsEnabled=selected.Length==1;
            var ids=selected.SelectMany(e=>e.BookIds??[]).Select(Guid.Parse).ToHashSet();
            linked.ItemsSource=source.Books.Where(b=>ids.Contains(b.Id)).ToArray();linked.SelectedIndex=0;
            linked.IsEnabled=preview.IsEnabled=unlink.IsEnabled=linked.SelectedItem!=null;
        }
        grid.SelectionChanged+=(_,_)=>Draw();grid.SelectedIndex=0;Draw();
        var actions=Bar(Text("المجموع　"+Arabic.Money(entries.Sum(e=>e.Amount)),16,true),
            PreviewButton(TrustName+" - "+name,()=>Task.Run(()=>A.SalaryTrustReports.Pdf(sheet,Fonts(),DateTime.Now)),excel:()=>A.SalaryTrustReports.Excel(sheet,entries)),edit,link);
        var top=Column(actions,Bar(Text("الكتب المرتبطة"),linked,preview,unlink));var dock=new DockPanel();
        DockPanel.SetDock(top,Dock.Top);dock.Children.Add(top);dock.Children.Add(grid);CanvasArea.Children.Add(dock);
    }
    void EditTrustEntry(A.BackupSnapshot source,A.SalaryTrustEntry entry) {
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
        if(!Form("تعديل الأمانة",fields.ToArray()))return;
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
        _=Working(()=>store.EditTrust(source,updated),"حُفظ قيد الأمانة.",()=>ShowPage(TrustName));
    }

}
