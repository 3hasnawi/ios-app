import SwiftUI
import UniformTypeIdentifiers

struct FinanceButton:View {
    let page:Desk,month:String,revision:LocalRevision?
    let saved:(LocalSession,String,Desk)->Void
    @LocalState private var open=false
    @LocalState private var latest:LocalSession?
    private var label:String {
        switch page {
        case .accounts:"إدارة الحسابات"
        case .deferred:"فصل العقود"
        case .refunds:"إدارة الإعادات"
        case .transfers:"تجهيز واعتماد"
        case .zero:"تحرير التصفير"
        default:"إدارة CSV"
        }
    }
    var body:some View {
        Button {open=true} label:{Label(label,systemImage:"square.and.pencil")}
            .buttonStyle(.borderedProminent)
            .sheet(isPresented:$open,onDismiss:{
                if let latest {self.latest=nil;saved(latest,month,page)}
            }){
                FinanceDesk(section:page,month:month,original:revision,latest:$latest)
                    .environment(\.layoutDirection,.rightToLeft)
                    .environment(\.locale,Locale(identifier:"ar_IQ"))
            }
    }
}

private struct FinanceDesk:View {
    let section:Desk,month:String,original:LocalRevision?
    @Binding var latest:LocalSession?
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
    private var revision:LocalRevision? {latest?.history.current ?? original}
    private var home:FinanceCommand {FinanceCommand(section.rawValue)}
    private func show(_ page:FinancePage){
        screen=page;query="";error=""
        values=Dictionary(uniqueKeysWithValues:page.fields.map{($0.key,$0.value)})
    }
    private func select(_ command:FinanceCommand,detail:String=""){
        if ["write","delete","repeat"].contains(command.mode) || (command.op=="csvExport" && screen?.warnings.isEmpty==false) {
            pending=command
            context=([month,screen?.title,detail,screen?.info,screen?.warnings.first].compactMap{$0}.filter{!$0.isEmpty}).joined(separator:"\n")
            asking=true
        }else{start(command)}
    }
    private func start(_ command:FinanceCommand){
        guard !busy else{return}
        busy=true;error="";notice=""
        Task {
            defer{busy=false}
            do {
                if ["pick","recover"].contains(command.mode){
                    let csv=command.mode=="recover"
                    let panel=NSOpenPanel()
                    panel.allowedContentTypes=csv ? [.commaSeparatedText]:[UTType(filenameExtension:"xlsx") ?? .spreadsheet]
                    panel.allowsMultipleSelection=csv;panel.canChooseDirectories=false
                    guard panel.runModal() == .OK else{return}
                    let urls=panel.urls
                    input=try await letterTask{try FinanceInput(urls,csv:csv)}
                }
                try await perform(command)
            }catch{self.error=error.localizedDescription}
        }
    }
    private func perform(_ command:FinanceCommand)async throws{
        let call=FinanceCall(revision:revision,month:month,page:section.rawValue,command:command,fields:reviewed.merging(values){_,new in new},input:input)
        let result=try await letterTask{try call.run()}
        let page=result.page
        if let session=result.session{
            latest=session;notice=page.title
            stack=[];input=nil;screen=nil;values=[:];reviewed=[:]
            try await perform(home)
            if ["refundSave","refundAdd","refundUpdate","refundDrop","refundRecover"].contains(command.op){
                try await perform(FinanceCommand("refundOpen",id:"draft"))
            }
        }else if let data=result.data{
            if page.file=="html" || page.file=="pdf" {
                var output=WindowsReport.Result()
                output.landscape=page.landscape;output.excel=result.excel
                if page.file=="html"{output.html=String(data:data,encoding:.utf8)}else{output.pdf=data}
                preview=try await WindowsReport(kind:"finance",month:month,revision:revision).document(output,title:page.title)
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
            try await letterTask{try data.write(to:url,options:.atomic)}
            notice="حُفظ الملف "+url.lastPathComponent
            if !page.marker.isEmpty{
                do{try await perform(FinanceCommand("prepared",id:page.marker))}
                catch{self.error="حُفظ الملف وتعذّر تسجيل التجهيز. "+error.localizedDescription}
            }
        }else {
            if command.op=="csvRow"{csvHeader=values}
            if command.op=="csvApply" {
                reviewed.merge(values){_,edited in edited}
                reviewed["edit"+command.key+".change"]="1"
                _=stack.popLast()
                show(page);values=csvHeader;notice="طُبّق التعديل على المعاينة. احفظ الدفعة لتثبيته."
                return
            }
            if let screen,command.op != section.rawValue,!(command.op=="book" && screen.title==page.title){stack.append(screen)}
            show(page)
        }
    }
    @ViewBuilder private func buttons(_ actions:[FinanceCommand],detail:String="")->some View{
        ForEach(actions.indices,id:\.self){i in
            let cmd=actions[i]
            Button(cmd.title,role:cmd.mode=="delete" ? .destructive:nil){select(cmd,detail:detail)}
                .fixedSize().tint(cmd.mode=="delete" ? .red:.accentColor)
        }
    }
    private func field(_ item:FinancePage.Field)->some View{
        let binding=Binding(get:{values[item.key] ?? ""},set:{values[item.key]=$0})
        return HStack {
            Text(item.title).frame(width:185,alignment:.leading)
            if let options=item.options {
                Picker(item.title,selection:binding){
                    Text("اختر البند").tag("")
                    ForEach(options,id:\.self){Text($0).tag($0)}
                }.labelsHidden()
            }else{
                TextField(item.title,text:binding).textFieldStyle(.roundedBorder)
                    .environment(\.layoutDirection,["iban","swift","account","bic","date"].contains(item.key.components(separatedBy:".").last ?? item.key) ? .leftToRight:.rightToLeft)
            }
        }
    }
    private func content(_ page:FinancePage)->some View{
        let matches=page.rows.indices.filter{i in
            let r=page.rows[i]
            return query.isEmpty || (r.title+" "+r.detail+" "+r.value).localizedStandardContains(query)
        }
        return VStack(alignment:.leading,spacing:10){
            if !page.info.isEmpty {Text(page.info).font(.headline).textSelection(.enabled)}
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
                        Label(page.warnings[i],systemImage:"exclamationmark.triangle.fill").foregroundStyle(.orange).textSelection(.enabled)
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
                        }
                        Divider()
                    }
                    if matches.isEmpty && page.fields.isEmpty && page.warnings.isEmpty{
                        Text(query.isEmpty ? "لا توجد سجلات بعد":"لا توجد نتائج").foregroundStyle(.secondary).padding()
                    }
                }.padding(6)
            }.id(page.title)
        }
    }
    var body:some View{
        VStack(alignment:.leading,spacing:14){
            HStack{
                if !stack.isEmpty{
                    Button("رجوع"){
                        let editing=values.keys.contains{$0.hasPrefix("edit")}
                        if let previous=stack.popLast(){show(previous)}
                        if editing{values=csvHeader}
                        if section == .csv && stack.isEmpty{reviewed=[:];csvHeader=[:]}
                        if stack.isEmpty{input=nil}
                    }
                }
                Text(screen?.title ?? section.title).font(.title2.bold())
                if !month.isEmpty{Text(month).foregroundStyle(.secondary)}
                Spacer()
                if busy{ProgressView().controlSize(.small)}
                Button("إغلاق"){dismiss()}.keyboardShortcut(.cancelAction)
            }
            Divider()
            if !notice.isEmpty{Label(notice,systemImage:"checkmark.circle.fill").foregroundStyle(.green)}
            if !error.isEmpty{Text(error).foregroundStyle(.red).textSelection(.enabled)}
            if let screen{content(screen)}
            else if !busy{Button("إعادة المحاولة"){start(home)}}
            Spacer(minLength:0)
        }
        .padding(20).frame(minWidth:720,idealWidth:890,minHeight:460,idealHeight:615)
        .disabled(busy).interactiveDismissDisabled(busy)
        .onAppear{if screen==nil{start(home)}}
        .sheet(item:$preview){PersonPreview(item:$0)}
        .alert(pending?.title ?? "تأكيد",isPresented:$asking){
            Button("إلغاء",role:.cancel){}
            Button(pending?.title ?? "تأكيد",role:pending?.mode=="delete" ? .destructive:nil){if let pending{start(pending)}}
        }message:{Text(context)}
    }
}
