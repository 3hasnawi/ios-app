import SwiftUI

struct TrustBalance:Decodable,Sendable {
    let count,review:Int
    let amount,paid,reviewAmount:Int64
    var remaining:Int64 {amount-paid}
    var status:String {
        if review==count{return "للمراجعة"}
        if review>0{return "مراجعة جزئية"}
        if remaining==0{return "مصروف"}
        return paid==0 ? "غير مصروف":"مصروف جزئياً"
    }
    var tint:Color {review>0 ? .orange:remaining==0 ? .green:paid>0 ? DeskPalette.violet:.secondary}
}

struct TrustPanel:View {
    let page:FinancePage
    @Binding var filters:[String:String]
    @Binding var search:String
    let run:(FinanceCommand,String)->Void
    @LocalState private var selection:Set<String>=[]
    @FocusState private var focused:Bool
    private var person:String? {page.actions.first{$0.op=="trustPersonReport"}?.id}
    private struct Record:Identifiable {
        let row:FinancePage.Row
        let balance:TrustBalance
        let open:FinanceCommand
        var id:String {open.id}
    }
    private var records:[Record] {
        let term=person==nil ? ArabicText.normalize(search):""
        return page.rows.compactMap{row in
            guard let balance=row.trust,let open=row.commands.first,
                  term.isEmpty || ArabicText.normalize(row.title).contains(term) else{return nil}
            return Record(row:row,balance:balance,open:open)
        }
    }
    private func money(_ value:Int64)->String {value.formatted(.number.locale(Locale(identifier:"en_US")))}
    private func send(_ op:String,_ rows:[Record]){
        guard !rows.isEmpty,let data=try? JSONEncoder().encode(rows.map(\.id)) else{return}
        run(FinanceCommand(op,id:person ?? "",key:String(decoding:data,as:UTF8.self)),"")
    }
    private var searchBar:some View {
        HStack(spacing:8){
            Image(systemName:"magnifyingglass").foregroundStyle(.secondary)
            TextField("بحث باسم المنتسب",text:$search).textFieldStyle(.plain).focused($focused)
            if !search.isEmpty {
                Button{search=""}label:{Image(systemName:"xmark.circle.fill")}.buttonStyle(.plain).accessibilityLabel("مسح البحث")
            }
        }.padding(.horizontal,10).frame(minWidth:120).frame(height:30).background { DeskGlass(shape: Capsule(style: .circular)) }
        .background(Button("بحث"){focused=true}.keyboardShortcut("f").hidden())
    }
    private var tools:some View {
        HStack(spacing:10){
            searchBar
            ForEach(page.fields,id:\.key){field in
                if let options=field.options, field.key=="status" {
                    let active=filters[field.key] ?? field.value
                    Menu {
                        ForEach(options,id:\.self){ option in
                            Button {
                                selection=[]
                                filters[field.key]=active==option ? "كل الحالات":option
                                run(FinanceCommand("trust"),"")
                            } label: {
                                if active==option { Label(option,systemImage:"checkmark") } else { Text(option) }
                            }
                        }
                    } label: { Text(options.contains(active) ? active:field.title) }
                    .fixedSize().help("اضغط الحالة المحددة مرة ثانية لإلغاء التصفية")
                } else if let options=field.options {
                    DeskChoice(field.title, showTitle: false, selection:Binding(get:{filters[field.key] ?? field.value},set:{value in
                        selection=[]
                        filters[field.key]=value
                        run(FinanceCommand("trust"),"")
                    })){
                        ForEach(options,id:\.self){Text($0).tag($0)}
                    }.labelsHidden().fixedSize().help(field.title)
                }
            }
            if let add=page.actions.first(where:{$0.op=="trustNew"}){
                Button{run(add,"")}label:{Label("إضافة قيد",systemImage:"plus")}.fixedSize()
            }
            Menu{
                ForEach(page.actions.indices,id:\.self){i in
                    let action=page.actions[i]
                    switch action.op {
                    case "trustExcel" where action.key.isEmpty:
                        Menu("قوائم التحويل السنوية · Excel") {
                            ForEach(page.actions.filter { $0.op=="trustExcel" && !$0.key.isEmpty },id: \.key) { year in
                                Button(year.title){run(year,"")}
                            }
                        }
                        Button("دفتر الأمانات والصرف · Excel"){run(action,"")}
                    case "trustMovements": Button(action.title){run(action,"")}
                    case "trustMonthly": Button("قائمة تحويل الشهر"){run(action,"")}.disabled(filters["period"]=="كل الأشهر")
                    default: EmptyView()
                    }
                }
            }label:{Image(systemName:"ellipsis.circle")}.menuIndicator(.hidden).fixedSize().help("الكشوف والتصدير")
        }
    }
    private func summary(_ rows:[Record])->some View {
        let review=rows.reduce(0){$0+$1.balance.review}
        return HStack(spacing:12){
            Image(systemName:person==nil ? "lock.shield.fill":"calendar").foregroundStyle(DeskPalette.violet)
            Text("\(rows.count) "+(person==nil ? "منتسب":"شهر"))
            if review>0{
                Text("\(review) للمراجعة").foregroundStyle(Color.reviewWarning)
                    .help("مبالغ غير محتسبة في الرصيد · "+money(rows.reduce(0){$0+$1.balance.reviewAmount}))
            }
            Spacer(minLength:0)
            Text("المصروف "+money(rows.reduce(0){$0+$1.balance.paid})).foregroundStyle(.secondary)
            Divider().frame(height:17)
            Text("المتبقي المؤكد  "+money(rows.reduce(0){$0+$1.balance.remaining})+" د.ع").fontWeight(.semibold)
        }.monospacedDigit().padding(12).background(DeskPalette.violet.opacity(0.09),in:RoundedRectangle(cornerRadius:12))
    }
    private func commands(_ item:Record)->some View {
        ForEach(item.row.commands.indices,id:\.self){index in
            let cmd=item.row.commands[index]
            Button(cmd.title,role:cmd.mode=="delete" ? .destructive:nil){
                run(cmd,cmd.mode=="delete" ? "الاستحقاق "+money(item.balance.amount+item.balance.reviewAmount)+" د.ع · "+item.row.title+"\nسيُحذف القيد غير المصروف فقط ويبقى سجل الإلغاء.":"")
            }
        }
    }
    private func line(_ item:Record,compact:Bool)->some View {
        let b=item.balance
        let row=item.row
        return HStack(spacing:10){
            Toggle("تحديد "+row.title,isOn:Binding(get:{selection.contains(item.id)},set:{on in
                if on{selection.insert(item.id)}else{selection.remove(item.id)}
            })).toggleStyle(.checkbox).labelsHidden()
            VStack(alignment:.leading,spacing:4){
                Text(row.title).font(.headline).lineLimit(3).fixedSize(horizontal:false,vertical:true).help(row.title)
                if person==nil{
                    Text("\(b.count) شهر"+(compact && b.review<b.count ? "  ·  المصروف "+money(b.paid):""))
                        .foregroundStyle(.secondary).font(.caption)
                }else if compact && b.review<b.count{
                    Text("المصروف "+money(b.paid)).font(.caption).foregroundStyle(.secondary)
                }
                if !row.detail.isEmpty{Text(row.detail).font(.caption).foregroundStyle(.secondary).lineLimit(2).help(row.detail)}
            }.frame(maxWidth:.infinity,alignment:.leading)
            Text(b.status).font(.callout.weight(.medium)).padding(.horizontal,9).padding(.vertical,4)
                .background(b.tint.opacity(0.14),in:Capsule()).frame(width:110)
            Text(money(b.amount+b.reviewAmount)).frame(width:102)
            if !compact{Text(b.review==b.count ? "—":money(b.paid)).frame(width:102)}
            Text(b.review==b.count ? "—":money(b.remaining)).fontWeight(.semibold).frame(width:102)
            if person != nil {
                Button{run(item.open,"")}label:{Image(systemName:"pencil")}.help("تعديل القيد والصرف الجزئي")
            }
            Menu{
                commands(item)
            }label:{Image(systemName:"ellipsis")}.menuIndicator(.hidden).fixedSize().help(person==nil ? "فتح الأشهر":"تعديل أو ربط الكتب أو حذف القيد")
        }.buttonStyle(.borderless).monospacedDigit().lineLimit(1).minimumScaleFactor(0.78)
        .padding(.vertical,6).contentShape(Rectangle())
    }
    private func footer(_ rows:[Record])->some View {
        let picked=rows.filter{selection.contains($0.id)}
        let payable=picked.filter{$0.balance.remaining>0}
        let all=rows.filter{$0.balance.remaining>0}
        return HStack(spacing:10){
            if person != nil{
                Button("تحديد المستحق"){selection=Set(all.map(\.id))}.disabled(all.isEmpty)
                if let partial=page.actions.first(where:{$0.op=="trustPay"}){
                    Button("صرف جزئي"){run(partial,"")}
                }
            }else if picked.isEmpty {
                Text("انقر مرتين على الاسم لتعديل كل أشهره").foregroundStyle(.secondary).font(.callout)
            }
            if !picked.isEmpty{Button("إلغاء التحديد"){selection=[]}.deskButtons().controlSize(.small)}
            Spacer(minLength:0)
            Button{send(person==nil ? "trustSelected":"trustMonths",picked)}label:{
                Label(picked.isEmpty ? "معاينة المحدد":"معاينة المحدد (\(picked.count))",systemImage:"eye")
            }.keyboardShortcut("p").disabled(picked.isEmpty)
            if person != nil{
                Button("مراجعة الصرف · "+money(payable.reduce(0){$0+$1.balance.remaining})){
                    send("trustReview",payable)
                }.deskButtons(primary:true).disabled(payable.isEmpty || payable.count != picked.count)
                .help("حدّد الأشهر ذات الرصيد المتبقي فقط")
            }else{
                Button("معاينة النتائج"){send("trustSelected",rows)}.disabled(rows.isEmpty)
            }
        }
    }
    var body:some View {
        let rows=records
        GeometryReader{bounds in
            let compact=bounds.size.width < 715
            VStack(spacing:10){
                if person==nil{tools}
                if let pending=page.actions.first(where:{$0.op=="trustNames"}){
                    Button { run(pending,"") } label: {
                        Label(pending.title,systemImage:"person.crop.circle.badge.exclamationmark")
                    }.foregroundStyle(Color.reviewWarning)
                }
                if !page.warnings.isEmpty {
                    DisclosureGroup("مراجعة مطابقة الكاش (\(page.warnings.count))") {
                        ScrollView {
                            VStack(alignment:.leading,spacing:4){
                                ForEach(page.warnings.indices,id:\.self){i in
                                    Text(page.warnings[i]).textSelection(.enabled)
                                }
                            }.frame(maxWidth:.infinity,alignment:.leading)
                        }.frame(maxHeight:100)
                    }.foregroundStyle(Color.reviewWarning)
                }
                summary(rows)
                HStack(spacing:10){
                    Button{selection=selection.count==rows.count ? []:Set(rows.map(\.id))}label:{
                        Image(systemName:!rows.isEmpty && selection.count==rows.count ? "checkmark.square.fill":"square")
                    }.buttonStyle(.plain).help("تحديد الكل أو إلغاء التحديد").accessibilityLabel("تحديد كل الصفوف")
                    Text(person==nil ? "المنتسب":"الشهر").frame(maxWidth:.infinity,alignment:.leading)
                    Text("حالة الصرف").frame(width:110)
                    Text("الاستحقاق").frame(width:102)
                    if !compact{Text("المصروف").frame(width:102)}
                    Text("المتبقي").frame(width:102)
                    Color.clear.frame(width:person==nil ? 25:49,height:1)
                }.font(.callout.bold()).foregroundStyle(.secondary).padding(.horizontal,12)
                List(rows,selection:$selection){item in line(item,compact:compact).deskRowSeparator().tag(item.id)}
                    .contextMenu(forSelectionType:String.self){ids in
                        if ids.count==1,let item=rows.first(where:{ids.contains($0.id)}){
                            commands(item)
                        }
                    }primaryAction:{ids in
                        if ids.count==1,let item=rows.first(where:{ids.contains($0.id)}){run(item.open,"")}
                    }
                    .listStyle(.inset).scrollContentBackground(.hidden).background(DeskPalette.card).clipShape(RoundedRectangle(cornerRadius:13)).workspaceBounds()
                    .overlay{if rows.isEmpty{ContentUnavailableView(page.fields.isEmpty ? "أضف قيداً أو استورد سجل الأمانات":"لا توجد نتائج مطابقة",systemImage:"tray")}}
                if person != nil && rows.contains(where:{selection.contains($0.id) && $0.balance.remaining==0}){
                    Text("لصرف المتبقي اختر «تحديد المستحق». يمكن معاينة القيود المصروفة وقيود المراجعة فقط دون صرفها مجدداً.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                footer(rows)
            }
        }.tint(DeskPalette.violet).onChange(of:search){_,_ in selection=[]}
    }
}
