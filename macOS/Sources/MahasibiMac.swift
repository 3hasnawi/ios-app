import SwiftUI
import UniformTypeIdentifiers
import PDFKit

private extension Notification.Name {
    static let findPerson=Notification.Name("Mahasibi.findPerson")
    static let showAbout=Notification.Name("Mahasibi.showAbout")
    static let quickBackup=Notification.Name("Mahasibi.quickBackup")
    static let goToDesk=Notification.Name("Mahasibi.goToDesk")
    static let trimPayrollCaches=Notification.Name("Mahasibi.trimPayrollCaches")
}
@main
struct MahasibiMac: App {
    init() {
        // Exercise dyld and the signed framework before opening a payroll workspace.
        if CommandLine.arguments == [CommandLine.arguments[0], "--check-release-launch"] {
            guard NSClassFromString("SPUUpdater") != nil else { exit(1) }
            print("MahasibiMac-launch-ok")
            exit(0)
        }
    }

    @NSApplicationDelegateAdaptor(PayrollAppDelegate.self) private var delegate
    @StateObject private var security=AppLock.shared
    var body:some Scene {
        Settings { EmptyView() }
            .commands {
                CommandGroup(replacing:.appInfo) {
                    Button("حول محاسبي"){
                        NotificationCenter.default.post(name:.showAbout,object:nil)
                    }.disabled(security.locked)
                    Button("فحص التحديثات…"){MacUpdates.shared.check()}
                        .disabled(security.locked)
                }
                CommandGroup(replacing:.appSettings) {}
                CommandMenu("الأقسام"){
                    ForEach(DeskSidebar.sections.indices,id: \.self){i in
                        let desk=DeskSidebar.sections[i]
                        Button(desk.title){
                            guard !security.locked,NSApp.keyWindow is PayrollFrame,NSApp.keyWindow?.attachedSheet==nil else{return}
                            NotificationCenter.default.post(name:.goToDesk,object:desk.rawValue)
                        }.keyboardShortcut(KeyEquivalent(Character(String(i+1))),modifiers:[.option,.command])
                        .disabled(security.locked)
                    }
                }
                CommandGroup(after:.newItem) {
                    Button("قفل محاسبي"){security.lockNow()}.keyboardShortcut("l")
                        .disabled(security.record==nil || security.locked)
                    Button("إغلاق النافذة") { NSApp.keyWindow?.performClose(nil) }
                        .keyboardShortcut("w").disabled(security.locked)
                }
            }
    }
}

// AppKit normally mirrors the title bar with the system language, independently
// of SwiftUI's layout direction. Keep the standard controls and their behavior.
final class PayrollFrame:NSWindow {
    // Leave keyboard shortcuts to the active editor when a sheet is open.
    override func performKeyEquivalent(with event:NSEvent)->Bool {
        if isKeyWindow,attachedSheet==nil,NSApp.modalWindow==nil,
           event.modifierFlags.intersection([.command,.shift,.option,.control]) == .command {
            let key=event.charactersIgnoringModifiers?.lowercased()
            if key=="f" || (event.keyCode==3 && key?.first?.isASCII != true) {
                if !event.isARepeat {NotificationCenter.default.post(name:.findPerson,object:self)}
                return true
            }
            let incoming:Bool
            switch key {
            case "o":incoming=true
            case "s":incoming=false
            default:
                guard event.keyCode==31 || event.keyCode==1 else{return super.performKeyEquivalent(with:event)}
                incoming=event.keyCode==31
            }
            if !event.isARepeat{
                NotificationCenter.default.post(name:.quickBackup,object:self,userInfo:["incoming":incoming])
            }
            return true
        }
        return super.performKeyEquivalent(with:event)
    }
    override var windowTitlebarLayoutDirection:NSUserInterfaceLayoutDirection { .leftToRight }
}

@MainActor private final class PayrollAppDelegate:NSObject,NSApplicationDelegate {
    private var window:PayrollFrame?
    private var pressure:DispatchSourceMemoryPressure?
    private var hiddenTask:Task<Void,Never>?
    private func trim(){
        PDFPreviewHost.clearIdle()
        StatementPrinter.clearIdle()
        RecentReports.shared.clear()
        ReportSession.shared.trim()
        NotificationCenter.default.post(name:.trimPayrollCaches,object:nil)
    }
    func applicationDidChangeOcclusionState(_ notification:Notification){
        hiddenTask?.cancel()
        hiddenTask=nil
        guard !NSApp.occlusionState.contains(.visible) else{return}
        hiddenTask=Task { @MainActor [weak self] in
            do{try await Task.sleep(for:.seconds(25),tolerance:.seconds(2))}catch{return}
            if !NSApp.occlusionState.contains(.visible){self?.trim()}
        }
    }
    func applicationDidFinishLaunching(_ notification:Notification) {
        DispatchQueue.global(qos: .background).async {
            ScratchSpace.recover(in: FileManager.default.temporaryDirectory) { id in
                if let id { return PayrollStore.standard.archive(id) }
                return Bundle.main.url(forResource: "valid", withExtension: "zip")
            }
        }
        let source=DispatchSource.makeMemoryPressureSource(eventMask:[.warning,.critical],queue:.main)
        source.setEventHandler{[weak self] in
            Task { @MainActor in self?.trim() }
        }
        pressure=source
        source.resume()
        AppLock.shared.start{[weak self] in self?.openWorkspace()}
    }
    private func openWorkspace(){
        MacUpdates.shared.launch()
        let screen=NSScreen.main?.visibleFrame.size ?? NSSize(width:1280,height:850)
        let size=NSSize(width:min(1440,screen.width*0.96),height:min(1000,screen.height*0.95))
        let frame=PayrollFrame(contentRect:NSRect(origin:.zero,size:size),
            styleMask:[.titled,.closable,.miniaturizable,.resizable],backing:.buffered,defer:false)
        frame.isReleasedWhenClosed=false
        frame.title="محاسبي"
        // Keep the window menu title, but reserve the leading edge for AppKit.
        frame.titleVisibility = .hidden
        let root=PayrollWindow().deskButtons().menuStyle(.button).tint(DeskPalette.accent)
            .environment(\.layoutDirection,.rightToLeft)
            .environment(\.locale,Locale(identifier:"ar_IQ"))
            .frame(minWidth:870,minHeight:580)
        frame.contentViewController=NSHostingController(rootView:root)
        frame.contentMinSize=NSSize(width:870,height:580)
        frame.setContentSize(size)
        frame.center()
        frame.setFrameAutosaveName("MahasibiPayroll")
        window=frame
        AppLock.shared.workspace=frame
        frame.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }
    func applicationShouldHandleReopen(_ sender:NSApplication,hasVisibleWindows flag:Bool)->Bool {
        if !flag && !AppLock.shared.locked {window?.makeKeyAndOrderFront(nil)}
        return true
    }
    func applicationWillTerminate(_ notification: Notification) {
        ReportSession.shared.closeIfIdle()
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender:NSApplication)->Bool {true}
}

private struct SidebarControl:NSViewRepresentable {
    let collapsed:Bool
    let demoMode:Bool
    let toggle:()->Void
    func makeNSView(context:Context)->Anchor {Anchor()}
    func updateNSView(_ view:Anchor,context:Context){
        view.toggle=toggle
        view.status.stringValue=demoMode ? "بيانات تجريبية مؤقتة" : "محفوظة على الماك"
        view.status.textColor=demoMode ? .labelColor : .secondaryLabelColor
        let label=collapsed ? "إظهار الشريط الجانبي":"إخفاء الشريط الجانبي"
        view.button.toolTip=label
        view.button.setAccessibilityLabel(label)
    }
    static func dismantleNSView(_ view:Anchor,coordinator:()){view.detach()}

