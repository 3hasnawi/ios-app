using System.IO;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Automation;
using A=SalaryDesktop.Core;

namespace AnbarPayroll.Desktop;

public partial class MainWindow
{
    sealed record BankSettingsEdit(string Payer,string Iban,A.GroupLetterSettingsReader.Committee Committee,
        A.BankManualAmounts? Amounts,A.BankAddition[]? Items);

    BankSettingsEdit? EditBankSettings(string month,string payer,string account,
        A.GroupLetterSettingsReader.Committee? committee,A.BankManualAmounts? manual,
        IReadOnlyList<A.BankAddition> originalItems,string? correction)
    {
        var dialog=new ActionWindow{Title="إعدادات كشف حساب البنك",Owner=this,WindowStartupLocation=WindowStartupLocation.CenterOwner,
            Width=Math.Min(600,SystemParameters.WorkArea.Width*.92),SizeToContent=SizeToContent.Height,
            MaxHeight=SystemParameters.WorkArea.Height*.94,FlowDirection=FlowDirection.RightToLeft};
        var tabs=new UniformGrid{Rows=1,Columns=2,Margin=new Thickness(0,0,0,10)};
        var name=new TextBox{Text=payer};
        var iban=new TextBox{Text=account,FlowDirection=FlowDirection.LeftToRight};
        var info=Column(Text("الجهة الدافعة · لكل الأشهر",16,true),BatchField("اسم الجهة الدافعة",name),
            BatchField("آيبان الجهة الدافعة",iban),Text("تواقيع كتب الدفعات الشاملة والإعادات",16,true));
        TextBox Signer(string label,string? value){
            var box=new TextBox{Text=value??"",AcceptsReturn=true,TextWrapping=TextWrapping.Wrap,MinLines=2,
                MaxLength=500,MaxHeight=94,VerticalScrollBarVisibility=ScrollBarVisibility.Auto};
            info.Children.Add(BatchField(label,box));
            return box;
        }
        var first=Signer("التوقيع الأول",committee?.First);
        var second=Signer("التوقيع الثاني",committee?.Second);
        var third=Signer("التوقيع الثالث",committee?.Third);
        foreach(FrameworkElement child in info.Children)child.Margin=new Thickness(3,3,3,5);

        var additions=Column(Text("المبالغ المضافة · "+month,16,true));
        var fixedFields=new UniformGrid{Rows=1,Columns=2};
        TextBox Money(string label,decimal value){
            var box=new TextBox{Text=Arabic.Money(value)};
            var field=BatchField(label,box);field.Margin=new Thickness(4,6,4,8);
            fixedFields.Children.Add(field);
            return box;
        }
        var leave=Money("الإجازات المتراكمة",manual?.AccumulatedLeave??0);
        var rewards=Money("مكافآت المنتسبين",manual?.EmployeeRewards??0);
        var lines=new StackPanel();
        var rows=new List<(Guid Id,TextBox Title,TextBox Category,TextBox Amount)>();
        var warning=Text(correction??"",13,true);
        warning.SetResourceReference(TextBlock.ForegroundProperty,"DeskAlertInk");
        var total=Text("",16,true);
        total.HorizontalAlignment=HorizontalAlignment.Right;
        total.Margin=new Thickness(8,0,8,0);
        total.SetResourceReference(TextBlock.ForegroundProperty,"DeskAmountText");
        void UpdateTotal(){
            decimal sum=0;
            foreach(var field in rows.Select(x=>x.Amount).Prepend(leave).Prepend(rewards)){
                var amount=A.PayrollSpreadsheet.ParseMoney(field.Text);
                if(amount is null or <0 or >A.SalaryTrust.Maximum || amount.Value%1!=0 || sum+amount.Value>A.SalaryTrust.Maximum){total.Text="راجع المبالغ المدخلة";return;}
                sum+=amount.Value;
            }
            warning.Visibility=Visibility.Collapsed;
            total.Text="مجموع الإضافات   "+Arabic.Money(sum)+" د.ع";
        }
        void AddLine(A.BankAddition? item){
            var title=new TextBox{Text=item?.Title??"",MaxLength=80};
            var category=new TextBox{Text=item?.Category??"",MaxLength=40};
            var amount=new TextBox{Text=item==null?"":Arabic.Money(item.Amount)};
            var row=(item?.Id??Guid.NewGuid(),title,category,amount);
            rows.Add(row);
            var grid=new Grid{Margin=new Thickness(0,4,0,4)};
            void Field(string label,TextBox box,double weight){
                grid.ColumnDefinitions.Add(new(){Width=new GridLength(weight,GridUnitType.Star)});
                var field=BatchField(label,box);field.Margin=new Thickness(4,0,4,0);
                Grid.SetColumn(field,grid.ColumnDefinitions.Count-1);grid.Children.Add(field);
            }
            Field("عنوان البند",title,1.45);
            Field("التصنيف (اختياري)",category,1.05);
            Field("المبلغ بالدينار",amount,1);
            var remove=ButtonFor("حذف البند",()=>{
                if(item!=null && DeskMessage.Show(dialog,"حذف بند «"+item.Title+"» من إضافات "+month+"؟",
                    "حذف البند",MessageBoxButton.YesNo,MessageBoxImage.Question,MessageBoxResult.No)!=MessageBoxResult.Yes)return;
                rows.Remove(row);lines.Children.Remove(grid);UpdateTotal();
            });
            SetButtonIcon(remove,FluentIcons.Delete,34);remove.ToolTip="حذف البند";remove.VerticalAlignment=VerticalAlignment.Bottom;
            remove.SetResourceReference(Control.ForegroundProperty,"DeskAlertInk");
            grid.ColumnDefinitions.Add(new(){Width=GridLength.Auto});Grid.SetColumn(remove,3);grid.Children.Add(remove);
            lines.Children.Add(grid);
            amount.TextChanged+=(_,_)=>UpdateTotal();
            if(item==null){UpdateTotal();title.Dispatcher.InvokeAsync(()=>{title.Focus();title.BringIntoView();});}
        }
        foreach(var item in originalItems)AddLine(item);
        leave.TextChanged+=(_,_)=>UpdateTotal();rewards.TextChanged+=(_,_)=>UpdateTotal();UpdateTotal();
        var add=ButtonFor("إضافة مبلغ",()=>AddLine(null),FluentIcons.Add);
        var bar=new DockPanel{Margin=new Thickness(0,6,0,4)};
        DockPanel.SetDock(add,Dock.Left);bar.Children.Add(add);
        total.VerticalAlignment=VerticalAlignment.Center;bar.Children.Add(total);
        additions.Children.Add(fixedFields);additions.Children.Add(bar);
        additions.Children.Add(new ScrollViewer{Content=lines,MaxHeight=Math.Max(150,Math.Min(338,dialog.MaxHeight-400)),
            VerticalScrollBarVisibility=ScrollBarVisibility.Auto,HorizontalScrollBarVisibility=ScrollBarVisibility.Disabled});
        var body=new ScrollViewer{MaxHeight=Math.Max(150,Math.Min(530,dialog.MaxHeight-233)),
            VerticalScrollBarVisibility=ScrollBarVisibility.Auto,HorizontalScrollBarVisibility=ScrollBarVisibility.Disabled};
        void Select(bool amounts){
            tabs.Children.Clear();
            AddBatchAction(tabs,SectionTab("الحساب والتواقيع",()=>Select(false),FluentIcons.BuildingBank,!amounts));
            var extras=SectionTab("المبالغ المضافة",()=>Select(true),FluentIcons.Money,amounts);
            extras.IsEnabled=manual!=null;
            AddBatchAction(tabs,extras);
            body.Content=amounts?additions:info;
            body.ScrollToTop();
        }
        Select(correction!=null);
        warning.Visibility=correction==null?Visibility.Collapsed:Visibility.Visible;
        BankSettingsEdit? result=null;
        void Save(){
            try{
                A.BankManualAmounts? edited=null;
                A.BankAddition[]? changed=null;
                if(manual!=null){
                    decimal Read(TextBox field){
                        var value=A.PayrollSpreadsheet.ParseMoney(field.Text);
                        if(value is null || field.Text.IndexOfAny(['e','E'])>=0)
                            throw new InvalidDataException("راجع "+AutomationProperties.GetName(field)+" وأدخل رقماً بالدينار.");
                        return value.Value;
                    }
                    var items=rows.Select(r=>new A.BankAddition(r.Id,r.Title.Text.Trim(),Read(r.Amount),r.Category.Text.Trim())).ToArray();
                    if(!items.SequenceEqual(originalItems))changed=items;
                    edited=new(Read(leave),Read(rewards),changed==null?manual.SingleList:A.BankStatementCalculator.AdditionTotal(items));
                    edited.ValidateForSave();
                }
                string Signature(TextBox box,string? original){
                    var value=box.Text.ReplaceLineEndings("\n");
                    return value==original ? original : value.Trim();
                }
                var names=new A.GroupLetterSettingsReader.Committee(Signature(first,committee?.First),
                    Signature(second,committee?.Second),Signature(third,committee?.Third));
                result=new(name.Text,iban.Text,names,edited,changed);
                dialog.DialogResult=true;
            }catch(InvalidDataException ex){
                if(body.Content!=additions)Select(true);
                warning.Text=ex.Message;warning.Visibility=Visibility.Visible;
            }
        }
        var actions=CommandRow(ButtonFor("حفظ",Save,FluentIcons.Checkmark,true,acceptOnEnter:true),
            ButtonFor("إلغاء",()=>dialog.DialogResult=false));
        dialog.Content=DialogBody(Column(SegmentGroup(tabs),body,warning,actions));
        return dialog.ShowDialog()==true?result:null;
    }
}
