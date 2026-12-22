using System.IO;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Input;
using A=SalaryDesktop.Core;

namespace AnbarPayroll.Desktop;
public partial class MainWindow
{
    sealed record RefundEntry(RefundBatch Batch,string Source,string Detail,decimal Total,string Period,string Search)
    {
        public string Heading {get;init;}="";
        public string Day=>Batch.Date.ToString("dd");
        public bool Draft=>Batch.ArchiveId=="draft";
        public string AutomationId=>"RefundBatch-"+(Draft?"draft":Batch.Id);
        public string Amount=>Arabic.Money(Total)+" د.ع";
        public string Description=>$"{Batch.Date:yyyy/MM/dd} · {Source} · {Detail} · {Amount}"+(Draft?" · مسودة":"");
    }

    static string RefundKey(string text)=>Arabic.Key(text.Replace('-','/').Replace("٬","").Replace(",",""));
    static RefundEntry[] RefundEntries(IEnumerable<RefundBatch> history)
        =>history.OrderByDescending(b=>b.Date).ThenByDescending(b=>b.ArchiveId=="draft").Select(b=>{
            string source=string.IsNullOrWhiteSpace(b.Source)?"إعادة مبالغ":b.Source;
            string detail=(string.IsNullOrWhiteSpace(b.Payer)?"":b.Payer+" · ")+b.People.Count+" مستفيد";
            decimal total=b.People.Sum(p=>(decimal)p.Amount);
            string period=Arabic.Months[b.Date.Month-1]+" "+b.Date.Year;
            string key=RefundKey($"{source} {detail} {period} {b.Date:yyyy/MM/dd} {b.Date:dd/MM/yyyy} {total} "+
                (b.ArchiveId=="draft"?"مسودة ":"")+string.Join(" ",b.People.Select(p=>p.Name)));
            return new RefundEntry(b,source,detail,total,period,key);
        }).ToArray();

    static A.ReportSheet RefundRegisterSheet(A.BackupSnapshot source,IReadOnlyList<RefundEntry> entries,string query)
    {
        A.ReportColumn[] cols=[new("ت",5,A.ReportColumnKind.Serial),new("تاريخ الإعادة",16,A.ReportColumnKind.Text),
            new("مصدر الإعادة",27,A.ReportColumnKind.Text),new("الدافع",26,A.ReportColumnKind.Text),
            new("المستفيدون",12,A.ReportColumnKind.Text),new("المبلغ بالدينار",21,A.ReportColumnKind.Amount)];
        return new(A.ReportSheet.HeaderFor(source),"دفعات الإعادة · كل الأشهر"+(query.Length==0?"":" · "+query),cols,
            entries.Select(e=>new[]{"",e.Batch.Date.ToString("yyyy/MM/dd"),(e.Draft?"مسودة · ":"")+e.Source,
                e.Batch.Payer,e.Batch.People.Count.ToString(),""}).ToArray(),entries.Select(e=>e.Total).ToArray());
    }

    static string[] RefundMonths(A.BackupSnapshot source)=>source.Months.Where(m=>m.EmployeeCount>0)
        .Select(m=>m.Name).Distinct().OrderByDescending(m=>Arabic.Period(m)).ToArray();

