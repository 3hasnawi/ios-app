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
    weak var workspace:NSWindow?
    private final class Gate:NSPanel {
        override var canBecomeKey:Bool { true }
        override var canBecomeMain:Bool { false }
    }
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
        for name in [NSWindow.didMoveNotification, NSWindow.didResizeNotification,
                     NSWindow.didChangeScreenNotification, NSWindow.didDeminiaturizeNotification,
                     NSWindow.didMiniaturizeNotification] {
            center.addObserver(self,selector:#selector(geometryChanged),name:name,object:nil)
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
    @objc private func geometryChanged(_ note:Notification) {
        guard locked, let window=note.object as? NSWindow, window === workspace else{return}
        positionGate()
    }

    private func positionGate() {
        guard let panel else{return}
        let owner=workspace.flatMap { $0.isVisible && !$0.isMiniaturized ? $0 : nil }
        guard let screen=owner?.screen ?? NSScreen.main ?? NSScreen.screens.first else{return}
        let visible=screen.visibleFrame
        let target=owner?.frame ?? visible
        let size=panel.frame.size
        let origin=NSPoint(
            x:max(visible.minX,min(target.midX-size.width/2,visible.maxX-size.width)).rounded(),
            y:max(visible.minY,min(target.midY-size.height/2,visible.maxY-size.height)).rounded())
        if panel.frame.origin != origin {panel.setFrameOrigin(origin)}
    }

    private func present(){
        refreshBiometry()
        if panel==nil{
            let bounds=NSRect(origin:.zero,size:UnlockPanel.size)
            let gate=Gate(contentRect:bounds,styleMask:.borderless,backing:.buffered,defer:false)
            panel=gate
            gate.isReleasedWhenClosed=false
            gate.worksWhenModal=true
            gate.hidesOnDeactivate=false
            gate.collectionBehavior=[.moveToActiveSpace,.fullScreenAuxiliary]
            gate.isMovable=false
            gate.isOpaque=false
            gate.backgroundColor = .clear
            gate.hasShadow=true
            gate.level = .floating
            gate.title="محاسبي مقفل"
            let host=NSHostingView(rootView:UnlockPanel(lock:self).deskButtons().environment(\.layoutDirection,.rightToLeft))
            host.sizingOptions=[]
            host.frame=bounds
            gate.contentView=host
        }
        positionGate()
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
        let visibility:NSWindow.TitleVisibility
        let hidden:Bool

        // Keep only a tiny colour map. Never put a readable snapshot in the view tree.
        private static func frost(_ view:NSView)->CGImage? {
            let bounds=view.bounds
            guard bounds.width>0,bounds.height>0,
                  view.convertToBacking(bounds).width * view.convertToBacking(bounds).height <= 10_000_000,
                  let rep=view.bitmapImageRepForCachingDisplay(in:bounds) else{return nil}
            view.cacheDisplay(in:bounds,to:rep)
            let width=min(56,max(1,Int(bounds.width/24)))
            let height=min(40,max(1,Int(bounds.height/24)))
            guard let source=rep.cgImage,
                  let context=CGContext(data:nil,width:width,height:height,bitsPerComponent:8,bytesPerRow:0,
                      space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)
            else{return nil}
            context.interpolationQuality = .high
            context.draw(source,in:CGRect(x:0,y:0,width:width,height:height))
            return context.makeImage()
        }

        init(_ w:NSWindow,_ view:NSView,blur:Bool){
            window=w;content=view;focus=w.firstResponder;title=w.title;hidden=view.isHidden
            visibility=w.titleVisibility
            shield.frame=view.frame
            shield.autoresizingMask=[.width,.height]
            shield.wantsLayer=true
            let dark=w.effectiveAppearance.bestMatch(from:[.darkAqua,.aqua]) == .darkAqua
            shield.layer?.backgroundColor=NSColor(srgbRed:0.13,green:0.23,blue:0.29,alpha:1).cgColor
            if blur && !hidden && !NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency {
                let backdrop=CALayer()
                backdrop.frame=shield.bounds
                backdrop.autoresizingMask=[.layerWidthSizable,.layerHeightSizable]
                backdrop.contents=Self.frost(view)
                backdrop.magnificationFilter = .linear
                shield.layer?.addSublayer(backdrop)
            }
            let tint=CAGradientLayer()
            tint.frame=shield.bounds
            tint.autoresizingMask=[.layerWidthSizable,.layerHeightSizable]
            tint.colors=[NSColor(srgbRed:0.08,green:0.21,blue:0.30,alpha:dark ? 0.60:0.34).cgColor,
                         NSColor(srgbRed:0.08,green:0.29,blue:0.31,alpha:dark ? 0.55:0.26).cgColor]
            shield.layer?.addSublayer(tint)
            view.superview?.addSubview(shield,positioned:.above,relativeTo:view)
            w.makeFirstResponder(nil)
            view.isHidden=true
            w.titleVisibility = .hidden
            w.title="محاسبي"
        }
        func remove(){
            content?.isHidden=hidden
            shield.removeFromSuperview()
            window?.title=title
            window?.titleVisibility=visibility
            if let focus{window?.makeFirstResponder(focus)}
        }
    }
    private func cover(_ window:NSWindow){
        guard window !== panel,window.isVisible || window.isMiniaturized,
              window.styleMask.contains(.titled) || window.sheetParent != nil || window == NSApp.modalWindow,
              let view=window.contentView,view.superview != nil else{return}
        let key=ObjectIdentifier(window)
        if protectedWindows[key]?.content === view{return}
        protectedWindows[key]=Cover(window,view,blur:window === workspace)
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
