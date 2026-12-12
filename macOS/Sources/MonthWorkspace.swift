import SwiftUI
import UniformTypeIdentifiers

struct MonthWorkspace:View {
    let db:PayrollStore
    let base:LocalRevision?
    let snapshot:PayrollSnapshot?
    let finish:(LocalSession,String,Bool)->Void
    @Environment(\.dismiss) private var dismiss
    @LocalState private var draft = MonthChange()
    @LocalState private var input:URL?
    @LocalState private var existing = ""
    @LocalState private var year = Calendar(identifier:.gregorian).component(.year,from:Date())
    @LocalState private var number = Calendar(identifier:.gregorian).component(.month,from:Date())
    @LocalState private var query = ""
    @LocalState private var kind:PayrollSnapshot.Kind = .salary
    @LocalState private var review:MonthReview?
    @LocalState private var work:Task<Void,Never>?
    @LocalState private var failure:String?
    @LocalState private var matches:[Int] = []
    private let labels = ["كانون الثاني","شباط","آذار","نيسان","أيار","حزيران","تموز","آب","أيلول","تشرين الأول","تشرين الثاني","كانون الأول"]
    private var periods:[String] { snapshot?.months ?? [] }
    @LocalState private var rows:[PayrollSnapshot.Row] = []
    private var isAccess:Bool { ["accdb","mdb"].contains(input?.pathExtension.lowercased() ?? "") }
    private var selectedMonth:String { labels[number-1]+" "+String(year) }
    private var canPreview:Bool {
        switch draft.operation {
        case "import":return input != nil
        case "edit":return rows.indices.contains(draft.index) && !draft.name.isEmpty
        case "remove":return !existing.isEmpty
        default:return true
        }
    }

