import SwiftUI
import UniformTypeIdentifiers

struct FinanceButton:View {
    let page:Desk,month:String,revision:LocalRevision?
    let saved:(LocalSession,String,Desk)->Void
    @LocalState private var open=false
    @LocalState private var latest:LocalSession?
    private var label:String {
        switch page {
        case .bank:"المطابقة البنكية"
        case .trust:"إدارة الأمانات"
        case .tax:"السجل الضريبي"
        case .leave:"الإجازات المتراكمة"
        case .accounts:"إدارة الحسابات"
        case .deferred:"فصل العقود"
        case .refunds:"إدارة الإعادات"
        case .transfers:"إدارة الدفعة"
        case .zero:"تحرير التصفير"
        default:"إدارة CSV"
        }
    }
    var body:some View {
        Button {open=true} label:{Label(label,systemImage:"square.and.pencil")}
            .deskButtons(primary:true)
            .sheet(isPresented:$open,onDismiss:{
                if let latest {self.latest=nil;saved(latest,month,page)}
            }){
                FinanceDesk(section:page,month:month,original:revision,latest:$latest)
                    .environment(\.layoutDirection,.rightToLeft)
                    .environment(\.locale,Locale(identifier:"ar_IQ"))
            }
    }
}

struct FinanceDesk:View {
    let section:Desk,month:String,original:LocalRevision?
    @Binding var latest:LocalSession?
    var initialCommand:FinanceCommand?=nil
    var initialPage:FinancePage?=nil
    var refundMonths:[String]=[]
    struct BankRow: Codable, Identifiable, Equatable {
        var id = UUID()
        var title = "", category = "", amount = ""
    }
    @LocalState private var bankRows: [BankRow] = []
    @LocalState private var refundTab=0
    @LocalState private var refundPeriod=""
    var accountTool=""
    var accountNames:Set<String>=[]
    var accountQuery=""
    var initialCategory=""
    var embedded=false
    var transferQuery=""
    private var transferList:Bool {embedded && section == .transfers}
    @LocalState private var editedTransfer:LocalSession?
    var profile:((String)->Void)?=nil
    @LocalState private var previousValues:[[String:String]]=[]
    @Environment(\.dismiss) private var dismiss
    @LocalState private var screen:FinancePage?
    @LocalState private var stack:[FinancePage]=[]
    @LocalState private var values:[String:String]=[:]
    @LocalState private var csvHeader:[String:String]=[:]
    @LocalState private var reviewed:[String:String]=[:]
    @LocalState private var query=""
    @LocalState private var error=""
    @LocalState private var notice=""
    @LocalState private var context=""
    @LocalState private var busy=false
    @LocalState private var asking=false
    @LocalState private var pending:FinanceCommand?
    @LocalState private var input:FinanceInput?
    @LocalState private var preview:PersonDocument?
    @LocalState private var refundRoster:FinanceCall?
    @LocalState private var letter:FinancePage?
    @LocalState private var previewPreparation:FinanceCall?
    @LocalState private var templateSaved=false
    private struct TrustRoute:Identifiable {
        let command:FinanceCommand
        var id:String {command.id}
    }
    @LocalState private var contractEdit:ContractEdit?
    @LocalState private var contractSession:LocalSession?
    @LocalState private var trustPerson:TrustRoute?
    @LocalState private var personSession:LocalSession?
    @LocalState private var trustRevision:LocalRevision?
    @LocalState private var trustFilters:[String:String]=[:]
    @LocalState private var trustSearch=""
    @LocalState private var leaveSearch=""
    private var revision:LocalRevision? {trustRevision ?? latest?.history.current ?? original}
    private var home:FinanceCommand {FinanceCommand(section.rawValue)}
    private func show(_ page:FinancePage){
        let screenBeforeLeaveEdit = screen?.actions.contains(where:{$0.op=="leaveImport"}) == true
        screen=page;error=""
        if section == .leave {
            if page.actions.contains(where:{$0.op=="leaveImport"}) {query=leaveSearch}
            else {if screenBeforeLeaveEdit {leaveSearch=query};query=""}
        } else {query=""}
        values=Dictionary(uniqueKeysWithValues:page.fields.map{($0.key,$0.value)})
        if page.actions.contains(where: { $0.op == "bankSettingsSave" }) {
            bankRows = (try? JSONDecoder().decode([BankRow].self, from: Data((values["items"] ?? "[]").utf8))) ?? []
        }
    }
    private func select(_ command:FinanceCommand,detail:String=""){
        if command.op == "bankSettingsSave", let raw = screen?.fields.first(where: { $0.key == "items" })?.value {
            guard let original = try? JSONDecoder().decode([BankRow].self, from: Data(raw.utf8)),
                  let encoded = try? JSONEncoder().encode(bankRows) else {
                error = "تعذّرت قراءة البنود. لم تُحفظ التعديلات."
                return
            }
            values["items"] = original == bankRows ? raw : String(decoding: encoded, as: UTF8.self)
        }
        if command.op=="bankSettingsSave",let screen,screen.fields.allSatisfy({values[$0.key]==$0.value}){
            if initialCommand?.op=="bankSettings"{dismiss()}else{start(home)}
            return
        }
        if command.op=="contractBank" {
            guard revision != nil, !busy else { return }
            contractEdit=ContractEdit(action:"bank",title:command.title)
            return
        }
        if command.op=="trustPerson" {trustPerson=TrustRoute(command:command);return}
        if ["write","delete","repeat"].contains(command.mode) || (command.op=="csvExport" && screen?.warnings.isEmpty==false) {
            pending=command
            let summary=screen?.fields.filter{command.op != "bankSettingsSave" || $0.key != "items"}.compactMap{f in values[f.key].flatMap{$0.isEmpty ? nil:f.title+"  "+$0}}.prefix(10).joined(separator:"\n")
            context=([section == .trust || section == .refunds ? "":month,screen?.title,detail,screen?.info,screen?.warnings.first,section.hasLedger ? summary:nil].compactMap{$0}.filter{!$0.isEmpty}).joined(separator:"\n")
            if command.op == "bankSettingsSave", values["items"] != nil {
                context += "\nالبنود الإضافية: \(bankRows.count)"
                for row in bankRows.prefix(4) {
                    context += "\n" + [row.category, row.title, row.amount].filter{!$0.isEmpty}.joined(separator: " · ")
                }
                if bankRows.count > 4 { context += "\n…" }
            }
            asking=true
        }else{start(command)}
    }
    private func start(_ command:FinanceCommand){
        guard !busy else{return}
        busy=true;error="";notice=""
        Task {
            defer{busy=false}
            do {
                try await perform(command)
            }catch{
                if command.op=="trust"{values=trustFilters}
                self.error=error.localizedDescription
            }
        }
    }
    private func perform(_ command:FinanceCommand)async throws{
        if ["pick","recover"].contains(command.mode){
            let csv=command.mode=="recover"
            let panel=NSOpenPanel()
            panel.allowedContentTypes=csv ? [.commaSeparatedText]:[UTType(filenameExtension:"xlsx") ?? .spreadsheet]
            panel.allowsMultipleSelection=csv;panel.canChooseDirectories=false
            guard panel.runModal() == .OK else{if accountTool=="importAccounts" || initialCommand?.op=="refundRead"{dismiss()};return}
            let urls=panel.urls
            input=try await letterTask{try FinanceInput(urls,csv:csv)}
        }
        var fields=reviewed.merging(values){_,new in new}
        if command.op=="trust",screen==nil {fields=trustFilters}
        if section == .audit && screen==nil && !initialCategory.isEmpty{fields["category"]=initialCategory}
        if command.op=="exportAccounts",let screen{
            let indices=accountTool=="exportAccounts" ? try screen.accountIndices(accountNames):visible(screen)
            guard !indices.isEmpty else{throw StoreProblem("لا توجد حسابات مطابقة للتصدير.")}
            fields["visibleRows"]=String(decoding:try JSONEncoder().encode(indices),as:UTF8.self)
        }
        let period=section == .refunds && !refundPeriod.isEmpty ? refundPeriod : month
        let call=FinanceCall(revision:revision,month:period,page:section.rawValue,command:command,fields:fields,input:input)
        let result=try await letterTask{try call.run()}
        let page=result.page
        if let session=result.session{
            if section == .trust{trustRevision=session.history.current}
            latest=session;notice=page.title
            if embedded && (section == .tax || section == .leave || section == .transfers){return}
            stack=[];previousValues=[];input=nil;screen=nil;values=[:];reviewed=[:]
            if section == .refunds,initialCommand != nil {
                if command.op=="refundRemove" {dismiss();return}
                let id=page.marker.isEmpty ? "draft":page.marker
                try await perform(FinanceCommand("refundOpen",id:id))
                return
            }
            if initialCommand?.op=="trustPerson" {
                guard !page.marker.isEmpty else{dismiss();return}
                try await perform(FinanceCommand("trustPerson",id:page.marker))
                return
            }
            if section == .accounts,!accountTool.isEmpty {dismiss();return}
            if section == .bank,initialCommand != nil{
                guard !page.marker.isEmpty,initialCommand?.op != "bankSettings" else{dismiss();return}
                try await perform(FinanceCommand("bankOpen",id:page.marker))
                return
            }
            try await perform(home)
            if section == .trust,!page.marker.isEmpty {trustPerson=TrustRoute(command:FinanceCommand("trustPerson",id:page.marker))}
            if !page.marker.isEmpty && section == .bank{
                try await perform(FinanceCommand("bankOpen",id:page.marker))
            }
            if section == .refunds && !page.marker.isEmpty{
                try await perform(FinanceCommand("refundOpen",id:page.marker))
            }else if ["refundSave","refundAdd","refundUpdate","refundDrop","refundRecover"].contains(command.op){
                try await perform(FinanceCommand("refundOpen",id:"draft"))
            }
        }else if let data=result.data{
            let preparation:FinanceCall? = page.marker.isEmpty || !["book","group"].contains(command.op) ? nil :
                FinanceCall(revision:call.revision,month:call.month,page:call.page,command:FinanceCommand("prepared",id:page.marker))
            let directExport=command.op=="book" && command.key=="all" && (preparation != nil || command.mode=="repeat")
            if page.file=="html" || (page.file=="pdf" && !directExport) {
                previewPreparation=preparation
                var output=WindowsReport.Result()
                output.landscape=page.landscape;output.excel=result.excel
                if page.file=="html"{output.html=String(data:data,encoding:.utf8)}else{output.pdf=data}
                var document=try await WindowsReport(kind:"finance",month:month,revision:revision).document(output,title:page.title)
                document.printAtActualSize = page.letterKind != nil || (command.op=="original" && page.file=="pdf")
                letter=page.letterKind == nil ? nil:page
                refundRoster = command.op == "refundList" ? call : nil
                preview=document
                if command.op=="book",command.key=="pdf",let first=values.keys.first(where:{$0.hasSuffix("first")}){
                    let prefix=String(first.dropLast(5))
                    reviewed=reviewed.filter{!$0.key.hasPrefix(prefix)}.merging(values){_,v in v}
                }
                return
            }
            let panel=NSSavePanel()
            panel.allowedContentTypes=[UTType(filenameExtension:page.file) ?? .data]
            panel.nameFieldStringValue=page.title.components(separatedBy:CharacterSet(charactersIn:"/\\:").union(.controlCharacters)).joined(separator:"-")+"."+page.file
            guard panel.runModal() == .OK,let url=panel.url else{return}
            if let preparation {
                let updated=try await letterTask{try preparation.publishPrepared(data,to:url)}
                latest=updated
                if !(embedded && section == .transfers) {
                    do {try await perform(home)}
                    catch {self.error="حُفظ الملف وسُجّل التجهيز. تعذّر تحديث العرض. "+error.localizedDescription}
                }
            }else{
                try await letterTask{try data.write(to:url,options:.atomic)}
            }
            notice="حُفظ الملف "+url.lastPathComponent
        }else {
            if command.op=="csvRow"{csvHeader=values}
            if command.op=="csvApply" {
                reviewed.merge(values){_,edited in edited}
                reviewed["edit"+command.key+".change"]="1"
                _=stack.popLast()
                show(page);values=csvHeader;notice="طُبّق التعديل على المعاينة. احفظ الدفعة لتثبيته."
                return
            }
            if command.op==section.rawValue { input=nil }
            if let screen,command.op != section.rawValue,accountTool != "importAccounts",!(command.op=="book" && screen.title==page.title){stack.append(screen);if section.hasLedger{previousValues.append(values)}}
            show(page)
            if command.op=="trust"{trustFilters=values}
            if command.op=="accounts",!accountTool.isEmpty {
                if accountTool=="print" {
                    let indices=try page.accountIndices(accountNames)
                    var output=WindowsReport.Result()
                    output.html=page.printHTML(month:month,indices:indices,query:accountQuery)
                    output.landscape=true
                    preview=try await WindowsReport(kind:"finance",month:month,revision:revision).document(output,title:page.title)
                } else if let action=page.actions.first(where:{$0.op==accountTool}) {
                    try await perform(action)
                    if accountTool=="exportAccounts"{dismiss()}
                } else {throw StoreProblem("تعذّر فتح الإجراء المطلوب.")}
            }
        }
    }
    @ViewBuilder private func buttons(_ actions:[FinanceCommand],detail:String="")->some View{
        ForEach(actions.indices,id:\.self){i in
            let cmd=actions[i]
            Button(cmd.title,role:cmd.mode=="delete" ? .destructive:nil){select(cmd,detail:detail)}
                .fixedSize().tint(cmd.mode=="delete" ? .red:DeskPalette.accent)
        }
    }
    private func field(_ item:FinancePage.Field)->some View{
        let binding=Binding(get:{values[item.key] ?? ""},set:{values[item.key]=$0})
        return HStack {
            Text(item.title).frame(width:185,alignment:.leading)
            if let options=item.options {
                DeskChoice(item.title, display: binding.wrappedValue.isEmpty ? "اختر البند" : binding.wrappedValue, showTitle: false, selection:binding){
                    Text("اختر البند").tag("")
                    ForEach(options,id:\.self){Text($0).tag($0)}
                }.labelsHidden()
            }else{
                TextField(item.title,text:binding).textFieldStyle(.roundedBorder)
                    .environment(\.layoutDirection,["iban","swift","account","bic","date"].contains(item.key.components(separatedBy:".").last ?? item.key) ? .leftToRight:.rightToLeft)
            }
        }
    }
    private func visible(_ page:FinancePage)->[Int]{
        page.rows.indices.filter{i in
            let r=page.rows[i]
            return query.isEmpty || (r.title+" "+r.detail+" "+r.value).localizedStandardContains(query)
        }
    }
    private func transferBooks(_ page:FinancePage)->some View {
        let approved = page.actions.contains { $0.op == "cancelApproval" }
        let books = page.transferFiles(matching:transferQuery)
        return VStack(alignment:.leading,spacing:10) {
            HStack {
                Label(approved ? "معتمدة" : "قبل الاعتماد",systemImage:approved ? "checkmark.seal.fill":"doc.text")
                    .foregroundStyle(approved ? Color.green : DeskPalette.accent).font(.headline)
                Text(approved ? "الملفات الأصلية المحفوظة" : "يمكنك معاينة الكتب وطباعتها دون اعتماد الدفعة.")
                    .foregroundStyle(.secondary)
                Spacer()
            }
            if let summary=page.transferSummary {
                TransferCoveragePanel(summary:summary) { select($0) }
            } else if !page.info.isEmpty {
                Text(page.info).textSelection(.enabled).monospacedDigit()
            }
            ScrollView {
                LazyVStack(alignment:.leading,spacing:0) {
                    if page.transferSummary == nil {
                        ForEach(page.warnings.indices,id:\.self){i in
                            Label(page.warnings[i],systemImage:"exclamationmark.triangle.fill")
                                .foregroundStyle(Color.reviewWarning).padding(8)
                        }
                    }
                    if books.isEmpty {
                        ContentUnavailableView(transferQuery.isEmpty ? "لا توجد كتب متاحة لهذا الشهر":"لا توجد نتائج مطابقة",
                            systemImage:"doc.text.magnifyingglass",
                            description:Text(transferQuery.isEmpty ? "راجع الجهات والمبالغ من إدارة الدفعة." : "جرّب اسماً آخر."))
                    }
                    ForEach(books,id:\.self){i in
                        TransferFileLine(row:page.rows[i]) { command in
                            select(command,detail:page.rows[i].title)
                        }
                        Divider()
                    }
                }
            }.workspaceBounds()
        }
    }
    private func content(_ page:FinancePage)->some View{
        let matches=visible(page)
        return VStack(alignment:.leading,spacing:10){
            if section == .accounts && page.actions.contains(where:{$0.op=="exportAccounts"}) && !query.isEmpty{
                Text("نتائج البحث · "+String(matches.count)+" من "+String(page.rows.count)+"   ·   تصدير Excel يشمل النتائج الظاهرة فقط").font(.callout).foregroundStyle(.secondary)
            }else if !page.info.isEmpty {Text(page.info).font(.headline).textSelection(.enabled)}
            if !page.actions.isEmpty {
                ScrollView(.horizontal){HStack{buttons(page.actions)}.padding(3)}.fixedSize(horizontal:false,vertical:true)
            }
            if !page.rows.isEmpty {
                HStack {
                    TextField("بحث بالاسم أو الحساب",text:$query).textFieldStyle(.roundedBorder)
                    Button {
                        busy=true;error=""
                        Task {
                            defer{busy=false}
                            do {
                                var output=WindowsReport.Result()
                                output.html=page.printHTML(month:month,indices:matches,query:query)
                                output.landscape=true
                                preview=try await WindowsReport(kind:"finance",month:month,revision:revision).document(output,title:page.title)
                            }catch{self.error=error.localizedDescription}
                        }
                    }label:{Label("معاينة وطباعة",systemImage:"printer")}
                    .keyboardShortcut("p",modifiers:.command).disabled(matches.isEmpty || preview != nil)
                    Text("\(matches.count) من \(page.rows.count)").foregroundStyle(.secondary)
                }
            }
            Divider()
            ScrollView{
                LazyVStack(alignment:.leading,spacing:12){
                    ForEach(page.warnings.indices,id:\.self){i in
                        Label(page.warnings[i],systemImage:"exclamationmark.triangle.fill").foregroundStyle(Color.reviewWarning).textSelection(.enabled)
                    }
                    ForEach(page.fields,id:\.key){field($0)}
                    if !page.fields.isEmpty{Divider()}
                    ForEach(matches,id:\.self){i in
                        let row=page.rows[i]
                        HStack(spacing:12){
                            VStack(alignment:.leading,spacing:5){
                                Text(row.title).font(.headline)
                                if !row.detail.isEmpty{Text(row.detail).foregroundStyle(.secondary)}
                            }.textSelection(.enabled).fixedSize(horizontal:false,vertical:true)
                            Spacer()
                            Text(row.value).monospacedDigit().textSelection(.enabled).layoutPriority(1)
                            buttons(row.commands,detail:row.title+" "+row.value)
                        }.contextMenu{
                            if section == .accounts,row.value.uppercased().hasPrefix("IQ"){
                                Button("نسخ الآيبان"){
                                    NSPasteboard.general.clearContents()
                                    NSPasteboard.general.setString(row.value,forType:.string)
                                }
                            }
                            Button("نسخ الصف"){
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString([row.title,row.detail,row.value].joined(separator:"\t"),forType:.string)
                            }
                        }
                        Divider()
                    }
                    if matches.isEmpty && page.fields.isEmpty && page.warnings.isEmpty{
                        Text(query.isEmpty ? "لا توجد سجلات بعد":"لا توجد نتائج").foregroundStyle(.secondary).padding()
                    }
                }.padding(6)
            }.workspaceBounds().id(page.title)
        }
    }
    var body:some View{
        VStack(alignment:.leading,spacing:14){
            if !(embedded && (section == .trust || section == .leave || section == .transfers) && stack.isEmpty && screen != nil) {
                HStack{
                    if !stack.isEmpty{
                        Button("رجوع"){
                            let editing=values.keys.contains{$0.hasPrefix("edit")}
                            if let previous=stack.popLast(){show(previous);if let fields=previousValues.popLast(){values=fields}}
                            if editing{values=csvHeader}
                            if section == .csv && stack.isEmpty{reviewed=[:];csvHeader=[:]}
                            if stack.isEmpty{input=nil}
                        }
                    }
                    if embedded && section == .tax && stack.isEmpty{
                        Label("سجل عقد الإطعام",systemImage:"percent").font(.headline).foregroundStyle(DeskPalette.violet)
                    }else if let batch=screen?.refundBatch{
                        Label(batch.date,systemImage:"calendar").font(.headline).monospacedDigit()
                    }else{Text(screen?.title ?? section.title).font(.title2.bold())}
                    if section == .refunds {
                        if screen?.actions.contains(where:{$0.op=="refundFind"}) == true && !refundMonths.isEmpty {
                            DeskChoice("شهر رواتب الإضافة",selection:Binding(get:{refundPeriod.isEmpty ? month:refundPeriod},set:{refundPeriod=$0})){
                                ForEach(refundMonths,id:\.self){Text($0).tag($0)}
                            }.fixedSize()
                        }
                    } else if section != .trust && !month.isEmpty{Text(month).foregroundStyle(.secondary)}
                    Spacer()
                    if let screen,screen.refundBatch != nil{
                        buttons(screen.actions.filter{["refundMeta","refundRemove"].contains($0.op)})
                    }
                    if busy{ProgressView().controlSize(.small)}
                    if !embedded{Button("إغلاق"){dismiss()}.keyboardShortcut(.cancelAction)}
                }
                Divider()
            }
            if !notice.isEmpty || !error.isEmpty {
                FittingScrollPanel(limit:70) {
                    if !notice.isEmpty{Label(notice,systemImage:"checkmark.circle.fill").foregroundStyle(.green)}
                    if !error.isEmpty{Text(error).foregroundStyle(.red).textSelection(.enabled)}
                }
            }
            if let screen{
                if !accountTool.isEmpty && screen.actions.contains(where:{$0.op=="importAccounts"}) {
                    if !busy && !error.isEmpty { Button("إعادة المحاولة"){start(home)} }
                    Spacer()
                }else if let batch=screen.refundBatch{
                    RefundBatchPanel(page:screen,batch:batch,tab:$refundTab){cmd,detail in select(cmd,detail:detail)}
                }else if section == .tax{
                    MobileTaxPanel(page:screen,values:$values){select($0)}
                }else if section == .trust && screen.actions.contains(where:{$0.op=="trustNew" || $0.op=="trustPersonReport"}){
                    TrustPanel(page:screen,filters:$values,search:$trustSearch){cmd,detail in select(cmd,detail:detail)}
                }else if section.hasLedger{
                    LedgerPanel(section:section,page:screen,values:$values,query:$query,bankRows:$bankRows,profile:profile,perform:{cmd,detail in select(cmd,detail:detail)},printRows:{indices in
                        busy=true;error=""
                        Task {
                            defer{busy=false}
                            do{
                                var output=WindowsReport.Result()
                                output.html=screen.printHTML(month:month,indices:indices,query:query)
                                output.landscape=true
                                preview=try await WindowsReport(kind:"finance",month:month,revision:revision).document(output,title:screen.title)
                            }catch{self.error=error.localizedDescription}
                        }
                    }).id(screen.title+String(stack.count))
                }else if transferList && stack.isEmpty {transferBooks(screen)}
                else{content(screen)}
            }
            else {
                if !busy{Button("إعادة المحاولة"){start(initialCommand ?? home)}}
                Spacer(minLength:0)
            }
        }
        .padding(transferList ? 0:20).frame(minWidth:embedded ? 0:720,idealWidth:section == .tax ? 980:890,minHeight:embedded ? 0:460,idealHeight:615)
        .overlay{if busy && (section == .trust || section == .leave || section == .transfers) && embedded && stack.isEmpty && screen != nil{
            ProgressView().controlSize(.small).padding(12).background(.regularMaterial,in:Circle())
        }}
        .disabled(busy).interactiveDismissDisabled(busy)
        .onAppear{
            guard screen==nil else{return}
            if let initialPage {show(initialPage)} else {start(initialCommand ?? home)}
        }
        .sheet(item:$contractEdit,onDismiss:{
            guard let session=contractSession else{return}
            contractSession=nil
            latest=session
            reviewed=[:]
            stack=[]
            previousValues=[]
            values=[:]
            screen=nil
            busy=true
            Task {
                defer {busy=false}
                do {
                    guard let saved=session.history.current, revision?.id==saved.id else {throw StoreProblem.damaged}
                    try await perform(home)
                    guard revision?.id==saved.id,
                          let command=screen?.rows.flatMap({$0.commands}).first(where:{$0.op=="book" && $0.mode=="approvedContract"})
                    else {throw StoreProblem("راجع مبلغ ضمان العقود وشهره قبل المعاينة.")}
                    try await perform(command)
                } catch {self.error=error.localizedDescription}
            }
        }){edit in
            if let revision {
                ContractForm(revision:revision,month:month,record:nil,edit:edit){session,_ in
                    contractSession=session
                }
            }
        }
        .sheet(item:$trustPerson,onDismiss:{
            if let session=personSession{
                personSession=nil
                trustRevision=session.history.current
                latest=session
                values=trustFilters
                start(home)
            }
        }){route in
            FinanceDesk(section:.trust,month:month,original:revision,latest:$personSession,initialCommand:route.command)
                .environment(\.layoutDirection,.rightToLeft)
        }
        .sheet(item:$preview,onDismiss:{
            letter=nil
            refundRoster=nil
            if let editedTransfer {latest=editedTransfer}
            else if accountTool=="print" || templateSaved {dismiss()}
        }){item in
            if let letter,let draft=letter.refundTemplate {
                RefundPreview(item:item,draft:draft,month:refundPeriod.isEmpty ? month:refundPeriod,revision:revision,
                              command:FinanceCommand("refundLetter",id:letter.marker,key:letter.info)){latest=$0}
            }else if let letter,let kind=letter.letterKind {
                TransferLetterPreview(item:item,kind:kind,templateID:letter.letterId,month:month,revision:revision,preparation:previewPreparation){session in
                    if transferList {editedTransfer=session}
                    else {latest=session;templateSaved=true}
                }
            }else if let refundRoster {
                RefundRosterPreview(original:item,call:refundRoster)
            }else{PersonPreview(item:item)}
        }
        .alert(pending?.title ?? "تأكيد",isPresented:$asking){
            Button("إلغاء",role:.cancel){}
            Button(pending?.title ?? "تأكيد",role:pending?.mode=="delete" ? .destructive:nil){if let pending{start(pending)}}
        }message:{Text(context)}
    }
}

