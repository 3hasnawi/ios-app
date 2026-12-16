import SwiftUI
import UniformTypeIdentifiers

struct FoodOverview:Decodable,Sendable {
    struct Subscriber:Decodable,Sendable {let name,workplace,note:String}
    struct Category:Decodable,Identifiable,Sendable {
        let id,amount,total,original,note:String
        let people:[Subscriber]
    }
    let month,total,fund,tax,company,footer,originalFooter:String
    let count,size,minSize,maxSize,defaultSize:Int
    let groups:[Category]

    static func read(_ month:String,_ revision:LocalRevision?,store:PayrollStore = .standard)throws->Self{
        try ReportSession.shared.request(["operation":"report","kind":"foodOverview","month":month],revision:revision,store:store){bytes,_ in
            let result=try JSONDecoder().decode(Self.self,from:bytes)
            guard result.month==month else{throw StoreProblem.damaged}
            return result
        }
    }
    struct Draft:Equatable,Sendable {
        var notes:[String:String],footer:String,size:Int
        init(_ data:FoodOverview){
            notes=Dictionary(uniqueKeysWithValues:data.groups.map{($0.id,$0.note)})
            footer=data.footer;size=data.size
        }
        func save(_ revision:LocalRevision,month:String,store:PayrollStore = .standard)throws->LocalSession{
            let fields=["notes":String(decoding:try JSONEncoder().encode(notes),as:UTF8.self),
                        "footer":String(decoding:try JSONEncoder().encode(footer),as:UTF8.self),"size":String(size)]
            let call=FinanceCall(revision:revision,month:month,page:"food",command:FinanceCommand("foodSave"),fields:fields)
            guard let next=try call.run(store:store).session else{throw StoreProblem.damaged}
            return next
        }
    }
}

struct FoodDesk:View {
    let month:String,revision:LocalRevision?
    @Binding var query:String
    let saved:(LocalSession,String,Desk)->Void
    private var style=DeskTableStyle()
    @LocalState private var data:FoodOverview?
    @LocalState private var detail=false
    @LocalState private var amount=""
    @LocalState private var tax=false
    @LocalState private var editing=false
    @LocalState private var job:Task<Void,Never>?
    @LocalState private var latest:LocalSession?
    @LocalState private var error=""
    @LocalState private var loadError=""
    @LocalState private var preview:PersonDocument?
    @LocalState private var retry=0

    var body:some View {
        VStack(spacing:12){
            HStack {
                DeskTabs("العرض", selection: $detail, options: [(false,"ملخص الكشف"), (true,"المنتسبون")]).frame(maxWidth:290)
                .disabled(data?.groups.isEmpty != false)
                Spacer()
                Button{tax=true}label:{Label("أمانات ضريبية",systemImage:"percent")}
                    .tint(DeskPalette.violet)
            }
            if let data,let group=data.groups.first(where:{$0.id==amount}) ?? data.groups.first{
                metrics(data,group)
                commands(group)
                if detail{subscribers(group)}else{summary(data)}
            }else if !loadError.isEmpty{
                ContentUnavailableView{Label("تعذّر تحميل الكشف",systemImage:"exclamationmark.triangle")}
                    description:{Text(loadError)} actions:{Button("إعادة المحاولة"){retry+=1}}
            }else if data != nil || month.isEmpty{
                ContentUnavailableView("لا توجد استقطاعات لعراق الجوال",systemImage:"doc.text.magnifyingglass",
                    description:Text("اختر شهراً آخر أو افتح الأمانات الضريبية لمراجعة السجل المحفوظ."))
            }else{ProgressView("جارٍ إعداد كشف الشهر…").frame(maxWidth:.infinity,maxHeight:.infinity)}
        }
        .padding(.horizontal,16).padding(.vertical,10)
        .disabled(job != nil)
        .onDisappear{job?.cancel();job=nil}
        .onChange(of:detail){query=""}
        .task(id:retry){
            guard !month.isEmpty else{return}
            loadError=""
            let m=month,r=revision
            do{
                let result=try await letterTask{try FoodOverview.read(m,r)}
                try Task.checkCancellation()
                data=result;amount=result.groups.first?.id ?? ""
            }catch{if !Task.isCancelled{loadError=error.localizedDescription}}
        }
        .sheet(isPresented:$tax,onDismiss:commit){
            FinanceDesk(section:.tax,month:month,original:revision,latest:$latest)
                .environment(\.layoutDirection,.rightToLeft).environment(\.locale,Locale(identifier:"ar_IQ"))
        }
        .sheet(isPresented:$editing,onDismiss:commit){
            if let data,let revision{FoodNotes(data:data,revision:revision){latest=$0}}
        }
        .sheet(item:$preview,onDismiss:commit){doc in
            if !detail,let data,let revision{
                FoodPreview(document:doc,source:data,revision:revision,latest:$latest)
            }else{PersonPreview(item:doc)}
        }
        .alert("تعذّر إعداد الملف",isPresented:Binding(get:{!error.isEmpty},set:{if !$0{error=""}})){
            Button("موافق"){}
        }message:{Text(error)}
    }

