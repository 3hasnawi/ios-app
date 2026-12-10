using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Media.Animation;
using System.Windows.Shapes;

namespace AnbarPayroll.Desktop;

internal sealed class AppLockScreen : Grid
{
    readonly PasswordBox pin = new() { MaxLength = 4, Width = 144, Height = 40, Opacity = 0,
        FlowDirection = FlowDirection.LeftToRight, FocusVisualStyle = null };
    readonly Ellipse[] digits = new Ellipse[4];
    readonly Grid symbol = new() { Width = 72, Height = 72, FlowDirection = FlowDirection.LeftToRight,
        RenderTransformOrigin = new Point(.5,.5), RenderTransform = new ScaleTransform() };
    readonly Grid entry = new() { Width = 144, Height = 40, Margin = new Thickness(0,9,0,0) };
    readonly TextBlock message = new() { TextWrapping = TextWrapping.Wrap, TextAlignment = TextAlignment.Center,
        MaxWidth = 270, MinHeight = 24, Margin = new Thickness(8,2,8,0) };
    readonly Path face, check;
    readonly Func<string,string?> validate;
    readonly Action unlocked;
    readonly Func<Task<bool>> available;
    readonly Func<CancellationToken,Task<bool>> verify;
    CancellationTokenSource? reading;
    int generation;
    bool active, finishing;
    static bool Motion => SystemParameters.ClientAreaAnimation && !SystemParameters.HighContrast;

    internal AppLockScreen(Func<string,string?> validate, Action unlocked, Func<Task<bool>> available,
        Func<CancellationToken,Task<bool>> verify)
    {
        (this.validate,this.unlocked,this.available,this.verify) = (validate,unlocked,available,verify);
        Background = Brushes.Transparent;
        FlowDirection = FlowDirection.RightToLeft;
        var center = new StackPanel { VerticalAlignment = VerticalAlignment.Center, HorizontalAlignment = HorizontalAlignment.Center };
        Children.Add(center);
        center.Children.Add(symbol);
        // ملامح مفتوحة من دون إطار يحيط بالوجه أو بحقل الإدخال.
        face = Stroke("M 13,24 Q 18,20 23,24 M 49,24 Q 54,20 59,24 M 18,30 V 35 M 54,30 V 35 M 37,25 V 40 Q 37,44 32,44 M 21,50 Q 36,64 51,50");
        check = Stroke("M 12,37 L 29,53 L 60,20");
        check.SetResourceReference(Shape.StrokeProperty, "SystemFillColorSuccessBrush");
        check.StrokeDashArray = new DoubleCollection { 24,24 };
        symbol.Children.Add(face);
        symbol.Children.Add(check);
        check.Visibility = Visibility.Hidden;
        var dots = new StackPanel { Orientation = Orientation.Horizontal, FlowDirection = FlowDirection.LeftToRight,
            HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center };
        for (int i = 0; i < digits.Length; i++)
        {
            var dot = digits[i] = new Ellipse { Width = 9, Height = 9, Margin = new Thickness(6), StrokeThickness = 1.3 };
            dot.SetResourceReference(Shape.StrokeProperty,"DeskInk");
            dots.Children.Add(dot);
        }
        entry.Children.Add(dots);
        entry.Children.Add(pin);
        center.Children.Add(entry);
        center.Children.Add(message);
        message.SetResourceReference(TextBlock.ForegroundProperty,"DeskInk");
        AutomationProperties.SetName(pin,"رمز محاسبي من أربعة أرقام، أو المس قارئ البصمة");
        AutomationProperties.SetLiveSetting(message,AutomationLiveSetting.Polite);
        PreviewMouseDown += (_,_) => FocusPin();
        pin.PreviewTextInput += (_,e) => e.Handled = !AppPin.Digits(e.Text).All(char.IsAsciiDigit);
        pin.PasswordChanged += (_,_) =>
        {
            string value = AppPin.Digits(pin.Password);
            for (int i = 0; i < digits.Length; i++)
                digits[i].Fill = i < value.Length ? digits[i].Stroke : Brushes.Transparent;
            if (value.Length != 4 || !active || finishing) return;
            if (validate(value) is {} error)
            {
                pin.Clear();
                message.Text = error;
            }
            else _ = Success();
        };
    }

    static Path Stroke(string geometry)
    {
        var path = new Path { Data = Geometry.Parse(geometry), StrokeThickness = 3.1, Stroke = SystemColors.WindowTextBrush,
            StrokeStartLineCap = PenLineCap.Round, StrokeEndLineCap = PenLineCap.Round, StrokeLineJoin = PenLineJoin.Round };
        path.SetResourceReference(Shape.StrokeProperty,"DeskInk");
        return path;
    }

    internal void FocusPin() { if (active && !finishing) pin.Focus(); }

    internal void Pause()
    {
        active = finishing = false;
        generation++;
        reading?.Cancel();
        pin.Clear();
        face.BeginAnimation(OpacityProperty,null);
        check.Visibility = Visibility.Hidden;
        entry.Opacity = 1;
        pin.IsEnabled = true;
        message.Text = "";
    }

    internal void Listen()
    {
        if (active) { FocusPin(); return; }
        active = true;
        FocusPin();
        _ = ReadWhenReady(generation);
    }

    async Task ReadWhenReady(int current)
    {
        // لا نبدأ جلسة ثانية قبل أن يحرر الطلب الملغى القارئ.
        if (reading != null) return;
        using var job = new CancellationTokenSource();
        reading = job;
        try
        {
            if (!await available() || job.IsCancellationRequested) return;
            while (!job.IsCancellationRequested)
            {
                if (await verify(job.Token))
                {
                    if (!job.IsCancellationRequested && current == generation) await Success();
                    return;
                }
                await Task.Delay(850,job.Token);
            }
        }
        catch (Exception) { /* يبقى إدخال الرمز متاحاً عند فصل القارئ أو إلغاء الطلب. */ }
        finally
        {
            reading = null;
            if (active && !finishing && current != generation) _ = ReadWhenReady(generation);
        }
    }

    async Task Success()
    {
        if (!active || finishing) return;
        finishing = true;
        int current = generation;
        reading?.Cancel();
        pin.Clear();
        pin.IsEnabled = false;
        entry.Opacity = 0;
        message.Text = "";
        check.Visibility = Visibility.Visible;
        if (Motion)
        {
            var ease = new CubicEase { EasingMode = EasingMode.EaseOut };
            var scale = (ScaleTransform)symbol.RenderTransform;
            var settle = new DoubleAnimation(.90,1,TimeSpan.FromMilliseconds(340)) { EasingFunction = ease };
            scale.BeginAnimation(ScaleTransform.ScaleXProperty,settle);
            scale.BeginAnimation(ScaleTransform.ScaleYProperty,settle);
            face.BeginAnimation(OpacityProperty,new DoubleAnimation(1,0,TimeSpan.FromMilliseconds(105)));
            check.BeginAnimation(OpacityProperty,new DoubleAnimation(0,1,TimeSpan.FromMilliseconds(160)));
            check.BeginAnimation(Shape.StrokeDashOffsetProperty,new DoubleAnimation(24,0,TimeSpan.FromMilliseconds(285)) { EasingFunction = ease });
            await Task.Delay(380);
        }
        if (active && finishing && current == generation) unlocked();
    }
}
