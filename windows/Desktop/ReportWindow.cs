using System.IO;
using System.Windows;
using System.Windows.Controls;
using Microsoft.Web.WebView2.Core;
using Microsoft.Web.WebView2.Wpf;
using Microsoft.Win32;
using A=SalaryDesktop.Core;

namespace AnbarPayroll.Desktop;

internal sealed class ReportWindow : Window
{
    internal bool EditRequested {get;private set;}
    readonly WebView2 viewer=new();
    readonly TextBlock status=new(){Text="جارٍ إعداد المعاينة…",Margin=new Thickness(12),TextWrapping=TextWrapping.Wrap};
    readonly WrapPanel actions=new(){Margin=new Thickness(8),Visibility=Visibility.Collapsed};
    readonly string folder=Path.Combine(Path.GetTempPath(),"AnbarPayroll",Guid.NewGuid().ToString("N"));
    readonly string fileName;
    readonly Button? exportAction;
    static readonly string clipboardRoot=Path.Combine(Path.GetTempPath(),"AnbarPayroll","Clipboard");
    bool copiedFile;
    readonly CancellationTokenSource lifetime=new();
    readonly TaskCompletionSource<bool> ready=new(TaskCreationOptions.RunContinuationsAsynchronously);
    internal Task<bool> Ready=>ready.Task;
    string? renderFolder;
    Uri? permitted;
    readonly int? initialPage;
    string PdfPath=>Path.Combine(renderFolder??folder,fileName+".pdf");

    readonly Func<Task<Statement>>? prepareComparison;
    readonly Button? saveComparison;
    Statement? displayedComparison;
    bool refreshing;

    public ReportWindow(string title,FrameworkElement fields,Func<Task<Statement>> prepare):this(title,title)
    {
        prepareComparison=prepare;
        actions.Children.Add(fields);
        saveComparison=AddWorkbook(path=>displayedComparison!.Excel(path));
        saveComparison.IsEnabled=false;
        Loaded+=(_,_)=>RefreshComparison();
    }
    internal async void RefreshComparison()
    {
        if(!IsLoaded || refreshing || prepareComparison==null)return;
        refreshing=true;
        actions.IsEnabled=false;saveComparison!.IsEnabled=false;
        viewer.Visibility=Visibility.Hidden;
        status.Visibility=Visibility.Visible;status.Text="جارٍ تجهيز المقارنة…";
        displayedComparison=null;
        try{
            var report=await prepareComparison();
            if(lifetime.IsCancellationRequested)return;
            if(renderFolder!=null)try{Directory.Delete(renderFolder,true);}catch(IOException){}catch(UnauthorizedAccessException){}
            renderFolder=Path.Combine(folder,Guid.NewGuid().ToString("N"));
            if(await LoadPreview(report,null)){
                displayedComparison=report;
                saveComparison.IsEnabled=true;
            }
        }catch(Exception ex){if(!lifetime.IsCancellationRequested)status.Text=ex.Message;}
        finally{refreshing=false;actions.IsEnabled=true;}
    }

    public ReportWindow(Statement report)
        :this("معاينة الكشف",report.GroupBookTitle??(report.Person==""?(report.Sheets.FirstOrDefault()?.Name??"الكشف"):"كشف استقطاعات "+report.Person))
    {
        AddWorkbook(report.Excel);
        Loaded+=async (_,_)=>await LoadPreview(report,null);
    }

