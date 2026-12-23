import SwiftUI

extension Desk {
    var hasLedger:Bool { [.bank,.trust,.tax,.leave,.audit].contains(self) }
    var ledgerAccent:Color {
        switch self {
        case .bank,.leave: DeskPalette.teal
        case .trust: DeskPalette.violet
        case .audit: DeskPalette.blue
        case .tax: DeskPalette.violet
        default: DeskPalette.amber
        }
    }
}

struct LedgerPanel:View {
    private var style=DeskTableStyle()
    let section:Desk
    let page:FinancePage
    @Binding var values:[String:String]
    @Binding var query:String
    @Binding var bankRows: [FinanceDesk.BankRow]
    @LocalState private var bankTab = 0
    var profile:((String)->Void)?=nil
    let perform:(FinanceCommand,String)->Void
    let printRows:([Int])->Void
    @LocalState private var expanded=false
    @FocusState private var searching:Bool
    private var filters:Bool {page.actions.contains{$0.op==section.rawValue}}
    private var filtered:Bool {filters && page.fields.contains{values[$0.key] != $0.value}}
    private var matches:[Int] {
        if query.isEmpty{return Array(page.rows.indices)}
        return page.rows.indices.filter{i in
            let r=page.rows[i]
            return (r.title+" "+r.detail+" "+r.value).localizedStandardContains(query)
        }
    }
    private func icon(_ cmd:FinanceCommand)->String{
        if cmd.mode=="pick" {return "square.and.arrow.down"}
        if cmd.mode=="delete" {return "trash"}
        if cmd.mode=="write" {return "checkmark"}
        if cmd.op==section.rawValue {return "line.3.horizontal.decrease.circle"}
        switch cmd.op {
        case "bankSettings":return "gearshape"
        case "bankReview":return "checkmark.seal"
        case "bankSuggestions":return "lightbulb"
        case "trustExcel":return "tablecells"
        case "trustPay","trustReview":return "banknote"
        case "trustEdit","trustBooks":return "doc.text"
        case "bankMove","bankPeriod","leaveEdit","trustNew":return cmd.id.isEmpty || cmd.op=="bankMove" ? "plus":"pencil"
        default:return "doc.richtext"
        }
    }
    @ViewBuilder private func action(_ cmd:FinanceCommand)->some View{
        let button=Button(role:cmd.mode=="delete" ? .destructive:nil){perform(cmd,"")}label:{
            Label(cmd.title,systemImage:icon(cmd)).fixedSize()
        }.help(cmd.title)
        if cmd.mode=="write" || cmd.op==section.rawValue || ["bankMove","leaveEdit","trustNew"].contains(cmd.op) {
            button.deskButtons(primary:true)
        }else{button.deskButtons()}
    }
    @ViewBuilder private func toolbar(_ commands:[FinanceCommand])->some View{
        if !commands.isEmpty {
            ViewThatFits(in:.horizontal){
                HStack(spacing:7){ForEach(commands.indices,id:\.self){i in action(commands[i])}}.fixedSize()
                HStack{
                    ForEach(Array(commands.prefix(2).indices),id:\.self){i in action(commands[i])}
                    Menu("المزيد"){
                        ForEach(Array(commands.indices.dropFirst(2)),id:\.self){i in
                            Button(commands[i].title,role:commands[i].mode=="delete" ? .destructive:nil){perform(commands[i],"")}
                        }
                    }.fixedSize()
                }
            }
        }
    }
    @ViewBuilder private func input(_ f:FinancePage.Field)->some View{
        let binding=Binding(get:{values[f.key] ?? f.value},set:{values[f.key]=$0})
        if let choices=f.options {
            DeskChoice(f.title, display: binding.wrappedValue.isEmpty ? "اختر" : binding.wrappedValue, showTitle: false, selection:binding){
                if !choices.contains("") && f.value.isEmpty {Text("اختر").tag("")}
                ForEach(choices,id:\.self){Text($0).tag($0)}
            }.labelsHidden().accessibilityLabel(f.title)
        }else if section == .bank && ["start","end","date"].contains(f.key) {
            LedgerDate(value:binding,label:f.title)
        }else{
            TextField(f.key=="bookDate" ? "yyyy-MM-dd":f.title,text:binding,axis:f.key.hasPrefix("sign") ? .vertical:.horizontal)
                .lineLimit(1...4)
                .textFieldStyle(.roundedBorder).accessibilityLabel(f.title)
                .environment(\.layoutDirection,["iban","bookDate"].contains(f.key) ? .leftToRight:.rightToLeft)
                .onSubmit{if filters,let cmd=page.actions.first(where:{$0.op==section.rawValue}){perform(cmd,"")}}
        }
    }
    @ViewBuilder private var bankForm: some View {
        if values["items"] != nil {
            Picker("إعدادات الكشف", selection: $bankTab) {
                Text("الحساب والتواقيع").tag(0)
                Text("مبالغ الشهر").tag(1)
            }.pickerStyle(.segmented).labelsHidden()
        }
        ForEach(page.fields.filter { $0.key != "items" && (["leave","reward"].contains($0.key) == (bankTab == 1)) }, id: \.key) { item in
            HStack(alignment: .top, spacing: 16) {
                Text(item.title).frame(width:180,alignment:.leading)
                input(item).frame(maxWidth:.infinity,alignment:.leading)
            }
        }
        if bankTab == 1 {
            Divider()
            HStack {
                Text("بنود إضافية").font(.headline)
                Text("\(bankRows.count)").monospacedDigit().foregroundStyle(.secondary)
                Spacer()
                Button { bankRows.append(.init()) } label: { Label("إضافة مبلغ", systemImage:"plus") }.buttonStyle(.bordered)
            }
            ForEach($bankRows) { $row in
                HStack {
                    TextField("عنوان البند",text:$row.title)
                    TextField("التصنيف (اختياري)",text:$row.category)
                    TextField("المبلغ بالدينار",text:$row.amount).monospacedDigit().frame(width:160)
                    Button(role:.destructive) {
                        let id = row.id
                        bankRows.removeAll { $0.id == id }
                    } label: { Image(systemName:"trash") }.buttonStyle(.borderless).help("حذف البند")
                }.textFieldStyle(.roundedBorder)
            }
        }
    }
    private var form:some View{
        VStack(alignment:.leading,spacing:13){
            if page.actions.contains(where: { $0.op == "bankSettingsSave" }) {
                bankForm
            } else {
                ForEach(page.fields,id:\.key){f in
                    HStack(spacing:16){
                        Text(f.title).frame(width:180,alignment:.leading)
                        input(f).frame(maxWidth:.infinity,alignment:.leading)
                    }
                }
            }
        }.padding(16).background(DeskPalette.card,in:RoundedRectangle(cornerRadius:12))
    }
    private var filterBar:some View{
        HStack(alignment:.bottom,spacing:12){
            ForEach(page.fields,id:\.key){f in
                VStack(alignment:.leading,spacing:4){
                    Text(f.title).font(.caption).foregroundStyle(.secondary)
                    input(f).frame(maxWidth:.infinity)
                }
            }
            if let apply=page.actions.first(where:{$0.op==section.rawValue}){action(apply)}
        }
    }
    private func record(_ row:FinancePage.Row)->some View{
        HStack(spacing:12){
            VStack(alignment:.leading,spacing:4){
                Text(row.title).font(style.font.weight(.semibold)).foregroundStyle(row.title.hasPrefix("⚠") ? Color.reviewWarning:.primary)
                if !row.detail.isEmpty {Text(row.detail).foregroundStyle(.secondary).font(.callout)}
            }.textSelection(.enabled).fixedSize(horizontal:false,vertical:true)
            Spacer(minLength:4)
            Text(row.value).font(style.font.weight(.medium)).monospacedDigit().textSelection(.enabled)
                .foregroundStyle(row.value.hasPrefix("-") ? Color.red:.primary).layoutPriority(1)
            if let profile {
                Button {profile(row.title.replacingOccurrences(of:"⚠ ",with:""))} label:{Image(systemName:"person.text.rectangle")}
                    .controlSize(.small).help("ملف المنتسب").accessibilityLabel("ملف المنتسب")
            }
            ForEach(row.commands.indices,id:\.self){i in
                let cmd=row.commands[i]
                Button(role:cmd.mode=="delete" ? .destructive:nil){perform(cmd,row.title+" · "+row.value)}label:{
                    if cmd.mode=="delete" && cmd.op != "trustUnlink"{Image(systemName:"trash").foregroundStyle(.red)}
                    else{Text(cmd.title)}
                }.deskButtons().controlSize(.small).fixedSize().help(cmd.title).accessibilityLabel(cmd.title)
            }
        }.padding(.vertical,style.rowInset)
        .contentShape(Rectangle())
        .simultaneousGesture(TapGesture(count:2).onEnded{
            if let profile {profile(row.title.replacingOccurrences(of:"⚠ ",with:""))}
        })
        .contextMenu {
            if let profile {Button("ملف المنتسب"){profile(row.title.replacingOccurrences(of:"⚠ ",with:""))}}
        }
    }
    var body:some View{
        if section == .leave && page.actions.contains(where:{$0.op=="leaveImport"}) {
            LeaveRegisterPanel(page:page,query:$query,perform:perform,preview:printRows)
        } else { standardPanel }
    }
    @ViewBuilder private var standardPanel:some View {
        let indices=matches
        let commands=page.actions.filter{$0.op != section.rawValue}
        VStack(alignment:.leading,spacing:12){
            if !page.info.isEmpty {
                HStack(spacing:12){
                    Image(systemName:section.icon).font(.title2).foregroundStyle(section.ledgerAccent)
                    FittingScrollPanel(limit:70) {
                        Text(page.info).font(.headline).monospacedDigit().textSelection(.enabled).fixedSize(horizontal:false,vertical:true)
                    }
                    Spacer(minLength:0)
                }.padding(13).background(section.ledgerAccent.opacity(0.09),in:RoundedRectangle(cornerRadius:12))
            }
            if filters{filterBar}
            if filtered {Text("طبّق التصفية لتحديث القائمة.").font(.caption).foregroundStyle(.secondary)}
            if page.fields.isEmpty || filters {toolbar(commands)}
            if !page.warnings.isEmpty {
                DisclosureGroup(isExpanded:$expanded){
                    ScrollView{VStack(alignment:.leading,spacing:4){
                        ForEach(page.warnings.indices,id:\.self){i in Text(page.warnings[i]).textSelection(.enabled)}
                    }.frame(maxWidth:.infinity,alignment:.leading)}.frame(maxHeight:88)
                }label:{Label(page.warnings.count==1 ? page.warnings[0]:"ملاحظات المراجعة · "+String(page.warnings.count),systemImage:"exclamationmark.triangle").foregroundStyle(Color.reviewWarning)}
            }
            if !page.rows.isEmpty && !page.actions.contains(where:{$0.op=="trustPaySave"}) {
                HStack {
                    if !filters {
                        TextField("بحث في السجلات",text:$query).textFieldStyle(.roundedBorder).focused($searching).frame(maxWidth:320)
                            .background(Button("بحث"){searching=true}.keyboardShortcut("f").hidden())
                    }
                    Text("\(indices.count) سجل").font(.callout).foregroundStyle(.secondary)
                    Spacer()
                    Button {
                        if query.isEmpty,let report=commands.first(where:{["bankReport","taxReport","auditReport"].contains($0.op)}){perform(report,"")}
                        else{printRows(indices)}
                    } label:{Label("طباعة",systemImage:"printer")}
                        .keyboardShortcut("p").disabled(indices.isEmpty || filtered)
                }
            }
            List{
                if !filters && !page.fields.isEmpty {form.listRowSeparator(.hidden).listRowBackground(Color.clear)}
                ForEach(indices,id:\.self){i in record(page.rows[i]).deskRowSeparator().tag(i)}
                if indices.isEmpty && (filters || page.fields.isEmpty){
                    Text(query.isEmpty ? "لا توجد سجلات مطابقة":"لا توجد نتائج").foregroundStyle(.secondary).padding()
                }
            }.listStyle(.inset).scrollContentBackground(.hidden).background(DeskPalette.card).clipShape(RoundedRectangle(cornerRadius:12)).disabled(filtered)
            .workspaceBounds()
            if !filters && !page.fields.isEmpty{
                HStack{Spacer();toolbar(commands)}
            }
        }.tint(section.ledgerAccent)
    }
}

