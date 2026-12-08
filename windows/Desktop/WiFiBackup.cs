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

    void OpenWiFiBackup(bool send, Window? quickWindow = null)
    {
        if(wifiDialog!=null){
            if(!wifiInstalling && (wifiDialog != quickBackup || wifiDialog.IsVisible)){wifiDialog.Show();wifiDialog.Activate();}
            return;
        }
        if(busy || syncing)return;
        var addresses=WiFiAddresses().ToArray();
        if(addresses.Length==0){quickWindow?.Close();DeskMessage.Show(this,"اربط الحاسبة والآيفون بنفس الراوتر باستخدام الواي فاي أو الكيبل.","عبر الواي فاي");return;}
        var panel=Column();
        var window=quickWindow ?? new ActionWindow{Owner=this,Title=send?"رفع نسخة عبر الواي فاي":"استيراد نسخة عبر الواي فاي",Content=Box(panel),
            FlowDirection=FlowDirection.RightToLeft,WindowStartupLocation=WindowStartupLocation.CenterOwner,
            Width=470,SizeToContent=SizeToContent.Height,MaxHeight=SystemParameters.WorkArea.Height};
        wifiDialog=window;
        var address=new ComboBox{ItemsSource=addresses,SelectedIndex=0,Margin=new Thickness(0,4,0,6)};
        if(addresses.Length>1){panel.Children.Add(Text("اختر اتصال الحاسبة بنفس شبكة الآيفون",15));panel.Children.Add(address);}
        var status=Text("",16,true);panel.Children.Add(status);
        var picture=new Image{Width=260,Height=260,Visibility=Visibility.Collapsed};
        System.Windows.Media.RenderOptions.SetBitmapScalingMode(picture,System.Windows.Media.BitmapScalingMode.NearestNeighbor);
        panel.Children.Add(picture);
        var start=ButtonFor("إظهار رمز الاقتران",()=>{},FluentIcons.QrCode);panel.Children.Add(start);
        var stop=new CancellationTokenSource();
        bool running=false,closed=false;
        async Task Run()
        {
            if(running || closed || busy || syncing)return;
            running=true;syncing=true;window.SetValue(ActionFlyout.KeepOpenProperty,true);
            using var activity=BeginActivity(send?ActivityKind.Upload:ActivityKind.Download,send?"تجهيز النسخة للإرسال…":"انتظار استلام النسخة…");
            transferActivity=activity;
            bool paired=false;
            var token=stop.Token;
            start.Visibility=Visibility.Collapsed;address.IsEnabled=false;
            if(quickWindow!=null){
                var preparing=Text("تجهيز النسخة…",14);
                preparing.TextAlignment=TextAlignment.Center;
                var surface=Box(preparing);
                surface.Margin=new Thickness(0);
                window.Height=window.ActualHeight;
                window.SizeToContent=SizeToContent.Manual;
                window.Content=surface;
                InterfaceMotion.Reveal(surface);
            }
            var temp=Path.Combine(Path.GetTempPath(),"payroll-wifi-"+Guid.NewGuid().ToString("N")+".zip");
            try{
                var ip=((WiFiAddress)address.SelectedItem).IP;
                var stamp=store.WorkspaceStamp;
                if(send)status.Text="تجهيز النسخة الكاملة…";
                using var outgoing=send ? await Task.Run(()=>store.OpenWiFiExport(out stamp),token) : null;
                if(send && stamp!=store.WorkspaceStamp)throw new IOException("تغيّرت البيانات أثناء تجهيز النسخة.");
                token.ThrowIfCancellationRequested();
                status.Text="تجهيز رمز الاقتران…";
                await RunWiFiHost(ip,send,outgoing?.Name??temp,token,png=>{
                    using var stream=new MemoryStream(png);
                    var bitmap=new BitmapImage();
                    bitmap.BeginInit();bitmap.CacheOption=BitmapCacheOption.OnLoad;bitmap.StreamSource=stream;bitmap.EndInit();bitmap.Freeze();
                    if(closed || token.IsCancellationRequested)return;
                    picture.Source=bitmap;picture.Visibility=Visibility.Visible;
                    if(quickWindow!=null){
                        panel.Children.Remove(picture);
                        ShowQuickPairingCode(window,picture);
                    }
                    activity.Report("بانتظار اقتران الآيفون عبر الواي فاي…");
                    status.Text=send?"على الآيفون اختر «استيراد نسخة ← عبر الواي فاي» وامسح الرمز خلال 5 دقائق.":"على الآيفون اختر «رفع نسخة ← عبر الواي فاي» وامسح الرمز خلال 5 دقائق.";
                },(done,total)=>{
                    if(closed || token.IsCancellationRequested)return;
                    if(!paired){paired=true;window.Hide();}
                    picture.Visibility=Visibility.Collapsed;
                    status.Text=DisplayNumerals.Format($"{(send?"إرسال":"استلام")} النسخة · {done/1048576d:N1} من {total/1048576d:N1} ميغابايت");
                    activity.Report(status.Text,total>0?(double)done/total:null);
                });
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
            catch(Exception ex){if(wifiInstalling)SetSyncStatus("تعذّر استرجاع النسخة: "+ex.Message);else{status.Text=ex.Message;SetSyncStatus(status.Text);}}
            finally{
                if(wifiInstalling){
                    wifiInstalling=false;
                    window.Close();
                }
                picture.Source=null;picture.Visibility=Visibility.Collapsed;
                try{File.Delete(temp);}catch(IOException ex){Debug.WriteLine(ex);}
                window.ClearValue(ActionFlyout.KeepOpenProperty);running=false;syncing=false;transferActivity=null;
                if(closed)stop.Dispose();
                else if(quickWindow!=null)window.Close();
                else if(!window.IsVisible)window.Close();
                else{start.Visibility=Visibility.Visible;address.IsEnabled=true;}
            }
        }
        start.Click+=async (_,_)=>await Run();
        var watch=new DispatcherTimer{Interval=TimeSpan.FromMilliseconds(300)};
        watch.Tick+=(_,_)=>{if(((App)Application.Current).DeviceLock.SyncLocked && !wifiInstalling)window.Close();};
        window.Closing+=(_,e)=>{if(wifiInstalling)e.Cancel=true;};
        window.Closed+=(_,_)=>{closed=true;wifiDialog=null;watch.Stop();stop.Cancel();if(!running)stop.Dispose();};
        watch.Start();
        if(quickWindow!=null){_=Run();return;}
        if(addresses.Length==1)window.ContentRendered+=async (_,_)=>await Run();
        window.Show();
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
