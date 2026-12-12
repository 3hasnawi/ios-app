import SwiftUI
import UniformTypeIdentifiers
import PDFKit

@main
struct MahasibiMac: App {
    var body: some Scene {
        Window("محاسبي", id: "payroll") {
            PayrollWindow()
                .environment(\.layoutDirection, .rightToLeft)
                .environment(\.locale, Locale(identifier: "ar_IQ"))
                .frame(minWidth: 870, minHeight: 580)
        }
        .defaultSize(width: 1180, height: 790)
    }
}

private struct PayrollWindow: View {
    @AppStorage("deskTheme") private var theme = 0
    @State private var snapshot: PayrollSnapshot?
    @State private var sourceName = ""
    @State private var choosing = false
    @State private var loading: Task<Void, Never>?
    @State private var failure: String?
    @State private var generation = UUID()

    private var openButton: some View {
        Button { choosing = true } label: {
            Label("فتح نسخة احتياطية", systemImage: "folder")
        }
        .keyboardShortcut("o", modifiers: .command)
        .disabled(loading != nil)
    }

    var body: some View {
        Group {
            if let snapshot {
                PayrollBrowser(snapshot: snapshot).id(generation)
            } else {
                ContentUnavailableView {
                    Label("محاسبي", systemImage: "book.pages")
                } description: {
                    Text("اختر نسخة الرواتب من ويندوز أو الآيفون لمراجعتها للقراءة فقط.")
                } actions: {
                    openButton.buttonStyle(.borderedProminent)
                }
            }
        }
        .preferredColorScheme(theme == 1 ? .light : theme == 2 ? .dark : nil)
        .disabled(loading != nil)
        .overlay {
            if let loading {
                ZStack {
                    Rectangle().fill(.regularMaterial)
                    VStack(spacing: 16) {
                        ProgressView()
                        Text("جارٍ فحص النسخة وتجهيز البحث…")
                        Button("إلغاء") { loading.cancel() }.keyboardShortcut(.cancelAction)
                    }
                }
            }
        }
        .toolbar {
            if snapshot != nil {
                ToolbarItem { openButton }
                ToolbarItem {
                    Button("إغلاق النسخة", systemImage: "xmark.circle") {
                        snapshot = nil
                        sourceName = ""
                    }.disabled(loading != nil)
                }
            }
        }
        .navigationSubtitle(sourceName.isEmpty ? "للقراءة فقط" : sourceName + " · للقراءة فقط")
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.zip]) { result in
            switch result {
            case .success(let url): open(url)
            case .failure: failure = "تعذّر الوصول إلى الملف المحدد."
            }
        }
        .alert("تعذّر فتح النسخة", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
            Button("موافق") { failure = nil }
        } message: { Text(failure ?? "") }
        .onDisappear { loading?.cancel() }
    }

    private func open(_ url: URL) {
        guard loading == nil else { return }
        loading = Task { @MainActor in
            defer { loading = nil }
            let reader = Task.detached(priority: .utility) { try PayrollSnapshot.open(url) }
            do {
                let candidate = try await withTaskCancellationHandler {
                    try await reader.value
                } onCancel: { reader.cancel() }
                try Task.checkCancellation()
                snapshot = candidate
                sourceName = url.lastPathComponent
                generation = UUID()
            } catch {
                if !Task.isCancelled {
                    failure = (error as? LocalizedError)?.errorDescription ?? "تحقق من أن الملف نسخة رواتب مكتملة."
                }
            }
        }
    }
}

private extension Desk {
    var color: Color {
        switch self {
        case .contracts,.funding,.bank,.tax,.zero: .teal
        case .health,.audit,.refunds: .pink
        case .deduction,.history,.individual,.agencies,.grouped,.trust: .indigo
        case .food,.archive,.fund: .orange
        case .custom,.leave,.csv,.variance: .purple
        default: .blue
        }
    }
    var scope: String {
        switch self {
        case .individual: "ابحث باسم المنتسب عبر الأشهر"
        case .history: "جميع أشهر النسخة"
        case .audit: "فحص أولي للاسم والصافي المفقود أو غير الموجب"
        case .funding,.variance: "وفق المصروفات المعتمدة المحفوظة"
        case .contracts: "تسويات الضمان المحفوظة في النسخة"
        case .command,.health,.food,.fund: "بنود الرواتب المتاحة غير الصفرية"
        case .grouped,.deferred,.transfers: "سجل الاعتمادات المحفوظة"
        default: global ? "على مستوى النسخة" : "حسب الشهر المحدد"
        }
    }
}

