using System.IO;
using System.Windows;
using System.Windows.Controls;
using Microsoft.Win32;
using A=SalaryDesktop.Core;

namespace AnbarPayroll.Desktop;

public partial class MainWindow
{
    async Task MobileTaxDesk()
    {
        var revision=store.Active;
        var generationAtOpen=generation;
        bool Current()=>generationAtOpen==generation && page==TaxName && revision==store.Active;
        try{
            var source=revision==null?null:await Task.Run(()=>store.Snapshot());
            if(!Current())return;
            var rows=A.MobileTaxLedger.Read(source?.SettingsPlists.GetValueOrDefault(A.BankReconciliation.SettingsKey));
            var latest=MonthlyApproval.Read(source).Where(r=>r.Period>202611).GroupBy(r=>r.Period).Select(g=>g.Last()).ToArray();
            foreach(var r in latest){
                rows.Remove(r.Period);
                if(r.CancelledAt==null && r.Tax!=null)rows.Add(r.Period,r.Tax);
            }
            var keys=rows.Keys.ToArray();
            var selectable=keys;
            string Label(int key)=>A.SalaryTrust.MonthLabel(key/100,key%100);
            var start=Choices(keys.Select(Label));var end=Choices(keys.Select(Label));end.SelectedIndex=keys.Length-1;
            var years=keys.Select(k=>k/100).Distinct().ToArray();
            var year=Choices(new[]{"كل السنوات"}.Concat(years.Select(y=>y.ToString())));
            string[] headers=["ت","الشهر","المبلغ الكلي","صندوق الشهداء ٣٪","حساب البنك","ضريبة ١٫٨٪","الطابع المالي","الطابع العدلي","صافي عراق الجوال"];
            var grid=GridViewWithAmounts(Enumerable.Range(2,headers.Length-2).ToArray(), headers.Select((h,i)=>(h,"["+i+"]",i==0?.4:i==1?1.45:1)).ToArray());
            var info=Text("",14);
            string monthStatus="";
            if(SelectedMonth is {} selected && !rows.ContainsKey(selected.Key) && source!=null){
                var record=source.Months.FirstOrDefault(m=>m.Name==selected.Name);
                bool missing=record==null || record.EmployeeCount==0 || (record.Summary!=null &&
                    !A.TemplateLetterPdf.Summary(source,selected.Name).Keys.Any(A.FoodContractReport.Applies));
                monthStatus=missing?$"كشف عراق الجوال غير متوفر لشهر {selected.Name}.":$"لا يوجد قيد محفوظ لشهر {selected.Name}. يُثبّت المبلغ عند اعتماد الدفعة الشاملة.";
            }
            Statement? report=null;
            var preview=ButtonFor("معاينة الكشف",()=>{if(report!=null)new ReportWindow(report){Owner=this}.ShowDialog();},FluentIcons.Eye,true);
            PrintPreviewShortcut.Enable(preview);
            var import=ButtonFor("استيراد السجل السابق",async ()=>{
                var file=new OpenFileDialog{Filter="Excel (*.xlsx)|*.xlsx"};
                if(file.ShowDialog(this)!=true)return;
                try{
                    var data=await InspectImport(()=>A.MobileTaxLedger.Import(file.FileName));
                    if(revision!=store.Active)throw new IOException("تغيرت البيانات أثناء قراءة الملف. أعد الاستيراد.");
                    int count=data.Count(r=>!rows.ContainsKey(r.Period));
                    if(count==0){Status.Text="كل أشهر الملف محفوظة مسبقاً.";return;}
                    if(!Form("استيراد أمانات ضريبية",Text(Path.GetFileName(file.FileName)),Text($"تُضاف {count} أشهر تاريخية بقيمها المسجّلة. تبقى الأشهر المحفوظة بقيمها الأصلية.")))return;
                    await Working(()=>store.ImportMobileTax(revision,data),"حُفظت الأشهر ضمن النسخة الاحتياطية.",()=>{Reload(preservePeriod:true);ShowPage(page);},"import");
                }catch(Exception ex){Error(ex);}
            },FluentIcons.DocumentArrowDown);
            void Draw(){
                var first=start.SelectedIndex;var last=end.SelectedIndex;
                var filtered=first>=0 && last>=first && last<selectable.Length?selectable[first..(last+1)].Select(k=>rows[k]).ToArray():[];
                var display=filtered.Select((r,i)=>new object?[]{i+1,Label(r.Period)}.Concat(r.Amounts().Cast<object?>()).ToArray()).ToList();
                if(filtered.Length>0)display.Add(new object?[]{null,"مجموع الفترة"}.Concat(Enumerable.Range(0,7).Select(c=>(object?)filtered.Sum(r=>r.Amounts()[c]))).ToArray());
                grid.ItemsSource=display.Select(r=>r.Select(v=>v is decimal d?Arabic.WholeDinars(d):v?.ToString()??"").ToArray()).ToList();
                preview.IsEnabled=filtered.Length>0;
                report=null;
                if(filtered.Length>0){
                    string startMonth=Label(selectable[first]),endMonth=Label(selectable[last]);
                    string period=first==last?startMonth:$"من {startMonth} إلى {endMonth}";
                    string title=$"شركة عراق الجوال عقد الاطعام المرقم 3 في 20/6/2022 · {period}";
                    report=new Statement(source==null?"قسم الحسابات":A.ReportSheet.HeaderFor(source),
                        [new Sheet(TaxName,title,headers,display,8,0,ShowTotal:false)]){WideTable=true,WholeDinarAmounts=true};
                }
                info.Text=keys.Length==0?"لا توجد أشهر محفوظة. يُضاف مبلغ عراق الجوال بعد اعتماد الدفعة الشاملة للشهر، ويمكن استيراد السجل السابق.":last<first?"اختر نهاية بعد بداية الفترة.":$"عدد الأشهر　{filtered.Length}";
            }
            year.SelectionChanged+=(_,_)=>{
                int y=year.SelectedIndex<=0?0:years[year.SelectedIndex-1];
                selectable=keys.Where(k=>y==0||k/100==y).ToArray();
                var labels=selectable.Select(Label).ToArray();
                start.ItemsSource=labels;
                end.ItemsSource=labels;
                start.SelectedIndex=labels.Length==0?-1:0;
                end.SelectedIndex=labels.Length-1;
            };
            start.SelectionChanged+=(_,_)=>Draw();end.SelectionChanged+=(_,_)=>Draw();
            var dock=new DockPanel();var top=Column(CommandRow(preview,import),FilterBar(("السنة",year,1),("من شهر",start,1),("إلى شهر",end,1)));
            foreach(var r in latest.Where(r=>r.CancelledAt!=null && r.Tax!=null))top.Children.Add(Text(r.Month+" · بانتظار إعادة الاعتماد"));
            if(monthStatus.Length>0)top.Children.Add(Text(monthStatus,14));
            DockPanel.SetDock(top,Dock.Top);dock.Children.Add(top);DockPanel.SetDock(info,Dock.Bottom);dock.Children.Add(info);
            dock.Children.Add(new SectionDivider());dock.Children.Add(grid);CanvasArea.Children.Add(dock);Draw();
        }catch(Exception ex){if(Current())Error(ex);}
    }
}
