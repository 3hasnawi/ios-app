using System.Windows;
using System.Windows.Controls;
using System.Windows.Automation;
using System.Windows.Controls.Primitives;
using System.Windows.Media;
using A=SalaryDesktop.Core;

namespace AnbarPayroll.Desktop;

internal sealed class LetterWindow:Window
{
    readonly A.LetterTemplate initial;
    readonly Dictionary<string,TextBox> fields=new();
    readonly Dictionary<string,ComboBox> options=new();
    readonly Dictionary<string,int> sizes;
    bool kashidaChanged;
    readonly CheckBox bold=new(){Content="متن عريض"};
    readonly TextBlock error=new(){TextWrapping=TextWrapping.Wrap};
    StackPanel page=null!;
    static readonly string[] sections=["بيانات الكتاب","الافتتاحية والختامية","المتن","اللجنة والتواقيع","المرفقات والنسخ","ربط"];
    readonly StackPanel[] pages=sections.Select(_=>new StackPanel()).ToArray();
    readonly ComboBox sectionPicker=new(){ItemsSource=sections,HorizontalAlignment=HorizontalAlignment.Center,VerticalAlignment=VerticalAlignment.Center};
    readonly ContentControl sectionHost=new();
    readonly ScrollViewer scroll=new(){VerticalScrollBarVisibility=ScrollBarVisibility.Auto};
    readonly TranslateTransform signatureMove=new();
    int x,y;
    string? kashida;
    A.LetterBeneficiaryLink? link;
    sealed record AccountChoice(A.ExecutionAccount Account,string Number){
        public string Label=>Account.Entity+" · "+Account.Branch+" · "+Number;
    }
    public string PreviewCaption {get;set;}="معاينة الكتاب";
    public A.LetterTemplate? Result {get;private set;}

