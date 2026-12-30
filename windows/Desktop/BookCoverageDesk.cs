using System.Windows;
using System.Windows.Controls;
using A=SalaryDesktop.Core;

namespace AnbarPayroll.Desktop;

public partial class MainWindow
{
    static BookCoverage MonthlyCoverage(A.BankSummary bank,A.TransferSnapshot live,ContractBatch? batch,
        List<IndividualBook> books,A.BackupSnapshot source,bool hasPayroll,IReadOnlyDictionary<string,A.TemplateLetterPdf.ItemSummary> items,bool staleSplit){
        var links=books.Where(b=>b.Entry!=null && (b.Template!=null || b.Id=="treasury_guarantee" || LinkableBooks.Contains(b.Id))).GroupBy(b=>b.Entry!.Id)
            .ToDictionary(g=>g.Key,g=>g.Select(b=>b.Template?.Title??BookTitles[b.Id]).ToArray());
        if(batch==null){
            var custom=Store.LetterLibrary(source).Where(t=>t.TransferLink!=null);
            foreach(var t in custom){
                var matches=live.Entries.Where(e=>e.Group is A.TransferGroup.Rafidain or A.TransferGroup.OtherBanks &&
                    A.TemplateLetterPdf.MatchesBeneficiary(t,e) && (t.TransferLink!.EntryId==null || t.TransferLink.EntryId==e.Id)).Take(2).ToArray();
                if(matches.Length==1){
                    var key=matches[0].Id;
                    links[key]=[..links.GetValueOrDefault(key,[]),t.Title];
                }
            }
        }
        var report=BookCoverage.Calculate(bank,live,batch,hasPayroll,staleSplit,links);
        // التضمين محسوب ضمن قيد الجهة المرتبط، فلا نضيف عمود الرواتب مرة ثانية.
        const string schools="treasury_schools";
        var names=SchoolSources(Builtin(source,schools),items.Where(p=>p.Value.Total>0).Select(p=>p.Key));
        if(names.All(n=>n!=null) && names.Distinct().Count()==names.Length)
            foreach(var name in names)report.AddTreasuryItem(schools,BookTitles[schools],name!,items[name!].Total);
        else if(names.Any(n=>n!=null)||Builtin(source,schools).TreasuryItems is {Length:>0})
            report.Warnings.Add("راجع ربط رسم الطابع وبناء المدارس ببندين مختلفين من الرواتب.");
        return report;
    }

    static string CoverageWarning(BookCoverage report,string month){
        var lines=report.Rows.Where(r=>r.Difference!=0).ToArray();
        if(lines.Length==0 && report.Required==report.Covered)return "";
        string Delta(decimal n)=>(n>0?"نقص ":"زيادة ")+Arabic.Money(Math.Abs(n));
        var messages=new List<string>{"تنبيه مطابقة الكتب · "+month+"　|　أساس الدفعة "+Arabic.Money(report.Required)+"　·　مجموع الكتب "+Arabic.Money(report.Covered)};
        if(report.Missing>0)messages.Add("إجمالي النقص "+Arabic.Money(report.Missing));
        if(report.Excess>0)messages.Add("إجمالي الزيادة "+Arabic.Money(report.Excess));
        foreach(var row in lines){
            if(row.Key=="bank-difference"){
                messages.Add(row.Title+"　·　"+Delta(row.Difference)+"　·　راجِع استقطاعات كشف البنك وملف الجهات");
                continue;
            }
            string location=row.Books.Count>0?string.Join("، ",row.Books):string.Join("، ",row.Notes.DefaultIfEmpty("بلا كتاب"));
            messages.Add(row.Title+"　·　"+Delta(row.Difference)+"　|　المطلوب "+Arabic.Money(row.Expected)+"　·　في الكتب "+Arabic.Money(row.Covered)+"　·　"+location);
        }
        var remainder=report.Required-report.Rows.Sum(r=>r.Expected);
        if(remainder!=0)messages.Add("فرق بين أساس الدفعة وتفصيل البنود　·　"+Delta(remainder));
        return string.Join("\n",messages);
    }

    static Grid CoverageMetrics(BookCoverage? report){
        string difference="…";
        if(report!=null){
            var net=report.Required-report.Covered;
            difference=net==0 ? Arabic.Money(0) : (net>0?"نقص ":"زيادة ")+Arabic.Money(Math.Abs(net));
            if(net==0 && (report.Missing>0 || report.Excess>0))difference+=" · فروق بين البنود";
        }
        var metrics=BatchMetrics(-1,("المطلوب حسب كشف البنك",report==null?"…":Arabic.Money(report.Required)),
            ("الموزّع على الكتب",report==null?"…":Arabic.Money(report.Covered)),("الفرق",difference));
        if(report!=null && (report.Required!=report.Covered || report.Missing>0 || report.Excess>0))
            ((Border)metrics.Children[2]).SetResourceReference(Control.ForegroundProperty,"SystemFillColorCriticalBrush");
        return metrics;
    }