    private func commit(){
        if let latest{self.latest=nil;saved(latest,month,.food)}
    }
    private func metric(_ title:String,_ value:String,_ color:Color)->some View{
        VStack(alignment:.leading,spacing:5){
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(style.display(value)).font(.system(size:17,weight:.semibold,design:.rounded))
                .monospacedDigit().foregroundStyle(color).lineLimit(1).minimumScaleFactor(0.65)
                .textSelection(.enabled)
        }.frame(maxWidth:.infinity,alignment:.leading)
    }
    private func metrics(_ d:FoodOverview,_ g:FoodOverview.Category)->some View{
        HStack(spacing:12){
            if detail {
                DeskChoice("مبلغ الاستقطاع", display: style.display(g.amount), selection:$amount){
                    ForEach(d.groups){Text(style.display($0.amount)).tag($0.id)}
                }.frame(maxWidth:250)
                metric("المشتركون",String(g.people.count),.primary)
                metric("المجموع · د.ع",g.total,DeskPalette.teal)
            }else{
                metric("المشتركون",String(d.count),.primary)
                metric("الاستقطاع · د.ع",d.total,.primary)
                metric("صندوق الشهداء ٣٪",d.fund,.primary)
                metric("الضريبة ١٫٨٪",d.tax,DeskPalette.violet).help("من المتبقي بعد حصة الصندوق")
                metric("صافي الشركة",d.company,DeskPalette.teal)
            }
        }.padding(14).background(DeskPalette.card,in:RoundedRectangle(cornerRadius:14))
    }
    private func commands(_ g:FoodOverview.Category)->some View{
        HStack {
            if !detail{
                Button{editing=true}label:{Label("تعديل الملاحظات",systemImage:"square.and.pencil")}
                    .disabled(revision==nil)
            }else{Text("منتسبو عقد الإطعام").font(.headline)}
            Spacer()
            if job != nil{ProgressView().controlSize(.small)}
            Button("تصدير Excel"){output(g,excel:true)}
            Button{output(g,excel:false)}label:{Label("معاينة الكشف",systemImage:"doc.text.magnifyingglass")}
                .deskButtons(primary:true)
        }.help("يشمل الكشف جميع الصفوف قبل تصفية البحث")
    }
    private func output(_ group:FoodOverview.Category,excel:Bool){
        let req=WindowsReport(kind:detail ? "foodSubscribers":"food",month:month,revision:revision,entity:detail ? group.id:"")
        let title=(detail ? "منتسبو عقد الإطعام · "+group.amount:"عراق الجوال")+" · "+month
        guard job==nil else{return}
        job=Task{@MainActor in
            defer{job=nil}
            do{
                if !excel,let doc=RecentReports.shared.get(req){preview=doc;return}
                let result=try await letterTask{try req.load(mode:excel ? "excel":"preview")}
                try Task.checkCancellation()
                if excel{
                    guard let bytes=result.excel else{throw StoreProblem.damaged}
                    let panel=NSSavePanel()
                    panel.allowedContentTypes=[UTType(filenameExtension:"xlsx") ?? .data]
                    panel.nameFieldStringValue=title.replacingOccurrences(of:"/",with:"-")+".xlsx"
                    guard panel.runModal() == .OK,let url=panel.url else{return}
                    try await letterTask{try bytes.write(to:url,options:.atomic)}
                }else{
                    let doc=try await req.document(result,title:title)
                    RecentReports.shared.put(doc,req);preview=doc
                }
            }catch{self.error=error.localizedDescription}
        }
    }
    private func summary(_ d:FoodOverview)->some View{
        let matches=d.groups.filter{g in query.isEmpty || (g.amount+" "+g.total+" "+g.note).localizedStandardContains(query) || g.amount.replacingOccurrences(of:",",with:"").contains(query)}
        return VStack(spacing:0){
            summaryLine("المبلغ","المشتركون","المجموع","ملاحظات التسوية").font(.headline)
                .background(.quaternary.opacity(0.5))
            Divider()
            ScrollView{
                VStack(spacing:0){
                    ForEach(matches){g in
                        Button{
                            amount=g.id;detail=true
                        }label:{
                            summaryLine(style.display(g.amount),style.display(String(g.people.count)),style.display(g.total),g.note.isEmpty ? "—":g.note)
                                .contentShape(Rectangle())
                        }.buttonStyle(.plain).help("عرض المنتسبين بهذا المبلغ")
                        .contextMenu{
                            Button("عرض المنتسبين"){amount=g.id;detail=true}
                            Button("تعديل الملاحظات"){editing=true}.disabled(revision==nil)
                        }
                        Divider()
                    }
                    if matches.isEmpty{ContentUnavailableView.search(text:query)}
                }.font(style.font)
            }
            if !d.footer.isEmpty{
                Divider()
                FittingScrollPanel(limit:76){
                    Label(d.footer,systemImage:"note.text").font(.system(size:CGFloat(d.size)*4/3))
                        .frame(maxWidth:.infinity,alignment:.leading).padding(10).textSelection(.enabled)
                }
            }
        }.background(DeskPalette.card,in:RoundedRectangle(cornerRadius:12)).clipShape(RoundedRectangle(cornerRadius:12))
    }
    private func summaryLine(_ amount:String,_ count:String,_ total:String,_ note:String)->some View{
        HStack(spacing:10){
            Text(amount).frame(width:96,alignment:.leading)
            Text(count).frame(width:82)
            Text(total).frame(width:128,alignment:.leading)
            Text(note).frame(maxWidth:.infinity,alignment:.leading).multilineTextAlignment(.leading)
            Image(systemName:"chevron.forward").font(.caption).foregroundStyle(.secondary).opacity(count=="المشتركون" ? 0:1)
        }.monospacedDigit().padding(.horizontal,12).padding(.vertical,style.rowInset+2)
    }
    private func subscribers(_ group:FoodOverview.Category)->some View{
        let key=PayrollSnapshot.key(query)
        let indices=group.people.indices.filter{i in
            let p=group.people[i]
            return key.isEmpty || PayrollSnapshot.key(p.name+" "+p.workplace+" "+p.note).contains(key)
        }
        return VStack(spacing:0){
            subscriberLine("الاسم الكامل","محل العمل","ملاحظات التسوية","الاستقطاع").font(.headline)
                .background(.quaternary.opacity(0.5))
            Divider()
            ScrollView{
                LazyVStack(spacing:0){
                    ForEach(indices,id:\.self){i in
                        let p=group.people[i]
                        subscriberLine(p.name,p.workplace,p.note,style.display(group.amount))
                            .font(style.font).textSelection(.enabled)
                        Divider()
                    }
                    if indices.isEmpty{ContentUnavailableView.search(text:query)}
                }
            }.id(group.id)
        }.background(DeskPalette.card,in:RoundedRectangle(cornerRadius:12)).clipShape(RoundedRectangle(cornerRadius:12))
    }
    private func subscriberLine(_ name:String,_ place:String,_ note:String,_ amount:String)->some View{
        HStack(spacing:10){
            Text(name).frame(maxWidth:.infinity,alignment:.leading)
            Text(place).frame(maxWidth:.infinity,alignment:.leading)
            Text(note).frame(maxWidth:.infinity,alignment:.leading)
            Text(amount).monospacedDigit().frame(width:96,alignment:.trailing)
        }.padding(.horizontal,12).padding(.vertical,style.rowInset)
    }
}

