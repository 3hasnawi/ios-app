using System.IO;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Automation;
using A=SalaryDesktop.Core;

namespace AnbarPayroll.Desktop;

public partial class MainWindow
{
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

    sealed record PayeeLine(RefundPayee Person,string Bank)
    {
        public string Name=>Person.Name;
        public string Details=>string.Join(" · ",new[]{Person.Month,Person.Iban,Person.Bic}.Where(x=>x.Length>0));
        public string Value=>Arabic.Money(Person.Amount);
        public string Copy=>Name+" · "+Details;
        public string Search {get;}=Arabic.Match(Person.Name+" "+Person.Iban+" "+Person.Month+" "+Person.Bic+" "+Bank);
    }

    void RefundDetails(RefundView view,int tab=0)
    {
        var window=view.Window;var batch=view.Batch;
        var source=view.Source;
        var available=RefundMonths(source);
        var draft=view.Draft;
        var total=batch.People.Sum(p=>(decimal)p.Amount);
        var root=new DockPanel{Margin=new Thickness(14,4,14,14)};
        void Top(UIElement child){DockPanel.SetDock(child,Dock.Top);root.Children.Add(child);}
        void Safe(Action run){
            try{run();}catch(Exception e){DeskMessage.Show(window,e.Message,"إعادة المبالغ");}
        }
        window.Title=(draft?"مسودة الإعادة":"دفعة الإعادة")+" · "+batch.Date.ToString("yyyy/MM/dd");
        var bar=new StackPanel{Orientation=Orientation.Horizontal,Margin=new Thickness(0,0,0,6)};
        var saved=view.History.Where(r=>!r.Draft).ToArray();
        if(!draft){
            var picker=Choices(saved.Select(r=>r.Batch.Date.ToString("yyyy/MM/dd")+" · "+r.Source+" · "+r.Amount));
            picker.Width=305;picker.VerticalAlignment=VerticalAlignment.Center;
            AutomationProperties.SetName(picker,"الدفعات المحفوظة");
            picker.SelectedIndex=Array.FindIndex(saved,r=>r.Batch.ArchiveId==batch.ArchiveId);
            picker.SelectionChanged+=(_,_)=>{
                if(picker.SelectedIndex<0 || view.Writing)return;
                view.Batch=saved[picker.SelectedIndex].Batch;
                view.Month=RefundMonth(view.Batch,available);
                RefundDetails(view);
            };
            bar.Children.Add(picker);
        }else if(available.Length>0){
            bar.Children.Add(Text("شهر رواتب الإضافة  ",14,true));
            var months=Choices(available.Append(view.Month).Where(m=>m.Length>0).Distinct());
            months.SelectedItem=view.Month;
            months.Width=185;months.IsEnabled=batch.People.Count==0;
            months.ToolTip="تُضاف أسماء المسودة من شهر رواتب واحد.";
            AutomationProperties.SetName(months,"شهر رواتب الإضافة");
            months.SelectionChanged+=(_,_)=>{if(months.SelectedItem is string m)view.Month=m;};
            bar.Children.Add(months);
        }
        void Edit(){
            string title=draft?"بيانات المسودة":"تعديل الدفعة";
            if(RefundMetadata(window,batch,title) is {} update)_=ChangeRefund(view,update,tab);
        }
        void Delete(){
            var title=draft?"حذف المسودة":"حذف الدفعة";
            if(ConfirmFormFor(window,title,"حذف",Text(batch.Source+" · "+batch.Date.ToString("yyyy/MM/dd")),
                Text(batch.People.Count+" مستفيد · "+Arabic.Money(total)+" د.ع")))_=ChangeRefund(view,batch,remove:true);
        }
        bar.Children.Add(ButtonFor(draft?"بيانات المسودة":"تعديل الدفعة",()=>Safe(Edit),FluentIcons.Edit));
        var delete=ButtonFor(draft?"حذف المسودة":"حذف الدفعة",()=>Safe(Delete),FluentIcons.Delete);
        delete.SetResourceReference(Control.ForegroundProperty,"DeskAlertInk");bar.Children.Add(delete);
        var close=ButtonFor("إغلاق",window.Close,FluentIcons.Dismiss);
        var header=new DockPanel();
        DockPanel.SetDock(close,Dock.Right);header.Children.Add(close);header.Children.Add(bar);Top(header);

        List<RefundBank> groups=[];
        string warning="";
        if(batch.People.Count>0)try{groups=batch.Groups();}
        catch(InvalidDataException e){warning=e.Message;}
        var details=new DockPanel();
        var arrow=Glyph(FluentIcons.ArrowUndo);arrow.FontSize=30;
        arrow.Margin=new Thickness(0,0,14,0);arrow.SetResourceReference(Control.ForegroundProperty,"DeskCardInkTeal");
        details.Children.Add(arrow);
        var amount=Text(Arabic.Money(total)+" د.ع",22,true);amount.SetResourceReference(TextBlock.ForegroundProperty,"DeskAmountText");
        AutomationProperties.SetAutomationId(amount,"RefundTotal");
        var counts=Text(batch.People.Count+" منتسب  ·  "+groups.Count+" مصرف",14);
        counts.SetResourceReference(TextBlock.ForegroundProperty,"DeskDim");
        var stats=Column(amount,counts);stats.VerticalAlignment=VerticalAlignment.Center;
        stats.Margin=new Thickness(12,0,0,0);DockPanel.SetDock(stats,Dock.Right);
        details.Children.Add(stats);
        var name=Text(string.IsNullOrWhiteSpace(batch.Source)?batch.Payer:batch.Source,17,true);
        name.TextWrapping=TextWrapping.NoWrap;name.TextTrimming=TextTrimming.CharacterEllipsis;
        var identity=Column(name);identity.VerticalAlignment=VerticalAlignment.Center;
        identity.ToolTip=string.Join("\n",batch.Source,batch.Payer,batch.Account);
        if(batch.Source.Length>0 && batch.Payer!=batch.Source){
            var payer=Text(batch.Payer,14);payer.TextWrapping=TextWrapping.NoWrap;
            payer.TextTrimming=TextTrimming.CharacterEllipsis;payer.SetResourceReference(TextBlock.ForegroundProperty,"DeskDim");
            identity.Children.Add(payer);
        }
        var iban=new TextBox{Text=batch.Account,IsReadOnly=true,FlowDirection=FlowDirection.LeftToRight,BorderThickness=new Thickness(0),
            FontFamily=new System.Windows.Media.FontFamily("Consolas"),Padding=new Thickness(0),MinHeight=0,
            HorizontalAlignment=HorizontalAlignment.Left,Background=System.Windows.Media.Brushes.Transparent};
        AutomationProperties.SetName(iban,"آيبان الدافع");identity.Children.Add(iban);details.Children.Add(identity);
        var summary=Box(details,"DeskSoft");summary.CornerRadius=new CornerRadius(16);summary.Padding=new Thickness(14,10,14,10);
        Top(summary);
        var tabs=new TabControl{Margin=new Thickness(0,5,0,0)};
        tabs.SetResourceReference(Control.TemplateProperty,"ProfileTabs");
        root.Children.Add(tabs);
        var actions=new StackPanel{Orientation=Orientation.Horizontal};
        var add=ButtonFor("إضافة منتسب",()=>_=AddRefundPerson(view),FluentIcons.Add);
        add.IsEnabled=available.Length>0;
        actions.Children.Add(add);
        if(draft && batch.People.Count>0){
            var finish=ButtonFor("حفظ وفتح ملفات الدفعة",()=>_=ChangeRefund(view,batch,2,finish:true),FluentIcons.Save,true);
            finish.IsEnabled=groups.Count>0;actions.Children.Add(finish);
        }
        if(!draft && !view.History.Any(e=>e.Draft)){
            actions.Children.Add(ButtonFor("مسودة جديدة",()=>Safe(()=>{
                var pay=A.TransferPreparation.Payer(source);
                var initial=new RefundBatch(Guid.NewGuid().ToString().ToUpperInvariant(),"",
                    A.BankReconciliation.BaghdadDay(DateTimeOffset.UtcNow),pay.Name,pay.Iban,[],ArchiveId:"draft");
                if(RefundMetadata(window,initial,"مسودة جديدة") is {} changed){
                    view.Changed=false;window.Close();_=StartRefundDraft(source,changed);
                }
            }),FluentIcons.Add));
        }
        if(warning.Length>0){
            var note=Text(warning,14,true);note.SetResourceReference(TextBlock.ForegroundProperty,"DeskAlertInk");
            note.Margin=new Thickness(8,4,8,4);DockPanel.SetDock(note,Dock.Top);root.Children.Insert(root.Children.Count-1,note);
        }
        // Grids created on an inactive tab can retain their minimum column widths when first shown.
        static void FitColumns(DataGrid grid,double fixedTail,params double[] weights){
            void Fit(){
                if(!grid.IsVisible || grid.ActualWidth<=0)return;
                double unit=Math.Max(0,grid.ActualWidth-fixedTail-18)/weights.Sum();
                for(int i=0;i<weights.Length;i++){
                    double width=Math.Max(grid.Columns[i].MinWidth,Math.Floor(unit*weights[i]));
                    if(grid.Columns[i].Width.Value!=width)grid.Columns[i].Width=new DataGridLength(width);
                }
            }
            grid.SizeChanged+=(_,_)=>Fit();
            grid.IsVisibleChanged+=(_,_)=>Fit();
            grid.Loaded+=(_,_)=>Fit();
        }
        static void WrapBank(DataGrid grid,int index){
            var column=(DataGridTextColumn)grid.Columns[index];
            var style=new Style(typeof(TextBlock),column.ElementStyle);
            style.Setters.Add(new Setter(TextBlock.TextWrappingProperty,TextWrapping.Wrap));
            style.Setters.Add(new Setter(MarginProperty,new Thickness(7,3,7,3)));
            column.ElementStyle=style;
            grid.RowHeight=double.NaN;
        }
        FrameworkElement Banks(){
            var panel=new DockPanel();
            var table=GridViewWithAmounts([3],("المصرف","Name",2),("SWIFT","Bic",1.2),("عدد المنتسبين","Count",1),("المبلغ بالدينار","Value",1.1));
            WrapBank(table,0);table.MinRowHeight=33;
            table.Columns[3].SortMemberPath="Amount";
            FitColumns(table,0,2,1.2,1,1.1);
            table.ItemsSource=groups.Select(g=>new{g.Name,g.Bic,Count=g.People.Count,Amount=g.Total,Value=Arabic.Money(g.Total)}).ToArray();
            var totals=new Grid();
            foreach(var label in new[]{"الإجمالي","",batch.People.Count.ToString(),Arabic.Money(total)}){
                totals.ColumnDefinitions.Add(new ColumnDefinition());
                var field=Text(label,14,true);field.Margin=new Thickness(4,5,4,5);
                Grid.SetColumn(field,totals.ColumnDefinitions.Count-1);totals.Children.Add(field);
            }
            void AlignTotals(){
                for(int i=0;i<table.Columns.Count;i++)
                    totals.ColumnDefinitions[i].Width=new GridLength(table.Columns[i].ActualWidth);
            }
            table.Loaded+=(_,_)=>AlignTotals();
            table.SizeChanged+=(_,_)=>AlignTotals();
            table.IsVisibleChanged+=(_,_)=>AlignTotals();
            totals.SetResourceReference(Panel.BackgroundProperty,"DeskCardFillTeal");
            DockPanel.SetDock(totals,Dock.Bottom);panel.Children.Add(totals);panel.Children.Add(table);
            return panel;
        }
        var search=new TextBox{Width=200,ToolTip="بحث بالاسم أو الآيبان داخل العرض فقط. يشمل الكشف كامل الدفعة."};
        AutomationProperties.SetName(search,"بحث بالاسم أو الآيبان");
        var count=Text("",14,true);
        var rosterActions=Bar(count,Text("   بحث بالاسم أو الحساب  ",13),search);
        var roster=new DockPanel{Margin=new Thickness(0,8,0,0)};
        DockPanel.SetDock(rosterActions,Dock.Top);roster.Children.Add(rosterActions);
        var info=Text("",13);info.SetResourceReference(TextBlock.ForegroundProperty,"DeskDim");
        DockPanel.SetDock(info,Dock.Top);roster.Children.Add(info);
        var tablePeople=GridViewWithAmounts([2],("المنتسب","Name",2.5),("المصرف","Bank",1.15),("المبلغ بالدينار","Value",1.1));
        AutomationProperties.SetName(tablePeople,"منتسبو الدفعة");
        WrapBank(tablePeople,1);tablePeople.MinRowHeight=54;
        tablePeople.Columns[2].SortMemberPath="Person.Amount";
        tablePeople.Columns[0]=new DataGridTemplateColumn{Header="اسم المنتسب والحساب",Width=new DataGridLength(2.5,DataGridLengthUnitType.Star),
            MinWidth=190,CellTemplate=(DataTemplate)FindResource("RefundPerson"),SortMemberPath="Name",
            ClipboardContentBinding=new System.Windows.Data.Binding("Copy")};
        tablePeople.Columns.Add(new DataGridTemplateColumn{Header="الإجراءات",Width=156,CellTemplate=(DataTemplate)FindResource("RefundPersonActions")});
        FitColumns(tablePeople,156,2.5,1.15,1.1);
        tablePeople.AddHandler(Button.ClickEvent,new RoutedEventHandler((_,e)=>{
            if(e.OriginalSource is Button {DataContext:PayeeLine row,Tag:string tag} && tag is "EditPayee" or "DropPayee")
                Safe(()=>EditRefundPerson(view,row.Person,tag=="DropPayee"));
        }));
        var lines=groups.Count>0?groups.SelectMany(g=>g.People.Select(p=>new PayeeLine(p,g.Name))).ToArray():
            batch.People.Select(p=>new PayeeLine(p,p.Bank)).ToArray();
        void Filter(){
            string term=Arabic.Match(search.Text);
            var shown=term.Length==0?lines:lines.Where(x=>x.Search.Contains(term)).ToArray();
            tablePeople.ItemsSource=shown;
            count.Text="المنتسبون  "+shown.Length+" من "+lines.Length;
            info.Visibility=term.Length==0?Visibility.Collapsed:Visibility.Visible;
            info.Text=(shown.Length==0?"لا توجد نتائج مطابقة. ":"")+"البحث يصفّي الأسماء هنا فقط. يشمل الكشف كامل الدفعة.";
        }
        search.TextChanged+=(_,_)=>Filter();Filter();roster.Children.Add(tablePeople);
        var overview=new Grid();
        overview.RowDefinitions.Add(new(){Height=groups.Count>0?new GridLength(2,GridUnitType.Star):new GridLength(0)});
        overview.RowDefinitions.Add(new(){Height=new GridLength(3,GridUnitType.Star)});
        overview.Children.Add(Banks());
        Grid.SetRow(roster,1);overview.Children.Add(roster);
        var documents=new DockPanel();
        var tools=new StackPanel{Orientation=Orientation.Horizontal};
        var fileTools=new StackPanel{Orientation=Orientation.Horizontal};
        if(groups.Count>0)RefundDocuments(view,groups,tools,fileTools,documents);
        else documents.Children.Add(Text("أكمل بيانات الدفعة لعرض الكتب وملفات المصارف.",15));
        var rows=new List<DockPanel>();
        void Tab(string title,UIElement body,StackPanel? local=null){
            var deck=new DockPanel();
            var row=new DockPanel{LastChildFill=false,Margin=new Thickness(0,0,0,4)};
            rows.Add(row);
            if(local!=null)row.Children.Add(local);
            DockPanel.SetDock(row,Dock.Top);deck.Children.Add(row);
            deck.Children.Add(batch.People.Count==0?Text("لا يوجد منتسبون في الدفعة",16,true):body);
            tabs.Items.Add(new TabItem{Header=title,Content=deck});
        }
        Tab("مصارف الدفعة",groups.Count>0?Banks():Text("راجع بيانات المنتسبين في الكشف."));
        Tab("الكشف",overview,tools);Tab("الكتب وملفات CSV",documents,fileTools);
        void ShowActions(){
            if(actions.Parent is Panel prior)prior.Children.Remove(actions);
            if(tabs.SelectedIndex<0)return;
            var row=rows[tabs.SelectedIndex];
            DockPanel.SetDock(actions,row.Children.OfType<Panel>().Any(p=>p.Children.Count>0)?Dock.Right:Dock.Left);
            row.Children.Add(actions);
        }
        tabs.SelectedIndex=warning.Length>0?1:tab;
        ShowActions();
        tabs.SelectionChanged+=(_,e)=>{if(e.OriginalSource==tabs){tab=tabs.SelectedIndex;ShowActions();}};

        // Keep the full accessible names and commands when using shorter captions.
        var labels=new Dictionary<string,string>{
            ["حفظ وفتح ملفات الدفعة"]="حفظ وفتح",["إضافة منتسب"]="إضافة",["معاينة الكشف وطباعته"]="معاينة وطباعة",
            ["تصدير Excel"]="Excel",["تصدير جميع الملفات"]="تصدير الكل",["مسودة جديدة"]="مسودة",
            ["تعديل الدفعة"]="تعديل",["بيانات المسودة"]="البيانات",["حذف الدفعة"]="حذف",["حذف المسودة"]="حذف"};
        var captions=new List<(TextBlock Text,string Full,string Short)>();
        foreach(var panel in new[]{bar,actions,tools,fileTools})
            foreach(var button in panel.Children.OfType<Button>()){
                if(button.Content is StackPanel content && content.Children.OfType<TextBlock>().LastOrDefault() is {} text &&
                    labels.TryGetValue(text.Text,out var shorter)){
                    button.ToolTip??=text.Text;
                    captions.Add((text,text.Text,shorter));
                }
            }
        root.SizeChanged+=(_,_)=>{
            foreach(var c in captions)c.Text.Text=root.ActualWidth<850?c.Short:c.Full;
            if(!draft && bar.Children[0] is ComboBox picker)picker.Width=root.ActualWidth<850?250:305;
        };
        var canvas=new Grid{MinWidth=710,MinHeight=620};
        canvas.Children.Add(root);
        var viewport=new ScrollViewer{Content=canvas,VerticalScrollBarVisibility=ScrollBarVisibility.Auto,
            HorizontalScrollBarVisibility=ScrollBarVisibility.Auto};
        canvas.SetBinding(WidthProperty,new System.Windows.Data.Binding("ViewportWidth"){Source=viewport});
        canvas.SetBinding(HeightProperty,new System.Windows.Data.Binding("ViewportHeight"){Source=viewport});
        window.Content=viewport;
    }