    public ReportWindow(byte[] pdf,string? title=null,bool exportLetter=false,Func<byte[]>? excel=null,bool editable=false,int? initialPage=null,bool archiveCopy=false,string editCaption="تعديل الكتاب")
        :this(title==null?"معاينة الكتاب":"معاينة "+title,title??"الكتاب")
    {
        this.initialPage=initialPage;
        Button? copy=null;
        if(archiveCopy){
            folder=Path.Combine(clipboardRoot,Guid.NewGuid().ToString("N"));
            var name=A.ReportSheet.FileName(title??"الكتاب").TrimEnd(' ','.');
            if(name.EndsWith(".pdf",StringComparison.OrdinalIgnoreCase))name=name[..^4];
            fileName=name.Length>90?name[..90]:name;
            if(string.IsNullOrWhiteSpace(fileName))fileName="الكتاب";
            if(System.Text.RegularExpressions.Regex.IsMatch(fileName,@"^(CON|PRN|AUX|NUL|CONIN\$|CONOUT\$|(?:COM|LPT)[1-9¹²³]) *(?:\.|$)",System.Text.RegularExpressions.RegexOptions.IgnoreCase))
                fileName="_"+fileName;
            var feedback=new TextBlock{VerticalAlignment=VerticalAlignment.Center,Margin=new Thickness(8,0,8,0)};
            copy=MainWindow.ButtonFor("نسخ الملف",()=>CopyArchiveFile(feedback),FluentIcons.Copy);
            actions.Children.Add(copy);actions.Children.Add(feedback);actions.Visibility=Visibility.Visible;
            copy.IsEnabled=false;
        }
        if(excel!=null)AddWorkbook(path=>File.WriteAllBytes(path,excel()));
        if(title==null)AddAction("العودة إلى التحرير",(_,_)=>Close());
        if(editable)AddAction(editCaption,(_,_)=>{EditRequested=true;Close();});
        if(exportLetter){
            exportAction=AddAction("تصدير الكتاب",(_,_)=>DialogResult=true);
            exportAction.IsEnabled=false;
        }
        Loaded+=async (_,_)=>{
            bool loaded=await LoadPreview(null,pdf);
            if(copy!=null)copy.IsEnabled=loaded;
        };
    }

    internal decimal? ManualAmount {get;private set;}

    internal ReportWindow(string title,bool manual,decimal? initialAmount,Func<decimal?,byte[]> render)
        :this("معاينة "+title,title)
    {
        ManualAmount=initialAmount;
        var edit=MainWindow.ButtonFor("تعديل القالب",()=>{EditRequested=true;Close();},FluentIcons.Edit);
        actions.Children.Add(edit);
        actions.Visibility=Visibility.Visible;
        var field=new TextBox{MinWidth=120,VerticalContentAlignment=VerticalAlignment.Center,
            Text=initialAmount?.ToString("0",System.Globalization.CultureInfo.InvariantCulture)??""};
        if(manual){
            var label=new Label{Content="المبلغ بالدينار",Target=field,VerticalContentAlignment=VerticalAlignment.Center};
            System.Windows.Automation.AutomationProperties.SetName(field,"المبلغ بالدينار");
            actions.Children.Add(label);actions.Children.Add(field);
            actions.Children.Add(MainWindow.ButtonFor("تحديث المعاينة",()=>_=Refresh(),FluentIcons.ArrowSync));
            field.KeyDown+=(_,e)=>{if(e.Key==System.Windows.Input.Key.Enter){e.Handled=true;_=Refresh();}};
            field.TextChanged+=(_,_)=>{
                viewer.Visibility=Visibility.Hidden;
                status.Visibility=Visibility.Visible;status.Text="حدّث المعاينة لعرض المبلغ المعدّل.";
            };
        }
        Loaded+=async (_,_)=>await Refresh();

        async Task Refresh(){
            if(refreshing)return;
            refreshing=true;actions.IsEnabled=false;
            viewer.Visibility=Visibility.Hidden;status.Visibility=Visibility.Visible;
            status.Text="جارٍ إعداد المعاينة…";
            try{
                decimal? amount=null;
                if(manual && !string.IsNullOrWhiteSpace(field.Text)){
                    var parsed=A.PayrollSpreadsheet.ParseMoney(field.Text);
                    if(parsed==null)throw new InvalidDataException("أدخل مبلغاً صحيحاً بالدينار.");
                    amount=A.TemplateLetterPdf.Whole(parsed.Value);
                }
                var pdf=await Task.Run(()=>render(amount),lifetime.Token);
                if(lifetime.IsCancellationRequested)return;
                renderFolder=Path.Combine(folder,Guid.NewGuid().ToString("N"));
                if(await LoadPreview(null,pdf))ManualAmount=amount;
            }catch(Exception ex){
                if(!lifetime.IsCancellationRequested){status.Text=ex.Message;ready.TrySetResult(false);}
            }finally{refreshing=false;actions.IsEnabled=true;}
        }
    }