private struct BadgeIcon: View {
    let page: Desk
    var body: some View {
        Image(systemName:page.icon).font(.system(size:19,weight:.medium))
            .foregroundStyle(page.color).frame(width:42,height:42)
            .background(page.color.opacity(0.13),in:RoundedRectangle(cornerRadius:12,style:.continuous))
            .accessibilityHidden(true)
    }
}

private struct PayrollBrowser: View {
    let snapshot: PayrollSnapshot
    @AppStorage("deskTheme") private var theme = 0
    @AppStorage("deskDense") private var dense = false
    @AppStorage("deskPins") private var pinned = Desk.defaults.map(\.rawValue).joined(separator:",")
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var month: String
    @State private var compare: String
    @State private var page: Desk = .home
    @State private var query = ""
    @State private var selection: Int?
    @State private var rows: [DeskLine] = []
    @State private var loaded: Request?
    @State private var preview: PreviewRequest?
    private struct Request: Equatable { let page:Desk, month:String, compare:String, query:String }
    private var request: Request { Request(page:page,month:month,compare:compare,query:query) }
    private var pins: [Desk] { pinned.split(separator:",").compactMap { Desk(rawValue:String($0)) } }
    private var background: Color { scheme == .dark ? Color(red:0.084,green:0.097,blue:0.11) : Color(red:0.945,green:0.953,blue:0.962) }
    private var surface: Color { scheme == .dark ? Color(red:0.128,green:0.145,blue:0.16) : Color(white:0.986) }
    private var selected: DeskLine? {
        guard let selection, rows.indices.contains(selection), loaded == request else { return nil }
        return rows[selection]
    }
    init(snapshot: PayrollSnapshot) {
        self.snapshot = snapshot
        let latest = snapshot.months.first { snapshot.stats[.salary]?[$0] != nil || snapshot.stats[.deduction]?[$0] != nil } ?? snapshot.months.first ?? ""
        _month = State(initialValue:latest)
        _compare = State(initialValue:snapshot.months.first { $0 != latest } ?? "")
    }

    private func navigate(_ dest:Desk) {
        selection = nil
        query = ""
        page = dest
    }
    private func pin(_ dest:Desk) {
        let list = pins.contains(dest) ? pins.filter { $0 != dest } : pins+[dest]
        pinned = list.map(\.rawValue).joined(separator:",")
    }
    private func links(_ pages:[Desk]) -> some View {
        ForEach(pages) { item in
            Label(item.title,systemImage:item.icon).tag(item).padding(.vertical,4)
        }
    }
    private var sidebar: some View {
        List(selection:Binding<Desk?>(get:{ page },set:{ if let p = $0 { navigate(p) } })) {
            Section("مساحة العمل") { links([.home,.salary,.deduction,.directory]) }
            Section("المعاملات") { links([.transfers,.bank,.contracts]) }
            Section("السجلات") { links([.archive,.people,.accounts]) }
            let more = pins.filter { ![Desk.bank,.transfers,.contracts].contains($0) }
            if !more.isEmpty { Section("المثبّتة") { links(more) } }
            Section { links([.settings]) }
        }
        .listStyle(.sidebar)
        .navigationSplitViewColumnWidth(min:184,ideal:212,max:258)
        .navigationTitle("محاسبي")
        .safeAreaInset(edge:.bottom) {
            Label("للقراءة فقط",systemImage:"lock.fill").font(.caption).foregroundStyle(.secondary).padding()
        }
    }
    var body: some View {
        NavigationSplitView {
            sidebar
        } detail: {
            VStack(spacing:0) {
                if !snapshot.extra.warnings.isEmpty {
                    DisclosureGroup("بعض السجلات غير مكتملة") {
                        ForEach(snapshot.extra.warnings.sorted(),id:\.self) { Text($0).font(.caption) }
                    }.padding(10).background(Color.orange.opacity(0.13))
                }
                Group {
                    if page == .home { home }
                    else if page == .directory { directory }
                    else if page == .settings { settings }
                    else { report }
                }
                .frame(maxWidth:.infinity,maxHeight:.infinity)
                .id(page).transition(.scale(scale:0.985).combined(with:.opacity))
            }
            .animation(reduceMotion ? nil : .easeOut(duration:0.16),value:page)
            .background(background)
            .navigationTitle(page.title)
            .toolbar {
                ToolbarItemGroup {
                    if !page.global {
                        Picker("الشهر",selection:$month) {
                            ForEach(snapshot.months,id:\.self) { Text($0).tag($0) }
                        }.labelsHidden().fixedSize().accessibilityLabel("شهر العمل")
                    }
                    if page != .home {
                        Button { navigate(.home) } label: { Image(systemName:"house") }
                            .help("مكتب الشهر").keyboardShortcut("1")
                    }
                    Button { navigate(.directory) } label: { Image(systemName:"square.grid.2x2") }
                        .help("دليل الكشوف").keyboardShortcut("2")
                    Button { navigate(.settings) } label: { Image(systemName:"gearshape") }
                        .help("الإعدادات").keyboardShortcut(",")
                }
            }
        }
        .onChange(of:month) { _,value in
            if value == compare { compare = snapshot.months.first { $0 != value } ?? "" }
        }
        .task(id:request) { await reload(request) }
        .sheet(item:$preview) { PDFSheet(request:$0) }
    }

