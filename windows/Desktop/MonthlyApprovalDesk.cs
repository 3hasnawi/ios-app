using System.IO;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using A=SalaryDesktop.Core;

namespace AnbarPayroll.Desktop;

public partial class MainWindow
{
    static Button ApprovalBadge(bool approved,Action action){
        var button=ButtonFor(approved?"معتمدة":"اعتماد",action);
        var label=(StackPanel)button.Content;
        string brush=approved?"SystemFillColorSuccessBrush":"DeskDim";
        var seal=new System.Windows.Shapes.Path{
            Data=Geometry.Parse("M12,2 L14.4,3.6 17,3.5 18.3,5.8 20.7,7 21,9.6 22,12 21,14.4 20.7,17 18.3,18.2 17,20.5 14.4,20.4 12,22 9.6,20.4 7,20.5 5.7,18.2 3.3,17 3,14.4 2,12 3,9.6 3.3,7 5.7,5.8 7,3.5 9.6,3.6 Z M7.7,12 L10.6,15 16.4,9"),
            Stretch=Stretch.Uniform,Width=19,Height=19,StrokeThickness=1.6,StrokeLineJoin=PenLineJoin.Round,
            VerticalAlignment=VerticalAlignment.Center,Margin=new Thickness(0,0,6,0)};
        seal.SetResourceReference(System.Windows.Shapes.Shape.StrokeProperty,brush);
        button.SetResourceReference(ForegroundProperty,brush);
        label.Children.Insert(0,seal);
        button.VerticalAlignment=VerticalAlignment.Center;
        return button;
    }
    static void AddApprovalBadge(Grid metrics,Button button){
        var index=metrics.ColumnDefinitions.Count;
        metrics.ColumnDefinitions.Add(new(){Width=GridLength.Auto});
        Grid.SetColumn(button,index);metrics.Children.Add(button);
    }

    MonthlyApproval CaptureApproval(A.BackupSnapshot source,A.TransferSnapshot plan,ContractBatch? split,
        A.BankSummary bank,BookCoverage report,List<IndividualBook> branch){
        foreach(var entry in plan.Entries)A.TransferPreparation.RequireMatchingBank(entry.Account,entry.Title);
        if(!report.Complete)throw new InvalidDataException(string.Join("\n",report.Warnings
            .Concat(report.Rows.Where(x=>x.NeedsReview).Select(x=>$"{x.Title} · فرق {x.Difference} · {string.Join("، ",x.Notes)}"))
            .Append("أكمل ربط الجهات ومعاينة الكتب ثم أعد الفحص.")));
        A.TransferPreparation.RequireGroup(plan);
        if(split!=null)A.TransferPreparation.RequireGroup(split.Plan(true));

        var date=DateTimeOffset.UtcNow;
        var files=new List<ApprovalFile>();var warnings=report.Warnings.ToList();
        var titles=report.Rows.Where(r=>r.Current>0).SelectMany(r=>r.Books).ToHashSet();
        foreach(var group in new[]{A.TransferGroup.Rafidain,A.TransferGroup.OtherBanks}){
            if(!plan.Entries.Any(e=>e.Group==group))continue;
            string id=group==A.TransferGroup.Rafidain?"rafidain_group":"other_banks_group";
            string title=BookTitles[id];
            try{
                var data=A.GroupLetterPreparation.Prepare(plan,group,A.BankReconciliation.BaghdadDay(date));
                files.Add(new(title,"csv",data.Csv));
                files.Add(new(title,"pdf",A.GroupLetterPdf.Generate(data,Builtin(source,id).Style(),LetterFont(),Fonts().Bold,Logo())));
            }catch(Exception e){warnings.Add(title+" · "+e.Message);}
        }
        var all=branch;
        foreach(var book in all){
            var id=book.Id;
            var title=book.Template?.Title??(id=="split"?book.Title:BookTitles.GetValueOrDefault(id,""));
            if(!titles.Contains(title) || book.Entry!=null && !report.Rows.Any(x=>x.Key==book.Entry.Id && x.Current>0 && x.Books.Contains(title)))continue;
            try{
                byte[] pdf;
                if(book.Template!=null)pdf=A.TemplateLetterPdf.Custom(book.Template,source,plan.Month,DocumentFonts(),plan);
                else if(id.StartsWith("treasury_")){
                    var items=report.Rows.Where(r=>r.Current>0 && (r.Key==book.Entry?.Id || r.Key.StartsWith(id+"|"))).Select(r=>r.Title).ToHashSet();
                    if(!reviewedTreasury.TryGetValue(id,out var reviewed) || reviewed.Source!=source.SourcePath ||
                        reviewed.Month!=plan.Month || !items.SetEquals(reviewed.Items))
                        throw new InvalidDataException("افتح معاينة الكتاب لحفظ ملفه مع الاعتماد.");
                    pdf=reviewed.Pdf;
                }
                else{
                    var template=Builtin(source,id=="split"?(book.Entry?.Account==null?"rafidain_anbar":"ramadi"):id);
                    if(id=="split")template=template with{Body=DefaultBody(book.Entry?.Account==null?"rafidain_anbar":"ramadi")};
                    pdf=IndividualFiles(source,plan,split,false,id,book.Entry)(template.Style(),template.Account,true)["الكتاب.pdf"];
                }
                files.Add(new(title,"pdf",pdf));
            }catch(Exception e){warnings.Add(title+" · "+e.Message);}
        }
        if(warnings.Count>0)throw new InvalidDataException(string.Join("\n",warnings));
        if(Store.CashWarning(source,plan.Month) is {} warning)warnings.Add(warning);
        int period=A.MonthNames.SortKey(plan.Month);
        var tax=period>202611 && bank.FoodPayrollTotal is decimal gross?A.MobileTaxLedger.FromFood(period,gross):null;
        var categories=plan.Entries.ToDictionary(e=>e.Id,e=>System.Text.Json.JsonNamingPolicy.CamelCase.ConvertName(e.Group.ToString()));
        if(split!=null)foreach(var e in split.Plan(true).Entries)categories.TryAdd(e.Id,System.Text.Json.JsonNamingPolicy.CamelCase.ConvertName(e.Group.ToString()));
        return new(Guid.NewGuid(),period,plan.Month,date.ToUnixTimeSeconds(),null,report.Required,
            report.Rows.Select(r=>new ApprovalLine(r.Key,r.Title,r.Expected,r.Current,r.Deferred,[..r.Books],[..r.Notes],categories.GetValueOrDefault(r.Key,r.Books.Count==0?"unresolved":"anbar"))).ToArray(),
            [..warnings],plan.Payer,plan.PayerAccount,plan.Entries.Select(e=>new ApprovalEntry(e.Title,e.Beneficiary,e.Account,e.Amount,
            System.Text.Json.JsonNamingPolicy.CamelCase.ConvertName(e.Group.ToString()))).ToArray(),tax,[..files]);
    }

