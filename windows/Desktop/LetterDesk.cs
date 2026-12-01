using System.IO;
using System.Windows;
using System.Windows.Controls;
using A=SalaryDesktop.Core;
namespace AnbarPayroll.Desktop;
public partial class MainWindow
{
    static readonly Dictionary<string,string> BookTitles=new(){
        ["rafidain_group"]="مجموعة الرافدين",["other_banks_group"]="مجموعة الرشيد والمصارف الأخرى",["food_company"]="شركة عراق الجوال",
        ["food_tax"]="ضريبة عقد الإطعام",["tax_social"]="الضريبة والحماية الاجتماعية",["cash_salary"]="أمانات رواتب",["contracts"]="ضمان العقود",
        ["ramadi"]="تنفيذ الرمادي",["housing"]="صندوق الإسكان",["water"]="الموارد المائية",["rafidain_anbar"]="الرافدين فرع الأنبار",
        ["treasury_guarantee"]="كتاب التضمين",["treasury_schools"]="رسم الطابع وبناء المدارس"};
    static A.LetterFonts DocumentFonts()=>A.LetterFonts.Resolve(LetterFont(),Fonts().Bold,Logo());
    static string DefaultBody(string id)=>id.EndsWith("_group")?A.GroupLetterPdf.DefaultBodyTemplate:A.IndividualLetterBody.Default(id);
    static A.LetterTemplate Builtin(A.BackupSnapshot s,string id){
        var saved=A.GroupLetterSettingsReader.Read(s,id);
        if(id.StartsWith("treasury_")&&saved.Template==null){
            saved=A.GroupLetterSettingsReader.Read(s,"food_tax") with{Template=null,BodyTemplate=null,BodyMonth=null,OutgoingMonth=null,SignatureOffset=0,Footer="نسخة منه إلى:\nمديرية خزينة الأنبار للاطلاع وإعلامنا الاستلام ... مع التقدير.\nشعبة المصروفات / شعبة الموازنة / شعبة الرواتب / إجراء اللازم والمتابعة.\nالأرشيف إجراء اللازم."};
        }
        return A.LetterTemplate.From(saved,BookTitles[id],DefaultBody(id));
    }
    static byte[] LayoutSample(A.LetterTemplate t,string month,bool awaitingAmount=false){
        string Or(string? s,string hint)=>string.IsNullOrWhiteSpace(s)?hint:A.LetterTemplate.FormatNumbers(s);
        string Signer(string s){
            var parts=s.Trim().Split('\n');
            if(parts.Length==1)return s;
            if(parts.Length>3)return "توقيع غير مكتمل";
            return string.Join('\n',Enumerable.Range(0,3).Select(i=>i<parts.Length&&!string.IsNullOrWhiteSpace(parts[i])?parts[i]:"…"));
        }
        bool noSigners=new[]{t.FirstSigner,t.SecondSigner,t.ThirdSigner}.All(string.IsNullOrWhiteSpace);
        var preview=t with{Header=Or(t.Header,"الترويسة"),Number=Or(t.Number,"العدد"),Recipient=Or(t.Recipient,"الجهة المرسل إليها"),Subject=Or(t.Subject,"الموضوع"),
            FirstSigner=noSigners?"التوقيع":Signer(t.FirstSigner),SecondSigner=Signer(t.SecondSigner),ThirdSigner=Signer(t.ThirdSigner),Footer=Or(t.Footer,"نسخة منه إلى")};
        if(awaitingAmount)preview=preview with{Subject="مسودة · "+preview.Subject};
        int key=string.IsNullOrWhiteSpace(month)&&string.IsNullOrWhiteSpace(t.BodyMonth)?0:A.LetterDates.BodyKey(month,t.BodyMonth);
        string body=System.Text.RegularExpressions.Regex.Replace(Or(t.Body,"متن الكتاب"),@"\{\{([^{}]+)\}\}",m=>m.Groups[1].Value switch{
            "الشهر" when key!=0=>A.AdaptiveLetterPdf.MonthName(key%100),
            "السنة" when key!=0=>A.AdaptiveLetterPdf.Eastern((key/100).ToString()),
            "الحساب" when awaitingAmount&&!string.IsNullOrWhiteSpace(t.Account)=>t.Account,
            var field=>"«"+field+"»"});
        return A.TemplateLetterPdf.Document(preview,body,DocumentFonts(),null,[],fitFooterWritingSpace:true);
    }
    A.LetterTemplate? EditLetter(A.LetterTemplate t,string kind,A.BackupSnapshot s,string month,bool account=false,Func<A.LetterTemplate,byte[]>? render=null,Action<A.LetterTemplate>? extra=null){
        void Validate(A.LetterTemplate result){
            result.Validate(kind!="custom");
            if(kind.EndsWith("_group"))A.GroupLetterPdf.ValidateBodyTemplate(result.Body);
            else if(BookTitles.ContainsKey(kind))A.IndividualLetterBody.Validate(kind,result.Body);
            extra?.Invoke(result);
        }
        var dialog=new LetterWindow(t,kind,s,month,account,Validate,render??(draft=>LayoutSample(draft,month))){Owner=this};
        if(render==null)dialog.PreviewCaption="معاينة تنسيق القالب";
        return dialog.ShowDialog()==true?dialog.Result:null;
    }
    Guid? selectedCustomBook;
    void TemplatesDesk(A.BackupSnapshot s,string month){
        var custom=Store.LetterLibrary(s);
        var table=GridView(("الكتاب المخصص","Title",1));
        table.ItemsSource=custom;
        async Task Preview(A.LetterTemplate template){
            var source=s;
            decimal? amount=null;
            try{
                while(!busy){
                    bool manual=template.Source=="manual";
                    if(!manual)amount=null;
                    var preview=new ReportWindow(template.Title,manual,amount,value=>
                        manual && value==null?LayoutSample(template,month,awaitingAmount:true):
                        A.TemplateLetterPdf.Custom(template,source,month,value,DocumentFonts())){Owner=this};
                    preview.ShowDialog();
                    if(!preview.EditRequested)return;
                    amount=preview.ManualAmount;
                    var saved=await SaveEditedLetter(source,month,"custom",template);
                    if(saved!=null){
                        source=saved;
                        template=Store.LetterLibrary(saved).Single(t=>t.Id==template.Id);
                    }
                }
            }catch(Exception ex){Error(ex);}
        }
        var create=ButtonFor("إنشاء كتاب مخصص",()=>EditTransferTemplate(s,month,"custom",new A.LetterTemplate{Title="كتاب مخصص"}),FluentIcons.Add,true);
        AddBatchAction(TransferActions,create,"كتاب جديد");
        var menu=new ContextMenu();
        menu.Opened+=(_,_)=>{
            menu.Items.Clear();
            if(menu.PlacementTarget is not DataGridRow {Item:A.LetterTemplate t})return;
            table.SelectedItem=t;
            MenuAction(menu,"تعديل القالب",()=>EditTransferTemplate(s,month,"custom",t));
            MenuAction(menu,"نسخ الكتاب",()=>EditTransferTemplate(s,month,"custom",t with{Id=Guid.NewGuid(),Title=t.Title+" (نسخة)"}));
            MenuAction(menu,"حذف الكتاب",()=>{
                if(Form("حذف القالب",Text(t.Title)))_=Working(()=>store.SaveLetterTemplate(s,null,t,true),"حُذف القالب.",()=>ShowPage(CustomBooks));
            });
        };
        var rowStyle=new Style(typeof(DataGridRow),table.RowStyle??(Style?)table.TryFindResource(typeof(DataGridRow)));
        rowStyle.Setters.Add(new Setter(ContextMenuProperty,menu));table.RowStyle=rowStyle;
        table.MouseDoubleClick+=(_,e)=>{
            if(e.ChangedButton!=System.Windows.Input.MouseButton.Left || e.OriginalSource is not DependencyObject hit ||
                ItemsControl.ContainerFromElement(table,hit) is not DataGridRow {Item:A.LetterTemplate book})return;
            table.SelectedItem=book;e.Handled=true;_=Preview(book);
        };
        table.PreviewKeyDown+=(_,e)=>{
            if(e.Key!=System.Windows.Input.Key.Enter || table.SelectedItem is not A.LetterTemplate book)return;
            e.Handled=true;_=Preview(book);
        };
        table.SelectionChanged+=(_,_)=>selectedCustomBook=(table.SelectedItem as A.LetterTemplate)?.Id;
        if(custom.Count>0)table.SelectedItem=custom.FirstOrDefault(t=>t.Id==selectedCustomBook)??custom[0];
        CanvasArea.Children.Add(table);
        if(custom.Count==0){var empty=Text("لا توجد كتب مخصصة.");empty.HorizontalAlignment=HorizontalAlignment.Center;empty.IsHitTestVisible=false;CanvasArea.Children.Add(empty);}
    }
    async void EditTransferTemplate(A.BackupSnapshot s,string month,string kind,A.LetterTemplate? initial=null){
        try{await SaveEditedLetter(s,month,kind,initial);}catch(Exception ex){Error(ex);}
    }
    async Task<A.BackupSnapshot?> SaveEditedLetter(A.BackupSnapshot s,string month,string kind,A.LetterTemplate? initial=null){
        var t=initial??Builtin(s,kind);
        var binding=BookAccount(s,kind,month);
        if(binding!=null)t=t with{Account=A.IndividualAccountCustomization.Read(s,kind)?.Value??binding.Original};
        bool treasury=kind.StartsWith("treasury_");
        if(treasury&&string.IsNullOrEmpty(t.Account)&&s.SettingsPlists.ContainsKey("transferReferenceArchiveData")&&A.TransferPreparation.ValidIban(A.TransferPreparation.Payer(s).Iban)){
            var refs=A.LetterReferencePack.Read(s);
            t=t with{Account=A.LetterReferencePack.IndividualAccount(refs,"tax_social",A.TransferPreparation.Payer(s).Iban)??""};
        }
        A.IndividualAccountOverride? update=null;
        var edited=EditLetter(t,kind,s,month,kind=="custom"||binding!=null||treasury,extra:draft=>{
            if(treasury&&draft.Account.Length>0&&(!A.TransferPreparation.ValidIban(draft.Account)||draft.Account==A.TransferPreparation.Payer(s).Iban))throw new InvalidDataException("راجع آيبان حساب الخزينة.");
            if(binding!=null){
                string value=A.TransferPreparation.NormalizeAccount(draft.Account);
                if(value.Length==0||value==binding.Original){update=new("","","","");return;}
                bool local=kind is "housing" or "water";
                if(local?value.Length!=15||!value.All(char.IsAsciiDigit):!A.TransferPreparation.ValidIban(value)||value.Substring(4,4)!=binding.Original.Substring(4,4)||value==A.TransferPreparation.Payer(s).Iban)throw new InvalidDataException("راجع حساب المستفيد ومصرفه.");
                
                update=binding with{Value=value};
            }
        });
        if(edited==null)return null;
        A.BackupSnapshot? saved=null;
        await Working(()=>{
            store.SaveLetterTemplate(s,kind=="custom"?null:kind,edited,account:update);
            saved=store.Snapshot(month);
        },"حُفظ القالب ضمن النسخة الاحتياطية.",()=>{
            if(kind=="custom")selectedCustomBook=edited.Id;
            ShowPage(page);
        });
        return saved;
    }
    static A.IndividualAccountOverride? BookAccount(A.BackupSnapshot s,string id,string month){
        bool entity=id is "ramadi" or "water" or "housing";
        if(!entity&&id is not ("food_company" or "food_tax" or "tax_social" or "contracts" or "cash_salary"))return null;
        var payer=A.TransferPreparation.Payer(s).Iban;if(!A.TransferPreparation.ValidIban(payer)||!s.SettingsPlists.ContainsKey("transferReferenceArchiveData"))return null;
        var refs=A.LetterReferencePack.Read(s);if(refs.Count==0)return null;
        var reference=A.LetterReferencePack.IndividualAccount(refs,id,payer);if(reference==null)return null;
        if(!entity)return new(reference,id,reference,reference);
        var entry=A.IndividualLetterLinks.Resolve(s,id,A.TransferPreparation.Prepare(s,month).Entries.Where(e=>e.Group==A.TransferGroup.Anbar).ToArray(),()=>reference);
        if(entry?.Account==null)return null;
        var original=id=="ramadi"?entry.Account.Iban:A.TransferPreparation.LocalAccount(entry.Account);
        return string.IsNullOrEmpty(original)?null:new(original,entry.Title,original,reference);
    }
}
