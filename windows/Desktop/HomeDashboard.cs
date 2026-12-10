using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Media;
using System.Windows.Media.Animation;
using System.Windows.Threading;
using A=SalaryDesktop.Core;

namespace AnbarPayroll.Desktop;

public partial class MainWindow
{
    string? homeMonth;
    int homePinPage;

    static Button HomeAction(string title,Action action,string icon="",bool selected=false)
    {
        var button=ButtonFor(title,action,icon,selected);
        if(icon.Length>0 && button.Content is StackPanel label && label.Children[0] is CenteredIcon glyph)
            AlignBatchIcon(glyph);
        button.Padding=new Thickness(7,3,7,3);
        button.Margin=new Thickness(2);
        return button;
    }

    static DockPanel HomeHeading(string title,UIElement actions)
    {
        var row=new DockPanel();
        DockPanel.SetDock(actions,Dock.Right);
        row.Children.Add(actions);
        row.Children.Add(Text(title,16,true));
        return row;
    }

    static StackPanel HomePager(int page,int pages,string section,Action<int> change)
    {
        var bar=new StackPanel{Orientation=Orientation.Horizontal,VerticalAlignment=VerticalAlignment.Center};
        if(pages<=1)return bar;
        foreach(int step in new[]{-1,1}){
            if(step==1)bar.Children.Add(Text($"{page+1} / {pages}",12));
            string label=(step<0?"السابق":"التالي")+" · "+section;
            var button=HomeAction(label,()=>change(page+step));
            SetButtonIcon(button,step<0?FluentIcons.ChevronRight:FluentIcons.ChevronLeft,32);button.ToolTip=label;
            button.IsEnabled=page+step>=0 && page+step<pages;
            bar.Children.Add(button);
        }
        return bar;
    }

    void OpenHomeDirectory(Button anchor)
    {
        var menu=new ContextMenu{PlacementTarget=anchor,Placement=PlacementMode.Bottom,FlowDirection=FlowDirection.RightToLeft};
        var edit=new MenuItem{Header="تخصيص كشوفي المثبتة"};
        edit.Click+=(_,_)=>EditPins();menu.Items.Add(edit);menu.Items.Add(new Separator());
        foreach(var card in Cards){
            var item=new MenuItem{Header=card.Name,ToolTip=card.Desc,Icon=ReportSymbol(card.Icon,card.Tone,20)};
            item.Click+=(_,_)=>OpenReportCard(card.Name);menu.Items.Add(item);
        }
        menu.IsOpen=true;
    }

    static CenteredIcon ReportSymbol(string symbol,string tone,double size)
    {
        var icon=Glyph(symbol);
        icon.Width=icon.Height=icon.FontSize=size;
        icon.SetResourceReference(Control.ForegroundProperty,"DeskCardInk"+tone);
        return icon;
    }

    static Button HomeIcon(string label,string icon,Action action)
    {
        var button=HomeAction(label,action);
        SetButtonIcon(button,icon,28);
        button.ToolTip=label;
        return button;
    }

    static string HomeRankGroup(string rank) => A.FundReport.CategoryOf(rank) switch {
        0=>"ضباط",
        1=>"موظفون",
        3=>"عقود",
        _=>A.PayrollAnalysis.Normalize(rank).StartsWith("مفوض",StringComparison.Ordinal)?"مفوضون":"مراتب"
    };

