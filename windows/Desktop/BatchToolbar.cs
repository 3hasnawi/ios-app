using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Data;
using System.Windows.Media;

namespace AnbarPayroll.Desktop;

public partial class MainWindow
{
    static Button SectionTab(string title,Action open,string icon,bool current)
    {
        var tab=ButtonFor(title,open,icon);
        if(current)tab.SetResourceReference(Control.BackgroundProperty,"DeskPrimaryFill");
        else tab.Background=Brushes.Transparent;
        tab.SetResourceReference(Control.ForegroundProperty,current?"DeskPrimaryText":"DeskDim");
        tab.BorderThickness=new Thickness(0);
        if(tab.Content is StackPanel label && label.Children[0] is CenteredIcon symbol)
            symbol.SetResourceReference(Control.ForegroundProperty,current?"DeskPrimaryText":"DeskDim");
        AutomationProperties.SetItemStatus(tab,current?"القسم الحالي":"");
        return tab;
    }

    static Border SegmentGroup(Panel tabs)
    {
        var frame=new Border{Child=tabs,Margin=tabs.Margin,HorizontalAlignment=tabs.HorizontalAlignment};
        tabs.Margin=new Thickness(0);
        frame.SetResourceReference(StyleProperty,"GlassSegments");
        return frame;
    }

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
        => BatchMetrics(0,metrics);

    static Grid BatchMetrics(int emphasis,params (string Label,string Value)[] metrics)
        => BatchMetrics(emphasis,false,metrics);

    static Grid BatchMetrics(int emphasis,bool centered,params (string Label,string Value)[] metrics)
    {
        var grid=new Grid{VerticalAlignment=VerticalAlignment.Center,Margin=new Thickness(4,0,4,0)};
        foreach(var (label,value) in metrics){
            int column=grid.ColumnDefinitions.Count;
            grid.ColumnDefinitions.Add(new(){Width=new GridLength(!centered && column==emphasis?1.35:1,GridUnitType.Star)});
            var number=Text(value,column==emphasis?17:15,true);
            if(column==emphasis)number.SetResourceReference(TextBlock.ForegroundProperty,"DeskAmountText");
            number.TextWrapping=TextWrapping.NoWrap;
            var fittedNumber=new Viewbox{
                Child=number, Stretch=Stretch.Uniform, StretchDirection=StretchDirection.DownOnly,
                HorizontalAlignment=centered?HorizontalAlignment.Center:HorizontalAlignment.Left
            };
            var caption=Text(label,centered?16:12,centered);
            if(centered)caption.TextAlignment=TextAlignment.Center;
            var cell=new Border{Child=Column(caption,fittedNumber),Padding=new Thickness(6,0,6,0),
                BorderThickness=new Thickness(0,0,1,0)};
            cell.SetResourceReference(Border.BorderBrushProperty,"DeskLine");
            Grid.SetColumn(cell,column);grid.Children.Add(cell);
        }
        return grid;
    }

    static void AlignBatchIcon(CenteredIcon icon)
    {
        icon.Width=icon.Height=22;
        icon.FontSize=20;
        icon.VerticalAlignment=VerticalAlignment.Center;
    }

    static void AddBatchAction(Panel actions,Button button,string? shortTitle=null)
    {
        string name=AutomationProperties.GetName(button);
        if(button.Content is StackPanel label && label.Children[^1] is TextBlock caption){
            if(shortTitle!=null)caption.Text=shortTitle;
            if(label.Children.Count>1 && label.Children[0] is CenteredIcon icon){
                AlignBatchIcon(icon);
                icon.Margin=new Thickness(0);
                label.Children.Clear();
                var content=new Grid();
                content.ColumnDefinitions.Add(new(){Width=new GridLength(icon.Width+IconLabelGap)});
                content.ColumnDefinitions.Add(new(){Width=new GridLength(1,GridUnitType.Star)});
                icon.HorizontalAlignment=HorizontalAlignment.Left;
                caption.TextAlignment=TextAlignment.Center;
                Grid.SetColumn(caption,1);
                content.Children.Add(icon);content.Children.Add(caption);
                button.HorizontalContentAlignment=HorizontalAlignment.Center;
                button.Content=content;
            }
        }
        button.ToolTip=name;
        button.MinHeight=36;
        button.Margin=new Thickness(2,0,2,0);
        button.Padding=new Thickness(10,2,10,2);
        actions.Children.Add(button);
    }

