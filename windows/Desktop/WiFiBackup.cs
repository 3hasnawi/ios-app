using System.Diagnostics;
using System.IO;
using System.IO.Compression;
using System.Net;
using System.Net.NetworkInformation;
using System.Net.Sockets;
using System.Text;
using System.Text.Json;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Automation;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using System.Windows.Threading;

namespace AnbarPayroll.Desktop;

public partial class MainWindow
{
    sealed record WiFiAddress(string Name,string IP)
    {
        public override string ToString()=>Name+" · "+IP;
    }

    static IEnumerable<WiFiAddress> WiFiAddresses()
    {
        foreach(var device in NetworkInterface.GetAllNetworkInterfaces()
            .Where(n=>n.OperationalStatus==OperationalStatus.Up &&
                n.NetworkInterfaceType is NetworkInterfaceType.Wireless80211 or NetworkInterfaceType.Ethernet or NetworkInterfaceType.GigabitEthernet)
            .OrderByDescending(n=>n.NetworkInterfaceType==NetworkInterfaceType.Wireless80211)){
            foreach(var unicast in device.GetIPProperties().UnicastAddresses){
                if(unicast.Address.AddressFamily!=AddressFamily.InterNetwork)continue;
                var ip=unicast.Address.GetAddressBytes();
                if(ip[0]==10 || ip[0]==192 && ip[1]==168 || ip[0]==172 && ip[1]>=16 && ip[1]<=31 || ip[0]==169 && ip[1]==254)
                    yield return new(device.Name,unicast.Address.ToString());
            }
        }
    }

    Window? wifiDialog;
    bool wifiInstalling;