extension FinancePage {
    // Keep the engine indices used by original/book. Coverage rows are not files.
    func transferFiles(matching search:String)->[Int] {
        let term=search.trimmingCharacters(in:.whitespacesAndNewlines)
        return rows.indices.filter { index in
            let row=rows[index]
            guard row.commands.contains(where:{ ["original","group","book","contractBank"].contains($0.op) }) else{return false}
            if term.isEmpty {return true}
            let terms=[row.title,row.detail,row.value,row.transferBook?.amount ?? ""] + (row.transferBook?.notes ?? [])
            return terms.joined(separator:" ").localizedStandardContains(term)
        }.sorted { lhs,rhs in
            let a=rows[lhs].value.uppercased()=="CSV", b=rows[rhs].value.uppercased()=="CSV"
            return a == b ? lhs < rhs : !a
        }
    }

    // Excel expects positions in the engine's sorted directory, not snapshot row IDs.
    func accountIndices(_ names:Set<String>)throws->[Int] {
        let selected=rows.indices.filter{names.contains(rows[$0].title)}
        guard !names.isEmpty,selected.count==names.count,Set(selected.map{rows[$0].title})==names else{
            throw StoreProblem("تغيّر دليل الحسابات. أعد فتحه قبل التصدير أو الطباعة.")
        }
        return selected
    }
}

