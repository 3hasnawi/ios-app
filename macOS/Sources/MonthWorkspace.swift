import SwiftUI
import UniformTypeIdentifiers

struct MonthWorkspace:View {
    let db:PayrollStore
    let base:LocalRevision?
    let snapshot:PayrollSnapshot?
    let finish:(LocalSession,String,Bool)->Void
    @Environment(\.dismiss) private var dismiss
    @LocalState private var draft = MonthChange()
    @LocalState private var files:[MonthEngine.ImportFile]=[]
    private var duplicates:Set<UUID>{MonthEngine.ImportFile.duplicates(files)}
    @LocalState private var choosing=false
    @LocalState private var started=false
    @LocalState private var inspecting=false
    @LocalState private var existing = ""
    @LocalState private var year = Calendar(identifier:.gregorian).component(.year,from:Date())
    @LocalState private var number = Calendar(identifier:.gregorian).component(.month,from:Date())
    @LocalState private var review:MonthReview?
    @LocalState private var work:Task<Void,Never>?
    @LocalState private var failure:String?
    private let labels=MonthEngine.ImportFile.labels
    private var periods:[String] { snapshot?.months ?? [] }
    private var selectedMonth:String { number==0 ? "" : labels[number-1]+" "+String(year) }
    private var canPreview:Bool {
        switch draft.operation {
        case "import":return !files.isEmpty && files.allSatisfy(\.valid) && duplicates.isEmpty
        case "create":return number>0
        case "remove":return !existing.isEmpty
        default:return false
        }
    }

