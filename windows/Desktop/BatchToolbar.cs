using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Data;
using System.Windows.Media;

namespace AnbarPayroll.Desktop;

public partial class MainWindow
{
    static FrameworkElement BatchField(string title, Control input)
    {
        AutomationProperties.SetName(input,title);
        input.MinHeight=36;
        input.Margin=new Thickness(0,2,0,0);
        if(input is ComboBox combo)
            combo.SetBinding(ToolTipProperty,new Binding("SelectedItem"){Source=combo});
        return Column(Text(title,12,true),input);
    }

    static Grid BatchMetrics(params (string Label,string Value)[] metrics)
    {
        var grid=new Grid{VerticalAlignment=VerticalAlignment.Center,Margin=new Thickness(4,0,4,0)};
        foreach(var (label,value) in metrics){
            int column=grid.ColumnDefinitions.Count;
            grid.ColumnDefinitions.Add(new(){Width=new GridLength(column==0?1.35:1,GridUnitType.Star)});
            var number=Text(value,column==0?17:15,true);
            if(column==0)number.SetResourceReference(TextBlock.ForegroundProperty,"SystemFillColorSuccessBrush");
            number.TextWrapping=TextWrapping.NoWrap;
            var fittedNumber=new Viewbox{
                Child=number, Stretch=Stretch.Uniform, StretchDirection=StretchDirection.DownOnly,
                HorizontalAlignment=HorizontalAlignment.Left
            };
            var cell=new Border{Child=Column(Text(label,12),fittedNumber),Padding=new Thickness(6,0,6,0),
                BorderThickness=new Thickness(0,0,1,0)};
            cell.SetResourceReference(Border.BorderBrushProperty,"CardStrokeColorDefaultBrush");
            Grid.SetColumn(cell,column);grid.Children.Add(cell);
        }
        return grid;
    }

    static void AlignBatchIcon(TextBlock icon)
    {
        icon.Width=icon.Height=22;
        icon.FontSize=16;
        icon.LineHeight=22;
        icon.LineStackingStrategy=LineStackingStrategy.BlockLineHeight;
        icon.TextAlignment=TextAlignment.Center;
        icon.Margin=new Thickness(0);
        icon.VerticalAlignment=VerticalAlignment.Center;
    }

    static void AddBatchAction(UniformGrid actions,Button button,string? shortTitle=null)
    {
        string name=AutomationProperties.GetName(button);
        if(button.Content is StackPanel label && label.Children[^1] is TextBlock caption){
            if(shortTitle!=null)caption.Text=shortTitle;
            if(label.Children.Count>1 && label.Children[0] is TextBlock icon){
                AlignBatchIcon(icon);
                label.Children.Clear();
                var content=new Grid();
                content.ColumnDefinitions.Add(new(){Width=new GridLength(26)});
                content.ColumnDefinitions.Add(new(){Width=new GridLength(1,GridUnitType.Star)});
                icon.HorizontalAlignment=HorizontalAlignment.Left;
                caption.TextAlignment=TextAlignment.Center;
                Grid.SetColumn(caption,1);
                content.Children.Add(icon);content.Children.Add(caption);
                button.HorizontalContentAlignment=HorizontalAlignment.Stretch;
                button.Content=content;
            }
        }
        button.ToolTip=name;
        button.MinHeight=36;
        button.Margin=new Thickness(2,0,2,0);
        button.Padding=new Thickness(4,2,4,2);
        actions.Children.Add(button);
    }

    // نحسب عرض الأوامر بعد اختيار المجموعة لأن عددها يتغير بين المصارف والكتب المنفردة.
    sealed class BatchToolbarGrid : Grid
    {
        readonly UniformGrid actions;
        readonly double fieldWidth,metricsWidth;

        public BatchToolbarGrid(FrameworkElement fields,Grid metrics,UniformGrid actions,double fieldWidth,double metricsWidth)
        {
            this.actions=actions;this.fieldWidth=fieldWidth;this.metricsWidth=metricsWidth;
            for(int i=0;i<3;i++)ColumnDefinitions.Add(new());
            RowDefinitions.Add(new(){Height=GridLength.Auto});RowDefinitions.Add(new(){Height=GridLength.Auto});
            fields.VerticalAlignment=actions.VerticalAlignment=VerticalAlignment.Bottom;
            Children.Add(fields);SetColumn(metrics,1);Children.Add(metrics);Children.Add(actions);
        }

        protected override Size MeasureOverride(Size available)
        {
            double buttonWidth=0;
            foreach(Button button in actions.Children){
                button.Measure(new Size(double.PositiveInfinity,double.PositiveInfinity));
                buttonWidth=Math.Max(buttonWidth,Math.Ceiling(button.DesiredSize.Width));
            }
            int count=actions.Children.Count;
            double commandWidth=count*buttonWidth;
            bool stacked=available.Width<fieldWidth+metricsWidth+commandWidth && count>0;
            ColumnDefinitions[0].Width=new GridLength(fieldWidth,GridUnitType.Star);
            ColumnDefinitions[1].Width=new GridLength(metricsWidth,GridUnitType.Star);
            ColumnDefinitions[2].Width=new GridLength(stacked?0:commandWidth,GridUnitType.Star);
            SetRow(actions,stacked?1:0);SetColumn(actions,stacked?0:2);SetColumnSpan(actions,stacked?3:1);
            actions.Margin=new Thickness(0,stacked?7:0,0,0);
            actions.Columns=stacked && buttonWidth>0 ? Math.Max(1,(int)Math.Min(count,available.Width/buttonWidth)) : Math.Max(count,1);
            return base.MeasureOverride(available);
        }
    }

    Border BatchToolbar(FrameworkElement fields,Grid metrics,UniformGrid actions,double fieldWidth,double metricsWidth)
    {
        double scale=1+appearance.Level*.05;
        var grid=new BatchToolbarGrid(fields,metrics,actions,fieldWidth*scale,metricsWidth*scale);
        AutomationProperties.SetAutomationId(grid,"BatchToolbar");
        var card=Box(grid);card.Padding=new Thickness(10,7,10,7);
        return card;
    }
}
