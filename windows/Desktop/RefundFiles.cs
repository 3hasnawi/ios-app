using System.IO;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Automation;
using A=SalaryDesktop.Core;

namespace AnbarPayroll.Desktop;

public partial class MainWindow
{
    async Task OpenRefundEditor(A.BackupSnapshot source,string month,RefundBatch? editing,bool latestDraft=false,bool hasHistory=true)
    {
        A.BackupSnapshot? payroll=null;
        await Working(()=>{
            var revision=store.Active;
            if(latestDraft)editing=store.Refunds(draftOnly:true).SingleOrDefault();
            else if(revision!=Path.GetDirectoryName(source.SourcePath))throw new IOException("تغيّرت النسخة. أعد فتح الدفعة.");
            if(editing?.ArchiveId=="draft" && editing.People.FirstOrDefault() is {} first)month=first.Month;
            payroll=store.RefundPayroll(month);
            if(Path.GetDirectoryName(payroll.SourcePath)!=revision)throw new IOException("تغيّرت النسخة. أعد فتح الدفعة.");
        },"",()=>RefundDesk(payroll!,month,editing,hasHistory),kind:ActivityKind.Execute);
    }

    static A.GroupLetterSettings RefundCommittee(A.BackupSnapshot source,bool raf)=>
        RefundDefaults(source,A.GroupLetterSettingsReader.Read(source,raf?A.TransferGroup.Rafidain:A.TransferGroup.OtherBanks));
    static A.GroupLetterSettings RefundDefaults(A.BackupSnapshot source,A.GroupLetterSettings style)=>
        A.GroupLetterSettingsReader.BankCommittee(source)?.Apply(style)??style;

    static A.GroupLetterSettings RefundStyle(RefundBatch batch,bool raf,A.BackupSnapshot source)
    {
        var header=Store.RefundHeading(null);
        var baseline=new A.GroupLetterSettings(header,"١‏/٢٢/ح/","","","",RefundBatch.Copies,null,null,0,null);
        if(batch.Original?["letters"]?[raf?"rafidain":"otherBanks"]!=null){
            var saved=batch.LetterStyle(raf,baseline);
            return batch.ArchiveId is null or "draft" ? batch.ForRefundEdit(raf,saved,RefundCommittee(source,raf)) : saved;
        }
        var fallback=RefundCommittee(source,raf);
        return fallback with{Header=Store.RefundHeading(fallback.Header),Footer=RefundBatch.Copies,
            Template=fallback.Template is {} t?t with{Recipient="مصرف الرافدين / فرع الأنبار"}:null,BodyTemplate=null};
    }

    void RefundHistory(A.BackupSnapshot source,string month,IReadOnlyList<RefundBatch> history)
    {
        CanvasArea.Children.Clear();SetSectionTitle(RefundTransfers);
        subpageBack=null;UpdateBackButton();
        TransferActions.Children.Clear();
        AddBatchAction(TransferActions,ButtonFor("دفعة جديدة",()=>_=OpenRefundEditor(source,month,null,latestDraft:true),FluentIcons.Add,true));
        var list=new StackPanel();
        foreach(var period in history.OrderByDescending(b=>b.Date).GroupBy(b=>(b.Date.Year,b.Date.Month))){
            list.Children.Add(Text(period.First().Date.ToString("MMMM yyyy",System.Globalization.CultureInfo.GetCultureInfo("ar-IQ")),16,true));
            foreach(var entry in period){
                var label=entry.Date.ToString("yyyy/MM/dd")+"    "+entry.Source+"    "+entry.People.Count+" منتسب    "+Arabic.Money(entry.People.Sum(p=>(decimal)p.Amount))+" د.ع";
                var open=ButtonFor(label,()=>RefundFiles(source,month,entry,history));
                AutomationProperties.SetAutomationId(open,"RefundBatch-"+entry.Id);
                open.HorizontalAlignment=HorizontalAlignment.Stretch;
                open.HorizontalContentAlignment=HorizontalAlignment.Left;
                list.Children.Add(open);
            }
        }
        CanvasArea.Children.Add(new ScrollViewer{Content=list,VerticalScrollBarVisibility=ScrollBarVisibility.Auto});
    }