    void RefundDocuments(RefundView view,List<RefundBank> groups,Panel tools,Panel fileTools,DockPanel documents)
    {
        var batch=view.Batch;
        var source=view.Source;
        var owner=view.Window;
        var files=new Dictionary<string,Func<DateOnly,byte[]>>();
        byte[] AllFiles(){
            var day=A.BankReconciliation.BaghdadDay(DateTimeOffset.UtcNow);
            return Package(files.ToDictionary(x=>x.Key,x=>x.Value(day)));
        }
        const string rosterName="قائمة منتسبي إعادة المبالغ";
        var sheet=batch.ListSheet(batch.Payer,groups);
        byte[] Excel()=>A.XlsxReport.Generate(sheet);
        byte[] Pdf()=>A.ReportPdf.Generate([sheet],Fonts(),DateTime.Now);
        files.Add(rosterName+".xlsx",_=>Excel());files.Add(rosterName+".pdf",_=>Pdf());
        tools.Children.Add(Text("ملخص المصارف  ",15,true));
        tools.Children.Add(PreviewButton(rosterName,()=>Task.Run(Pdf),caption:"معاينة الكشف وطباعته",excel:Excel,primary:true));
        var excel=ButtonFor("تصدير Excel",()=>_=SaveFile(rosterName,"xlsx",Excel,owner:owner),FluentIcons.Document);
        AutomationProperties.SetName(excel,"تصدير قائمة المنتسبين إلى Excel");tools.Children.Add(excel);
        var exportAll=ButtonFor("تصدير جميع الملفات",()=>_=SaveFile("إعادة مبالغ "+batch.Date.ToString("yyyy-MM-dd"),"zip",
            AllFiles,owner:owner),FluentIcons.ArrowDownload,true);
        exportAll.ToolTip="حفظ الكتب والكشف وملفات CSV في ملف ZIP";
        fileTools.Children.Add(Text("ملفات الدفعة   ",16,true));fileTools.Children.Add(exportAll);
        var sections=new StackPanel();
        documents.Children.Add(new ScrollViewer{Content=sections,VerticalScrollBarVisibility=ScrollBarVisibility.Auto});
        StackPanel Section(string title){
            var rows=new StackPanel();
            var labels=FileGrid(Text(title,15,true),Text("المبلغ بالدينار",14,true),Text("الإجراء",14,true));
            var band=new Border{Padding=new Thickness(12,8,12,8),Child=labels,CornerRadius=new CornerRadius(10)};
            band.SetResourceReference(Border.BackgroundProperty,"DeskSoft");rows.Children.Add(band);
            var card=Box(rows);card.Padding=new Thickness(4);AutomationProperties.SetName(card,title);sections.Children.Add(card);
            return rows;
        }
        static Grid FileGrid(UIElement title,UIElement total,UIElement action){
            var grid=new Grid();
            grid.ColumnDefinitions.Add(new(){Width=new GridLength(1,GridUnitType.Star)});
            grid.ColumnDefinitions.Add(new(){Width=new GridLength(155)});
            grid.ColumnDefinitions.Add(new(){Width=new GridLength(155)});
            Grid.SetColumn(total,1);Grid.SetColumn(action,2);
            grid.Children.Add(title);grid.Children.Add(total);grid.Children.Add(action);
            return grid;
        }
        Button FileRow(Panel host,string title,string details,long total,string task,string glyph,string label){
            var info=Text(details,13);info.SetResourceReference(TextBlock.ForegroundProperty,"DeskDim");
            var action=Bar(Glyph(glyph,true),Text(task,14,true));
            action.SetResourceReference(System.Windows.Documents.TextElement.ForegroundProperty,"DeskCardInkTeal");
            action.VerticalAlignment=VerticalAlignment.Center;
            var row=FileGrid(Column(Text(title,15,true),info),Text(Arabic.Money(total),15,true),action);
            var button=new Button{Content=row,HorizontalContentAlignment=HorizontalAlignment.Stretch,
                Background=System.Windows.Media.Brushes.Transparent,Padding=new Thickness(12,7,12,7),BorderThickness=new Thickness(0),ToolTip=label};
            AutomationProperties.SetName(button,label);
            host.Children.Add(button);host.Children.Add(new SectionDivider());
            return button;
        }
        var letters=Section("كتب الدفعة");
        var banks=Section("ملفات المصارف · CSV");
        foreach(var set in groups.GroupBy(g=>g.Code=="RAFB").OrderByDescending(g=>g.Key)){
            var recipients=set.ToList();bool raf=set.Key;
            var fileName="كتاب إعادة مبالغ - "+(raf?"الرافدين":"الرشيد والمصارف الأخرى");
            var title=raf?"كتاب الرافدين":recipients.Count==1?"كتاب "+recipients[0].Name:"كتاب الرشيد والمصارف الأخرى";
            byte[] Render()=>batch.Letter(recipients,RefundStyle(batch,raf,source),DocumentFonts());
            files.Add(fileName+".pdf",_=>Render());
            var open=FileRow(letters,title,recipients.Count+" مصرف",recipients.Sum(b=>b.Total),"معاينة وطباعة",FluentIcons.Eye,"معاينة "+fileName);
            PrintPreviewShortcut.Enable(open,title);
            open.Click+=async (_,_)=>{
                open.IsEnabled=false;
                try{
                    while(open.IsLoaded && batch==view.Batch){
                        var pdf=await Task.Run(Render);
                        if(!open.IsLoaded || batch!=view.Batch)return;
                        var preview=new ReportWindow(pdf,fileName,editable:true,editCaption:"تعديل القالب"){Owner=owner};
                        preview.ShowDialog();
                        if(!preview.EditRequested)return;
                        var style=RefundStyle(batch,raf,source);
                        var committee=RefundCommittee(source,raf);
                        var form=RefundBatch.RefundEditor(batch.ForRefundEdit(raf,style,committee));
                        var edited=EditLetter(form,"refund",source,view.Month,committee:committee,
                            render:t=>{RefundBatch.ValidateRefundTemplate(t);return batch.Letter(recipients,t.Style(),DocumentFonts());},owner:owner);
                        if(edited==null)continue;
                        await Task.Run(()=>batch.Letter(recipients,edited.Style(),DocumentFonts()));
                        if(view.Draft)await ChangeRefund(view,batch.WithLetter(raf,edited.Style()),2);
                        else await ChangeRefund(view,batch,2,template:edited,raf:raf);
                        return;
                    }
                }catch(Exception ex){if(owner.IsVisible)DeskMessage.Show(owner,ex.Message,"معاينة الكتاب");}
                finally{open.IsEnabled=true;}
            };
        }
        foreach(var bank in groups){
            var fileName="إعادة مبالغ - "+bank.Code;
            byte[] Create(DateOnly day)=>batch.Csv(bank,day);
            files.Add(fileName+".csv",Create);
            var save=FileRow(banks,bank.Name,bank.Bic+" · "+bank.People.Count+" منتسب",bank.Total,
                "حفظ CSV",FluentIcons.Save,"تصدير CSV · "+bank.Name+" ("+bank.Code+")");
            save.Click+=(_,_)=>_=SaveFile(fileName,"csv",()=>Create(A.BankReconciliation.BaghdadDay(DateTimeOffset.UtcNow)),owner:owner);
        }
    }
}