private struct LedgerDate:View {
    @Binding var value:String
    let label:String
    private static let formatter:DateFormatter={
        let f=DateFormatter();f.locale=Locale(identifier:"en_US_POSIX");f.calendar=Calendar(identifier:.gregorian);f.dateFormat="yyyy-MM-dd";return f
    }()
    var body:some View{
        DatePicker(label,selection:Binding(get:{Self.formatter.date(from:value) ?? Date()},set:{value=Self.formatter.string(from:$0)}),displayedComponents:.date)
            .labelsHidden().datePickerStyle(.field).accessibilityLabel(label).environment(\.calendar,Calendar(identifier:.gregorian))
    }
}

private struct LeaveRegisterPanel:View {
    let page:FinancePage
    @Binding var query:String
    let perform:(FinanceCommand,String)->Void
    let preview:([Int])->Void

    private var matches:[Int] {
        let term=ArabicText.matchKey(ArabicText.latinDigits(query))
        guard !term.isEmpty else {return Array(page.rows.indices)}
        return page.rows.indices.filter { index in
            let row=page.rows[index]
            return ArabicText.matchKey(ArabicText.latinDigits(row.title+" "+row.detail+" "+row.value)).contains(term)
        }
    }

    var body:some View {
        let indices=matches
        VStack(spacing:12) {
            HStack(spacing:10) {
                HStack {
                    Image(systemName:"magnifyingglass").foregroundStyle(.secondary)
                    TextField("بحث بالاسم أو الشهر أو السنة",text:$query).textFieldStyle(.plain)
                    if !query.isEmpty {
                        Button { query="" } label:{Image(systemName:"xmark.circle.fill")}.buttonStyle(.plain).help("مسح البحث")
                    }
                }.padding(.horizontal,10).frame(height:30).background(.quaternary,in:Capsule())
                ForEach(page.actions.indices,id:\.self){i in
                    let cmd=page.actions[i]
                    if cmd.op=="leaveEdit" {
                        Button {perform(cmd,"")} label:{Label(cmd.title,systemImage:"plus")}.deskButtons(primary:true)
                    } else {
                        Button {perform(cmd,"")} label:{Label(cmd.title,systemImage:"square.and.arrow.down")}
                    }
                }
                Button {preview(indices)} label:{Label("معاينة",systemImage:"doc.text")}
                    .disabled(indices.isEmpty).keyboardShortcut("p")
            }
            HStack {
                Label(query.isEmpty ? page.info : "كامل السجل · "+page.info,systemImage:Desk.leave.icon).labelStyle(.titleAndIcon).font(.headline).monospacedDigit()
                Spacer()
                if !query.isEmpty { Text("نتائج البحث  \(indices.count)").foregroundStyle(.secondary) }
            }.padding(12).background(DeskPalette.teal.opacity(0.11),in:RoundedRectangle(cornerRadius:12))
            if indices.isEmpty {
                ContentUnavailableView(page.rows.isEmpty ? "لا توجد دفعات إجازات بعد":"لا توجد نتائج مطابقة",
                    systemImage:page.rows.isEmpty ? Desk.leave.icon:"magnifyingglass",
                    description:Text(page.rows.isEmpty ? "أضف دفعة أو استورد ملف Excel.":"جرّب اسماً آخر أو امسح البحث."))
            } else {
                List(indices,id:\.self) { index in
                    let row=page.rows[index]
                    LeavePaymentRow(row:row).deskRowSeparator()
                }.listStyle(.inset).scrollContentBackground(.hidden).background(DeskPalette.card).clipShape(RoundedRectangle(cornerRadius:12)).workspaceBounds()
            }
        }.tint(DeskPalette.teal)
    }
}