    // نحسب عرض الأوامر بعد اختيار المجموعة لأن عددها يتغير بين المصارف والكتب المنفردة.
    sealed class BatchToolbarGrid : Grid
    {
        readonly UniformGrid? actions;
        readonly double fieldWidth,metricsWidth;
        readonly bool fitField;

        public BatchToolbarGrid(FrameworkElement fields,Grid metrics,UniformGrid? actions,double fieldWidth,double metricsWidth,bool fitField=false)
        {
            this.fitField=fitField;this.actions=actions;this.fieldWidth=fieldWidth;this.metricsWidth=metricsWidth;
            for(int i=0;i<3;i++)ColumnDefinitions.Add(new());
            RowDefinitions.Add(new(){Height=GridLength.Auto});RowDefinitions.Add(new(){Height=GridLength.Auto});
            if(fitField)RowDefinitions.Add(new(){Height=GridLength.Auto});
            fields.VerticalAlignment=VerticalAlignment.Bottom;
            Children.Add(fields);SetColumn(metrics,1);Children.Add(metrics);
            if(actions!=null){actions.VerticalAlignment=VerticalAlignment.Bottom;Children.Add(actions);}
        }

        protected override Size MeasureOverride(Size available)
        {
            double buttonWidth=0;
            if(actions!=null)foreach(Button button in actions.Children){
                button.Measure(new Size(double.PositiveInfinity,double.PositiveInfinity));
                buttonWidth=Math.Max(buttonWidth,Math.Ceiling(button.DesiredSize.Width));
            }
            int count=actions?.Children.Count??0;
            double commandWidth=count*buttonWidth;
            double requiredField=fieldWidth, requiredMetrics=metricsWidth;
            if(fitField){
                Children[0].Measure(new Size(double.PositiveInfinity,double.PositiveInfinity));
                requiredField=Math.Max(fieldWidth,Math.Ceiling(Children[0].DesiredSize.Width)+6);
                Children[1].Measure(new Size(double.PositiveInfinity,double.PositiveInfinity));
                requiredMetrics=Math.Ceiling(Children[1].DesiredSize.Width);
            }
            bool stacked=available.Width<requiredField+requiredMetrics+commandWidth && count>0;
            bool separateField=fitField && available.Width<requiredField+requiredMetrics;
            ColumnDefinitions[0].Width=new GridLength(requiredField,fitField && !separateField ? GridUnitType.Pixel : GridUnitType.Star);
            ColumnDefinitions[1].Width=new GridLength(metricsWidth,GridUnitType.Star);
            ColumnDefinitions[2].Width=fitField && !stacked && count>0 ? GridLength.Auto : new GridLength(stacked?0:commandWidth,GridUnitType.Star);
            if(fitField){
                SetColumnSpan(Children[0],separateField?3:1);
                SetRow(Children[1],separateField?1:0);SetColumn(Children[1],separateField?0:1);SetColumnSpan(Children[1],separateField?3:1);
                ((FrameworkElement)Children[1]).Margin=new Thickness(4,separateField?7:0,4,0);
            }
            if(actions==null)return base.MeasureOverride(available);
            SetRow(actions,separateField?2:stacked?1:0);SetColumn(actions,stacked?0:2);SetColumnSpan(actions,stacked?3:1);
            actions.Margin=new Thickness(0,stacked?7:0,0,0);
            actions.Columns=Math.Max(count,1);
            return base.MeasureOverride(available);
        }
    }

    Border BatchToolbar(FrameworkElement fields,Grid metrics,UniformGrid? actions,double fieldWidth,double metricsWidth,bool fitField=false)
    {
        double scale=1+appearance.Level*.05;
        var grid=new BatchToolbarGrid(fields,metrics,actions,fieldWidth*scale,metricsWidth*scale,fitField);
        AutomationProperties.SetAutomationId(grid,"BatchToolbar");
        var card=Box(grid);card.Padding=new Thickness(10,7,10,7);
        return card;
    }
}
