import SwiftUI

extension Desk {
    var hasLedger:Bool { [.bank,.trust,.tax,.leave,.audit].contains(self) }
    var ledgerAccent:Color {
        switch self {
        case .bank: .teal
        case .trust: .indigo
        case .audit: .blue
        case .tax: .purple
        default: .orange
        }
    }
}

struct LedgerPanel:View {
    private var style=DeskTableStyle()
    let section:Desk
    let page:FinancePage
    @Binding var values:[String:String]
    @Binding var query:String
    var profile:((String)->Void)?=nil
    @LocalState private var selection:Set<Int>=[]
    private var multi:Bool {
        section == .trust && (filters || page.actions.contains{$0.op=="trustPersonReport"})
    }
    private func printSelection(_ indices:[Int]) {
        let keys=indices.filter{selection.contains($0)}.compactMap{i in page.rows[i].commands.first?.id}
        guard !keys.isEmpty,let json=try? JSONEncoder().encode(keys) else{return}
        let person=page.actions.first{$0.op=="trustPersonReport"}?.id ?? ""
        perform(FinanceCommand(filters ? "trustSelected":"trustMonths",id:person,key:String(decoding:json,as:UTF8.self)),"")
    }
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
            button.buttonStyle(.borderedProminent)
        }else{button.buttonStyle(.bordered)}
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
            Picker(f.title,selection:binding){
                if !choices.contains("") && f.value.isEmpty {Text("اختر").tag("")}
                ForEach(choices,id:\.self){Text($0).tag($0)}
            }.labelsHidden().accessibilityLabel(f.title)
        }else if section == .bank && ["start","end","date"].contains(f.key) {
            LedgerDate(value:binding,label:f.title)
        }else{
            TextField(f.key=="bookDate" ? "yyyy-MM-dd":f.title,text:binding)
                .textFieldStyle(.roundedBorder).accessibilityLabel(f.title)
                .environment(\.layoutDirection,["iban","bookDate"].contains(f.key) ? .leftToRight:.rightToLeft)
                .onSubmit{if filters,let cmd=page.actions.first(where:{$0.op==section.rawValue}){perform(cmd,"")}}
        }
    }
    private var form:some View{
        VStack(alignment:.leading,spacing:13){
            ForEach(page.fields,id:\.key){f in
                HStack(spacing:16){
                    Text(f.title).frame(width:180,alignment:.leading)
                    input(f).frame(maxWidth:.infinity,alignment:.leading)
                }
            }
        }.padding(16).background(.background,in:RoundedRectangle(cornerRadius:12))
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
                }.buttonStyle(.bordered).controlSize(.small).fixedSize().help(cmd.title).accessibilityLabel(cmd.title)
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
            if !page.rows.isEmpty {
                HStack {
                    if !filters {
                        TextField("بحث في السجلات",text:$query).textFieldStyle(.roundedBorder).focused($searching).frame(maxWidth:320)
                            .background(Button("بحث"){searching=true}.keyboardShortcut("f").hidden())
                    }
                    Text("\(indices.count) سجل").font(.callout).foregroundStyle(.secondary)
                    Spacer()
                    if multi {
                        Button("كشف المحدد"){printSelection(indices)}.disabled(selection.isDisjoint(with:indices) || filtered)
                    }
                    Button {
                        if multi && !selection.isDisjoint(with:indices){printSelection(indices)}
                        else if query.isEmpty,let report=commands.first(where:{["bankReport","taxReport","trustReport","trustPersonReport","auditReport"].contains($0.op)}){perform(report,"")}
                        else{printRows(indices)}
                    } label:{Label("طباعة",systemImage:"printer")}
                        .keyboardShortcut("p").disabled(indices.isEmpty || filtered)
                }
            }
            List(selection:multi ? $selection:nil){
                if !filters && !page.fields.isEmpty {form.listRowSeparator(.hidden).listRowBackground(Color.clear)}
                ForEach(indices,id:\.self){i in record(page.rows[i]).tag(i)}
                if indices.isEmpty && (filters || page.fields.isEmpty){
                    Text(query.isEmpty ? "لا توجد سجلات مطابقة":"لا توجد نتائج").foregroundStyle(.secondary).padding()
                }
            }.onChange(of:page.info){_,_ in selection=[]}.listStyle(.inset).clipShape(RoundedRectangle(cornerRadius:12)).disabled(filtered)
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
