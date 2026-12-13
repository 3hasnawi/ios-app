import SwiftUI

struct WiFiSetup: View {
    let source:LocalRevision?
    let start:(Bool,String)->Void
    @Environment(\.dismiss) private var dismiss
    @LocalState private var addresses = WiFiPairing.addresses()
    @LocalState private var ip = ""
    @LocalState private var windows = false
    @LocalState private var invitation:String?
    @LocalState private var failure:String?
    var body:some View {
        VStack(alignment:.leading,spacing:16) {
            Label(source == nil ? "استلام نسخة عبر الواي فاي" : "إرسال نسخة عبر الواي فاي",systemImage:"wifi").font(.title2.bold())
            if let source {
                Text(source.name + " · " + source.label).lineLimit(2)
                Text("ستُرسل النسخة الكاملة بمرفقاتها. استخدم جهازاً موثوقاً فقط.").foregroundStyle(.secondary)
            } else {
                Text("ستتمكن من مراجعة تفاصيل النسخة قبل استيرادها.").foregroundStyle(.secondary)
            }
            Picker("طريقة الاقتران",selection:$windows) {
                Text("عرض رمز للآيفون أو الماك").tag(false)
                Text("قراءة رمز ويندوز أو الماك").tag(true)
            }.pickerStyle(.segmented).labelsHidden()
            Text("وصّل الجهازين بنفس الشبكة المحلية.").font(.headline)
            if windows {
                Text(source == nil ? "على ويندوز اختر رفع نسخة عبر الواي فاي. على ماك آخر اختر الإرسال ثم عرض رمز." : "على ويندوز اختر استيراد نسخة عبر الواي فاي. على ماك آخر اختر الاستلام ثم عرض رمز.")
                Button("اختيار صورة رمز QR…") { pick() }
                if let invitation {
                    Label("الجهاز " + String(invitation.split(separator:"|")[1].split(separator:":")[0]),systemImage:"checkmark.shield").foregroundStyle(.teal)
                }
                if let failure { Text(failure).foregroundStyle(.red) }
                Text("استخدم صورة الرمز المؤقت من جهازك فقط واحذف الصورة بعد الاقتران.").font(.callout).foregroundStyle(.secondary)
            } else {
                Text(source == nil ? "على الآيفون اختر رفع نسخة ← عبر الواي فاي، ثم امسح الرمز الذي سيظهر على الماك." : "على الآيفون اختر استيراد نسخة ← عبر الواي فاي، ثم امسح الرمز الذي سيظهر على الماك.")
                HStack {
                    if addresses.isEmpty { Text("لا يوجد اتصال محلي متاح.").foregroundStyle(Color.reviewWarning) }
                    else {
                        Picker("عنوان الماك",selection:$ip) {
                            ForEach(addresses,id:\.self) { Text($0).tag($0) }
                        }
                    }
                    Button("تحديث") { addresses = WiFiPairing.addresses(); ip = addresses.first ?? "" }
                }
            }
            Divider()
            HStack {
                Button("إلغاء") { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button(windows ? (source == nil ? "بدء الاستلام" : "إرسال النسخة") : "عرض رمز الاقتران") {
                    if let address = windows ? invitation : ip {
                        start(!windows,address)
                    }
                }.keyboardShortcut(.defaultAction).disabled(windows ? invitation == nil : ip.isEmpty)
            }
        }.frame(width:435).padding(24).onAppear { ip = addresses.first ?? "" }
    }
    private func pick() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK,let file = panel.url else { return }
        invitation = nil
        failure = nil
        do { invitation = try WiFiPairing.scan(file,send:source != nil) }
        catch { failure = (error as? DriveIssue)?.errorDescription ?? "تعذّرت قراءة الرمز. اختر صورة أوضح." }
    }
}

struct WiFiProgress:View {
    let session:WiFiSession
    var body:some View {
        TimelineView(.periodic(from:.now,by:0.25)) { tick in
            let state = session.status
            if state.total > 0 {
                TransferPanel(reading:.init(total:state.total,received:state.done,checked:nil),wifiSend:session.send)
            } else if let code = state.code,let deadline = state.deadline {
                let left = max(0,Int(ceil(deadline.timeIntervalSince(tick.date))))
                VStack(spacing:12) {
                    Text(session.send ? "إرسال النسخة" : "استلام النسخة").font(.title2.bold())
                    PairingImage(code:code).id(code)
                    Text("امسح الرمز من تطبيق محاسبي على الجهاز الآخر.")
                    Text("ينتهي الرمز خلال " + String(format:"%d:%02d",left/60,left%60)).monospacedDigit().foregroundStyle(.secondary)
                }
            } else {
                ProgressView()
                Text("جارٍ الاتصال بالجهاز الآخر…")
            }
        }
    }
}

