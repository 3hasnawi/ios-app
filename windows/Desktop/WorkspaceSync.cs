using System.Diagnostics;
using System.IO;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Windows;
using System.Windows.Controls;
using System.Globalization;
using Microsoft.Identity.Client;

namespace AnbarPayroll.Desktop;

public partial class MainWindow
{
    sealed record HistoryPoint(string id,long at)
    {
        public string DateLabel=>DateTimeOffset.FromUnixTimeMilliseconds(at).ToLocalTime().ToString("G");
    }
    readonly List<HistoryPoint> historyPoints=[];
    string? historyHead;
    bool cloudUpload, cloudFailed;
    async Task MarkWorkspacePoint(string reason){
        if(!File.Exists(AccountPath))return;
        using var note=BeginActivity(ActivityKind.Sync,"جارٍ تحديث سجل المزامنة…");
        await CallWorkspace(new(){{"dir",SyncDir},{"action","note"},{"reason",reason}});
        note.Complete();
    }
    sealed record SyncResult(string status,string? error,string? warning,string? file,string? transaction,string? head,HistoryPoint[]? points);
    IPublicClientApplication? account;
    Window? syncDialog;
    StackPanel? syncPanel;
    bool windowSyncing;
    bool syncing {get=>windowSyncing || reportOwner?.syncing==true;set=>windowSyncing=value;}
    string syncStatus="نقل النسخ يدوي";
    TextBlock? dialogStatus;
    DeskActivity? transferActivity;
    string SyncDir=>Path.Combine(store.Root,"OneDriveWorkspace");
    string AccountPath=>Path.Combine(SyncDir,"account");

    internal static byte[] UploadSessionKey(string directory)
    {
        var path=Path.Combine(directory,"upload-key.dpapi");
        if(!File.Exists(path)){
            var key=RandomNumberGenerator.GetBytes(32);
            var temp=path+"."+Guid.NewGuid().ToString("N");
            try{
                File.WriteAllBytes(temp,ProtectedData.Protect(key,null,DataProtectionScope.CurrentUser));
                try{File.Move(temp,path);}
                catch(IOException) when(File.Exists(path)){ /* A concurrent opener created the key. */ }
            }finally{CryptographicOperations.ZeroMemory(key);File.Delete(temp);}
        }
        var saved=ProtectedData.Unprotect(File.ReadAllBytes(path),null,DataProtectionScope.CurrentUser);
        if(saved.Length!=32)throw new InvalidDataException("تعذّرت قراءة مفتاح استئناف الرفع.");
        return saved;
    }

