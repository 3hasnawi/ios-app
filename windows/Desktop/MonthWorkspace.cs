using System.IO;
using System.Windows;
using System.Windows.Controls;
using Microsoft.Win32;
using A=SalaryDesktop.Core;

namespace AnbarPayroll.Desktop;
public partial class MainWindow
{
    async Task ImportDataFile(bool keepPage=false)
    {
        var dialog=new OpenFileDialog{Title="استيراد ملف بيانات",Filter="الملفات المدعومة|*.xlsx;*.accdb;*.mdb;*.zip"};
        if(dialog.ShowDialog(this)!=true)return;
        var file=dialog.FileName;
        var origin=generation;
        var revision=store.Active;
        var extension=Path.GetExtension(file).ToLowerInvariant();
        try{
            string kind,review;
            Action save;
            // يبقى ملف Excel نفسه مفتوحاً للقراءة من التعرف على أوراقه إلى مراجعة بياناته.
            using var workbook=extension==".xlsx"?File.Open(file,FileMode.Open,FileAccess.Read,FileShare.Read):null;
            if(workbook!=null){
                var inspection=await InspectImport(()=>ImportWorkbook.Inspect(workbook));
                if(inspection.Kind==ImportData.Staff){
                    kind="الملاك";review=$"{inspection.Members.Count:N0} منتسب";
                    var sourceBytes=workbook.Length;
                    save=()=>store.ImportStaff(inspection.Members,file,revision,sourceBytes);
                }else if(inspection.Kind==ImportData.Trust){
                    kind="الأمانات";
                    var ledger=await InspectImport(()=>A.SalaryTrustSpreadsheet.Read(file));
                    review=$"{ledger.Entries.Count:N0} قيد　·　المجموع {Arabic.Money(ledger.Entries.Sum(e=>(decimal)e.Amount))} دينار";
                    save=()=>store.ImportTrust(ledger,revision);
                }else{
                    var preview=await ReviewPayrollFile(file,inspection.Kind);
                    if(preview!=null)
                        await Working(()=>store.ApplyExcel(preview,revision),"حُفظت بيانات "+preview.Month+".",()=>{Reload(preservePeriod:origin!=generation);ShowPage(keepPage||origin!=generation?page:"الرئيسية");},"import");
                    return;
                }
            }else if(extension is ".accdb" or ".mdb"){
                kind="الملاك";
                var (members,sourceBytes)=await InspectImport(()=>{
                    using var source=File.Open(file,FileMode.Open,FileAccess.Read,FileShare.Read);
                    return (StaffAccess.Read(file),source.Length);
                });
                review=$"{members.Count:N0} منتسب";save=()=>store.ImportStaff(members,file,revision,sourceBytes);
            }else if(extension==".zip"){
                kind="مراجع الكتب";
                var (bytes,count)=await InspectImport(()=>{if(new FileInfo(file).Length>10_000_000)throw new InvalidDataException("حزمة المراجع كبيرة جداً.");var raw=File.ReadAllBytes(file);return (raw,A.LetterReferencePack.ReadArchive(raw).Count);});
                review=count+" نموذج كتاب";save=()=>store.ImportReferences(bytes,revision);
            }else throw new InvalidDataException("صيغة الملف غير مدعومة.");
            var impact=kind=="الأمانات"?"تُحدّث قيود الملف وتُحفظ أمانات الكاش والقيود المعدّلة والصرفيات وروابط الكتب المطابقة.":"سيحل محتوى هذا الملف محل "+kind+" المحفوظة.";
            if(!Form("استيراد "+kind,Text(Path.GetFileName(file)),Text(review,17,true),Text(impact)))return;
            await Working(save,"حُفظت "+kind+" في النسخة المحلية.",()=>{Reload(preservePeriod:origin!=generation);ShowPage(keepPage||origin!=generation?page:"الإعدادات");},"import");
        }catch(Exception e){
            DeskMessage.Show(this,Path.GetFileName(file)+"\n"+ImportFailure(e),"تعذّر استيراد الملف",MessageBoxButton.OK,MessageBoxImage.Warning);
        }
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
    async Task<(string Title,string Number,string Month,string Entity)?> BookInformation(string initialTitle,ArchivedBook? book=null,FrameworkElement? pages=null)
    {
        var available=months.Select(m=>m.Name);
        if(book!=null)available=available.Append(book.Month).Distinct();
        var period=Choices(available);period.SelectedItem=book?.Month??SelectedMonth?.Name;
        var title=new TextBox{Text=initialTitle};var number=new TextBox{Text=book?.Number??""};
        var entity=Choices(agencies);entity.IsEditable=true;entity.SelectedIndex=-1;entity.Text=book?.Agency??"";
        if(book!=null){
            if(!await ShowArchiveBookEditor(title,number,period,entity,pages!))return null;
        }else{
            var fields=new List<FrameworkElement>{Labeled("اسم الكتاب",title,370),Labeled("رقم الكتاب",number,370),
                Labeled("شهر الكتاب",period,370),Labeled("الجهة (اختياري)",entity,370)};
            if(pages!=null)fields.Add(pages);
            if(!InputForm("إضافة كتاب إلى الأرشيف","حفظ الكتاب",fields.ToArray()))return null;
        }
        return (title.Text.Trim(),number.Text.Trim(),(string?)period.SelectedItem??"",entity.Text.Trim());
    }
    async void ArchiveSigned(string initialTitle,Func<byte[]> read,FrameworkElement? pages=null){
        var revision=store.Active;
        try{
            if(await BookInformation(initialTitle,pages:pages) is not {} info)return;
            await Working(()=>{
                if(revision==null)throw new IOException("اختر نسخة أولاً.");
                store.ArchivePdf(revision,info.Title,info.Month,info.Entity.Length==0?null:info.Entity,read(),number:info.Number);
            },"أُضيف الكتاب إلى الأرشيف.",()=>ShowPage(ArchiveName),kind:ActivityKind.Import);
        }catch(Exception ex){Error(ex);}
    }
    void RenameAgency(string? selected=null)
    {
        var snapshot=store.Snapshot();var source=Choices(agencies);if(selected!=null)source.SelectedItem=selected;else if(agency?.SelectedIndex>0)source.SelectedItem=agency.SelectedItem;
        var target=Choices(agencies);target.IsEditable=true;target.SelectedIndex=-1;
        if(!InputForm("توحيد تسمية جهة التنفيذ","متابعة",Labeled("التسمية الحالية",source,390),Labeled("التسمية المعتمدة",target,390),Text("يشمل التغيير قيود الجهة في جميع الأشهر المحفوظة.")))return;
        string old=source.Text,name=target.Text;
        if(!Form("تأكيد توحيد الجهة",Text(old+"　←　"+name)))return;
        _=Working(()=>store.RenameAgency(snapshot,old,name),"حُدّثت تسمية الجهة.",()=>{Reload();ShowPage(AgencyPage);});
    }
    async Task RecoverRefund(A.BackupSnapshot source,string month,bool hasRows)
    {
        var dialog=new OpenFileDialog{Multiselect=true,Filter="ملفات إعادة المبالغ|*.csv"};
        if(dialog.ShowDialog(this)!=true)return;
        try{
            var files=dialog.FileNames;var batch=await InspectImport(()=>RefundRecovery.Read(files,month,source.Employees));
            if(store.Active!=Path.GetDirectoryName(source.SourcePath))throw new IOException("تغيّرت البيانات أثناء قراءة الدفعة. أعد فتح الملف.");
            if(!Form("استرجاع دفعة للمراجعة",Text(batch.Date.ToString("yyyy/MM/dd")+"　·　"+batch.People.Count+" منتسب　·　"+Arabic.Money(batch.People.Sum(p=>(decimal)p.Amount))),
                Text(hasRows?"سيُستبدل محتوى المحرر الحالي. تُحفظ الدفعة المسترجعة عند اختيار حفظ الدفعة.":"راجع الجهة والمستفيدين ثم اختر حفظ الدفعة.")))return;
            foreach(var code in batch.People.Where(p=>p.Bank==p.Iban.Substring(4,4)).Select(p=>p.Bank).Distinct().ToArray()){
                var name=new TextBox();if(!InputForm("اسم المصرف للكتاب","متابعة",Labeled(code,name,340))||string.IsNullOrWhiteSpace(name.Text))return;
                batch=batch with{People=batch.People.Select(p=>p.Bank==code?p with{Bank=name.Text.Trim()}:p).ToList()};
            }
            if(page!=RefundTransfers || SelectedMonth?.Name!=month || SearchIsOpen){
                var selected=months.Single(m=>m.Name==month);
                initializing=true;
                try{Period.SelectedItem=selected;}finally{initializing=false;}
                ShowPage(RefundTransfers);
                int request=generation;
                await workPageLoad;
                if(generation!=request || store.Active!=Path.GetDirectoryName(source.SourcePath))return;
            }
            RefundDesk(source,month,batch);
        }catch(Exception e){Error(e);}
    }
}
