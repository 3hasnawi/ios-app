using System.Windows;
using System.Windows.Controls;
using A=SalaryDesktop.Core;

namespace AnbarPayroll.Desktop;
public partial class MainWindow
{
    async Task OpenPerson(Store.SearchResult hit,Action<FrameworkElement>? capture=null,Func<bool>? current=null,bool openTrust=false)
    {
        var revision=store.Active;
        var window=new ActionWindow{Owner=this,Title=hit.Name,WindowStartupLocation=WindowStartupLocation.CenterOwner,
            Width=Math.Min(900,SystemParameters.WorkArea.Width*.94),Height=Math.Min(690,SystemParameters.WorkArea.Height*.94),
            MinWidth=350,MinHeight=280,FlowDirection=FlowDirection.RightToLeft,
            Content=Box(Column(Text(hit.Name,21,true),Text("جارٍ فتح ملف المنتسب…")))};
        async Task Load(){
            var profile=await Task.Run(()=>store.EmployeeDetails(hit.Name));
            if(!window.IsVisible)return;
            if(current?.Invoke()==false || revision!=store.Active || (!SearchIsOpen&&page!=SearchName)){window.Close();return;}
            var ledger=profile.Trust;var trust=ledger.Entries;var header=profile.Header;
            var members=profile.Staff;var deductions=profile.Deductions;
            var tabs=new TabControl();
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
            var facts=members.Select(A.StaffProfileFacts.Read).ToArray();
            var staffTabs=new Dictionary<TabItem,int>();
            int salaryIndex=0;
            var workplace=Text("",14);
            workplace.SetResourceReference(TextBlock.ForegroundProperty,"DeskBrandSecondaryText");
            var identity=new ContentControl{HorizontalContentAlignment=HorizontalAlignment.Stretch};
            void RefreshIdentity(){
                int index=members.Count==1?0:-1;
                if(tabs.SelectedItem is TabItem tab && staffTabs.TryGetValue(tab,out var selectedRecord))index=selectedRecord;
                var roster=index>=0?facts[index]:null;
                string? fromPay=salaries.ElementAtOrDefault(salaryIndex)?.Employee?.Workplace;
                string? place=tabs.SelectedItem is TabItem t && staffTabs.ContainsKey(t)?roster?.Workplace:fromPay;
                workplace.Text="محل العمل  ·  "+ProfileValue(string.IsNullOrWhiteSpace(place)?roster?.Workplace:place);
                identity.Content=ProfileIdentity(roster,members.Count>1);
            }
            if(salaries.Length>0){
                var months=Choices(salaries.Select(m=>m.Month));if(SelectedMonth is {} selected && salaries.Any(m=>m.Month==selected.Name))months.SelectedItem=selected.Name;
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
                var actions=Bar(months,preview,image,refund);DockPanel.SetDock(actions,Dock.Top);pane.Children.Add(actions);pane.Children.Add(new SectionDivider());
                var summary=new StackPanel();
                pane.Children.Add(new ScrollViewer{Content=summary,VerticalScrollBarVisibility=ScrollBarVisibility.Auto});
                void Draw(){
                    salaryIndex=months.SelectedIndex;
                    if(salaryIndex<0)return;
                    var m=salaries[salaryIndex];
                    preview.IsEnabled=image.IsEnabled=refund.IsEnabled=m.Employee!=null;
                    summary.Children.Clear();RefreshIdentity();
                    if(m.Employee is not {} employee){summary.Children.Add(Text("أكثر من راتب بالاسم نفسه في هذا الشهر",14));return;}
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
                months.SelectionChanged+=(_,_)=>Draw();Draw();Tab("الملخص",pane);
            }
            if(deductions.Count>0){
                var grid=ProfileGrid([2], ("الشهر","Month",1),("جهة التنفيذ","Agency",1.3),("المبلغ","Value",.7),("رقم وتاريخ الإضبارة","Reference",1.4));
                grid.ItemsSource=deductions;
                var preview=ButtonFor("كشف استقطاعات المنتسب",()=>Guard(()=>OpenEmployee(grid.SelectedItem as Deduction??deductions[0],Window.GetWindow(grid),deductions)),FluentIcons.Eye);
                PrintPreviewShortcut.Enable(preview);
                var pane=new DockPanel();DockPanel.SetDock(preview,Dock.Top);pane.Children.Add(preview);pane.Children.Add(new SectionDivider());pane.Children.Add(grid);
                Tab("الاستقطاعات",pane);
            }
            if(profile.Leave.Count>0){
                var grid=ProfileGrid([0], ("المبلغ المستلم (د.ع)","Money",1),("الشهر","Month",1),("السنة","Year",.7),("الرتبة","Rank",.8),("الملاحظات","Note",1.4));
                grid.ItemsSource=profile.Leave.OrderByDescending(r=>r.Year).Select(r=>new{Money=Arabic.Money(r.Amount),r.Month,r.Year,r.Rank,r.Note});
                Tab(LeaveName,SectionDivider.Above(grid));
            }
            if(trust.Count>0){
                var grid=ProfileGrid([1], ("الشهر","Month",1),("المبلغ","Amount",.8),("الحالة","Status",.9),("تاريخ الصرف","Date",.9),("الملاحظات","Note",1.4));
                grid.ItemsSource=trust.Select(e=>new{Month=A.SalaryTrust.MonthLabel(e.Year,e.Month),Amount=Arabic.Money(e.Amount),Status=A.SalaryTrust.PaymentStatus(e),Date=e.ImportedPaymentDate??string.Join("، ",e.Payments.Select(p=>p.BookDate)),Note=string.Join(" · ",new[]{e.CaseStatus,e.Note}.Where(x=>x.Length>0).Distinct())});
                var body=new DockPanel();var sum=Text("مجموع الأمانات　"+Arabic.Money(trust.Sum(e=>(decimal)e.Amount)),16,true);string reportName="كشف أمانات الرواتب - "+profile.Name;
                A.ReportSheet Sheet()=>A.SalaryTrustReports.Sheet(ledger,trust,header,"كل الأشهر","كل الحالات",profile.Name);
                var actions=Bar(sum,PreviewButton(reportName,()=>Task.Run(()=>A.SalaryTrustReports.Pdf(Sheet(),Fonts(),DateTime.Now)),excel:()=>A.SalaryTrustReports.Excel(Sheet(),trust)),
                    ButtonFor("تصدير Excel",()=>_=SaveFile(reportName,"xlsx",()=>A.SalaryTrustReports.Excel(Sheet(),trust),owner:Window.GetWindow(grid))));
                DockPanel.SetDock(actions,Dock.Top);body.Children.Add(actions);body.Children.Add(new SectionDivider());body.Children.Add(grid);Tab("أمانات الرواتب",body);
            }
            for(int i=0;i<members.Count;i++){
                var member=members[i];
                var fields=ProfileGrid([], ("الحقل","Label",1),("القيمة","Value",1.6));
                var basics=new A.StaffField[]{new("الرتبة",member.Rank),
                    new("الرقم الإحصائي",member.Stat),new("الرقم الموحد",member.Unified)};
                fields.ItemsSource=basics.Concat(facts[i].OtherFields)
                    .Where(f=>!string.IsNullOrWhiteSpace(f.Value)).DistinctBy(f=>(Arabic.Key(f.Label),f.Value)).ToList();
                var preview=PreviewButton("تقرير الملاك - "+member.Name,()=>Task.Run(()=>A.StaffReportPdf.Generate(member,Fonts(),Logo(),DateTime.Now)),
                    caption:"معاينة تقرير الملاك");
                var pane=new DockPanel();DockPanel.SetDock(preview,Dock.Top);pane.Children.Add(preview);pane.Children.Add(new SectionDivider());pane.Children.Add(fields);
                Tab(members.Count==1?"الملاك":"ملاك "+(string.IsNullOrWhiteSpace(member.Stat)?(i+1).ToString():member.Stat),pane);
                staffTabs.Add((TabItem)tabs.Items[tabs.Items.Count-1],i);
            }
            var target=openTrust?"أمانات الرواتب":hit.Leave?LeaveName:hit.Payroll?"الملخص":hit.Deductions?"الاستقطاعات":hit.Staff?"الملاك":"أمانات الرواتب";
            foreach(TabItem item in tabs.Items)if(Equals(item.Header,target)){tabs.SelectedItem=item;break;}
            var panel=new DockPanel();
            var title=Text(profile.Name,22);title.SetResourceReference(TextBlock.ForegroundProperty,"DeskBrandText");
            var banner=Box(Column(title,workplace),"DeskBrandSurface");banner.Padding=new Thickness(14,7,14,8);
            var top=Column(banner,identity);DockPanel.SetDock(top,Dock.Top);panel.Children.Add(top);panel.Children.Add(tabs);
            tabs.SelectionChanged+=(_,e)=>{if(ReferenceEquals(e.OriginalSource,tabs))RefreshIdentity();};
            RefreshIdentity();
            window.Title=profile.Name;window.Content=panel;
            if(capture!=null){
                await window.Dispatcher.InvokeAsync(()=>window.UpdateLayout(),System.Windows.Threading.DispatcherPriority.ApplicationIdle);
                if(identity.Content is Grid cards && cards.ActualWidth>=470 &&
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
                catch(Exception ex){if(window.IsVisible)window.Content=Box(Column(Text(hit.Name,21,true),Text("تعذّر فتح الملف. "+ex.Message)));}
            }
            window.ShowDialog();
        }
    }
}
