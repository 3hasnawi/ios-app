using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Input;

namespace AnbarPayroll.Desktop;

public partial class PersonSearch : UserControl
{
    static readonly (string Title,string Icon)[] Groups=[
        ("الرواتب",FluentIcons.Money),("الاستقطاعات",FluentIcons.ReceiptMoney),
        ("الملاك",FluentIcons.People),("الأمانات",FluentIcons.Vault),("الإجازات",FluentIcons.CalendarClock)];
    internal Store.PersonSource Scope {get;private set;}
    internal event Action? Changed;
    internal event Action<Store.SearchResult>? Open;

    public PersonSearch()
    {
        InitializeComponent();
        for(int i=0;i<Groups.Length;i++){
            var (title,glyph)=Groups[i];
            int scope=i+1;
            var button=new Button{ToolTip=title,Margin=new Thickness(4,0,0,0),Padding=new Thickness(0),
                HorizontalContentAlignment=HorizontalAlignment.Center,Content=new CenteredIcon{Text=glyph,FontSize=20}};
            AutomationProperties.SetName(button,title);
            button.Click+=(_,_)=>Select((int)Scope==scope?0:scope);
            Sources.Children.Add(button);
        }
        Filter.Click+=(_,_)=>Select(Scope==0?1:0);
        ScopeTitle.Click+=(_,_)=>Select(Scope==0?1:0);
        Clear.Click+=(_,_)=>{Query.Clear();Query.Focus();};
        Query.TextChanged+=(_,_)=>{UpdateHint();Changed?.Invoke();};
        Query.GotKeyboardFocus+=(_,_)=>Pill.SetResourceReference(Border.BorderBrushProperty,"DeskAccentInk");
        Query.LostKeyboardFocus+=(_,_)=>Pill.SetResourceReference(Border.BorderBrushProperty,"DeskGlassEdge");
        PreviewKeyDown+=HandleKey;
        SizeChanged+=(_,_)=>Resize();
    }

    void Resize()
    {
        Sheet.Margin=new Thickness(24,Math.Clamp(ActualHeight*.11,16,90),24,14);
        double step=Math.Clamp((Math.Min(640,ActualWidth-48)-214)/Groups.Length,26,60);
        foreach(Button b in Sources.Children){
            double diameter=Math.Min(step-4,54);
            b.Height=b.Width=diameter;
            b.Resources["GlassButtonRadius"]=new CornerRadius(diameter/2);
        }
    }

    void Select(int n)
    {
        Scope=(Store.PersonSource)n;
        Sources.Visibility=n==0?Visibility.Collapsed:Visibility.Visible;
        ScopeTitle.Content=n==0?"كل السجلات":Groups[n-1].Title;
        for(int i=0;i<Groups.Length;i++){
            var b=(Button)Sources.Children[i];
            bool selected=n==i+1;
            b.SetResourceReference(BackgroundProperty,selected?"DeskPrimaryFill":"DeskGlassFill");
            b.SetResourceReference(ForegroundProperty,selected?"DeskPrimaryText":"DeskInk");
            AutomationProperties.SetItemStatus(b,selected?"المصدر الحالي":"");
        }
        if(n>0)InterfaceMotion.Reveal(Sources);
        UpdateHint();Query.Focus();Changed?.Invoke();
    }

    void UpdateHint()
    {
        bool empty=Query.Text.Length==0;
        Hint.Text=Scope==0?"الاسم، اسم الأم، الرقم الوظيفي أو الآيبان":"بحث في السجلات";
        Hint.Visibility=empty?Visibility.Visible:Visibility.Collapsed;
        Clear.Visibility=empty?Visibility.Collapsed:Visibility.Visible;
        ScopeTitle.Visibility=empty||Scope!=0?Visibility.Visible:Visibility.Collapsed;
    }

    void HandleKey(object sender,KeyEventArgs e)
    {
        if(Keyboard.Modifiers!=ModifierKeys.None)return;
        int n=(int)Scope;
        switch(e.Key){
            case Key.Escape when n!=0: Select(0);break;
            case Key.Tab: Select((n+1)%(Groups.Length+1));break;
            case Key.Left when n<Groups.Length: Select(n+1);break;
            case Key.Right when n>0: Select(n-1);break;
            case Key.Up: case Key.Down:
                if(Matches.Items.Count>0){
                    Matches.SelectedIndex=Math.Clamp(Matches.SelectedIndex+(e.Key==Key.Down?1:-1),0,Matches.Items.Count-1);
                    Matches.ScrollIntoView(Matches.SelectedItem);
                }
                break;
            case Key.Enter when Query.IsKeyboardFocused:
                if(!e.IsRepeat && Matches.SelectedItem is Store.SearchResult hit)Open?.Invoke(hit);
                break;
            default:return;
        }
        e.Handled=true;
    }

    internal void Present(string message,IReadOnlyList<Store.SearchResult>? hits=null)
    {
        Results.Visibility=string.IsNullOrWhiteSpace(Query.Text)?Visibility.Collapsed:Visibility.Visible;
        Feedback.Text=message;
        Feedback.Visibility=message.Length>0?Visibility.Visible:Visibility.Collapsed;
        Matches.Visibility=hits is {Count:>0}?Visibility.Visible:Visibility.Collapsed;
        Matches.ItemsSource=hits?.Take(50).ToArray();
        Count.Text=hits?.Count>50?"أول ٥٠ نتيجة · أكمل البحث للتحديد":"جميع الأشهر";
        if(Matches.Items.Count>0){Matches.SelectedIndex=0;Matches.ScrollIntoView(Matches.SelectedItem);}
    }
}