    IPublicClientApplication MicrosoftAccount()
    {
        if(account!=null)return account;
        Directory.CreateDirectory(SyncDir);
        var app=PublicClientApplicationBuilder.Create("986d159c-3325-4480-af32-3572c0c9f3c9")
            .WithAuthority("https://login.microsoftonline.com/consumers").WithRedirectUri("http://localhost").Build();
        string file=Path.Combine(SyncDir,"session.dpapi");
        app.UserTokenCache.SetBeforeAccess(a=>{
            if(File.Exists(file))a.TokenCache.DeserializeMsalV3(ProtectedData.Unprotect(File.ReadAllBytes(file),null,DataProtectionScope.CurrentUser),true);
        });
        app.UserTokenCache.SetAfterAccess(a=>{
            if(!a.HasStateChanged)return;
            var temp=file+Guid.NewGuid().ToString("N");
            try{
                File.WriteAllBytes(temp,ProtectedData.Protect(a.TokenCache.SerializeMsalV3(),null,DataProtectionScope.CurrentUser));
                File.Move(temp,file,true);
            }finally{File.Delete(temp);}
        });
        return account=app;
    }
    void OpenWorkspaceSync(bool upload)
    {
        if(syncDialog!=null){syncDialog.Activate();return;}
        if(busy || syncing)return;
        bool retryUpload=upload && cloudUpload && cloudFailed;
        cloudUpload=upload;
        if(upload && !retryUpload){_=WorkspaceRun("backup-upload");return;}
        cloudFailed=retryUpload;
        historyPoints.Clear();
        if(!retryUpload)syncStatus="جارٍ الاتصال بـ OneDrive…";
        syncPanel=new StackPanel{Margin=new Thickness(16)};
        var layout=new DockPanel();
        var header=new StackPanel{Margin=new Thickness(16,12,16,0)};
        dialogStatus=Text(syncStatus,17,true);
        header.Children.Add(dialogStatus);
        DockPanel.SetDock(header,Dock.Top);
        layout.Children.Add(header);
        layout.Children.Add(new ScrollViewer{Content=syncPanel,VerticalScrollBarVisibility=ScrollBarVisibility.Auto});
        syncDialog=new ActionWindow{Owner=this,Title=upload?"رفع نسخة · OneDrive":"استيراد نسخة · OneDrive",FlowDirection=FlowDirection.RightToLeft,
            WindowStartupLocation=WindowStartupLocation.CenterOwner,Width=480,SizeToContent=SizeToContent.Height,MaxHeight=460,Content=layout};
        syncDialog.PreviewKeyDown+=(_,e)=>{if(e.Key==System.Windows.Input.Key.Escape)syncDialog.Close();};
        ShowSyncProgress();
        syncDialog.ContentRendered+=async (_,_)=>{if(retryUpload)DrawWorkspaceSync();else await WorkspaceRun("history");};
        syncDialog.Closed+=(_,_)=>{syncDialog=null;syncPanel=null;dialogStatus=null;};
        syncDialog.Show();
    }
    void DrawWorkspaceSync()
    {
        if(syncPanel==null)return;
        dialogStatus!.Text=DisplayNumerals.Format(syncStatus);
        syncPanel.Children.Clear();
        if(syncing)return;
        if(!cloudUpload){
            foreach(var point in historyPoints){
                var label=point.id==historyHead?"أحدث نسخة":"النسخة السابقة";
                syncPanel.Children.Add(ButtonFor(label+"　·　"+point.DateLabel,()=>{
                    if(DeskMessage.Show(syncDialog!,"ستُستبدل بيانات هذه الحاسبة، بما فيها الدفعات، ببيانات نسخة "+point.DateLabel+"، هل تريد المتابعة؟",
                        "استيراد نسخة",MessageBoxButton.YesNo,MessageBoxImage.Question,MessageBoxResult.No)==MessageBoxResult.Yes)
                        _=WorkspaceRun("backup-download",point);
                },FluentIcons.ArrowDownload));
            }
        }
        if(cloudFailed){
            string action=cloudUpload?"backup-upload":"history";
            syncPanel.Children.Add(CommandRow(ButtonFor("إعادة المحاولة",()=>_=WorkspaceRun(action),FluentIcons.ArrowSync),
                ButtonFor("إعادة ربط الحساب",()=>_=WorkspaceRun(action,reconnect:true),FluentIcons.Person)));
        }
    }
    void SetSyncStatus(string message)
    {
        syncStatus=message;
        if(dialogStatus!=null)dialogStatus.Text=DisplayNumerals.Format(message);
        transferActivity?.Report(message,transferActivity.Fraction);
        Status.Text=message;
    }
    void ShowSyncProgress(double? fraction=null)
    {
        transferActivity?.Report(syncStatus,fraction);
    }
    async Task ReadTransferEvents(StreamReader events)
    {
        while(await events.ReadLineAsync() is {} line){
            if(line.Split(' ') is ["progress", var phase, var done, var total] &&
                long.TryParse(done,NumberStyles.None,CultureInfo.InvariantCulture,out var received) &&
                long.TryParse(total,NumberStyles.None,CultureInfo.InvariantCulture,out var size)){
                string label=phase=="1"?"رفع النسخة":"تنزيل النسخة";
                SetSyncStatus($"{label} · {received/1048576d:N1} من {size/1048576d:N1} ميغابايت");
                ShowSyncProgress(size>0?Math.Clamp((double)received/size,0,1):null);
            }else if(line=="transfer false"){
                SetSyncStatus("جارٍ إكمال النقل…");
                ShowSyncProgress();
            }
        }
    }
    async Task<SyncResult> CallWorkspace(Dictionary<string,object> args)
    {
        using var process=new Process{StartInfo=new ProcessStartInfo(Path.Combine(AppContext.BaseDirectory,"payroll-sync.exe")){
            Arguments="--transfer-events",UseShellExecute=false,CreateNoWindow=true,RedirectStandardInput=true,RedirectStandardOutput=true,RedirectStandardError=true,
            StandardInputEncoding=new UTF8Encoding(false),StandardOutputEncoding=Encoding.UTF8}};
        process.Start();
        var output=process.StandardOutput.ReadToEndAsync();
        var events=ReadTransferEvents(process.StandardError);
        try{
            await process.StandardInput.WriteAsync(JsonSerializer.Serialize(args));
        }finally{
            process.StandardInput.Close();
            await events;
        }
        await process.WaitForExitAsync();
        var reply=JsonSerializer.Deserialize<SyncResult>(await output)??throw new IOException("تعذّر تشغيل المزامنة.");
        if(reply.error!=null)throw new IOException(reply.error);
        return reply;
    }
    async Task<AuthenticationResult> BackupLogin(bool reconnect)
    {
        var app=MicrosoftAccount();
        string[] scopes=["https://graph.microsoft.com/Files.ReadWrite.AppFolder"];
        var current=File.Exists(AccountPath)?await app.GetAccountAsync(File.ReadAllText(AccountPath)):null;
        if(current!=null && !reconnect){
            try{return await app.AcquireTokenSilent(scopes,current).ExecuteAsync();}
            catch(MsalUiRequiredException){ /* انتهت الجلسة المحفوظة. */ }
        }
        var result=await app.AcquireTokenInteractive(scopes).WithUseEmbeddedWebView(false).WithPrompt(Prompt.SelectAccount).ExecuteAsync();
        File.WriteAllText(AccountPath,result.Account.HomeAccountId.Identifier);
        return result;
    }
    async Task<string> InstallVerifiedRestore(string file,string stamp,Store.WorkspaceValidation? verified)
    {
        while(busy || ((App)Application.Current).DeviceLock.SyncLocked || OwnedWindows.OfType<Window>().Any(w=>w.IsVisible)){
            SetSyncStatus("النسخة جاهزة. بانتظار فتح التطبيق وإغلاق النافذة أو إكمال العملية الجارية…");
            await Task.Delay(350);
            if(!IsLoaded || Dispatcher.HasShutdownStarted)throw new OperationCanceledException();
        }
        if(store.WorkspaceStamp!=stamp)throw new IOException("تغيّرت البيانات منذ تأكيد الاسترجاع. راجع التعديلات ثم أعد المحاولة.");
        SetSyncStatus("جارٍ استرجاع بيانات النسخة…");
        ShowSyncProgress();
        busy=true;
        using var install=BeginActivity(ActivityKind.Import,"جارٍ تطبيق النسخة الاحتياطية…");
        try{
            if(verified==null)throw new InvalidDataException("يلزم التحقق من النسخة قبل الاسترجاع.");
            var losses=await Task.Run(()=>store.ReviewRestore(verified,stamp));
            if(losses.Count>0){
                var sections=losses.GroupBy(x=>x.Section).ToArray();
                var picker=Choices(sections.Select(g=>g.Key+" · "+g.Sum(x=>x.Count)).ToArray());
                var details=new ListBox{Height=230,MaxWidth=640};
                picker.SelectionChanged+=(_,_)=>{
                    if(picker.SelectedIndex>=0)details.ItemsSource=sections[picker.SelectedIndex].Select(x=>x.Detail).ToArray();
                };
                picker.SelectedIndex=0;
                var decision=Choices(["إلغاء الاسترجاع","حفظ نسخة حالية أولاً","استرجاع رغم الفقد"]);
                decision.SelectedIndex=0;
                if(!ConfirmForm("مراجعة الفروقات قبل الاسترجاع","متابعة",Text($"ستفقد أو تتغيّر {losses.Count} من السجلات والإعدادات. راجع كل قسم قبل الاستبدال."),
                        picker,details,decision)||decision.SelectedIndex<=0)throw new OperationCanceledException();
                string notice="";
                if(decision.SelectedIndex==1){
                    var dialog=new Microsoft.Win32.SaveFileDialog{Filter="ZIP|*.zip",DefaultExt=".zip",
                        FileName="محاسبي-قبل-الاسترجاع-"+DateTime.Now.ToString("yyyyMMdd-HHmmss")+".zip",OverwritePrompt=false};
                    if(dialog.ShowDialog(this)!=true)throw new OperationCanceledException();
                    await Task.Run(()=>store.SaveRestoreCopy(dialog.FileName,stamp));
                    notice="حُفظت نسخة الرجوع وتحققنا منها في "+dialog.FileName+"\n";
                }
                if(!ConfirmForm("تأكيد استبدال البيانات","استرجاع رغم الفقد",Text(notice+"سيحل محتوى النسخة الواردة محل البيانات الحالية دون دمج.")))
                    throw new OperationCanceledException();
            }
            var result=await Task.Run(()=>store.ApplyWorkspace(file,stamp,verified));
            Reload(preservePeriod:true);
            install.Complete();
            return result;
        }finally{busy=false;}
    }
    async Task WorkspaceRun(string action,HistoryPoint? point=null,bool reconnect=false)
    {
        if(syncing || busy || ((App)Application.Current).DeviceLock.SyncLocked)return;
        using var activity=BeginActivity(action switch{"backup-upload"=>ActivityKind.Upload,"backup-download"=>ActivityKind.Download,_=>ActivityKind.Sync},"جارٍ الاتصال بـ OneDrive…");
        transferActivity=activity;
        ShowSyncProgress();
        cloudFailed=false;
        if(action=="history"){historyPoints.Clear();historyHead=null;}
        syncing=true;string? exported=null, received=null;
        try {
            var stamp=store.WorkspaceStamp;
            if(action is "backup-upload" or "backup-download")syncDialog?.Close();
            SetSyncStatus("جارٍ الاتصال بـ OneDrive…");DrawWorkspaceSync();
            var auth=await BackupLogin(reconnect);
            if(action=="history" && syncDialog==null){activity.Cancel();return;}
            if(((App)Application.Current).DeviceLock.SyncLocked)throw new IOException("افتح التطبيق ثم أعد المحاولة.");
            var args=new Dictionary<string,object>{{"action",action},{"dir",SyncDir},{"token",auth.AccessToken},{"stamp",stamp},{"recentBackups",true}};
            if(point!=null){args["head"]=historyHead!;args["revision"]=point.id;}
            SyncResult reply;
            if(action=="backup-upload"){
                SetSyncStatus("تجهيز النسخة الاحتياطية الكاملة…");
                exported=Path.Combine(SyncDir,"export-"+Guid.NewGuid().ToString("N")+".zip");
                stamp=await Task.Run(()=>store.ExportBackup(exported));
                SetSyncStatus("التحقق من النسخة قبل الرفع…");
                using var lease=File.OpenRead(exported);
                args["sha"]=await Task.Run(()=>store.VerifyUpload(lease,stamp));
                if(store.WorkspaceStamp!=stamp || ((App)Application.Current).DeviceLock.SyncLocked)throw new IOException("تغيّرت البيانات أثناء التجهيز. أعد الرفع.");
                args["local"]=exported;args["stamp"]=stamp;
                var key=UploadSessionKey(SyncDir);
                args["uploadKey"]=key;
                try{reply=await CallWorkspace(args);}
                finally{CryptographicOperations.ZeroMemory(key);}
            }else reply=await CallWorkspace(args);
            if(reply.status=="history"){
                historyPoints.AddRange(reply.points??[]);historyHead=reply.head;
                syncStatus=historyPoints.Count==0?"لا توجد نسخة محفوظة على OneDrive.":"اختر النسخة المراد استيرادها.";activity.Complete();return;
            }
            if(action=="backup-download" && reply.status=="downloaded" && reply.file is {} file){
                received=file;
                ShowSyncProgress();
                SetSyncStatus("جارٍ التحقق من النسخة المستلمة…");
                var validationProgress=new Progress<string>(SetSyncStatus);
                using var verified=await Task.Run(()=>store.PrepareWorkspace(file,true,validationProgress));
                stamp=await InstallVerifiedRestore(file,stamp,verified);
                RefreshBackgroundPage();
                try{reply=await CallWorkspace(new(){{"action","backup-ack"},{"dir",SyncDir},{"stamp",stamp},{"transaction",reply.transaction!}});}
                catch(Exception ex){throw new IOException("تم الاسترجاع على هذه الحاسبة، وتعذّر تأكيده مع OneDrive.",ex);}
            }
            if(action=="backup-upload" && reply.status=="uploaded")syncStatus=reply.warning??"اكتمل رفع النسخة الكاملة";
            else if(action=="backup-download" && reply.status=="imported")syncStatus="اكتمل استيراد النسخة على هذا الجهاز";
            else throw new IOException("تعذّر إكمال نقل النسخة.");
            if(action=="backup-download")historyPoints.Clear();
            activity.Complete();
        }
        catch(OperationCanceledException){activity.Cancel();syncStatus="أُلغيت العملية.";}
        catch(MsalClientException ex) when(ex.ErrorCode=="authentication_canceled"){activity.Cancel();syncStatus="أُلغي تسجيل الدخول.";}
        catch(Exception ex){cloudFailed=true;syncStatus=ex is MsalException?"تعذّر تسجيل الدخول إلى Microsoft.":ex.Message;}
        finally{
            SetSyncStatus(syncStatus);
            transferActivity=null;ShowSyncProgress();syncing=false;
            try{if(received!=null)File.Delete(received);if(exported!=null)File.Delete(exported);}
            catch(IOException ex){Debug.WriteLine(ex);}
            DrawWorkspaceSync();
        }
    }
}
