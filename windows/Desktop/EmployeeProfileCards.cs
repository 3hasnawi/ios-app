using System.Windows;
using System.Windows.Controls;
using A=SalaryDesktop.Core;

namespace AnbarPayroll.Desktop;

public partial class MainWindow
{
    static string ProfileValue(string? value) => string.IsNullOrWhiteSpace(value) ? "غير مسجّل" : value.Trim();

    static Border ProfileCard(string title, IEnumerable<A.ProfileLine> lines, bool highlightFirst=false, bool monetary=false)
    {
        var body=Column(Text(title,15,true));
        int index=0;
        foreach(var field in lines){
            var row=new Grid{Margin=new Thickness(0,5,0,0)};
            row.ColumnDefinitions.Add(new(){Width=new GridLength(2,GridUnitType.Star)});
            row.ColumnDefinitions.Add(new(){Width=new GridLength(3,GridUnitType.Star)});
            var label=Text(field.Title,13);
            label.SetResourceReference(TextBlock.ForegroundProperty,"DeskDim");
            var value=Text(ProfileValue(field.Value),14,monetary);
            if(index++==0 && highlightFirst)value.SetResourceReference(TextBlock.ForegroundProperty,"DeskAlertInk");
            value.Margin=new Thickness(6,0,6,0);
            if(field.Title=="IBAN")value.FlowDirection=FlowDirection.LeftToRight;
            Grid.SetColumn(value,1);row.Children.Add(label);row.Children.Add(value);body.Children.Add(row);
        }
        var card=Box(body);card.Padding=new Thickness(12,8,12,10);
        return card;
    }

    // Use the actual available width of this group, including when the scrollbar appears.
    static Grid ProfileColumns(params FrameworkElement[] cards)
    {
        var grid=new Grid();
        foreach(var card in cards)grid.Children.Add(card);
        int columns=0;
        void Arrange(double width){
            int count=width>=cards.Length*235 ? cards.Length : width>=470 ? 2 : 1;
            if(columns==count)return;
            columns=count;grid.ColumnDefinitions.Clear();grid.RowDefinitions.Clear();
            for(int i=0;i<count;i++)grid.ColumnDefinitions.Add(new());
            for(int i=0;i<cards.Length;i++){
                if(i%count==0)grid.RowDefinitions.Add(new(){Height=GridLength.Auto});
                Grid.SetRow(cards[i],i/count);Grid.SetColumn(cards[i],i%count);
            }
        }
        Arrange(800);grid.SizeChanged+=(_,e)=>Arrange(e.NewSize.Width);
        return grid;
    }

    static FrameworkElement ProfileMetric(string title,string? amount,bool primary=false)
    {
        var label=Text(title,13);
        var value=Text(ProfileValue(amount),19,true);
        if(primary){
            label.SetResourceReference(TextBlock.ForegroundProperty,"DeskBrandSecondaryText");
            value.SetResourceReference(TextBlock.ForegroundProperty,"DeskBrandText");
        }
        var card=Box(Column(label,value),primary?"DeskBrandSurface":"DeskReviewSurface");
        card.Padding=new Thickness(12,6,12,8);
        return card;
    }

    static FrameworkElement ProfileIdentity(A.StaffProfileFacts? facts,bool ambiguous)
    {
        if(ambiguous)return Text("يوجد أكثر من سجل ملاك بهذا الاسم. اختر سجل الملاك لعرض بياناته.",13);
        if(facts==null)return ProfileColumns(ProfileCard("الحالة في الملاك",[new("الحالة","لا يوجد سجل مطابق")]),
            ProfileCard("المعلومات العائلية",[new("اسم الأم","")]));
        var status=new List<A.ProfileLine>{new("الحالة",facts.Status)};
        if(facts.Date.Length>0 || facts.DateLabel!="تاريخ الحالة")status.Add(new(facts.DateLabel,facts.Date));
        var family=new List<A.ProfileLine>{new("اسم الأم",facts.Mother)};
        if(facts.Spouse.Length>0)family.Add(new("اسم الزوجة / الزوج",facts.Spouse));
        return ProfileColumns(ProfileCard("الحالة في الملاك",status,facts.HighlightStatus),ProfileCard("المعلومات العائلية",family));
    }

    static Button OverviewCard(string title,string icon,string tone,Action open,string? amount,params (string Key,string? Value)[] fields)
    {
        var header=new DockPanel();
        var symbol=Glyph(icon);
        symbol.SetResourceReference(Control.ForegroundProperty,"DeskCardInk"+tone);
        var tile=new Border{Child=symbol,Width=32,Height=32,CornerRadius=new CornerRadius(10),Margin=new Thickness(0,0,10,0)};
        tile.SetResourceReference(Border.BackgroundProperty,"DeskCardFill"+tone);
        header.Children.Add(tile);
        var arrow=Glyph(FluentIcons.ChevronLeft);
        arrow.FontSize=14;
        DockPanel.SetDock(arrow,Dock.Right);
        header.Children.Add(arrow);
        header.Children.Add(Text(title,16,true));
        var content=Column(header);
        if(!string.IsNullOrEmpty(amount)){
            var total=Text(amount,23,true);
            total.Margin=new Thickness(0,6,0,0);
            total.SetResourceReference(TextBlock.ForegroundProperty,"DeskCardInk"+tone);
            content.Children.Add(total);
        }
        foreach(var (key,value) in fields){
            if(string.IsNullOrWhiteSpace(value))continue;
            var row=new DockPanel{Margin=new Thickness(0,7,0,0)};
            var label=Text(key,13);
            label.Margin=new Thickness(0,0,10,0);
            label.SetResourceReference(TextBlock.ForegroundProperty,"DeskDim");
            row.Children.Add(label);
            var number=Text(value,14,true);
            number.TextAlignment=TextAlignment.Right;
            row.Children.Add(number);
            content.Children.Add(row);
        }
        var button=new Button{Content=content,MinHeight=169,Padding=new Thickness(16,12,16,12),
            Margin=new Thickness(6),HorizontalContentAlignment=HorizontalAlignment.Stretch};
        button.SetResourceReference(Control.BackgroundProperty,"DeskSoft");
        button.SetResourceReference(Control.BorderBrushProperty,"DeskLine");
        button.Resources["GlassButtonRadius"]=new CornerRadius(17);
        System.Windows.Automation.AutomationProperties.SetName(button,title);
        button.Click+=(_,_)=>open();
        return button;
    }
}