    void RefundFiles(A.BackupSnapshot source,string month,RefundBatch batch,IReadOnlyList<RefundBatch>? saved=null,bool showLetters=false)
    {
        CanvasArea.Children.Clear();SetSectionTitle(RefundTransfers);
        subpageBack=null;UpdateBackButton();
        saved=(saved??store.Refunds().Where(b=>b.ArchiveId!="draft").ToArray()).OrderByDescending(b=>b.Date).ToArray();
        SetSubpageBack(()=>RefundHistory(source,month,saved));
        var picker=Choices(saved.Select(b=>string.Join(" · ",new[]{b.Date.ToString("yyyy/MM/dd"),b.Source,Arabic.Money(b.People.Sum(p=>(decimal)p.Amount))}.Where(v=>!string.IsNullOrWhiteSpace(v)))));
        picker.SelectedIndex=Array.FindIndex(saved.ToArray(),b=>b.Id==batch.Id);
        picker.SelectionChanged+=(_,_)=>{if(picker.SelectedIndex>=0)RefundFiles(source,month,saved[picker.SelectedIndex],saved);};
        var actions=TransferActions;actions.Children.Clear();
        AddBatchAction(actions,ButtonFor("دفعة جديدة",()=>_=OpenRefundEditor(source,month,null,latestDraft:true),FluentIcons.Add,true));
        AddBatchAction(actions,OptionsButton(menu=>{
            MenuAction(menu,"تعديل الدفعة",()=>_=OpenRefundEditor(source,month,batch));
            MenuAction(menu,"حذف الدفعة",()=>{
                if(Form("حذف الدفعة المحفوظة",Text(batch.Source+"　·　"+batch.Date)))
                    _=Working(()=>store.SaveRefund(batch,Path.GetDirectoryName(source.SourcePath),true),"حُذفت الدفعة.",()=>ShowPage(RefundTransfers),"delete",ActivityKind.Execute);
            });
        }));
        CanvasArea.Children.Add(RefundDocumentPanel(batch,source,month,picker,actions,this,showLetters,saved));
    }

    async Task PreviewRefundLetter(FrameworkElement anchor,A.BackupSnapshot source,string month,RefundBatch batch,bool raf,string name,IReadOnlyList<RefundBatch> history){
        try{
            var origin=generation;
            byte[]? savedPdf=null;
            while(!busy && origin==generation){
                var recipients=batch.Groups().Where(g=>(g.Code=="RAFB")==raf).ToList();
                var style=RefundStyle(batch,raf,source);
                byte[] Render(A.LetterTemplate draft){
                    RefundBatch.ValidateRefundTemplate(draft);
                    return batch.Letter(recipients,draft.Style(),DocumentFonts());
                }
                var pdf=savedPdf??await Task.Run(()=>batch.Letter(recipients,style,DocumentFonts()));
                if(!anchor.IsLoaded || busy || origin!=generation)return;
                var preview=new ReportWindow(pdf,name,editable:true,editCaption:"تعديل القالب"){Owner=Window.GetWindow(anchor)};
                preview.ShowDialog();
                if(!preview.EditRequested)return;
                var committee=RefundCommittee(source,raf);
                var form=RefundBatch.RefundEditor(batch.ForRefundEdit(raf,style,committee));
                var edited=EditLetter(form,"refund",source,month,render:Render,committee:committee);
                if(edited==null)continue;
                bool reopen=false;
                await Working(()=>{
                    savedPdf=Render(edited);
                    var (revision,updated)=store.SaveRefundTemplate(batch,Path.GetDirectoryName(source.SourcePath),raf,edited);
                    source=source with{SourcePath=Path.Combine(revision,Path.GetFileName(source.SourcePath)),
                        SourceDigest=File.ReadAllText(Path.Combine(revision,"archive.sha256"))};
                    batch=updated;
                    history=history.Select(b=>b.ArchiveId==batch.ArchiveId?batch:b).ToArray();
                },"حُفظ قالب كتاب الإعادة لهذه الدفعة.",()=>{
                    reopen=true;
                });
                if(!reopen)return;
                if(origin!=generation)return;
                RefundFiles(source,month,batch,history,showLetters:true);
                anchor=CanvasArea;
            }
        }catch(Exception ex){Error(ex);}
    }

