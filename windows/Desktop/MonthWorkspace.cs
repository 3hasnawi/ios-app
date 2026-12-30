using System.IO;
using System.Windows;
using System.Windows.Controls;
using Microsoft.Win32;
using A=SalaryDesktop.Core;

namespace AnbarPayroll.Desktop;
public partial class MainWindow
{
    async Task ImportDataFile(bool keepPage=false,bool trustOnly=false)
    {
        var dialog=new OpenFileDialog{Multiselect=!trustOnly,Title=trustOnly?"استيراد الأمانات":"استيراد ملف بيانات",Filter=trustOnly?"Excel|*.xlsx":"الملفات المدعومة|*.xlsx;*.accdb;*.mdb;*.zip"};
        if(dialog.ShowDialog(this)!=true)return;
        var file=dialog.FileName;
        var origin=generation;
        var revision=store.Active;
        string? Expected(Store target)=>ReferenceEquals(target,store)?revision:target.Active;
        var files=new List<Action<Store>>();
        var previews=new List<A.PayrollImportPreview>();
        try{
            foreach(var path in dialog.FileNames){
                file=path;
                if(!await Review(path))return;
            }
            foreach(var g in previews.GroupBy(x=>Arabic.Period(x.Month))){
                if(g.Count(x=>x.Employees.Count>0)>1 || g.Count(x=>x.Deductions.Count>0)>1)
                    throw new InvalidDataException("تكرر ملف القسم نفسه للشهر "+g.First().Month+".");
                var combined=new A.PayrollImportPreview(g.First().Month,g.SelectMany(x=>x.Employees).ToArray(),
                    g.SelectMany(x=>x.Deductions).ToArray(),g.SelectMany(x=>x.Problems).ToArray());
                files.Add(target=>target.ApplyExcel(combined,Expected(target)));
            }
            if(dialog.FileNames.Length>1 && !Form("تأكيد استيراد الدفعة",Text("عدد الملفات　"+dialog.FileNames.Length),
                Text("تُحفظ جميع الملفات معاً أو تبقى البيانات السابقة كاملة.")))return;
            void Save(){
                if(store.Active!=revision)throw new IOException("تغيّرت النسخة بعد المراجعة.");
                if(dialog.FileNames.Length==1)files.Single()(store);
                else store.ApplyImportBatch(revision,files);
            }
            await Working(Save,"حُفظت بيانات الاستيراد.",()=>{
                Reload(preservePeriod:origin!=generation);
                if(previews.Count>0 && !string.IsNullOrWhiteSpace(store.SplitNotice))DeskMessage.Show(this,store.SplitNotice,"فصل العقود");
                if(previews.Any(x=>x.Employees.Count>0)&&A.SalaryTrust.ReadFromBackup(store.Snapshot()).Entries.Any(A.SalaryTrust.PendingName))
                    DeskMessage.Show(this,"توجد أسماء جديدة تشبه قيوداً مصروفة. راجع «مراجعة الأسماء» من خيارات أمانات الرواتب قبل الصرف.","مراجعة الأسماء");
                ShowPage(keepPage||origin!=generation?page:previews.Count>0?"الرئيسية":"الإعدادات");
            },"import");
        }catch(Exception e){
            DeskMessage.Show(this,Path.GetFileName(file)+"\n"+ImportFailure(e),"تعذّر استيراد الملف",MessageBoxButton.OK,MessageBoxImage.Warning);
        }
        async Task<bool> Review(string file){
            var extension=Path.GetExtension(file).ToLowerInvariant();
            string kind,review;
            Action<Store> save;
            // يبقى ملف Excel نفسه مفتوحاً للقراءة من التعرف على أوراقه إلى مراجعة بياناته.
            using var workbook=extension==".xlsx"?File.Open(file,FileMode.Open,FileAccess.Read,FileShare.Read):null;
            if(trustOnly && workbook==null)throw new InvalidDataException("اختر ملف أمانات Excel.");
            if(workbook!=null){
                var inspection=await InspectImport(()=>ImportWorkbook.Inspect(workbook));
                if(trustOnly && inspection.Kind!=ImportData.Trust)throw new InvalidDataException("اختر ملف أمانات الرواتب فقط.");
                if(inspection.Kind==ImportData.Staff){
                    kind="الملاك";review=$"{inspection.Members.Count:N0} منتسب";
                    var sourceBytes=workbook.Length;
                    save=target=>target.ImportStaff(inspection.Members,file,Expected(target),sourceBytes);
                }else if(inspection.Kind==ImportData.Trust){
                    kind="الأمانات";
                    var ledger=await InspectImport(()=>A.SalaryTrustSpreadsheet.Read(file));
                    review=$"{ledger.Entries.Count:N0} قيد　·　المجموع {Arabic.Money(ledger.Entries.Sum(e=>(decimal)e.Amount))} دينار";
                    save=target=>target.ImportTrust(ledger,Expected(target));
                }else{
                    var preview=await ReviewPayrollFile(file,inspection.Kind);
                    if(preview==null)return false;
                    previews.Add(preview);return true;
                }
            }else if(extension is ".accdb" or ".mdb"){
                kind="الملاك";
                var (members,sourceBytes)=await InspectImport(()=>{
                    using var source=File.Open(file,FileMode.Open,FileAccess.Read,FileShare.Read);
                    return (StaffAccess.Read(file),source.Length);
                });
                review=$"{members.Count:N0} منتسب";save=target=>target.ImportStaff(members,file,Expected(target),sourceBytes);
            }else if(extension==".zip"){
                kind="مراجع الكتب";
                var (bytes,count)=await InspectImport(()=>{if(new FileInfo(file).Length>10_000_000)throw new InvalidDataException("حزمة المراجع كبيرة جداً.");var raw=File.ReadAllBytes(file);return (raw,A.LetterReferencePack.ReadArchive(raw).Count);});
                review=count+" نموذج كتاب";save=target=>target.ImportReferences(bytes,Expected(target));
            }else throw new InvalidDataException("صيغة الملف غير مدعومة.");
            var impact=kind=="الأمانات"?"تُحدّث قيود الملف وتُحفظ أمانات الكاش والقيود المعدّلة والصرفيات وروابط الكتب المطابقة.":"سيحل محتوى هذا الملف محل "+kind+" المحفوظة.";
            if(!Form("استيراد "+kind,Text(Path.GetFileName(file)),Text(review,17,true),Text(impact)))return false;
            files.Add(save);return true;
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
        var snapshot=store.Snapshot();var options=store.AgencyChoices();
        if(options.Targets.Length==0)throw new InvalidDataException("لا توجد تسمية أقدم متاحة للتوحيد.");
        var source=Choices(options.Sources);
        if(selected!=null && options.Sources.Contains(selected))source.SelectedItem=selected;
        else if(selected!=null)throw new InvalidDataException("التصحيح متاح لجهات "+options.Month+" فقط.");
        var target=Choices(options.Targets);target.SelectedIndex=-1;
        if(!InputForm("توحيد تسمية جهة التنفيذ","متابعة",Labeled("التسمية في "+options.Month,source,390),
            Labeled("التسمية من الأشهر الأقدم",target,390)))return;
        var old=(string)source.SelectedItem;var name=(string)target.SelectedItem;
        var change=store.CheckAgency(snapshot,old,name);
        if(!Form("تأكيد توحيد الجهة",Text(change.Month+" · "+change.Count+" قيد",16,true),
            Text("من "+old+" إلى "+name),Text("الحساب　"+change.Account)))return;
        _=Working(()=>store.RenameAgency(snapshot,old,name),"حُدّثت تسمية الجهة.",()=>{Reload();ShowPage(AgencyPage);});
    }
    async Task RecoverRefund(A.BackupSnapshot source,string month)
    {
        var dialog=new OpenFileDialog{Multiselect=true,Filter="ملفات إعادة المبالغ|*.csv"};
        if(dialog.ShowDialog(this)!=true)return;
        try{
            var files=dialog.FileNames;
            var batch=await InspectImport(()=>RefundRecovery.Read(files,month,store.RefundPayroll(month).Employees));
            if(store.Active!=Path.GetDirectoryName(source.SourcePath))throw new IOException("تغيّرت البيانات أثناء قراءة الدفعة. أعد فتح الملف.");
            if(page!=RefundTransfers || SearchIsOpen)return;
            if(!ConfirmForm("استرجاع دفعة للمراجعة","استرجاع كمسودة",
                Text(batch.Date.ToString("yyyy/MM/dd")+"　·　"+batch.People.Count+" منتسب　·　"+Arabic.Money(batch.People.Sum(p=>(decimal)p.Amount))),
                Text("ستُحفظ مسودة لمراجعتها قبل إصدار ملفات المصارف.")))return;
            foreach(var code in batch.People.Where(p=>p.Bank==p.Iban.Substring(4,4)).Select(p=>p.Bank).Distinct().ToArray()){
                var name=new TextBox();if(!InputForm("اسم المصرف للكتاب","متابعة",Labeled(code,name,340))||string.IsNullOrWhiteSpace(name.Text))return;
                batch=batch with{People=batch.People.Select(p=>p.Bank==code?p with{Bank=name.Text.Trim()}:p).ToList()};
            }
            await StartRefundDraft(source,batch with{ArchiveId="draft"});
        }catch(Exception e){Error(e);}
    }
}