private struct PairingImage:View {
    var size:CGFloat=290
    let code:String
    @LocalState private var image:CGImage?
    var body:some View {
        Group {
            if let image {
                Image(decorative:image,scale:1).interpolation(.none).resizable().scaledToFit().environment(\.layoutDirection,.leftToRight)
            } else { ProgressView() }
        }.frame(width:size,height:size).onAppear { image = WiFiPairing.image(code) }
    }
}

struct QuickBackupSheet:View {
    enum Mode {case send(String),receive}
    let mode:Mode
    private var incoming:Bool{if case .receive=mode{return true};return false}
    private var label:String{
        if case .send(let label)=mode{return label}
        return "ستراجع النسخة قبل استيرادها."
    }
    let choose:(SettingsAction)->Void
    @Environment(\.dismiss) private var dismiss
    @LocalState private var hovered:SettingsAction?
    var body:some View{
        VStack(spacing:16){
            HStack{
                Text(incoming ? "استلام نسخة احتياطية":"رفع نسخة احتياطية").font(.title2.bold())
                Spacer()
                Button{dismiss()}label:{Image(systemName:"xmark.circle.fill").font(.title3).foregroundStyle(.secondary)}
                    .buttonStyle(.plain).keyboardShortcut(.cancelAction).accessibilityLabel("إغلاق")
            }
            HStack(spacing:12){
                option(incoming ? .cloud:.upload,"OneDrive",incoming ? "اختيار نسخة للتنزيل":"رفع إلى السحابة",incoming ? "icloud.and.arrow.down.fill":"icloud.and.arrow.up.fill",.blue)
                option(incoming ? .receive:.send,"الواي فاي","عرض رمز QR","qrcode",.teal)
            }
            Text(label).font(.callout).monospacedDigit().foregroundStyle(.secondary)
        }
        .padding(20).frame(width:390).environment(\.layoutDirection,.rightToLeft)
    }
    private func option(_ action:SettingsAction,_ title:String,_ hint:String,_ symbol:String,_ color:Color)->some View{
        Button{choose(action)}label:{
            VStack(spacing:5){
                Image(systemName:symbol).font(.system(size:23,weight:.medium)).foregroundStyle(.white)
                    .frame(width:44,height:44).background(color.gradient,in:RoundedRectangle(cornerRadius:12))
                    .padding(.bottom,4)
                Text(title).font(.headline)
                Text(hint).font(.callout).foregroundStyle(.secondary)
            }.frame(maxWidth:.infinity).padding(.vertical,15)
                .background(color.opacity(hovered==action ? 0.14:0.055),in:RoundedRectangle(cornerRadius:15))
                .overlay{RoundedRectangle(cornerRadius:15).stroke(color.opacity(hovered==action ? 0.6:0.18))}
                .contentShape(Rectangle())
        }.buttonStyle(.plain).onHover{inside in
            if inside{hovered=action}else if hovered==action{hovered=nil}
        }
    }
}

struct QuickPairing:View {
    let session:WiFiSession
    let connected:()->Void
    let cancel:()->Void
    @LocalState private var code:String?
    var body:some View{
        Group{
            if let code{
                PairingImage(size:248,code:code).id(code)
                    .accessibilityElement(children:.ignore)
                    .accessibilityLabel(session.send ? "رمز إرسال النسخة":"رمز استلام النسخة")
            }else{ProgressView().controlSize(.small)}
        }
        .frame(width:260,height:260)
        .background(Color.white)
        .environment(\.colorScheme,.light)
        .interactiveDismissDisabled()
        .background(PairingEscape(cancel:cancel))
        .onReceive(AppLock.shared.$locked){if $0{cancel()}}
        .task{
            while !Task.isCancelled{
                let status=session.status
                if status.total>0{connected();return}
                if code != status.code{code=status.code}
                do{try await Task.sleep(for:.milliseconds(150))}catch{return}
            }
        }
    }
}

// The QR sheet has no focusable controls. Handle Escape only in its own window.
private struct PairingEscape:NSViewRepresentable {
    let cancel:()->Void
    func makeNSView(context:Context)->EscapeView{EscapeView()}
    func updateNSView(_ view:EscapeView,context:Context){view.cancel=cancel}
    static func dismantleNSView(_ view:EscapeView,coordinator:()){view.stop()}
    final class EscapeView:NSView {
        var cancel:(()->Void)?
        private var monitor:Any?
        override func viewDidMoveToWindow(){
            super.viewDidMoveToWindow()
            stop()
            guard window != nil else{return}
            monitor=NSEvent.addLocalMonitorForEvents(matching:.keyDown){[weak self] event in
                guard let self,let window=self.window,event.window === window,
                      event.keyCode==53,event.modifierFlags.intersection([.command,.control,.option,.shift]).isEmpty
                else{return event}
                if !event.isARepeat{self.cancel?()}
                return nil
            }
        }
        func stop(){
            if let monitor{NSEvent.removeMonitor(monitor);self.monitor=nil}
        }
    }
}