    private func reload(_ req:Request) async {
        selection = nil
        if [.home,.directory,.settings].contains(req.page) { rows = []; loaded = nil; return }
        if !req.query.isEmpty { try? await Task.sleep(for:.milliseconds(170)) }
        guard !Task.isCancelled else { return }
        let job = Task.detached(priority:.userInitiated) { [snapshot] in
            try snapshot.report(req.page,month:req.month,compare:req.compare,query:req.query)
        }
        let result = await withTaskCancellationHandler { try? await job.value } onCancel: { job.cancel() }
        guard !Task.isCancelled, let result, req == request else { return }
        rows = result
        loaded = req
    }

    private func metric(_ label:String, _ text:String, hero:Bool = false) -> some View {
        VStack(alignment:.leading,spacing:7) {
            Text(label).foregroundStyle(.secondary).font(.callout)
            Text(text).font(.system(size:hero ? 30 : 19,weight:.semibold,design:.rounded))
                .monospacedDigit().lineLimit(1).minimumScaleFactor(0.55).textSelection(.enabled)
        }.frame(maxWidth:.infinity,alignment:.leading)
    }
    private var home: some View {
        let salary = snapshot.stats[.salary]?[month], cuts = snapshot.stats[.deduction]?[month]
        return ScrollView {
            VStack(alignment:.leading,spacing:20) {
                HStack {
                    Text(month).font(.largeTitle.bold())
                    Spacer()
                    Button("كل الكشوف") { navigate(.directory) }.buttonStyle(.link)
                }
                VStack(alignment:.leading,spacing:18) {
                    HStack(spacing:16) {
                        metric("صافي الرواتب",salary?.amount ?? "—",hero:true)
                        Divider()
                        metric("مجموع الاستقطاعات",cuts?.amount ?? "—")
                        metric("جهات التنفيذ",String(snapshot.extra.agencyCounts[month] ?? 0))
                    }
                    Divider()
                    HStack(spacing:20) {
                        Button { navigate(.salary) } label: { Label("الرواتب  \(salary?.count ?? 0)",systemImage:"person.2.fill") }
                        Button { navigate(.deduction) } label: { Label("القيود  \(cuts?.count ?? 0)",systemImage:"list.bullet.rectangle") }
                        Spacer()
                        if (salary?.missing ?? 0)+(cuts?.missing ?? 0) > 0 { Text("توجد مبالغ ناقصة").font(.caption) }
                    }.buttonStyle(.plain)
                }
                .padding(23)
                .background(LinearGradient(colors:[.teal.opacity(0.19),.blue.opacity(0.09)],startPoint:.topTrailing,endPoint:.bottomLeading),in:RoundedRectangle(cornerRadius:20))
                if !pins.isEmpty { Text("الكشوف المثبّتة").font(.title3.bold()); tiles(pins) }
                Text("أشهر قريبة").font(.title3.bold())
                VStack(spacing:0) {
                    ForEach(Array(snapshot.months.filter { $0 != month }.prefix(4)),id:\.self) { m in
                        Button { month = m } label: {
                            HStack {
                                Label(m,systemImage:"calendar").frame(maxWidth:.infinity,alignment:.leading)
                                Text("صافي الرواتب").foregroundStyle(.secondary)
                                Text(snapshot.stats[.salary]?[m]?.amount ?? "—").monospacedDigit().frame(minWidth:120,alignment:.trailing)
                                Image(systemName:"chevron.forward").foregroundStyle(.tertiary)
                            }.padding(14).contentShape(Rectangle())
                        }.buttonStyle(.plain)
                        if m != snapshot.months.last { Divider() }
                    }
                }.background(surface,in:RoundedRectangle(cornerRadius:14))
            }.padding(24)
        }
    }
    private func tiles(_ pages:[Desk]) -> some View {
        LazyVGrid(columns:[GridItem(.adaptive(minimum:252),spacing:12)],spacing:12) {
            ForEach(pages) { item in
                HStack(spacing:4) {
                    Button { navigate(item) } label: {
                        HStack(spacing:12) {
                            BadgeIcon(page:item)
                            VStack(alignment:.leading,spacing:4) {
                                Text(item.title).font(.headline)
                                Text(item.global ? "كل السجلات" : month).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                        }.contentShape(Rectangle()).padding(.vertical,15)
                    }.buttonStyle(.plain)
                    Button { pin(item) } label: {
                        Image(systemName:pins.contains(item) ? "pin.fill" : "pin")
                            .foregroundStyle(pins.contains(item) ? Color.accentColor : Color.secondary)
                            .frame(width:26,height:30)
                    }.buttonStyle(.borderless).help(pins.contains(item) ? "إلغاء التثبيت" : "تثبيت في الرئيسية")
                }.padding(.horizontal,14).background(surface,in:RoundedRectangle(cornerRadius:15))
            }
        }
    }
    private var directory: some View {
        let items = Desk.reports.filter { query.isEmpty || PayrollSnapshot.key($0.title).contains(PayrollSnapshot.key(query)) }
        return ScrollView {
            VStack(alignment:.leading,spacing:16) {
                Text("الكشوف والتقارير").font(.title.bold())
                if items.isEmpty { ContentUnavailableView.search(text:query) } else { tiles(items) }
            }.padding(24)
        }.searchable(text:$query,prompt:"بحث في الكشوف")
    }
    private var settings: some View {
        Form {
            Section("المظهر") {
                Picker("ألوان التطبيق",selection:$theme) {
                    Text("تلقائي").tag(0); Text("فاتح").tag(1); Text("داكن").tag(2)
                }.pickerStyle(.segmented)
                Toggle("صفوف متقاربة في الجداول",isOn:$dense)
                Button("استعادة الكشوف المثبّتة الافتراضية") { pinned = Desk.defaults.map(\.rawValue).joined(separator:",") }
            }
            Section("النسخة المفتوحة") {
                LabeledContent("الأشهر",value:String(snapshot.months.count))
                LabeledContent("سجلات الرواتب",value:String(snapshot.stats[.salary]?.values.reduce(0) { $0+$1.count } ?? 0))
                LabeledContent("قيود الاستقطاع",value:String(snapshot.stats[.deduction]?.values.reduce(0) { $0+$1.count } ?? 0))
                Label("بيانات الجلسة للقراءة فقط. لا تتغير النسخة الأصلية.",systemImage:"lock")
            }
        }.formStyle(.grouped)
    }
    private var report: some View {
        let tabs = Desk.transferPages.contains(page) ? Desk.transferPages : Desk.deductionPages.contains(page) ? Desk.deductionPages : []
        return VStack(alignment:.leading,spacing:12) {
            if !tabs.isEmpty {
                Picker("عرض",selection:Binding(get:{page},set:navigate)) {
                    ForEach(tabs) { p in Text(p == .transfers ? "الدفعة الشاملة" : p.title).tag(p) }
                }.pickerStyle(.segmented).labelsHidden()
            }
            HStack {
                BadgeIcon(page:page)
                VStack(alignment:.leading) {
                    Text(page.title).font(.title3.bold())
                    Text(page.scope).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if page == .variance && snapshot.months.count > 1 {
                    Picker("مقارنة مع",selection:$compare) {
                        ForEach(snapshot.months.filter { $0 != month },id:\.self) { Text($0).tag($0) }
                    }.fixedSize()
                }
                if loaded == request { Text("السجلات  \(rows.count)").monospacedDigit().foregroundStyle(.secondary) }
            }
            if loaded != request { ProgressView().frame(maxWidth:.infinity,maxHeight:.infinity) }
            else if rows.isEmpty {
                ContentUnavailableView(page == .individual && query.isEmpty ? "اكتب اسم المنتسب للبحث" : "لا توجد سجلات مطابقة",systemImage:page.icon,description:Text(page.scope))
            } else {
                ledger
                if let selected { inspector(selected) }
            }
        }.padding(18).searchable(text:$query,placement:.toolbar,prompt:"البحث في السجلات")
    }
    private var ledger: some View {
        let titles = page.columns + Array(repeating:"",count:4)
        return Table(rows,selection:$selection) {
            TableColumn(titles[0]) { row in
                HStack {
                    if row.pdf != nil { Image(systemName:"doc.richtext").foregroundStyle(.red) }
                    Text(row.first.orDash)
                }
            }.width(min:135,ideal:210)
            TableColumn(titles[1],value:\.second).width(min:80,ideal:120)
            TableColumn(titles[2],value:\.third).width(min:100,ideal:180)
            TableColumn(titles[3]) { row in
                Text(row.last.orDash).monospacedDigit().frame(maxWidth:.infinity,alignment:.trailing)
            }.width(min:115,ideal:160)
        }
        .environment(\.defaultMinListRowHeight,dense ? 24 : 34)
        .tableStyle(.inset(alternatesRowBackgrounds:true))
        .clipShape(RoundedRectangle(cornerRadius:12))
    }
    private func inspector(_ line:DeskLine) -> some View {
        VStack(alignment:.leading,spacing:8) {
            HStack {
                Text(line.first).font(.headline)
                Spacer()
                if let pdf = line.pdf {
                    Button("معاينة الكتاب") { preview = PreviewRequest(pdf:pdf,title:line.first) }.keyboardShortcut(.defaultAction)
                }
            }
            Text([line.second,line.third,line.last,line.note].filter { !$0.isEmpty }.joined(separator:"   ·   "))
                .lineLimit(4).foregroundStyle(.secondary)
        }.textSelection(.enabled).padding(15).background(surface,in:RoundedRectangle(cornerRadius:14))
    }
}

private struct PreviewRequest: Identifiable {
    let id = UUID()
    let pdf: DeskPDF
    let title:String
}
private struct PDFSheet: View {
    @Environment(\.dismiss) private var dismiss
    let request: PreviewRequest
    @State private var document: PDFDocument?
    @State private var failed = false
    var body: some View {
        VStack {
            HStack {
                Text(request.title).font(.headline)
                Spacer()
                Button("إغلاق") { dismiss() }.keyboardShortcut(.cancelAction)
            }.padding()
            if let document { DocumentView(document:document) }
            else if failed { ContentUnavailableView("تعذّرت قراءة الكتاب",systemImage:"doc.badge.ellipsis") }
            else { ProgressView().frame(maxWidth:.infinity,maxHeight:.infinity) }
        }.frame(minWidth:560,idealWidth:760,minHeight:440,idealHeight:680)
        .task {
            let job = Task.detached(priority:.userInitiated) { [pdf = request.pdf] in try pdf.read() }
            let data = await withTaskCancellationHandler { try? await job.value } onCancel: { job.cancel() }
            guard !Task.isCancelled else { return }
            if let data, let doc = PDFDocument(data:data), doc.pageCount > 0 { document = doc }
            else { failed = true }
        }
    }
}
private struct DocumentView: NSViewRepresentable {
    let document: PDFDocument
    func makeNSView(context:Context) -> PDFView {
        let view = PDFView()
        view.document = document
        view.autoScales = true
        return view
    }
    func updateNSView(_ view:PDFView, context:Context) {}
}