private struct FoodPreview:View{
    let document:PersonDocument,source:FoodOverview,revision:LocalRevision
    @Binding var latest:LocalSession?
    @LocalState private var editing=false
    @LocalState private var refreshing=false
    @LocalState private var updated:PersonDocument?
    @LocalState private var current:FoodOverview?
    @LocalState private var failure=""
    @Environment(\.dismiss) private var dismiss
    var body:some View{
        PersonPreview(item:updated ?? document,editTemplate:{editing=true},editTitle:"تعديل الملاحظات")
            .disabled(refreshing || !failure.isEmpty).interactiveDismissDisabled(refreshing)
            .overlay{
                if refreshing{ProgressView("جارٍ تحديث الكشف…").padding(24).background(.regularMaterial,in:RoundedRectangle(cornerRadius:16))}
            }
            .sheet(isPresented:$editing){
                FoodNotes(data:current ?? source,revision:latest?.history.current ?? revision){next in
                    latest=next
                    refreshing=true
                    Task{@MainActor in
                        defer{refreshing=false}
                        do{
                            guard let r=next.history.current else{throw StoreProblem.damaged}
                            let m=source.month
                            let req=WindowsReport(kind:"food",month:m,revision:r)
                            current=try await letterTask{try FoodOverview.read(m,r)}
                            let result=try await letterTask{try req.load(mode:"preview")}
                            updated=try await req.document(result,title:document.title)
                        }catch{failure=error.localizedDescription}
                    }
                }
            }
            .alert("حُفظت الملاحظات وتعذّر تحديث المعاينة",isPresented:Binding(get:{!failure.isEmpty},set:{_ in})){
                Button("العودة للكشف"){dismiss()}
            }message:{Text(failure)}
    }
}