    static string ApprovalStamp(long stamp)=>DateTimeOffset.FromUnixTimeSeconds(stamp).ToOffset(TimeSpan.FromHours(3)).ToString("yyyy/MM/dd HH:mm");
    void ApprovedDesk(A.BackupSnapshot source,MonthlyApproval record){
        CanvasArea.Children.Clear();TransferActions.Children.Clear();TransferIcons.Children.Clear();
        var dock=new DockPanel();CanvasArea.Children.Add(dock);
        var top=Column();DockPanel.SetDock(top,Dock.Top);dock.Children.Add(top);
        decimal net=record.Required-record.Covered;
        var metrics=BatchMetrics(-1,("المطلوب حسب كشف البنك",Arabic.Money(record.Required)),("الموزّع على الكتب",Arabic.Money(record.Covered)),
            ("الفرق",net==0?"0":(net>0?"نقص ":"زيادة ")+Arabic.Money(Math.Abs(net))));
        if(record.CancelledAt==null)AddApprovalBadge(metrics,ApprovalBadge(true,()=>{
            if(!ConfirmForm("إلغاء اعتماد "+record.Month+"؟","إلغاء الاعتماد",Text("تعود الدفعة للمراجعة ويُعلّق قيد الأمانات الضريبية المرتبط بها.")))return;
            _=Working(()=>store.ChangeApproval(source,record,true),"أُلغي اعتماد الدفعة.",()=>ShowPage(CurrentTransfers));
        }));
        string?[] groups=[null,"rafidain","otherBanks","anbar","unresolved"];
        var picker=Choices(["كل المجموعات","الرافدين","الرشيد والمصارف الأخرى","فرع الانبار","جهات تحتاج مراجعة"]);
        picker.SelectedIndex=0;
        top.Children.Add(BatchToolbar(BatchField("المجموعة",picker),metrics,null,205,530,true));
        var lines=record.Rows;
        var table=GridViewWithAmounts([2,3,4,5], ("الجهة / البند","Title",1.5),("الكتاب","Book",1.5),("المطلوب","Expected",1),("الشاملة","Current",1),("المؤجلة","Deferred",1),("الفرق","Delta",1));
        table.IsReadOnly=true;
        table.SelectedValuePath="Line";
        var documents=record.Files.Where(f=>string.Equals(f.Ext,"pdf",StringComparison.OrdinalIgnoreCase) && f.Data is {Length:>0}).ToArray();
        ApprovalFile[] BooksForSelection(){
            if(table.SelectedValue is ApprovalLine line)return documents.Where(f=>line.Books.Contains(f.Title)).ToArray();
            var category=groups[Math.Max(0,picker.SelectedIndex)];
            if(category==null)return documents;
            var titles=lines.Where(r=>r.Category==category).SelectMany(r=>r.Books).ToHashSet();
            return documents.Where(f=>titles.Contains(f.Title)).ToArray();
        }
        void OpenCopy(ApprovalFile file)=>Guard(()=>{
            var viewer=new ReportWindow(file.Data,file.Title,exportLetter:true,editable:false){Owner=this};
            if(viewer.ShowDialog()==true)_=SaveFile(file.Title,"pdf",()=>file.Data);
        });
        void ChooseCopy(ApprovalFile[] choices,UIElement anchor){
            if(choices.Length==0)return;
            if(choices.Length==1){OpenCopy(choices[0]);return;}
            var menu=DeskOptionsButton.Menu(anchor);
            foreach(var file in choices)MenuAction(menu,file.Title,()=>OpenCopy(file));
            DeskOptionsButton.Open(menu);
        }
        var preview=ButtonFor("معاينة الكتاب",()=>{},FluentIcons.Eye);
        preview.Click+=(_,_)=>ChooseCopy(BooksForSelection(),preview);
        PrintPreviewShortcut.Enable(preview);
        ToolTipService.SetShowOnDisabled(preview,true);
        void UpdatePreview(){
            preview.IsEnabled=BooksForSelection().Length>0;
            preview.ToolTip=preview.IsEnabled?"فتح نسخة الكتاب المحفوظة عند الاعتماد":"لم تُحفظ نسخة PDF لهذا الاختيار عند الاعتماد";
        }
        table.SelectionChanged+=(_,_)=>UpdatePreview();
        GridEnter.OnSelectedRow<object>(table,_=>ChooseCopy(BooksForSelection(),table));
        table.MouseDoubleClick+=(_,e)=>{
            if(e.ChangedButton!=System.Windows.Input.MouseButton.Left || e.OriginalSource is not DependencyObject hit ||
                ItemsControl.ContainerFromElement(table,hit) is not DataGridRow row)return;
            table.SelectedItem=row.Item;
            e.Handled=true;ChooseCopy(BooksForSelection(),row);
        };
        void ShowRows(bool differences){
            var category=groups[Math.Max(0,picker.SelectedIndex)];
            table.ItemsSource=lines.Where(r=>(category==null || r.Category==category) && (!differences || r.Difference!=0)).Select(r=>new{Line=r,r.Title,Book=string.Join("، ",r.Books),Expected=Arabic.Money(r.Expected),
                Current=Arabic.Money(r.Current),Deferred=Arabic.Money(r.Deferred),Delta=r.Difference==0?"—":(r.Difference>0?"نقص ":"زيادة ")+Arabic.Money(Math.Abs(r.Difference))}).ToArray();
            UpdatePreview();
        }
        picker.SelectionChanged+=(_,_)=>ShowRows(false);
        if(net!=0||lines.Any(r=>r.Difference!=0)){
            var details=ButtonFor(net==0?"الإجمالي متوازن، لكن توجد فروقات بين الكتب · عرض التفاصيل":"يوجد فرق في توزيع المبالغ · عرض التفاصيل",()=>{picker.SelectedIndex=0;ShowRows(true);},FluentIcons.Alert);
            details.SetResourceReference(ForegroundProperty,"SystemFillColorCriticalBrush");top.Children.Add(details);
        }
        var files=OptionsButton(menu=>{
            foreach(var file in record.Files){
                MenuAction(menu,file.Title+" · "+file.Ext.ToUpperInvariant(),()=>{
                    if(string.Equals(file.Ext,"pdf",StringComparison.OrdinalIgnoreCase))OpenCopy(file);
                    else if(file.Ext=="csv")_=SaveFile(file.Title,"csv",()=>A.TransferPreparation.CheckSavedCsv(file.Data));
                });
            }
        });
        System.Windows.Automation.AutomationProperties.SetName(files,"الملفات المعتمدة");files.Content=Text("الملفات المعتمدة",14,true);
        files.IsEnabled=record.Files.Length>0;
        var actions=CommandRow(preview,files,ButtonFor("كل البنود",()=>ShowRows(false)),ButtonFor("حسابات الدفعة",()=>DeskMessage.Show(this,
            string.Join("\n",new[]{record.Payer+" · "+record.PayerAccount}.Concat(record.Entries.Select(e=>(e.Beneficiary??e.Title)+" · "+e.Account?.Branch+" · "+e.Account?.Iban+" · "+Arabic.Money(e.Amount)))),"حسابات الدفعة")));
        top.Children.Add(actions);
        if(record.CancelledAt==null && documents.Length==0)
            top.Children.Add(Text("لم تُحفظ نسخة PDF مع هذا الاعتماد. تفاصيل المبالغ متاحة في الجدول.",12));
        if(record.Warnings.Length>0)top.Children.Add(new Expander{Header="ملاحظات الاعتماد",Content=new ScrollViewer{MaxHeight=130,Content=Text(string.Join("\n",record.Warnings))}});
        top.Children.Add(Text(record.Month+" · اعتُمدت "+ApprovalStamp(record.ApprovedAt)+(record.CancelledAt is long end?" · أُلغي الاعتماد "+ApprovalStamp(end):""),12));
        dock.Children.Add(new SectionDivider());dock.Children.Add(table);ShowRows(false);
    }
}
