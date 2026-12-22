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
            saved=A.GroupLetterSettingsReader.Read(s,"food_tax") with{First=saved.First,Second=saved.Second,Third=saved.Third,Template=null,BodyTemplate=null,BodyMonth=null,OutgoingMonth=null,SignatureOffset=0,Footer="نسخة منه إلى:\nمديرية خزينة الأنبار للاطلاع وإعلامنا الاستلام ... مع التقدير.\nشعبة المصروفات / شعبة الموازنة / شعبة الرواتب / إجراء اللازم والمتابعة.\nالأرشيف إجراء اللازم."};
        }
        return A.LetterTemplate.From(saved,BookTitles[id],DefaultBody(id));
    }
    A.LetterTemplate? EditLetter(A.LetterTemplate t,string kind,A.BackupSnapshot s,string month,bool account=false,Func<A.LetterTemplate,byte[]>? render=null,Action<A.LetterTemplate>? extra=null,A.GroupLetterSettings? committee=null){
        void Validate(A.LetterTemplate result){
            if(kind=="refund")RefundBatch.ValidateRefundTemplate(result);
            else result.Validate(kind!="custom");
            if(kind.EndsWith("_group"))A.GroupLetterPdf.ValidateBodyTemplate(result.Body);
            else if(BookTitles.ContainsKey(kind))A.IndividualLetterBody.Validate(kind,result.Body);
            extra?.Invoke(result);
        }
        var plan=new Lazy<A.TransferSnapshot>(()=>store.LetterTransfers(s,month));
        var source=new Lazy<A.BackupSnapshot>(()=>Store.CustomBookData(s,month,t.Source));
        byte[] Custom(A.LetterTemplate book)=>A.TemplateLetterPdf.Custom(book,book.TransferLink==null?source.Value:s,month,DocumentFonts(),book.TransferLink==null?null:plan.Value);
        var dialog=new LetterWindow(t,kind,s,account,Validate,render??Custom,month,committee){Owner=this};
        return dialog.ShowDialog()==true?dialog.Result:null;
    }
    Guid? selectedCustomBook;
    void TemplatesDesk(A.BackupSnapshot s,string month){
        var custom=Store.LetterLibrary(s);
        var table=GridView(("اسم المسودة","Title",1));
        table.BorderThickness=new Thickness(0);
        table.SetResourceReference(DataGrid.CellStyleProperty,"CustomBookCell");
        ((DataGridTextColumn)table.Columns[0]).ElementStyle=(Style)table.FindResource("CustomBookTitle");
        table.ItemsSource=custom;
        async Task Preview(A.LetterTemplate template){
            var source=s;
            try{
                while(!busy){
                    var book=template;
                    var snapshot=source;
                    var preview=new ReportWindow(book.Title,()=>
                        A.TemplateLetterPdf.Custom(book,book.TransferLink==null?Store.CustomBookData(snapshot,month,book.Source):snapshot,month,DocumentFonts(),book.TransferLink==null?null:store.LetterTransfers(snapshot,month))){Owner=this};
                    preview.ShowDialog();
                    if(!preview.EditRequested)return;
                    var saved=await SaveEditedLetter(source,month,"custom",template);
                    if(saved!=null){
                        source=saved;
                        template=Store.LetterLibrary(saved).Single(t=>t.Id==template.Id);
                    }
                }
            }catch(Exception ex){Error(ex);}
        }
        var create=ButtonFor("إنشاء مسودة",()=>EditTransferTemplate(s,month,"custom",Store.CustomLetterHeading(s,new A.LetterTemplate{Title="مسودة"})),FluentIcons.Add,true);
        AddBatchAction(TransferActions,create,"مسودة جديدة");
        var menu=new ContextMenu();
        menu.Opened+=(_,_)=>{
            menu.Items.Clear();
            if(menu.PlacementTarget is not DataGridRow {Item:A.LetterTemplate t})return;
            table.SelectedItem=t;
            MenuAction(menu,"تعديل المسودة",()=>EditTransferTemplate(s,month,"custom",t));
            MenuAction(menu,"نسخ المسودة",()=>EditTransferTemplate(s,month,"custom",t with{Id=Guid.NewGuid(),Title=t.Title+" (نسخة)"}));
            MenuAction(menu,"حذف المسودة",()=>{
                if(Form("حذف المسودة",Text(t.Title)))_=Working(()=>store.SaveLetterTemplate(s,null,t,true),"حُذفت المسودة.",()=>ShowPage(CustomBooks),kind:ActivityKind.Execute);
            });
        };
        DeskOptionsButton.AddTo(table,(row,anchor)=>{
            menu.PlacementTarget=row;
            menu.Placement=System.Windows.Controls.Primitives.PlacementMode.Bottom;
            DeskOptionsButton.Open(menu,anchor);
            menu.Closed+=ResetPlacement;
        });
        void ResetPlacement(object? sender,RoutedEventArgs e){
            menu.Closed-=ResetPlacement;menu.ClearValue(ContextMenu.PlacementTargetProperty);menu.ClearValue(ContextMenu.PlacementProperty);
        }
        var rowStyle=new Style(typeof(DataGridRow),table.RowStyle??(Style?)table.TryFindResource(typeof(DataGridRow)));
        rowStyle.Setters.Add(new Setter(ContextMenuProperty,menu));table.RowStyle=rowStyle;
        PrintPreviewShortcut.Enable(table,"معاينة المسودة المحددة",()=>{
            if(table.SelectedItem is A.LetterTemplate book)_=Preview(book);
        },()=>table.SelectedItem is A.LetterTemplate);
        table.MouseDoubleClick+=(_,e)=>{
            if(DeskOptionsButton.ContainsHit(e.OriginalSource) || e.ChangedButton!=System.Windows.Input.MouseButton.Left || e.OriginalSource is not DependencyObject hit ||
                ItemsControl.ContainerFromElement(table,hit) is not DataGridRow {Item:A.LetterTemplate book})return;
            table.SelectedItem=book;e.Handled=true;_=Preview(book);
        };
        table.PreviewKeyDown+=(_,e)=>{
            if(DeskOptionsButton.ContainsHit(e.OriginalSource) || e.Key!=System.Windows.Input.Key.Enter || table.SelectedItem is not A.LetterTemplate book)return;
            e.Handled=true;_=Preview(book);
        };
        table.SelectionChanged+=(_,_)=>selectedCustomBook=(table.SelectedItem as A.LetterTemplate)?.Id;
        if(custom.Count>0)table.SelectedItem=custom.FirstOrDefault(t=>t.Id==selectedCustomBook)??custom[0];
        var list=new Grid();
        list.Children.Add(table);
        if(custom.Count==0){var empty=Text("لا توجد مسودات.");empty.HorizontalAlignment=HorizontalAlignment.Center;empty.VerticalAlignment=VerticalAlignment.Center;empty.IsHitTestVisible=false;list.Children.Add(empty);}
        var card=Box(list);
        card.Padding=new Thickness(8);
        var results=new DockPanel();
        results.Children.Add(new SectionDivider());
        results.Children.Add(card);
        CanvasArea.Children.Add(results);
    }
    async void EditTransferTemplate(A.BackupSnapshot s,string month,string kind,A.LetterTemplate? initial=null){
        try{await SaveEditedLetter(s,month,kind,initial);}catch(Exception ex){Error(ex);}
    }
    async Task<A.BackupSnapshot?> SaveEditedLetter(A.BackupSnapshot s,string month,string kind,A.LetterTemplate? initial=null,Func<A.LetterTemplate,byte[]>? render=null,bool checkPdf=false){
        var t=initial??Builtin(s,kind);
        var binding=BookAccount(s,kind,month);
        if(binding!=null)t=t with{Account=A.IndividualAccountCustomization.Read(s,kind)?.Value??binding.Original};
        bool treasury=kind.StartsWith("treasury_");
        if(treasury&&string.IsNullOrEmpty(t.Account)&&s.SettingsPlists.ContainsKey("transferReferenceArchiveData")&&A.TransferPreparation.ValidIban(A.TransferPreparation.Payer(s).Iban)){
            var refs=A.LetterReferencePack.Read(s);
            t=t with{Account=A.LetterReferencePack.IndividualAccount(refs,"tax_social",A.TransferPreparation.Payer(s).Iban)??""};
        }
        A.IndividualAccountOverride? update=null;
        var edited=EditLetter(t,kind,s,month,kind=="custom"||binding!=null||treasury,render,extra:draft=>{
            if(treasury&&draft.Account.Length>0&&(!A.TransferPreparation.ValidIban(draft.Account)||draft.Account==A.TransferPreparation.Payer(s).Iban))throw new InvalidDataException("راجع آيبان حساب الخزينة.");
            if(binding!=null){
                string value=A.TransferPreparation.NormalizeAccount(draft.Account);
                if(value.Length==0||value==binding.Original){update=new("","","","");return;}
                bool local=kind is "housing" or "water";
                if(local?value.Length!=15||!value.All(char.IsAsciiDigit):!A.TransferPreparation.ValidIban(value)||value.Substring(4,4)!=binding.Original.Substring(4,4)||value==A.TransferPreparation.Payer(s).Iban)throw new InvalidDataException("راجع حساب المستفيد ومصرفه.");
                
                update=binding with{Value=value};
            }
        });
        while(edited is {} draft){
            A.BackupSnapshot? saved=null;
            await Working(()=>{
                if(checkPdf)render!(draft);
                saved=store.SaveLetterTemplate(s,kind=="custom"?null:kind,draft,account:update);
            },kind=="custom"?"حُفظت المسودة ضمن النسخة الاحتياطية.":"حُفظ القالب ضمن النسخة الاحتياطية.",()=>{
                if(kind=="custom")selectedCustomBook=draft.Id;
                else if(saved!=null && page is (CurrentTransfers or DeferredTransfers) &&
                        transferMonthKey==(Path.GetDirectoryName(s.SourcePath),month))
                    _=LoadTransferMonth(Path.GetDirectoryName(saved.SourcePath)!,month,saved);
                ShowPage(page);
            });
            if(saved!=null || kind!="custom" || !IsVisible)return saved;
            // احتفظ بالمسودة للنسخ أو إعادة المحاولة دون تغيير النسخة التي بدأ منها التعديل.
            edited=EditLetter(draft,kind,s,month,true,render);
        }
        return null;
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
