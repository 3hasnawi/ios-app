using System.Windows;
using System.Windows.Controls;
using System.Windows.Documents;
using System.Windows.Media;
using System.Windows.Media.Effects;
using System.Windows.Media.Imaging;

namespace AnbarPayroll.Desktop;

// يبقى المحتوى الأصلي في شجرته طوال القفل حتى يحتفظ بموضع التمرير والتحرير.
internal sealed class WindowLockLayer
{
    readonly AdornerDecorator decorator;
    readonly UIElement original;
    readonly Visibility visibility;
    readonly Grid layers = new();
    readonly Grid glass = new() { ClipToBounds = true, Background = SystemColors.WindowBrush };

    Window? fallbackOwner;
    object? fallbackContent;
    string? title;
    Window? owner;

    internal static WindowLockLayer Attach(Window window)
    {
        window.ApplyTemplate();
        var decorator = FindDecorator(window);
        WindowLockLayer layer;
        if (decorator != null) layer = new WindowLockLayer(decorator);
        else
        {
            var content = window.Content;
            window.SetCurrentValue(ContentControl.ContentProperty, null);
            decorator = new AdornerDecorator { Child = new ContentPresenter { Content = content } };
            window.SetCurrentValue(ContentControl.ContentProperty, decorator);
            layer = new WindowLockLayer(decorator) { fallbackOwner = window, fallbackContent = content };
        }
        layer.owner = window;
        layer.title = window.Title;
        window.SetCurrentValue(Window.TitleProperty, "محاسبي");
        return layer;
    }

    WindowLockLayer(AdornerDecorator decorator)
    {
        this.decorator = decorator;
        original = decorator.Child;
        visibility = original.Visibility;
        glass.SetResourceReference(Panel.BackgroundProperty, "DeskPaper");
        if (!SystemParameters.HighContrast && original is FrameworkElement view &&
            view.ActualWidth >= 1 && view.ActualHeight >= 1 && Snapshot(view) is {} image)
        {
            var background = new Image { Source = image, Stretch = Stretch.Fill, Opacity = .72,
                Effect = new BlurEffect { Radius = 18 }, IsHitTestVisible = false };
            glass.Children.Add(background);
        }
        decorator.Child = null;
        layers.Children.Add(original);
        original.SetCurrentValue(UIElement.VisibilityProperty, Visibility.Hidden);
        layers.Children.Add(glass);
        decorator.Child = layers;
    }

    static BitmapSource? Snapshot(FrameworkElement view)
    {
        // نحتفظ بألوان ومساحات النافذة فقط. لا ننشئ لقطة قابلة لقراءة البيانات.
        int width = Math.Clamp((int)Math.Ceiling(view.ActualWidth / 25), 1, 80);
        int height = Math.Clamp((int)Math.Ceiling(view.ActualHeight / 25), 1, 56);
        try
        {
            var visual = new DrawingVisual();
            using (var draw = visual.RenderOpen())
                draw.DrawRectangle(new VisualBrush(view) { Stretch = Stretch.Fill }, null, new Rect(0, 0, width, height));
            var bitmap = new RenderTargetBitmap(width, height, 96, 96, PixelFormats.Pbgra32);
            bitmap.Render(visual);
            bitmap.Freeze();
            return bitmap;
        }
        catch (Exception) { return null; }
    }

    static AdornerDecorator? FindDecorator(DependencyObject node)
    {
        if (node is AdornerDecorator decorator && decorator.Child != null) return decorator;
        for (int i = 0; i < VisualTreeHelper.GetChildrenCount(node); i++)
            if (FindDecorator(VisualTreeHelper.GetChild(node, i)) is {} found) return found;
        return null;
    }

    internal void Show(AppLockScreen screen)
    {
        if (screen.Parent == glass) return;
        if (screen.Parent is Panel previous) previous.Children.Remove(screen);
        glass.Children.Add(screen);
    }

    internal void Remove()
    {
        glass.Children.Clear();
        decorator.Child = null;
        layers.Children.Remove(original);
        decorator.Child = original;
        original.SetCurrentValue(UIElement.VisibilityProperty, visibility);
        if (fallbackOwner != null)
        {
            ((ContentPresenter)original).Content = null;
            fallbackOwner.SetCurrentValue(ContentControl.ContentProperty, fallbackContent);
        }
        owner!.SetCurrentValue(Window.TitleProperty, title);
    }
}