    string refundQuery="";
    void RefundHistory(A.BackupSnapshot source,RefundEntry[] entries)
    {
        CanvasArea.Children.Clear();
        TransferActions.Children.Clear();
        var dock=new DockPanel{Margin=new Thickness(12,2,12,6)};
        CanvasArea.Children.Add(dock);
        var count=Text("",15);
        count.SetResourceReference(TextBlock.ForegroundProperty,"DeskDim");
        var label=Bar(Glyph(FluentIcons.CalendarLtr,true),Text("دفعات الإعادة",17,true),count);
        label.VerticalAlignment=VerticalAlignment.Center;
        var query=new TextBox{Padding=new Thickness(36,5,14,5),MinHeight=38};
        const string hint="بحث بالمصدر أو المستفيد أو التاريخ";
        AutomationProperties.SetName(query,hint);
        var prompt=Text(hint,14);
        prompt.TextWrapping=TextWrapping.NoWrap;prompt.TextTrimming=TextTrimming.CharacterEllipsis;
        prompt.Margin=new Thickness(36,0,12,0);prompt.IsHitTestVisible=false;
        prompt.SetResourceReference(TextBlock.ForegroundProperty,"DeskDim");
        var lens=Glyph(FluentIcons.Search);lens.IsHitTestVisible=false;
        lens.HorizontalAlignment=HorizontalAlignment.Left;lens.Margin=new Thickness(10,0,0,0);
        var search=new Grid{Margin=new Thickness(6,0,6,0),MaxWidth=430};
        search.Children.Add(query);search.Children.Add(lens);search.Children.Add(prompt);
        var toolbar=new DockPanel{Margin=new Thickness(4,6,4,6)};
        var actions=new StackPanel{Orientation=Orientation.Horizontal,VerticalAlignment=VerticalAlignment.Center};
        DockPanel.SetDock(actions,Dock.Right);toolbar.Children.Add(actions);
        toolbar.Children.Add(label);
        var strip=new StackPanel();
        DockPanel.SetDock(strip,Dock.Top);dock.Children.Add(strip);
        strip.Children.Add(toolbar);
        var list=new ListBox{BorderThickness=new Thickness(0),Background=System.Windows.Media.Brushes.Transparent,
            ItemTemplate=(DataTemplate)FindResource("RefundCard"),ItemContainerStyle=(Style)FindResource("RefundItem"),
            HorizontalContentAlignment=HorizontalAlignment.Stretch};
        AutomationProperties.SetName(list,"دفعات الإعادة");
        VirtualizingPanel.SetIsVirtualizing(list,true);
        VirtualizingPanel.SetVirtualizationMode(list,VirtualizationMode.Recycling);
        VirtualizingPanel.SetScrollUnit(list,ScrollUnit.Pixel);
        ScrollViewer.SetHorizontalScrollBarVisibility(list,ScrollBarVisibility.Disabled);
        var empty=Text("",16,true);empty.HorizontalAlignment=HorizontalAlignment.Center;
        empty.SetResourceReference(TextBlock.ForegroundProperty,"DeskDim");
        var area=new Grid();area.Children.Add(list);area.Children.Add(empty);dock.Children.Add(area);
        RefundEntry[] matches=[];
        var print=PreviewButton("دفعات الإعادة",()=>{
            var snapshot=matches;var term=query.Text.Trim();
            return Task.Run(()=>A.ReportPdf.Generate([RefundRegisterSheet(source,snapshot,term)],Fonts(),DateTime.Now));
        },caption:"معاينة الدفعات الظاهرة وطباعتها");
        SetButtonIcon(print,FluentIcons.Eye,36);
        print.ToolTip="معاينة الدفعات الظاهرة وطباعتها (Ctrl+P)";
        actions.Children.Add(print);
        if(!entries.Any(r=>r.Draft)){
            var available=RefundMonths(source);
            var csv=OptionsButton(menu=>{
                menu.Items.Add(new MenuItem{Header="اختر شهر الرواتب",IsEnabled=false});
                foreach(string m in available)MenuAction(menu,m,()=>_=RecoverRefund(source,m));
            });
            csv.Content=ButtonFor("استرجاع CSV",()=>{},FluentIcons.ChevronDown).Content;
            AutomationProperties.SetName(csv,"استرجاع CSV");
            csv.IsEnabled=available.Length>0;actions.Children.Add(csv);
            actions.Children.Add(ButtonFor("مسودة جديدة",()=>Guard(()=>{
                var payer=A.TransferPreparation.Payer(source);
                var initial=new RefundBatch(Guid.NewGuid().ToString().ToUpperInvariant(),"",
                    A.BankReconciliation.BaghdadDay(DateTimeOffset.UtcNow),payer.Name,payer.Iban,[],ArchiveId:"draft");
                if(RefundMetadata(this,initial,"مسودة جديدة") is {} draft)_=StartRefundDraft(source,draft);
            }),FluentIcons.Add,true));
        }
        // Move the search field below the toolbar on narrow screens.
        void ArrangeSearch(){
            bool wide=strip.ActualWidth>=820;
            var host=wide?(Panel)toolbar:strip;
            if(search.Parent==host){
                if(!wide)search.Width=Math.Min(410,Math.Max(160,strip.ActualWidth-12));
                return;
            }
            (search.Parent as Panel)?.Children.Remove(search);
            search.HorizontalAlignment=wide?HorizontalAlignment.Stretch:HorizontalAlignment.Left;
            search.Width=wide?double.NaN:Math.Min(410,Math.Max(160,strip.ActualWidth-12));
            if(wide){DockPanel.SetDock(label,Dock.Left);toolbar.Children.Add(search);}
            else strip.Children.Add(search);
        }
        strip.SizeChanged+=(_,_)=>ArrangeSearch();
        list.AddHandler(Button.ClickEvent,new RoutedEventHandler((_,e)=>{
            if(e.OriginalSource is Button {Tag:"OpenRefund",DataContext:RefundEntry row})
                Guard(()=>OpenRefund(source,row.Batch,entries));
        }));
        list.PreviewKeyDown+=(_,e)=>{
            if(e.Key==Key.Enter && list.IsKeyboardFocused && list.SelectedItem is RefundEntry entry){
                e.Handled=true;Guard(()=>OpenRefund(source,entry.Batch,entries));
            }
        };
        void Filter(){
            refundQuery=query.Text;
            var key=RefundKey(refundQuery);
            string last="";
            matches=entries.Where(r=>key.Length==0 || r.Search.Contains(key,StringComparison.Ordinal)).Select(r=>{
                if(last==r.Period)return r;
                last=r.Period;return r with{Heading=last};
            }).ToArray();
            list.ItemsSource=matches;
            count.Text="  "+matches.Length;
            print.Visibility=matches.Length==0?Visibility.Collapsed:Visibility.Visible;
            prompt.Visibility=query.Text.Length==0?Visibility.Visible:Visibility.Collapsed;
            empty.Text=key.Length==0?"لا توجد دفعات إعادة":"لا توجد دفعات مطابقة";
            empty.Visibility=matches.Length==0?Visibility.Visible:Visibility.Collapsed;
            if(matches.Length>0)list.ScrollIntoView(matches[0]);
        }
        query.Text=refundQuery;query.TextChanged+=(_,_)=>Filter();
        query.PreviewKeyDown+=(_,e)=>{
            if(e.Key==Key.Enter && matches.Length>0){e.Handled=true;Guard(()=>OpenRefund(source,matches[0].Batch,entries));}
            else if(e.Key==Key.Escape && query.Text.Length>0){query.Clear();e.Handled=true;}
        };
        Filter();
    }
}