    Border ReviewCard(string section,string icon,IReadOnlyList<HomeReview> cases,string? empty)
    {
        int index=0;
        var timer=new DispatcherTimer{Interval=TimeSpan.FromSeconds(5)};
        var frame=new Grid();
        frame.ColumnDefinitions.Add(new(){Width=GridLength.Auto});
        frame.ColumnDefinitions.Add(new(){Width=new GridLength(1,GridUnitType.Star)});
        frame.ColumnDefinitions.Add(new(){Width=GridLength.Auto});
        var title=Text("",16,true);
        var position=Text("",12);
        position.SetResourceReference(TextBlock.ForegroundProperty,"TextFillColorSecondaryBrush");
        var header=new DockPanel();
        DockPanel.SetDock(position,Dock.Right);
        header.Children.Add(position);
        var headingIcon=Glyph(icon,besideText:true);AlignBatchIcon(headingIcon);
        header.Children.Add(Bar(headingIcon,Text(section,14,true)));

        var priorityLabel=Text("",12);
        var dot=new Border{Width=6,Height=6,CornerRadius=new CornerRadius(3),Margin=new Thickness(0,0,IconLabelGap,0),
            VerticalAlignment=VerticalAlignment.Center};
        var priority=Bar(dot,priorityLabel);
        priority.Visibility=Visibility.Collapsed;
        var note=Text("",12);
        note.Visibility=Visibility.Collapsed;
        var count=Text("",21,true);
        var unit=Text("",12);
        count.TextAlignment=unit.TextAlignment=TextAlignment.Center;
        unit.SetResourceReference(TextBlock.ForegroundProperty,"TextFillColorSecondaryBrush");
        var total=Column(count,unit);
        total.Margin=new Thickness(6,0,0,0);
        total.VerticalAlignment=VerticalAlignment.Center;
        total.Visibility=Visibility.Collapsed;
        var content=new Grid();
        content.ColumnDefinitions.Add(new(){Width=new GridLength(1,GridUnitType.Star)});
        content.ColumnDefinitions.Add(new(){Width=GridLength.Auto});
        var labels=Column(title,priority,note);
        labels.VerticalAlignment=VerticalAlignment.Center;
        content.Children.Add(labels);
        Grid.SetColumn(total,1);content.Children.Add(total);
        var subject=HomeAction(section,()=>{if(cases.Count>0)Guard(cases[index].Open);});
        subject.HorizontalContentAlignment=HorizontalAlignment.Stretch;
        subject.Background=Brushes.Transparent;
        subject.BorderThickness=new Thickness(0);
        subject.Content=content;
        Grid.SetColumn(subject,1);frame.Children.Add(subject);

        var body=Column(header,frame);body.VerticalAlignment=VerticalAlignment.Center;
        var surface=new Grid();
        var sheen=new Border{CornerRadius=new CornerRadius(14),IsHitTestVisible=false};
        if(!SystemParameters.HighContrast)sheen.SetResourceReference(Border.BackgroundProperty,"GlassSheen");
        surface.Children.Add(sheen);
        body.Margin=new Thickness(8,4,8,4);
        surface.Children.Add(body);
        var card=Box(surface,"DeskReviewSurface");
        card.Padding=new Thickness(0);
        card.CornerRadius=new CornerRadius(15);
        var previous=HomeIcon("السابق · "+section,FluentIcons.ChevronRight,()=>Move(-1));
        var next=HomeIcon("التالي · "+section,FluentIcons.ChevronLeft,()=>Move(1));
        foreach(var arrow in new[]{previous,next}){
            arrow.Width=arrow.Height=30;
            arrow.Resources["GlassButtonRadius"]=new CornerRadius(15);
        }
        Grid.SetColumn(next,2);
        frame.Children.Add(previous);frame.Children.Add(next);
        previous.VerticalAlignment=next.VerticalAlignment=VerticalAlignment.Center;
        previous.Visibility=next.Visibility=cases.Count>1?Visibility.Visible:cases.Count==1?Visibility.Hidden:Visibility.Collapsed;

        void Restart(){
            timer.Stop();
            if(cases.Count>1 && card.IsLoaded && !card.IsMouseOver && !card.IsKeyboardFocusWithin)
                timer.Start();
        }
        void Display(){
            if(cases.Count==0){
                subject.IsEnabled=false;title.Text=empty??"لا توجد حالات تستدعي المراجعة.";
                return;
            }
            var item=cases[index];
            var (caption,tone)=item.Priority switch{
                ReviewPriority.High=>("أولوية عالية","SystemFillColorCriticalBrush"),
                ReviewPriority.Attention=>("تحتاج مراجعة","SystemFillColorCautionBrush"),
                _=>("للاطلاع","AccentTextFillColorPrimaryBrush")
            };
            priority.Visibility=Visibility.Visible;
            dot.SetResourceReference(Border.BackgroundProperty,tone);
            priorityLabel.SetResourceReference(TextBlock.ForegroundProperty,tone);
            priorityLabel.Text=caption;
            title.Text=item.Title;
            note.Text=item.Note;
            note.Visibility=item.Note.Length>0?Visibility.Visible:Visibility.Collapsed;
            total.Visibility=item.Count.HasValue?Visibility.Visible:Visibility.Collapsed;
            string detail=item.Note;
            if(item.Count is int number){
                count.Text=Arabic.Money(number);
                bool plural=number%100 is >=3 and <=10;
                unit.Text=item.Section==ReviewSection.Agencies?(plural?"جهات":"جهة"):(plural?"حالات":"حالة");
                detail=count.Text+" "+unit.Text;
            }
            position.Text=$"{index+1} من {cases.Count}";
            AutomationProperties.SetName(subject,item.Title);
            AutomationProperties.SetAutomationId(subject,"HomeReview-"+item.Key);
            AutomationProperties.SetHelpText(subject,caption+" · "+detail);
            subject.ToolTip=item.Title+" · "+detail;
        }
        void Move(int step){
            if(cases.Count<2)return;
            index=(index+step+cases.Count)%cases.Count;
            Display();
            if(InterfaceMotion.Enabled){
                var offset=new TranslateTransform();
                content.RenderTransform=offset;
                var duration=TimeSpan.FromMilliseconds(140);
                var ease=new CubicEase{EasingMode=EasingMode.EaseOut};
                offset.BeginAnimation(TranslateTransform.XProperty,new DoubleAnimation(step*6,0,duration){EasingFunction=ease,FillBehavior=FillBehavior.Stop});
                content.BeginAnimation(OpacityProperty,new DoubleAnimation(.86,1,duration){EasingFunction=ease,FillBehavior=FillBehavior.Stop});
            }
            Restart();
        }
        timer.Tick+=(_,_)=>{if(IsActive && card.IsVisible)Move(1);};
        card.Loaded+=(_,_)=>Restart();
        card.Unloaded+=(_,_)=>timer.Stop();
        card.MouseEnter+=(_,_)=>timer.Stop();
        card.MouseLeave+=(_,_)=>Restart();
        card.IsKeyboardFocusWithinChanged+=(_,_)=>Restart();
        Display();
        return card;
    }

