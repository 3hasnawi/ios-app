using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Threading;
using AnbarPayroll.Desktop;

internal static class SearchFocusChecks
{
    [DllImport("user32.dll")]
    static extern bool SetKeyboardState(byte[] keys);

    public static async Task Run(MainWindow main)
    {
        static void Require(bool ok,string message){
            if(!ok)throw new InvalidOperationException(message);
        }
        void Press(Key key,bool control=false){
            var source=Keyboard.FocusedElement as UIElement??throw new InvalidOperationException("No keyboard focus");
            var args=new KeyEventArgs(Keyboard.PrimaryDevice,PresentationSource.FromVisual(source),Environment.TickCount,key){
                RoutedEvent=control?Keyboard.PreviewKeyDownEvent:Keyboard.KeyDownEvent
            };
            // ضغط افتراضي في خيط نافذة الاختبار فقط، من دون إرسال مفاتيح إلى سطح المكتب.
            var state=new byte[256];
            if(control)state[0x11]=state[0xa2]=0x80;
            Require(SetKeyboardState(state),"Test keyboard state");
            try{source.RaiseEvent(args);}
            finally{SetKeyboardState(new byte[256]);}
            Require(args.Handled,"Unhandled key "+key);
        }
        void Type(string text){
            var target=Keyboard.FocusedElement??throw new InvalidOperationException("No input target");
            TextCompositionManager.StartComposition(new TextComposition(InputManager.Current,target,text));
        }
        async Task Settle(){
            await main.Dispatcher.InvokeAsync(()=>{},DispatcherPriority.ApplicationIdle);
            await Task.Delay(200);
        }
        main.Activate();
        await Settle();
        foreach(string theme in new[]{"light","dark"}){
            new Appearance(Theme:theme).Apply();
            var prior=main.SettingsShortcut;
            Require(prior.Focus() && prior.IsKeyboardFocused,"Cannot focus test window");
            foreach(var shortcut in new[]{Key.F,Key.K}){
                Press(shortcut,true);
                var panel=(PersonSearch)main.SearchLayer.Children[0];
                var box=panel.Query;
                Console.WriteLine($"{theme} Ctrl+{shortcut} immediate focus={box.IsKeyboardFocused} visible={box.IsVisible} loaded={box.IsLoaded}");
                Require(box.IsKeyboardFocused,"No immediate keyboard focus");
                Type("ع");
                await Settle();
                Require(box.IsKeyboardFocused && box.Text=="ع",$"First letter lost: focus={box.IsKeyboardFocused} text={box.Text}");
                Type("لي");
                await Settle();
                Require(box.IsKeyboardFocused && box.Text=="علي","Search interrupted typing");
                panel.Filter.Focus();
                Press(shortcut,true);
                Require(box.IsKeyboardFocused && box.Text=="علي","Repeat shortcut");
                Press(Key.Escape);
                Require(!main.SearchIsOpen && prior.IsKeyboardFocused,"Escape did not restore focus");
            }
            main.FindPerson.Focus();
            main.FindPerson.RaiseEvent(new RoutedEventArgs(Button.ClickEvent,main.FindPerson));
            Type("منتسب");
            await Settle();
            var quick=(PersonSearch)main.SearchLayer.Children[0];
            Require(quick.Query.Text=="منتسب" && quick.Query.IsKeyboardFocused,"Sidebar search");
            quick.Details.Focus();
            quick.Details.RaiseEvent(new RoutedEventArgs(Button.ClickEvent,quick.Details));
            var tableInput=Keyboard.FocusedElement as TextBox;
            Require(tableInput!=null && tableInput!=quick.Query && tableInput.Text=="منتسب","Detailed search focus");
            Type(" تجريبي");
            await Settle();
            Require(tableInput!.IsKeyboardFocused && tableInput.Text=="منتسب تجريبي","Table lost input or caret");
            Press(Key.Escape);
            Press(Key.F,true);
            Press(Key.Escape);
            await Settle();
            Require(!main.SearchIsOpen && main.FindPerson.IsKeyboardFocused,"A closed search reclaimed focus");
            Console.WriteLine("PASS "+theme+" shortcuts, first letter, typing, repeat, sidebar, full table and Escape");
        }
    }
}