    ReportWindow(string title,string documentName)
    {
        SetResourceReference(StyleProperty,typeof(Window));
        Title=title;Width=1000;Height=760;MinWidth=620;MinHeight=450;
        WindowStartupLocation=WindowStartupLocation.CenterOwner;FlowDirection=FlowDirection.RightToLeft;
        var name=A.ReportSheet.FileName(documentName);
        fileName="كشف - "+(name.Length>90?name[..90]:name);
        var layout=new DockPanel();
        DockPanel.SetDock(actions,Dock.Top);layout.Children.Add(actions);
        DockPanel.SetDock(status,Dock.Top);layout.Children.Add(status);
        layout.Children.Add(viewer);Content=layout;
        Closed+=(_,_)=>{lifetime.Cancel();ready.TrySetResult(false);viewer.Dispose();Cleanup();};
    }

    internal void AddStatementEdit(bool locked,Action edit)
    {
        var button=MainWindow.ButtonFor("تعديل الكشف",()=>{Close();edit();},FluentIcons.Edit);
        button.IsEnabled=!locked;
        if(locked){
            button.ToolTip="ألغِ اعتماد الفترة من خيارات المطابقة لتعديل الكشف.";
            ToolTipService.SetShowOnDisabled(button,true);
        }
        actions.Children.Add(button);actions.Visibility=Visibility.Visible;
    }

    Button AddAction(string label,RoutedEventHandler handler)
    {
        var button=new Button{Content=label,MinWidth=104,MinHeight=36,Margin=new Thickness(4)};
        button.Click+=handler;actions.Children.Add(button);actions.Visibility=Visibility.Visible;
        return button;
    }

    Button AddWorkbook(Action<string> write)
    {
        return AddAction("حفظ Excel",async (_,_)=>{
            var dialog=new SaveFileDialog{FileName=fileName,Filter="Excel|*.xlsx",DefaultExt=".xlsx"};
            if(dialog.ShowDialog(this)!=true)return;
            var temp=Path.Combine(Path.GetDirectoryName(dialog.FileName)!,"."+Guid.NewGuid().ToString("N")+".xlsx");
            actions.IsEnabled=false;
            try{
                await Task.Run(()=>{write(temp);File.Move(temp,dialog.FileName,true);});
            }catch(Exception ex){if(!lifetime.IsCancellationRequested)DeskMessage.Show(this,ex.Message,"تعذّر حفظ Excel");}
            finally{
                actions.IsEnabled=true;
                try{File.Delete(temp);}catch(IOException){}catch(UnauthorizedAccessException){}
            }
        });
    }

    void Cleanup()
    {
        if(copiedFile)return;
        try{if(Directory.Exists(folder))Directory.Delete(folder,true);}
        catch(IOException){}catch(UnauthorizedAccessException){}
    }

    void CopyArchiveFile(TextBlock feedback)
    {
        try{
            var data=new DataObject();
            data.SetFileDropList(new System.Collections.Specialized.StringCollection{PdfPath});
            using var effect=new MemoryStream(BitConverter.GetBytes((int)DragDropEffects.Copy));
            data.SetData("Preferred DropEffect",effect);
            Clipboard.SetDataObject(data,true);
            // يحتاج مستكشف الملفات إلى المسار حتى بعد إغلاق المعاينة أو التطبيق.
            copiedFile=true;
            feedback.Text="نُسخ الملف. يمكنك لصقه في المجلد المطلوب.";
        }catch(System.Runtime.InteropServices.ExternalException){
            feedback.Text="الحافظة مشغولة. حاول نسخ الملف مرة أخرى.";
            return;
        }
        try{
            foreach(var path in Directory.EnumerateDirectories(clipboardRoot))
                if(path!=folder && Guid.TryParseExact(Path.GetFileName(path),"N",out _) &&
                   Directory.GetLastWriteTimeUtc(path)<DateTime.UtcNow.AddDays(-7))Directory.Delete(path,true);
        }catch(IOException){}catch(UnauthorizedAccessException){}
    }

