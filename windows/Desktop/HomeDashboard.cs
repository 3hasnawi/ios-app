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
        if(icon.Length>0 && button.Content is StackPanel label && label.Children[0] is TextBlock glyph)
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
            button.Content=step<0?"❯":"❮";button.ToolTip=label;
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
            var item=new MenuItem{Header=card.Name,ToolTip=card.Desc};
            item.Click+=(_,_)=>Activate(card.Name);menu.Items.Add(item);
        }
        menu.IsOpen=true;
    }

    static Button HomeIcon(string label,string icon,Action action)
    {
        var button=HomeAction(label,action);
        var glyph=Glyph(icon);
        glyph.FlowDirection=FlowDirection.LeftToRight;
        AlignBatchIcon(glyph);
        button.Padding=new Thickness(2);
        button.Content=glyph;
        button.MinWidth=28;
        button.MinHeight=28;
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
        var detail=Text("",13);
        var position=Text("",12);position.FlowDirection=FlowDirection.LeftToRight;
        var header=new DockPanel();
        DockPanel.SetDock(position,Dock.Right);
        header.Children.Add(position);
        var priorityLabel=Text("",12,true);
        var headingIcon=Glyph(icon);AlignBatchIcon(headingIcon);
        header.Children.Add(Bar(headingIcon,Text(section,14,true)));
        var content=Column(priorityLabel,title,detail);
        priorityLabel.Visibility=Visibility.Collapsed;
        var subject=HomeAction(section,()=>{if(cases.Count>0)Guard(cases[index].Open);});
        subject.HorizontalContentAlignment=HorizontalAlignment.Stretch;
        subject.Background=Brushes.Transparent;
        subject.BorderThickness=new Thickness(0);
        subject.Content=content;
        var viewport=new Border{Child=subject,ClipToBounds=true,CornerRadius=new CornerRadius(5),
            BorderThickness=new Thickness(3,0,0,0),Margin=new Thickness(3,3,3,0)};
        viewport.SetResourceReference(Border.BackgroundProperty,"SolidBackgroundFillColorTertiaryBrush");
        Grid.SetColumn(viewport,1);
        frame.Children.Add(viewport);
        var body=Column(header,frame);body.VerticalAlignment=VerticalAlignment.Center;
        var card=Box(body);
        card.Padding=new Thickness(9,6,9,6);
        var previous=HomeIcon("السابق · "+section,"\uE76C",()=>Move(-1));
        var next=HomeIcon("التالي · "+section,"\uE76B",()=>Move(1));
        Grid.SetColumn(next,2);
        frame.Children.Add(previous);frame.Children.Add(next);
        previous.VerticalAlignment=next.VerticalAlignment=VerticalAlignment.Center;
        previous.Visibility=next.Visibility=cases.Count>1?Visibility.Visible:Visibility.Collapsed;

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
            priorityLabel.Visibility=Visibility.Visible;
            viewport.SetResourceReference(Border.BorderBrushProperty,tone);
            priorityLabel.SetResourceReference(TextBlock.ForegroundProperty,tone);
            priorityLabel.Text=caption;
            title.Text=item.Title;detail.Text=item.Detail;
            position.Text=$"{index+1} / {cases.Count}";
            AutomationProperties.SetName(subject,item.Title);
            AutomationProperties.SetAutomationId(subject,"HomeReview-"+item.Key);
            AutomationProperties.SetHelpText(subject,caption+" · "+item.Detail);
            subject.ToolTip=item.Title+" · "+item.Detail;
        }
        void Move(int step){
            if(cases.Count<2)return;
            index=(index+step+cases.Count)%cases.Count;
            Display();
            if(SystemParameters.ClientAreaAnimation && !SystemParameters.HighContrast){
                var offset=new TranslateTransform();
                content.RenderTransform=offset;
                var duration=TimeSpan.FromMilliseconds(220);
                var ease=new CubicEase{EasingMode=EasingMode.EaseOut};
                offset.BeginAnimation(TranslateTransform.XProperty,new DoubleAnimation(step*16,0,duration){EasingFunction=ease,FillBehavior=FillBehavior.Stop});
                content.BeginAnimation(OpacityProperty,new DoubleAnimation(.35,1,duration){EasingFunction=ease,FillBehavior=FillBehavior.Stop});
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
        var onBand=SystemParameters.HighContrast?SystemColors.WindowTextBrush:Brushes.White;
        var bandFill=SystemParameters.HighContrast?SystemColors.WindowBrush:BrushOf("#24513F");
        var divider=SystemParameters.HighContrast?onBand:BrushOf("#557665");
        TextBlock Metric(string label,string icon){
            var caption=Text(label,13);caption.Foreground=onBand;
            var glyph=Glyph(icon);AlignBatchIcon(glyph);glyph.Foreground=onBand;
            var value=Text("—",22,true);value.Foreground=onBand;
            var cell=new Border{Child=Column(Bar(glyph,caption),value),Padding=new Thickness(12,0,12,0),
                BorderBrush=divider,BorderThickness=new Thickness(metrics.Children.Count==0?0:1,0,0,0)};
            Grid.SetColumn(cell,metrics.Children.Count);metrics.Children.Add(cell);
            return value;
        }
        var deduction=Metric("إجمالي الاستقطاعات","\uE8FD");
        var bank=Metric("مجموع كشف البنك","\uE825");
        var employees=Metric("عدد المنتسبين","\uE716");
        AutomationProperties.SetAutomationId(employees,"HomeEmployeeCount");
        string[] labels=["ضباط","مفوضون","مراتب","موظفون","عقود"];
        string[] icons=["\uE734","","","\uE8D4","\uE8A5"];
        var ranks=new UniformGrid{Columns=labels.Length,Rows=1};
        var rankMenus=new ContextMenu[labels.Length];
        var counts=labels.Select((label,i)=>{
            var count=Text("—",14,true);
            var menu=new ContextMenu{FlowDirection=FlowDirection.RightToLeft,Placement=PlacementMode.Bottom};
            rankMenus[i]=menu;
            var chip=HomeAction("الرتب · "+label,()=>{if(menu.HasItems)menu.IsOpen=true;});
            chip.Background=bandFill;
            chip.BorderThickness=new Thickness(0);chip.Foreground=onBand;
            FrameworkElement symbol;
            if(i is 1 or 2){
                var stripe=new System.Windows.Shapes.Path{
                    Data=Geometry.Parse(i==1?"M1,6 L7,1 L13,6 M1,12 L7,7 L13,12":"M1,6 L7,1 L13,6"),
                    Stroke=onBand,StrokeThickness=1.5,StrokeLineJoin=PenLineJoin.Round,
                    HorizontalAlignment=HorizontalAlignment.Center,VerticalAlignment=VerticalAlignment.Center};
                symbol=new Border{Width=22,Height=22,Child=stripe};
            }else{
                var glyph=Glyph(icons[i]);AlignBatchIcon(glyph);glyph.Foreground=onBand;symbol=glyph;
            }
            var caption=Text(label,13);caption.Foreground=onBand;
            count.Foreground=onBand;count.Margin=new Thickness(4,0,4,0);
            var line=new StackPanel{Orientation=Orientation.Horizontal};
            line.Children.Add(symbol);line.Children.Add(caption);line.Children.Add(count);
            chip.Content=line;
            chip.ToolTip="تفاصيل الرتب · "+label;
            menu.PlacementTarget=chip;
            ranks.Children.Add(chip);
            return count;
        }).ToArray();
        metrics.Margin=new Thickness(0,5,0,8);
        var rankRow=new Border{Child=ranks,BorderBrush=divider,BorderThickness=new Thickness(0,1,0,0)};
        var summary=Column(metrics,rankRow);
        var banner=Box(summary);
        banner.Background=bandFill;
        banner.Padding=new Thickness(6,5,6,3);
        if(revision==null)summary.Children.Add(BackupLocationButton(false));
        board.Children.Add(banner);

        var panes=new Grid();Grid.SetRow(panes,1);board.Children.Add(panes);
        panes.ColumnDefinitions.Add(new(){Width=new GridLength(1.45,GridUnitType.Star)});
        panes.ColumnDefinitions.Add(new(){Width=new GridLength(1,GridUnitType.Star)});
        panes.RowDefinitions.Add(new());
        panes.RowDefinitions.Add(new(){Height=new GridLength(0)});
        var pinArea=new DockPanel();
        var pinActions=new StackPanel{Orientation=Orientation.Horizontal};
        var directory=HomeIcon("دليل الكشوف وتخصيصها","\uE700",()=>{});
        directory.Click+=(_,_)=>OpenHomeDirectory(directory);
        pinActions.Children.Add(directory);
        var pager=new ContentControl();pinActions.Children.Add(pager);
        var heading=HomeHeading("كشوفي المثبتة",pinActions);
        heading.MinHeight=34;
        DockPanel.SetDock(heading,Dock.Top);pinArea.Children.Add(heading);
        var tileArea=new Grid();pinArea.Children.Add(tileArea);
        var pinPane=new Border{Child=pinArea,Margin=new Thickness(4)};
        panes.Children.Add(pinPane);
        var reviews=new UniformGrid{Rows=3,Columns=1};
        AutomationProperties.SetAutomationId(reviews,"HomeReviewCards");
        var reviewLayout=new DockPanel();
        var reviewHeading=Text("حالات المراجعة",16,true);reviewHeading.MinHeight=34;
        DockPanel.SetDock(reviewHeading,Dock.Top);reviewLayout.Children.Add(reviewHeading);
        reviewLayout.Children.Add(reviews);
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
                var button=HomeAction(name,()=>Activate(name));
                button.HorizontalContentAlignment=HorizontalAlignment.Stretch;
                button.Resources["GlassButtonRadius"]=new CornerRadius(15);
                var label=Text(name,14,true);label.TextAlignment=TextAlignment.Center;label.TextWrapping=TextWrapping.NoWrap;label.TextTrimming=TextTrimming.CharacterEllipsis;
                var icon=Glyph(card.Icon);AlignBatchIcon(icon);
                icon.SetResourceReference(TextBlock.ForegroundProperty,"SystemFillColorSuccessBrush");
                var mark=Box(icon,"SystemFillColorSuccessBackgroundBrush");mark.Width=mark.Height=29;mark.VerticalAlignment=VerticalAlignment.Center;
                mark.Padding=new Thickness(1);mark.Margin=new Thickness(0);mark.CornerRadius=new CornerRadius(15);
                mark.BorderThickness=new Thickness(1);mark.SetResourceReference(Border.BorderBrushProperty,"ControlStrokeColorDefaultBrush");
                var row=new Grid();
                row.ColumnDefinitions.Add(new(){Width=new GridLength(32)});
                row.ColumnDefinitions.Add(new(){Width=new GridLength(1,GridUnitType.Star)});
                row.ColumnDefinitions.Add(new(){Width=new GridLength(32)});
                Grid.SetColumn(label,1);row.Children.Add(mark);row.Children.Add(label);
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
            reviews.Children.Clear();
            void Add(ReviewSection section,string title,string icon,string? hint=null)=>reviews.Children.Add(
                ReviewCard(title,icon,items.Where(item=>item.Section==section).ToArray(),hint??empty));
            Add(ReviewSection.Payroll,"الرواتب","\uE8C7");
            Add(ReviewSection.Deductions,"الاستقطاعات","\uE8FD");
            Add(ReviewSection.Agencies,"جهات التنفيذ","\uEC06",agencyEmpty);
        }
        DrawReviews([],month is {Key:>0}?"جارٍ تحميل الحالات…":"اختر شهراً لعرض الحالات.");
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
            if(Current())DrawReviews(HomeReviewItems(month,data.Alerts,data.Salary,audit,data.Deductions),
                agencyEmpty:data.Deductions.Blocked?"تحتاج مقارنة الجهات إلى شهرين متحققين من الاستقطاعات.":null);
        }catch(Exception ex){
            if(Current()){DrawReviews([],"تعذّر تحميل حالات المراجعة.");Status.Text=ex.Message;}
        }
    }
}