private struct LeavePaymentRow:View {
    let row:FinancePage.Row

    var body:some View {
        let teal = DeskPalette.teal
        let blue = DeskPalette.blue
        HStack(spacing:12) {
            VStack(alignment:.leading,spacing:3) {
                LeaveCell("الاسم",row.title).font(.body.weight(.semibold))
                if let fields=row.leave {
                    HStack(spacing:3) {
                        if !fields.rank.isEmpty {
                            LeaveCell("الرتبة",fields.rank)
                            Text("·").foregroundStyle(.tertiary)
                        }
                        LeaveCell("الشهر",fields.month).foregroundStyle(blue)
                        LeaveCell("السنة",String(fields.year)).foregroundStyle(blue)
                    }.font(.callout)
                    if !fields.note.isEmpty {
                        LeaveCell("الملاحظات",fields.note).font(.callout).foregroundStyle(.secondary)
                    }
                } else if !row.detail.isEmpty {
                    LeaveCell("التفاصيل",row.detail).font(.callout).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength:4)
            LeaveCell("المبلغ",row.value,suffix:" د.ع")
                .font(.body.weight(.semibold)).monospacedDigit().foregroundStyle(teal)
                .fixedSize().background(teal.opacity(0.09),in:RoundedRectangle(cornerRadius:7))
        }.padding(.vertical,5)
    }
}

private struct LeaveCell:View {
    let label:String, value:String, suffix:String
    @FocusState private var selected:Bool

    init(_ label:String,_ value:String,suffix:String="") {
        self.label=label
        self.value=value
        self.suffix=suffix
    }

    var body:some View {
        Text(value+suffix)
            .fixedSize(horizontal:false,vertical:true)
            .padding(.horizontal,6).padding(.vertical,3)
            .background(selected ? DeskPalette.accent.opacity(0.16):.clear,in:RoundedRectangle(cornerRadius:6))
            .overlay(RoundedRectangle(cornerRadius:6).stroke(selected ? DeskPalette.accent:.clear))
            .contentShape(Rectangle())
            .focusable().focusEffectDisabled().focused($selected)
            .onTapGesture { selected=true }
            .copyable([value])
            .contextMenu {
                Button {
                    selected=true
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(value,forType:.string)
                } label:{Label("نسخ "+label,systemImage:"doc.on.doc")}
            }
            .accessibilityLabel(label).accessibilityValue(value)
            .help("حدّد الحقل ثم اضغط ⌘C لنسخ "+label)
    }
}
