using System.IO;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Data;
using System.Globalization;
using A=SalaryDesktop.Core;

namespace AnbarPayroll.Desktop;

public partial class MainWindow
{
    void TrustSelectionMenu(DataGrid grid,Action preview,Action<ContextMenu,TrustLine> actions)
    {
        grid.ContextMenuOpening+=(_,e)=>{
            if(e.OriginalSource is not DependencyObject hit)return;
            for(var node=hit;node!=null && node!=grid;node=ElementTree.Parent(node))
                if(node is TextBoxBase)return;
            var row=ItemsControl.ContainerFromElement(grid,hit) as DataGridRow;
            if(row!=null && !row.IsSelected)grid.SelectedItem=row.Item;
            if((row==null && e.CursorLeft>=0) || grid.SelectedItems.Count==0)return;
            var target=(UIElement?)row??grid;
            var menu=new ContextMenu{PlacementTarget=target,FlowDirection=FlowDirection.RightToLeft,
                Placement=e.CursorLeft<0?PlacementMode.Bottom:PlacementMode.MousePoint};
            if(grid.SelectedItems.Count==1 && grid.SelectedItem is TrustLine item)actions(menu,item);
            MenuAction(menu,"معاينة المحدد PDF",preview);
            FieldCopy.AddCellAction(menu,e.CursorLeft<0?FieldCopy.CurrentCellValue(grid):FieldCopy.ValueAt(hit),target);
            e.Handled=true;
            DeskOptionsButton.Open(menu);
        };
    }