    var body:some View {
        VStack(alignment:.leading,spacing:14) {
            Label(review == nil ? "إدارة البيانات" : "مراجعة التغييرات",systemImage:"calendar.badge.clock").font(.title2.bold())
            if let work {
                Spacer()
                VStack(spacing:14) {
                    ProgressView()
                    Text(review == nil ? "جارٍ إعداد نسخة للمراجعة وفحص سجلاتها…" : "جارٍ التحقق والحفظ…")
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
                            Button("تأكيد وحفظ") { commit(review) }.buttonStyle(.borderedProminent)
                        }
                    } else {
                        Button("معاينة التغييرات") { prepare() }.keyboardShortcut(.defaultAction).disabled(!canPreview)
                    }
                }
            }
        }.padding(22).frame(width:610,height:540)
        .onAppear { existing = periods.first ?? "" }
        .onDisappear { work?.cancel() }
        .interactiveDismissDisabled(work != nil)
        .onChange(of:draft.operation) { _,_ in reset() }
        .onChange(of:kind) { _,_ in reset() }
        .onChange(of:existing) { _,_ in reset() }
        .onChange(of:query) { _,_ in draft.index = -1 }
        .task(id:[existing,kind.rawValue,query,draft.operation]) { await search() }
    }
    private func reset() { failure = nil; draft.index = -1; query = ""; matches = []; rows = [] }
    private var editor:some View {
        VStack(alignment:.leading,spacing:14) {
            Picker("المهمة",selection:$draft.operation) {
                Text("استيراد ملف").tag("import")
                Text("إضافة شهر").tag("create")
                if !periods.isEmpty {
                    Text("تعديل سجل").tag("edit")
                    Text("حذف شهر").tag("remove")
                }
            }.pickerStyle(.segmented).labelsHidden()
            ScrollView {
                VStack(alignment:.leading,spacing:16) {
                    if draft.operation == "import" {
                        HStack {
                            Button("اختيار ملف…") { pick() }
                            Text(input?.lastPathComponent ?? "Excel · CSV · Access").lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
                        }
                        if isAccess {
                            Label("سيُقرأ جدول الملاك الرئيسي والجداول المرتبطة به.",systemImage:"person.2")
                        } else {
                            Picker("محتوى الملف",selection:$draft.part) {
                                Text("تلقائي").tag("both")
                                Text("الرواتب فقط").tag("salary")
                                Text("الاستقطاعات فقط").tag("deduction")
                            }
                            Text("يتعرّف الاختيار التلقائي على الملاك أو الرواتب والاستقطاعات. الملاك لا يرتبط بشهر.").font(.callout).foregroundStyle(.secondary)
                        }
                    }
                    if draft.operation == "remove" || draft.operation == "edit" {
                        Picker("الشهر",selection:$existing) {
                            if existing.isEmpty { Text("اختر الشهر").tag("") }
                            ForEach(periods,id:\.self) { Text($0).tag($0) }
                        }
                        if draft.operation == "edit" { recordEditor }
                        else { Label("يشمل الحذف رواتب الشهر واستقطاعاته. تبقى المستندات والكشوف المستقلة وقد يبقى الشهر ظاهراً في الأرشيف.",systemImage:"exclamationmark.triangle").foregroundStyle(.orange) }
                    } else if draft.operation == "create" || !isAccess {
                        HStack {
                            Picker("الشهر",selection:$number) {
                                ForEach(1...12,id:\.self) { n in Text(labels[n-1]).tag(n) }
                            }
                            Picker("السنة",selection:$year) {
                                ForEach(1900...2200,id:\.self) { y in Text(String(y)).tag(y) }
                            }.frame(width:160)
                        }
                        if draft.operation == "import" {
                            Text("يُستبدل القسم المستورد للشهر المختار. تُحفظ رواتب آخر ١٢ شهراً وتبقى استقطاعات الأشهر الأقدم.").font(.callout)
                        } else { Text("ينشئ شهراً فارغاً دون تغيير سجلات الأشهر الأخرى.") }
                    }
                    Label("لا تتغير البيانات حتى تؤكد الحفظ.",systemImage:"checkmark.shield").foregroundStyle(.secondary)
                }.frame(maxWidth:.infinity,alignment:.leading).padding(4)
            }
        }
    }
    @ViewBuilder private var recordEditor:some View {
        Picker("القسم",selection:$kind) {
            ForEach(PayrollSnapshot.Kind.allCases,id:\.self) { Text($0.rawValue).tag($0) }
        }.pickerStyle(.segmented)
        TextField("ابحث بالاسم أو الجهة أو رقم الإضبارة",text:$query)
        if draft.index < 0 {
            Text(matches.isEmpty ? "لا توجد سجلات مطابقة" : "اختر السجل المطلوب · يظهر أول ٥٠ تطابقاً").foregroundStyle(.secondary)
            ForEach(matches,id:\.self) { idx in
                if rows.indices.contains(idx) {
                    let row = rows[idx]
                    Button { select(row,idx) } label:{
                        VStack(alignment:.leading) {
                            Text(row.name + " · " + row.rank + " · " + row.place)
                            Text(DeskLine.money(row.amount.map{Decimal($0)})+" · "+row.note).foregroundStyle(.secondary)
                        }.frame(maxWidth:.infinity,alignment:.leading).contentShape(Rectangle())
                    }.buttonStyle(.bordered)
                }
            }
        } else {
            HStack { Text(draft.original).font(.headline); Spacer(); Button("تغيير السجل") { draft.index = -1 } }
            Grid(alignment:.leading,horizontalSpacing:12,verticalSpacing:8) {
                GridRow { Text("الاسم"); TextField("الاسم",text:$draft.name) }
                GridRow { Text("الرتبة"); TextField("الرتبة",text:$draft.rank) }
                GridRow { Text(kind == .salary ? "مكان العمل" : "جهة التنفيذ"); TextField("",text:$draft.place) }
                GridRow { Text(kind == .salary ? "صافي الراتب" : "الاستقطاع"); TextField("المبلغ",text:$draft.amount) }
                if kind == .deduction { GridRow { Text("الملاحظة"); TextField("",text:$draft.note) } }
            }
        }
    }
    private func select(_ row:PayrollSnapshot.Row,_ idx:Int) {
        draft.index = idx; draft.original = row.name; draft.name = row.name
        draft.rank = row.rank; draft.place = row.place; draft.note = row.note
        draft.amount = row.amount.map { NSDecimalNumber(decimal:Decimal($0)).stringValue } ?? ""
    }
    private func search() async {
        guard draft.operation == "edit" else { return }
        if rows.isEmpty {
            let load=Task.detached { [snapshot,existing,kind] in
                try snapshot?.filter(month:existing,kind:kind,query:"") ?? []
            }
            do {
                let values=try await withTaskCancellationHandler {try await load.value} onCancel:{load.cancel()}
                guard !Task.isCancelled else{return}
                rows=values
            } catch {if !Task.isCancelled {failure=error.localizedDescription};return}
        }
        let source = rows, key = PayrollSnapshot.key(query)
        let task = Task.detached {
            var indexes = [Int]()
            for i in source.indices {
                if Task.isCancelled || indexes.count == 50 { break }
                if key.isEmpty || source[i].search.contains(key) { indexes.append(i) }
            }
            return indexes
        }
        let found = await withTaskCancellationHandler { await task.value } onCancel: { task.cancel() }
        if !Task.isCancelled { matches = found }
    }
    private func preview(_ plan:MonthReview)->some View {
        ScrollView {
            VStack(alignment:.leading,spacing:14) {
                Text(plan.change+"   "+plan.month).font(.title3.bold())
                if !plan.dropped.isEmpty {
                    Label("سيُزال سجل الرواتب فقط من "+plan.dropped.joined(separator:"، ")+" للإبقاء على آخر ١٢ شهراً. تبقى الاستقطاعات محفوظة.",systemImage:"exclamationmark.triangle.fill").foregroundStyle(.orange)
                }
                ForEach(plan.details.indices,id:\.self) { i in
                    Text(plan.details[i]).monospacedDigit().frame(maxWidth:.infinity,alignment:.leading).padding(10).background(.quaternary,in:RoundedRectangle(cornerRadius:9))
                }
                if !plan.sample.isEmpty {
                    Text("عينة من السجلات بعد الحفظ").font(.headline)
                    ForEach(plan.sample.indices,id:\.self) { i in Text(plan.sample[i]).textSelection(.enabled) }
                }
                if base != nil { Text("تصبح النسخة الحالية نقطة الرجوع الوحيدة وتُزال النسخة الأقدم.").foregroundStyle(.secondary) }
            }.frame(maxWidth:.infinity,alignment:.leading)
        }
    }
    private func pick() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = MonthEngine.extensions.compactMap { UTType(filenameExtension:$0) }
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK,let url = panel.url { input = url; draft.filename = url.lastPathComponent; draft.part = "both"; failure = nil }
    }
    private func prepare() {
        var request = draft
        request.month = ["edit","remove"].contains(request.operation) ? existing : selectedMonth
        if request.operation == "edit" { request.part = kind == .salary ? "salary":"deduction" }
        let update = request, file = request.operation == "import" ? input:nil, current = base, previous = snapshot, store = db
        perform { try MonthEngine.prepare(update,input:file,base:current,before:previous,store:store) } done: { review = $0 }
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
            defer { work = nil }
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