    final class Anchor:NSView {
        var toggle:(()->Void)?
        let button=NSButton()
        let status=NSTextField(labelWithString:"")
        private let accessory=NSTitlebarAccessoryViewController()
        private weak var owner:NSWindow?
        override init(frame:NSRect){
            super.init(frame:frame)
            let holder=NSView(frame:NSRect(x:0,y:0,width:196,height:30))
            status.frame=NSRect(x:0,y:7,width:142,height:16)
            status.font = .systemFont(ofSize:12,weight:.medium)
            status.alignment = .right
            status.baseWritingDirection = .rightToLeft
            status.lineBreakMode = .byTruncatingTail
            status.maximumNumberOfLines=1
            status.autoresizingMask=[.minYMargin,.maxYMargin]
            holder.addSubview(status)
            button.image=NSImage(systemSymbolName:"sidebar.right",accessibilityDescription:nil)
            button.imagePosition = .imageOnly
            button.bezelStyle = .accessoryBarAction
            button.isBordered=true
            button.frame=NSRect(x:150,y:1,width:34,height:28)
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
    var uploading=false
    private var heading:String {
        if let wifiSend { return wifiSend ? "إرسال النسخة عبر الواي فاي" : "استلام النسخة عبر الواي فاي" }
        if uploading{return reading.remaining==0 ? "تأكيد نشر النسخة":"رفع النسخة إلى OneDrive"}
        return reading.checked == nil ? "تنزيل النسخة من OneDrive" : "اكتمل التنزيل"
    }
    static func bytes(_ count:Int64) -> String {
        let units = ["بايت","ك.ب","م.ب","غ.ب","ت.ب"]
        var value = Double(count), unit = 0
        while value >= 1000 && unit < units.count-1 { value /= 1000; unit += 1 }
        return value.formatted(.number.precision(.fractionLength(0...(unit == 0 ? 0 : 2))).locale(Locale(identifier:"en_US"))) + " " + units[unit]
    }
    var body: some View {
        VStack(alignment:.leading,spacing:14) {
            HStack {
                Label(heading,systemImage:wifiSend != nil ? "wifi" : uploading ? "icloud.and.arrow.up" : reading.checked == nil ? "icloud.and.arrow.down" : "checkmark.circle.fill")
                    .font(.headline)
                Spacer()
                Text(String(reading.percent)+"٪").font(.title2.bold()).foregroundStyle(DeskPalette.teal)
            }
            ProgressView(value:Double(reading.received),total:Double(reading.total))
                .progressViewStyle(.linear).tint(DeskPalette.teal).accessibilityLabel("نسبة النقل")
            HStack {
                Text((uploading ? "تم رفع " : wifiSend == nil ? "تم تنزيل " : wifiSend == true ? "تم إرسال " : "تم استلام ")+Self.bytes(reading.received)+" من "+Self.bytes(reading.total))
                Spacer()
                Text("المتبقي "+Self.bytes(reading.remaining)).foregroundStyle(.secondary)
            }
            if let checked = reading.checked {
                Divider()
                ProgressView("جارٍ التحقق من بصمة الملف…",value:Double(checked),total:Double(reading.total))
                    .progressViewStyle(.linear)
            }
        }.monospacedDigit().frame(width:430).padding(22)
        .background(DeskPalette.card,in:RoundedRectangle(cornerRadius:18))
    }
}

private struct PayrollWindow: View {
    @AppStorage("deskTheme") private var theme = 0
    @LocalState private var snapshot: PayrollSnapshot?
    @LocalState private var choosing = false
    @LocalState private var preferences:SettingsShortcut?
    @LocalState private var pendingSetting:SettingsAction?
    private func finishSettings(){
        guard let action=pendingSetting else{return}
        pendingSetting=nil
        performAction(action)
    }
    private func performAction(_ action:SettingsAction){
        guard !AppLock.shared.locked else{return}
        guard loading==nil else{showProgress=true;return}
        switch action {
        case .upload:uploadPrompt=true
        case .export:if let current=history.current{export(current)}
        case .send:if let current=history.current{quickBackup=QuickRoute(source:current)}
        case .cloud:cloud()
        case .local:choosing=true
        case .receive:quickBackup=QuickRoute(source:nil)
        case .reconnect:cloud(reconnect:true)
        case .manage:
            if history.current != nil && snapshot == nil {resume(manage:true)} else {managing=true}
        }
    }
    @LocalState private var loading: Task<Void, Never>?
    @LocalState private var savingLocally=false
    @LocalState private var operationKind:TransferContext.Kind?
    @LocalState private var windowWork=WindowActivity()
    @LocalState private var showProgress=false
    @LocalState private var committing=false
    private var backgroundAllowed:Bool{
        snapshot != nil && !committing && operationKind != .open && operationKind != .restore
    }
    private var transferContext:TransferContext{
        if loading==nil && savingLocally{
            return TransferContext(kind:.save,message:"حفظ البيانات على الماك",canCancel:false)
        }
        return TransferContext(kind:operationKind,message:activity,meter:meter,wifi:wifi,
                               canPause:resumable,canCancel:!committing && !(operationKind == .sync && retryCloud==nil),
                               stop:cancelOperation,showDetail:{showProgress=true})
    }
    private func cancelOperation(){
        guard !committing,let loading else{return}
        pauseRequested=resumable
        loading.cancel()
        wifi?.cancel()
        signIn?.cancel()
    }
    // Wait for editors and lock panels to close before presenting a sheet or replacing a revision.
    @MainActor private func waitForWorkspace()async throws{
        while AppLock.shared.locked || NSApp.modalWindow != nil ||
                NSApp.windows.contains(where:{$0 is PayrollFrame && $0.attachedSheet != nil}) ||
                preferences != nil || managing || quickBackup != nil || choosing || pending != nil || uploadPrompt || driveList != nil {
            activity="بانتظار فتح التطبيق أو إغلاق نافذة العمل…"
            try await Task.sleep(for:.milliseconds(400))
        }
        try Task.checkCancellation()
    }
    @LocalState private var failure: String?
    @LocalState private var generation = UUID()

    @LocalState private var driveList: DriveList?
    @LocalState private var uploading=false
    @LocalState private var retryCloud:Bool?
    @LocalState private var uploadPrompt=false
    @LocalState private var resumable=false
    @LocalState private var pauseRequested=false
    @LocalState private var signIn: MacSignIn?
    @LocalState private var history = LocalHistory()
    @LocalState private var started = false
    @LocalState private var demoMode = false
    @LocalState private var pending: (() -> Void)?
    @LocalState private var notice:String?
    private let store = PayrollStore.standard
    @LocalState private var activity = ""
    @LocalState private var meter: DriveMeter?
    @Observable final class QuickRoute:Identifiable {
        enum Start { case shortcut(QuickBackupSheet.Mode),settings(LocalRevision?) }
        let id=UUID()
        let start:Start
        var session:WiFiSession?
        init(mode:QuickBackupSheet.Mode){start = .shortcut(mode)}
        init(source:LocalRevision?){start = .settings(source)}
    }
    @LocalState private var quickBackup:QuickRoute?
    @LocalState private var quickChoice:SettingsAction?
    private func finishQuickBackup(){
        guard let choice=quickChoice else{return}
        quickChoice=nil
        guard !AppLock.shared.locked,loading==nil,!savingLocally else{return}
        if choice == .cloud{cloud()}
        else if choice == .upload && !demoMode && history.current != nil{uploadPrompt=true}
    }
    private func chooseQuick(_ choice:SettingsAction,route:QuickRoute){
        guard quickBackup===route,route.session==nil,!AppLock.shared.locked,
              loading==nil,!savingLocally else{return}
        guard choice == .send || choice == .receive else{
            quickChoice=choice
            quickBackup=nil
            return
        }
        let source:LocalRevision?
        if choice == .receive{source=nil}
        else{
            guard !demoMode,let current=history.current else{return}
            source=current
        }
        guard let ip=WiFiPairing.addresses().first else{
            quickBackup=nil
            failure="اتصل بنفس شبكة الواي فاي على الجهازين ثم أعد المحاولة."
            return
        }
        beginPairing(route,address:ip,source:source)
    }
    private func beginPairing(_ route:QuickRoute,address:String,source:LocalRevision?){
        guard quickBackup===route,route.session==nil,!AppLock.shared.locked,loading==nil else{return}
        route.session=WiFiSession(send:source != nil)
        transfer(host:true,address:address,source:source,quick:route)
    }
    @ViewBuilder private func quickPanel(_ route:QuickRoute)->some View{
        if let session=route.session{
            QuickPairing(session:session,connected:{
                if quickBackup===route{quickBackup=nil}
            },cancel:{
                guard quickBackup===route else{return}
                if session.status.total==0{cancelOperation()}
                quickBackup=nil
            })
        }else{
            switch route.start{
            case .shortcut(let mode):
                QuickBackupSheet(mode:mode){chooseQuick($0,route:route)}
            case .settings(let source):
                WiFiSetup(source:source){host,address in
                    if host{beginPairing(route,address:address,source:source)}
                    else{
                        quickBackup=nil
                        transfer(host:false,address:address,source:source)
                    }
                }
            }
        }
    }
    @LocalState private var wifi:WiFiSession?
    @LocalState private var received:ReceivedBackup?
    @LocalState private var managing = false
    @LocalState private var targetMonth = ""
    @LocalState private var targetBooks:Bool?
    @LocalState private var contractTarget:Desk?
    @LocalState private var bankTab=BankStatement.Tab.statement
    private func contractSaved(_ session:LocalSession,_ label:String,_ dest:Desk){
        apply(session)
        targetMonth=label
        contractTarget=dest
    }
    @LocalState private var showStaff = false
    private var manageButton:some View {
        Button { if history.current != nil && snapshot == nil { resume(manage:true) } else { managing = true } } label: {
            Label("استيراد بيانات",systemImage:"square.and.arrow.down")
        }.keyboardShortcut("i",modifiers:.command)
    }
    @LocalState private var hoveringZIP=false
    private func acceptBackup(_ urls:[URL],_ location:CGPoint)->Bool{
        guard loading==nil,pending==nil,!AppLock.shared.locked,NSApp.modalWindow==nil,
              urls.count==1,let url=urls.first,url.isFileURL,url.pathExtension.lowercased()=="zip" else{return false}
        confirm{run("جارٍ الاستيراد…"){try await install(url,name:url.lastPathComponent)}}
        return true
    }
    private var importMenu:some View{
        Menu{
            Button("OneDrive…"){cloud()}.keyboardShortcut("o",modifiers:[.command,.shift])
            Button("محلي…"){performAction(.local)}
            Button("عبر الواي فاي…"){quickBackup=QuickRoute(source:nil)}
            Divider()
            Button("إعادة ربط حساب OneDrive…"){cloud(reconnect:true)}
        }label:{Label("استيراد نسخة",systemImage:"square.and.arrow.down")}
        .fixedSize()
        .disabled(loading != nil)
        .help("اختر مصدر النسخة أو اسحب ملف ZIP إلى هنا")
        .overlay(RoundedRectangle(cornerRadius:6).stroke(hoveringZIP ? DeskPalette.accent : .clear,lineWidth:2))
        .dropDestination(for:URL.self,action:acceptBackup,isTargeted:{hoveringZIP=$0})
    }

