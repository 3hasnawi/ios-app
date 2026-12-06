using System.IO;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using Microsoft.Win32;
using A=SalaryDesktop.Core;

namespace AnbarPayroll.Desktop;

internal static class PayslipImage
{
    static SolidColorBrush Color(byte r,byte g,byte b)=>new(System.Windows.Media.Color.FromRgb(r,g,b));
    internal static BitmapSource Render(A.ProfileMonth month){
        var employee=month.Employee??throw new InvalidDataException("اختر راتباً واحداً لهذا الشهر.");
        var green=Color(17,70,52);
        var paper=Brushes.White;
        var ink=Color(26,43,38);
        var secondary=Color(89,102,95);
        var rule=Color(217,227,222);
        TextBlock Text(string value,double size=15,bool bold=false,Brush? color=null)=>new(){
            Text=DisplayNumerals.Format(value),FontFamily=new FontFamily("Segoe UI"),FontSize=size,FontWeight=bold?FontWeights.Bold:FontWeights.Normal,
            TextWrapping=TextWrapping.Wrap,Foreground=color??ink};
        static string Money(decimal? value)=>value.HasValue?A.ReportSheet.Money(value.Value):"—";
        static Border Rule(Brush color,double vertical=0)=>new(){Background=color,Height=1,Margin=new Thickness(0,vertical,0,vertical)};
        static Grid Row(FrameworkElement leading,FrameworkElement trailing,bool flexibleLeading){
            var row=new Grid();
            var stretch=new GridLength(1,GridUnitType.Star);
            row.ColumnDefinitions.Add(new(){Width=flexibleLeading?stretch:GridLength.Auto});
            row.ColumnDefinitions.Add(new(){Width=flexibleLeading?GridLength.Auto:stretch});
            trailing.Margin=new Thickness(12,0,0,0);
            if(trailing is TextBlock value)value.TextAlignment=TextAlignment.Right;
            Grid.SetColumn(trailing,1);
            row.Children.Add(leading);row.Children.Add(trailing);
            return row;
        }

        var header=new StackPanel{Margin=new Thickness(22,18,22,18)};
        header.Children.Add(Text(month.Month,15,color:Brushes.White));
        header.Children.Add(Rule(Color(77,116,103),12));
        header.Children.Add(Text("صافي الراتب",15,color:Brushes.White));
        var amount=Text(Money(employee.Net),37,true,Brushes.White);
        amount.TextWrapping=TextWrapping.NoWrap;
        amount.Inlines.Add(new System.Windows.Documents.Run("  د.ع"){FontSize=15,FontWeight=FontWeights.Normal});
        header.Children.Add(new Viewbox{Stretch=Stretch.Uniform,StretchDirection=StretchDirection.DownOnly,
            HorizontalAlignment=HorizontalAlignment.Left,Child=amount});

        var body=new StackPanel{Margin=new Thickness(22,18,22,18)};
        if(!string.IsNullOrWhiteSpace(employee.Name))body.Children.Add(Text(employee.Name,22,true));
        var method=A.PersonProfiles.Details(employee).GetValueOrDefault("طريقة الدفع","").Trim();
        var key=A.PayrollAnalysis.Normalize(method);
        string payment=key.Contains("بطاق")||key.Contains("كارت")||key.Contains("ماستر")?"بطاقة":key.Contains("كاش")||key.Contains("نقد")?"كاش":method.Length==0?"غير محدد":method;
        foreach(var (label,value) in new[]{("الرتبة",employee.Rank),("محل العمل",employee.Workplace),("نوع الدفع",payment)}){
            if(string.IsNullOrWhiteSpace(value))continue;
            var detail=Row(Text(label,color:secondary),Text(value),false);
            detail.Margin=new Thickness(0,body.Children.Count==0?0:7,0,0);
            body.Children.Add(detail);
        }
        var separator=Rule(rule);separator.Margin=new Thickness(0,18,0,14);body.Children.Add(separator);
        var heading=Text("الاستقطاعات",17,true);heading.Margin=new Thickness(0,0,0,8);body.Children.Add(heading);
        var lines=month.Deductions.Where(d=>!A.PayrollAnalysis.IsInactive(d)).OrderBy(d=>d.Title,StringComparer.Create(new("ar-IQ"),false)).ToArray();
        if(lines.Length==0){
            body.Children.Add(Text("لا توجد استقطاعات لهذا الشهر",color:secondary));
        }else{
            var labels=Row(Text("جهة الاستقطاع",12,color:secondary),Text("المبلغ (د.ع)",12,color:secondary),true);
            labels.Margin=new Thickness(0,6,0,6);body.Children.Add(labels);
            foreach(var line in lines){
                body.Children.Add(Rule(rule));
                var entity=new StackPanel();
                entity.Children.Add(Text(string.IsNullOrWhiteSpace(line.Title)?"—":line.Title));
                if(!string.IsNullOrWhiteSpace(line.Note)){
                    var note=Text(line.Note,12,color:secondary);note.Margin=new Thickness(0,3,0,0);entity.Children.Add(note);
                }
                var row=Row(entity,Text(Money(line.Amount),15,true),true);row.Margin=new Thickness(0,9,0,9);body.Children.Add(row);
            }
            body.Children.Add(Rule(rule));
            var total=Row(Text("مجموع الاستقطاعات",15,true,green),Text(Money(lines.Sum(d=>d.Amount??0)),15,true,green),true);
            total.Margin=new Thickness(0,11,0,0);body.Children.Add(total);
        }
        var card=new StackPanel{Width=390,Background=paper,FlowDirection=FlowDirection.RightToLeft};
        card.Children.Add(new Border{Child=header,Background=green});
        card.Children.Add(body);card.Measure(new Size(390,double.PositiveInfinity));
        int height=checked((int)Math.Ceiling(card.DesiredSize.Height));
        if(height*3L>32767)throw new InvalidDataException("القسيمة أطول من حدود الصورة. استخدم تقرير الراتب PDF.");
        // أصل الصورة باتجاه ثابت حتى يبقى تحويل الاتجاه العربي داخل مساحة الرسم.
        var surface=new Border{Width=390,Height=height,Child=card,Background=paper,FlowDirection=FlowDirection.LeftToRight};
        surface.Measure(new Size(390,height));surface.Arrange(new Rect(0,0,390,height));surface.UpdateLayout();
        var drawing=new DrawingVisual();
        using(var dc=drawing.RenderOpen()){
            // تمتد الورقة قليلاً خارج الصورة كي لا تظهر حواف شفافة عند تحويل الدقة.
            dc.DrawRectangle(paper,null,new Rect(-1,-1,392,height+2));
            dc.DrawRectangle(new VisualBrush(surface){Stretch=Stretch.Fill},null,new Rect(0,0,390,height));
        }
        var image=new RenderTargetBitmap(1170,height*3,288,288,PixelFormats.Pbgra32);
        image.Render(drawing);image.Freeze();return image;
    }
    public static void Save(A.ProfileMonth month,Window owner){
        var dialog=new SaveFileDialog{Filter="صورة PNG|*.png",FileName=A.ReportSheet.FileName("قسيمة راتب - "+month.Employee?.Name+" - "+month.Month)};
        if(dialog.ShowDialog(owner)!=true)return;
        var encoder=new PngBitmapEncoder();encoder.Frames.Add(BitmapFrame.Create(Render(month)));
        using var bytes=new MemoryStream();encoder.Save(bytes);
        var temp=dialog.FileName+"."+Guid.NewGuid().ToString("N")+".tmp";
        try{File.WriteAllBytes(temp,bytes.ToArray());File.Move(temp,dialog.FileName,true);}finally{File.Delete(temp);}
    }
}
