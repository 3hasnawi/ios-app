using System.IO;
using System.Windows;
using System.Windows.Controls;
using Microsoft.Web.WebView2.Core;
using Microsoft.Web.WebView2.Wpf;
using Microsoft.Win32;

namespace AnbarPayroll.Desktop;

internal sealed class ReportWindow : Window
{
    private readonly Statement report;
    private readonly WebView2 viewer=new();
    private readonly Button pdf=new(){Content="تصدير PDF",Margin=new Thickness(4),IsEnabled=false};
    private readonly TextBlock status=new(){Margin=new Thickness(10),VerticalAlignment=VerticalAlignment.Center};
    private readonly string folder=Path.Combine(Path.GetTempPath(),"AnbarPayroll",Guid.NewGuid().ToString("N"));
    private readonly TaskCompletionSource<bool> ready=new(TaskCreationOptions.RunContinuationsAsynchronously);
    private readonly bool previewPdf;
    private readonly Button print=new(){Content="طباعة",Margin=new Thickness(4),IsEnabled=false};
    private readonly CancellationTokenSource lifetime=new();
    private string PdfFile=>Path.Combine(folder,"statement.pdf");
    private bool closed;
    public ReportWindow(Statement model,bool previewPdf=false)
    {
        SetResourceReference(StyleProperty,typeof(Window));
        this.previewPdf=previewPdf;report=model;Title="معاينة الكشف";Width=1000;Height=760;MinWidth=620;MinHeight=450;
        WindowStartupLocation=WindowStartupLocation.CenterOwner;FlowDirection=FlowDirection.RightToLeft;
        var root=new DockPanel();var toolbar=new WrapPanel{Margin=new Thickness(8)};
        var excel=new Button{Content="حفظ Excel",Margin=new Thickness(4)};
        excel.Click+=async (_,_)=>await Save(false);pdf.Click+=async (_,_)=>await Save(true);
        if(previewPdf){
            foreach(var button in new[]{print,pdf,excel}){button.MinWidth=104;button.MinHeight=36;}
            pdf.Content="حفظ PDF";
            print.Click+=(_,_)=>{
                try{viewer.CoreWebView2.ShowPrintUI(CoreWebView2PrintDialogKind.System);}
                catch(Exception ex){MessageBox.Show(this,ex.Message,"تعذّرت الطباعة");}
            };
            toolbar.Children.Add(print);
        }
        toolbar.Children.Add(pdf);toolbar.Children.Add(excel);toolbar.Children.Add(status);
        DockPanel.SetDock(toolbar,Dock.Top);root.Children.Add(toolbar);root.Children.Add(viewer);Content=root;
        Loaded+=async (_,_)=>await LoadPreview();
        Closed+=(_,_)=>{closed=true;lifetime.Cancel();ready.TrySetCanceled();viewer.Dispose();CleanUp();};
    }
    void CleanUp()
    {
        try{if(Directory.Exists(folder))Directory.Delete(folder,true);}
        catch(IOException){}catch(UnauthorizedAccessException){}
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
    async Task LoadPreview()
    {
        try{
            status.Text="جارٍ إعداد المعاينة…";Directory.CreateDirectory(folder);
            var file=Path.Combine(folder,"statement.html");await File.WriteAllTextAsync(file,await Task.Run(report.Html));
            var profile=Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),"AnbarPayroll","WebView");
            var env=await CoreWebView2Environment.CreateAsync(userDataFolder:profile);if(closed)return;
            await viewer.EnsureCoreWebView2Async(env);if(closed)return;
            var web=viewer.CoreWebView2;web.Settings.IsScriptEnabled=false;web.Settings.AreDevToolsEnabled=false;web.Settings.IsWebMessageEnabled=false;
            web.Settings.AreBrowserAcceleratorKeysEnabled=false;
            // نفتح من قائمة العارض أمر النسخ وحده، ويأتي النص من خلية الكشف المعروضة.
            web.ContextMenuRequested+=(_,args)=>{
                if(previewPdf)return;
                var items=args.MenuItems;
                for(int i=items.Count-1;i>=0;i--)
                    if(items[i].Name!="copy")items.RemoveAt(i);
                if(items.Count==0)args.Handled=true;
            };
            await web.AddScriptToExecuteOnDocumentCreatedAsync("""
                document.addEventListener('contextmenu', event => {
                    const cell = event.target.closest?.('td, th');
                    const selection = window.getSelection();
                    if (!cell || !selection || (!selection.isCollapsed && selection.containsNode(cell, true))) return;
                    const range = document.createRange();
                    range.selectNodeContents(cell);
                    selection.removeAllRanges();
                    selection.addRange(range);
                });
                """);
            if(closed)return;
            var uri=new Uri(file);
            var pdfUri=new Uri(PdfFile);
            web.NavigationStarting+=(_,e)=>{
                var target=new Uri(e.Uri);
                e.Cancel=!uri.Equals(target) && !(previewPdf && pdfUri.Equals(target));
            };
            web.NewWindowRequested+=(_,e)=>e.Handled=true;
            await Navigate(web,uri,lifetime.Token);
            if(previewPdf && !closed){
                await RenderPdf(PdfFile);
                if(closed)return;
                web.Settings.IsScriptEnabled=true;
                await Navigate(web,pdfUri,lifetime.Token);
            }
            if(closed)return;
            ready.TrySetResult(true);
            pdf.IsEnabled=print.IsEnabled=true;
            status.Text=previewPdf?"معاينة PDF":"معاينة قبل التصدير";
        }catch(Exception e){
            ready.TrySetResult(false);
            if(!closed)status.Text="تعذّر فتح المعاينة. "+e.Message;
        }finally{if(closed)CleanUp();}
    }
    internal async Task PrintPdf(string path)
    {
        if(!await ready.Task.WaitAsync(TimeSpan.FromSeconds(30)))throw new IOException("تعذّرت معاينة الكشف.");
        if(previewPdf)await Task.Run(()=>File.Copy(PdfFile,path,true));
        else await RenderPdf(path);
    }
    async Task RenderPdf(string path)
    {
        var settings=viewer.CoreWebView2.Environment.CreatePrintSettings();
        settings.Orientation=report.Landscape?CoreWebView2PrintOrientation.Landscape:CoreWebView2PrintOrientation.Portrait;
        settings.PageWidth=8.2677;settings.PageHeight=11.6929;settings.ShouldPrintBackgrounds=true;settings.ShouldPrintHeaderAndFooter=false;
        if(!await viewer.CoreWebView2.PrintToPdfAsync(path,settings))throw new IOException("تعذّر إنشاء PDF.");
    }
    async Task Save(bool isPdf)
    {
        string ext=isPdf?"pdf":"xlsx";
        var d=new SaveFileDialog{FileName=report.Person==""?report.Sheets[0].Name:"كشف استقطاعات "+report.Person,Filter=ext.ToUpperInvariant()+"|*."+ext,DefaultExt=ext};
        if(d.ShowDialog(this)!=true)return;
        string temp=Path.Combine(Path.GetDirectoryName(d.FileName)!,"."+Guid.NewGuid().ToString("N")+"."+ext);
        IsEnabled=false;
        try{
            if(isPdf)await PrintPdf(temp);
            else await Task.Run(()=>report.Excel(temp));
            File.Move(temp,d.FileName,true);status.Text="تم حفظ الكشف.";
        }catch(Exception e){MessageBox.Show(this,e.Message,"تعذّر تصدير الكشف");}
        finally{IsEnabled=true;if(File.Exists(temp))File.Delete(temp);}
    }
}