    Grid RefundDocumentPanel(RefundBatch batch,A.BackupSnapshot source,string month,ComboBox picker,Panel actions,Window owner,bool showLetters,IReadOnlyList<RefundBatch> history)
    {
        var layout=new Grid();
        layout.ColumnDefinitions.Add(new(){Width=new GridLength(2,GridUnitType.Star)});
        layout.ColumnDefinitions.Add(new(){Width=new GridLength(3,GridUnitType.Star)});
        layout.RowDefinitions.Add(new(){Height=GridLength.Auto});
        layout.RowDefinitions.Add(new(){Height=new GridLength(1,GridUnitType.Star)});

        var files=new Dictionary<string,Func<DateOnly,byte[]>>();
        byte[] AllFiles(){
            var day=A.BankReconciliation.BaghdadDay(DateTimeOffset.UtcNow);
            return Package(files.ToDictionary(x=>x.Key,x=>x.Value(day)));
        }
        var exportAll=ButtonFor("تصدير جميع الملفات",()=>_=SaveFile("إعادة مبالغ "+batch.Date.ToString("yyyy-MM-dd"),"zip",
            AllFiles,owner:owner),FluentIcons.Save);

        var summary=BatchMetrics(("مبلغ الدفعة",Arabic.Money(batch.People.Sum(p=>(decimal)p.Amount))),
            ("عدد المنتسبين",Arabic.Money(batch.People.Count)),
            ("المصارف",Arabic.Money(batch.People.Select(p=>A.TransferPreparation.NormalizeAccount(p.Iban)).Where(A.TransferPreparation.ValidIban).Select(iban=>iban.Substring(4,4)).Distinct().Count())));
        var toolbar=Column(BatchToolbar(BatchField("الدفعات المحفوظة",picker),summary,null,180,265),new SectionDivider());
        Grid.SetColumnSpan(toolbar,2);
        layout.Children.Add(toolbar);

        var tabs=new TabControl();
        Grid.SetRow(tabs,1);Grid.SetColumnSpan(tabs,2);layout.Children.Add(tabs);
        var bankTable=GridViewWithAmounts([3],("المصرف","Name",2),("SWIFT","Bic",1.2),("عدد المنتسبين","Count",1),("المبلغ","Value",1.1));
        bankTable.Columns[3].SortMemberPath="Amount";
        tabs.Items.Add(new TabItem{Header="مصارف الدفعة",Content=bankTable});
        var sections=new Grid();
        // Bound the two letter rows without resizing the grid from its own SizeChanged event.
        sections.RowDefinitions.Add(new(){Height=new GridLength(1,GridUnitType.Star),MaxHeight=146});
        sections.RowDefinitions.Add(new(){Height=new GridLength(1,GridUnitType.Star)});
        var documents=new DockPanel();
        DockPanel.SetDock(exportAll,Dock.Top);documents.Children.Add(exportAll);documents.Children.Add(sections);


        StackPanel Section(int rowIndex,string title){
            var body=new StackPanel();
            var content=new DockPanel();
            var heading=Text(title,16,true);DockPanel.SetDock(heading,Dock.Top);
            content.Children.Add(heading);
            content.Children.Add(new ScrollViewer{Content=body,VerticalScrollBarVisibility=ScrollBarVisibility.Auto,
                HorizontalScrollBarVisibility=ScrollBarVisibility.Disabled});
            var card=Box(content);card.Padding=new Thickness(10,6,10,6);
            AutomationProperties.SetName(card,title);
            Grid.SetRow(card,rowIndex);sections.Children.Add(card);
            return body;
        }
        var letters=Section(0,"كتب الدفعة");
        var banks=Section(1,"ملفات المصارف · CSV");
        Button Icon(Button button,string glyph,string label){
            SetButtonIcon(button,glyph,34);
            button.ToolTip=label;AutomationProperties.SetName(button,label);
            return button;
        }
        void AddRow(StackPanel list,string title,string? detail,Button button){
            if(list==letters){
                button.Width=double.NaN;button.HorizontalAlignment=HorizontalAlignment.Stretch;
                button.Content=title;list.Children.Add(button);return;
            }
            var line=new DockPanel();
            DockPanel.SetDock(button,Dock.Right);line.Children.Add(button);
            var labels=Column(Text(title,15,true));labels.VerticalAlignment=VerticalAlignment.Center;
            if(detail!=null)labels.Children.Add(Text(detail,13));
            line.Children.Add(labels);
            var row=new Border{Child=line,BorderThickness=new Thickness(0,0,0,1),Padding=new Thickness(1,3,1,3)};
            row.SetResourceReference(Border.BorderBrushProperty,"DeskLine");list.Children.Add(row);
        }
        Button Preview(string name,Func<byte[]> create,Func<byte[]>? excel=null){
            files.Add(name+".pdf",_=>create());
            return Icon(PreviewButton(name,()=>Task.Run(create),caption:"معاينة "+name,excel:excel),FluentIcons.Eye,"معاينة "+name);
        }

        var search=new TextBox{Width=180,ToolTip="بحث بالاسم أو الآيبان داخل العرض فقط. يشمل الكشف كامل الدفعة."};
        AutomationProperties.SetName(search,"بحث بالاسم أو الآيبان");
        var rosterActions=Bar(Text("بحث",14,true),search);
        var roster=new DockPanel{Margin=new Thickness(4,12,4,4)};
        var bankSummary=GridViewWithAmounts([3],("المصرف","Name",2),("SWIFT","Bic",1.2),("عدد المنتسبين","Count",1),("المبلغ","Value",1.1));
        bankSummary.Columns[3].SortMemberPath="Amount";
        var overview=new Grid();
        overview.RowDefinitions.Add(new(){Height=new GridLength(2,GridUnitType.Star)});
        overview.RowDefinitions.Add(new(){Height=new GridLength(3,GridUnitType.Star)});
        overview.Children.Add(bankSummary);
        Grid.SetRow(roster,1);overview.Children.Add(roster);
        tabs.Items.Add(new TabItem{Header="الكشف",Content=overview});
        tabs.Items.Add(new TabItem{Header="الكتب وملفات CSV",Content=documents});
        if(showLetters)tabs.SelectedIndex=tabs.Items.Count-1;
        DockPanel.SetDock(rosterActions,Dock.Top);
        roster.Children.Add(rosterActions);
        var table=GridViewWithAmounts([1], ("اسم المنتسب","Name",1.4),("المبلغ","Value",.85),("المصرف","Bank",1.55),("آيبان المنتسب","Iban",1.7));
        AutomationProperties.SetName(table,"منتسبو الدفعة");
        table.Columns[1].SortMemberPath="Amount";
        roster.Children.Add(table);

        void Roster(IEnumerable<RefundPayee> people){
            var rows=people.Select(p=>new{p.Name,p.Bank,p.Amount,p.Iban,Value=Arabic.Money(p.Amount),
                Search=A.PayrollAnalysis.Normalize(p.Name+" "+p.Iban)}).ToArray();
            table.ItemsSource=rows;
            search.TextChanged+=(_,_)=>{
                var term=A.PayrollAnalysis.Normalize(search.Text);
                table.ItemsSource=term.Length==0?rows:rows.Where(r=>r.Search.Contains(term,StringComparison.OrdinalIgnoreCase)).ToArray();
            };
        }
        List<RefundBank> groups;
        try{groups=batch.Groups();}
        catch(InvalidDataException ex){
            exportAll.IsEnabled=false;tabs.SelectedIndex=1;rosterActions.Children.Add(Text(ex.Message,14));
            letters.Children.Add(Text(ex.Message,14));
            banks.Children.Add(Text("راجع بيانات الدفعة من خيار التعديل.",14));
            overview.RowDefinitions[0].Height=new GridLength(0);Roster(batch.People);
            return layout;
        }
        bankTable.ItemsSource=groups.Select(g=>new{g.Name,g.Bic,Count=g.People.Count,Amount=g.Total,Value=Arabic.Money(g.Total)}).ToArray();
        bankSummary.ItemsSource=bankTable.ItemsSource;
        Roster(groups.SelectMany(g=>g.People.Select(p=>p with{Bank=g.Name})));
        foreach(var set in groups.GroupBy(g=>g.Code=="RAFB").OrderByDescending(g=>g.Key)){
            var recipients=set.ToList();bool raf=set.Key;
            var fileName="كتاب إعادة مبالغ - "+(raf?"الرافدين":"الرشيد والمصارف الأخرى");
            var title=raf?"كتاب الرافدين":recipients.Count==1?"كتاب "+recipients[0].Name:"كتاب الرشيد والمصارف الأخرى";
            files.Add(fileName+".pdf",_=>batch.Letter(recipients,RefundStyle(batch,raf,source),DocumentFonts()));
            var open=ButtonFor(title,()=>{},FluentIcons.Eye);
            open.Click+=async (_,_)=>{
                open.IsEnabled=false;
                try{await PreviewRefundLetter(open,source,month,batch,raf,fileName,history);}
                finally{open.IsEnabled=true;}
            };
            Icon(open,FluentIcons.Eye,"معاينة "+fileName);
            PrintPreviewShortcut.Enable(open,title);
            AddRow(letters,title,null,open);
        }
        foreach(var bank in groups){
            var fileName="إعادة مبالغ - "+bank.Code;
            byte[] Create(DateOnly day)=>batch.Csv(bank,day);
            files.Add(fileName+".csv",Create);
            var export=ButtonFor("تصدير CSV",()=>_=SaveFile(fileName,"csv",()=>Create(A.BankReconciliation.BaghdadDay(DateTimeOffset.UtcNow)),owner:owner));
            AddRow(banks,bank.Name,Arabic.Money(bank.Total)+"　·　"+Arabic.Money(bank.People.Count)+" منتسب",
                Icon(export,FluentIcons.Save,"تصدير CSV · "+bank.Name+" ("+bank.Code+")"));
        }
        const string rosterName="قائمة منتسبي إعادة المبالغ";
        var sheet=batch.ListSheet(batch.Payer,groups);
        rosterActions.Children.Add(Preview(rosterName,()=>A.ReportPdf.Generate([sheet],Fonts(),DateTime.Now),Excel));
        byte[] Excel()=>A.XlsxReport.Generate(sheet);
        files.Add(rosterName+".xlsx",_=>Excel());
        rosterActions.Children.Add(Icon(ButtonFor("تصدير Excel",()=>_=SaveFile(rosterName,"xlsx",Excel,owner:owner)),FluentIcons.Document,"تصدير قائمة المنتسبين إلى Excel"));
        return layout;
    }
}