    void OpenWiFiBackup(bool send, ActionWindow? quickWindow = null)
    {
        if(wifiDialog!=null){
            if(!wifiInstalling && (wifiDialog != quickBackup || wifiDialog.IsVisible)){wifiDialog.Show();wifiDialog.Activate();}
            return;
        }
        if(busy || syncing)return;
        var window=quickWindow ?? new ActionWindow{Owner=this,Title=send?"رفع نسخة عبر الواي فاي":"استيراد نسخة عبر الواي فاي",
            FlowDirection=FlowDirection.RightToLeft,WindowStartupLocation=WindowStartupLocation.CenterOwner,
            Width=420,ResizeMode=ResizeMode.NoResize};
        wifiDialog=window;
        var address=new ComboBox{Margin=new Thickness(0,4,0,6)};
        var connection=Column(Text("اختر اتصال الحاسبة بنفس شبكة الآيفون",15),address);
        connection.Visibility=Visibility.Collapsed;
        var status=Text("البحث عن اتصال الشبكة…",14);
        var picture=new Image{MaxWidth=260,MaxHeight=260,Stretch=Stretch.Uniform,FlowDirection=FlowDirection.LeftToRight,
            HorizontalAlignment=HorizontalAlignment.Center,VerticalAlignment=VerticalAlignment.Center,
            Visibility=Visibility.Collapsed};
        AutomationProperties.SetName(picture,"رمز اقتران الآيفون");
        RenderOptions.SetBitmapScalingMode(picture,BitmapScalingMode.NearestNeighbor);
        var start=ButtonFor("إظهار رمز الاقتران",()=>{},FluentIcons.QrCode);
        start.Visibility=Visibility.Collapsed;
        var cancel=ButtonFor("إلغاء",window.Close,FluentIcons.Dismiss);
        var actions=CommandRow(start,cancel);
        actions.HorizontalAlignment=HorizontalAlignment.Center;
        var header=Column(connection,status);
        var body=new DockPanel{Margin=new Thickness(12,6,12,10)};
        DockPanel.SetDock(header,Dock.Top);body.Children.Add(header);
        DockPanel.SetDock(actions,Dock.Bottom);body.Children.Add(actions);
        body.Children.Add(picture);
        var normalWidth=window.Width;
        var normalMargin=body.Margin;
        var normalCaption=window.ShowFlyoutCaption;
        void DisplayPairing(bool visible){
            window.ShowFlyoutCaption=visible?false:normalCaption;
            header.Visibility=actions.Visibility=visible?Visibility.Collapsed:Visibility.Visible;
            body.Margin=visible?new Thickness(10):normalMargin;
            window.Width=visible?282:normalWidth;
            picture.Visibility=visible?Visibility.Visible:Visibility.Collapsed;
        }
        window.SizeToContent=SizeToContent.Height;
        window.Content=body;
        window.SizeChanged+=(_,_)=>window.Dispatcher.InvokeAsync(()=>WindowPlacement.CenterFlyout(window),DispatcherPriority.ContextIdle);
        var stop=new CancellationTokenSource();
        bool running=false,closed=false;
        async Task Run()
        {
            if(running || closed || busy || syncing)return;
            running=true;syncing=true;
            using var activity=BeginActivity(send?ActivityKind.Upload:ActivityKind.Download,send?"تجهيز النسخة للإرسال…":"انتظار استلام النسخة…");
            transferActivity=activity;
            bool paired=false;
            var token=stop.Token;
            start.Visibility=Visibility.Collapsed;address.IsEnabled=false;
            var temp=Path.Combine(Path.GetTempPath(),"payroll-wifi-"+Guid.NewGuid().ToString("N")+".zip");
            try{
                var ip=((WiFiAddress)address.SelectedItem).IP;
                var stamp=store.WorkspaceStamp;
                if(send)status.Text="تجهيز النسخة الكاملة…";
                using var outgoing=send ? await Task.Run(()=>store.OpenWiFiExport(out stamp,token,temp),token) : null;
                if(send && stamp!=store.WorkspaceStamp)throw new IOException("تغيّرت البيانات أثناء تجهيز النسخة.");
                token.ThrowIfCancellationRequested();
                status.Text="تجهيز رمز الاقتران…";
                void ShowCode(byte[] png){
                    using var stream=new MemoryStream(png);
                    var bitmap=new BitmapImage();
                    bitmap.BeginInit();bitmap.CacheOption=BitmapCacheOption.OnLoad;bitmap.StreamSource=stream;bitmap.EndInit();bitmap.Freeze();
                    if(closed || token.IsCancellationRequested)return;
                    picture.Source=bitmap;DisplayPairing(true);
                    activity.Report("بانتظار اقتران الآيفون عبر الواي فاي…");
                }
                void Report(long done,long total){
                    if(closed || token.IsCancellationRequested)return;
                    if(!paired){paired=true;window.Hide();}
                    picture.Visibility=Visibility.Collapsed;
                    status.Text=DisplayNumerals.Format($"{(send?"إرسال":"استلام")} النسخة · {done/1048576d:N1} من {total/1048576d:N1} ميغابايت");
                    activity.Report(status.Text,total>0?(double)done/total:null);
                }
                var path=outgoing?.Name??temp;
                // قد تبدأ قراءة قناة العملية بانتظار متزامن في ويندوز.
                await Task.Run(()=>RunWiFiHost(ip,send,path,token,
                    png=>Dispatcher.Invoke(()=>ShowCode(png)),
                    (done,total)=>Dispatcher.Invoke(()=>Report(done,total))),token);
                token.ThrowIfCancellationRequested();
                if(send){status.Text="اكتمل إرسال الملف. أكمل الاستيراد على الآيفون.";SetSyncStatus(status.Text);activity.Complete();return;}
                status.Text="جارٍ فحص النسخة المستلمة…";activity.Report(status.Text);
                using var verified=await Task.Run(()=>store.PrepareWorkspace(temp,true),token);
                token.ThrowIfCancellationRequested();
                if(store.WorkspaceStamp!=stamp || ((App)Application.Current).DeviceLock.SyncLocked)throw new IOException("تغيّرت بيانات الجهاز أو أُقفل التطبيق.");
                DateTime created;
                using(var zip=ZipFile.OpenRead(temp)){
                    using var entry=(zip.GetEntry("manifest.json")??throw new InvalidDataException("ملف النسخة غير صالح.")).Open();
                    using var manifest=JsonDocument.Parse(entry);
                    created=new DateTime(2001,1,1,0,0,0,DateTimeKind.Utc).AddSeconds(manifest.RootElement.GetProperty("createdAt").GetDouble()).ToLocalTime();
                }
                var details=DisplayNumerals.Format($"تاريخ النسخة {created:g} · حجمها {new FileInfo(temp).Length/1048576d:N2} ميغابايت.\nهل تريد استبدال بيانات هذه الحاسبة بالنسخة المستلمة؟");
                if(DeskMessage.Show(this,details,"استيراد نسخة",MessageBoxButton.YesNo,MessageBoxImage.Question,MessageBoxResult.No)!=MessageBoxResult.Yes){activity.Cancel();SetSyncStatus("أُلغي الاستيراد.");return;}
                token.ThrowIfCancellationRequested();
                if(((App)Application.Current).DeviceLock.SyncLocked)throw new IOException("افتح التطبيق ثم أعد الاستيراد.");
                wifiInstalling=true;
                window.Hide();
                await InstallVerifiedRestore(temp,stamp,verified);
                RefreshBackgroundPage();SetSyncStatus("اكتمل استرجاع النسخة عبر الواي فاي.");activity.Complete();
            }catch(OperationCanceledException){activity.Cancel();SetSyncStatus("أُلغي النقل.");}
            catch(Exception) when(token.IsCancellationRequested){activity.Cancel();SetSyncStatus("أُلغي النقل.");}
            catch(Exception ex){if(wifiInstalling)SetSyncStatus("تعذّر استرجاع النسخة: "+ex.Message);else{status.Text=ex.Message;SetSyncStatus(status.Text);}}
            finally{
                if(wifiInstalling){
                    wifiInstalling=false;
                    window.Close();
                }
                picture.Source=null;picture.Visibility=Visibility.Collapsed;
                try{File.Delete(temp);}catch(IOException ex){Debug.WriteLine(ex);}
                running=false;syncing=false;transferActivity=null;
                if(closed)stop.Dispose();
                else if(!window.IsVisible)window.Close();
                else{DisplayPairing(false);start.Visibility=Visibility.Visible;address.IsEnabled=true;}
            }
        }
        async Task Discover()
        {
            try{
                var addresses=await Task.Run(()=>WiFiAddresses().ToArray());
                if(closed)return;
                if(addresses.Length==0){status.Text="اربط الحاسبة والآيفون بنفس الراوتر عبر الواي فاي أو الكيبل.";return;}
                address.ItemsSource=addresses;address.SelectedIndex=0;
                if(addresses.Length>1)connection.Visibility=Visibility.Visible;
                if(quickWindow!=null || addresses.Length==1)await Run();
                else{status.Text="";start.Visibility=Visibility.Visible;}
            }catch(Exception ex){if(!closed)status.Text=ex.Message;}
        }
        start.Click+=async (_,_)=>await Run();
        var watch=new DispatcherTimer{Interval=TimeSpan.FromMilliseconds(300)};
        watch.Tick+=(_,_)=>{if(((App)Application.Current).DeviceLock.SyncLocked && !wifiInstalling)window.Close();};
        window.Closing+=(_,e)=>{if(wifiInstalling)e.Cancel=true;};
        window.Closed+=(_,_)=>{closed=true;wifiDialog=null;watch.Stop();stop.Cancel();if(!running)stop.Dispose();};
        watch.Start();
        if(quickWindow==null)window.Show();
        _=Discover();
    }