    var body: some View {
        Group {
            if let snapshot {
                PayrollBrowser(snapshot:snapshot,demoMode:demoMode,revision:demoMode ? nil : history.current,preferred:targetMonth,staff:showStaff,books:targetBooks,contractTarget:contractTarget,bankTab:$bankTab,manage:{managing=true},backupTools:AnyView(HStack{storageMenu;importMenu}),openSettings:{preferences=$0},contractSaved:contractSaved) { next,month,builtin in
                        apply(next)
                        targetMonth=month
                        targetBooks=builtin
                    }.id(generation).frame(maxWidth:.infinity,maxHeight:.infinity)
                    .background {
                        Group {
                            if !demoMode || history.current == nil {manageButton}
                            Button("OneDrive…"){cloud()}.keyboardShortcut("o",modifiers:[.command,.shift])
                        }.hidden()
                    }
                    .dropDestination(for:URL.self,action:acceptBackup,isTargeted:{hoveringZIP=$0})
                    .overlay {
                        if hoveringZIP {
                            RoundedRectangle(cornerRadius:10).stroke(DeskPalette.accent,lineWidth:3).allowsHitTesting(false)
                        }
                    }
            } else {
                ScrollView { VStack(spacing:16) {
                    Image(systemName:"books.vertical.fill").font(.system(size:46,weight:.medium))
                        .foregroundStyle(DeskPalette.teal.gradient)
                    Text("محاسبي").font(.system(size:34,weight:.bold))
                    Text("تُحفظ النسخة على الماك وتُفتح تلقائياً عند التشغيل").font(.title3).foregroundStyle(.secondary)
                    if let current = history.current {
                        Button("فتح النسخة المحفوظة · " + current.label) { resume() }
                        storageMenu
                    }
                    HStack(spacing:14) {
                        manageButton
                        importMenu
                    }.controlSize(.large)
                    VStack(alignment:.leading,spacing:10) {
                        Label("استخدم حساب Microsoft الشخصي نفسه الذي رفعت منه النسخة.",systemImage:"person.crop.circle")
                        Label("قد تطلب Microsoft إذن القراءة والكتابة لمجلد التطبيق. يبدأ النقل باختيارك فقط.",systemImage:"lock")
                        Label("يمكنك أيضاً اختيار ملف ZIP من التنزيلات أو من مجلد OneDrive.",systemImage:"folder")
                    }.font(.callout).foregroundStyle(.secondary).padding(20)
                    .background(.quaternary.opacity(0.45),in:RoundedRectangle(cornerRadius:16))
                    if history.current==nil && started {
                        HStack {
                            FinanceButton(page:.accounts,month:"",revision:nil,saved:contractSaved)
                            FinanceButton(page:.csv,month:"",revision:nil,saved:contractSaved)
                        }
                        HStack {
                            ForEach([Desk.trust,.leave,.tax]) { p in FinanceButton(page:p,month:"",revision:nil,saved:contractSaved) }
                        }
                        ContractImportButton(revision:nil){next,label in contractSaved(next,label,.contracts)}
                    }
                    Button{preferences = .all}label:{Label("الإعدادات والحماية",systemImage:"gearshape")}.keyboardShortcut(",")
                    if let demo = Bundle.main.url(forResource:"valid",withExtension:"zip") {
                        Button("تجربة بيانات وهمية") { preview(demo) }.deskButtons().controlSize(.small)
                    }
                }.padding(26).frame(maxWidth:.infinity) }.scrollBounceBehavior(.basedOnSize)
            }
        }
        .sheet(item:$preferences,onDismiss:finishSettings){shortcut in
            SettingsPanel(shortcut:shortcut,snapshot:snapshot,revision:demoMode ? nil:history.current){action in
                pendingSetting=action
                preferences=nil
            }
        }
        .background(DeskPalette.paper)
        .preferredColorScheme(theme == 1 ? .light : theme == 2 ? .dark : nil)
        .environment(\.transferContext,transferContext)
        .environment(\.windowActivity,windowWork)
        .onChange(of:loading != nil || savingLocally || quickBackup != nil || !windowWork.jobs.isEmpty,initial:true){_,busy in
            MacUpdates.shared.workspaceBusy=busy
        }
        .progressViewStyle(WorkProgressStyle(activity:windowWork))
        .disabled(loading != nil && (!backgroundAllowed || showProgress))
        .overlay {
            if loading != nil && quickBackup==nil && (!backgroundAllowed || showProgress) {
                ZStack {
                    Rectangle().fill(.regularMaterial)
                    VStack(spacing: 16) {
                        if let wifi {
                            WiFiProgress(session:wifi)
                        } else if let meter {
                            TimelineView(.periodic(from:.now,by:0.15)) { _ in
                                TransferPanel(reading:meter.reading,uploading:uploading)
                            }
                        } else {
                            ProgressView()
                            Text(activity)
                        }
                        if resumable{Text("اختر النسخة نفسها لاحقاً لإكمال التنزيل.").foregroundStyle(.secondary)}
                        HStack{
                            if backgroundAllowed{
                                Button("متابعة بالخلفية"){showProgress=false}.deskButtons(primary:true)
                            }
                            if !committing{
                                Button(resumable ? "إيقاف مؤقت":"إلغاء",action:cancelOperation).keyboardShortcut(.cancelAction)
                            }
                        }
                    }
                }
            }
        }
        .onAppear { if !started { started = true; resume() } }
        .alert("استيراد نسخة جديدة؟",isPresented:Binding(get:{ pending != nil },set:{ if !$0 { pending = nil } }),presenting:pending) { action in
            Button("استيراد") { action() }
            Button("إلغاء",role:.cancel) {}
        } message: { _ in Text("ستُستبدل النسخة المحلية الوحيدة بعد نجاح التحقق. لا يمكن التراجع. تبقى الملفات الأصلية كما هي.") }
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
            }.progressViewStyle(WorkProgressStyle(activity:windowWork))
        }
        .onReceive(NotificationCenter.default.publisher(for:.showAbout)){_ in
            guard !AppLock.shared.locked,NSApp.keyWindow is PayrollFrame,
                  NSApp.keyWindow?.attachedSheet==nil else{return}
            preferences = .updates
        }
        .onReceive(NotificationCenter.default.publisher(for:.quickBackup)){event in
            guard !AppLock.shared.locked,let incoming=event.userInfo?["incoming"] as? Bool,
                  quickBackup==nil,!managing,preferences==nil,!savingLocally else{return}
            guard loading==nil else{showProgress=true;return}
            quickChoice=nil
            if incoming{quickBackup=QuickRoute(mode:.receive)}
            else if !demoMode,snapshot != nil,let current=history.current{
                quickBackup=QuickRoute(mode:.send(current.label))
            }
        }
        .sheet(item:$quickBackup,onDismiss:finishQuickBackup){route in quickPanel(route)}
        .alert("استيراد النسخة المستلمة؟",isPresented:Binding(get:{ received != nil },set:{ if !$0 { received = nil } }),presenting:received) { item in
            Button("استيراد") {
                run("جارٍ حفظ النسخة المستلمة…") {
                    defer { withExtendedLifetime(item) {} }
                    try await install(item.copy.url,name:"الواي فاي · " + String(item.summary.prefix(while:{ $0 != "\n" })))
                }
            }
            Button("إلغاء",role:.cancel) {}
        } message: { item in
            Text(item.summary + (history.current == nil ? "" : "\nستُستبدل النسخة المحلية الوحيدة بعد التحقق. لا يمكن التراجع."))
        }
        .sheet(item:$driveList) { list in
            CloudPanel(list:list,select:{point in
                driveList=nil
                confirm{fetch(list,point)}
            },close:{driveList=nil})
        }
        .alert("رفع نسخة كاملة إلى OneDrive؟",isPresented:$uploadPrompt,presenting:history.current){current in
            Button("رفع النسخة"){upload(current)}
            Button("إلغاء",role:.cancel){}
        }message:{current in
            Text("ستصبح هذه النسخة الأحدث على OneDrive. يحتفظ التطبيق هناك بآخر نسختين وينظّف النسخ الأقدم بعد نجاح الرفع.\n"+current.label)
        }
        .alert("تعذّر إكمال العملية", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
            if let direction=retryCloud{
                Button("إعادة المحاولة"){retryTransfer(direction,false)}
                Button("إعادة ربط الحساب"){retryTransfer(direction,true)}
            }
            Button("إغلاق",role:.cancel){failure=nil;retryCloud=nil}
        } message: { Text(failure ?? "") }
        .onReceive(NotificationCenter.default.publisher(for:PayrollStore.writing).receive(on:RunLoop.main)){event in
            guard event.object as? URL == store.root,let active=event.userInfo?["active"] as? Bool else{return}
            savingLocally=active
        }
        .onDisappear { loading?.cancel(); wifi?.cancel(); received = nil; signIn?.cancel(); started = false; snapshot = nil; driveList = nil }
    }

    private func run(_ message:String,kind:TransferContext.Kind = .restore,_ operation:@escaping @MainActor () async throws -> Void) {
        guard loading == nil else { return }
        retryCloud=nil
        activity=message;operationKind=kind;showProgress=false
        loading = Task { @MainActor in
            defer {
                loading=nil;signIn=nil;meter=nil;uploading=false;resumable=false;pauseRequested=false
                operationKind=nil;showProgress=false;committing=false
            }
            do {
                try await operation()
            }catch {
                if Task.isCancelled || error is CancellationError {
                    if pauseRequested{notice="توقف التنزيل. اختر النسخة نفسها لاستئناف الجزء المحفوظ."}
                    return
                }
                let problem:String
                if let auth = error as? OneDriveAuthorizationReplyError { problem = auth.message }
                else if error is URLError { problem = "تعذّر الاتصال. تحقق من الإنترنت وأعد المحاولة، أو افتح ملف ZIP محلياً." }
                else { problem = (error as? LocalizedError)?.errorDescription ?? "تحقق من اكتمال ملف ZIP ومن توفر مساحة على الجهاز." }
                failure=problem
            }
        }
    }

