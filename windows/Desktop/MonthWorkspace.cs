using System.IO;
using System.Windows;
using System.Windows.Controls;
using Microsoft.Win32;
using A=SalaryDesktop.Core;

namespace AnbarPayroll.Desktop;
public partial class MainWindow
{
    async Task ImportDataFile()
    {
        var dialog=new OpenFileDialog{Title="استيراد ملف بيانات",Filter="الملفات المدعومة|*.xlsx;*.accdb;*.mdb;*.zip"};
        if(dialog.ShowDialog(this)!=true)return;
        var file=dialog.FileName;
        var revision=store.Active;
        var extension=Path.GetExtension(file).ToLowerInvariant();
        try{
            string kind,review;
            Action save;
            // يبقى ملف Excel نفسه مفتوحاً للقراءة من التعرف على أوراقه إلى مراجعة بياناته.
            using var workbook=extension==".xlsx"?File.Open(file,FileMode.Open,FileAccess.Read,FileShare.Read):null;
            if(workbook!=null){
                var inspection=await Task.Run(()=>ImportWorkbook.Inspect(workbook));
                if(inspection.Kind==ImportData.Staff){
                    kind="الملاك";review=$"{inspection.Members.Count:N0} منتسب";
                    save=()=>store.ImportStaff(inspection.Members,file,revision);
                }else if(inspection.Kind==ImportData.Trust){
                    kind="الأمانات";
                    var ledger=await Task.Run(()=>A.SalaryTrustSpreadsheet.Read(file));
                    review=$"{ledger.Entries.Count:N0} قيد　·　المجموع {Arabic.Money(ledger.Entries.Sum(e=>(decimal)e.Amount))} دينار";
                    save=()=>store.ImportTrust(ledger,revision);
                }else{
                    kind=inspection.Kind switch{ImportData.Salaries=>"الرواتب",ImportData.Deductions=>"الاستقطاعات",_=>"الرواتب والاستقطاعات"};
                    var key=Arabic.Period(Path.GetFileNameWithoutExtension(file));
                    var field=new TextBox{Text=key>0?Arabic.Months[key%100-1]+" "+key/100:SelectedMonth?.Name??""};
                    if(!Form("استيراد "+kind,Text(Path.GetFileName(file)),Labeled("الشهر والسنة",field,330)))return;
                    int selected=A.MonthNames.SortKey(field.Text);
                    if(selected==0)throw new InvalidDataException("اختر شهراً وسنة صالحين.");
                    string month=months.FirstOrDefault(m=>m.Key==selected)?.Name??(Arabic.Months[selected%100-1]+" "+selected/100);
                    var preview=await Task.Run(()=>store.PreviewExcel(file,month));
                    var counts=new List<string>();
                    if(preview.Employees.Count>0)counts.Add(preview.Employees.Count+" راتب");
                    if(preview.Deductions.Count>0)counts.Add(preview.Deductions.Count+" استقطاع");
                    var importImpact=preview.Employees.Count==0?"تُستبدل استقطاعات الشهر المحدد.":
                        (preview.Deductions.Count>0?"تُستبدل رواتب الشهر المحدد واستقطاعاته.":"تُستبدل رواتب الشهر المحدد.")+
                        $" يحتفظ التطبيق برواتب أحدث {Arabic.Eastern(Store.PayrollMonthLimit.ToString())} شهراً وباستقطاعات الأشهر السابقة.";
                    if(!Form("مراجعة استيراد "+kind,Text(month+"　·　"+string.Join("　·　",counts)),Text(importImpact)))return;
                    await Working(()=>store.ApplyExcel(preview,revision),"حُفظت بيانات "+kind+".",()=>{Reload();ShowPage("الرئيسية");},"import");
                    return;
                }
            }else if(extension is ".accdb" or ".mdb"){
                kind="الملاك";var members=await Task.Run(()=>StaffAccess.Read(file));
                review=$"{members.Count:N0} منتسب";save=()=>store.ImportStaff(members,file,revision);
            }else if(extension==".zip"){
                kind="مراجع الكتب";
                var (bytes,count)=await Task.Run(()=>{if(new FileInfo(file).Length>10_000_000)throw new InvalidDataException("حزمة المراجع كبيرة جداً.");var raw=File.ReadAllBytes(file);return (raw,A.LetterReferencePack.ReadArchive(raw).Count);});
                review=count+" نموذج كتاب";save=()=>store.ImportReferences(bytes,revision);
            }else throw new InvalidDataException("صيغة الملف غير مدعومة.");
            var impact=kind=="الأمانات"?"تُحدّث قيود الملف وتُحفظ أمانات الكاش والقيود المعدّلة والصرفيات وروابط الكتب المطابقة.":"سيحل محتوى هذا الملف محل "+kind+" المحفوظة.";
            if(!Form("استيراد "+kind,Text(Path.GetFileName(file)),Text(review,17,true),Text(impact)))return;
            await Working(save,"حُفظت "+kind+" في النسخة المحلية.",()=>{Reload();ShowPage("الإعدادات");},"import");
        }catch(Exception e){Error(e);}
    }
    void ImportSigned()
    {
        var dialog=new OpenFileDialog{Title="إضافة كتاب",Multiselect=true,
            Filter="كتاب PDF أو صور JPEG|*.pdf;*.jpg;*.jpeg|ملف PDF|*.pdf|صور JPEG|*.jpg;*.jpeg"};
        if(dialog.ShowDialog(this)==true)ImportSignedFiles(dialog.FileNames);
    }
    void ImportSignedFiles(string[] paths)
    {
        if(!BookImport.Accepts(paths))throw new InvalidDataException("اختر ملف PDF واحداً أو مجموعة صور JPG للكتاب.");
        var ordered=BookImport.PageOrder(paths);
        var pages=ordered.Length>1?Labeled("ترتيب الصفحات · اسحب المقبض للأعلى أو للأسفل",ArchivePageOrder(ordered),370):null;
        ArchiveSigned(Path.GetFileNameWithoutExtension(ordered[0]),()=>BookImport.Read(ordered),pages);
    }
    (string Title,string Number,string Month,string Entity)? BookInformation(string initialTitle,ArchivedBook? book=null,FrameworkElement? pages=null)
    {
        var available=months.Select(m=>m.Name);
        if(book!=null)available=available.Append(book.Month).Distinct();
        var period=Choices(available);period.SelectedItem=book?.Month??SelectedMonth?.Name;
        var title=new TextBox{Text=initialTitle};var number=new TextBox{Text=book?.Number??""};
        var entity=Choices(agencies);entity.IsEditable=true;entity.SelectedIndex=-1;entity.Text=book?.Agency??"";
        var fields=new List<FrameworkElement>{Labeled("اسم الكتاب",title,370),Labeled("رقم الكتاب",number,370),
            Labeled("شهر الكتاب",period,370),Labeled("الجهة (اختياري)",entity,370)};
        if(pages!=null)fields.Add(pages);
        if(!ConfirmForm(book==null?"إضافة كتاب إلى الأرشيف":"تعديل معلومات الكتاب",book==null?"حفظ الكتاب":"حفظ",fields.ToArray()))return null;
        return (title.Text.Trim(),number.Text.Trim(),(string?)period.SelectedItem??"",entity.Text.Trim());
    }
    void ArchiveSigned(string initialTitle,Func<byte[]> read,FrameworkElement? pages=null){
        var revision=store.Active;
        if(BookInformation(initialTitle,pages:pages) is not {} info)return;
        _=Working(()=>{
            if(revision==null)throw new IOException("اختر نسخة أولاً.");
            store.ArchivePdf(revision,info.Title,info.Month,info.Entity.Length==0?null:info.Entity,read(),number:info.Number);
        },"أُضيف الكتاب إلى الأرشيف.",()=>ShowPage(ArchiveName));
    }
    void RenameAgency(string? selected=null)
    {
        var snapshot=store.Snapshot();var source=Choices(agencies);if(selected!=null)source.SelectedItem=selected;else if(agency?.SelectedIndex>0)source.SelectedItem=agency.SelectedItem;
        var target=Choices(agencies);target.IsEditable=true;target.SelectedIndex=-1;
        if(!Form("توحيد تسمية جهة التنفيذ",Labeled("التسمية الحالية",source,390),Labeled("التسمية المعتمدة",target,390),Text("يشمل التغيير قيود الجهة في جميع الأشهر المحفوظة.")))return;
        string old=source.Text,name=target.Text;
        if(!Form("تأكيد توحيد الجهة",Text(old+"　←　"+name)))return;
        _=Working(()=>store.RenameAgency(snapshot,old,name),"حُدّثت تسمية الجهة.",()=>{Reload();ShowPage(AgencyPage);});
    }
    async Task RecoverRefund(A.BackupSnapshot source,string month,bool hasRows)
    {
        var dialog=new OpenFileDialog{Multiselect=true,Filter="ملفات إعادة المبالغ|*.csv"};
        if(dialog.ShowDialog(this)!=true)return;
        try{
            var files=dialog.FileNames;var batch=await Task.Run(()=>RefundRecovery.Read(files,month,source.Employees));
            if(store.Active!=Path.GetDirectoryName(source.SourcePath)||page!=RefundTransfers||month!=SelectedMonth?.Name)return;
            if(!Form("استرجاع دفعة للمراجعة",Text(batch.Date.ToString("yyyy/MM/dd")+"　·　"+batch.People.Count+" منتسب　·　"+Arabic.Money(batch.People.Sum(p=>(decimal)p.Amount))),
                Text(hasRows?"سيُستبدل محتوى المحرر الحالي. تُحفظ الدفعة المسترجعة عند اختيار حفظ الدفعة.":"راجع الجهة والمستفيدين ثم اختر حفظ الدفعة.")))return;
            foreach(var code in batch.People.Where(p=>p.Bank==p.Iban.Substring(4,4)).Select(p=>p.Bank).Distinct().ToArray()){
                var name=new TextBox();if(!Form("اسم المصرف للكتاب",Labeled(code,name,340))||string.IsNullOrWhiteSpace(name.Text))return;
                batch=batch with{People=batch.People.Select(p=>p.Bank==code?p with{Bank=name.Text.Trim()}:p).ToList()};
            }
            RefundDesk(source,month,batch);
        }catch(Exception e){Error(e);}
    }
}
