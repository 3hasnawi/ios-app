import SwiftUI
import UniformTypeIdentifiers
import PDFKit

@main
struct MahasibiMac: App {
    @NSApplicationDelegateAdaptor(PayrollAppDelegate.self) private var delegate
    var body:some Scene {
        Settings { EmptyView() }
            .commands {
                CommandGroup(replacing:.appSettings) {}
                CommandGroup(after:.newItem) {
                    Button("إغلاق النافذة") { NSApp.keyWindow?.performClose(nil) }
                        .keyboardShortcut("w")
                }
            }
    }
}

// AppKit normally mirrors the title bar with the system language, independently
// of SwiftUI's layout direction. Keep the standard controls and their behavior.
private final class PayrollFrame:NSWindow {
    override var windowTitlebarLayoutDirection:NSUserInterfaceLayoutDirection { .leftToRight }
}

@MainActor private final class PayrollAppDelegate:NSObject,NSApplicationDelegate {
    private var window:PayrollFrame?
    func applicationDidFinishLaunching(_ notification:Notification) {
        let screen=NSScreen.main?.visibleFrame.size ?? NSSize(width:1280,height:850)
        let size=NSSize(width:min(1440,screen.width*0.96),height:min(1000,screen.height*0.95))
        let frame=PayrollFrame(contentRect:NSRect(origin:.zero,size:size),
            styleMask:[.titled,.closable,.miniaturizable,.resizable],backing:.buffered,defer:false)
        frame.isReleasedWhenClosed=false
        frame.title="محاسبي"
        let root=PayrollWindow()
            .environment(\.layoutDirection,.rightToLeft)
            .environment(\.locale,Locale(identifier:"ar_IQ"))
            .frame(minWidth:870,minHeight:580)
        frame.contentViewController=NSHostingController(rootView:root)
        frame.contentMinSize=NSSize(width:870,height:580)
        frame.setContentSize(size)
        frame.center()
        frame.setFrameAutosaveName("MahasibiPayroll")
        window=frame
        frame.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }
    func applicationShouldHandleReopen(_ sender:NSApplication,hasVisibleWindows flag:Bool)->Bool {
        if !flag {window?.makeKeyAndOrderFront(nil)}
        return true
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender:NSApplication)->Bool {true}
}

private struct SidebarControl:NSViewRepresentable {
    let collapsed:Bool
    let toggle:()->Void
    func makeNSView(context:Context)->Anchor {Anchor()}
    func updateNSView(_ view:Anchor,context:Context){
        view.toggle=toggle
        let label=collapsed ? "إظهار الشريط الجانبي":"إخفاء الشريط الجانبي"
        view.button.toolTip=label
        view.button.setAccessibilityLabel(label)
    }
    static func dismantleNSView(_ view:Anchor,coordinator:()){view.detach()}

    final class Anchor:NSView {
        var toggle:(()->Void)?
        let button=NSButton()
        private let accessory=NSTitlebarAccessoryViewController()
        private weak var owner:NSWindow?
        override init(frame:NSRect){
            super.init(frame:frame)
            let holder=NSView(frame:NSRect(x:0,y:0,width:52,height:30))
            button.image=NSImage(systemSymbolName:"sidebar.right",accessibilityDescription:nil)
            button.imagePosition = .imageOnly
            button.bezelStyle = .accessoryBarAction
            button.isBordered=false
            button.frame=NSRect(x:6,y:1,width:34,height:28)
            button.autoresizingMask=[.minYMargin,.maxYMargin]
            button.target=self
            button.action=#selector(pressed)
            button.keyEquivalent="s"
            button.keyEquivalentModifierMask=[.command,.control]
            holder.addSubview(button)
            accessory.view=holder
            accessory.layoutAttribute = .right
        }
        required init?(coder:NSCoder){nil}
        @objc private func pressed(){toggle?()}
        override func viewDidMoveToWindow(){
            super.viewDidMoveToWindow()
            guard window !== owner else{return}
            detach()
            guard let window else{return}
            window.addTitlebarAccessoryViewController(accessory)
            owner=window
        }
        func detach(){
            if let owner,let index=owner.titlebarAccessoryViewControllers.firstIndex(where:{$0 === accessory}){
                owner.removeTitlebarAccessoryViewController(at:index)
            }
            owner=nil
        }
    }
}

struct TransferPanel: View {
    let reading: DriveMeter.Reading
    var wifiSend:Bool? = nil
    private var heading:String {
        if let wifiSend { return wifiSend ? "إرسال النسخة عبر الواي فاي" : "استلام النسخة عبر الواي فاي" }
        return reading.checked == nil ? "تنزيل النسخة من OneDrive" : "اكتمل التنزيل"
    }
    private func bytes(_ count:Int64) -> String {
        let units = ["بايت","ك.ب","م.ب","غ.ب","ت.ب"]
        var value = Double(count), unit = 0
        while value >= 1000 && unit < units.count-1 { value /= 1000; unit += 1 }
        return value.formatted(.number.precision(.fractionLength(0...(unit == 0 ? 0 : 2))).locale(Locale(identifier:"en_US"))) + " " + units[unit]
    }
    var body: some View {
        VStack(alignment:.leading,spacing:14) {
            HStack {
                Label(heading,systemImage:wifiSend != nil ? "wifi" : reading.checked == nil ? "icloud.and.arrow.down" : "checkmark.circle.fill")
                    .font(.headline)
                Spacer()
                Text(String(reading.percent)+"٪").font(.title2.bold()).foregroundStyle(.teal)
            }
            ProgressView(value:Double(reading.received),total:Double(reading.total))
                .progressViewStyle(.linear).tint(.teal).accessibilityLabel("نسبة النقل")
            HStack {
                Text((wifiSend == nil ? "تم تنزيل " : "تم نقل ")+bytes(reading.received)+" من "+bytes(reading.total))
                Spacer()
                Text("المتبقي "+bytes(reading.remaining)).foregroundStyle(.secondary)
            }
            if let checked = reading.checked {
                Divider()
                ProgressView("جارٍ التحقق من بصمة الملف…",value:Double(checked),total:Double(reading.total))
                    .progressViewStyle(.linear)
            }
        }.monospacedDigit().frame(width:430).padding(22)
        .background(.background,in:RoundedRectangle(cornerRadius:18))
    }
}