    private func transfer(host:Bool,address:String,source:LocalRevision?,quick:QuickRoute?=nil) {
        let db = store,expected=history.current?.id
        run(source==nil ? "جارٍ تجهيز الاستلام…":"جارٍ تجهيز النسخة للإرسال…",kind:source==nil ? .receive:.send) {
            defer{if let quick,quickBackup===quick{quickBackup=nil}}
            showProgress=host && quick==nil
            let copy = try TemporaryBackup()
            defer { withExtendedLifetime(copy) {} }
            if let source { try await background { _ = try db.exportBackup(source,to:copy.url) } }
            try Task.checkCancellation()
            let session = quick?.session ?? WiFiSession(send:source != nil)
            wifi = session
            defer { wifi = nil }
            try await withTaskCancellationHandler {
                try await background { try session.transfer(host:host,address:address,file:copy.url) }
            } onCancel: { session.cancel() }
            wifi = nil
            if let quick,quickBackup===quick{quickBackup=nil}
            try Task.checkCancellation()
            if source != nil {
                notice="استلم الجهاز الآخر الملف وتحقق من بصمته. أكمل الاستيراد عليه."
            } else {
                activity = "جارٍ فحص النسخة المستلمة ومرفقاتها…"
                let verified = try await background { try ReceivedBackup.verified(copy) }
                try Task.checkCancellation()
                try await waitForWorkspace()
                guard history.current?.id==expected else{throw DriveIssue("تغيّرت البيانات أثناء الاستلام. أعد النقل بعد مراجعة التعديلات المحلية.")}
                received = verified
            }
        }
    }

    private func retryTransfer(_ uploadDirection:Bool,_ reconnect:Bool){
        failure=nil
        if uploadDirection,let current=history.current{upload(current,reconnect:reconnect)}
        else{cloud(reconnect:reconnect)}
    }
    @MainActor private func connectDrive(_ reconnect:Bool)async throws->DriveClient{
        if !reconnect{
            do{return try await DriveCredential.refresh()}
            catch is DriveIssue{} // Missing or expired session needs interactive sign-in.
        }
        try Task.checkCancellation()
        try await waitForWorkspace()
        guard let window=NSApp.windows.first(where:{$0 is PayrollFrame}) ?? NSApp.mainWindow else{throw DriveIssue("اختر نافذة محاسبي وأعد المحاولة.")}
        let auth=MacSignIn(window:window)
        signIn=auth
        defer{signIn=nil}
        let (token,refresh)=try await auth.login(link:true)
        guard let refresh,!refresh.isEmpty else{throw DriveIssue("تعذّر حفظ ربط Microsoft.")}
        try DriveCredential.set(refresh)
        return DriveClient(token:token)
    }
    private func upload(_ current:LocalRevision,reconnect:Bool=false){
        let db=store
        run("جارٍ الاتصال بـ OneDrive…",kind:.upload){
            retryCloud=true
            let client=try await connectDrive(reconnect)
            activity="تجهيز ملف النسخة والتحقق منه…"
            let copy=try TemporaryBackup()
            defer{withExtendedLifetime(copy){}}
            let receipt = try await background{
                try db.exportBackup(current,to:copy.url)
            }
            guard !AppLock.shared.locked,try db.history().current?.id==current.id else{throw DriveIssue("افتح التطبيق وتحقق من البيانات ثم أعد الرفع.")}
            let progress=DriveMeter(total:receipt.bytes)
            try Task.checkCancellation()
            uploading=true;meter=progress;activity="رفع النسخة إلى OneDrive"
            let result=try await DriveWorkspace.call("backup-upload",client:client,stamp:receipt.digest,fields:["local":copy.url.path],meter:progress)
            guard result.status=="uploaded" else{throw DriveIssue.invalid}
            retryCloud=nil
            let changed=history.current?.id != current.id
            let message=changed ? "رُفعت النسخة السابقة. التعديلات الأحدث موجودة على الماك فقط.":"اكتمل رفع النسخة الكاملة إلى OneDrive."
            if changed || result.warning != nil || snapshot==nil{
                notice=[message,result.warning].compactMap{$0}.joined(separator:" ")
            }
        }
    }
    private func cloud(reconnect:Bool=false) {
        run("جارٍ الاتصال بـ OneDrive…",kind:.sync) {
            retryCloud=false
            let client=try await connectDrive(reconnect)
            guard !AppLock.shared.locked else{throw DriveIssue("افتح التطبيق ثم أعد المحاولة.")}
            activity="جارٍ التحقق من قائمة النسخ…"
            let list=try await DriveWorkspace.history(client,stamp:history.current?.digest ?? "")
            try Task.checkCancellation()
            retryCloud=nil
            try await waitForWorkspace()

            driveList=list
        }
    }
    private func fetch(_ list:DriveList,_ point:DrivePoint) {
        let expected=history.current?.id,stamp=history.current?.digest ?? ""
        run("جارٍ تنزيل النسخة…",kind:.download) {
            retryCloud=false
            let progress=DriveMeter(total:point.size)
            meter=progress;resumable=point.format==2
            let part=DrivePart(directory:list.client.directory,point:point)
            try CheckedArchive.checkSpace(for:UInt64(point.size-part.count),at:part.directory)
            progress.reset(part.count)
            let revision=point.sha256==list.points.first?.sha256 && point.at==list.points.first?.at ? list.head:list.points.first?.previous ?? ""
            let result=try await DriveWorkspace.call("backup-download",client:list.client,stamp:stamp,
                fields:["head":list.head,"revision":revision],meter:progress)
            guard result.status=="downloaded",let path=result.file,let receipt=result.transaction,
                  path==list.client.directory.appendingPathComponent("received-"+receipt+".zip").path else{throw DriveIssue.invalid}
            let file=URL(fileURLWithPath:path)
            defer{try? FileManager.default.removeItem(at:file)}
            resumable=false
            activity="التحقق من بصمة النسخة…"
            try await background{try point.verify(file,meter:progress)}
            meter=nil
            activity="فحص البيانات وتجهيز قاعدة البيانات بالخلفية…"
            let incoming=try await background{
                try PayrollStore.Incoming(file:file,name:"OneDrive · "+point.label,digest:point.sha256)
            }
            try await waitForWorkspace()
            guard history.current?.id==expected else{throw DriveIssue("تغيّرت البيانات أثناء التنزيل. احتفظنا بالتعديلات المحلية. راجع النسخة قبل إعادة الاستيراد.")}
            committing=true;operationKind = .restore
            activity="فحص النسخة وحفظها محلياً…"
            let saved=try await reviewedRestore(incoming,expected:expected)
            apply(saved)
            retryCloud=nil;committing=false;operationKind = .sync;activity="تأكيد الاستلام…"
            showProgress=false
            do{
                let ack=try await DriveWorkspace.call("backup-ack",client:list.client,stamp:point.sha256,fields:["transaction":receipt])
                guard ack.status=="imported" else{throw DriveIssue.invalid}

            }catch{notice="تم الاستيراد على الماك وتعذّر تأكيد الاستلام."}
        }
    }
    private var storageMenu:some View{
        Menu{
            if let current=history.current{
                Button("OneDrive…"){uploadPrompt=true}
                Button("محلي…"){export(current)}
                Button("عبر الواي فاي…"){quickBackup=QuickRoute(source:current)}
                Divider()
                Text(current.label)
            }
        }label:{Label("رفع نسخة",systemImage:"square.and.arrow.up")}
        .fixedSize().disabled(loading != nil || demoMode || history.current==nil)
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
        if history.current?.id != session.history.current?.id {
            RecentReports.shared.clear()
            PDFPreviewHost.clearIdle()
            StatementPrinter.clearIdle()
            ReportSession.shared.trim()
        }
        if loading==nil{retryCloud=nil}
        history = session.history
        snapshot = session.snapshot
        demoMode = false
        generation = UUID()
        if session.rebuilt { notice = "أُعيد بناء قاعدة البيانات من النسخة المحلية بعد التحقق من سلامتها." }
    }
    private func resume(manage:Bool = false) {
        let db = store
        run("جارٍ فتح البيانات المحفوظة…",kind:.open) {
            if let saved=try? db.history() {history=saved}
            if let session = try await background({try db.resume()}) { apply(session); if manage { managing = true } }
        }
    }
    private func export(_ revision:LocalRevision) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.zip]
        panel.nameFieldStringValue = "نسخة الرواتب.zip"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let db = store
        run("جارٍ تصدير النسخة والتحقق منها…",kind:.export) {
            try await background { _ = try db.exportBackup(revision,to:url) }
            notice="تم تصدير النسخة والتحقق من تطابق محتوياتها."
        }
    }
    private func preview(_ url:URL) {
        run("جارٍ فتح البيانات التجريبية…") {
            targetMonth = ""; showStaff = false; targetBooks=nil
            snapshot = try await background { try PayrollSnapshot.open(url) }
            demoMode = true
            generation = UUID()
        }
    }
    private func reviewedRestore(_ incoming:PayrollStore.Incoming,expected:UUID?) async throws -> LocalSession {
        let db=store, current=history.current
        guard current?.id == expected else { throw StoreProblem.busy }
        let review=try await background { try db.reviewTrust(incoming,current:current) }
        try Task.checkCancellation()
        if review.needsDecision {
            guard !AppLock.shared.locked else { throw CancellationError() }
            let alert=NSAlert()
            alert.alertStyle = .warning
            alert.messageText=review.title
            alert.informativeText=review.summary
            let scroll=NSScrollView(frame:NSRect(x:0,y:0,width:460,height:240))
            scroll.hasVerticalScroller=true
            scroll.borderType = .bezelBorder
            let text=NSTextView(frame:NSRect(origin:.zero,size:scroll.contentSize))
            text.isEditable=false
            text.isVerticallyResizable=true
            text.autoresizingMask=[.width]
            text.textContainer?.widthTracksTextView=true
            text.textContainerInset=NSSize(width:10,height:8)
            text.string=review.details
            text.font = .systemFont(ofSize:14)
            text.alignment = .right
            scroll.documentView=text
            alert.accessoryView=scroll
            alert.addButton(withTitle:"إلغاء الاسترجاع")
            alert.addButton(withTitle:"حفظ نسخة حالية أولاً")
            alert.addButton(withTitle:"استرجاع رغم الفروقات").hasDestructiveAction=true
            let decision=alert.runModal()
            guard !AppLock.shared.locked else { throw CancellationError() }
            if decision == .alertSecondButtonReturn, let current {
                let panel=NSSavePanel()
                panel.allowedContentTypes=[.zip]
                panel.nameFieldStringValue="محاسبي قبل الاسترجاع - "+String(UUID().uuidString.prefix(8))+".zip"
                panel.message="اختر اسماً جديداً لحفظ بيانات الماك الحالية. إلغاء الحفظ يوقف الاسترجاع."
                guard panel.runModal() == .OK, let url=panel.url else { throw CancellationError() }
                activity="جارٍ حفظ النسخة الحالية والتحقق منها…"
                try await background {
                    _ = try db.exportBackup(current,to:url,requireNew:true)
                }
                try Task.checkCancellation()
                guard !AppLock.shared.locked else { throw CancellationError() }
                let saved=NSAlert()
                saved.messageText="حُفظت النسخة الحالية وتحقّقنا منها"
                saved.informativeText=url.path+"\nهل تريد الآن استرجاع النسخة المختارة؟"
                saved.addButton(withTitle:"إلغاء الاسترجاع")
                saved.addButton(withTitle:"متابعة الاسترجاع").hasDestructiveAction=true
                guard saved.runModal() == .alertSecondButtonReturn, !AppLock.shared.locked else { throw CancellationError() }
            } else if decision != .alertThirdButtonReturn { throw CancellationError() }
        }
        try Task.checkCancellation()
        return try await background { try db.accept(incoming,expected:expected,reviewedDigest:current?.digest) }
    }

    private func install(_ url:URL,name:String) async throws {
        activity = "جارٍ فحص النسخة وحفظ البيانات على الماك…"
        let id = history.current?.id
        let incoming=try await background { try PayrollStore.Incoming(file:url,name:name) }
        let installed=try await reviewedRestore(incoming,expected:id)
        apply(installed)
    }
}

