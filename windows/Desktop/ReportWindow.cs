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
    readonly WebView2 viewer=new(){Visibility=Visibility.Hidden,Margin=new Thickness(8,0,8,8)};
    readonly DataLoadingState loading=new("جارٍ إعداد المعاينة…");
    readonly TextBlock status=new(){Margin=new Thickness(12),TextWrapping=TextWrapping.Wrap,TextAlignment=TextAlignment.Center,
        HorizontalAlignment=HorizontalAlignment.Center,VerticalAlignment=VerticalAlignment.Center,Visibility=Visibility.Collapsed};
    void PreviewError(string message)
    {
        loading.Visibility=Visibility.Collapsed;
        status.Text=message;status.Visibility=Visibility.Visible;
    }
    readonly StackPanel actions=new(){Orientation=Orientation.Horizontal,Margin=new Thickness(8),Visibility=Visibility.Collapsed};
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

    readonly Func<Task<Statement>>? prepareStatement;
    readonly Button? saveStatement,saveCurrentPdf;
    Statement? displayedStatement;
    bool refreshing;

    public ReportWindow(string title,FrameworkElement fields,Func<Task<Statement>> prepare,bool offerPdf=false):this(title,title)
    {
        prepareStatement=prepare;
        actions.Children.Add(fields);
        saveStatement=AddWorkbook(path=>displayedStatement!.Excel(path));
        saveStatement.IsDefault=!offerPdf;
        if(offerPdf){
            saveCurrentPdf=SavePdfAction();
            saveCurrentPdf.IsEnabled=false;
            saveCurrentPdf.IsDefault=true;
        }
        saveStatement.IsEnabled=false;
        Loaded+=(_,_)=>RefreshStatement();
    }
    internal async void RefreshStatement()
    {
        if(!IsLoaded || refreshing || prepareStatement==null)return;
        refreshing=true;
        if(saveCurrentPdf!=null)saveCurrentPdf.IsEnabled=false;
        actions.IsEnabled=false;saveStatement!.IsEnabled=false;
        viewer.Visibility=Visibility.Hidden;
        status.Visibility=Visibility.Collapsed;loading.Visibility=Visibility.Visible;
        displayedStatement=null;
        try{
            var report=await prepareStatement();
            if(lifetime.IsCancellationRequested)return;
            if(renderFolder!=null)try{Directory.Delete(renderFolder,true);}catch(IOException){}catch(UnauthorizedAccessException){}
            renderFolder=Path.Combine(folder,Guid.NewGuid().ToString("N"));
            if(await LoadPreview(report,null)){
                displayedStatement=report;
                saveStatement.IsEnabled=true;
                if(saveCurrentPdf!=null)saveCurrentPdf.IsEnabled=true;
            }
        }catch(Exception ex){if(!lifetime.IsCancellationRequested)PreviewError(ex.Message);}
        finally{refreshing=false;actions.IsEnabled=true;}
    }

    Button SavePdfAction()=>AddAction("حفظ PDF",FluentIcons.Save,()=>{
                var dialog=new SaveFileDialog{FileName=fileName,Filter="PDF|*.pdf",DefaultExt=".pdf"};
                if(dialog.ShowDialog(this)!=true)return;
                try { File.Copy(PdfPath,dialog.FileName,true); }
                catch(Exception ex){DeskMessage.Show(this,ex.Message,Title);}
            });

    internal static ReportWindow ContractPreview(Statement report)
    {
        var split=new CheckBox{Content="تفصيل ٥٪ و١٢٪",VerticalAlignment=VerticalAlignment.Center,Margin=new Thickness(10)};
        var dialog=new ReportWindow(ContractPaymentPerson.Title,split,
            ()=>Task.FromResult(split.IsChecked==true?report.SeparateContractShares():report),offerPdf:true);
        split.Click+=(_,_)=>dialog.RefreshStatement();
        return dialog;
    }

    public ReportWindow(Statement report,string? documentTitle=null,bool offerPdf=false)
        :this(documentTitle==null?"معاينة الكشف":"معاينة "+documentTitle,documentTitle??report.GroupBookTitle??(report.Person==""?(report.Sheets.FirstOrDefault()?.Name??"الكشف"):"كشف استقطاعات "+report.Person))
    {
        var workbook=AddWorkbook(report.Excel);
        workbook.IsDefault=!offerPdf;
        Button? savePdf=null;
        if(offerPdf){
            savePdf=SavePdfAction();
            savePdf.IsDefault=true;
            savePdf.IsEnabled=false;
        }
        Loaded+=async (_,_)=>{var loaded=await LoadPreview(report,null);if(savePdf!=null)savePdf.IsEnabled=loaded;};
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
        if(excel!=null)AddWorkbook(path=>File.WriteAllBytes(path,excel())).IsDefault=!exportLetter;
        if(title==null)AddAction("العودة إلى التحرير",FluentIcons.ChevronRight,Close);
        if(editable)AddAction(editCaption,FluentIcons.Edit,()=>{EditRequested=true;Close();});
        if(exportLetter){
            exportAction=AddAction("تصدير الكتاب",FluentIcons.ArrowDownload,()=>DialogResult=true);
            exportAction.IsDefault=true;
            exportAction.IsEnabled=false;
        }
        Loaded+=async (_,_)=>{
            bool loaded=await LoadPreview(null,pdf);
            if(copy!=null)copy.IsEnabled=loaded;
        };
    }

    internal ReportWindow(string title,Func<byte[]> render):this("معاينة "+title,title)
    {
        actions.Children.Add(MainWindow.ButtonFor("تعديل المسودة",()=>{EditRequested=true;Close();},FluentIcons.Edit));
        actions.Visibility=Visibility.Visible;
        Loaded+=async (_,_)=>{
            try{
                var pdf=await Task.Run(render,lifetime.Token);
                if(!lifetime.IsCancellationRequested)await LoadPreview(null,pdf);
            }catch(Exception ex){
                if(!lifetime.IsCancellationRequested){PreviewError(ex.Message);ready.TrySetResult(false);}
            }
        };
    }

    ReportWindow(string title,string documentName)
    {
        SetResourceReference(StyleProperty,typeof(Window));
        PreviewPalette.Attach(this,viewer);
        Title=title;Width=1000;Height=760;MinWidth=620;MinHeight=450;
        WindowStartupLocation=WindowStartupLocation.CenterOwner;FlowDirection=FlowDirection.RightToLeft;
        var name=A.ReportSheet.FileName(documentName);
        fileName="كشف - "+(name.Length>90?name[..90]:name);
        var layout=new DockPanel();
        var toolbar=new Border{Child=new CommandStrip{Content=actions},Padding=new Thickness(4,1,4,1)};
        toolbar.SetBinding(VisibilityProperty,new System.Windows.Data.Binding("Visibility"){Source=actions});

        var divider=new SectionDivider();
        divider.SetBinding(VisibilityProperty,new System.Windows.Data.Binding("Visibility"){Source=actions});
        DockPanel.SetDock(toolbar,Dock.Top);layout.Children.Add(toolbar);layout.Children.Add(divider);
        var body=new Grid();
        body.Children.Add(viewer);body.Children.Add(loading);body.Children.Add(status);
        layout.Children.Add(body);Content=layout;
        Closed+=(_,_)=>{lifetime.Cancel();ready.TrySetResult(false);viewer.Dispose();Cleanup();};
    }

    internal void AddRefundColumn(A.ReportSheet banks,Func<A.ReportSheet> workplaces,Func<A.ReportSheet,byte[]> render)
    {
        var option=new CheckBox{Content="محل العمل بدل المصرف",VerticalAlignment=VerticalAlignment.Center,
            Margin=new Thickness(10,0,14,0),ToolTip="يغيّر عمود المنتسبين في المعاينة والطباعة وملف Excel فقط."};
        actions.Children.Add(option);
        var displayed=banks;
        var excel=AddWorkbook(path=>File.WriteAllBytes(path,A.XlsxReport.Generate(displayed)));
        excel.IsDefault=true;
        actions.IsEnabled=false;
        Loaded+=async (_,_)=>actions.IsEnabled=await Ready;
        option.Click+=async (_,_)=>{
            bool useWorkplace=option.IsChecked==true;
            actions.IsEnabled=false;
            excel.IsEnabled=false;
            viewer.Visibility=Visibility.Hidden;
            status.Visibility=Visibility.Collapsed;
            loading.Visibility=Visibility.Visible;
            try{
                var next=useWorkplace?workplaces():banks;
                var pdf=await Task.Run(()=>render(next),lifetime.Token);
                if(lifetime.IsCancellationRequested)return;
                var previous=renderFolder;
                renderFolder=Path.Combine(folder,Guid.NewGuid().ToString("N"));
                if(await LoadPreview(null,pdf)){
                    displayed=next;
                    excel.IsEnabled=true;
                }
                if(previous!=null)try{Directory.Delete(previous,true);}catch(IOException){}catch(UnauthorizedAccessException){}
            }catch(Exception ex){if(!lifetime.IsCancellationRequested)PreviewError(ex.Message);}
            finally{actions.IsEnabled=true;}
        };
    }

    internal void AddNoteEditor(Func<Task<byte[]?>> edit)
    {
        var button=AddAction("تعديل الملاحظات",FluentIcons.Edit,async ()=>{
            actions.IsEnabled=false;
            try{
                var pdf=await edit();
                if(pdf==null || lifetime.IsCancellationRequested)return;
                renderFolder=Path.Combine(folder,Guid.NewGuid().ToString("N"));
                viewer.Visibility=Visibility.Hidden;loading.Visibility=Visibility.Visible;
                await LoadPreview(null,pdf);
            }catch(Exception ex){if(!lifetime.IsCancellationRequested)DeskMessage.Show(this,ex.Message,Title);}
            finally{actions.IsEnabled=true;}
        });
        button.IsEnabled=false;
        Loaded+=async (_,_)=>button.IsEnabled=await Ready;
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

    Button AddAction(string label,string icon,Action action)
    {
        var button=MainWindow.ButtonFor(label,action,icon);
        button.MinWidth=104;button.MinHeight=36;actions.Children.Add(button);actions.Visibility=Visibility.Visible;
        return button;
    }

    Button AddWorkbook(Action<string> write)
    {
        return AddAction("حفظ Excel",FluentIcons.Save,async ()=>{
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

    internal static async Task Navigate(CoreWebView2 web,Uri uri,CancellationToken token)
    {
        var done=new TaskCompletionSource<bool>(TaskCreationOptions.RunContinuationsAsynchronously);
        void Completed(object? sender,CoreWebView2NavigationCompletedEventArgs args)=>done.TrySetResult(args.IsSuccess);
        web.NavigationCompleted+=Completed;
        try{
            web.Navigate(uri.AbsoluteUri);
            if(!await done.Task.WaitAsync(token))throw new IOException("تعذّر عرض الكشف.");
        }finally{if(!token.IsCancellationRequested)web.NavigationCompleted-=Completed;}
    }

    static int PageCount(string path)
    {
        using var document=UglyToad.PdfPig.PdfDocument.Open(path);
        return document.NumberOfPages;
    }

    async Task FitDeductionRows(CoreWebView2 web,CoreWebView2PrintSettings settings,int minimumPages,CancellationToken token)
    {
        var normalPages=await Task.Run(()=>PageCount(PdfPath),token);
        if(normalPages<=minimumPages)return;
        var candidate=Path.ChangeExtension(PdfPath,"compact.pdf");
        var applied=await web.ExecuteScriptAsync("document.documentElement.classList.add('compact-deductions'); true");
        if(applied!="true")return;
        token.ThrowIfCancellationRequested();
        if(!await web.PrintToPdfAsync(candidate,settings))return;
        var compactPages=await Task.Run(()=>PageCount(candidate),token);
        token.ThrowIfCancellationRequested();
        if(compactPages<normalPages)File.Move(candidate,PdfPath,true);
        else File.Delete(candidate);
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
                if(report.FitDeductionRows)await FitDeductionRows(web,settings,report.GroupBookTitle==null?report.Sheets.Count:1,token);
                token.ThrowIfCancellationRequested();
                web.Settings.IsScriptEnabled=true;
            }else{
                await File.WriteAllBytesAsync(PdfPath,pdf!,token);
            }
            if(initialPage is >1)pdfUri=new UriBuilder(pdfUri){Fragment="page="+initialPage}.Uri;
            permitted=pdfUri;
            await Navigate(web,pdfUri,token);
            token.ThrowIfCancellationRequested();
            loading.Visibility=Visibility.Collapsed;
            viewer.Visibility=Visibility.Visible;
            status.Visibility=Visibility.Collapsed;
            if(exportAction!=null)exportAction.IsEnabled=true;
            ready.TrySetResult(true);
            return true;
        }catch(Exception ex){
            if(!token.IsCancellationRequested){
                viewer.Visibility=Visibility.Collapsed;
                PreviewError("تعذّر فتح المعاينة. "+ex.Message);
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
