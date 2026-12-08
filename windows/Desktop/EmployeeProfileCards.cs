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
            if(index++==0 && highlightFirst)value.SetResourceReference(TextBlock.ForegroundProperty,"SystemFillColorCriticalBrush");
            value.Margin=new Thickness(6,0,6,0);
            if(field.Title=="IBAN")value.FlowDirection=FlowDirection.LeftToRight;
            Grid.SetColumn(value,1);row.Children.Add(label);row.Children.Add(value);body.Children.Add(row);
        }
        var card=Box(body,"DeskSoft");card.Padding=new Thickness(12,8,12,10);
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
        var label=Text(title+" (د.ع)",13);
        var value=Text(ProfileValue(amount),19,true);
        if(primary){
            label.SetResourceReference(TextBlock.ForegroundProperty,"DeskBrandSecondaryText");
            value.SetResourceReference(TextBlock.ForegroundProperty,"DeskBrandText");
        }
        var card=Box(Column(label,value),primary?"DeskBrandSurface":"DeskSoft");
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
}
