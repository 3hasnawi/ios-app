using System.Windows;
using System.Windows.Controls;
using A=SalaryDesktop.Core;

namespace AnbarPayroll.Desktop;
public partial class MainWindow
{
    async Task OpenPerson(Store.SearchResult hit,Action<FrameworkElement>? capture=null,Func<bool>? current=null,bool openTrust=false,Store.PersonSource scope=Store.PersonSource.All)
    {
        var revision=store.Active;
        var window=new ActionWindow{Owner=this,Title="ملف المنتسب",WindowStartupLocation=WindowStartupLocation.CenterOwner,
            Width=Math.Min(900,SystemParameters.WorkArea.Width*.94),Height=Math.Min(690,SystemParameters.WorkArea.Height*.94),
            MinWidth=350,MinHeight=280,FlowDirection=FlowDirection.RightToLeft,
            Content=new DataLoadingState("جارٍ فتح ملف المنتسب…")};
        async Task Load(){
            var profile=await Task.Run(()=>store.EmployeeDetails(hit.Name));
            if(!window.IsVisible)return;
            if(current?.Invoke()==false || revision!=store.Active || (current==null&&!SearchIsOpen&&page!=SearchName)){window.Close();return;}
            var ledger=profile.Trust;var trust=ledger.Entries;var header=profile.Header;
            var members=profile.Staff;var deductions=profile.Deductions;
            var tabs=new TabControl{Margin=new Thickness(8,0,8,8)};
            tabs.SetResourceReference(Control.TemplateProperty,"ProfileTabs");
            DataGrid ProfileGrid(int[] amountColumns, params (string Title,string Field,double Width)[] columns){
                var grid=GridViewWithAmounts(amountColumns,columns);
                double weights=columns.Sum(c=>c.Width);
                grid.SizeChanged+=(_,_)=>{
                    double available=Math.Max(0,grid.ActualWidth-24);
                    for(int i=0;i<columns.Length;i++)grid.Columns[i].Width=new DataGridLength(Math.Floor(available*columns[i].Width/weights));
                };
                return grid;
            }
            void Tab(string title,UIElement body)=>tabs.Items.Add(new TabItem{Header=title,Content=body});
            var salaries=profile.Months;
            var payrollId=A.PersonProfiles.Identity(salaries);
            var repeated=salaries.Where(m=>m.Ambiguous).Select(m=>m.Month).ToArray();
            var conflicts=repeated.Select(name=>Arabic.Period(name)).ToHashSet();
            var attributed=deductions.Where(d=>!conflicts.Contains(d.Period)).ToArray();
            var facts=members.Select(A.StaffProfileFacts.Read).ToArray();
            var staffTabs=new Dictionary<TabItem,int>();
            int salaryIndex=0;
            ComboBox? salaryMonths=null;
            var overview=new StackPanel();
            var overviewTab=new TabItem{Header="نظرة عامة",Content=new ScrollViewer{
                VerticalScrollBarVisibility=ScrollBarVisibility.Auto,Content=overview}};
            tabs.Items.Add(overviewTab);
            var workplace=Text("",14);
            workplace.SetResourceReference(TextBlock.ForegroundProperty,"DeskDim");
            var badge=new ContentPresenter{ContentTemplate=(DataTemplate)FindResource("ServiceBadge"),
                MaxWidth=185,VerticalAlignment=VerticalAlignment.Center,Margin=new Thickness(8,0,0,0)};
            var identity=new ContentControl{HorizontalContentAlignment=HorizontalAlignment.Stretch};
            void RefreshIdentity(){
                int index=members.Count==1 && repeated.Length==0?0:-1;
                if(tabs.SelectedItem is TabItem tab && staffTabs.TryGetValue(tab,out var selectedRecord))index=selectedRecord;
                var roster=index>=0?facts[index]:null;
                string? fromPay=salaries.ElementAtOrDefault(salaryIndex)?.Employee?.Workplace;
                string? place=tabs.SelectedItem is TabItem t && staffTabs.ContainsKey(t)?roster?.Workplace:fromPay;
                var rank=tabs.SelectedItem is TabItem active && staffTabs.ContainsKey(active)
                    ? members[index].Rank : salaries.ElementAtOrDefault(salaryIndex)?.Employee?.Rank;
                workplace.Text=string.Join("  ·  ",new[]{rank,place}.Where(v=>!string.IsNullOrWhiteSpace(v)));
                if(workplace.Text.Length==0)workplace.Text="ملف المنتسب";
                badge.Visibility=string.IsNullOrWhiteSpace(roster?.Status)?Visibility.Collapsed:Visibility.Visible;
                badge.Content=roster==null?null:hit with{Status=roster.Status,StatusDate=roster.Date,HighlightStatus=roster.HighlightStatus};
                identity.Visibility=tabs.SelectedItem==overviewTab?Visibility.Collapsed:Visibility.Visible;
                if(identity.Visibility==Visibility.Visible)
                    identity.Content=repeated.Length>0 && members.Count>0 && index<0
                        ? Text("تكرّر الاسم في الرواتب. بيانات الملاك منفصلة عن الراتب.",13)
                        : ProfileIdentity(roster,members.Count>1 && index<0);
            }
            if(salaries.Length>0){
                var months=salaryMonths=Choices(salaries.Select(m=>m.Month));if(SelectedMonth is {} selected && salaries.Any(m=>m.Month==selected.Name))months.SelectedItem=selected.Name;
                var pane=new DockPanel();
                var preview=PreviewButton("تقرير راتب - "+profile.Name,()=>{
                    var month=salaries[months.SelectedIndex];
                    return Task.Run(()=>A.SalaryReportPdf.Generate([A.SalaryReports.Make(month,true,false)],Fonts(),Logo(),DateTime.Now));
                },caption:"معاينة تقرير الراتب");
                var image=ButtonFor("قسيمة راتب",()=>{},FluentIcons.Image);
                var menu=new ContextMenu{PlacementTarget=image,Placement=System.Windows.Controls.Primitives.PlacementMode.Bottom,FlowDirection=FlowDirection.RightToLeft};
                var saveImage=new MenuItem{Header="حفظ الصورة PNG"};var copyImage=new MenuItem{Header="نسخ الصورة"};
                saveImage.Click+=(_,_)=>Guard(()=>PayslipImage.Save(salaries[months.SelectedIndex],window));
                copyImage.Click+=(_,_)=>Guard(()=>Clipboard.SetImage(PayslipImage.Render(salaries[months.SelectedIndex])));
                menu.Items.Add(saveImage);menu.Items.Add(copyImage);image.Click+=(_,_)=>menu.IsOpen=true;
                var refund=ButtonFor("مبلغ الإعادة",()=>{},FluentIcons.Add);
                refund.Click+=async (_,_)=>{refund.IsEnabled=false;try{await SearchRefund(profile.Name,salaries[months.SelectedIndex].Month,window);}finally{refund.IsEnabled=true;}};
                var actions=CommandRow(months,preview,image,refund);DockPanel.SetDock(actions,Dock.Top);pane.Children.Add(actions);pane.Children.Add(new SectionDivider());
                var summary=new StackPanel();
                pane.Children.Add(new ScrollViewer{Content=summary,VerticalScrollBarVisibility=ScrollBarVisibility.Auto});
                void Draw(){
                    salaryIndex=months.SelectedIndex;
                    if(salaryIndex<0)return;
                    var m=salaries[salaryIndex];
                    preview.IsEnabled=image.IsEnabled=refund.IsEnabled=m.Employee!=null;
                    summary.Children.Clear();RefreshIdentity();
                    if(m.Employee is not {} employee){
                        summary.Children.Add(Text("تكرّر الاسم في هذا الشهر. لا يمكن إسناد الاستقطاعات لأي من هذه الرواتب.",14,true));
                        int row=0;
                        foreach(var entry in m.Employees){
                            var lines=new List<A.ProfileLine>{new("الرتبة",entry.Rank),new("محل العمل",entry.Workplace),
                                new("الصافي",entry.Net is {} netValue?Arabic.Money(netValue):"")};
                            var id=A.PersonProfiles.PayrollNumber(entry);
                            if(id.Length>0)lines.Add(new("الرقم الموحّد",id));
                            summary.Children.Add(ProfileCard("سجل الراتب "+(++row),lines));
                        }
                        return;
                    }
                    var slip=A.PersonProfiles.Payslip(m);
                    summary.Children.Add(ProfileColumns(ProfileMetric("صافي الراتب",slip.Net is {} net?Arabic.Money(net):null,true),
                        ProfileMetric("الاستحقاقات",slip.Gross?.Value),ProfileMetric("الاستقطاعات",slip.TotalDeductions?.Value)));
                    var job=new List<A.ProfileLine>{new("الرتبة",employee.Rank)};
                    var payment=new List<A.ProfileLine>();
                    foreach(var line in slip.Info){
                        if(line.Title is "IBAN" or "طريقة الدفع" or "توطين المصرف")payment.Add(line);
                        else job.Add(line);
                    }
                    var paymentCard=ProfileCard("بيانات الدفع",payment.Count>0?payment:[new("طريقة الدفع","")]);
                    var iban=payment.FirstOrDefault(f=>f.Title=="IBAN");
                    if(iban!=null && paymentCard.Child is StackPanel paymentFields){
                        var copy=ButtonFor("نسخ الآيبان",()=>Guard(()=>Clipboard.SetText(iban.Value)));
                        copy.HorizontalAlignment=HorizontalAlignment.Left;paymentFields.Children.Add(copy);
                    }
                    summary.Children.Add(ProfileColumns(ProfileCard("المعلومات الوظيفية",job),paymentCard));
                    summary.Children.Add(new Expander{Header="تفاصيل الاستحقاقات والاستقطاعات",Margin=new Thickness(4),
                        Content=ProfileColumns(ProfileCard("الاستحقاقات",slip.Allowances, monetary:true),ProfileCard("الاستقطاعات",slip.Deductions, monetary:true))});
                }
                months.SelectionChanged+=(_,_)=>Draw();Draw();Tab("الراتب",pane);
            }
            if(deductions.Count>0){
                var grid=ProfileGrid([2], ("الشهر","Month",1),("جهة التنفيذ","Agency",1.3),("المبلغ","Value",.7),("رقم وتاريخ الإضبارة","Reference",1.4));
                grid.ItemsSource=attributed;
                var preview=ButtonFor("كشف استقطاعات المنتسب",()=>Guard(()=>OpenEmployee(grid.SelectedItem as Deduction??(Deduction)grid.Items[0],Window.GetWindow(grid),deductions)),FluentIcons.Eye);
                preview.IsEnabled=grid.Items.Count>0;
                PrintPreviewShortcut.Enable(preview);
                var pane=new DockPanel();DockPanel.SetDock(preview,Dock.Top);pane.Children.Add(preview);
                if(attributed.Length<deductions.Count){
                    var warning=Text("لم تُنسب استقطاعات أشهر تكرار الاسم إلى أي راتب. القيود محفوظة في سجل الاستقطاعات.",14,true);
                    DockPanel.SetDock(warning,Dock.Top);pane.Children.Add(warning);
                }
                pane.Children.Add(new SectionDivider());pane.Children.Add(grid);
                Tab("الاستقطاعات",pane);
            }
            if(profile.Leave.Count>0){
                var grid=ProfileGrid([0], ("المبلغ المستلم","Money",1),("الشهر","Month",1),("السنة","Year",.7),("الرتبة","Rank",.8),("الملاحظات","Note",1.4));
                grid.ItemsSource=profile.Leave.OrderByDescending(r=>r.Year).Select(r=>new{Money=Arabic.Money(r.Amount),r.Month,r.Year,r.Rank,r.Note});
                Tab(LeaveName,SectionDivider.Above(grid));
            }
            if(trust.Count>0){
                var grid=ProfileGrid([1], ("الشهر","Month",1),("المبلغ","Amount",.8),("الحالة","Status",.9),("تاريخ الصرف","Date",.9),("الملاحظات","Note",1.4));
                grid.ItemsSource=trust.Select(e=>new{Month=A.SalaryTrust.MonthLabel(e.Year,e.Month),Amount=Arabic.Money(e.Amount),Status=A.SalaryTrust.PaymentStatus(e),Date=e.ImportedPaymentDate??string.Join("، ",e.Payments.Select(p=>p.BookDate)),Note=string.Join(" · ",new[]{e.CaseStatus,e.Note}.Where(x=>x.Length>0).Distinct())});
                var body=new DockPanel();var sum=Text("مجموع الأمانات　"+Arabic.Money(trust.Sum(e=>(decimal)e.Amount)),16,true);string reportName="كشف أمانات الرواتب - "+profile.Name;
                A.ReportSheet Sheet()=>A.SalaryTrustReports.Sheet(ledger,trust,header,"كل الأشهر","كل الحالات",profile.Name);
                var actions=CommandRow(sum,PreviewButton(reportName,()=>Task.Run(()=>A.SalaryTrustReports.Pdf(Sheet(),Fonts(),DateTime.Now)),excel:()=>A.SalaryTrustReports.Excel(Sheet(),trust)),
                    ButtonFor("تصدير Excel",()=>_=SaveFile(reportName,"xlsx",()=>A.SalaryTrustReports.Excel(Sheet(),trust),owner:Window.GetWindow(grid))));
                DockPanel.SetDock(actions,Dock.Top);body.Children.Add(actions);body.Children.Add(new SectionDivider());body.Children.Add(grid);Tab("أمانات الرواتب",body);
            }
            for(int i=0;i<members.Count;i++){
                var member=members[i];
                var fields=ProfileGrid([], ("الحقل","Label",1),("القيمة","Value",1.6));
                var basics=new A.StaffField[]{new("الرتبة",member.Rank),
                    new("الرقم الإحصائي",member.Stat),new("الرقم الموحّد في الملاك",member.Unified)};
                fields.ItemsSource=basics.Concat(facts[i].OtherFields)
                    .Where(f=>!string.IsNullOrWhiteSpace(f.Value)).DistinctBy(f=>(Arabic.Key(f.Label),f.Value)).ToList();
                var preview=PreviewButton("تقرير الملاك - "+member.Name,()=>Task.Run(()=>A.StaffReportPdf.Generate(member,Fonts(),Logo(),DateTime.Now)),
                    caption:"معاينة تقرير الملاك");
                var pane=new DockPanel();DockPanel.SetDock(preview,Dock.Top);pane.Children.Add(preview);pane.Children.Add(new SectionDivider());pane.Children.Add(fields);
                Tab(members.Count==1?"الملاك":"ملاك "+(string.IsNullOrWhiteSpace(member.Stat)?(i+1).ToString():member.Stat),pane);
                staffTabs.Add((TabItem)tabs.Items[tabs.Items.Count-1],i);
            }
            if(salaries.Length>1 && salaryMonths!=null){
                var current=Choices(salaries.Select(m=>m.Month));
                var earlier=new ComboBox();
                var changes=ProfileGrid([],("البند","Title",1.2),("السابق","Before",1),("الحالي","After",1),("الفرق","Difference",1));
                var message=Text("",14,true);
                void Compare(){
                    changes.ItemsSource=null;
                    if(current.SelectedItem is not string selected || earlier.SelectedItem is not string prior){
                        message.Text="لا يوجد شهر أقدم للمقارنة.";return;
                    }
                    var pair=salaries.Where(m=>m.Month==selected||m.Month==prior).ToArray();
                    if(pair.Length!=2 || pair.Any(m=>m.Ambiguous)){
                        message.Text="تعذّرت المقارنة لوجود أكثر من راتب بالاسم نفسه.";return;
                    }
                    var record=new A.PersonProfile(A.PersonProfiles.Key(profile.Name),profile.Name,pair,null);
                    var rows=A.PersonProfiles.Changes(record,selected);
                    message.Text=rows.Count==0?"لا توجد تغييرات بين الشهرين.":"";
                    changes.ItemsSource=rows;
                }
                void SelectPrior(){
                    if(current.SelectedItem is not string selected)return;
                    earlier.ItemsSource=salaries.Where(m=>A.MonthNames.SortKey(m.Month)<A.MonthNames.SortKey(selected))
                        .OrderByDescending(m=>A.MonthNames.SortKey(m.Month)).Select(m=>m.Month).ToArray();
                    earlier.SelectedIndex=earlier.Items.Count==0?-1:0;Compare();
                }
                current.SelectedIndex=salaryIndex;
                earlier.SelectionChanged+=(_,_)=>Compare();
                current.SelectionChanged+=(_,_)=>{salaryMonths.SelectedIndex=current.SelectedIndex;SelectPrior();};
                salaryMonths.SelectionChanged+=(_,_)=>current.SelectedIndex=salaryMonths.SelectedIndex;
                SelectPrior();
                var comparison=new DockPanel();
                var selectors=Bar(Labeled("شهر الراتب",current,210),Labeled("مقارنة مع",earlier,210),message);
                DockPanel.SetDock(selectors,Dock.Top);
                comparison.Children.Add(selectors);comparison.Children.Add(SectionDivider.Above(changes));
                Tab("المقارنة",comparison);
            }
            var target=openTrust?"أمانات الرواتب":scope switch{
                Store.PersonSource.Payroll=>"الراتب",Store.PersonSource.Deductions=>"الاستقطاعات",
                Store.PersonSource.Trust=>"أمانات الرواتب",Store.PersonSource.Leave=>LeaveName,
                Store.PersonSource.Staff=>"الملاك",_=>"نظرة عامة"};
            void Switch(string destination){
                foreach(TabItem item in tabs.Items){
                    if(Equals(item.Header,destination) || destination=="الملاك" && staffTabs.ContainsKey(item)){
                        tabs.SelectedItem=item;
                        return;
                    }
                }
            }
            var tiles=new System.Windows.Controls.Primitives.UniformGrid{Columns=2};
            tiles.SizeChanged+=(_,_)=>tiles.Columns=tiles.ActualWidth<540 || tiles.Children.Count<2?1:2;
            void DrawOverview(){
                tiles.Children.Clear();
                var salary=salaries.ElementAtOrDefault(salaryIndex);
                var slip=salary?.Employee==null?null:A.PersonProfiles.Payslip(salary);
                if(salary!=null)
                    tiles.Children.Add(OverviewCard("صافي الراتب",FluentIcons.Payment,"Teal",()=>Switch("الراتب"),
                        slip?.Net is {} net?Arabic.Money(net):null,("الشهر",salary.Month),
                        ("الاستحقاق",slip?.Gross?.Value),("مراجعة",salary.Ambiguous?"أكثر من راتب بالاسم نفسه":null)));
                if(trust.Count>0)
                    tiles.Children.Add(OverviewCard("أمانات الرواتب",FluentIcons.Vault,"Violet",()=>Switch("أمانات الرواتب"),null,
                        ("المتبقي",Arabic.Money(trust.Where(t=>!t.ReviewPending).Sum(A.SalaryTrust.Remaining))),
                        ("المصروف",Arabic.Money(trust.Where(t=>!t.ReviewPending).Sum(A.SalaryTrust.Paid))),
                        ("قيد المراجعة",Arabic.Money(trust.Where(t=>t.ReviewPending).Sum(t=>t.Amount)))));
                if(deductions.Count>0 || slip?.TotalDeductions!=null)
                    tiles.Children.Add(OverviewCard("الاستقطاعات",FluentIcons.ReceiptMoney,"Amber",
                        ()=>Switch(deductions.Count>0?"الاستقطاعات":"الراتب"),slip?.TotalDeductions?.Value,
                        ("الشهر",salary?.Month),("مراجعة",salary?.Ambiguous==true?"تكرّر الاسم في هذا الشهر":null),
                        ("قيود كل الأشهر المؤكدة",attributed.Length.ToString())));
                if(members.Count>0){
                    var member=members.Count==1 && repeated.Length==0?members[0]:null;
                    tiles.Children.Add(OverviewCard("الملاك",FluentIcons.Person,"Blue",()=>Switch("الملاك"),null,
                        ("الرقم الإحصائي",member?.Stat),("اسم الأم",member?.Mother),
                        ("عدد السجلات",member==null?members.Count.ToString():null)));
                }
                if(profile.Leave.Count>0)
                    tiles.Children.Add(OverviewCard(LeaveName,FluentIcons.CalendarClock,"Teal",()=>Switch(LeaveName),null,
                        ("عدد الدفعات",profile.Leave.Count.ToString()),("المستلم",Arabic.Money(profile.Leave.Sum(p=>p.Amount)))));
            }
            if(salaryMonths!=null){
                var period=Choices(salaries.Select(m=>m.Month));
                period.SelectedIndex=salaryIndex;
                period.SelectionChanged+=(_,_)=>salaryMonths.SelectedIndex=period.SelectedIndex;
                salaryMonths.SelectionChanged+=(_,_)=>{period.SelectedIndex=salaryMonths.SelectedIndex;DrawOverview();};
                overview.Children.Add(Bar(Labeled("شهر الراتب",period,220)));
            }
            if(payrollId.Changes.Count>0)
                overview.Children.Add(ProfileCard("اختلاف الرقم الموحّد بين أشهر الرواتب",payrollId.Changes));
            else if(payrollId.Number!=null)
                overview.Children.Add(ProfileCard("الرقم الموحّد من الرواتب",[new(payrollId.NumberMonth!,payrollId.Number)]));
            if(repeated.Length>0)
                overview.Children.Add(Text("تكرّر الاسم في الرواتب · "+string.Join("، ",repeated)+" · راجع السجلات في تبويب الراتب.",14,true));
            overview.Children.Add(tiles);
            DrawOverview();
            overview.Children.Add(Text("اختر بطاقة لعرض التفاصيل · المبالغ بالدينار العراقي",13));
            Switch(target);
            var panel=new DockPanel();

            panel.SetResourceReference(System.Windows.Documents.TextElement.ForegroundProperty,"DeskInk");
            var title=Text(profile.Name,21,true);
            var symbol=Glyph(FluentIcons.Person);
            symbol.FontSize=26;
            symbol.SetResourceReference(Control.ForegroundProperty,"DeskPrimaryText");
            var avatar=new Border{Width=52,Height=52,CornerRadius=new CornerRadius(16),Child=symbol,Margin=new Thickness(0,0,14,0)};
            avatar.SetResourceReference(Border.BackgroundProperty,"DeskPrimaryFill");
            var heading=new DockPanel{Margin=new Thickness(8,6,8,10)};
            heading.Children.Add(avatar);
            var close=ButtonFor("إغلاق",window.Close);
            SetButtonIcon(close,FluentIcons.Dismiss,36);
            DockPanel.SetDock(close,Dock.Right);
            heading.Children.Add(close);
            DockPanel.SetDock(badge,Dock.Right);heading.Children.Add(badge);
            heading.Children.Add(Column(title,workplace));
            var top=Column(heading,identity);DockPanel.SetDock(top,Dock.Top);panel.Children.Add(top);panel.Children.Add(tabs);
            tabs.SelectionChanged+=(_,e)=>{if(ReferenceEquals(e.OriginalSource,tabs))RefreshIdentity();};
            RefreshIdentity();
            System.Windows.Automation.AutomationProperties.SetName(window,"ملف المنتسب · "+profile.Name);
            window.Content=panel;
            if(capture!=null){
                await window.Dispatcher.InvokeAsync(()=>window.UpdateLayout(),System.Windows.Threading.DispatcherPriority.ApplicationIdle);
                if(identity.IsVisible && identity.Content is Grid cards && cards.ActualWidth>=470 &&
                    (cards.ColumnDefinitions.Count!=2 || cards.Children.Cast<FrameworkElement>().Any(c=>c.ActualWidth<200)))
                    throw new InvalidOperationException("لم تظهر بيانات الملاك والعائلة جنباً إلى جنب.");
                capture((FrameworkElement)window.Content);
            }
        }
        if(capture!=null){
            window.Show();
            try{await Load();}finally{window.Close();}
        }else{
            window.ContentRendered+=OnFirstRender;
            async void OnFirstRender(object? sender,EventArgs args){
                window.ContentRendered-=OnFirstRender;
                try{await Load();}
                catch(Exception ex){if(window.IsVisible)window.Content=DialogBody(Column(Text(hit.Name,21,true),Text("تعذّر فتح الملف. "+ex.Message)));}
            }
            window.ShowDialog();
        }
    }
}