extension FinancePage.Row {
    // Never treat an attachment, CSV export for a bank group, or an approval as a preview.
    var transferPrimary:FinanceCommand? {
        commands.first { command in
            switch command.op {
            case "original":return true
            case "book","group":return command.key.isEmpty
            default:return false
            }
        }
    }
}

private struct TransferFileLine:View {
    let row:FinancePage.Row
    let select:(FinanceCommand)->Void
    @State private var hovering=false
    private var csv:Bool {row.value.uppercased()=="CSV"}
    private var amount:String? {
        if let book=row.transferBook {return book.amount}
        guard !row.value.isEmpty,row.value.first?.isNumber==true else{return nil}
        return row.value
    }
    private var label:some View {
        HStack(spacing:12) {
            VStack(alignment:.leading,spacing:4) {
                Text(row.title).font(.headline)
                if row.commands.contains(where:{$0.op=="group"}) {
                    Text(row.detail).font(.callout).foregroundStyle(.secondary)
                }
                if let notes=row.transferBook?.notes,!notes.isEmpty {
                    Text(notes.joined(separator:" · ")).font(.callout).foregroundStyle(DeskPalette.amber)
                        .fixedSize(horizontal:false,vertical:true)
                }
            }
            Spacer(minLength:8)
            if csv {
                Text("CSV").font(.callout.bold()).foregroundStyle(DeskPalette.teal)
            } else if let amount {
                Text(amount+" د.ع").font(.headline).monospacedDigit().fixedSize()
            } else {
                Text(row.transferPrimary == nil ? "راجع المبلغ من إدارة الدفعة":"غير متاح")
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical,12).padding(.horizontal,10)
        .contentShape(Rectangle())
    }
    var body:some View {
        HStack(spacing:8) {
            if let primary=row.transferPrimary {
                Button { select(primary) } label:{label}
                    .buttonStyle(.plain)
                    .onHover{hovering=$0}
                    .accessibilityHint(csv ? "تصدير ملف CSV":"معاينة الكتاب")
            } else {label}
            ForEach(row.commands.indices,id:\.self){i in
                let command=row.commands[i]
                if (command.op=="book" && command.key=="all") || (command.op=="group" && command.key=="csv") {
                    Button(command.title){select(command)}.fixedSize().padding(.trailing,10)
                }
            }
        }
        .background(hovering ? DeskPalette.selected.opacity(0.6):Color.clear,in:RoundedRectangle(cornerRadius:10))
    }
}

private struct TransferCoveragePanel:View {
    let summary:FinancePage.TransferSummary
    let open:(FinanceCommand)->Void
    private func amount(_ title:String,_ icon:String,_ value:String,_ color:Color)->some View {
        VStack(alignment:.leading,spacing:5) {
            Label(title,systemImage:icon).font(.callout.weight(.medium)).foregroundStyle(color)
            Text(value+" د.ع").font(.title3.bold()).monospacedDigit().textSelection(.enabled)
        }
        .lineLimit(1).minimumScaleFactor(0.7)
        .frame(maxWidth:.infinity,alignment:.leading).padding(12)
        .background(color.opacity(0.09),in:RoundedRectangle(cornerRadius:14))
    }
    private var difference:String {
        summary.direction > 0 ? "المتبقي" : summary.direction < 0 ? "الزيادة" : "الفرق"
    }
    var body:some View {
        HStack(spacing:10) {
            amount("إجمالي المطلوب للدفعة","building.columns",summary.required,DeskPalette.blue)
            amount("الموزّع على الجهات المكتملة","doc.on.doc",summary.allocated ?? summary.covered,DeskPalette.teal)
                .help("يشمل الدفعة الشاملة والمؤجّلة")
            amount("فرق الكتب · "+difference,"equal.circle",summary.difference,
                   summary.direction == 0 ? DeskPalette.teal:DeskPalette.rose)
        }
        if let distribution=summary.distribution {
            LazyVGrid(columns:[GridItem(.adaptive(minimum:180),spacing:8)],spacing:8){
                ForEach(distribution.indices,id:\.self){index in
                    let part=distribution[index]
                    if part.pending {
                        Button {open(FinanceCommand("differences"))} label:{
                            amount("جهات للمراجعة","exclamationmark.triangle",part.amount,DeskPalette.amber)
                        }.buttonStyle(.plain)
                    }else{
                        amount(part.label,"building.columns",part.amount,DeskPalette.teal)
                    }
                }
            }
        }
        if !summary.issues.isEmpty {
            VStack(alignment:.leading,spacing:6) {
                HStack {
                    Label("بنود تحتاج مراجعة (\(summary.issues.count))",systemImage:"exclamationmark.triangle.fill")
                        .font(.headline).foregroundStyle(DeskPalette.amber)
                    Spacer()
                    Button("مراجعة الفروقات"){open(FinanceCommand("differences"))}
                }
                FittingScrollPanel(limit:100) {
                    ForEach(summary.issues.indices,id:\.self){index in
                        let item=summary.issues[index]
                        HStack(spacing:10) {
                            VStack(alignment:.leading,spacing:3){
                                Text(item.title).fontWeight(.medium)
                                if !item.detail.isEmpty {
                                    Text(item.detail).foregroundStyle(.secondary).monospacedDigit()
                                }
                            }.textSelection(.enabled).fixedSize(horizontal:false,vertical:true)
                            Spacer(minLength:0)
                            if item.targets.count==1,let target=item.targets.first {
                                Button(target.title){open(target)}
                                    .lineLimit(2).frame(maxWidth:230,alignment:.trailing)
                            } else if !item.targets.isEmpty {
                                Menu("معالجة"){
                                    ForEach(item.targets.indices,id:\.self){j in
                                        let target=item.targets[j]
                                        Button(target.title){open(target)}
                                    }
                                }.fixedSize()
                            }
                        }
                    }
                }
            }
            .padding(10).background(DeskPalette.amber.opacity(0.09),in:RoundedRectangle(cornerRadius:14))
        }
    }
}