private struct PayrollWindow: View {
    @AppStorage("deskTheme") private var theme = 0
    @LocalState private var snapshot: PayrollSnapshot?
    @LocalState private var sourceName = ""
    @LocalState private var choosing = false
    @LocalState private var loading: Task<Void, Never>?
    @LocalState private var failure: String?
    @LocalState private var generation = UUID()

    @LocalState private var driveList: DriveList?
    @LocalState private var signIn: MacSignIn?
    @LocalState private var history = LocalHistory()
    @LocalState private var started = false
    @LocalState private var demoMode = false
    @LocalState private var pending: (() -> Void)?
    @LocalState private var rollback = false
    @LocalState private var notice:String?
    private let store = PayrollStore.standard
    @LocalState private var activity = ""
    @LocalState private var meter: DriveMeter?
    @LocalState private var setup = false
    @LocalState private var outgoing:LocalRevision?
    @LocalState private var wifi:WiFiSession?
    @LocalState private var received:ReceivedBackup?
    @LocalState private var managing = false
    @LocalState private var targetMonth = ""
    @LocalState private var targetBooks:Bool?
    @LocalState private var contractTarget:Desk?
    private func contractSaved(_ session:LocalSession,_ label:String,_ dest:Desk){
        apply(session)
        targetMonth=label
        contractTarget=dest
    }
    @LocalState private var showStaff = false
    private var manageButton:some View {
        Button { if history.current != nil && snapshot == nil { resume(manage:true) } else { managing = true } } label: {
            Label("إدارة البيانات",systemImage:"calendar.badge.plus")
        }.keyboardShortcut("i",modifiers:.command)
    }
    private var wifiMenu:some View {
        Menu {
            Button("استلام نسخة…") { outgoing = nil; setup = true }
            Button("إرسال النسخة المحفوظة…") { outgoing = history.current; setup = true }
                .disabled(history.current == nil || demoMode)
        } label: { Label("الواي فاي",systemImage:"wifi") }
        .fixedSize()
    }
    private var cloudButton: some View {
        Button(action:cloud) { Label("فتح من OneDrive",systemImage:"icloud.and.arrow.down") }
            .keyboardShortcut("o",modifiers:[.shift,.command])
            .disabled(loading != nil)
    }
    private var openButton: some View {
        Button { choosing = true } label: {
            Label("فتح ملف ZIP", systemImage: "folder")
        }
        .keyboardShortcut("o", modifiers: .command)
        .disabled(loading != nil)
    }

