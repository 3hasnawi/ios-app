using System.Diagnostics;
using System.IO;
using System.Net.Http;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Threading;

namespace AnbarPayroll.Desktop;

public partial class MainWindow
{
    static Version InstalledVersion{
        get{var v=typeof(MainWindow).Assembly.GetName().Version!;return new(v.Major,v.Minor,v.Build);}
    }
    static HttpClient UpdateClient(){
        var client=new HttpClient{MaxResponseContentBufferSize=8*1024*1024,Timeout=TimeSpan.FromSeconds(30)};
        client.DefaultRequestHeaders.UserAgent.ParseAdd("AnbarPayroll/"+InstalledVersion);
        return client;
    }
    static readonly WindowsUpdates Updates=new(UpdateClient());
    readonly CancellationTokenSource updateLifetime=new();
    WindowsRelease? newerRelease;
    Task<WindowsRelease?>? checking;
    CancellationTokenSource? updateDownload;
    string? installerPath;
    bool promptWhenActive,installingUpdate,exitingForUpdate;
    ActionWindow? updateDialog;
    string? downloadError;

    void RefreshUpdateNotice()
    {
        UpdateNotice.Visibility=newerRelease==null || updateDownload!=null ? Visibility.Collapsed : Visibility.Visible;
        if(newerRelease is not {} release)return;
        string version=WindowsRelease.DisplayVersion(release.Version);
        UpdateNotice.Content=installerPath!=null ? $"تحديث {version} جاهز للتثبيت" :
            downloadError!=null ? $"تعذّر تنزيل تحديث {version} · إعادة المحاولة" : $"تحديث ويندوز {version} متاح";
    }

    void PromptForInstall()
    {
        if(!promptWhenActive || updateDialog!=null || updateLifetime.IsCancellationRequested ||
            installerPath==null || newerRelease==null || !IsVisible || WindowState==WindowState.Minimized ||
            (Application.Current as App)?.DeviceLock.SyncLocked==true)return;
        var active=Application.Current.Windows.OfType<Window>().FirstOrDefault(w=>w.IsActive && w.IsVisible);
        if(active==null)return;
        promptWhenActive=false;
        ShowUpdate(newerRelease,active);
    }

    public void StartUpdateChecks()
    {
        var timer=new DispatcherTimer{Interval=TimeSpan.FromHours(6)};
        timer.Tick+=(_,_)=>_=CheckForUpdate(false);timer.Start();
        void OnActivated(object? sender,EventArgs args)=>Dispatcher.InvokeAsync(PromptForInstall,DispatcherPriority.ApplicationIdle);
        Activated+=OnActivated;
        Application.Current.Activated+=OnActivated;
        Closed+=(_,_)=>{Application.Current.Activated-=OnActivated;timer.Stop();updateLifetime.Cancel();};
        _=CheckForUpdate(false);
    }
    async Task CheckForUpdate(bool manual,Window? owner=null,TextBlock? feedback=null)
    {
        void Report(string message){Status.Text=message;if(feedback!=null)feedback.Text=message;}
        if(reportOwner!=null){await reportOwner.CheckForUpdate(manual,owner,feedback);return;}
        if(updateDownload!=null || installerPath!=null){
            if(manual && newerRelease!=null)ShowUpdate(newerRelease,owner);
            return;
        }
        if(manual)Report("جارٍ التحقق من إصدارات ويندوز…");
        var check=checking??=Updates.LatestAfter(InstalledVersion,updateLifetime.Token);
        try{
            var result=await check;
            if(updateLifetime.IsCancellationRequested)return;
            if(updateDownload!=null || installerPath!=null)return;
            if(result!=newerRelease)downloadError=null;
            newerRelease=result;RefreshUpdateNotice();
            if(manual){
                Report(result==null?$"تستخدم أحدث إصدار ويندوز منشور ({WindowsRelease.DisplayVersion(InstalledVersion)}).":"يتوفر تحديث لويندوز.");
                if(result!=null && (owner==null || feedback?.IsLoaded==true))ShowUpdate(result,owner);
            }
        }catch(Exception ex){
            if(manual&&!updateLifetime.IsCancellationRequested)Report("تعذّر التحقق من التحديث. تحقق من اتصال الإنترنت وأعد المحاولة.");
            Debug.WriteLine(ex.Message);
        }finally{if(ReferenceEquals(checking,check))checking=null;}
    }
    void OpenUpdate(object sender,RoutedEventArgs args){if(newerRelease is {} release)ShowUpdate(release);}
    void ShowUpdate(WindowsRelease release,Window? owner=null)
    {
        if(updateDialog!=null){updateDialog.Activate();return;}
        if(installingUpdate)return;
        bool ready=installerPath!=null,downloading=updateDownload!=null;
        if(ready)promptWhenActive=false;
        var dialog=new ActionWindow{Owner=owner??this,Title="تحديث محاسبي",Width=490,Height=320,MinWidth=320,MinHeight=230,
            WindowStartupLocation=WindowStartupLocation.CenterOwner,FlowDirection=FlowDirection.RightToLeft};
        var notes=Text(release.Notes.Trim(),15);
        var status=Text(ready?"اكتمل التنزيل. احفظ تعديلاتك قبل التثبيت، وسيُفتح محاسبي تلقائياً بعده." :
            downloading?"تنزيل التحديث جارٍ. تظهر النسبة في مؤشر المزامنة.":downloadError??"يمكنك متابعة العمل أثناء تنزيل التحديث.",14);
        var action=ButtonFor(ready?"تثبيت التحديث":downloading?"إلغاء التنزيل":"تنزيل التحديث",()=>{},
            ready?FluentIcons.Checkmark:downloading?FluentIcons.Dismiss:FluentIcons.ArrowDownload,true);
        var back=ButtonFor("لاحقاً",dialog.Close);
        var dock=new DockPanel{Margin=new Thickness(14)};
        var header=Text("إصدار ويندوز "+WindowsRelease.DisplayVersion(release.Version)+"　·　"+(release.Bytes/1048576d).ToString("N1")+" ميغابايت",18,true);
        DockPanel.SetDock(header,Dock.Top);dock.Children.Add(header);
        var actions=Column(status,CommandRow(action,back));DockPanel.SetDock(actions,Dock.Bottom);dock.Children.Add(actions);
        dock.Children.Add(new ScrollViewer{Content=notes,VerticalScrollBarVisibility=ScrollBarVisibility.Auto,Margin=new Thickness(2,12,2,12)});dialog.Content=dock;
        action.Click+=async (_,_)=>{
            if(downloading){updateDownload?.Cancel();dialog.Close();return;}
            if(!ready){
                dialog.Close();
                if(owner is ActionWindow settings && (settings.Title==SettingsTitles[4] || settings.Title=="كل الإعدادات"))settings.Close();
                _=DownloadUpdate(release);
                return;
            }
            if(HasActiveWorkspaceOperation){status.Text="أكمل عملية البيانات الجارية ثم اضغط تثبيت التحديث.";return;}
            installingUpdate=true;
            dialog.SetValue(ActionFlyout.KeepOpenProperty,true);
            action.IsEnabled=back.IsEnabled=false;
            status.Text="جارٍ التحقق من المثبّت وتجهيز التحديث…";
            try{await InstallUpdate(release,installerPath!);}
            catch(Exception ex){
                if(updateLifetime.IsCancellationRequested)return;
                installingUpdate=false;dialog.ClearValue(ActionFlyout.KeepOpenProperty);
                back.IsEnabled=true;
                if(ex is FileNotFoundException or DirectoryNotFoundException or InvalidDataException){
                    installerPath=null;downloadError=ex.Message;RefreshUpdateNotice();dialog.Close();
                }else{status.Text="تعذّر بدء التثبيت. "+ex.Message;action.IsEnabled=true;}
            }
        };
        dialog.Closing+=(_,args)=>{if(installingUpdate && !exitingForUpdate)args.Cancel=true;};
        updateDialog=dialog;
        try{dialog.ShowDialog();}finally{updateDialog=null;}
    }