    var body:some View {
        VStack(alignment:.leading,spacing:14) {
            HStack(spacing:12) {
                Image(systemName:"square.and.arrow.down").font(.title2).foregroundStyle(.white)
                    .frame(width:40,height:40).background(DeskPalette.action,in:RoundedRectangle(cornerRadius:11))
                Text(review != nil ? "مراجعة التغييرات":taskTitle).font(.title2.bold())
                Spacer()
                if review==nil && work==nil {
                    Menu {
                        Button("استيراد بيانات"){draft.operation="import";choosing=true}
                        Divider()
                        Button("إضافة شهر"){draft.operation="create"}
                        if !periods.isEmpty {
                            Button("حذف شهر…"){draft.operation="remove"}
                        }
                    } label:{Label("أدوات الأشهر",systemImage:"ellipsis.circle")}.fixedSize()
                }
            }
            Divider()
            if let work {
                Spacer()
                VStack(spacing:14) {
                    ProgressView()
                    Text(inspecting ? "جارٍ فحص الملفات وتحديد الفترات…" : review == nil ? "جارٍ إعداد نسخة للمراجعة وفحص سجلاتها…" : "جارٍ التحقق والحفظ…")
                    Button("إلغاء العملية") { work.cancel() }.keyboardShortcut(.cancelAction)
                }.frame(maxWidth:.infinity)
                Spacer()
            } else {
                if let review { preview(review) } else { editor }
                if let failure {
                    ScrollView { Text(failure).foregroundStyle(.red).textSelection(.enabled).frame(maxWidth:.infinity,alignment:.leading) }.frame(maxHeight:72)
                }
                Divider()
                HStack {
                    Button("إلغاء") { dismiss() }.keyboardShortcut(.cancelAction)
                    if review != nil { Button("رجوع") { review = nil; failure = nil } }
                    Spacer()
                    if let review {
                        if draft.operation == "remove" {
                            Button("تأكيد حذف الشهر",role:.destructive) { commit(review) }
                        } else {
                            Button(draft.operation=="import" ? (files.count>1 ? "اعتماد الدفعة كاملة":"اعتماد الاستيراد"):"تأكيد وحفظ") { commit(review) }.deskButtons(primary:true)
                        }
                    } else {
                        Button(draft.operation=="import" ? (files.count>1 ? "مراجعة الدفعة":"مراجعة البيانات"):"معاينة التغييرات") { prepare() }.keyboardShortcut(.defaultAction).disabled(!canPreview)
                    }
                }
            }
        }.padding(22).frame(width:610,height:540)
        .environment(\.layoutDirection,.rightToLeft)
        .task {
            guard !started else{return}
            started=true
            existing=periods.first ?? ""
            try? await Task.sleep(for:.milliseconds(250))
            guard !Task.isCancelled, draft.operation=="import",files.isEmpty,work==nil else{return}
            choosing=true
        }
        .fileImporter(isPresented:$choosing,allowedContentTypes:MonthEngine.extensions.compactMap{UTType(filenameExtension:$0)},allowsMultipleSelection:true){result in
            switch result {
            case .success(let urls): inspect(urls)
            case .failure(let error): failure=error.localizedDescription
            }
        }
        .onDisappear { work?.cancel() }
        .interactiveDismissDisabled(work != nil)
        .onChange(of:draft.operation) { _,_ in failure = nil }
        .onChange(of:existing) { _,_ in failure = nil }
    }
    private var editor:some View {
        VStack(alignment:.leading,spacing:14) {
            ScrollView {
                VStack(alignment:.leading,spacing:16) {
                    if draft.operation == "import" {
                        importSource
                        Text("لتصحيح سجل فردي، عدّل الملف الأصلي وأعد استيراد الرواتب أو الاستقطاعات للشهر نفسه.").font(.callout).foregroundStyle(.secondary)
                    }
                    if draft.operation == "remove" {
                        DeskChoice("الشهر", display: existing.isEmpty ? "اختر الشهر" : existing, selection:$existing) {
                            if existing.isEmpty { Text("اختر الشهر").tag("") }
                            ForEach(periods,id:\.self) { Text($0).tag($0) }
                        }
                        Label("يشمل الحذف رواتب الشهر واستقطاعاته. تبقى المستندات والكشوف المستقلة وقد يبقى الشهر ظاهراً في الأرشيف.",systemImage:"exclamationmark.triangle").foregroundStyle(Color.reviewWarning)
                    } else if draft.operation == "create" {
                        HStack {
                            DeskChoice("الشهر", display: (1...12).contains(number) ? labels[number-1] : "اختر الشهر", selection:$number) {
                                Text("اختر الشهر").tag(0)
                                ForEach(1...12,id:\.self) { n in Text(labels[n-1]).tag(n) }
                            }
                            DeskChoice("السنة", selection:$year) {
                                ForEach(1900...2200,id:\.self) { y in Text(String(y)).tag(y) }
                            }.frame(width:160)
                        }
                        Text("ينشئ شهراً فارغاً دون تغيير سجلات الأشهر الأخرى.")
                    }
                    Label("لا تتغير البيانات حتى تؤكد الحفظ.",systemImage:"checkmark.shield").foregroundStyle(.secondary)
                }.frame(maxWidth:.infinity,alignment:.leading).padding(4)
            }
        }
    }
    private func preview(_ plan:MonthReview)->some View {
        ScrollView {
            VStack(alignment:.leading,spacing:14) {
                Text(plan.change+(draft.operation=="import" && files.count>1 ? "":"   "+plan.month)).font(.title3.bold())
                if !plan.dropped.isEmpty {
                    Label("سيُزال سجل الرواتب فقط من "+plan.dropped.joined(separator:"، ")+" للإبقاء على آخر ١٢ شهراً. تبقى الاستقطاعات محفوظة.",systemImage:"exclamationmark.triangle.fill").foregroundStyle(Color.reviewWarning)
                }
                ForEach(plan.details.indices,id:\.self) { i in
                    Text(plan.details[i]).monospacedDigit().frame(maxWidth:.infinity,alignment:.leading).padding(10).background(.quaternary,in:RoundedRectangle(cornerRadius:9))
                }
                if !plan.sample.isEmpty {
                    Text("عينة من السجلات بعد الحفظ").font(.headline)
                    ForEach(plan.sample.indices,id:\.self) { i in Text(plan.sample[i]).textSelection(.enabled) }
                }
                if base != nil { Text("يستبدل الحفظ النسخة المحلية الوحيدة بعد التحقق. لا يمكن التراجع.").foregroundStyle(.secondary) }
            }.frame(maxWidth:.infinity,alignment:.leading)
        }
    }
    private var taskTitle:String {
        switch draft.operation {
        case "create":"إضافة شهر"
        case "remove":"حذف شهر"
        default:"استيراد بيانات"
        }
    }
    @ViewBuilder private var importSource:some View {
        if files.isEmpty {
            VStack(spacing:14){
                Image(systemName:"doc.on.doc").font(.system(size:34)).foregroundStyle(DeskPalette.violet)
                Text("اختر ملفاً أو عدة ملفات معاً").font(.headline)
                Text("الرواتب والاستقطاعات والملاك · Excel وCSV وAccess").foregroundStyle(.secondary)
                Button("اختيار الملفات…"){choosing=true}.controlSize(.large).deskButtons(primary:true)
            }.frame(maxWidth:.infinity).padding(.vertical,38).background(.quaternary,in:RoundedRectangle(cornerRadius:14))
        }else{
            let conflicts=duplicates
            HStack {
                Text("الملفات المختارة · "+String(files.count)).font(.headline)
                Spacer()
                Button {choosing=true} label:{Label("إضافة ملفات…",systemImage:"plus")}
            }
            ForEach($files){$item in
                ImportFileRow(item:$item,duplicate:conflicts.contains(item.id)){
                    let id=item.id
                    files.removeAll{$0.id==id}
                    failure=nil
                }
            }
            if files.contains(where:{$0.sections.contains("salary")}) {
                Text("تُحفظ رواتب آخر ١٢ شهراً وتبقى الاستقطاعات الأقدم.").font(.callout).foregroundStyle(.secondary)
            }
        }
    }
    private func inspect(_ urls:[URL]){
        guard !urls.isEmpty else{return}
        inspecting=true
        review=nil
        perform {
            try urls.map{url in
                try Task.checkCancellation()
                return try MonthEngine.ImportFile(url)
            }
        } done:{files.append(contentsOf:$0)}
    }
    private func prepare() {
        guard canPreview else{return}
        let current=base,previous=snapshot,store=db
        if draft.operation=="import" {
            let selected=files
            perform {try MonthEngine.prepareBatch(selected,base:current,before:previous,store:store)}
                done:{review=$0}
            return
        }
        var request=draft
        request.month = request.operation == "remove" ? existing : selectedMonth
        let change=request
        perform {
            try MonthEngine.prepare(change,input:nil,base:current,before:previous,store:store)
        } done: { review = $0 }
    }
    private func commit(_ plan:MonthReview) {
        let store = db
        perform { try plan.save(to:store) } done: { session in
            finish(session,plan.month,plan.staff)
            dismiss()
        }
    }
    private func perform<T:Sendable>(_ action:@escaping @Sendable ()throws->T,done:@escaping @MainActor (T)->Void) {
        failure = nil
        work = Task { @MainActor in
            defer { work = nil; inspecting=false }
            let job = Task.detached(priority:.userInitiated,operation:action)
            do {
                let value = try await withTaskCancellationHandler { try await job.value } onCancel: { job.cancel() }
                done(value)
            } catch {
                if !Task.isCancelled { failure = (error as? LocalizedError)?.errorDescription ?? "تعذّرت المعالجة. تأكد من الصلاحيات ومساحة التخزين." }
            }
        }
    }
}