private extension Desk {
    var scope: String {
        switch self {
        case .funding,.variance: "وفق المصروفات المعتمدة المحفوظة"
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

private struct WorkMonthMenu: View {
    let months: [String]
    @Binding var month: String

    var body: some View {
        Menu {
            Picker("شهر العمل", selection: $month) {
                ForEach(months, id: \.self) { Text($0).tag($0) }
            }.pickerStyle(.inline)
        } label: {
            HStack(spacing: 7) {
                Image(systemName: "calendar").font(.system(size: 15, weight: .medium))
                    .foregroundStyle(DeskPalette.accent)
                Text(month.isEmpty ? "اختر الشهر" : month)
                    .font(.system(size: 13, weight: .semibold)).monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.85)
                    .frame(maxWidth: .infinity)
                Image(systemName: "chevron.down").font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 12)
            .frame(width: 172, height: 32)
            .contentShape(Capsule())
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
        .background { DeskGlass(shape: Capsule(style: .circular)) }
        .accessibilityLabel("شهر العمل").accessibilityValue(month)
        .help("تغيير شهر العمل")
    }
}

private struct PayrollBrowser: View {
    let demoMode:Bool
    let snapshot: PayrollSnapshot
    @AppStorage("deskTheme") private var theme = 0
    private var tableStyle=DeskTableStyle()
    @AppStorage("deskPins") private var pinned = Desk.defaults.map(\.rawValue).joined(separator:",")
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @LocalState private var month: String
    @LocalState private var compare: String
    @LocalState private var page: Desk = .home
    @LocalState private var approvalHistory = false
    @LocalState private var columns: NavigationSplitViewVisibility = .all
    @LocalState private var query = ""
    @FocusState private var searching: Bool
    @LocalState private var selection: Int?
    @LocalState private var inspectedID: Int?
    @LocalState private var rows: [DeskLine] = []
    @LocalState private var total: String?
    @LocalState private var retryReport=0
    @LocalState private var reportFailure:String?
    @LocalState private var contractMonth=""
    let contractSaved:(LocalSession,String,Desk)->Void
    // PayrollBrowser is recreated with each installed revision.
    @LocalState private var bankViews=BankViews()
    @LocalState private var archiveCatalog=ArchiveCatalog()
    // Scoped to the active revision. Rebuilding PayrollBrowser drops this cache.
    @LocalState private var letterLibrary:LetterLibrary?
    @LocalState private var recentReports=[Desk:(Request,[DeskLine],String?)]()
    @LocalState private var loaded: Request?
    @LocalState private var preview: PreviewRequest?
    private struct Request: Equatable { let page:Desk, month:String, compare:String, query:String, rank:String, retry:Int }
    private var request: Request { Request(page:page,month:month,compare:compare,query:query,rank:rankFilter,retry:retryReport) }
    private var pins: [Desk] { HomePins.decode(pinned) }
    private var background: Color { DeskPalette.paper }
    private var surface: Color { DeskPalette.surface }
    private var selected: DeskLine? {
        guard let selection, inspectedID == selection, loaded == request else { return nil }
        if rows.indices.contains(selection), rows[selection].id == selection { return rows[selection] }
        return rows.first { $0.id == selection }
    }
    let revision:LocalRevision?
    @LocalState private var person:PersonRequest?
    @LocalState private var findingPerson=false
    @LocalState private var personDirectory:[PersonMatch]?
    private func togglePersonSearch(){
        guard !AppLock.shared.locked,NSApp.modalWindow==nil,NSApp.keyWindow?.attachedSheet==nil else{return}
        searching=false
        findingPerson.toggle()
    }
    private var canOpenPerson:Bool { [.salary,.people].contains(page) }
    private func openPerson(_ line:DeskLine) {
        guard canOpenPerson, !line.first.isEmpty else { return }
        person = PersonRequest(name:line.first,month:month,page:page,revision:revision)
    }
    @LocalState private var standardBooks=false
    @LocalState private var overview:MonthlyOverview?
    @LocalState private var rankFilter=""
    @LocalState private var auditCategory=""
    private let deductionPeriods:DeductionRegister.Periods
    @Binding var bankTab:BankStatement.Tab
    let manage:()->Void
    let backupTools:AnyView
    let openSettings:((SettingsShortcut)->Void)?
    let bookSaved:(LocalSession,String,Bool)->Void
    init(snapshot: PayrollSnapshot,demoMode:Bool,revision:LocalRevision?,preferred:String,staff:Bool,books:Bool?,contractTarget:Desk?,bankTab:Binding<BankStatement.Tab>,manage:@escaping ()->Void,backupTools:AnyView,openSettings:((SettingsShortcut)->Void)?=nil,contractSaved:@escaping(LocalSession,String,Desk)->Void,bookSaved:@escaping(LocalSession,String,Bool)->Void) {
        self.demoMode=demoMode
        self._bankTab=bankTab
        self.manage=manage
        self.backupTools=backupTools
        self.openSettings=openSettings
        self.contractSaved=contractSaved
        self.bookSaved=bookSaved
        _standardBooks=State(initialValue:books ?? false)
        deductionPeriods = .init(snapshot.stats[.deduction] ?? [:])
        self.revision = revision
        self.snapshot = snapshot
        _page = State(initialValue:(contractTarget ?? (books != nil ? .custom : (staff ? .people : TableAppearance.initial))).registerDestination)
        let latest = snapshot.months.contains(preferred) ? preferred : snapshot.months.first { snapshot.stats[.salary]?[$0] != nil || snapshot.stats[.deduction]?[$0] != nil } ?? snapshot.months.first ?? ""
        _month = State(initialValue:latest)
        _contractMonth = State(initialValue:contractTarget == .contracts ? preferred:"")
        _compare = State(initialValue:snapshot.months.first { $0 != latest } ?? "")
    }

    private func navigate(_ destination:Desk) {
        let dest = destination.registerDestination
        findingPerson=false
        if dest == .settings,let openSettings {openSettings(.all);return}
        if dest != .bank{bankTab = .statement}
        rankFilter=""
        auditCategory=""
        selection = nil
        inspectedID = nil
        query = ""
        approvalHistory = false
        page = dest
        if let cached=recentReports[dest],cached.0==request{
            rows=cached.1;total=cached.2;loaded=cached.0;reportFailure=nil
        }
    }
    private func pin(_ dest:Desk) {
        let list = pins.contains(dest) ? pins.filter { $0 != dest } : pins+[dest]
        pinned = list.map(\.rawValue).joined(separator:",")
    }
    private var sectionPage:Desk{DeskSidebar.parent(page)}
    private var sidebar:some View{
        DeskSidebar(selected:sectionPage,navigate:navigate,openSettings:openSettings,findPerson:togglePersonSearch)
    }
    @LocalState private var accountRoute:AccountRoute?
    @LocalState private var accountSession:LocalSession?
    private var accountActions:some View {
        HStack(spacing:10){
            Menu {
                Button("استيراد Excel…"){accountRoute = .tool("importAccounts")}
                Button(query.isEmpty ? "تصدير Excel…":"تصدير نتائج البحث إلى Excel…"){accountRoute = .tool("exportAccounts")}
                    .disabled(loaded != request || rows.isEmpty)
                Button("معاينة وطباعة…"){accountRoute = .tool("print")}.keyboardShortcut("p")
                    .disabled(loaded != request || rows.isEmpty)
                Divider()
                Button("حساب الدافع…"){accountRoute = .tool("payer")}
                Button("تصفير حساب…"){accountRoute = .tool("zero")}
            } label:{Label("المزيد",systemImage:"ellipsis.circle")}.fixedSize()
            Button {accountRoute = .editor("")} label:{Label("إضافة حساب",systemImage:"plus").fontWeight(.semibold)}
                .deskButtons(primary:true).fixedSize()
        }.controlSize(.large)
    }
    @ViewBuilder private func accountSheet(_ route:AccountRoute)->some View {
        switch route {
        case .editor(let name):
            AccountEditor(entity:name,revision:revision,latest:$accountSession)
        case .tool(let op):
            FinanceDesk(section:.accounts,month:month,original:revision,latest:$accountSession,
                        initialCommand:["payer","zero"].contains(op) ? FinanceCommand(op):nil,
                        accountTool:op,accountNames:Set(rows.map(\.first)),accountQuery:query)
        }
    }
    private var workSearch: some View {
        HStack(spacing:6) {
            Image(systemName:"magnifyingglass").foregroundStyle(.secondary)
            TextField(page == .directory ? "بحث في الكشوف" : page == .archive ? "بحث في الكتب والصور" : page == .refunds ? "بحث بالمصدر أو المستفيد أو التاريخ" : "بحث في السجلات",text:$query)
                .textFieldStyle(.plain).focused($searching)
                .onExitCommand { if query.isEmpty {searching=false} else {query=""} }
            if !query.isEmpty {
                Button { query = ""; searching = true } label: { Image(systemName:"xmark.circle.fill") }
                    .buttonStyle(.plain).accessibilityLabel("مسح البحث")
            }
        }.padding(.horizontal,10).padding(.vertical,7)
            .frame(minWidth:115,maxWidth:300).background { DeskGlass(shape: Capsule(style: .circular)) }
            .background(Button("بحث"){searching = true}.keyboardShortcut("f").hidden())
    }
    private var workMonthPicker: some View {
        WorkMonthMenu(months: snapshot.months, month: $month)
    }
    private var workBar: some View {
        HStack(spacing:12) {
            if Desk.reports.contains(sectionPage) && !DeskSidebar.sections.contains(sectionPage) && !pins.contains(sectionPage) {
                Button { navigate(.directory) } label: { Image(systemName:"chevron.backward") }
                    .help("العودة إلى دليل الكشوف").accessibilityLabel("العودة إلى دليل الكشوف")
            }
            if page == .accounts {
                AccountBadge(icon:"creditcard.fill")
                VStack(alignment:.leading,spacing:1){
                    Text(page.title).font(.title.bold())
                    Text("دليل الجهات المستفيدة").foregroundStyle(.secondary).lineLimit(1)
                }
            } else {Text(page.title).font(.title2.bold()).lineLimit(2).minimumScaleFactor(0.8)}
            Spacer(minLength:0)
            if columns == .detailOnly{
                Button(action:togglePersonSearch){Image(systemName:"magnifyingglass.circle")}
                    .buttonStyle(.plain).font(.title2).help("بحث شامل عن منتسب  ⌘F")
                TransferControl(compact:true)
            }
            if page == .accounts,revision != nil {accountActions}
            if page != .deduction && page != .home && page != .settings && page != .audit && page != .tax && page != .leave && (page != .trust || revision == nil) && page != .accounts && page != .adasa {
                workSearch
            }
            if page != .refunds && page != .leave && (page != .trust || revision == nil) && page != .deduction && page != .contracts && !(page == .archive && revision != nil) && (!page.global || page == .custom) && !snapshot.months.isEmpty {
                workMonthPicker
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
                    else if page == .adasa { AdasaMainView(model: .shared) }
                    else if page == .directory { directory }
                    else if page == .settings { settings }
                    else if page == .trust,let revision {
                        FinanceDesk(section:.trust,month:month,original:revision,latest:Binding(get:{nil},set:{next in
                            if let next{contractSaved(next,month,.trust)}
                        }),embedded:true)
                    }
                    else if page == .leave {
                        FinanceDesk(section:.leave,month:"",original:revision,latest:Binding(get:{nil},set:{next in
                            if let next { personDirectory=nil; contractSaved(next,month,.leave) }
                        }),embedded:true).id(revision?.id)
                    }
                    else if page == .tax {
                        FinanceDesk(section:.tax,month:month,original:revision,latest:Binding(get:{nil},set:{next in
                            if let next{contractSaved(next,month,.tax)}
                        }),embedded:true).id(month)
                    }
                    else if page == .food {
                        FoodDesk(month:month,revision:revision,query:$query,saved:contractSaved).id(month)
                    }
                    else if page == .bank {
                        BankStatement(revision:revision,month:month,query:query,saved:contractSaved,tab:$bankTab,cached:bankViews)
                            .onChange(of:bankTab){query=""}
                    }
                    else if page == .archive,let revision {
                        ArchiveDesk(revision:revision,month:month,months:snapshot.months,query:query,catalog:archiveCatalog){next,label in contractSaved(next,label,.archive)}.id(revision.id)
                    }
                    else if page == .audit {
                        FinanceDesk(section:.audit,month:month,original:revision,latest:.constant(nil),initialCategory:auditCategory,embedded:true,profile:{ name in
                            person=PersonRequest(name:name,month:month,page:.audit,revision:revision)
                        }).id(month)
                    }
                    else if page == .contracts {
                        ContractDesk(revision:revision,month:contractMonth.isEmpty ? month:contractMonth,query:query){next,label in contractSaved(next,label,.contracts)}
                    }
                    else { report }
                }
                .workspaceBounds()
                .id(sectionPage).transition(.opacity)
            }
            .animation(reduceMotion ? nil : .easeOut(duration:0.16),value:sectionPage)
            .background(background)
            .background {
                Group {
                    Button("الرئيسية") { navigate(.home) }.keyboardShortcut("1")
                    Button("دليل الكشوف") { navigate(.directory) }.keyboardShortcut("2")
                    Button("الإعدادات") { navigate(.settings) }.keyboardShortcut(",")
                }.hidden()
            }
        }
        .background {
            SidebarControl(collapsed:columns == .detailOnly,demoMode:demoMode) {
                withAnimation(reduceMotion ? nil : .easeInOut(duration:0.18)) {
                    columns = columns == .detailOnly ? .all : .detailOnly
                }
            }.frame(width:0,height:0)
        }
        .disabled(findingPerson).accessibilityHidden(findingPerson)
        .overlay {
            if findingPerson {
                PersonSearch(snapshot:snapshot,directory:$personDirectory,close:{findingPerson=false}) { match,source in
                    findingPerson=false
                    person=PersonRequest(name:match.name,month:month,page:source == .leave ? .leave:.home,revision:revision,
                                         leave:match.leave,leaveOnly:match.sources == [.leave])
                }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for:.findPerson)){_ in togglePersonSearch()}
        .onReceive(AppLock.shared.$locked){locked in
            if locked {findingPerson=false;personDirectory=nil}
        }
        .onChange(of:month) { _,value in
            auditCategory=""
            if value == compare { compare = snapshot.months.first { $0 != value } ?? "" }
        }
        .onReceive(NotificationCenter.default.publisher(for:.goToDesk)){event in
            if let name=event.object as? String,let dest=Desk(rawValue:name),DeskSidebar.sections.contains(dest){navigate(dest)}
        }
        .onReceive(NotificationCenter.default.publisher(for:.trimPayrollCaches)){_ in
            recentReports.removeAll()
            if !findingPerson {personDirectory=nil}
            if page != .bank{bankViews=BankViews()}
            if page != .archive{archiveCatalog=ArchiveCatalog()}
        }
        .task(id:request) { await reload(request) }
        .sheet(item:$accountRoute,onDismiss:{
            if let session=accountSession {
                accountSession=nil
                contractSaved(session,month,.accounts)
            }
        }) { route in
            accountSheet(route).environment(\.layoutDirection,.rightToLeft).environment(\.locale,Locale(identifier:"ar_IQ"))
        }
        .sheet(item:$person) { request in
            PersonWindow(request:request,saved:{session in
                person=nil
                contractSaved(session,month,page)
            })
        }
        .sheet(item:$preview) { PDFSheet(request:$0) }
    }

    private func reload(_ req:Request) async {
        guard !Task.isCancelled,req==request else{return}
        selection = nil
        inspectedID = nil
        if (req.page == .transfers && revision != nil && !approvalHistory) || [.deduction,.history,.individual,.audit,.refunds].contains(req.page) || ([Desk.archive,.trust].contains(req.page) && revision != nil) || [.home,.directory,.settings,.custom,.contracts,.bank,.food,.tax,.leave,.adasa].contains(req.page) { rows = []; loaded = nil; return }
        if let cached=recentReports[req.page],cached.0==req{
            rows=cached.1;total=cached.2;loaded=req;reportFailure=nil
            return
        }
        if !req.query.isEmpty { try? await Task.sleep(for:.milliseconds(100)) }
        guard !Task.isCancelled else { return }
        let job = Task.detached(priority:.userInitiated) { [snapshot] in
            let rank:String? = req.rank.isEmpty ? nil : (req.rank == "رتبة غير مسجلة" ? "" : req.rank)
            let lines = try snapshot.report(req.page,month:req.month,compare:req.compare,query:req.query,rank:rank)
            var amount: String?
            if req.page == .salary, !lines.isEmpty {
                if let sum=try DeskLine.reportTotal(lines,page:req.page) {
                    amount=DeskLine.money(sum) + " د.ع"
                } else {amount="مبالغ ناقصة"}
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
        if req.query.isEmpty && req.rank.isEmpty && [.transfers,.deferred,.accounts].contains(req.page){
            recentReports[req.page]=(req,result.0,result.1)
        }
        rows = result.0
        total = result.1
        loaded = req
    }

    private var home: some View {
        ScrollView {
            VStack(alignment:.leading,spacing:13) {
                HomeOverview(salary:snapshot.stats[.salary]?[month],cuts:snapshot.stats[.deduction]?[month],
                             month:month,revision:revision,cached:$overview,
                             open:{destination,filter in
                    navigate(destination)
                    if destination == .audit{auditCategory=filter}else if destination == .salary{rankFilter=filter}else{query=filter}
                },manage:manage).id(month)
                DisclosureGroup("الأشهر المتاحة"){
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
                }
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
                            .foregroundStyle(pins.contains(item) ? DeskPalette.accent : Color.secondary)
                            .frame(width:26,height:30)
                    }.buttonStyle(.borderless).help(pins.contains(item) ? "إلغاء التثبيت" : "تثبيت في الرئيسية")
                }.padding(.horizontal,14).background { DeskGlass(shape: RoundedRectangle(cornerRadius:15), color:item.color) }
            }
        }
    }
    private var directory: some View {
        let items = HomePins.directoryItems.filter { query.isEmpty || PayrollSnapshot.key($0.title).contains(PayrollSnapshot.key(query)) }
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
        MacPreferences(snapshot:snapshot,revision:revision,lock:.shared,tools:AnyView(
            HStack{
                backupTools
                Spacer()
                Button("استيراد بيانات",action:manage)
            }
        ))
    }
    private var report: some View {
        VStack(alignment:.leading,spacing:12) {
            if Desk.transferPages.contains(page) {
                DeskTabs("عرض", selection: Binding(get:{page},set:navigate), options: Desk.transferPages.map { ($0, $0 == .transfers ? "الدفعة الشاملة" : $0.title) })
            }
            if page == .deduction {
                DeductionRegister(periods:deductionPeriods,revision:revision,query:$query,
                    saved:{next in contractSaved(next,month,page)},profile:{name,period in
                        person=PersonRequest(name:name,month:period,page:page,revision:revision)
                    }).id(revision?.id)
            } else if page == .transfers, let revision, !approvalHistory {
                HStack {
                    Label("كتب الدفعة وملفاتها",systemImage:"doc.on.doc").font(.headline)
                    Spacer()
                    Button("سجل الاعتمادات") { query=""; approvalHistory=true; retryReport += 1 }
                    FinanceButton(page:.transfers,month:month,revision:revision,saved:contractSaved)
                        .id(month).disabled(month.isEmpty)
                }
                if month.isEmpty {
                    ContentUnavailableView("اختر شهر الدفعة",systemImage:"calendar")
                } else {
                    FinanceDesk(section:.transfers,month:month,original:revision,latest:Binding(get:{nil},set:{next in
                        if let next {contractSaved(next,month,.transfers)}
                    }),embedded:true,transferQuery:query)
                    .id(month).frame(maxWidth:.infinity,maxHeight:.infinity)
                }
            } else if page == .refunds {
                if let revision {
                    RefundRegister(revision:revision,months:snapshot.months.filter{snapshot.stats[.salary]?[$0] != nil},query:query) { session in
                        contractSaved(session,month,.refunds)
                    }.id(revision.id)
                } else {
                    ContentUnavailableView("افتح نسخة محفوظة لعرض دفعات الإعادة",systemImage:"tray")
                }
            } else if page == .custom {
                LetterDesk(revision:revision,month:month,query:query,saved:{next,builtin in bookSaved(next,month,builtin)},builtins:$standardBooks,snapshot:snapshot,library:$letterLibrary).id(month)
            } else {
            HStack {
                if page == .accounts {
                    HStack(spacing:8){
                        Image(systemName:"magnifyingglass").foregroundStyle(.secondary)
                        TextField("بحث بالجهة أو الفرع أو الآيبان أو رمز المصرف",text:$query)
                            .textFieldStyle(.plain).focused($searching)
                            .onExitCommand {if query.isEmpty {searching=false}else{query=""}}
                        if !query.isEmpty {
                            Button{query="";searching=true}label:{Image(systemName:"xmark.circle.fill")}
                                .buttonStyle(.plain).accessibilityLabel("مسح البحث")
                        }
                    }.padding(10).frame(maxWidth:380).background { DeskGlass(shape: Capsule(style: .circular)) }
                     .background(Button("بحث"){searching=true}.keyboardShortcut("f").hidden())
                }
                if page == .transfers && approvalHistory {
                    Button("رجوع إلى كتب الدفعة") { query=""; approvalHistory=false; retryReport += 1 }
                }
                if [.csv,.zero,.deferred,.trust].contains(page),let revision,page.global || !month.isEmpty || page.hasLedger {
                    FinanceButton(page:page,month:month,revision:revision,saved:contractSaved).id(page.rawValue+month)
                }
                if page == .grouped, let revision, !month.isEmpty {
                    DirectorateExportButton(month:month,revision:revision).id(month+revision.id.uuidString)
                } else if [.funding,.variance,.command,.health,.fund].contains(page),!month.isEmpty,page != .variance || !compare.isEmpty {
                    ReportButton(title:page == .variance ? "كشف المقارنة" : "كشف الشهر الكامل",request:.init(kind:page.rawValue,month:month,revision:revision,compare:compare))
                        .id(page.rawValue+month+compare)
                        .help("يضم كل قيود الكشف بغض النظر عن البحث")
                } else if page != .accounts {Text(page.scope).font(.callout).foregroundStyle(.secondary)}
                Spacer()
                if page == .variance && snapshot.months.count > 1 {
                    DeskChoice("مقارنة مع", selection:$compare) {
                        ForEach(snapshot.months.filter { $0 != month },id:\.self) { Text($0).tag($0) }
                    }.fixedSize()
                }
                if page == .salary && !rankFilter.isEmpty {
                    Button { rankFilter="" } label: { Label(rankFilter,systemImage:"xmark.circle") }
                        .help("إلغاء تصفية الرتبة")
                }
                if loaded == request,let total {
                    Text("مجموع النتائج   "+total).font(.headline).monospacedDigit().textSelection(.enabled).layoutPriority(1)
                }
                if loaded == request { Text((page == .accounts ? "الحسابات  ":"السجلات  ")+String(rows.count)).monospacedDigit().foregroundStyle(.secondary) }
            }
            if loaded != request { ProgressView().frame(maxWidth:.infinity,maxHeight:.infinity) }
            else if let reportFailure {
                ContentUnavailableView {
                    Label("تعذّر فتح السجلات",systemImage:"exclamationmark.triangle")
                } description: {
                    Text(reportFailure)
                } actions: {
                    Button("إعادة المحاولة") { retryReport += 1 }
                }
            }
            else if rows.isEmpty {
                if !query.isEmpty || !rankFilter.isEmpty {
                    ContentUnavailableView {
                        Label("لا توجد نتائج مطابقة",systemImage:"magnifyingglass")
                    } actions: {
                        Button("مسح البحث والمرشّحات") { query="";rankFilter="";searching=true }
                    }
                } else {
                    ContentUnavailableView("لا توجد سجلات",systemImage:page.icon,
                        description:Text(page.global || month.isEmpty ? "لا توجد بيانات لهذا القسم في النسخة الحالية." : "لا توجد بيانات لشهر "+month+". اختر شهراً آخر."))
                }
            } else {
                GeometryReader { geometry in
                    let size = geometry.size
                    let side = size.width >= 935 && size.height >= 325
                    let layout = side ? AnyLayout(HStackLayout(alignment:.top,spacing:12)) : AnyLayout(VStackLayout(spacing:10))
                    layout {
                        ledger.workspaceBounds()
                        if let selected {
                            inspector(selected,compact:!side)
                                .frame(width:side ? (page == .transfers ? min(350,size.width*0.30) : min(315,size.width*0.25)) : nil,
                                       height:side ? nil : min(page == .transfers ? 225:145,size.height*0.40))
                        }
                    }.frame(width:size.width,height:size.height,alignment:.topLeading).clipped()
                }
            }
            if page == .accounts,revision != nil,!rows.isEmpty,loaded==request {
                Label("انقر مرتين للتعديل أو بالزر الأيمن لعرض الإجراءات",systemImage:"computermouse")
                    .font(.callout).foregroundStyle(.secondary)
            }
            }
        }.frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading).padding(.horizontal,16).padding(.vertical,10)
    }
    private func showDetails(_ line:DeskLine) {
        selection=line.id
        inspectedID=line.id
    }
    private func editAccount(_ line:DeskLine){
        guard page == .accounts,revision != nil,loaded==request,!line.first.isEmpty else{return}
        selection=line.id
        accountRoute = .editor(line.first)
    }
    private func copyIBAN(_ line:DeskLine) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(line.last,forType:.string)
    }
    @ViewBuilder private func rowMenu(_ line:DeskLine) -> some View {
        if page == .accounts,revision != nil {
            Button("تعديل الحساب…",systemImage:"pencil"){editAccount(line)}
        }
        Button(page == .accounts ? "تفاصيل الحساب":"تفاصيل القيد"){showDetails(line)}
        if let pdf=line.pdf{Button("معاينة الكتاب"){preview=PreviewRequest(pdf:pdf,title:line.first,actualSize:page == .transfers)}}
        if canOpenPerson {Button("ملف المنتسب"){openPerson(line)}}
        Divider()
        if page == .accounts && !line.last.isEmpty && line.last != "—" {
            Button("نسخ رقم الآيبان"){copyIBAN(line)}
        }
        if page == .accounts && !line.third.isEmpty && line.third != "—" {
            Button("نسخ رمز SWIFT"){
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(line.third,forType:.string)
            }
        }
        Button("نسخ الصف"){
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString([line.first,line.second,line.third,line.last].joined(separator:"\t"),forType:.string)
        }
    }
    private func fields(_ values:[String],line:DeskLine?=nil,accountWidth:CGFloat?=nil) -> some View {
        let account=accountWidth != nil
        let points=CGFloat(min(17,max(12,tableStyle.size)))
        let usable=max(0,(accountWidth ?? 0)-88)
        let ibanWidth=min(usable*0.42,points*18)
        let chosen=account && line != nil && selection == line?.id
        let bankWidth=min(usable*0.21,points*9.5)
        return HStack(alignment:.center,spacing:10) {
            ForEach(0..<4,id:\.self) { i in
                HStack(spacing:4) {
                    if account && i==0 && line != nil && usable>620 {
                        Image(systemName:"building.columns.fill")
                            .foregroundStyle(chosen ? DeskPalette.accent:Color.secondary)
                            .frame(width:28,height:28).background((chosen ? DeskPalette.accent:Color.secondary).opacity(0.10),in:RoundedRectangle(cornerRadius:8))
                    }
                    if i == 0 && line?.pdf != nil { Image(systemName:"doc.richtext").foregroundStyle(.red) }
                    let text=Text(TableAppearance.display(values[i].orDash,eastern:tableStyle.eastern && !(page == .accounts && i>=2))).monospacedDigit()
                    if page == .people, i == 3, line != nil, let status = ServiceStatus(summary:values[i]) {
                        ServiceBadge(status:status,compact:true).help(status.title)
                    } else if account && i>=2 {
                        text.font(.system(size:points,weight:i==3 ? .medium:.regular,design:.monospaced)).lineLimit(1).minimumScaleFactor(0.55)
                            .environment(\.layoutDirection,.leftToRight)
                            .help(values[i])
                    } else {
                        text.fontWeight(account && i==0 ? .semibold:nil).fixedSize(horizontal:false,vertical:true)
                            .multilineTextAlignment(i == 3 ? .trailing : .leading)
                    }
                }
                .frame(minWidth:account ? 0 : i == 3 ? 130 : 0,
                       maxWidth:account ? .infinity : i == 1 ? 110 : i == 3 ? 165 : .infinity,
                       alignment:account && i>=2 ? .center : i == 3 ? .trailing : .leading)
                .frame(width:account && i>=2 ? (i==3 ? ibanWidth:bankWidth):nil)
                .contentShape(Rectangle())
                .contextMenu {
                    if let line {
                        rowMenu(line)
                        Button("نسخ قيمة الحقل") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(values[i],forType:.string) }
                    }
                }
            }
            if account {
                if let line {
                    Button{copyIBAN(line)}label:{
                        Image(systemName:"doc.on.doc").foregroundStyle(chosen ? DeskPalette.accent:Color.secondary).frame(width:24,height:24)
                    }.buttonStyle(.plain).help("نسخ رقم الآيبان").accessibilityLabel("نسخ رقم الآيبان")
                     .disabled(line.last.isEmpty || line.last=="—")
                } else {Color.clear.frame(width:24,height:1)}
            }
        }.frame(maxWidth:.infinity).padding(.horizontal,12).contentShape(Rectangle())
    }
    // A SwiftUI scroll surface avoids the native outline view's constraint loop on entry.
    @FocusState private var ledgerFocus:Bool
    private var ledger:some View {
        GeometryReader { area in
            VStack(spacing:0) {
                fields(page.columns,accountWidth:page == .accounts ? area.size.width:nil)
                    .font(.headline).padding(.vertical,9).background(.quaternary.opacity(0.55))
                Divider()
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing:0) {
                            ForEach(rows) { line in
                                fields([line.first,line.second,line.third,line.last],line:line,accountWidth:page == .accounts ? area.size.width:nil)
                                    .font(tableStyle.font)
                                    .padding(.vertical,tableStyle.rowInset)
                                    .frame(minHeight:page == .accounts && !tableStyle.dense ? 50:nil)
                                    .background(selection==line.id ? DeskPalette.selected:Color.clear,
                                                in:RoundedRectangle(cornerRadius:page == .accounts ? 9:0))
                                    .contentShape(Rectangle())
                                    .onTapGesture {ledgerFocus=true;selection=line.id}
                                    .simultaneousGesture(TapGesture(count:2).onEnded {
                                        if page == .accounts {editAccount(line)}
                                        else if let pdf=line.pdf {preview=PreviewRequest(pdf:pdf,title:line.first,actualSize:page == .transfers)}
                                        else {openPerson(line)}
                                    })
                                    .contextMenu {rowMenu(line)}
                                    .accessibilityAddTraits(selection==line.id ? .isSelected:[])
                                    .id(line.id)
                                Divider()
                            }
                        }
                    }
                    .focusable().focused($ledgerFocus)
                    .onMoveCommand { direction in
                        guard !rows.isEmpty, direction == .up || direction == .down else {return}
                        let current=selection.flatMap { id in
                            rows.indices.contains(id) && rows[id].id==id ? id:rows.firstIndex{$0.id==id}
                        }
                        let next=direction == .up ? max(0,(current ?? rows.count)-1):min(rows.count-1,(current ?? -1)+1)
                        selection=rows[next].id
                        proxy.scrollTo(rows[next].id)
                    }
                    .onChange(of:selection) {if inspectedID != selection {inspectedID=nil}}
                    .task(id:area.size) {
                        guard let target=selection else {return}
                        do {try await Task.sleep(for:.milliseconds(80))} catch {return}
                        guard target==selection else {return}
                        proxy.scrollTo(target)
                    }
                }
            }
        }.background(surface,in:RoundedRectangle(cornerRadius:12)).clipShape(RoundedRectangle(cornerRadius:12))
    }
    private func inspector(_ line:DeskLine, compact:Bool) -> some View {
        ScrollView {
            VStack(alignment:.leading,spacing:compact ? 7 : 16) {
                HStack {
                    Text(page == .transfers && line.pdf != nil ? "تفاصيل الكتاب":"تفاصيل القيد").font(.headline)
                    Spacer()
                    if let pdf = line.pdf {
                        Button("معاينة الكتاب") { preview = PreviewRequest(pdf:pdf,title:line.first,actualSize:page == .transfers) }.keyboardShortcut(.defaultAction)
                    }
                    Button { inspectedID = nil } label: { Image(systemName:"xmark.circle") }.buttonStyle(.plain).help("إغلاق التفاصيل").accessibilityLabel("إغلاق التفاصيل")
                }
                Divider()
                if canOpenPerson {
                    Button { openPerson(line) } label: { Label("ملف المنتسب",systemImage:"person.text.rectangle").frame(maxWidth:.infinity) }
                        .deskButtons(primary:true)
                }
                if page == .accounts {
                    HStack(spacing:10) {
                        Text("IBAN").foregroundStyle(.secondary)
                        Text(line.last.orDash).font(.headline).monospacedDigit()
                            .lineLimit(1).minimumScaleFactor(0.65)
                            .environment(\.layoutDirection,.leftToRight)
                        Spacer(minLength:0)
                        Button {copyIBAN(line)} label:{Image(systemName:"doc.on.doc")}
                            .help("نسخ رقم الآيبان").accessibilityLabel("نسخ رقم الآيبان")
                            .disabled(line.last.isEmpty || line.last=="—")
                    }
                }
                let values = [line.first,line.second,line.third,line.last]
                let arrangement = compact ? AnyLayout(HStackLayout(alignment:.top,spacing:10)) : AnyLayout(VStackLayout(alignment:.leading,spacing:15))
                arrangement {
                ForEach(Array(page.columns.prefix(page == .accounts ? 3:4).indices),id:\.self) { i in
                    VStack(alignment:.leading,spacing:4) {
                        Text(page == .transfers && line.pdf != nil && i == 3 ? "مبلغ الشاملة":page.columns[i]).foregroundStyle(.secondary)
                        if page == .people, i == 3, let status = ServiceStatus(summary:values[i]) {
                            ServiceBadge(status:status)
                        } else {
                        Text(TableAppearance.display(values[i].orDash,eastern:tableStyle.eastern && !(page == .accounts && i>=2))).fontWeight(.medium)
                            .monospacedDigit().lineLimit(page == .transfers && i == 3 ? 1:nil)
                            .minimumScaleFactor(0.72).fixedSize(horizontal:false,vertical:true)
                        }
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
    let actualSize:Bool
}
private struct PDFSheet: View {
    @Environment(\.dismiss) private var dismiss
    let request: PreviewRequest
    @LocalState private var item:PersonDocument?
    var body: some View {
        VStack(spacing:0){
            if let item {
                PersonPreview(item:item).environment(\.layoutDirection,.leftToRight)
            }else {
                VStack {
                    Button("إغلاق"){dismiss()}.keyboardShortcut(.cancelAction)
                    ProgressView("جارٍ فتح الكتاب…")
                }.frame(width:min(790,(NSScreen.main?.visibleFrame.width ?? 960)*0.9),height:min(750,(NSScreen.main?.visibleFrame.height ?? 800)*0.8))
            }
        }.task(id:request.id) {
            let data=try? await letterTask { [pdf=request.pdf] in try pdf.read() }
            guard !Task.isCancelled else{return}
            item=PersonDocument(title:request.title,data:data ?? Data(),png:nil,printAtActualSize:request.actualSize)
        }
    }
}
// PDFKit may keep detached views alive for several seconds. Reuse only a
// disconnected, empty viewer, never a view still in another window.
@MainActor final class PDFPreviewHost:NSView {
    private static var idle:PDFView?
    private static var expiry:Task<Void,Never>?
    private var viewer:PDFView?
    static func clearIdle(){
        expiry?.cancel()
        expiry=nil
        idle=nil
    }
    func display(_ document:PDFDocument){
        if let viewer {
            if viewer.document !== document { viewer.document=document;viewer.autoScales=true }
            return
        }
        let view=Self.idle ?? PDFView()
        Self.clearIdle()
        view.frame=bounds
        view.autoresizingMask=[.width,.height]
        view.displayMode = .singlePageContinuous
        view.displayDirection = .vertical
        addSubview(view)
        viewer=view
        view.document=document
        view.autoScales=true
    }
    func detach(){
        guard let viewer else{return}
        self.viewer=nil
        viewer.clearSelection()
        viewer.document=nil
        viewer.removeFromSuperview()
        guard Self.idle==nil,!ProcessInfo.processInfo.isLowPowerModeEnabled else{return}
        Self.idle=viewer
        Self.expiry=Task { @MainActor in
            do {try await Task.sleep(for:.seconds(15),tolerance:.seconds(1))} catch {return}
            Self.clearIdle()
        }
    }
}
struct DocumentView: NSViewRepresentable {
    let document: PDFDocument
    func makeNSView(context:Context) -> PDFPreviewHost {PDFPreviewHost()}
    func updateNSView(_ view:PDFPreviewHost, context:Context) {view.display(document)}
    static func dismantleNSView(_ view:PDFPreviewHost,coordinator:()) {view.detach()}
}
typealias LocalState<Value> = SwiftUI.State<Value>