struct FoodNotes:View{
    let data:FoodOverview,revision:LocalRevision
    let saved:(LocalSession)->Void
    @LocalState private var draft:FoodOverview.Draft
    @LocalState private var busy=false
    @LocalState private var error=""
    @Environment(\.dismiss) private var dismiss
    init(data:FoodOverview,revision:LocalRevision,saved:@escaping(LocalSession)->Void){
        self.data=data;self.revision=revision;self.saved=saved
        _draft=State(initialValue:.init(data))
    }
    var body:some View{
        VStack(spacing:0){
            HStack{
                VStack(alignment:.leading,spacing:4){
                    Text("تعديل ملاحظات الكشف").font(.title3.bold())
                    Text("عراق الجوال · "+data.month).foregroundStyle(.secondary)
                }
                Spacer()
                Button("إلغاء"){dismiss()}.keyboardShortcut(.cancelAction)
                Button("حفظ"){save()}.keyboardShortcut("s").deskButtons(primary:true)
                    .disabled(draft==FoodOverview.Draft(data))
            }.padding(16)
            Divider()
            Form{
                Section("ملاحظة أسفل احتساب حصة الشركة"){
                    TextField("ملاحظة الإجازات",text:$draft.footer,axis:.vertical)
                        .labelsHidden().lineLimit(2...8).font(.system(size:CGFloat(draft.size)))
                    HStack{
                        Text("حجم الخط")
                        DeskChoice("حجم الخط", display: "\(draft.size) نقطة", showTitle: false, selection:$draft.size){
                            ForEach(data.minSize...data.maxSize,id:\.self){Text("\($0) نقطة").tag($0)}
                        }.labelsHidden().frame(width:104)
                        Spacer()
                        Button("استعادة الأصل"){draft.footer=data.originalFooter;draft.size=data.defaultSize}
                            .fixedSize().disabled(draft.footer==data.originalFooter && draft.size==data.defaultSize)
                    }
                }
                Section("ملاحظات التسوية حسب مبلغ الاستقطاع"){
                    ForEach(data.groups){g in
                        VStack(alignment:.leading,spacing:6){
                            HStack{
                                Text(g.amount+" د.ع").bold().monospacedDigit()
                                Text("· \(g.people.count) مشترك").foregroundStyle(.secondary)
                                Spacer()
                                Button("استعادة ملاحظة الرواتب"){draft.notes[g.id]=g.original}
                                    .disabled(draft.notes[g.id]==g.original).controlSize(.small)
                            }
                            TextField("اتركها فارغة لإخفائها في الكشف",text:Binding(get:{draft.notes[g.id] ?? ""},set:{draft.notes[g.id]=$0}),axis:.vertical)
                                .labelsHidden().lineLimit(2...8).textFieldStyle(.roundedBorder)
                        }.padding(.vertical,3)
                    }
                }
            }.formStyle(.grouped)
            if busy{ProgressView("جارٍ حفظ الملاحظات…").controlSize(.small).padding(12)}
            if !error.isEmpty{Text(error).foregroundStyle(.red).padding(10)}
        }.frame(width:550,height:min(610,(NSScreen.main?.visibleFrame.height ?? 760)*0.77))
            .disabled(busy).interactiveDismissDisabled(busy)
            .environment(\.layoutDirection,.rightToLeft)
    }
    private func save(){
        guard !busy else{return}
        busy=true;error=""
        let edit=draft,m=data.month,r=revision
        Task{@MainActor in
            do{
                let next=try await letterTask{try edit.save(r,month:m)}
                saved(next);dismiss()
            }catch{self.error=error.localizedDescription;busy=false}
        }
    }
}