private struct ImportFileRow:View {
    @Binding var item:MonthEngine.ImportFile
    let duplicate:Bool
    let remove:()->Void
    var body:some View {
        VStack(alignment:.leading,spacing:10){
            HStack(spacing:10){
                Image(systemName:item.valid && !duplicate ? "checkmark.circle.fill":"exclamationmark.triangle.fill")
                    .foregroundStyle(item.valid && !duplicate ? Color.green:Color.reviewWarning)
                Text(item.name).fontWeight(.medium).lineLimit(1).truncationMode(.middle).help(item.name)
                Spacer()
                if item.file?.info.kind=="both" {
                    DeskChoice("استيراد", display: item.part=="both" ? "الرواتب والاستقطاعات" : item.part=="salary" ? "الرواتب فقط" : "الاستقطاعات فقط", showTitle: false, selection:$item.part){
                        Text("الرواتب والاستقطاعات").tag("both")
                        Text("الرواتب فقط").tag("salary")
                        Text("الاستقطاعات فقط").tag("deduction")
                    }.labelsHidden().fixedSize()
                }else if let file=item.file {
                    Text(file.title).font(.callout.weight(.semibold)).foregroundStyle(DeskPalette.violet)
                }
                Button(action:remove){Image(systemName:"xmark.circle").foregroundStyle(.secondary)}
                    .buttonStyle(.plain).help("استبعاد من الدفعة").accessibilityLabel("استبعاد "+item.name)
            }
            if let file=item.file,file.needsMonth {
                HStack {
                    DeskChoice("الشهر", display: (1...12).contains(item.number) ? MonthEngine.ImportFile.labels[item.number-1] : "اختر الشهر", selection:$item.number) {
                        Text("اختر الشهر").tag(0)
                        ForEach(1...12,id:\.self){n in Text(MonthEngine.ImportFile.labels[n-1]).tag(n)}
                    }
                    DeskChoice("السنة", selection:$item.year){
                        ForEach(1900...2200,id:\.self){y in Text(String(y)).tag(y)}
                    }.frame(width:155)
                }
                if item.period != file.info.period && item.period>0 {
                    HStack{
                        Text("تم تحديد الفترة يدوياً")
                        if file.info.period>0 {
                            Button("استعادة المقترح"){
                                item.year=file.info.period/100
                                item.number=file.info.period%100
                            }.deskButtons().controlSize(.small)
                        }
                    }.font(.callout)
                }else {
                    Text(file.info.periodHint).font(.callout)
                        .foregroundStyle(item.period==0 || file.info.source=="assumedYear" ? Color.reviewWarning:Color.secondary)
                }
            }else if item.part=="staff" {
                Text("الملاك موحّد لجميع الأشهر. سيُستبدل سجل الملاك كاملاً.").font(.callout).foregroundStyle(.secondary)
            }
            if duplicate {Text("القسم مكرّر في الدفعة. راجع الفترة أو استبعد الملف المكرّر.").foregroundStyle(Color.reviewWarning)}
            if let error=item.error {Text(error).foregroundStyle(.red).textSelection(.enabled)}
        }.padding(13).background(.quaternary,in:RoundedRectangle(cornerRadius:12))
    }
}