    async Task Home()
    {
        var month=SelectedMonth;
        var revision=store.Active;
        if(homeMonth!=month?.Name){homeMonth=month?.Name;homePinPage=0;}
        var board=new Grid();
        board.RowDefinitions.Add(new(){Height=GridLength.Auto});
        board.RowDefinitions.Add(new(){Height=new GridLength(1,GridUnitType.Star)});
        var metrics=new Grid();
        foreach(double weight in new[]{1d,1d,.68})
            metrics.ColumnDefinitions.Add(new(){Width=new GridLength(weight,GridUnitType.Star)});
        TextBlock Metric(string label,string icon){
            var caption=Text(label,13);caption.SetResourceReference(TextBlock.ForegroundProperty,"DeskBrandSecondaryText");
            var glyph=Glyph(icon,besideText:true);AlignBatchIcon(glyph);glyph.SetResourceReference(Control.ForegroundProperty,"DeskBrandSecondaryText");
            var value=Text("—",22,true);value.SetResourceReference(TextBlock.ForegroundProperty,"DeskBrandText");
            // نحجز عرضاً مساوياً للأيقونة في الطرف المقابل ليبقى الرقم تحت منتصف النص.
            caption.Margin=new Thickness(0,0,glyph.Width+IconLabelGap,0);
            var heading=new StackPanel{Orientation=Orientation.Horizontal,HorizontalAlignment=HorizontalAlignment.Center};
            heading.Children.Add(glyph);heading.Children.Add(caption);
            value.TextAlignment=TextAlignment.Center;
            value.TextWrapping=TextWrapping.NoWrap;
            var amount=new Viewbox{Child=value,HorizontalAlignment=HorizontalAlignment.Center,
                Stretch=Stretch.Uniform,StretchDirection=StretchDirection.DownOnly};
            var cell=new Border{Child=Column(heading,amount),Padding=new Thickness(12,0,12,0),
                BorderThickness=new Thickness(metrics.Children.Count==0?0:1,0,0,0)};
            cell.SetResourceReference(Border.BorderBrushProperty,"DeskBrandLine");
            Grid.SetColumn(cell,metrics.Children.Count);metrics.Children.Add(cell);
            return value;
        }
        var deduction=Metric("إجمالي الاستقطاعات",FluentIcons.ReceiptMoney);
        var bank=Metric("مجموع كشف البنك",FluentIcons.BuildingBank);
        var employees=Metric("عدد المنتسبين",FluentIcons.People);
        AutomationProperties.SetAutomationId(employees,"HomeEmployeeCount");
        string[] labels=["ضباط","مفوضون","مراتب","موظفون","عقود"];
        string[] icons=[FluentIcons.Star,FluentIcons.ChevronDoubleUp,FluentIcons.ChevronUp,FluentIcons.Briefcase,FluentIcons.DocumentBriefcase];
        var ranks=new UniformGrid{Columns=labels.Length,Rows=1};
        var rankMenus=new ContextMenu[labels.Length];
        var counts=labels.Select((label,i)=>{
            var count=Text("—",14,true);
            var menu=new ContextMenu{FlowDirection=FlowDirection.RightToLeft,Placement=PlacementMode.Bottom};
            rankMenus[i]=menu;
            var chip=HomeAction("الرتب · "+label,()=>{if(menu.HasItems)menu.IsOpen=true;});
            chip.Background=Brushes.Transparent;
            chip.BorderThickness=new Thickness(0);chip.SetResourceReference(Control.ForegroundProperty,"DeskBrandText");
            var symbol=Glyph(icons[i],besideText:true);AlignBatchIcon(symbol);symbol.SetResourceReference(Control.ForegroundProperty,"DeskBrandText");
            var caption=Text(label,13);caption.SetResourceReference(TextBlock.ForegroundProperty,"DeskBrandText");
            count.SetResourceReference(TextBlock.ForegroundProperty,"DeskBrandText");count.Margin=new Thickness(4,0,4,0);
            var line=new StackPanel{Orientation=Orientation.Horizontal};
            line.Children.Add(symbol);line.Children.Add(caption);line.Children.Add(count);
            chip.Content=line;
            chip.ToolTip="تفاصيل الرتب · "+label;
            menu.PlacementTarget=chip;
            ranks.Children.Add(chip);
            return count;
        }).ToArray();
        metrics.Margin=new Thickness(0,5,0,8);
        var rankRow=new Border{Child=ranks,BorderThickness=new Thickness(0,1,0,0)};
        rankRow.SetResourceReference(Border.BorderBrushProperty,"DeskBrandLine");
        var summary=Column(metrics,rankRow);
        var banner=Box(summary);
        banner.SetResourceReference(Border.BackgroundProperty,"DeskBrandSurface");
        banner.CornerRadius=new CornerRadius(16);
        banner.Padding=new Thickness(6,5,6,3);
        if(revision==null)summary.Children.Add(BackupLocationButton(false));
        board.Children.Add(banner);

        var panes=new Grid();Grid.SetRow(panes,1);board.Children.Add(panes);
        panes.ColumnDefinitions.Add(new(){Width=new GridLength(1.24,GridUnitType.Star)});
        panes.ColumnDefinitions.Add(new(){Width=new GridLength(1,GridUnitType.Star)});
        panes.RowDefinitions.Add(new());
        panes.RowDefinitions.Add(new(){Height=new GridLength(0)});
        var pinArea=new DockPanel();
        static Grid PaneHeading(string title)
        {
            var row=new Grid{MinHeight=34};
            row.ColumnDefinitions.Add(new());
            row.ColumnDefinitions.Add(new(){Width=GridLength.Auto});
            row.ColumnDefinitions.Add(new());
            var caption=Text(title,16,true);
            caption.TextAlignment=TextAlignment.Center;
            Grid.SetColumn(caption,1);
            row.Children.Add(caption);
            return row;
        }
        var heading=PaneHeading("كشوفي المثبتة");
        var directory=HomeIcon("دليل الكشوف وتخصيصها",FluentIcons.Navigation,()=>{});
        directory.Click+=(_,_)=>OpenHomeDirectory(directory);
        directory.HorizontalAlignment=HorizontalAlignment.Right;
        Grid.SetColumn(directory,2);
        heading.Children.Add(directory);
        var pager=new ContentControl{HorizontalAlignment=HorizontalAlignment.Left,VerticalAlignment=VerticalAlignment.Center};
        heading.Children.Add(pager);
        DockPanel.SetDock(heading,Dock.Top);pinArea.Children.Add(heading);
        pinArea.Children.Add(new SectionDivider());
        var tileArea=new Grid();pinArea.Children.Add(tileArea);
        var pinPane=new Border{Child=pinArea,Margin=new Thickness(4)};
        panes.Children.Add(pinPane);
        var reviews=new UniformGrid{Rows=3,Columns=1};
        AutomationProperties.SetAutomationId(reviews,"HomeReviewCards");
        var reviewLayout=new DockPanel();
        var reviewHeading=PaneHeading("حالات المراجعة");
        DockPanel.SetDock(reviewHeading,Dock.Top);reviewLayout.Children.Add(reviewHeading);
        reviewLayout.Children.Add(new SectionDivider());
        var reviewBody=new Grid();
        var loadingReviews=new DataLoadingState("جارٍ تحميل الحالات…");
        reviewBody.Children.Add(reviews);reviewBody.Children.Add(loadingReviews);
        reviewLayout.Children.Add(reviewBody);
        var reviewPane=new Border{Child=reviewLayout,Margin=new Thickness(4)};
        Grid.SetColumn(reviewPane,1);panes.Children.Add(reviewPane);

        int pinCapacity=0,columns=0;
        double scale=1+appearance.Level*.05;
        double tileHeight=40*scale;
        void DrawPins(){
            int pages=Math.Max(1,(pins.Count+pinCapacity-1)/pinCapacity);
            homePinPage=Math.Clamp(homePinPage,0,pages-1);
            pager.Content=HomePager(homePinPage,pages,"الكشوف",p=>{homePinPage=p;DrawPins();});
            tileArea.Children.Clear();
            if(pins.Count==0){tileArea.Children.Add(Text("افتح قائمة الكشوف واختر «تخصيص كشوفي المثبتة».",14));return;}
            var tiles=new Grid{VerticalAlignment=VerticalAlignment.Top};
            for(int col=0;col<columns;col++)tiles.ColumnDefinitions.Add(new());
            int shown=Math.Min(pinCapacity,pins.Count-homePinPage*pinCapacity);
            foreach(var name in pins.Skip(homePinPage*pinCapacity).Take(pinCapacity)){
                var card=Cards.First(c=>c.Name==name);
                var button=HomeAction(name,()=>OpenReportCard(name));
                button.HorizontalContentAlignment=HorizontalAlignment.Stretch;
                button.SetResourceReference(Control.BackgroundProperty,"DeskSoft");
                button.Resources["GlassButtonRadius"]=new CornerRadius(15);
                var label=Text(name,14,true);label.TextAlignment=TextAlignment.Center;label.TextWrapping=TextWrapping.NoWrap;label.TextTrimming=TextTrimming.CharacterEllipsis;
                var badge=new Border{
                    Width=30,Height=30,CornerRadius=new CornerRadius(8),
                    Child=ReportSymbol(card.Icon,card.Tone,20)
                };
                badge.SetResourceReference(Border.BackgroundProperty,"DeskCardFill"+card.Tone);
                var fittedBadge=new Viewbox{Child=badge,StretchDirection=StretchDirection.DownOnly,
                    VerticalAlignment=VerticalAlignment.Center,HorizontalAlignment=HorizontalAlignment.Center};
                var row=new Grid();
                row.ColumnDefinitions.Add(new(){Width=new GridLength(32)});
                row.ColumnDefinitions.Add(new(){Width=new GridLength(1,GridUnitType.Star)});
                row.ColumnDefinitions.Add(new(){Width=new GridLength(32)});
                Grid.SetColumn(label,1);row.Children.Add(fittedBadge);row.Children.Add(label);
                button.Content=row;button.Height=tileHeight;button.ToolTip=name+" · "+card.Desc;
                AutomationProperties.SetAutomationId(button,"HomePin-"+PinIds[name]);
                int at=tiles.Children.Count;
                if(at%columns==0)tiles.RowDefinitions.Add(new(){Height=GridLength.Auto});
                Grid.SetRow(button,at/columns);Grid.SetColumn(button,at%columns);
                if(at==shown-1 && at%columns==0)Grid.SetColumnSpan(button,columns);
                tiles.Children.Add(button);
            }
            tileArea.Children.Add(tiles);
        }
        tileArea.SizeChanged+=(_,_)=>{
            int nextColumns=tileArea.ActualWidth>=315*scale?2:1;
            int rows=Math.Max(1,(int)(tileArea.ActualHeight/(40*scale+4)));
            int nextCapacity=nextColumns*rows;
            double height=Math.Clamp(Math.Floor(tileArea.ActualHeight/rows)-4,30*scale,58*scale);
            if(nextCapacity==pinCapacity && nextColumns==columns && height==tileHeight)return;
            pinCapacity=nextCapacity;columns=nextColumns;tileHeight=height;DrawPins();
        };
        void DrawReviews(IReadOnlyList<HomeReview> items,string? empty=null,string? agencyEmpty=null){
            loadingReviews.Visibility=Visibility.Collapsed;
            reviews.Children.Clear();
            void Add(ReviewSection section,string title,string icon,string? hint=null)=>reviews.Children.Add(
                ReviewCard(title,icon,items.Where(item=>item.Section==section).ToArray(),hint??empty));
            Add(ReviewSection.Payroll,"الرواتب",FluentIcons.Money);
            Add(ReviewSection.Deductions,"الاستقطاعات",FluentIcons.ReceiptMoney);
            Add(ReviewSection.Agencies,"جهات التنفيذ",FluentIcons.Scales,agencyEmpty);
        }
        if(month is not {Key:>0} || revision==null)DrawReviews([],"اختر شهراً لعرض الحالات.");
        // تظل اللوحتان قابلتين للوصول حتى عند تصغير نافذة ويندوز وتكبير خط النظام.
        var viewport=new Grid();
        viewport.Children.Add(new Viewbox{Stretch=Stretch.Uniform,StretchDirection=StretchDirection.DownOnly,Child=board});
        void Fit(){
            bool stacked=CanvasArea.ActualWidth<720*scale && CanvasArea.ActualHeight>=520*scale;
            board.Width=Math.Max((stacked?560:710)*scale,CanvasArea.ActualWidth);
            board.Height=Math.Max((stacked?740:530)*scale,CanvasArea.ActualHeight);
            Grid.SetColumnSpan(pinPane,stacked?2:1);Grid.SetColumnSpan(reviewPane,stacked?2:1);
            Grid.SetRow(reviewPane,stacked?1:0);Grid.SetColumn(reviewPane,stacked?0:1);
            panes.RowDefinitions[1].Height=stacked?new GridLength(1.25,GridUnitType.Star):new GridLength(0);
        }
        viewport.SizeChanged+=(_,_)=>Fit();Fit();CanvasArea.Children.Add(viewport);
        bool Current()=>CanvasArea.Children.Contains(viewport) && SelectedMonth?.Name==month?.Name && store.Active==revision;
        if(month is not {Key:>0} || revision==null)return;
        try{
            var totals=await Task.Run(()=>store.Summary(new(Year:month.Key/100,Month:month.Key%100)));
            if(!Current())return;
            deduction.Text=Arabic.Money(totals.Total)+" د.ع";
            var figures=await MonthFigures(revision,month.Name);
            if(!Current())return;
            if(figures.summary!=null){
                bank.Text=Arabic.Money(figures.summary.BankTotal)+" د.ع";
                var buckets=await Task.Run(()=>{
                    return figures.snapshot.Employees.Where(e=>e.Month==month.Name)
                        .GroupBy(e=>e.Rank.Trim()).Select(g=>new {Rank=g.Key,Count=g.Count(),Category=HomeRankGroup(g.Key)})
                        .OrderBy(g=>A.RankOrder.Rank(g.Rank)).ThenBy(g=>g.Rank,StringComparer.Ordinal).ToLookup(g=>g.Category);
                });
                if(!Current())return;
                employees.Text=Arabic.Money(buckets.SelectMany(g=>g).Sum(r=>r.Count));
                for(int i=0;i<counts.Length;i++){
                    var ranksInGroup=buckets[labels[i]];
                    counts[i].Text=Arabic.Money(ranksInGroup.Sum(r=>r.Count));
                    foreach(var row in ranksInGroup){
                        var name=row.Rank.Length==0?"رتبة غير مسجلة":row.Rank;
                        rankMenus[i].Items.Add(new MenuItem{Header=Text(name+"　"+Arabic.Money(row.Count)),Focusable=false});
                    }
                }
            }
        }catch(Exception ex){if(Current())Status.Text=ex.Message;}
        if(!Current())return;
        try{
            var previous=months.FirstOrDefault(m=>m.Key>0&&m.Key<month.Key);
            var data=await HomeReviewData(revision,month,previous);
            if(!Current())return;
            A.SalaryReviewResult? audit=null;
            if(data.Salary){
                try{audit=await Audit(month.Name);}
                catch(Exception ex){if(Current())Status.Text=ex.Message;}
            }
            if(Current())DrawReviews(HomeReviewItems(month,previous,data.Alerts,data.Salary,audit,data.Deductions),
                agencyEmpty:data.Deductions.Blocked?"تحتاج مقارنة الجهات إلى شهرين متحققين من الاستقطاعات.":null);
        }catch(Exception ex){
            if(Current()){DrawReviews([],"تعذّر تحميل حالات المراجعة.");Status.Text=ex.Message;}
        }
    }
}
