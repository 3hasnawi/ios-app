import SwiftUI
import LocalAuthentication

@MainActor final class AppLock:NSObject,ObservableObject {
    static let shared=AppLock(vault:LockVault(service:"com.example.SalaryApp.mac.device-lock"))
    private let vault:LockVault
    @Published private(set) var record:LockRecord?
    @Published private(set) var locked=false
    @Published private(set) var busy=false
    @Published private(set) var storageError=false
    @Published private(set) var message=""
    @Published private(set) var biometricAvailable=false
    private var boot:(()->Void)?
    private var leftAt:TimeInterval?
    private var timer:Timer?
    private var authentication:LAContext?
    private var generation=0
    private var panel:NSPanel?
    private var monitor:Any?
    private var protectedWindows=[ObjectIdentifier:Cover]()
    private var concealed:Bool{locked || leftAt != nil}
    init(vault:LockVault){self.vault=vault;super.init()}
    func start(_ launch:@escaping ()->Void){
        boot=launch
        let center=NotificationCenter.default
        center.addObserver(self,selector:#selector(leaving),name:NSApplication.willResignActiveNotification,object:nil)
        center.addObserver(self,selector:#selector(returning),name:NSApplication.didBecomeActiveNotification,object:nil)
        for name in [NSWindow.didBecomeKeyNotification,NSWindow.didBecomeMainNotification,NSWindow.didEndSheetNotification,NSWindow.didChangeOcclusionStateNotification]{
            center.addObserver(self,selector:#selector(windowChanged),name:name,object:nil)
        }
        let workspace=NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.willSleepNotification,NSWorkspace.screensDidSleepNotification,NSWorkspace.sessionDidResignActiveNotification]{
            workspace.addObserver(self,selector:#selector(sleeping),name:name,object:nil)
        }
        DistributedNotificationCenter.default().addObserver(self,selector:#selector(sleeping),name:Notification.Name("com.apple.screenIsLocked"),object:nil)
        monitor=NSEvent.addLocalMonitorForEvents(matching:[.keyDown,.leftMouseDown,.rightMouseDown,.scrollWheel]){[weak self] event in
            guard let self else{return event}
            if self.concealed{
                if event.type == .keyDown && event.modifierFlags.contains(.command){
                    return event.charactersIgnoringModifiers=="q" ? event:nil
                }
                if event.window !== self.panel {
                    if NSApp.isActive{self.returning()}
                    return nil
                }
            }else if event.type == .keyDown && event.keyCode==37 && event.modifierFlags.intersection(.deviceIndependentFlagsMask)==[.command] && self.record != nil{
                self.lockNow();return nil
            }
            return event
        }
        reload()
    }
    func reload(){
        generation+=1
        authentication?.invalidate()
        authentication=nil
        do{
            record=try vault.read()
            storageError=false
            if record != nil{lockNow()}else{unlock()}
        }catch{storageError=true;locked=true;conceal();present()}
    }
    func refreshBiometry(){
        let context=LAContext()
        biometricAvailable=context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics,error:nil) && context.biometryType == .touchID
    }
    @objc private func leaving(){
        guard let mode=record?.delay,mode != .manual,!locked,leftAt==nil else{return}
        leftAt=ProcessInfo.processInfo.systemUptime
        conceal()
        if mode == .immediate{lockNow();return}
        timer=Timer.scheduledTimer(withTimeInterval:Double(mode.rawValue),repeats:false){[weak self] _ in
            Task{@MainActor in if self?.leftAt != nil{self?.lockNow()}}
        }
    }
    @objc private func returning(){
        if let since=leftAt,let mode=record?.delay,!locked{
            if mode.expired(ProcessInfo.processInfo.systemUptime-since){lockNow()}
            else{reveal()}
        }
        if locked{present()}
    }
    @objc private func sleeping(){
        authentication?.invalidate()
        authentication=nil
        if record != nil{lockNow()}
    }
    @objc private func windowChanged(_ note:Notification){
        guard concealed,let window=note.object as? NSWindow,window !== panel else{return}
        cover(window)
        if locked && NSApp.isActive && window.isKeyWindow{panel?.makeKeyAndOrderFront(nil)}
    }
    func lockNow(){
        guard record != nil else{return}
        generation+=1
        timer?.invalidate();timer=nil
        leftAt=nil
        locked=true
        message=""
        conceal()
        if NSApp.isActive || boot != nil {present()}
    }
    private func present(){
        refreshBiometry()
        if panel==nil{
            let gate=NSPanel(contentRect:NSRect(x:0,y:0,width:408,height:340),styleMask:[.titled,.fullSizeContentView],backing:.buffered,defer:false)
            panel=gate
            gate.isReleasedWhenClosed=false
            gate.worksWhenModal=true
            gate.hidesOnDeactivate=false
            gate.collectionBehavior=[.moveToActiveSpace,.fullScreenAuxiliary]
            gate.titlebarAppearsTransparent=true
            gate.titleVisibility = .hidden
            gate.isMovableByWindowBackground=true
            gate.level = .floating
            gate.contentViewController=NSHostingController(rootView:UnlockPanel(lock:self).deskButtons().environment(\.layoutDirection,.rightToLeft))
            gate.center()
        }
        if !NSApp.isActive && boot != nil{NSApp.activate()}
        if panel?.isKeyWindow != true{panel?.makeKeyAndOrderFront(nil)}
    }
    private func unlock(){
        authentication?.invalidate();authentication=nil
        locked=false;message=""
        reveal()
        panel?.orderOut(nil)
        panel=nil
        let next=boot;boot=nil
        next?()
    }
    @MainActor private final class Cover {
        weak var window:NSWindow?
        weak var content:NSView?
        weak var focus:NSResponder?
        let shield=NSView()
        let title:String
        let hidden:Bool
        init(_ w:NSWindow,_ view:NSView){
            window=w;content=view;focus=w.firstResponder;title=w.title;hidden=view.isHidden
            shield.frame=view.frame
            shield.autoresizingMask=[.width,.height]
            shield.wantsLayer=true
            shield.layer?.backgroundColor=NSColor(calibratedRed:0.08,green:0.13,blue:0.16,alpha:1).cgColor
            let icon=NSImageView(image:NSImage(systemSymbolName:"lock.fill",accessibilityDescription:"محاسبي مقفل") ?? NSImage())
            icon.symbolConfiguration = .init(pointSize:31,weight:.medium)
            icon.contentTintColor = .systemTeal
            icon.frame=NSRect(x:shield.bounds.midX-22,y:shield.bounds.midY-22,width:44,height:44)
            icon.autoresizingMask=[.minXMargin,.maxXMargin,.minYMargin,.maxYMargin]
            shield.addSubview(icon)
            view.superview?.addSubview(shield,positioned:.above,relativeTo:view)
            w.makeFirstResponder(nil)
            view.isHidden=true
            w.title="محاسبي"
        }
        func remove(){
            content?.isHidden=hidden
            shield.removeFromSuperview()
            window?.title=title
            if let focus{window?.makeFirstResponder(focus)}
        }
    }
    private func cover(_ window:NSWindow){
        guard window !== panel,window.isVisible || window.isMiniaturized,
              window.styleMask.contains(.titled) || window.sheetParent != nil || window == NSApp.modalWindow,
              let view=window.contentView,view.superview != nil else{return}
        let key=ObjectIdentifier(window)
        if protectedWindows[key]?.content === view{return}
        protectedWindows[key]=Cover(window,view)
    }
    private func conceal(){for window in NSApp.windows{cover(window)}}
    private func reveal(){
        timer?.invalidate();timer=nil;leftAt=nil
        let items=protectedWindows
        protectedWindows.removeAll()
        for cover in items.values{cover.remove()}
    }
    private func commit(_ updated:LockRecord?)throws{
        do{try vault.replace(record,with:updated);record=updated}
        catch{storageError=true;locked=true;conceal();present();throw LockIssue.storage}
    }
    private func verify(_ code:String)async throws{
        guard var current=record else{throw LockIssue.storage}
        guard current.remaining(Date())==0 else{throw LockIssue.busy}
        let copy=current
        let match=try await Task.detached(priority:.userInitiated){try copy.matches(code)}.value
        guard match else{
            current.reject(Date())
            try commit(current)
            throw LockIssue.wrong
        }
    }
    func configure(current:String,new:String?,delay:LockDelay?,touch:Bool)async throws{
        guard !busy,!concealed,!storageError else{throw LockIssue.busy}
        busy=true;defer{busy=false}
        let epoch=generation
        if record != nil{try await verify(current)}
        var next=record
        if let delay{
            if let new{
                next=try await Task.detached(priority:.userInitiated){try LockRecord.create(new,delay:delay,touch:touch)}.value
            }
            guard next != nil else{throw LockIssue.invalid}
            next?.delay=delay;next?.touch=touch;next?.reset()
        }else{next=nil}
        guard epoch==generation,!concealed else{throw LockIssue.busy}
        try commit(next)
    }
    func enter(_ pin:String)async{
        guard locked,!busy,!storageError else{return}
        busy=true;defer{busy=false}
        let epoch=generation
        do{
            try await verify(pin)
            guard epoch==generation else{return}
            try complete()
        }catch{message=error.localizedDescription}
    }
    private func complete()throws{
        guard var current=record else{throw LockIssue.storage}
        // Recheck the device credential before revealing a window after an async prompt.
        if current.failures>0 {current.reset();try commit(current)}
        else {
            do {guard try vault.read()==current else {throw LockIssue.storage}}
            catch {storageError=true;locked=true;conceal();present();throw LockIssue.storage}
        }
        unlock()
    }
    func touchID()async{
        guard locked,!busy,!storageError,record?.touch==true else{return}
        let context=LAContext()
        context.localizedFallbackTitle=""
        guard context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics,error:nil),context.biometryType == .touchID else{
            refreshBiometry();message="البصمة غير متاحة الآن. أدخل رمز التطبيق.";return
        }
        let epoch=generation
        authentication=context
        busy=true;defer{busy=false;authentication=nil}
        do{
            let ok=try await context.evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics,localizedReason:"فتح محاسبي")
            if ok && epoch==generation && authentication === context && locked{try complete()}
        }catch{
            if epoch==generation && !storageError {message="لم يتم التحقق بالبصمة. استخدم رمز التطبيق أو أعد المحاولة."}
        }
    }
}
