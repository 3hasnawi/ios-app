using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Shell;

namespace AnbarPayroll.Desktop;

public partial class MainWindow
{
    bool ShowArchiveBookEditor(TextBox title,TextBox number,ComboBox month,ComboBox agency,FrameworkElement pages)
    {
        var dialog=new Window{Owner=this,Title="تعديل معلومات الكتاب",FlowDirection=FlowDirection.RightToLeft,
            WindowStartupLocation=WindowStartupLocation.CenterOwner,ShowInTaskbar=false,Width=Math.Min(840,ActualWidth*.96),
            Height=Math.Min(570,ActualHeight*.94),MinWidth=360,MinHeight=300,UseLayoutRounding=true};
        dialog.SetResourceReference(BackgroundProperty,"DeskPaper");
        dialog.SetResourceReference(ForegroundProperty,"DeskInk");
        WindowChrome.SetWindowChrome(dialog,new WindowChrome{CaptionHeight=46,GlassFrameThickness=new Thickness(0),
            CornerRadius=(CornerRadius)dialog.FindResource("DeskWindowRadius"),
            ResizeBorderThickness=SystemParameters.WindowResizeBorderThickness,UseAeroCaptionButtons=false});

        var layout=new DockPanel();
        var header=new DockPanel{Height=46,FlowDirection=FlowDirection.LeftToRight};
        var controls=new CaptionControls();
        DockPanel.SetDock(controls,Dock.Left);header.Children.Add(controls);
        var heading=Text(dialog.Title,16,true);heading.VerticalAlignment=VerticalAlignment.Center;
        heading.FlowDirection=FlowDirection.RightToLeft;heading.Margin=new Thickness(8,0,18,0);
        header.Children.Add(heading);
        var cap=new Border{Child=header,BorderThickness=new Thickness(0,0,0,1)};
        cap.SetResourceReference(Border.BackgroundProperty,"DeskRail");cap.SetResourceReference(Border.BorderBrushProperty,"DeskLine");
        DockPanel.SetDock(cap,Dock.Top);layout.Children.Add(cap);

        var save=ButtonFor("حفظ",()=>dialog.DialogResult=true,FluentIcons.Save,true);
        var cancel=ButtonFor("إلغاء",()=>dialog.DialogResult=false);cancel.IsCancel=true;
        var buttons=Bar(save,cancel);buttons.HorizontalAlignment=HorizontalAlignment.Right;
        var footer=new Border{Child=buttons,Padding=new Thickness(14,6,14,6),BorderThickness=new Thickness(0,1,0,0)};
        footer.SetResourceReference(Border.BorderBrushProperty,"DeskLine");
        DockPanel.SetDock(footer,Dock.Bottom);layout.Children.Add(footer);

        var fields=new StackPanel();
        void Field(string caption,Control editor){
            var label=new Label{Content=caption,Target=editor,Padding=new Thickness(0),Margin=new Thickness(0,10,0,4)};
            label.SetResourceReference(ForegroundProperty,"DeskDim");
            AutomationProperties.SetName(editor,caption);
            fields.Children.Add(label);fields.Children.Add(editor);
        }
        fields.Children.Add(Text("بيانات الكتاب",16,true));
        Field("اسم الكتاب",title);Field("رقم الكتاب",number);Field("شهر الكتاب",month);Field("الجهة (اختياري)",agency);
        var pageTitle=Text("ترتيب الصفحات",16,true);
        var pageCard=Box(Column(pageTitle,pages),"DeskSoft");
        pageCard.VerticalAlignment=VerticalAlignment.Top;
        var content=new Grid{Margin=new Thickness(16)};
        content.ColumnDefinitions.Add(new(){Width=new GridLength(.87,GridUnitType.Star)});
        content.ColumnDefinitions.Add(new(){Width=new GridLength(1.13,GridUnitType.Star)});
        content.RowDefinitions.Add(new(){Height=GridLength.Auto});content.RowDefinitions.Add(new(){Height=GridLength.Auto});
        content.Children.Add(fields);content.Children.Add(pageCard);
        var scroll=new ScrollViewer{Content=content,VerticalScrollBarVisibility=ScrollBarVisibility.Auto,
            HorizontalScrollBarVisibility=ScrollBarVisibility.Disabled,HorizontalContentAlignment=HorizontalAlignment.Stretch};
        layout.Children.Add(scroll);
        void Arrange(){
            bool wide=scroll.ActualWidth>=660;
            Grid.SetColumnSpan(fields,wide?1:2);Grid.SetColumn(pageCard,wide?1:0);
            Grid.SetColumnSpan(pageCard,wide?1:2);Grid.SetRow(pageCard,wide?0:1);
            pageCard.Margin=wide?new Thickness(18,0,0,0):new Thickness(0,16,0,0);
        }
        scroll.SizeChanged+=(_,_)=>Arrange();Arrange();
        void Validate()=>save.IsEnabled=!string.IsNullOrWhiteSpace(title.Text) && month.SelectedItem!=null;
        title.MaxLength=300;title.TextChanged+=(_,_)=>Validate();month.SelectionChanged+=(_,_)=>Validate();Validate();
        dialog.Content=layout;dialog.Loaded+=(_,_)=>title.Focus();
        return dialog.ShowDialog()==true;
    }
}
