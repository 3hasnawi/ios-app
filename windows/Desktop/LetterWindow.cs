using System.IO;
using Microsoft.Web.WebView2.Core;
using Microsoft.Web.WebView2.Wpf;
using System.Windows.Threading;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Automation;
using System.Windows.Controls.Primitives;
using System.Windows.Media;
using System.Windows.Input;
using System.Windows.Data;
using A=SalaryDesktop.Core;

namespace AnbarPayroll.Desktop;

internal sealed class LetterWindow:ActionWindow
{
    readonly A.LetterTemplate initial;
    readonly Dictionary<string,TextBox> fields=new();
    readonly Dictionary<string,ComboBox> options=new();
    readonly Dictionary<string,int> sizes;
    bool kashidaChanged;
    readonly ToggleButton bold=new(){Content="متن عريض",FontWeight=FontWeights.Bold,FontSize=15,Margin=new Thickness(2,10,2,0),MinHeight=36,ToolTip="خط عريض للمتن",HorizontalContentAlignment=HorizontalAlignment.Center};
    readonly WebView2CompositionControl viewer=new();
    readonly CancellationTokenSource lifetime=new();
    readonly string previewFolder=Path.Combine(Path.GetTempPath(),"AnbarPayroll",Guid.NewGuid().ToString("N"));
    Uri? previewUri;
    readonly DispatcherTimer redraw=new(){Interval=TimeSpan.FromMilliseconds(350)};
    readonly Func<A.LetterTemplate,byte[]> render;
    readonly DataLoadingState previewLoading=new("جارٍ تحديث الكتاب…");
    readonly TextBlock previewStatus=new(){TextWrapping=TextWrapping.Wrap,Margin=new Thickness(12,4,12,4),
        VerticalAlignment=VerticalAlignment.Center,HorizontalAlignment=HorizontalAlignment.Center,TextAlignment=TextAlignment.Center};
    CancellationTokenSource? pending;
    bool rendering;
    readonly TextBlock error=new(){TextWrapping=TextWrapping.Wrap};
    StackPanel page=null!;
    static readonly string[] sections=["بيانات الكتاب","المتن","التنسيق","التواقيع","المرفقات"];
    readonly StackPanel[] pages=sections.Select(_=>new StackPanel{Margin=new Thickness(18,6,18,18)}).ToArray();
    readonly TabControl tabs=new(){FlowDirection=FlowDirection.LeftToRight};
    readonly Button expand;
    byte[]? currentPdf;
    internal FrameworkElement PreviewSurface=>viewer;
    internal TabControl EditorTabs=>tabs;
    int x,y;
    string? kashida;
    internal bool DocumentVisible {get;private set;}
    public bool UseBankCommittee {get;private set;}
    public A.LetterTemplate? Result {get;private set;}