    static async Task Navigate(CoreWebView2 web,Uri uri,CancellationToken token)
    {
        var done=new TaskCompletionSource<bool>(TaskCreationOptions.RunContinuationsAsynchronously);
        void Completed(object? sender,CoreWebView2NavigationCompletedEventArgs args)=>done.TrySetResult(args.IsSuccess);
        web.NavigationCompleted+=Completed;
        try{
            web.Navigate(uri.AbsoluteUri);
            if(!await done.Task.WaitAsync(token))throw new IOException("تعذّر عرض الكشف.");
        }finally{if(!token.IsCancellationRequested)web.NavigationCompleted-=Completed;}
    }

    async Task<bool> LoadPreview(Statement? report,byte[]? pdf)
    {
        var token=lifetime.Token;
        try{
            Directory.CreateDirectory(renderFolder??folder);
            var profile=Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),"AnbarPayroll","WebView");
            if(viewer.CoreWebView2==null){
                var env=await CoreWebView2Environment.CreateAsync(userDataFolder:profile);
                token.ThrowIfCancellationRequested();
                await viewer.EnsureCoreWebView2Async(env);
                token.ThrowIfCancellationRequested();
                var initialized=viewer.CoreWebView2??throw new IOException("تعذّر تشغيل عارض PDF.");
                initialized.NavigationStarting+=(_,e)=>e.Cancel=permitted==null||!permitted.Equals(new Uri(e.Uri));
                initialized.NewWindowRequested+=(_,e)=>e.Handled=true;
            }
            var web=viewer.CoreWebView2??throw new IOException("تعذّر تشغيل عارض PDF.");
            web.Settings.AreDevToolsEnabled=false;web.Settings.IsWebMessageEnabled=false;
            web.Settings.HiddenPdfToolbarItems=CoreWebView2PdfToolbarItems.None;
            var pdfUri=new Uri(PdfPath);
            var htmlUri=new Uri(Path.ChangeExtension(PdfPath,".html"));
            permitted=pdfUri;
            if(report!=null){
                web.Settings.IsScriptEnabled=false;
                await File.WriteAllTextAsync(htmlUri.LocalPath,await Task.Run(report.Html,token),token);
                permitted=htmlUri;
                await Navigate(web,htmlUri,token);
                var settings=web.Environment.CreatePrintSettings();
                settings.Orientation=report.Landscape?CoreWebView2PrintOrientation.Landscape:CoreWebView2PrintOrientation.Portrait;
                settings.PageWidth=8.2677;settings.PageHeight=11.6929;settings.ShouldPrintBackgrounds=true;settings.ShouldPrintHeaderAndFooter=false;
                if(!await web.PrintToPdfAsync(PdfPath,settings))throw new IOException("تعذّر إنشاء PDF.");
                token.ThrowIfCancellationRequested();
                web.Settings.IsScriptEnabled=true;
            }else{
                await File.WriteAllBytesAsync(PdfPath,pdf!,token);
            }
            if(initialPage is >1)pdfUri=new UriBuilder(pdfUri){Fragment="page="+initialPage}.Uri;
            permitted=pdfUri;
            await Navigate(web,pdfUri,token);
            token.ThrowIfCancellationRequested();
            viewer.Visibility=Visibility.Visible;
            status.Visibility=Visibility.Collapsed;
            if(exportAction!=null)exportAction.IsEnabled=true;
            ready.TrySetResult(true);
            return true;
        }catch(Exception ex){
            if(!token.IsCancellationRequested){
                viewer.Visibility=Visibility.Collapsed;
                status.Text="تعذّر فتح المعاينة. "+ex.Message;
            }
            ready.TrySetResult(false);
            return false;
        }finally{if(token.IsCancellationRequested)Cleanup();}
    }

    internal async Task PrintPdf(string path)
    {
        if(!await Ready.WaitAsync(TimeSpan.FromSeconds(30)))throw new IOException("تعذّرت معاينة الكشف.");
        await Task.Run(()=>File.Copy(PdfPath,path,true));
    }
}