    public LetterWindow(A.LetterTemplate template,string kind,A.BackupSnapshot snapshot,string month,bool accountEnabled,Action<A.LetterTemplate> validate,Func<A.LetterTemplate,byte[]> preview,Func<A.TransferSnapshot>? loadTransfers=null){
        SetResourceReference(StyleProperty,typeof(Window));
        error.SetResourceReference(TextBlock.ForegroundProperty,"SystemFillColorCriticalBrush");
        link=template.TransferLink;initial=template;sizes=new(template.FontSizes??[]);Title="قالب الكتاب";Width=810;Height=740;MinHeight=460;MinWidth=560;WindowStartupLocation=WindowStartupLocation.CenterOwner;FlowDirection=FlowDirection.RightToLeft;
        var root=new DockPanel();Content=root;
        var actions=new Grid{Margin=new Thickness(12,6,12,6)};
        actions.ColumnDefinitions.Add(new ColumnDefinition());
        actions.ColumnDefinitions.Add(new ColumnDefinition{Width=GridLength.Auto});
        actions.ColumnDefinitions.Add(new ColumnDefinition());
        AutomationProperties.SetName(sectionPicker,"أقسام القالب");
        Grid.SetColumn(sectionPicker,1);actions.Children.Add(sectionPicker);
        DockPanel.SetDock(actions,Dock.Top);root.Children.Add(actions);
        var save=MainWindow.ButtonFor("حفظ",()=>{
            try{error.Text="";var t=Read();validate(t);Result=t;DialogResult=true;}
            catch(Exception ex){error.Text=ex.Message;}
        },FluentIcons.Save,true);
        save.HorizontalAlignment=HorizontalAlignment.Right;actions.Children.Add(save);
        var showPreview=MainWindow.ButtonFor("معاينة الكتاب",async ()=>{
            try{
                var t=Read();IsEnabled=false;error.Text="جارٍ إعداد المعاينة…";
                var pdf=await Task.Run(()=>preview(t));
                if(IsLoaded){error.Text="";IsEnabled=true;new ReportWindow(pdf){Owner=this,Title=PreviewCaption}.ShowDialog();}
            }catch(Exception e){error.Text=e.Message;}finally{IsEnabled=true;}
        },FluentIcons.Eye);
        var secondary=new StackPanel{Orientation=Orientation.Horizontal,HorizontalAlignment=HorizontalAlignment.Left};
        secondary.Children.Add(showPreview);secondary.Children.Add(MainWindow.ButtonFor("إلغاء",()=>DialogResult=false));
        Grid.SetColumn(secondary,2);actions.Children.Add(secondary);
        error.Margin=new Thickness(16,4,16,6);DockPanel.SetDock(error,Dock.Bottom);root.Children.Add(error);
        var content=new StackPanel{Margin=new Thickness(20,4,20,16)};
        content.Children.Add(sectionHost);scroll.Content=content;root.Children.Add(scroll);
        sectionPicker.SelectionChanged+=(_,_)=>{if(sectionPicker.SelectedIndex>=0){sectionHost.Content=pages[sectionPicker.SelectedIndex];scroll.ScrollToTop();}};
        page=pages[0];
        bool custom=kind=="custom",refund=kind=="refund";
        Field("title","اسم القالب",template.Title,locked:refund);
        Field("header","الترويسة",template.Header,true);Field("number","العدد",template.Number,locked:refund);
        Field("recipient","إلى",template.Recipient);Field("subject","الموضوع",template.Subject,locked:refund);
        page=pages[1];
        Phrase("opening","الافتتاحية",template.OpeningText,A.LetterTemplate.DefaultOpening);
        Phrase("closing","الختامية",template.ClosingText,A.LetterTemplate.DefaultClosing);
        page=pages[2];var body=Field("body","نص الكتاب",template.Body,true,refund);
        if(!refund){
            string[] tokens=custom?["المبلغ","المبلغ كتابة","الحساب","الشهر","السنة","المستفيد","المصرف والفرع"]:System.Text.RegularExpressions.Regex.Matches(template.Body,@"\{\{([^{}]+)\}\}").Select(m=>m.Groups[1].Value).Distinct().ToArray();
            var items=Pick("token","إضافة حقل إلى المتن",["اختر الحقل",..tokens],"اختر الحقل");
            items.SelectionChanged+=(_,_)=>{if(items.SelectedIndex<=0)return;string value="{{"+items.SelectedItem+"}}";int at=body.SelectionStart;body.SelectedText=value;body.Select(at+value.Length,0);items.SelectedIndex=0;body.Focus();};
        }
        KashidaChoices(template.BodyKashida);
        Pick("spacing","تباعد أسطر المتن",["صغير","متوسط","كبير"],template.BodySpacing switch{"compact"=>"صغير","wide"=>"كبير",_=>"متوسط"});
        bold.IsChecked=template.BodyBold??false;page.Children.Add(bold);
        var parts=Pick("part","حجم الخط",["الترويسة","العدد والتاريخ","الجهة","الموضوع","التحية","المتن","عبارة الختام","المرفقات","التواقيع","نسخة منه إلى","جدول الكتاب"],"المتن");
        var pts=Pick("size","الحجم بالنقاط",["حسب النموذج",..Enumerable.Range(8,17).Select(n=>n.ToString())],"حسب النموذج");
        bool updating=false;
        void LoadSize(){updating=true;pts.SelectedIndex=sizes.TryGetValue(A.LetterTemplate.Parts[parts.SelectedIndex],out var size)?size-7:0;updating=false;}
        LoadSize();parts.SelectionChanged+=(_,_)=>LoadSize();pts.SelectionChanged+=(_,_)=>{if(updating)return;string part=A.LetterTemplate.Parts[parts.SelectedIndex];if(pts.SelectedIndex==0)sizes.Remove(part);else sizes[part]=pts.SelectedIndex+7;};

        if(!refund)Field("bodyMonth","شهر المتن وسنته",template.BodyMonth??"");
        page=pages[0];
        Field("outgoing","تاريخ الصادر",template.OutgoingDate??template.OutgoingMonth??"").FlowDirection=FlowDirection.LeftToRight;
        Label("اترك تاريخ الصادر فارغاً لاستخدام شهر الإصدار بتوقيت بغداد.");
        page=pages[5];
        if(custom){
            string[] sources=["بدون ربط","مبلغ يدوي","بند رواتب","جهة تنفيذ"];
            var source=Pick("source","مصدر المبلغ",sources,template.Source switch{"manual"=>sources[1],"payroll"=>sources[2],"execution"=>sources[3],_=>sources[0]});
            var item=Pick("sourceName","البند أو الجهة",[],null);
            string[]? payroll=null,entities=null;
            void Bind(string? selected){var names=source.SelectedIndex switch{2=>payroll??=A.TemplateLetterPdf.Items(Store.CustomBookData(snapshot,month,"payroll"),month),3=>entities??=A.PayrollAnalysis.Groups(Store.CustomBookData(snapshot,month,"execution"),month).Select(g=>g.Title).Order().ToArray(),_=>Array.Empty<string>()};item.ItemsSource=names.Concat(string.IsNullOrEmpty(selected)?[]:[selected]).Distinct().ToArray();item.SelectedItem=selected;item.IsEnabled=source.SelectedIndex>=2;}
            Bind(template.SourceName);source.SelectionChanged+=(_,_)=>Bind(null);
        }
        if(accountEnabled){
            var account=Field("account","حساب المستفيد",template.Account);
            var search=Field("find","بحث في الحسابات المحفوظة","");
            var picker=Pick("accounts","اختيار حساب محفوظ",[],null);
            var accounts=snapshot.Accounts.SelectMany(a=>new[]{a.Iban,a.LocalAccount}.Where(n=>!string.IsNullOrWhiteSpace(n)).Distinct().Select(n=>new AccountChoice(a,n!))).ToArray();
            picker.DisplayMemberPath="Label";picker.ItemsSource=accounts;
            search.TextChanged+=(_,_)=>picker.ItemsSource=accounts.Where(a=>A.PayrollAnalysis.Normalize(a.Label).Contains(A.PayrollAnalysis.Normalize(search.Text))).ToArray();
            var automatic=new CheckBox{Content="ربط الكتاب بقيد التحويل الشهري",IsChecked=link!=null || (template.Source=="none" && string.IsNullOrEmpty(template.Account))};
            var status=new TextBlock{TextWrapping=TextWrapping.Wrap};
            var entries=new ComboBox{DisplayMemberPath="Title"};
            Task<A.TransferSnapshot>? plan=null;
            bool loading=false;
            if(custom){page.Children.Add(automatic);Label("قيد التحويل");page.Children.Add(entries);page.Children.Add(status);}
            void Display(){
                account.IsReadOnly=link!=null;
                if(!custom)return;
                options["source"].IsEnabled=link==null;
                options["sourceName"].IsEnabled=link==null && options["source"].SelectedIndex>=2;
                var entry=entries.SelectedItem as A.TransferEntry;
                status.Text=link==null?"":link.Entity+" · "+link.Branch+" · "+month+" "+
                    (entry!=null && A.TransferPreparation.Issues(entry).Count==0 && entry.Group!=A.TransferGroup.Unresolved?Arabic.Money(entry.Amount):"راجع قيد المستفيد في تحويلات هذا الشهر.");
            }
            async Task ShowEntries(){
                var selected=link;
                loading=true;entries.ItemsSource=null;loading=false;Display();
                if(selected==null || loadTransfers==null)return;
                try{
                    var data=await (plan??=Task.Run(loadTransfers));
                    if(link!=selected || !IsLoaded)return;
                    var draft=template with{TransferLink=link,Account=account.Text};
                    var rows=data.Entries.Where(e=>A.TemplateLetterPdf.MatchesBeneficiary(draft,e)).ToArray();
                    loading=true;entries.ItemsSource=rows;
                    entries.SelectedItem=selected.EntryId==null?(rows.Length==1?rows[0]:null):rows.SingleOrDefault(e=>e.Id==selected.EntryId);
                    loading=false;Display();
                }catch(Exception ex){plan=null;if(link==selected)status.Text=ex.Message;}
            }
            void Apply(AccountChoice choice){
                account.Text=choice.Number;
                if(custom && automatic.IsChecked==true){
                    var old=link;
                    link=new(choice.Account.Entity,choice.Account.Branch,old?.Entity==choice.Account.Entity?old.EntryId:null);
                    fields["recipient"].Text=link.Branch;
                    if(fields["body"].Text.Length==0)fields["body"].Text=A.LetterTemplate.LinkedBody;
                    if(fields["title"].Text.Length==0 || fields["title"].Text=="كتاب مخصص")fields["title"].Text=link.Entity;
                    var profile=Store.LetterDefaults(snapshot,link.Entity,choice.Number);
                    if(profile!=null){fields["attachments"].Text=profile.Attachments;fields["footer"].Text=profile.Copies;}
                    else if(old!=null && old.Entity!=link.Entity){fields["attachments"].Clear();fields["footer"].Text=new A.LetterTemplate().Footer;}
                    var style=A.GroupLetterSettingsReader.Read(snapshot,"rafidain_group");
                    if(new[]{"first","second","third"}.All(k=>fields[k].Text.Length==0)){
                        fields["first"].Text=style.First;fields["second"].Text=style.Second;fields["third"].Text=style.Third;
                    }
                }
                _=ShowEntries();
            }
            picker.SelectionChanged+=(_,_)=>{if(picker.SelectedItem is AccountChoice choice)Apply(choice);};
            entries.SelectionChanged+=(_,_)=>{if(!loading && link!=null && entries.SelectedItem is A.TransferEntry selected){link=link with{EntryId=selected.Id};Display();}};
            automatic.Unchecked+=(_,_)=>{link=null;_=ShowEntries();};
            automatic.Checked+=(_,_)=>{if(picker.SelectedItem is AccountChoice choice)Apply(choice);};
            sectionPicker.SelectionChanged+=(_,_)=>{if(sectionPicker.SelectedIndex==5)_=ShowEntries();};
            Display();
        }
        page=pages[0];
        if(kind is "food_company" or "food_tax")Field("food","رقم وتاريخ عقد الإطعام",template.FoodContractReference??"");
        page=pages[3];
        Field("committeeDate","تاريخ توقيع اللجنة",template.CommitteeDate??"").FlowDirection=FlowDirection.LeftToRight;
        Label("اترك تاريخ اللجنة فارغاً لاستخدام شهر الإصدار بتوقيت بغداد.");
        Field("first","التوقيع الأول",template.FirstSigner,true);Field("second","التوقيع الثاني",template.SecondSigner,true);Field("third","التوقيع الثالث",template.ThirdSigner,true);
        Label("لكل عضو اكتب العنوان الوظيفي والاسم والمنصب في ثلاثة أسطر.");
        SignatureArrows();
        page=pages[4];
        Field("attachments","المرفقات",template.Attachments??"",true,refund);
        Field("footer","نسخة منه إلى",template.Footer,true,refund);
        if(custom){
            foreach(var (key,title) in new[]{("attachments","المرفقات"),("footer","نسخة منه إلى")}){
                page=pages[5];
                Label(title);
                var input=new TextBox{AcceptsReturn=true,TextWrapping=TextWrapping.Wrap,MinLines=2};
                input.SetBinding(TextBox.TextProperty,new System.Windows.Data.Binding("Text"){Source=fields[key],Mode=System.Windows.Data.BindingMode.TwoWay,UpdateSourceTrigger=System.Windows.Data.UpdateSourceTrigger.PropertyChanged});
                page.Children.Add(input);
            }
        }else if(!accountEnabled){page=pages[5];Label("تُحدّد بيانات الربط من بيانات الدفعة.");}
        content.Children.Add(Paper());
        sectionPicker.SelectedIndex=0;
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
        var row=new WrapPanel();page.Children.Add(row);
        string[] values=["none","low","medium","high"], labels=["ضبط","صغيرة","متوسطة","كبيرة"];
        for(int index=0;index<values.Length;index++){
            string value=values[index],label=labels[index];
            var glyph=new StackPanel{HorizontalAlignment=HorizontalAlignment.Center,FlowDirection=FlowDirection.LeftToRight};
            for(int line=0;line<3;line++){
                var stroke=new Border{Width=line==1?10+index*4:22,Height=1.5,Margin=new Thickness(0,1,0,1)};
                stroke.SetResourceReference(Border.BackgroundProperty,"TextFillColorPrimaryBrush");glyph.Children.Add(stroke);
            }
            glyph.Children.Add(new TextBlock{Text=label,HorizontalAlignment=HorizontalAlignment.Center});
            var choice=new RadioButton{GroupName="LetterKashida",Content=glyph,Margin=new Thickness(5,2,5,2),IsChecked=(saved??"none")==value};
            AutomationProperties.SetName(choice,"الكشيدة "+label);
            choice.Click+=(_,_)=>{kashida=value;kashidaChanged=true;};row.Children.Add(choice);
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
            signatureMove.X=-x*0.55;signatureMove.Y=y*0.55;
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

    FrameworkElement Paper(){
        var sheet=new StackPanel{Margin=new Thickness(28,24,28,24)};
        var border=new Border{Background=Brushes.White,CornerRadius=new CornerRadius(4),Margin=new Thickness(0,18,0,0),MaxWidth=560,Child=sheet};
        var signers=new StackPanel{RenderTransform=signatureMove,Margin=new Thickness(0,28,0,28)};
        void Line(string key,int section,TextAlignment alignment=TextAlignment.Right,Panel? group=null){
            var box=fields[key];
            var text=new TextBlock{TextWrapping=TextWrapping.Wrap,TextAlignment=alignment,Foreground=Brushes.Black};
            var link=new Button{MinHeight=0,Content=text,Background=Brushes.Transparent,BorderThickness=new Thickness(0),Padding=new Thickness(2),HorizontalContentAlignment=HorizontalAlignment.Stretch};
            void Refresh(){text.Text=box.Text;link.Visibility=string.IsNullOrWhiteSpace(text.Text)?Visibility.Collapsed:Visibility.Visible;}
            box.TextChanged+=(_,_)=>Refresh();Refresh();
            link.Click+=(_,_)=>{sectionPicker.SelectedIndex=section;box.Focus();box.BringIntoView();};
            (group??sheet).Children.Add(link);
        }
        var heading=new Grid();
        for(int i=0;i<3;i++)heading.ColumnDefinitions.Add(new ColumnDefinition());
        var emblem=new Image{Width=54,Height=65,Stretch=Stretch.Uniform,Source=new System.Windows.Media.Imaging.BitmapImage(new Uri(System.IO.Path.Combine(AppContext.BaseDirectory,"IraqEmblem.png")))};
        Grid.SetColumn(emblem,1);heading.Children.Add(emblem);
        var letterhead=new StackPanel();Grid.SetColumn(letterhead,2);heading.Children.Add(letterhead);sheet.Children.Add(heading);
        Line("header",0,TextAlignment.Center,letterhead);Line("number",0,TextAlignment.Left);Line("outgoing",0,TextAlignment.Left);
        Line("recipient",0,TextAlignment.Center);Line("subject",0,TextAlignment.Center);
        Line("opening",1);Line("body",2);Line("closing",1,TextAlignment.Center);Line("attachments",4);
        sheet.Children.Add(signers);
        var names=new UniformGrid{Rows=1};signers.Children.Add(names);
        foreach(var key in new[]{"first","second","third"})Line(key,3,TextAlignment.Center,names);
        Line("committeeDate",3,TextAlignment.Center,signers);Line("footer",4);
        return border;
    }
    void Label(string name)=>page.Children.Add(new TextBlock{Text=name,Margin=new Thickness(0,7,0,2)});
    TextBox Field(string key,string name,string value,bool multi=false,bool locked=false){Label(name);var box=new TextBox{Text=value,IsReadOnly=locked,AcceptsReturn=multi,TextWrapping=TextWrapping.Wrap,MinLines=multi?2:1,Padding=new Thickness(5)};page.Children.Add(box);fields.Add(key,box);return box;}
    ComboBox Pick(string key,string label,string[] choices,string? selected){Label(label);var picker=new ComboBox{ItemsSource=choices,SelectedItem=selected};page.Children.Add(picker);options.Add(key,picker);return picker;}
    A.LetterTemplate Read(){
        string V(string k,string? fallback="")=>fields.TryGetValue(k,out var b)?b.Text.ReplaceLineEndings("\n").Trim():fallback??"";
        string? PhraseValue(string key,string standard)=>V(key)==standard?null:V(key);
        int Index(string k)=>options[k].SelectedIndex;
        string Choice(string k)=>options[k].SelectedItem?.ToString()??"";
        string outgoing=V("outgoing");
        bool monthOnly=outgoing.Length is 1 or 2 && outgoing.All(char.IsDigit);
        return initial with{TransferLink=link,Title=V("title"),Header=V("header"),Number=V("number"),Recipient=V("recipient"),Subject=V("subject"),Body=V("body"),OpeningText=PhraseValue("opening",A.LetterTemplate.DefaultOpening),ClosingText=PhraseValue("closing",A.LetterTemplate.DefaultClosing),Footer=V("footer"),
            FirstSigner=V("first"),SecondSigner=V("second"),ThirdSigner=V("third"),Attachments=V("attachments"),Account=V("account",initial.Account),
            BodyKashida=kashidaChanged?kashida:initial.BodyKashida,BodyAlignment=kashidaChanged?"justified":initial.BodyAlignment,BodySpacing=new[]{"compact","medium","wide"}[Index("spacing")],BodyBold=bold.IsChecked,
            FontSizes=new(sizes),SignatureVerticalOffset=y,SignatureHorizontalOffset=x,
            Source=options.ContainsKey("source")?new[]{"none","manual","payroll","execution"}[Index("source")]:initial.Source,SourceName=options.ContainsKey("sourceName")?Choice("sourceName"):initial.SourceName,
            CommitteeDate=V("committeeDate") is {Length:>0} date?date:null,
            FoodContractReference=V("food",initial.FoodContractReference),BodyMonth=V("bodyMonth",initial.BodyMonth),OutgoingMonth=monthOnly?outgoing:null,OutgoingDate=!monthOnly && outgoing.Length>0?outgoing:null};
    }
}