// Keep the seven amounts in the same order as the printed tax ledger.
struct MobileTaxPanel:View{
    let page:FinancePage
    @Binding var values:[String:String]
    let perform:(FinanceCommand)->Void
    private var style=DeskTableStyle()
    private var pending:Bool{page.fields.contains{values[$0.key] != $0.value}}
    private var titles:[String]{["المبلغ الكلي","الصندوق ٣٪","حساب البنك","الضريبة ١٫٨٪","الطابع المالي","الطابع العدلي","صافي الشركة"]}
    private func line(_ title:String,_ cells:[String],width:CGFloat,bold:Bool=false)->some View{
        HStack(spacing:0){
            Text(title).frame(width:110,alignment:.leading)
            ForEach(cells.indices,id:\.self){i in
                Text(style.display(cells[i])).monospacedDigit()
                    .foregroundStyle(i==6 ? DeskPalette.violet:Color.primary)
                    .frame(width:width-6,alignment:.trailing).padding(.leading,6)
                    .help(cells[i])
            }
        }.lineLimit(1).minimumScaleFactor(0.7).font(style.font.weight(bold ? .semibold:.regular))
            .padding(.vertical,style.rowInset+3).padding(.horizontal,12)
            .background(bold ? DeskPalette.violet.opacity(0.09):Color.clear)
    }
    private func options(_ field:FinancePage.Field)->[String]{
        let choices=field.options ?? [],year=values["year"] ?? "كل السنوات"
        guard field.key != "year",year != "كل السنوات" else{return choices}
        return choices.filter{$0=="البداية" || $0=="النهاية" || $0.hasSuffix(year)}
    }
    var body:some View{
        VStack(alignment:.leading,spacing:12){
            HStack{
                ForEach(page.actions.indices,id:\.self){i in
                    let cmd=page.actions[i]
                    if cmd.op=="taxReport" || cmd.op=="taxSave"{
                        Button{perform(cmd)}label:{Label(cmd.title,systemImage:cmd.op=="taxReport" ? "doc.text.magnifyingglass":"checkmark")}
                            .deskButtons(primary:true).disabled(pending)
                    }else if cmd.op=="taxImport"{
                        Button{perform(cmd)}label:{Label(cmd.title,systemImage:"square.and.arrow.down")}
                    }
                }
                Spacer()
                if !page.info.isEmpty{Text(page.info).font(.callout).foregroundStyle(.secondary)}
            }
            if let apply=page.actions.first(where:{$0.op=="tax"}){
                HStack(alignment:.bottom){
                    ForEach(page.fields,id:\.key){field in
                        VStack(alignment:.leading,spacing:4){
                            Text(field.title).font(.caption).foregroundStyle(.secondary)
                            DeskChoice(field.title, showTitle: false, selection:Binding(get:{values[field.key] ?? field.value},set:{v in
                                values[field.key]=v
                                if field.key=="year"{values["from"]="البداية";values["to"]="النهاية"}
                            })){
                                ForEach(options(field),id:\.self){Text($0).tag($0)}
                            }.labelsHidden()
                        }
                    }
                    Button(apply.title){perform(apply)}.disabled(!pending)
                }
            }
            if pending{Text("اضغط «عرض الفترة» لتحديث المبالغ.").foregroundStyle(.secondary)}
            if !page.warnings.isEmpty{
                FittingScrollPanel(limit:64){
                    ForEach(page.warnings,id:\.self){msg in
                        Label(msg,systemImage:"info.circle").foregroundStyle(Color.reviewWarning)
                    }
                }
            }
            if page.rows.isEmpty {
                ContentUnavailableView("لا توجد أشهر في الفترة",systemImage:"calendar")
            }else{
                GeometryReader{area in
                    let width=max(78,floor((area.size.width-134)/7))
                    ScrollView(.horizontal){
                        VStack(spacing:0){
                            line("الشهر",titles,width:width,bold:true)
                            ScrollView{
                                LazyVStack(spacing:0){
                                    ForEach(page.rows.indices,id:\.self){i in
                                        let row=page.rows[i]
                                        if row.title != "مجموع الفترة"{
                                            line(row.title,row.amounts ?? [],width:width)
                                            Divider()
                                        }
                                    }
                                }.textSelection(.enabled)
                            }
                            if let total=page.rows.first,total.title=="مجموع الفترة"{
                                line(total.title,total.amounts ?? [],width:width,bold:true).textSelection(.enabled)
                            }
                        }.frame(minWidth:area.size.width)
                    }
                }.background(DeskPalette.card,in:RoundedRectangle(cornerRadius:12))
                    .clipShape(RoundedRectangle(cornerRadius:12)).opacity(pending ? 0.5:1)
            }
        }.tint(DeskPalette.violet)
        .background{
            if let cmd=page.actions.first(where:{$0.op=="taxReport"}){
                Button("طباعة"){perform(cmd)}.keyboardShortcut("p").disabled(pending).hidden()
            }
        }
    }
}