    async Task DownloadUpdate(WindowsRelease release)
    {
        if(updateDownload!=null || installingUpdate)return;
        using var cancel=CancellationTokenSource.CreateLinkedTokenSource(updateLifetime.Token);
        updateDownload=cancel;downloadError=null;RefreshUpdateNotice();
        using(var activity=BeginActivity(ActivityKind.UpdateDownload,"تنزيل تحديث محاسبي")){
            try{
                var progress=new Progress<int>(p=>{
                    if(updateDownload==cancel)activity.Report("تنزيل تحديث محاسبي",p/100d);
                });
                installerPath=await Updates.Download(release,Path.Combine(store.Root,"updates"),progress,cancel.Token);
                activity.Complete();
                promptWhenActive=true;
            }catch(OperationCanceledException) when(cancel.IsCancellationRequested){activity.Cancel();}
            catch(Exception ex){downloadError="تعذّر تنزيل التحديث. "+ex.Message;}
            finally{updateDownload=null;}
        }
        if(updateLifetime.IsCancellationRequested)return;
        // قد تكون نافذة حالة التنزيل مفتوحة من الإعدادات عند اكتماله.
        updateDialog?.Close();
        RefreshUpdateNotice();
        await Dispatcher.InvokeAsync(PromptForInstall,DispatcherPriority.ApplicationIdle);
    }

    async Task InstallUpdate(WindowsRelease release,string file)
    {
        var token=updateLifetime.Token;
        using var verified=await WindowsUpdates.OpenVerifiedInstaller(release,file,token);
        var session=Guid.NewGuid().ToString("N");
        using var ready=new EventWaitHandle(false,EventResetMode.ManualReset,@"Local\Mahasibi.Update."+session);
        var start=new ProcessStartInfo(file){UseShellExecute=false};
        foreach(var arg in new[]{"/VERYSILENT","/NORESTART","/NOCLOSEAPPLICATIONS","/NORESTARTAPPLICATIONS",
            "/UPDATESESSION="+session,"/UPDATEPID="+Environment.ProcessId,"/DIR="+Path.TrimEndingDirectorySeparator(AppContext.BaseDirectory)})
            start.ArgumentList.Add(arg);
        using var installer=Process.Start(start)??throw new IOException("تعذّر تشغيل المثبّت.");
        // يطلب المثبّت تحرير ملفات البرنامج بعد نجاح فحوص التهيئة وقبل الاستبدال.
        while(true){
            if(installer.HasExited)throw new IOException("توقف المثبّت قبل استبدال ملفات التطبيق.");
            if(ready.WaitOne(0) && !HasActiveWorkspaceOperation)break;
            await Task.Delay(200,token);
        }
        exitingForUpdate=true;
        Application.Current.Shutdown();
    }
}
