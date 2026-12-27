using System.IO;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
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
        var template=A.LetterTemplate.From(saved,BookTitles[id],DefaultBody(id));
        if(id=="treasury_guarantee" && saved.Template==null)
            template=template with{SignatureVerticalOffset=30,BodySpacing="compact",BodyKashida="medium",
                Footer="نسخة منه إلى\n• مديرية خزينة الأنبار للتفضل بالاطلاع وإعلامنا الاستلام ... مع التقدير.\n• شعبة المصروفات / شعبة الموازنة / شعبة الرواتب / إجراء اللازم والمتابعة.\n• الأرشيف."};
        return template;
    }
    A.LetterTemplate? EditLetter(A.LetterTemplate t,string kind,A.BackupSnapshot s,string month,bool account=false,Func<A.LetterTemplate,byte[]>? render=null,Action<A.LetterTemplate>? extra=null,A.GroupLetterSettings? committee=null,Window? owner=null,Action? relinkCommittee=null){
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
        var dialog=new LetterWindow(t,kind,s,account,Validate,render??Custom,month,committee){Owner=owner??this};
        if(dialog.ShowDialog()!=true)return null;
        if(dialog.UseBankCommittee)relinkCommittee?.Invoke();
        return dialog.Result;
    }
    Guid? selectedCustomBook;
    bool? showDraftCards;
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
        void FillOptions(ContextMenu menu,A.LetterTemplate t){
            menu.Items.Clear();
            table.SelectedItem=t;
            MenuAction(menu,"تعديل المسودة",()=>EditTransferTemplate(s,month,"custom",t));
            MenuAction(menu,"نسخ المسودة",()=>EditTransferTemplate(s,month,"custom",t with{Id=Guid.NewGuid(),Title=t.Title+" (نسخة)"}));
            MenuAction(menu,"حذف المسودة",()=>{
                if(Form("حذف المسودة",Text(t.Title)))_=Working(()=>store.SaveLetterTemplate(s,null,t,true),"حُذفت المسودة.",()=>ShowPage(CustomBooks),kind:ActivityKind.Execute);
            });
        }
        menu.Opened+=(_,_)=>{
            if(menu.PlacementTarget is DataGridRow {Item:A.LetterTemplate t})FillOptions(menu,t);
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
        if(custom.Count==0){
            results.Children.Add(card);
        }else{
            var views=new Grid();
            views.Children.Add(card);
            var tiles=new ListBox{
                Background=System.Windows.Media.Brushes.Transparent,BorderThickness=new Thickness(0),
                ItemTemplate=(DataTemplate)FindResource("DraftTile"),
                ItemContainerStyle=(Style)FindResource("DraftCard"),
                ItemsPanel=(ItemsPanelTemplate)FindResource("DraftLayout"),
                HorizontalContentAlignment=HorizontalAlignment.Stretch
            };
            ScrollViewer.SetHorizontalScrollBarVisibility(tiles,ScrollBarVisibility.Disabled);
            ScrollViewer.SetVerticalScrollBarVisibility(tiles,ScrollBarVisibility.Auto);
            views.Children.Add(tiles);
            var options=new ContextMenu();
            void Select(A.LetterTemplate book){tiles.SelectedItem=table.SelectedItem=book;}
            tiles.SelectionChanged+=(_,_)=>{
                if(tiles.SelectedItem is A.LetterTemplate book)table.SelectedItem=book;
            };
            tiles.ContextMenu=options;
            tiles.ContextMenuOpening+=(_,e)=>{
                var item=e.CursorLeft<0?tiles.SelectedItem:
                    e.OriginalSource is DependencyObject hit && ItemsControl.ContainerFromElement(tiles,hit) is ListBoxItem row?row.Content:null;
                if(item is not A.LetterTemplate book){e.Handled=true;return;}
                Select(book);FillOptions(options,book);
                FieldCopy.AddCellAction(options,book.Title,tiles);
            };
            tiles.AddHandler(Button.ClickEvent,new RoutedEventHandler((_,e)=>{
                if(e.OriginalSource is not Button {DataContext:A.LetterTemplate book} button)return;
                Select(book);
                if(button is DeskOptionsButton){
                    var popup=new ContextMenu{PlacementTarget=button,Placement=System.Windows.Controls.Primitives.PlacementMode.Bottom};
                    FillOptions(popup,book);DeskOptionsButton.Open(popup,button);
                }else _=Preview(book);
                e.Handled=true;
            }));
            tiles.MouseDoubleClick+=(_,e)=>{
                if(e.ChangedButton!=MouseButton.Left || e.OriginalSource is not DependencyObject hit)return;
                for(var node=hit;node!=null && node!=tiles;node=ElementTree.Parent(node)){
                    if(node is Button)return;
                    if(node is ListBoxItem {Content:A.LetterTemplate book}){
                        e.Handled=true;Select(book);_=Preview(book);break;
                    }
                }
            };
            tiles.PreviewKeyDown+=(_,e)=>{
                if(tiles.SelectedItem is not A.LetterTemplate book)return;
                if(e.Key==Key.Enter && Keyboard.FocusedElement is ListBoxItem){
                    e.Handled=true;_=Preview(book);
                }else if(e.Key==Key.C && Keyboard.Modifiers==ModifierKeys.Control){
                    e.Handled=true;Guard(()=>Clipboard.SetText(book.Title));
                }
            };
            PrintPreviewShortcut.Enable(tiles,"معاينة المسودة المحددة",()=>{
                if(tiles.SelectedItem is A.LetterTemplate book)_=Preview(book);
            },()=>tiles.SelectedItem is A.LetterTemplate);
            // يبقى الجدول الافتراضي للمكتبات الكبيرة لتجنّب إنشاء كل البطاقات عند فتح القسم.
            bool cards=showDraftCards??custom.Count<=60;
            var switcher=new Button{Margin=new Thickness(3),HorizontalContentAlignment=HorizontalAlignment.Center};
            switcher.Click+=(_,_)=>{cards=!cards;showDraftCards=cards;ShowView();};
            void ShowView(){
                card.Visibility=cards?Visibility.Collapsed:Visibility.Visible;
                tiles.Visibility=cards?Visibility.Visible:Visibility.Collapsed;
                switcher.Content=cards?"عرض القائمة":"عرض البطاقات";
                System.Windows.Automation.AutomationProperties.SetName(switcher,(string)switcher.Content);
                if(!cards){table.ScrollIntoView(table.SelectedItem);return;}
                var selected=table.SelectedItem;
                tiles.ItemsSource=custom;
                tiles.SelectedItem=selected;
                tiles.ScrollIntoView(selected);
            }
            tiles.SizeChanged+=(_,_)=>{
                double width=Math.Max(1,tiles.ActualWidth-SystemParameters.VerticalScrollBarWidth-4);
                var style=new Style(typeof(ListBoxItem),(Style)FindResource("DraftCard"));
                style.Setters.Add(new Setter(WidthProperty,Math.Max(1,Math.Floor(width/Math.Max(1,Math.Floor(width/282)))-12)));
                tiles.ItemContainerStyle=style;
            };
            TransferActions.Children.Add(switcher);
            ShowView();results.Children.Add(views);
        }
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
        bool useBankCommittee=false;
        var edited=EditLetter(t,kind,s,month,kind=="custom"||binding!=null||treasury,render,extra:draft=>{
            if(treasury&&draft.Account.Length>0&&(!A.TransferPreparation.ValidIban(draft.Account)||draft.Account==A.TransferPreparation.Payer(s).Iban))throw new InvalidDataException("راجع آيبان حساب الخزينة.");
            if(binding!=null){
                string value=A.TransferPreparation.NormalizeAccount(draft.Account);
                if(value.Length==0||value==binding.Original){update=new("","","","");return;}
                bool local=kind is "housing" or "water";
                if(local?value.Length!=15||!value.All(char.IsAsciiDigit):!A.TransferPreparation.ValidIban(value)||value.Substring(4,4)!=binding.Original.Substring(4,4)||value==A.TransferPreparation.Payer(s).Iban)throw new InvalidDataException("راجع حساب المستفيد ومصرفه.");
                
                update=binding with{Value=value};
            }
        },relinkCommittee:()=>useBankCommittee=true);
        while(edited is {} draft){
            A.BackupSnapshot? saved=null;
            await Working(()=>{
                if(checkPdf)render!(draft);
                saved=store.SaveLetterTemplate(s,kind=="custom"?null:kind,draft,account:update,useBankCommittee:useBankCommittee);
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