    static async Task RunWiFiHost(string ip,bool send,string path,CancellationToken token,Action<byte[]> ready,Action<long,long> report)
    {
        using var process=new Process{StartInfo=new ProcessStartInfo(Path.Combine(AppContext.BaseDirectory,"payroll-sync.exe"),"--wifi"){
            CreateNoWindow=true,UseShellExecute=false,RedirectStandardInput=true,RedirectStandardOutput=true,RedirectStandardError=true,
            StandardInputEncoding=new UTF8Encoding(false),StandardOutputEncoding=Encoding.UTF8}};
        process.Start();
        using var stop=token.Register(()=>{try{process.Kill();}catch(InvalidOperationException){}});
        var errors=process.StandardError.ReadToEndAsync();
        try{
            await process.StandardInput.WriteLineAsync(JsonSerializer.Serialize(new{IP=ip,Send=send,Path=path}));
            await process.StandardInput.FlushAsync();
            while(await process.StandardOutput.ReadLineAsync(token) is {} line){
                using var msg=JsonDocument.Parse(line);
                var root=msg.RootElement;
                if(root.TryGetProperty("qr",out var qr))ready(qr.GetBytesFromBase64());
                else report(root.GetProperty("done").GetInt64(),root.GetProperty("total").GetInt64());
            }
            await process.WaitForExitAsync(token);
            if(process.ExitCode!=0){
                var error=(await errors).Trim();
                throw new IOException(error=="expired"?"انتهت صلاحية الرمز. اعرض رمزاً جديداً وتأكد من سماح جدار حماية ويندوز بالاتصال على الشبكة الخاصة.":"تعذّر نقل الملف عبر الشبكة المحلية. أعد الاتصال وامسح رمزاً جديداً.");
            }
        }finally{
            process.StandardInput.Close();
            if(!process.HasExited){try{process.Kill();}catch(InvalidOperationException){}}
            await process.WaitForExitAsync();
        }
    }
}