    public LetterWindow(A.LetterTemplate template,string kind,A.BackupSnapshot snapshot,bool accountEnabled,Action<A.LetterTemplate> validate,Func<A.LetterTemplate,byte[]> preview,string month="",A.GroupLetterSettings? committee=null){
        PreviewPalette.Attach(this,viewer);
        error.SetResourceReference(TextBlock.ForegroundProperty,"SystemFillColorCriticalBrush");
        render=preview;initial=template;sizes=new(template.FontSizes??[]);Title=kind=="custom"?"تحرير المسودة":"قالب الكتاب";Width=Math.Min(1240,SystemParameters.WorkArea.Width);Height=Math.Min(860,SystemParameters.WorkArea.Height);MinHeight=450;MinWidth=Math.Min(740,SystemParameters.WorkArea.Width);WindowStartupLocation=WindowStartupLocation.CenterOwner;FlowDirection=FlowDirection.RightToLeft;
        ShowFlyoutCaption=false;
        var root=new DockPanel{FlowDirection=FlowDirection.LeftToRight};
        Content=root;
        var top=new DockPanel{Margin=new Thickness(18,10,18,10)};
        DockPanel.SetDock(top,Dock.Top);root.Children.Add(top);
        var actions=new StackPanel{Orientation=Orientation.Horizontal};
        DockPanel.SetDock(actions,Dock.Right);top.Children.Add(actions);
        var cancel=MainWindow.ButtonFor("إلغاء",()=>DialogResult=false);
        cancel.IsCancel=true;
        actions.Children.Add(cancel);
        var save=MainWindow.ButtonFor(kind=="custom"?"حفظ المسودة":"حفظ القالب",()=>{
            try{error.Text="";var t=Read();validate(t);Result=t;DialogResult=true;}
            catch(Exception ex){error.Text=ex.Message;}
        },FluentIcons.Save,true,acceptOnEnter:true);
        actions.Children.Add(save);
        var identity=new DockPanel{Background=Brushes.Transparent};
        identity.MouseLeftButtonDown+=(_,e)=>{if(e.ButtonState==MouseButtonState.Pressed)DragMove();};
        top.Children.Add(identity);
        var badge=new Border{CornerRadius=new CornerRadius(11),Width=42,Height=42,Margin=new Thickness(0,0,12,0),
            Child=SectionIcon(FluentIcons.Document,23)};
        badge.SetResourceReference(Border.BackgroundProperty,"DeskSoft");
        identity.Children.Add(badge);
        var heading=new StackPanel{VerticalAlignment=VerticalAlignment.Center};
        identity.Children.Add(heading);
        var title=new TextBlock{Text=template.Title,FontSize=16,FontWeight=FontWeights.SemiBold,
            TextTrimming=TextTrimming.CharacterEllipsis,TextAlignment=TextAlignment.Left,FlowDirection=FlowDirection.RightToLeft};
        heading.Children.Add(title);
        var type=kind switch{"custom"=>"مسودة","refund"=>"إعادة المبالغ",_=>"قالب أساسي"};
        var subtitle=new TextBlock{Text=type+(month.Length==0?"":"  ·  "+month),FlowDirection=FlowDirection.RightToLeft,
            TextAlignment=TextAlignment.Left,TextTrimming=TextTrimming.CharacterEllipsis};
        subtitle.SetResourceReference(TextBlock.ForegroundProperty,"DeskDim");
        heading.Children.Add(subtitle);

        var workspace=new Grid();
        var border=new Border{Child=workspace,BorderThickness=new Thickness(0,1,0,0)};
        border.SetResourceReference(Border.BorderBrushProperty,"DeskLine");
        root.Children.Add(border);
        workspace.ColumnDefinitions.Add(new ColumnDefinition{Width=new GridLength(57,GridUnitType.Star),MinWidth=300});
        workspace.ColumnDefinitions.Add(new ColumnDefinition{Width=new GridLength(5)});
        workspace.ColumnDefinitions.Add(new ColumnDefinition{Width=new GridLength(43,GridUnitType.Star),MinWidth=340,MaxWidth=460});
        var tools=new DockPanel();
        Grid.SetColumn(tools,2);workspace.Children.Add(tools);
        error.FlowDirection=FlowDirection.RightToLeft;
        error.Margin=new Thickness(18,0,18,6);DockPanel.SetDock(error,Dock.Bottom);tools.Children.Add(error);
        tabs.SetResourceReference(TemplateProperty,"LetterEditorTabs");
        AutomationProperties.SetName(tabs,kind=="custom"?"أقسام المسودة":"أقسام القالب");
        string[] icons=[FluentIcons.DocumentData,FluentIcons.TextBulletListLtr,FluentIcons.Color,FluentIcons.Edit,FluentIcons.DocumentMultiple];
        for(int i=0;i<sections.Length;i++){
            var header=new StackPanel{HorizontalAlignment=HorizontalAlignment.Center};
            var icon=SectionIcon(icons[i],20);
            header.Children.Add(icon);
            var titleText=new TextBlock{Text=sections[i],FontSize=12,FontWeight=FontWeights.SemiBold,Margin=new Thickness(0,4,0,0),
                FlowDirection=FlowDirection.RightToLeft,TextAlignment=TextAlignment.Center,TextWrapping=TextWrapping.Wrap};
            header.Children.Add(titleText);
            pages[i].FlowDirection=FlowDirection.RightToLeft;
            var panel=new ScrollViewer{Content=pages[i],VerticalScrollBarVisibility=ScrollBarVisibility.Auto,
                HorizontalScrollBarVisibility=ScrollBarVisibility.Disabled};
            var tab=new TabItem{Header=header,Content=panel,Padding=new Thickness(2,7,2,7)};
            // Only the header takes the selection color. The fields on the page keep their own ink.
            var ink=new Binding{Path=new PropertyPath("(0)",TextBlock.ForegroundProperty),
                RelativeSource=new RelativeSource(RelativeSourceMode.FindAncestor,typeof(ContentPresenter),1)};
            icon.SetBinding(ForegroundProperty,ink);
            titleText.SetBinding(TextBlock.ForegroundProperty,ink);
            AutomationProperties.SetName(tab,sections[i]);
            tabs.Items.Add(tab);
        }
        tools.Children.Add(tabs);

        var previewPane=new DockPanel{Margin=new Thickness(14,8,14,14)};
        workspace.Children.Add(previewPane);
        var previewBar=new DockPanel{Margin=new Thickness(0,0,0,6)};
        DockPanel.SetDock(previewBar,Dock.Top);previewPane.Children.Add(previewBar);
        expand=MainWindow.ButtonFor("عرض وطباعة",OpenPreview,FluentIcons.Eye);
        expand.IsEnabled=false;
        DockPanel.SetDock(expand,Dock.Right);previewBar.Children.Add(expand);
        previewBar.Children.Add(new TextBlock{Text=kind=="custom"?"معاينة المسودة":"معاينة التنسيق",
            FontWeight=FontWeights.SemiBold,FontSize=15,VerticalAlignment=VerticalAlignment.Center});
        var canvas=new Grid();
        canvas.SetResourceReference(Panel.BackgroundProperty,"DeskLine");
        previewStatus.FlowDirection=FlowDirection.RightToLeft;
        canvas.Children.Add(viewer);canvas.Children.Add(previewLoading);canvas.Children.Add(previewStatus);
        previewPane.Children.Add(canvas);
        var splitter=new GridSplitter{Width=5,HorizontalAlignment=HorizontalAlignment.Stretch,ResizeDirection=GridResizeDirection.Columns};
        splitter.SetResourceReference(BackgroundProperty,"DeskLine");
        Grid.SetColumn(splitter,1);workspace.Children.Add(splitter);
        page=pages[0];
        bool refund=kind=="refund";
        Field("title",kind=="custom"?"اسم المسودة":"اسم القالب",template.Title,locked:refund).TextChanged+=(_,_)=>title.Text=fields["title"].Text;
        Field("header","الترويسة",template.Header,true).MinLines=4;
        var references=new UniformGrid{Rows=1,Columns=2};
        pages[0].Children.Add(references);
        page=new StackPanel{Margin=new Thickness(0,0,0,6)};
        references.Children.Add(page);
        Field("number","العدد",template.Number,locked:refund);
        page=new StackPanel{Margin=new Thickness(0,0,8,6)};
        references.Children.Add(page);
        Field("outgoing","تاريخ الصادر",template.OutgoingDate??template.OutgoingMonth??"").FlowDirection=FlowDirection.LeftToRight;
        page=pages[0];
        Label("اترك تاريخ الصادر فارغاً لاستخدام شهر الإصدار بتوقيت بغداد.");
        Field("recipient","إلى",template.Recipient);Field("subject","الموضوع",template.Subject,locked:refund);
        page=pages[1];
        Phrase("opening","الافتتاحية",template.OpeningText,A.LetterTemplate.DefaultOpening);
        page=pages[2];

        ComboBox Tool(string name,string[] labels,int index){
            var box=new ComboBox{ItemsSource=labels,SelectedIndex=index,ToolTip=name,Margin=new Thickness(2),VerticalContentAlignment=VerticalAlignment.Center};
            Label(name);AutomationProperties.SetName(box,name);page.Children.Add(box);return box;
        }
        string[] partNames=["الترويسة","العدد والتاريخ","الجهة","الموضوع","التحية","المتن","عبارة الختام","المرفقات","التواقيع","نسخة منه إلى","جدول الكتاب"];
        var editableParts=A.LetterTemplate.Parts.Zip(partNames).Where(part=>kind!="custom" || part.First!="attachments").ToArray();
        var parts=Tool("جزء الكتاب",editableParts.Select(part=>part.Second).ToArray(),5);
        var pts=Tool("حجم الخط بالنقاط",["14 · تلقائي",..Enumerable.Range(8,17).Select(n=>n.ToString())],0);
        bool updating=false;
        void LoadSize(){
            updating=true;
            pts.ItemsSource=new[]{parts.SelectedIndex==5?"14 · تلقائي":"تلقائي"}.Concat(Enumerable.Range(8,17).Select(n=>n.ToString())).ToArray();
            pts.SelectedIndex=sizes.TryGetValue(editableParts[parts.SelectedIndex].First,out var size)?size-7:0;updating=false;
        }
        LoadSize();parts.SelectionChanged+=(_,_)=>LoadSize();pts.SelectionChanged+=(_,_)=>{if(updating)return;string part=editableParts[parts.SelectedIndex].First;if(pts.SelectedIndex==0)sizes.Remove(part);else sizes[part]=pts.SelectedIndex+7;QueuePreview();};
        bold.IsChecked=template.BodyBold??false;AutomationProperties.SetName(bold,"خط عريض للمتن");page.Children.Add(bold);
        var spacing=Tool("تباعد أسطر المتن بالنقاط",["متقارب · ٠","متوسط · ٣","واسع · ٨"],template.BodySpacing switch{"compact"=>0,"wide"=>2,_=>1});
        options.Add("spacing",spacing);
        KashidaChoices(template.BodyKashida);
        page=pages[1];
        if(refund)Label("احتفظ بكل حقل بين الأقواس مرة واحدة. تُملأ الحقول تلقائياً من الدفعة.");
        var body=Field("body","المتن",template.Body,true);
        body.MinLines=7;body.MaxLines=12;body.VerticalScrollBarVisibility=ScrollBarVisibility.Auto;
        if(!body.IsReadOnly){
            body.PreviewKeyDown+=(_,e)=>{
                if(TryManualBreak(body,e.Key,e.KeyboardDevice.Modifiers))e.Handled=true;
            };
            Label("Shift + Enter لمدّ السطر حتى الهامش، وEnter لفقرة جديدة.");
        }
        Phrase("closing","الختامية",template.ClosingText,A.LetterTemplate.DefaultClosing);
        if(!refund)Field("bodyMonth","شهر المتن وسنته",template.BodyMonth??"");
        page=pages[0];
        if(accountEnabled){
            var account=Field("account","حساب المستفيد",template.Account,locked:template.TransferLink!=null);
            if(template.TransferLink==null && snapshot.Accounts.Any()){
                var choices=snapshot.Accounts.SelectMany(a=>new[]{a.Iban,a.LocalAccount}.Where(n=>!string.IsNullOrWhiteSpace(n)).Distinct()
                    .Select(n=>new {Label=a.Entity+" · "+a.Branch+" · "+n,Number=n})).ToArray();
                Label("اختيار حساب محفوظ");
                var picker=new ComboBox{ItemsSource=choices,DisplayMemberPath="Label",SelectedValuePath="Number",IsTextSearchEnabled=true};
                picker.SelectionChanged+=(_,_)=>{if(picker.SelectedValue is string number)account.Text=number;};
                page.Children.Add(picker);
            }
        }
        if(kind is "food_company" or "food_tax")Field("food","رقم وتاريخ عقد الإطعام",template.FoodContractReference??"");
        page=pages[3];
        Field("committeeDate","تاريخ توقيع اللجنة",template.CommitteeDate??"").FlowDirection=FlowDirection.LeftToRight;
        Label("اترك تاريخ اللجنة فارغاً لاستخدام شهر الإصدار بتوقيت بغداد.");
        if(!refund && kind!="custom" && A.GroupLetterSettingsReader.BankCommittee(snapshot) is {} bank)
            committee=bank.Apply(template.Style());
        if(committee!=null){
            if(new[]{committee.First,committee.Second,committee.Third}.Any(v=>!string.IsNullOrWhiteSpace(v))){
                var restore=new Button{Content="استرجاع التواقيع الافتراضية",HorizontalAlignment=HorizontalAlignment.Left};
                restore.Click+=(_,_)=>{
                    UseBankCommittee=true;
                    fields["first"].Text=committee.First;
                    fields["second"].Text=committee.Second;
                    fields["third"].Text=committee.Third;
                };
                page.Children.Add(restore);
            }else Label("يمكنك حفظ التواقيع الافتراضية في إعدادات كشف البنك.");
        }
        Field("first","التوقيع الأول",template.FirstSigner,true);Field("second","التوقيع الثاني",template.SecondSigner,true);Field("third","التوقيع الثالث",template.ThirdSigner,true);
        Label("لكل عضو اكتب العنوان الوظيفي والاسم والمنصب في ثلاثة أسطر.");
        SignatureArrows();
        page=pages[4];
        Field("attachments","المرفقات",template.Attachments??"",true,refund);
        Field("footer","نسخة منه إلى",template.Footer,true,refund);
        bold.SetResourceReference(StyleProperty,"LetterToggle");
        tabs.SelectedIndex=1;
        foreach(var field in fields.Values)field.TextChanged+=(_,_)=>QueuePreview();
        spacing.SelectionChanged+=(_,_)=>QueuePreview();
        bold.Click+=(_,_)=>QueuePreview();
        redraw.Tick+=async (_,_)=>{redraw.Stop();await RefreshDocument();};
        Loaded+=(_,_)=>QueuePreview();
        Closed+=(_,_)=>{
            redraw.Stop();lifetime.Cancel();pending?.Cancel();
            viewer.Dispose();
            DeletePreviewFiles();
        };
    }