    void CoverageDesk(Grid body,TextBlock footer,A.BackupSnapshot source,string month,ContractBatch? batch,
        List<IndividualBook> books,A.TransferSnapshot plan,A.BankSummary bank,BookCoverage report)
    {
        var panel=new DockPanel();body.Children.Add(panel);
        var assigned=report.Rows.ToDictionary(r=>r.Key);
        decimal Sum(A.TransferGroup category)=>plan.Entries.Where(e=>e.Group==category).Sum(e=>assigned.GetValueOrDefault(e.Id)?.Covered??0m);
        var individual=report.Covered-Sum(A.TransferGroup.Rafidain)-Sum(A.TransferGroup.OtherBanks)-Sum(A.TransferGroup.Anbar);
        var summary=Text($"الرافدين {Arabic.Money(Sum(A.TransferGroup.Rafidain))}　·　الرشيد والمصارف الأخرى {Arabic.Money(Sum(A.TransferGroup.OtherBanks))}　·　فرع الأنبار {Arabic.Money(Sum(A.TransferGroup.Anbar))}　·　كتب فردية أخرى {Arabic.Money(individual)}　·　المعلّق {Arabic.Money(report.Missing)}",13,true);
        summary.TextWrapping=TextWrapping.Wrap;DockPanel.SetDock(summary,Dock.Top);panel.Children.Add(summary);
        var table=GridViewWithAmounts([1,3,4,5], ("البند / الجهة","Title",1.5),("المطلوب","Expected",1),("الكتاب","Book",1.4),
            ("الشاملة","Current",1),("المؤجلة","Deferred",1),("المتبقي","Difference",1),("المراجعة","Note",1.5));
        panel.Children.Add(table);
        var missingBooks=books.Where(b=>batch==null && b.Id=="entry_only" && b.Entry?.Account!=null &&
            A.TransferPreparation.Issues(b.Entry).Count==0).ToDictionary(b=>b.Entry!.Id,b=>b.Entry!);
        if(missingBooks.Count>0){
            var create=new FrameworkElementFactory(typeof(Button));
            create.SetValue(ContentControl.ContentProperty,"إنشاء كتاب");
            create.SetBinding(UIElement.VisibilityProperty,new System.Windows.Data.Binding("CreateVisibility"));
            create.SetBinding(FrameworkElement.TagProperty,new System.Windows.Data.Binding("Line.Key"));
            create.AddHandler(Button.ClickEvent,new RoutedEventHandler((sender,e)=>{
                if(sender is Button {Tag:string key} && missingBooks.TryGetValue(key,out var entry))
                    Guard(()=>CreateBeneficiaryLetter(source,plan,entry));
                e.Handled=true;
            }));
            table.Columns.Add(new DataGridTemplateColumn{Header="الإجراء",CellTemplate=new DataTemplate{VisualTree=create}});
        }
        if(batch==null){
            var accountLinks=A.TransferPreparation.SettingDictionary(source,"transferPayrollAccountLinks");
            table.ContextMenuOpening+=(_,e)=>{
                var hit=e.OriginalSource as DependencyObject;
                var row=e.CursorLeft<0?table.ItemContainerGenerator.ContainerFromItem(table.SelectedItem) as DataGridRow:
                    hit==null?null:ItemsControl.ContainerFromElement(table,hit) as DataGridRow;
                if(row==null)return;
                table.SelectedItem=row.Item;
                if(table.SelectedValue is not BookCoverage.Line line ||
                    plan.Entries.FirstOrDefault(entry=>entry.Id==line.Key) is not {} entry ||
                    !accountLinks.TryGetValue(A.TransferPreparation.AccountLinkKey(entry),out var linked))return;
                e.Handled=true;
                var menu=DeskOptionsButton.Menu(row);
                if(e.CursorLeft>=0)menu.Placement=System.Windows.Controls.Primitives.PlacementMode.MousePoint;
                MenuAction(menu,"فك ربط الحساب",()=>UnlinkAccount(source,entry,linked,CurrentTransfers));
                FieldCopy.AddCellAction(menu,e.CursorLeft<0?FieldCopy.CurrentCellValue(table):FieldCopy.ValueAt(hit),row);
                DeskOptionsButton.Open(menu);
            };
        }
        var all=false;
        void DrawRows(){
            table.ItemsSource=report.Rows.Where(r=>all||r.NeedsReview).Select(r=>new{
                Line=r,CreateVisibility=missingBooks.ContainsKey(r.Key)?Visibility.Visible:Visibility.Collapsed,r.Title,Expected=Arabic.Money(r.Expected),Book=string.Join("، ",r.Books),Current=Arabic.Money(r.Current),
                Deferred=Arabic.Money(r.Deferred),Difference=Arabic.Money(r.Difference),Note=string.Join("، ",r.Notes.Distinct())}).ToArray();
            if(table.Items.Count>0)table.SelectedIndex=0;
        }
        var filter=ButtonFor("كل البنود",()=>{},FluentIcons.Filter);
        filter.Click+=(_,_)=>{
            all=!all;
            var title=all?"تحتاج مراجعة":"كل البنود";
            if(filter.Content is Grid label && label.Children[1] is TextBlock caption)caption.Text=title;
            System.Windows.Automation.AutomationProperties.SetName(filter,title);
            filter.ToolTip=title;
            DrawRows();
        };
        AddBatchAction(TransferActions,filter);
        var detail=ButtonFor("تفاصيل الاحتساب",()=>DeskMessage.Show(this,string.Join("\n",new[]{
            "رسم الطابع وبناء المدارس　+ "+Arabic.Money(report.Rows.Where(x=>x.Key.StartsWith("treasury_schools|")).Sum(x=>x.Expected)),
            "مجموع كشف البنك　"+Arabic.Money(bank.BankTotal),"رواتب البطاقة　− "+Arabic.Money(bank.Card),
            "الإجازات المتراكمة　− "+Arabic.Money(bank.Manual.AccumulatedLeave),"المكافآت　− "+Arabic.Money(bank.Manual.EmployeeRewards),
            "البنود المضافة　− "+Arabic.Money(bank.Manual.SingleList),"المطلوب تغطيته　"+Arabic.Money(report.Required)}),"تفاصيل الاحتساب"),FluentIcons.Calculator);
        AddBatchAction(TransferActions,detail);
        var fix=ButtonFor("مراجعة الجهة",()=>{},FluentIcons.Link);AddBatchAction(TransferActions,fix);
        A.TransferEntry? Selected(){
            if(table.SelectedValue is not BookCoverage.Line line)return null;
            return plan.Entries.FirstOrDefault(e=>e.Id==line.Key);
        }
        table.SelectedValuePath="Line";
        void Update()=>fix.IsEnabled=batch==null && Selected()!=null;
        table.SelectionChanged+=(_,_)=>Update();
        fix.Click+=(_,_)=>Guard(()=>{
            if(Selected() is not {} entry)return;
            var choices=Store.LinkedBooks(source,entry,plan.Entries);
            if(choices.Count>1){
                var possible=choices.Where(x=>entry.Group==A.TransferGroup.Anbar||x.Id=="group").ToArray();
                var pick=Choices(possible.Select(x=>BookTitles.GetValueOrDefault(x.Id,x.Title)+" · "+x.Id));
                pick.SelectedIndex=possible.Length==1?0:-1;
                if(!ConfirmForm("اعتماد كتاب واحد للبند","حفظ الاختيار",Text(entry.Title+" · "+Arabic.Money(entry.Amount)),
                        Text(string.Join("، ",choices.Select(x=>BookTitles.GetValueOrDefault(x.Id,x.Title)))),pick)||pick.SelectedIndex<0)return;
                string id=possible[pick.SelectedIndex].Id;
                _=Working(()=>store.ChooseLetter(source,entry,plan.Entries,id),"حُفظ الربط.",()=>ShowPage(CurrentTransfers));
                return;
            }
            if(entry.Group==A.TransferGroup.Anbar && entry.Account!=null && choices.Count==0){
                var pick=Choices(["إنشاء قالب محفوظ","ربط كتاب جاهز","تصحيح الحساب"]);
                pick.SelectedIndex=0;
                if(!ConfirmForm("معالجة الجهة","متابعة",Text(entry.Title),pick))return;
                if(pick.SelectedIndex==0){CreateBeneficiaryLetter(source,plan,entry);return;}
                if(pick.SelectedIndex==2){TransferAccounts(source,plan,entry,false);return;}
            }
            if(entry.Group!=A.TransferGroup.Anbar || entry.Account==null || !entry.Id.StartsWith("deduction|")){
                TransferAccounts(source,plan,entry,false);return;
            }
            ChooseBookForEntry(source,entry,plan.Entries.Where(e=>e.Group==A.TransferGroup.Anbar).ToArray());
        });
        DrawRows();Update();
        footer.Text=report.Complete?"جميع المبالغ مغطّاة":string.Join("　·　",new[]{"تحتاج المطابقة إلى مراجعة",
            report.Excess>0?"زيادة "+Arabic.Money(report.Excess):""}.Concat(report.Warnings).Where(x=>x.Length>0));
        footer.ToolTip="تعرض المطابقة توزيع المبالغ على الكتب. يُتابع تنفيذ الحوالات بصورة مستقلة.";
        if(report.Complete){
            footer.SetResourceReference(TextBlock.ForegroundProperty,"SystemFillColorSuccessBrush");
            var mark=new System.Windows.Documents.Run(FluentIcons.Checkmark+" "){
                FontFamily=(System.Windows.Media.FontFamily)FindResource("FluentRegular"),FontWeight=FontWeights.Normal};
            footer.Inlines.InsertBefore(footer.Inlines.FirstInline!,mark);
        }
    }
}
