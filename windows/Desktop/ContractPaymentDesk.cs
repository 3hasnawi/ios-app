using System.IO;
using System.Windows;
using System.Windows.Controls;
using A=SalaryDesktop.Core;

namespace AnbarPayroll.Desktop;

public partial class MainWindow
{
    async void ShowContractPayments(A.BackupSnapshot source,string month)
    {
        try{
            var people=await Task.Run(()=>store.ContractPeople(source));
            bool IsCurrent()=>page==WorkReports.ContractGuaranteeTitle && ContractPeriod==month && store.Active==Path.GetDirectoryName(source.SourcePath);
            if(!IsCurrent())return;
            var dialog=new ActionWindow{Title="كشف تسديدات منتسب · ضمان العقود ١٧٪",Owner=this,SizeToContent=SizeToContent.WidthAndHeight,
                MaxHeight=SystemParameters.WorkArea.Height*.9,WindowStartupLocation=WindowStartupLocation.CenterOwner,FlowDirection=FlowDirection.RightToLeft};
            var search=new TextBox();
            var index=people.Select(p=>new {Person=p,Key=Arabic.Match(p.Name),Caption=p.Name+"  ·  "+p.Workplace}).ToList();
            var entries=index;
            var list=new ListBox{Height=186,DisplayMemberPath="Caption"};
            var range=new RadioButton{Content="فترة محددة",Margin=new Thickness(10)};
            var all=new RadioButton{Content="كل السنوات",Margin=new Thickness(10),IsChecked=true};
            var keys=people.SelectMany(p=>p.Payments.Keys).Distinct().Order().ToList();
            var months=new List<int>();
            if(keys.Count>0)
                for(int k=keys.First();k<=keys.Last();k=k%100==12?k+89:k+1)months.Add(k);
            var from=Choices(months.Select(ContractPaymentPerson.Label));
            var to=Choices(months.Select(ContractPaymentPerson.Label));
            var dates=Bar(Labeled("من",from,220),Labeled("إلى",to,220));
            var summary=Text("",15,true);
            ContractPaymentPerson? Selected()=>list.SelectedIndex<0?null:entries[list.SelectedIndex].Person;
            int Start()=>range.IsChecked==true && from.SelectedIndex>=0?months[from.SelectedIndex]:0;
            int End()=>range.IsChecked==true && to.SelectedIndex>=0?months[to.SelectedIndex]:0;
            bool busy=false;
            Button preview=null!;
            preview=ButtonFor("معاينة الكشف",Preview,FluentIcons.Search,primary:true);
            void Refresh(){
                bool limited=range.IsChecked==true;
                dates.Visibility=limited?Visibility.Visible:Visibility.Collapsed;
                preview.IsEnabled=false;
                if(Selected() is not {} person){summary.Text=list.Items.Count==0?"لا توجد نتائج معتمدة":"اختر اسم المنتسب";return;}
                if(person.Ambiguous){summary.Text="تكرّر الاسم في الشهر نفسه. راجع القيود.";return;}
                if(limited && (Start()==0 || End()==0 || Start()>End())){summary.Text="راجع بداية الفترة ونهايتها";return;}
                var paid=person.Payments.Where(p=>!limited || (p.Key>=Start() && p.Key<=End())).ToList();
                summary.Text=paid.Count==0?"لا توجد تسديدات معتمدة في هذه الفترة":
                    "الأشهر المعتمدة  "+paid.Count+"     ·     المجموع  "+Arabic.Money(paid.Sum(p=>p.Value))+" د.ع";
                preview.IsEnabled=!busy && paid.Count>0;
            }
            async void Preview(){
                if(busy || Selected() is not {} person)return;
                var start=Start();var end=End();
                busy=true;Refresh();
                try{
                    var report=await Task.Run(()=>store.ContractPersonReport(source,person,start,end));
                    if(dialog.IsVisible && IsCurrent() && Selected()==person && Start()==start && End()==end)
                    {
                        var window=ReportWindow.ContractPreview(report);
                        window.Owner=dialog;
                        window.ShowDialog();
                    }
                }catch(Exception ex){if(dialog.IsVisible)Error(ex);}
                finally{busy=false;Refresh();}
            }
            void Filter(){
                list.SelectedIndex=-1;
                string term=Arabic.Match(search.Text);
                entries=index.Where(e=>e.Key.Contains(term)).ToList();
                list.ItemsSource=entries;
                if(entries.Count==1)list.SelectedIndex=0;
                Refresh();
            }
            list.SelectionChanged+=(_,_)=>{
                if(Selected() is {} p){
                    from.SelectedIndex=months.IndexOf(p.Payments.Keys.First());
                    to.SelectedIndex=months.IndexOf(p.Payments.Keys.Last());
                }
                Refresh();
            };
            search.TextChanged+=(_,_)=>Filter();
            from.SelectionChanged+=(_,_)=>Refresh();to.SelectionChanged+=(_,_)=>Refresh();
            range.Checked+=(_,_)=>Refresh();range.Unchecked+=(_,_)=>Refresh();
            var stack=Column(Text("الأشهر المعتمدة فقط",14),
                Labeled("بحث بالاسم",search,460),list,Bar(all,range),dates,summary,preview);
            stack.Width=490;
            dialog.Content=new ScrollViewer{Content=Box(stack),VerticalScrollBarVisibility=ScrollBarVisibility.Auto};
            dialog.Loaded+=(_,_)=>search.Focus();
            Filter();dialog.ShowDialog();
        }catch(Exception ex){Error(ex);}
    }
}