    static CenteredIcon SectionIcon(string glyph,double size){
        var icon=new CenteredIcon{Text=glyph,FontSize=size,HorizontalAlignment=HorizontalAlignment.Center,
            VerticalAlignment=VerticalAlignment.Center};
        icon.SetResourceReference(ForegroundProperty,"DeskAccentInk");
        return icon;
    }

    void OpenPreview(){
        if(currentPdf!=null)new ReportWindow(currentPdf){Owner=this}.ShowDialog();
    }

    internal static bool TryManualBreak(TextBox body, Key key, ModifierKeys modifiers){
        if(key!=Key.Return || modifiers!=ModifierKeys.Shift || body.IsReadOnly)return false;
        int start=body.SelectionStart;
        using(body.DeclareChangeBlock()){
            body.SelectedText="\u2028";
            body.Select(start+1,0);
        }
        return true;
    }

    void QueuePreview(){
        if(!IsLoaded)return;
        currentPdf=null;expand.IsEnabled=false;DocumentVisible=false;
        pending?.Cancel();
        redraw.Stop();redraw.Start();
    }

    async Task RefreshDocument(){
        if(rendering || !IsLoaded)return;
        using var job=new CancellationTokenSource();
        pending=job;rendering=true;
        previewStatus.Visibility=Visibility.Collapsed;
        previewLoading.Visibility=Visibility.Visible;
        try{
            var template=Read();
            var token=job.Token;
            var pdf=await Task.Run(()=>render(template),token);
            token.ThrowIfCancellationRequested();
            var browser=viewer.CoreWebView2;
            if(browser==null){
                var profile=Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),"AnbarPayroll","WebView");
                var env=await CoreWebView2Environment.CreateAsync(userDataFolder:profile);
                lifetime.Token.ThrowIfCancellationRequested();
                await viewer.EnsureCoreWebView2Async(env);
                lifetime.Token.ThrowIfCancellationRequested();
                browser=viewer.CoreWebView2??throw new IOException("تعذّر تشغيل عارض PDF.");
                browser.NavigationStarting+=(_,e)=>e.Cancel=previewUri==null||!previewUri.Equals(new Uri(e.Uri));
                browser.NewWindowRequested+=(_,e)=>e.Handled=true;
                browser.Settings.AreDevToolsEnabled=false;
                browser.Settings.IsWebMessageEnabled=false;
            }
            token.ThrowIfCancellationRequested();
            Directory.CreateDirectory(previewFolder);
            var next=new Uri(Path.Combine(previewFolder,Guid.NewGuid().ToString("N")+".pdf"));
            await File.WriteAllBytesAsync(next.LocalPath,pdf,token);
            token.ThrowIfCancellationRequested();
            previewUri=next;
            await ReportWindow.Navigate(browser,next,lifetime.Token);
            token.ThrowIfCancellationRequested();
            viewer.Visibility=Visibility.Visible;
            currentPdf=pdf;expand.IsEnabled=true;DocumentVisible=true;
            previewLoading.Visibility=Visibility.Collapsed;
            DeletePreviewFiles(next.LocalPath);
        }catch(Exception ex){
            if(!job.IsCancellationRequested){
                DocumentVisible=false;
                viewer.Visibility=Visibility.Hidden;
                previewLoading.Visibility=Visibility.Collapsed;
                previewStatus.Text=ex.Message;previewStatus.Visibility=Visibility.Visible;
            }
        }finally{
            rendering=false;pending=null;
            if(lifetime.IsCancellationRequested)DeletePreviewFiles();
            else if(job.IsCancellationRequested)QueuePreview();
        }
    }

    void DeletePreviewFiles(string? keep=null){
        try{
            if(!Directory.Exists(previewFolder))return;
            if(keep==null)Directory.Delete(previewFolder,true);
            else foreach(var path in Directory.EnumerateFiles(previewFolder)){
                if(path!=keep)File.Delete(path);
            }
        }catch(IOException){}catch(UnauthorizedAccessException){}
    }

    void Phrase(string key,string title,string? saved,string standard){
        var box=Field(key,title,saved??standard,true);
        var reset=MainWindow.ButtonFor("استعادة النص الأصلي",()=>box.Text=standard);
        reset.HorizontalAlignment=HorizontalAlignment.Right;
        void Refresh()=>reset.Visibility=box.Text==standard?Visibility.Collapsed:Visibility.Visible;
        box.TextChanged+=(_,_)=>Refresh();Refresh();page.Children.Add(reset);
    }

    void KashidaChoices(string? saved){
        kashida=saved;
        Label("الكشيدة");
        var row=new StackPanel{Orientation=Orientation.Horizontal};page.Children.Add(new CommandStrip{Content=row});
        var choices=new List<ToggleButton>();
        string[] values=["none","low","medium","high"], labels=["ضبط","صغيرة","متوسطة","كبيرة"];
        for(int index=0;index<values.Length;index++){
            string value=values[index],label=labels[index];
            var glyph=new StackPanel{HorizontalAlignment=HorizontalAlignment.Center,FlowDirection=FlowDirection.LeftToRight};
            for(int line=0;line<3;line++){
                var stroke=new Border{Width=line==1?10+index*4:22,Height=1.5,Margin=new Thickness(0,1,0,1)};
                stroke.SetBinding(Border.BackgroundProperty,new Binding("Foreground"){RelativeSource=new RelativeSource(RelativeSourceMode.FindAncestor,typeof(ToggleButton),1)});glyph.Children.Add(stroke);
            }
            glyph.Children.Add(new TextBlock{Text=label,HorizontalAlignment=HorizontalAlignment.Center});
            var choice=new ToggleButton{Content=glyph,ToolTip="الكشيدة "+label,Margin=new Thickness(2),MinWidth=48,Padding=new Thickness(4),IsChecked=(saved??"none")==value};
            choice.SetResourceReference(StyleProperty,"LetterToggle");
            choices.Add(choice);
            AutomationProperties.SetName(choice,"الكشيدة "+label);
            choice.Click+=(_,_)=>{
                foreach(var button in choices)button.IsChecked=button==choice;
                kashida=value;kashidaChanged=true;QueuePreview();
            };
            row.Children.Add(choice);
        }
    }

    void SignatureArrows(){
        x=initial.SignatureHorizontalOffset??0;y=initial.SignatureVerticalOffset??0;
        var row=new StackPanel{Orientation=Orientation.Horizontal,FlowDirection=FlowDirection.LeftToRight,HorizontalAlignment=HorizontalAlignment.Right};
        page.Children.Add(row);
        var moves=new List<(Button Button,int Dx,int Dy)>();
        var reset=new Button{Content="إعادة الموضع"};
        reset.Click+=(_,_)=>Move(0,0);
        void Move(int left,int top){
            x=Math.Clamp(left,-30,30);y=Math.Clamp(top,-60,60);
            QueuePreview();
            foreach(var move in moves)move.Button.IsEnabled=(Math.Clamp(x+move.Dx,-30,30),Math.Clamp(y+move.Dy,-60,60))!=(x,y);
            reset.Visibility=x!=0||y!=0?Visibility.Visible:Visibility.Collapsed;
        }
        foreach(var (symbol,title,dx,dy) in new[]{("←","تحريك لليسار",-5,0),("→","تحريك لليمين",5,0),("↑","تحريك للأعلى",0,-5),("↓","تحريك للأسفل",0,5)}){
            var arrow=new Button{Content=symbol,ToolTip=title,Width=32,Height=32,Padding=new Thickness(0),FontSize=16,HorizontalContentAlignment=HorizontalAlignment.Center,VerticalContentAlignment=VerticalAlignment.Center};
            arrow.SetResourceReference(StyleProperty,"DeskIconButton");AutomationProperties.SetName(arrow,title);
            arrow.Click+=(_,_)=>Move(x+dx,y+dy);row.Children.Add(arrow);moves.Add((arrow,dx,dy));
        }
        row.Children.Add(reset);Move(x,y);
    }

    void Label(string name)=>page.Children.Add(new TextBlock{Text=name,TextWrapping=TextWrapping.Wrap,Margin=new Thickness(0,9,0,4)});
    TextBox Field(string key,string name,string value,bool multi=false,bool locked=false){Label(name);var box=new TextBox{Text=value,IsReadOnly=locked,AcceptsReturn=multi,TextWrapping=TextWrapping.Wrap,MinLines=multi?2:1,Padding=new Thickness(5)};page.Children.Add(box);fields.Add(key,box);return box;}
    A.LetterTemplate Read(){
        string V(string k,string? fallback="")=>fields.TryGetValue(k,out var b)?b.Text.ReplaceLineEndings("\n").Trim():fallback??"";
        string? PhraseValue(string key,string standard)=>V(key)==standard?null:V(key);
        int Index(string k)=>options[k].SelectedIndex;
        string outgoing=V("outgoing");
        bool monthOnly=outgoing.Length is 1 or 2 && outgoing.All(char.IsDigit);
        return initial with{Title=V("title"),Header=V("header"),Number=V("number"),Recipient=V("recipient"),Subject=V("subject"),Body=A.LetterTemplate.EditorBody(fields["body"].Text),OpeningText=PhraseValue("opening",A.LetterTemplate.DefaultOpening),ClosingText=PhraseValue("closing",A.LetterTemplate.DefaultClosing),Footer=V("footer"),
            FirstSigner=V("first"),SecondSigner=V("second"),ThirdSigner=V("third"),Attachments=V("attachments"),Account=V("account",initial.Account),
            BodyKashida=kashidaChanged?kashida:initial.BodyKashida,BodyAlignment=kashidaChanged?"justified":initial.BodyAlignment,BodySpacing=new[]{"compact","medium","wide"}[Index("spacing")],BodyBold=bold.IsChecked,
            FontSizes=new(sizes),SignatureVerticalOffset=y,SignatureHorizontalOffset=x,
            CommitteeDate=V("committeeDate") is {Length:>0} date?date:null,
            FoodContractReference=V("food",initial.FoodContractReference),BodyMonth=V("bodyMonth",initial.BodyMonth),OutgoingMonth=monthOnly?outgoing:null,OutgoingDate=!monthOnly && outgoing.Length>0?outgoing:null};
    }
}