    void TrustDetails(A.BackupSnapshot source,string key,string name,Action<A.BackupSnapshot> refreshed)=>
        TrustDetailsForBalance(source,key,name,[],refreshed);
    void TrustDetailsForBalance(A.BackupSnapshot source,string key,string name,HashSet<string> excluded,Action<A.BackupSnapshot> refreshed){
        var dialog=new ActionWindow{Title="أمانات المنتسب · "+name,Owner=this,WindowStartupLocation=WindowStartupLocation.CenterOwner,
            Width=Math.Min(1100,ActualWidth*.96),Height=Math.Min(660,ActualHeight*.9),FlowDirection=FlowDirection.RightToLeft};
        bool saving=false,changed=false;
        Dictionary<string,string>? draftAfterDelete=null;
        dialog.Closing+=(_,e)=>e.Cancel=saving;
        async void Commit(Action work,string message){
            if(saving)return;
            saving=true;dialog.IsEnabled=false;
            try{
                using var activity=BeginActivity(ActivityKind.Save,"حفظ القيد…");
                await Task.Run(work);changed=true;
                source=await Task.Run(()=>store.Snapshot());
                Display();Status.Text=message;activity.Complete();
            }catch(Exception ex){DeskMessage.Show(dialog,ex.Message,"تعذّر الحفظ");}
            finally{draftAfterDelete=null;saving=false;dialog.IsEnabled=true;}
        }
        void Display(){
            var ledger=A.SalaryTrust.ReadFromBackup(source);
            var entries=ledger.Entries.Where(e=>!excluded.Contains(e.Id) && A.PersonProfiles.Key(e.Name)==key).OrderByDescending(e=>e.Year).ThenByDescending(e=>e.Month).ToArray();
            if(entries.Length==0 && changed){saving=false;dialog.Close();return;}
            var sheet=A.SalaryTrustReports.Sheet(ledger,entries,A.ReportSheet.HeaderFor(source),"كل الأشهر","كل الحالات",name);
            var grid=TrustGrid(true);
            var rows=entries.Select(e=>new TrustLine([e],true)).ToList();
            grid.ItemsSource=rows;
            if(draftAfterDelete!=null)
                foreach(var row in rows)row.Payment=draftAfterDelete.GetValueOrDefault(row.Entry.Id,"");
            A.SalaryTrustEntry[] Selected()=>grid.SelectedItems.Cast<TrustLine>().Select(r=>r.Entry).ToArray();
            var linked=new ComboBox{DisplayMemberPath="Title",Width=175,ToolTip="الكتب المرتبطة"};
            var preview=PreviewButton("الكتاب المرتبط",()=>{
                var b=(A.ArchiveBook)linked.SelectedItem;
                return Task.Run(()=>store.ReadBook(new(b.Id,b.Title,b.Month,b.Entity??"",b.Pages)));
            },caption:"معاينة الكتاب",archiveTitle:()=>((A.ArchiveBook)linked.SelectedItem).Title);
            var unlink=ButtonFor("إزالة الارتباط",()=>Guard(()=>{
                var b=(A.ArchiveBook)linked.SelectedItem;var ids=Selected().Select(e=>e.Id).ToHashSet();
                if(ConfirmFormFor(dialog,"إزالة ارتباط الكتاب بالأشهر المحددة","تأكيد",Text(b.Title)))
                    Commit(()=>store.UpdateTrustBook(source,ids,b.Id,unlink:true),"أُزيل ارتباط الكتاب بالقيود المحددة.");
            }));
            void Edit(TrustLine row)=>Guard(()=>EditTrustEntry(source,row.Entry,dialog,Commit));
            TrustOpenRow(grid,Edit);
            grid.AddHandler(Button.ClickEvent,new RoutedEventHandler((_,e)=>{
                if(e.OriginalSource is Button{Tag:"TrustEdit",DataContext:TrustLine line}){e.Handled=true;Edit(line);}
            }));
            var edit=ButtonFor("تعديل القيد والصرف",()=>{if(grid.SelectedItem is TrustLine row)Edit(row);},FluentIcons.Edit);
            void CancelMovement(TrustLine row){
                var e=row.Entry;
                var options=e.LegacyPaid?new[]{"صرف سابق · "+row.Amount+" · "+e.ImportedPaymentDate}:
                    e.Payments.Select((p,i)=>$"{i+1} · {Arabic.Money(p.Amount)} · {p.BookNumber} · {p.BookDate} · {p.Note}").ToArray();
                var picker=Choices(options);
                var reason=new TextBox{MaxLength=500,AcceptsReturn=true,TextWrapping=TextWrapping.Wrap,MinHeight=54};
                if(!ShowForm(dialog,"إلغاء حركة صرف","مراجعة",false,Text(e.Name+" · "+row.Title,16,true),
                    Labeled("حركة الصرف",picker,430),Labeled("سبب الإلغاء",reason,430)))return;
                var p=e.LegacyPaid?null:e.Payments[picker.SelectedIndex];
                string why=reason.Text.Trim();
                if(why.Length==0){DeskMessage.Show(dialog,"أدخل سبباً للإلغاء.","إلغاء حركة صرف");return;}
                var detail=Text(why);detail.TextWrapping=TextWrapping.Wrap;detail.MaxWidth=440;
                if(!ConfirmFormFor(dialog,"تأكيد إلغاء الصرف","إلغاء الحركة",Text(e.Name+" · "+row.Title,16,true),
                    Text(options[picker.SelectedIndex]),detail,Text("تُحفظ الحركة في سجل الإلغاء ويبقى ارتباط الكتاب.")))return;
                Commit(()=>store.CancelTrustPayment(source,e.Id,p?.Id,why),"أُلغيت حركة الصرف وحُفظ السبب.");
            }
            void Delete(TrustLine row)=>Guard(()=>{
                if(!A.SalaryTrust.CanDelete(row.Entry))return;
                if(!ConfirmFormFor(dialog,"حذف قيد الأمانة؟","حذف القيد",
                    Text(row.Entry.Name+" · "+row.Title,16,true),
                    Text("مبلغ القيد　"+row.Amount),
                    Text("يُحذف القيد غير المصروف فقط. تبقى قائمة التحويل وسجل الإلغاء.")))return;
                draftAfterDelete=rows.Where(r=>r.Payment.Length>0).ToDictionary(r=>r.Entry.Id,r=>r.Payment);
                Commit(()=>store.DeleteTrustEntry(source,row.Entry.Id),"حُذف قيد "+row.Title+" من أمانات "+row.Entry.Name+".");
            });
            var delete=ButtonFor("حذف القيد",()=>{
                if(grid.SelectedItems.Count==1 && grid.SelectedItem is TrustLine row)Delete(row);
            },FluentIcons.Delete);
            delete.SetResourceReference(Control.ForegroundProperty,"DeskAlertInk");
            void Draw(){
                var selected=Selected();edit.IsEnabled=selected.Length==1 && !A.SalaryTrust.PendingName(selected[0]);
                delete.IsEnabled=selected.Length==1 && A.SalaryTrust.CanDelete(selected[0]);
                var ids=selected.SelectMany(e=>e.BookIds??[]).Select(Guid.Parse).ToHashSet();
                linked.ItemsSource=source.Books.Where(b=>ids.Contains(b.Id)).ToArray();linked.SelectedIndex=0;
                linked.IsEnabled=preview.IsEnabled=unlink.IsEnabled=linked.SelectedItem!=null;
                foreach(var item in new Control[]{linked,preview,unlink})item.Visibility=linked.IsEnabled?Visibility.Visible:Visibility.Collapsed;
            }

            var field=new FrameworkElementFactory(typeof(TextBox));
            field.SetBinding(TextBox.TextProperty,new Binding("Payment"){Mode=BindingMode.TwoWay,UpdateSourceTrigger=UpdateSourceTrigger.PropertyChanged,NotifyOnSourceUpdated=true});
            field.SetBinding(VisibilityProperty,new Binding(nameof(TrustLine.Payable)){Converter=new BooleanToVisibilityConverter()});
            field.SetValue(TextBox.TextAlignmentProperty,TextAlignment.Center);
            field.SetValue(ToolTipProperty,"مبلغ الصرف الجزئي لهذا الشهر");
            field.SetValue(TextBox.MaxLengthProperty,24);
            var input=new DataGridTemplateColumn{Header="يصرف الآن",CellTemplate=new DataTemplate{VisualTree=field},
                Width=126,Visibility=draftAfterDelete?.Count>0?Visibility.Visible:Visibility.Collapsed};
            grid.Columns.Insert(6,input);
            void FitColumns()=>FitTrustColumns(grid,input.Visibility==Visibility.Visible?900:810);
            grid.SizeChanged+=(_,_)=>FitColumns();
            bool Partial()=>input.Visibility==Visibility.Visible;
            var note=Text("",13);note.Margin=new Thickness(8,4,8,0);
            note.SetResourceReference(TextBlock.ForegroundProperty,"DeskDim");
            var amounts=new Dictionary<string,long>();
            var review=ButtonFor("مراجعة الصرف",()=>{},primary:true);
            var reviewLabel=(TextBlock)((StackPanel)review.Content).Children[0];
            var cancel=ButtonFor("إلغاء التحديد",grid.UnselectAll);
            review.Click+=(_,_)=>{
                Calculate();
                if(!review.IsEnabled || amounts.Count==0)return;
                var reviewed=new Dictionary<string,long>(amounts);
                var labels=rows.Where(r=>reviewed.ContainsKey(r.Entry.Id)).Select(r=>Text(r.Title+"　"+Arabic.Money(reviewed[r.Entry.Id]))).ToList();
                labels.Add(Text("مجموع الصرف　"+Arabic.Money(reviewed.Values.Sum())+" د.ع",17,true));
                if(ConfirmFormFor(dialog,"مراجعة صرف "+name,"تأكيد الصرف",labels.ToArray()))
                    Commit(()=>store.PayTrustMonths(source,key,reviewed),"حُفظت دفعات الأشهر.");
            };
            void Calculate(){
                amounts.Clear();
                bool valid=true;
                cancel.Visibility=grid.SelectedItems.Count==0?Visibility.Collapsed:Visibility.Visible;
                if(Partial()){
                    foreach(var row in rows.Where(r=>r.Payable && !string.IsNullOrWhiteSpace(r.Payment))){
                        if(!TrustMoney(row.Payment,out var value)||value>row.Due){valid=false;break;}
                        if(value>0)amounts.Add(row.Entry.Id,value);
                    }
                    note.Text=valid?"أدخل مبالغ الصرف في عمود «يصرف الآن». تشمل المراجعة جميع المبالغ المدخلة.":"راجع مبلغ الصرف والمتبقي لكل شهر.";
                }else{
                    foreach(var row in grid.SelectedItems.Cast<TrustLine>()){
                        if(!row.Payable){valid=false;break;}
                        amounts.Add(row.Entry.Id,row.Due);
                    }
                    note.Text=valid?"":"اختر «تحديد المستحق» لصرف المتبقي. القيود المصروفة وقيود المراجعة متاحة للمعاينة فقط.";
                }
                note.Visibility=note.Text.Length==0?Visibility.Collapsed:Visibility.Visible;
                reviewLabel.Text="مراجعة الصرف"+(valid && amounts.Count>0?" · "+Arabic.Money(amounts.Values.Sum()):"");
                review.IsEnabled=valid && amounts.Count>0;
            }
            Binding.AddSourceUpdatedHandler(grid,(_,_)=>Calculate());
            var partial=ButtonFor("صرف جزئي",()=>{},FluentIcons.Edit);
            var partialLabel=(TextBlock)((StackPanel)partial.Content).Children[1];
            void Switch(bool show){
                input.Visibility=show?Visibility.Visible:Visibility.Collapsed;
                FitColumns();
                partialLabel.Text=show?"إلغاء الجزئي":"صرف جزئي";
                if(!show){
                    foreach(var row in rows)row.Payment="";
                    grid.Items.Refresh();
                }
                grid.UnselectAll();Calculate();
            }
            partial.Click+=(_,_)=>{
                if(Partial() && rows.Any(r=>r.Payment.Length>0) && !ConfirmFormFor(dialog,"إلغاء الصرف الجزئي","إلغاء الإدخال",Text("سيتم مسح مبالغ الصرف غير المحفوظة.")))return;
                Switch(!Partial());
            };
            if(Partial())partialLabel.Text="إلغاء الجزئي";
            var all=ButtonFor("تحديد المستحق",()=>{
                if(Partial() && rows.Any(r=>r.Payment.Length>0) && !ConfirmFormFor(dialog,"تحديد المستحق","متابعة",Text("سيتم استبدال المبالغ المدخلة بكامل المتبقي لكل الأشهر المستحقة.")))return;
                Switch(false);
                foreach(var row in rows.Where(r=>r.Payable))grid.SelectedItems.Add(row);
            },FluentIcons.Checkmark);
            all.ToolTip="صرف كامل المتبقي لكل الأشهر";
            partial.IsEnabled=all.IsEnabled=rows.Any(r=>r.Payable);
            void ShowSelection(){
                var selected=Selected();
                if(selected.Length==0)return;
                var report=A.SalaryTrustReports.Sheet(ledger,selected,A.ReportSheet.HeaderFor(source),"الأشهر المحددة","",name);
                _=ShowPreparedPreview(grid,TrustName+" - "+name,()=>Task.Run(()=>A.SalaryTrustReports.Pdf(report,Fonts(),DateTime.Now)),
                    null,()=>A.SalaryTrustReports.Excel(report,selected));
            }
            void CorrectMonth(TrustLine row,int[] months){
                var entry=row.Entry;
                if(rows.Any(r=>!string.IsNullOrWhiteSpace(r.Payment))){
                    DeskMessage.Show(dialog,"أكمل الصرف الجزئي أو امسح المبالغ المدخلة قبل تصحيح الشهر.","تصحيح شهر الاستحقاق");
                    return;
                }
                string Label(int month)=>A.SalaryTrust.MonthLabel(entry.Year,month);
                var picker=Choices(new[]{"اختر الشهر"}.Concat(months.Select(Label)));
                if(!ShowForm(dialog,"تصحيح شهر الاستحقاق","مراجعة",true,
                    Text(entry.Name,16,true),Text("الشهر الحالي　"+row.Title),
                    Labeled("شهر الاستحقاق الصحيح",picker,370),
                    Text("تظهر الأشهر التاريخية الخالية من قيد لهذا المنتسب.",13)))return;
                if(picker.SelectedIndex<=0){
                    DeskMessage.Show(dialog,"لم تختر شهراً جديداً. بقي القيد في "+row.Title+".","تصحيح شهر الاستحقاق");
                    return;
                }
                int month=months[picker.SelectedIndex-1];
                if(!ConfirmFormFor(dialog,"مراجعة تصحيح شهر الاستحقاق","تأكيد التصحيح",
                    Text(entry.Name,16,true),Text("من　"+row.Title+"　 إلى　"+Label(month),15,true),
                    Text("الاستحقاق　"+row.Amount+" د.ع　 ·　"+row.Status),
                    Text("تبقى حركات الصرف وتواريخها والكتب المرتبطة كما هي.",13)))return;
                Commit(()=>store.CorrectTrustMonth(source,entry.Id,month),"صُحّح شهر الاستحقاق إلى "+Label(month)+" للمنتسب "+entry.Name+".");
            }
            void Actions(ContextMenu menu,TrustLine item){
                MenuAction(menu,"تعديل القيد والصرف الجزئي",()=>Edit(item));
                var months=A.SalaryTrust.CorrectionMonths(ledger,item.Entry);
                if(item.Entry.Year*100+item.Entry.Month<A.SalaryTrust.FirstCashMonth)
                    MenuAction(menu,"تصحيح شهر الاستحقاق",()=>CorrectMonth(item,months),months.Length>0);
                if(A.SalaryTrust.Paid(item.Entry)>0)MenuAction(menu,"إلغاء حركة صرف",()=>CancelMovement(item));
                MenuAction(menu,"حذف القيد",()=>Delete(item),A.SalaryTrust.CanDelete(item.Entry));
            }
            TrustSelectionMenu(grid,ShowSelection,Actions);
            DeskOptionsButton.AddTo(grid,(row,anchor)=>{
                var menu=DeskOptionsButton.Menu(anchor);Actions(menu,(TrustLine)row.Item);DeskOptionsButton.Open(menu);
            });
            var picked=TrustPreview(grid,ShowSelection);
            System.Windows.Automation.AutomationProperties.SetName(linked,"الكتب المرتبطة");
            var full=PreviewButton(TrustName+" - "+name,()=>Task.Run(()=>A.SalaryTrustReports.Pdf(sheet,Fonts(),DateTime.Now)),
                caption:"معاينة كل الأشهر",excel:()=>A.SalaryTrustReports.Excel(sheet,entries));
            var sum=Text("الاستحقاق  "+Arabic.Money(entries.Sum(e=>e.Amount))+" د.ع",15,true);
            sum.Margin=new Thickness(8,2,8,2);
            var actions=CommandRow(sum,full,edit,delete,linked,preview,unlink);
            var top=Column(actions,TrustSummary(rows,true));var dock=new DockPanel{Margin=new Thickness(8,0,8,8)};
            DockPanel.SetDock(top,Dock.Top);dock.Children.Add(top);
            var tools=CommandRow(picked,review,ButtonFor("إغلاق",dialog.Close,FluentIcons.Dismiss));
            var foot=new DockPanel{Margin=new Thickness(0,6,0,0)};
            DockPanel.SetDock(tools,Dock.Right);foot.Children.Add(tools);foot.Children.Add(CommandRow(all,partial,cancel));
            var footer=Column(note,foot);DockPanel.SetDock(footer,Dock.Bottom);dock.Children.Add(footer);
            dock.Children.Add(TrustSurface(grid,Text("")));
            grid.SelectionChanged+=(_,_)=>{Draw();Calculate();};
            Draw();Calculate();
            dock.SetResourceReference(Panel.BackgroundProperty,"DeskReviewSurface");
            dialog.Content=dock;
        }
        Display();dialog.ShowDialog();if(changed)refreshed(source);
    }
    void EditTrustEntry(A.BackupSnapshot source,A.SalaryTrustEntry entry,Window owner,Action<Action,string> commit) {
        if(A.SalaryTrust.PendingName(entry)){DeskMessage.Show(owner,"احسم تطابق الاسم من مراجعة الأسماء أولاً.","مراجعة الأسماء");return;}
        var state=new TextBox{Text=entry.CaseStatus};
        var note=new TextBox{Text=entry.Note};
        var amount=new TextBox();
        var number=new TextBox();
        var date=new TextBox();
        var memo=new TextBox();
        var fields=new List<FrameworkElement>{Text(entry.Name+" · "+A.SalaryTrust.MonthLabel(entry.Year,entry.Month),16,true),
            Text("الاستحقاق　"+Arabic.Money(entry.Amount)+"　 ·　"+A.SalaryTrust.PaymentStatus(entry)),
            Labeled("الحالة",state,340),Labeled("ملاحظات القيد",note,340)};
        var resolution=Choices(new[]{"يبقى للمراجعة","اعتماد غير مصروف","اعتماد مصروف بالكامل"});
        if(entry.ReviewPending) fields.Add(Labeled("حسم حالة المراجعة",resolution,340));
        else if(A.SalaryTrust.Remaining(entry)>0) {
            fields.Add(Labeled("مبلغ الصرف (المتبقي "+Arabic.Money(A.SalaryTrust.Remaining(entry))+")",amount,340));
            fields.Add(Labeled("رقم الكتاب (اختياري)",number,340));
            fields.Add(Labeled("تاريخ الكتاب (YYYY-MM-DD، اختياري)",date,340));
            fields.Add(Labeled("ملاحظة الصرف (اختياري)",memo,340));
        }
        if(entry.Payments.Count>0){
            var history=Choices(entry.Payments.Select(p=>string.Join(" · ",new[]{Arabic.Money(p.Amount),p.BookNumber,p.BookDate,p.Note}.Where(x=>x.Length>0))));
            fields.Add(Labeled("دفعات الصرف المسجلة",history,340));
        }
        if(!ShowForm(owner,"تعديل الأمانة","حفظ",true,fields.ToArray()))return;
        var updated=entry with {CaseStatus=state.Text.Trim(),Note=note.Text.Trim()};
        if(entry.ReviewPending && resolution.SelectedIndex>0)
            updated=updated with {ReviewPending=false,LegacyPaid=resolution.SelectedIndex==2};
        if(!string.IsNullOrWhiteSpace(amount.Text)){
            var paid=A.PayrollSpreadsheet.ParseMoney(amount.Text);
            if(paid is not decimal value || value<=0 || value>A.SalaryTrust.Remaining(entry) || decimal.Truncate(value)!=value)
                throw new InvalidDataException("أدخل مبلغ صرف صحيحاً لا يتجاوز المتبقي.");
            var payment=new A.SalaryTrustPayment(Guid.NewGuid().ToString(),(long)value,number.Text.Trim(),Arabic.Digits(date.Text.Trim()),memo.Text.Trim());
            updated=updated with {Payments=entry.Payments.Append(payment).ToArray()};
        } else if(number.Text.Trim().Length+date.Text.Trim().Length+memo.Text.Trim().Length>0) throw new InvalidDataException("أدخل مبلغ الصرف.");
        commit(()=>store.EditTrust(source,updated),"حُفظ قيد الأمانة.");
    }

}