    var body: some View {
        Group {
            if let snapshot {
                VStack(spacing:0) {
                    PayrollBrowser(snapshot:snapshot,revision:demoMode ? nil : history.current,preferred:targetMonth,staff:showStaff,books:targetBooks,contractTarget:contractTarget,contractSaved:contractSaved) { next,month,builtin in
                        apply(next)
                        targetMonth=month
                        targetBooks=builtin
                    }.id(generation).frame(maxWidth:.infinity,maxHeight:.infinity)
                    fileBar
                }
            } else {
                VStack(spacing:20) {
                    Image(systemName:"books.vertical.fill").font(.system(size:46,weight:.medium))
                        .foregroundStyle(.teal.gradient)
                    Text("محاسبي").font(.system(size:34,weight:.bold))
                    Text("تُحفظ النسخة على الماك وتُفتح تلقائياً عند التشغيل").font(.title3).foregroundStyle(.secondary)
                    if let current = history.current {
                        Button("فتح النسخة المحفوظة · " + current.label) { resume() }
                        storageMenu
                    }
                    HStack(spacing:14) {
                        manageButton
                        cloudButton.buttonStyle(.borderedProminent)
                        openButton
                        wifiMenu
                    }.controlSize(.large)
                    VStack(alignment:.leading,spacing:10) {
                        Label("استخدم حساب Microsoft الشخصي نفسه الذي رفعت منه النسخة.",systemImage:"person.crop.circle")
                        Label("قد تطلب Microsoft إذن القراءة والكتابة لمجلد التطبيق. هذه النسخة تقرأ فقط.",systemImage:"lock")
                        Label("يمكنك أيضاً اختيار ملف ZIP من التنزيلات أو من مجلد OneDrive.",systemImage:"folder")
                    }.font(.callout).foregroundStyle(.secondary).padding(20)
                    .background(.quaternary.opacity(0.45),in:RoundedRectangle(cornerRadius:16))
                    if history.current==nil && started {
                        HStack {
                            FinanceButton(page:.accounts,month:"",revision:nil,saved:contractSaved)
                            FinanceButton(page:.csv,month:"",revision:nil,saved:contractSaved)
                        }
                        ContractImportButton(revision:nil){next,label in contractSaved(next,label,.contracts)}
                    }
                    if let demo = Bundle.main.url(forResource:"valid",withExtension:"zip") {
                        Button("تجربة بيانات وهمية") { preview(demo) }.buttonStyle(.link)
                    }
                }.padding(32).frame(maxWidth:.infinity,maxHeight:.infinity)
            }
        }
        .preferredColorScheme(theme == 1 ? .light : theme == 2 ? .dark : nil)
        .disabled(loading != nil)
        .overlay {
            if let loading {
                ZStack {
                    Rectangle().fill(.regularMaterial)
                    VStack(spacing: 16) {
                        if let wifi {
                            WiFiProgress(session:wifi)
                        } else if let meter {
                            TimelineView(.periodic(from:.now,by:0.15)) { _ in
                                TransferPanel(reading:meter.reading)
                            }
                        } else {
                            ProgressView()
                            Text(activity)
                        }
                        Button("إلغاء") { loading.cancel(); wifi?.cancel(); signIn?.cancel() }.keyboardShortcut(.cancelAction)
                    }
                }
            }
        }
        .navigationSubtitle(demoMode ? "بيانات تجريبية مؤقتة" : snapshot == nil ? "محاسبي" : "محفوظة على الماك")
        .onAppear { if !started { started = true; resume() } }
        .alert("استيراد نسخة جديدة؟",isPresented:Binding(get:{ pending != nil },set:{ if !$0 { pending = nil } }),presenting:pending) { action in
            Button("استيراد") { action() }
            Button("إلغاء",role:.cancel) {}
        } message: { _ in Text("تُحفظ النسخة الحالية للرجوع إليها، وتُزال النسخة الأقدم بعد نجاح الاستيراد. تبقى الملفات الأصلية كما هي.") }
        .alert("الرجوع إلى النسخة السابقة؟",isPresented:$rollback) {
            Button("استعادة") { restore() }
            Button("إلغاء",role:.cancel) {}
        } message: { Text("ستصبح النسخة الحالية متاحة للرجوع إليها من قائمة البيانات.") }
        .alert("البيانات المحلية",isPresented:Binding(get:{notice != nil},set:{ if !$0 { notice = nil } })) {
            Button("موافق") { notice = nil }
        } message: { Text(notice ?? "") }
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.zip]) { result in
            switch result {
            case .success(let url): confirm { run("جارٍ الاستيراد…") { try await install(url,name:url.lastPathComponent) } }
            case .failure: failure = "تعذّر الوصول إلى الملف المحدد."
            }
        }
        .sheet(isPresented:$managing) {
            MonthWorkspace(db:store,base:history.current,snapshot:demoMode ? nil : snapshot) { session,month,staff in
                apply(session)
                targetMonth = month
                showStaff = staff
            }
        }
        .sheet(isPresented:$setup) {
            WiFiSetup(source:outgoing) { host,address in
                transfer(host:host,address:address,source:outgoing)
            }
        }
        .alert("استيراد النسخة المستلمة؟",isPresented:Binding(get:{ received != nil },set:{ if !$0 { received = nil } }),presenting:received) { item in
            Button("استيراد") {
                run("جارٍ حفظ النسخة المستلمة…") {
                    defer { withExtendedLifetime(item) {} }
                    try await install(item.copy.url,name:"الواي فاي · " + String(item.summary.prefix(while:{ $0 != "\n" })))
                }
            }
            Button("إلغاء",role:.cancel) {}
        } message: { item in
            Text(item.summary + (history.current == nil ? "" : "\nستصبح النسخة الحالية نقطة الرجوع، وتُزال النسخة الأقدم بعد نجاح الاستيراد."))
        }
        .sheet(item:$driveList) { list in
            VStack(alignment:.leading,spacing:16) {
                Label("نسخ OneDrive",systemImage:"icloud").font(.title2.bold())
                Text("اختر نسخة لفتحها للقراءة فقط. لن تُستبدل بيانات الحساب.").foregroundStyle(.secondary)
                ForEach(list.points.indices,id:\.self) { index in
                    let point = list.points[index]
                    Button {
                        driveList = nil
                        confirm { fetch(list,point) }
                    } label: {
                        HStack(spacing:14) {
                            Image(systemName:"doc.zipper").font(.title2).foregroundStyle(.tint)
                            VStack(alignment:.leading,spacing:6) {
                                Text(index == 0 ? "أحدث نسخة" : "النسخة السابقة").font(.headline)
                                Text(point.label).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Image(systemName:"arrow.down.circle").font(.title2)
                        }.padding(12).contentShape(Rectangle())
                    }.buttonStyle(.bordered)
                }
                if list.points.count == 1 && !list.points[0].previous.isEmpty {
                    Text("تعذّر التحقق من النسخة السابقة.").foregroundStyle(.orange)
                }
                Button("إلغاء") { driveList = nil }.keyboardShortcut(.cancelAction)
            }.padding(26).frame(width:470)
        }
        .alert("تعذّر إكمال العملية", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
            Button("موافق") { failure = nil }
        } message: { Text(failure ?? "") }
        .onReceive(NotificationCenter.default.publisher(for:NSApplication.willTerminateNotification)){_ in ReportSession.shared.closeIfIdle()}
        .onDisappear { loading?.cancel(); wifi?.cancel(); received = nil; signIn?.cancel(); started = false; snapshot = nil; driveList = nil }
    }

    private var fileBar: some View {
                VStack(spacing:0) {
                    Divider()
                    HStack(spacing:12) {
                        Label(sourceName,systemImage:"lock.fill").lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
                        Spacer(minLength:8)
                        if !demoMode || history.current == nil { manageButton.fixedSize() }
                        if !demoMode { storageMenu.fixedSize() }
                        wifiMenu
                        cloudButton.fixedSize()
                        openButton.fixedSize()
                        Button("إغلاق النسخة") {
                            snapshot = nil
                            demoMode = false
                            sourceName = ""
                        }.fixedSize().disabled(loading != nil)
                    }.controlSize(.small).padding(.horizontal,16).padding(.vertical,7)
                }.background(.bar)
    }

    private func run(_ message:String,_ operation:@escaping @MainActor () async throws -> Void) {
        guard loading == nil else { return }
        activity = message
        loading = Task { @MainActor in
            defer { loading = nil; signIn = nil; meter = nil }
            do { try await operation() }
            catch {
                guard !Task.isCancelled, !(error is CancellationError) else { return }
                if let auth = error as? OneDriveAuthorizationReplyError { failure = auth.message }
                else if error is URLError { failure = "تعذّر الاتصال. تحقق من الإنترنت وأعد المحاولة، أو افتح ملف ZIP محلياً." }
                else { failure = (error as? LocalizedError)?.errorDescription ?? "تحقق من اكتمال ملف ZIP ومن توفر مساحة على الجهاز." }
            }
        }
    }

    private func transfer(host:Bool,address:String,source:LocalRevision?) {
        let db = store
        run("جارٍ تجهيز النسخة…") {
            let copy = try TemporaryBackup()
            defer { withExtendedLifetime(copy) {} }
            if let source { try await background { try db.export(source,to:copy.url) } }
            try Task.checkCancellation()
            let session = WiFiSession(send:source != nil)
            wifi = session
            defer { wifi = nil }
            try await withTaskCancellationHandler {
                try await background { try session.transfer(host:host,address:address,file:copy.url) }
            } onCancel: { session.cancel() }
            wifi = nil
            try Task.checkCancellation()
            if source != nil {
                notice = "استلم الجهاز الآخر الملف وتحقّق من بصمته. أكمل الاستيراد على ذلك الجهاز."
            } else {
                activity = "جارٍ فحص النسخة المستلمة ومرفقاتها…"
                let verified = try await background { try ReceivedBackup.verified(copy) }
                try Task.checkCancellation()
                received = verified
            }
        }
    }

    private func cloud() {
        run("بانتظار تسجيل الدخول إلى Microsoft…") {
            guard let window = NSApp.keyWindow ?? NSApp.mainWindow else { throw DriveIssue("اختر نافذة محاسبي وأعد المحاولة.") }
            let auth = MacSignIn(window:window)
            signIn = auth
            let token = try await auth.login()
            signIn = nil
            activity = "جارٍ التحقق من قائمة النسخ…"
            let list = try await DriveClient(token:token).history()
            try Task.checkCancellation()
            driveList = list
        }
    }
    private func fetch(_ list:DriveList,_ point:DrivePoint) {
        run("جارٍ تنزيل النسخة…") {
            let progress = DriveMeter(total:point.size)
            meter = progress
            let copy = try await list.client.download(point,root:list.root,meter:progress)
            meter = nil
            defer { withExtendedLifetime(copy) {} }
            try await install(copy.url,name:"OneDrive · "+point.label)
        }
    }
    private var storageMenu:some View {
        Menu("النسخ") {
            if let current = history.current {
                Text(current.label + " · v" + String(current.version))
                Button("تصدير النسخة الحالية ZIP…") { export(current) }
            }
            if let previous = history.previous {
                Divider()
                Text(previous.name + " · " + previous.label)
                Button("استعادة النسخة السابقة…") { rollback = true }
            }
        }.fixedSize()
    }
    private func confirm(_ action:@escaping () -> Void) {
        if history.current == nil { action() } else { pending = action }
    }
    private func background<T:Sendable>(_ work:@escaping @Sendable () throws -> T) async throws -> T {
        let task = Task.detached(priority:.userInitiated,operation:work)
        return try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
    }
    private func apply(_ session:LocalSession) {
        targetMonth = ""; showStaff = false; targetBooks=nil;contractTarget=nil
        history = session.history
        snapshot = session.snapshot
        sourceName = history.current?.name ?? ""
        demoMode = false
        generation = UUID()
        if session.rebuilt { notice = "أُعيد بناء قاعدة البيانات من النسخة المحلية بعد التحقق من سلامتها." }
    }
    private func resume(manage:Bool = false) {
        let db = store
        run("جارٍ فتح البيانات المحفوظة…") {
            history = try db.history()
            if history.current != nil, let session = try await background({try db.resume()}) { apply(session); if manage { managing = true } }
        }
    }
    private func restore() {
        guard let id = history.current?.id else { return }
        let db = store
        run("جارٍ فحص النسخة السابقة…") {
            apply(try await background { try db.restorePrevious(expected:id) })
        }
    }
    private func export(_ revision:LocalRevision) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.zip]
        panel.nameFieldStringValue = "نسخة الرواتب.zip"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let db = store
        run("جارٍ تصدير النسخة والتحقق منها…") {
            try await background { try db.export(revision,to:url) }
            notice = "تم تصدير النسخة والتحقق من تطابقها مع الملف المستورد."
        }
    }
    private func preview(_ url:URL) {
        run("جارٍ فتح البيانات التجريبية…") {
            targetMonth = ""; showStaff = false; targetBooks=nil
            snapshot = try await background { try PayrollSnapshot.open(url) }
            demoMode = true
            sourceName = "بيانات تجريبية"
            generation = UUID()
        }
    }
    private func install(_ url:URL,name:String) async throws {
        activity = "جارٍ فحص النسخة وحفظ البيانات على الماك…"
        let db = store, id = history.current?.id
        apply(try await background { try db.install(url,name:name,expected:id) })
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
        case .individual: "جميع أشهر النسخة"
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
    @LocalState private var month: String
    @LocalState private var compare: String
    @LocalState private var page: Desk = .home
    @LocalState private var columns: NavigationSplitViewVisibility = .all
    @LocalState private var query = ""
    @FocusState private var searching: Bool
    @LocalState private var selection: Int?
    @LocalState private var rows: [DeskLine] = []
    @LocalState private var total: String?
    @LocalState private var reportFailure:String?
    @LocalState private var contractMonth=""
    let contractSaved:(LocalSession,String,Desk)->Void
    @LocalState private var loaded: Request?
    @LocalState private var preview: PreviewRequest?
    private struct Request: Equatable { let page:Desk, month:String, compare:String, query:String }
    private var request: Request { Request(page:page,month:month,compare:compare,query:query) }
    private var pins: [Desk] { pinned.split(separator:",").compactMap { Desk(rawValue:String($0)) } }
    private var background: Color { scheme == .dark ? Color(red:0.084,green:0.097,blue:0.11) : Color(red:0.945,green:0.953,blue:0.962) }
    private var surface: Color { scheme == .dark ? Color(red:0.128,green:0.145,blue:0.16) : Color(white:0.986) }
    private var selected: DeskLine? {
        guard let selection, loaded == request else { return nil }
        if rows.indices.contains(selection), rows[selection].id == selection { return rows[selection] }
        return rows.first { $0.id == selection }
    }
    let revision:LocalRevision?
    @LocalState private var person:PersonRequest?
    private var canOpenPerson:Bool { [.salary,.deduction,.history,.individual,.audit,.people].contains(page) }
    private func openPerson(_ line:DeskLine) {
        guard canOpenPerson, !line.first.isEmpty else { return }
        person = PersonRequest(name:line.first,month:[.individual,.history].contains(page) ? line.second:month,page:page,revision:revision)
    }
    @LocalState private var standardBooks=false
    let bookSaved:(LocalSession,String,Bool)->Void
    init(snapshot: PayrollSnapshot,revision:LocalRevision?,preferred:String,staff:Bool,books:Bool?,contractTarget:Desk?,contractSaved:@escaping(LocalSession,String,Desk)->Void,bookSaved:@escaping(LocalSession,String,Bool)->Void) {
        self.contractSaved=contractSaved
        self.bookSaved=bookSaved
        _standardBooks=State(initialValue:books ?? false)
        self.revision = revision
        self.snapshot = snapshot
        _page = State(initialValue:contractTarget ?? (books != nil ? .custom : (staff ? .people : .home)))
        let latest = snapshot.months.contains(preferred) ? preferred : snapshot.months.first { snapshot.stats[.salary]?[$0] != nil || snapshot.stats[.deduction]?[$0] != nil } ?? snapshot.months.first ?? ""
        _month = State(initialValue:latest)
        _contractMonth = State(initialValue:contractTarget == .contracts ? preferred:"")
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
    // يبقى القسم الأب محدداً أثناء الانتقال بين تبويباته.
    private var sectionPage: Desk {
        if Desk.deductionPages.contains(page) { return .deduction }
        if Desk.transferPages.contains(page) { return .transfers }
        return page
    }
    private var sidebarSelection: Desk {
        if Desk.reports.contains(sectionPage), ![Desk.bank,.transfers,.contracts,.trust].contains(sectionPage), !pins.contains(sectionPage) {
            return .directory
        }
        return sectionPage
    }
    private var sidebar: some View {
        VStack(spacing:0) {
            List(selection:Binding<Desk?>(get:{ sidebarSelection },set:{ if let p = $0 { navigate(p) } })) {
                Section { links([.home,.directory]) }
                Section("الحسابات") { links([.salary,.deduction,.trust,.transfers,.bank,.contracts]) }
                Section("السجلات") { links([.archive,.people,.accounts]) }
                let more = pins.filter { ![Desk.bank,.transfers,.contracts,.trust].contains($0) }
                if !more.isEmpty { Section("المثبّتة") { links(more) } }
                Section { links([.settings]) }
            }
            .listStyle(.sidebar)
            Label("محاسبي",systemImage:"books.vertical").font(.caption).foregroundStyle(.secondary).padding()
        }
        .navigationTitle("محاسبي")
    }
    private var workBar: some View {
        HStack(spacing:12) {
            if sidebarSelection == .directory && page != .directory {
                Button { navigate(.directory) } label: { Image(systemName:"chevron.backward") }
                    .help("العودة إلى دليل الكشوف").accessibilityLabel("العودة إلى دليل الكشوف")
            }
            Text(page.title).font(.title2.bold()).lineLimit(2).minimumScaleFactor(0.8)
            Spacer(minLength:0)
            if page != .home && page != .settings {
                HStack(spacing:6) {
                    Image(systemName:"magnifyingglass").foregroundStyle(.secondary)
                    TextField(page == .individual ? "اسم المنتسب" : page == .directory ? "بحث في الكشوف" : "بحث في السجلات",text:$query)
                        .textFieldStyle(.plain).focused($searching)
                    if !query.isEmpty {
                        Button { query = ""; searching = true } label: { Image(systemName:"xmark.circle.fill") }
                            .buttonStyle(.plain).accessibilityLabel("مسح البحث")
                    }
                }.padding(.horizontal,10).padding(.vertical,7)
                    .frame(minWidth:115,maxWidth:300).background(surface,in:Capsule())
                    .background(Button("بحث"){searching = true}.keyboardShortcut("f").hidden())
            }
            if page != .contracts && (!page.global || page == .custom) && !snapshot.months.isEmpty {
                Picker("الشهر",selection:$month) {
                    ForEach(snapshot.months,id:\.self) { Text($0).tag($0) }
                }.labelsHidden().frame(width:172).accessibilityLabel("شهر العمل")
            }
        }.padding(.horizontal,16).padding(.top,10).padding(.bottom,6)
    }
    var body: some View {
        NavigationSplitView(columnVisibility:$columns) {
            sidebar
                .toolbar(removing:.sidebarToggle)
                .frame(minWidth:184,idealWidth:212,maxWidth:258)
                .navigationSplitViewColumnWidth(min:184,ideal:212,max:258)
        } detail: {
            VStack(spacing:0) {
                workBar
                if !snapshot.extra.warnings.isEmpty {
                    DisclosureGroup("بعض السجلات غير مكتملة") {
                        ScrollView { ForEach(snapshot.extra.warnings.sorted(),id:\.self) { Text($0).font(.caption) } }.frame(maxHeight:90)
                    }.padding(10).background(Color.orange.opacity(0.13))
                }
                Group {
                    if page == .home { home }
                    else if page == .directory { directory }
                    else if page == .settings { settings }
                    else if page == .contracts {
                        ContractDesk(revision:revision,month:contractMonth.isEmpty ? month:contractMonth,query:query){next,label in contractSaved(next,label,.contracts)}
                    }
                    else { report }
                }
                .frame(maxWidth:.infinity,maxHeight:.infinity)
                .id(sectionPage).transition(.scale(scale:0.985).combined(with:.opacity))
            }
            .animation(reduceMotion ? nil : .easeOut(duration:0.16),value:sectionPage)
            .background(background)
            .navigationTitle(page.title)
            .background {
                Group {
                    Button("الرئيسية") { navigate(.home) }.keyboardShortcut("1")
                    Button("دليل الكشوف") { navigate(.directory) }.keyboardShortcut("2")
                    Button("الإعدادات") { navigate(.settings) }.keyboardShortcut(",")
                }.hidden()
            }
        }
        .background {
            SidebarControl(collapsed:columns == .detailOnly) {
                withAnimation(reduceMotion ? nil : .easeInOut(duration:0.18)) {
                    columns = columns == .detailOnly ? .all : .detailOnly
                }
            }.frame(width:0,height:0)
        }
        .onChange(of:month) { _,value in
            if value == compare { compare = snapshot.months.first { $0 != value } ?? "" }
        }
        .task(id:page) {
            guard page == .individual || page == .history else { return }
            await Task.yield()
            if !Task.isCancelled { searching = true }
        }
        .task(id:request) { await reload(request) }
        .sheet(item:$person) { PersonWindow(request:$0) }
        .sheet(item:$preview) { PDFSheet(request:$0) }
    }

    private func reload(_ req:Request) async {
        selection = nil
        if [.home,.directory,.settings,.custom,.contracts].contains(req.page) { rows = []; loaded = nil; return }
        if !req.query.isEmpty { try? await Task.sleep(for:.milliseconds(170)) }
        guard !Task.isCancelled else { return }
        let job = Task.detached(priority:.userInitiated) { [snapshot] in
            let lines = try snapshot.report(req.page,month:req.month,compare:req.compare,query:req.query)
            var amount: String?
            if [.salary,.deduction,.agencies,.history,.individual].contains(req.page), !lines.isEmpty {
                var sum = Decimal.zero
                var complete = true
                for line in lines {
                    try Task.checkCancellation()
                    guard let value = line.value else { complete = false; break }
                    sum += value
                }
                amount = complete ? DeskLine.money(sum) + " د.ع" : "مبالغ ناقصة"
            }
            return (lines,amount)
        }
        let result:( [DeskLine],String? )
        do { result = try await withTaskCancellationHandler { try await job.value } onCancel: { job.cancel() } }
        catch {
            guard !Task.isCancelled,req==request else{return}
            reportFailure=error.localizedDescription
            rows=[];total=nil;loaded=req
            return
        }
        guard !Task.isCancelled, req == request else { return }
        reportFailure=nil
        rows = result.0
        total = result.1
        loaded = req
    }

    private func card(_ destination:Desk,_ title:String,_ value:String,_ color:Color) -> some View {
        Button { navigate(destination) } label: {
            VStack(alignment:.leading,spacing:12) {
                Label(title,systemImage:destination.icon).foregroundStyle(.secondary)
                Text(value).font(.system(size:25,weight:.semibold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.5)
            }.frame(maxWidth:.infinity,alignment:.leading).padding(17)
            .background(color.opacity(0.11),in:RoundedRectangle(cornerRadius:16))
        }.buttonStyle(.plain)
    }
    private var home: some View {
        let salary = snapshot.stats[.salary]?[month], cuts = snapshot.stats[.deduction]?[month]
        return ScrollView {
            VStack(alignment:.leading,spacing:13) {
                HStack(spacing:12) {
                    card(.salary,"صافي الرواتب · د.ع",salary?.amount ?? "—",.teal)
                    card(.deduction,"الاستقطاعات · د.ع",cuts?.amount ?? "—",.orange)
                    card(.agencies,"جهات التنفيذ",String(snapshot.extra.agencyCounts[month] ?? 0),.blue)
                }
                HStack {
                    Button("الرواتب  \(salary?.count ?? 0)") { navigate(.salary) }
                    Button("القيود  \(cuts?.count ?? 0)") { navigate(.deduction) }
                    if (salary?.missing ?? 0)+(cuts?.missing ?? 0) > 0 { Text("توجد مبالغ ناقصة").foregroundStyle(.orange) }
                }.buttonStyle(.link)
                if !pins.isEmpty { Text("الكشوف المثبّتة").font(.title3.bold()); tiles(pins) }
                Text("الأشهر المتاحة").font(.title3.bold())
                LazyVStack(spacing:0) {
                    ForEach(snapshot.months,id:\.self) { m in
                        Button { month = m } label: {
                            HStack {
                                Label(m,systemImage:"calendar").frame(maxWidth:.infinity,alignment:.leading)
                                monthValue("صافي الرواتب",snapshot.stats[.salary]?[m]?.amount)
                                monthValue("الاستقطاعات",snapshot.stats[.deduction]?[m]?.amount)
                                Image(systemName:m == month ? "checkmark.circle.fill" : "chevron.forward").foregroundStyle(.tertiary)
                            }.padding(.horizontal,14).padding(.vertical,9).contentShape(Rectangle())
                        }.buttonStyle(.plain)
                        if m != snapshot.months.last { Divider() }
                    }
                }.background(surface,in:RoundedRectangle(cornerRadius:14))
            }.padding(16)
        }
    }
    private func monthValue(_ title:String,_ value:String?) -> some View {
        VStack(alignment:.trailing,spacing:2) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value ?? "—").monospacedDigit().fontWeight(.medium).lineLimit(1).minimumScaleFactor(0.65)
        }.frame(maxWidth:.infinity,alignment:.trailing)
    }
    private func tiles(_ pages:[Desk]) -> some View {
        LazyVGrid(columns:[GridItem(.adaptive(minimum:209),spacing:12)],spacing:12) {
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
                        }.contentShape(Rectangle()).padding(.vertical,10)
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
        let items = (Desk.reports + [.deferred,.refunds,.custom]).filter { query.isEmpty || PayrollSnapshot.key($0.title).contains(PayrollSnapshot.key(query)) }
        return Group {
            if items.isEmpty {
                ContentUnavailableView("لا توجد كشوف مطابقة",systemImage:"magnifyingglass")
                    .frame(maxWidth:.infinity,maxHeight:.infinity)
            } else {
                ScrollView { tiles(items).padding(16) }
            }
        }.frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading)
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
                Label("تُحفظ تغييرات إدارة البيانات محلياً. يبقى الملف الأصلي كما هو.",systemImage:"lock")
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
            if page == .custom {
                LetterDesk(revision:revision,month:month,query:query,saved:{next,builtin in bookSaved(next,month,builtin)},builtins:$standardBooks).id(month)
            } else {
            HStack {
                if [.accounts,.csv,.zero,.transfers,.deferred,.refunds].contains(page),let revision,page.global || !month.isEmpty {
                    FinanceButton(page:page,month:month,revision:revision,saved:contractSaved).id(page.rawValue+month)
                }
                if page == .bank,let revision,!month.isEmpty {
                    ContractBankButton(revision:revision,month:month){next,label in contractSaved(next,label,.bank)}.id(month)
                }
                if [.agencies,.bank,.funding,.variance,.command,.health,.fund,.food].contains(page),!month.isEmpty,page != .variance || !compare.isEmpty {
                    ReportButton(title:page == .variance ? "كشف المقارنة" : "كشف الشهر الكامل",request:.init(kind:page.rawValue,month:month,revision:revision,compare:compare))
                        .id(page.rawValue+month+compare)
                        .help("يضم كل قيود الكشف بغض النظر عن البحث")
                } else {Text(page.scope).font(.callout).foregroundStyle(.secondary)}
                Spacer()
                if page == .variance && snapshot.months.count > 1 {
                    Picker("مقارنة مع",selection:$compare) {
                        ForEach(snapshot.months.filter { $0 != month },id:\.self) { Text($0).tag($0) }
                    }.fixedSize()
                }
                if loaded == request,let total {
                    Text("مجموع النتائج   "+total).font(.headline).monospacedDigit().textSelection(.enabled).layoutPriority(1)
                }
                if loaded == request && !(page == .individual && query.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty) { Text("السجلات  \(rows.count)").monospacedDigit().foregroundStyle(.secondary) }
            }
            if loaded != request { ProgressView().frame(maxWidth:.infinity,maxHeight:.infinity) }
            else if let reportFailure {
                ContentUnavailableView("تعذّر فتح السجلات",systemImage:"exclamationmark.triangle",description:Text(reportFailure))
            }
            else if rows.isEmpty {
                ContentUnavailableView(page == .individual && query.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty ? "اكتب اسم المنتسب لعرض استقطاعاته" : "لا توجد سجلات مطابقة",systemImage:page.icon)
                    .frame(maxWidth:.infinity,maxHeight:.infinity)
            } else {
                GeometryReader { geometry in
                    let size = geometry.size
                    let side = size.width >= 935 && size.height >= 325
                    let layout = side ? AnyLayout(HStackLayout(alignment:.top,spacing:12)) : AnyLayout(VStackLayout(spacing:10))
                    layout {
                        ledger
                        if let selected {
                            inspector(selected,compact:!side)
                                .frame(width:side ? (page == .transfers ? min(350,size.width*0.30) : min(315,size.width*0.25)) : nil,
                                       height:side ? nil : min(page == .transfers ? 225:145,size.height*0.40))
                        }
                    }.frame(width:size.width,height:size.height)
                }
            }
            }
        }.frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading).padding(.horizontal,16).padding(.vertical,10)
    }
    private func fields(_ values:[String],header:Bool = false,pdf:Bool = false) -> some View {
        HStack(alignment:.center,spacing:10) {
            ForEach(0..<4,id:\.self) { i in
                HStack(spacing:4) {
                    if i == 0 && pdf { Image(systemName:"doc.richtext").foregroundStyle(.red) }
                    Text(values[i].orDash)
                        .monospacedDigit().fixedSize(horizontal:false,vertical:true)
                        .multilineTextAlignment(i == 3 ? .trailing : .leading)
                }
                .frame(minWidth:i == 3 ? 130 : 0,maxWidth:i == 1 ? 110 : i == 3 ? 165 : .infinity,
                       alignment:i == 3 ? .trailing : .leading)
                .contextMenu {
                    if !header {
                        Button("نسخ قيمة الحقل") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(values[i],forType:.string) }
                    }
                }
            }
        }.frame(maxWidth:.infinity).padding(.horizontal,12).contentShape(Rectangle())
    }
    private var ledger: some View {
        VStack(spacing:0) {
            fields(page.columns,header:true).font(.headline).padding(.vertical,9).background(.quaternary.opacity(0.55))
            Divider()
            List(rows,selection:$selection) { line in
                fields([line.first,line.second,line.third,line.last],pdf:line.pdf != nil)
                    .padding(.vertical,dense ? 4 : 9)
                    .listRowInsets(EdgeInsets())
                    .contentShape(Rectangle())
                    .simultaneousGesture(TapGesture(count:2).onEnded { openPerson(line) })
                    .contextMenu { if canOpenPerson { Button("ملف المنتسب") { openPerson(line) } } }
                    .tag(line.id)
            }
            .listStyle(.plain).scrollContentBackground(.hidden)
            .environment(\.defaultMinListRowHeight,dense ? 24 : 34)
        }.frame(maxWidth:.infinity,maxHeight:.infinity).background(surface,in:RoundedRectangle(cornerRadius:12))
            .clipShape(RoundedRectangle(cornerRadius:12))
    }
    private func inspector(_ line:DeskLine, compact:Bool) -> some View {
        ScrollView {
            VStack(alignment:.leading,spacing:compact ? 7 : 16) {
                HStack {
                    Text(page == .transfers && line.pdf != nil ? "تفاصيل الكتاب":"تفاصيل القيد").font(.headline)
                    Spacer()
                    if let pdf = line.pdf {
                        Button("معاينة الكتاب") { preview = PreviewRequest(pdf:pdf,title:line.first) }.keyboardShortcut(.defaultAction)
                    }
                    Button { selection = nil } label: { Image(systemName:"xmark.circle") }.buttonStyle(.plain)
                }
                Divider()
                if canOpenPerson {
                    Button { openPerson(line) } label: { Label("ملف المنتسب",systemImage:"person.text.rectangle").frame(maxWidth:.infinity) }
                        .buttonStyle(.borderedProminent)
                }
                if page == .agencies || page == .deduction {
                    let agency=page == .agencies ? line.first:line.third
                    if !agency.isEmpty && agency != "—" {
                        ReportButton(title:"كشف الجهة",request:.init(kind:"agencies",month:month,revision:revision,entity:agency)).id(month+agency)
                    }
                }
                let values = [line.first,line.second,line.third,line.last]
                let arrangement = compact ? AnyLayout(HStackLayout(alignment:.top,spacing:10)) : AnyLayout(VStackLayout(alignment:.leading,spacing:15))
                arrangement {
                ForEach(Array(page.columns.prefix(4).indices),id:\.self) { i in
                    VStack(alignment:.leading,spacing:4) {
                        Text(page == .transfers && line.pdf != nil && i == 3 ? "مبلغ الشاملة":page.columns[i]).foregroundStyle(.secondary)
                        Text(values[i].orDash).fontWeight(.medium)
                            .monospacedDigit().lineLimit(page == .transfers && i == 3 ? 1:nil)
                            .minimumScaleFactor(0.72).fixedSize(horizontal:false,vertical:true)
                    }.frame(maxWidth:.infinity,alignment:.leading)
                }
                }
                if !line.note.isEmpty {
                    Divider()
                    Text(line.note).monospacedDigit().lineSpacing(5).fixedSize(horizontal:false,vertical:true)
                        .frame(maxWidth:.infinity,alignment:.leading)
                }
            }.textSelection(.enabled).padding(compact ? 10 : 15)
        }.background(surface,in:RoundedRectangle(cornerRadius:14))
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
    @LocalState private var document: PDFDocument?
    @LocalState private var failed = false
    var body: some View {
        VStack {
            HStack {
                Text(request.title).font(.headline)
                Spacer()
                Button("إغلاق") { dismiss() }.keyboardShortcut(.cancelAction)
            }.padding()
            Group {
                if let document { DocumentView(document:document) }
                else if failed { ContentUnavailableView("تعذّرت قراءة الكتاب",systemImage:"doc.badge.ellipsis") }
                else { ProgressView() }
            }.frame(maxWidth:.infinity,maxHeight:.infinity)
        }.frame(minWidth:480,idealWidth:min(980,(NSScreen.main?.visibleFrame.width ?? 1000)*0.85),minHeight:360,idealHeight:min(840,(NSScreen.main?.visibleFrame.height ?? 800)*0.80))
        .task {
            let job = Task.detached(priority:.userInitiated) { [pdf = request.pdf] in try pdf.read() }
            let data = await withTaskCancellationHandler { try? await job.value } onCancel: { job.cancel() }
            guard !Task.isCancelled else { return }
            if let data, let doc = PDFDocument(data:data), doc.pageCount > 0 { document = doc }
            else { failed = true }
        }
    }
}
struct DocumentView: NSViewRepresentable {
    let document: PDFDocument
    func makeNSView(context:Context) -> PDFView {
        let view = PDFView()
        view.document = document
        view.autoScales = true
        return view
    }
    func updateNSView(_ view:PDFView, context:Context) {}
}
typealias LocalState<Value> = SwiftUI.State<Value>
