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
                    if addresses.isEmpty { Text("لا يوجد اتصال محلي متاح.").foregroundStyle(.orange) }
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
                        dismiss()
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
    let code:String
    @LocalState private var image:CGImage?
    var body:some View {
        Group {
            if let image {
                Image(decorative:image,scale:1).interpolation(.none).resizable().scaledToFit().environment(\.layoutDirection,.leftToRight)
            } else { ProgressView() }
        }.frame(width:290,height:290).onAppear { image = WiFiPairing.image(code) }
    }
}
