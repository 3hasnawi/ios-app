import SwiftUI

private struct LockBadge:View {
    let symbol:String
    var body:some View{
        Image(systemName:symbol).font(.system(size:29,weight:.medium))
            .foregroundStyle(.white).frame(width:62,height:62)
            .background(LinearGradient(colors:[.teal,Color(red:0.02,green:0.38,blue:0.55)],startPoint:.topLeading,endPoint:.bottomTrailing),in:RoundedRectangle(cornerRadius:17))
    }
}

struct UnlockPanel:View {
    @ObservedObject var lock:AppLock
    @SwiftUI.State private var pin=""
    @FocusState private var focus:Bool
    @AppStorage("deskTheme") private var theme=0
    var body:some View{
        VStack(spacing:12){
            LockBadge(symbol:"lock.fill")
            Text("محاسبي مقفل").font(.title2.bold())
            if lock.storageError{
                Text(LockIssue.storage.localizedDescription).multilineTextAlignment(.center)
                Button("إعادة المحاولة"){lock.reload()}
            }else{
                SecureField("رمز التطبيق",text:$pin)
                    .multilineTextAlignment(.center).font(.title3.monospacedDigit())
                    .textFieldStyle(.roundedBorder).controlSize(.large).frame(width:205)
                    .focused($focus).onSubmit{submit()}.disabled(lock.busy)
                TimelineView(.periodic(from:.now,by:1)){time in
                    let remaining=lock.record?.remaining(time.date) ?? 0
                    Text(remaining>0 ? "أعد المحاولة بعد \(remaining) ثانية":lock.message.isEmpty ? "أدخل الرمز المكوّن من ٤ أرقام":lock.message)
                        .font(.callout).foregroundStyle(remaining>0 || !lock.message.isEmpty ? Color.reviewWarning:Color.secondary)
                    HStack{
                        if lock.record?.touch==true && lock.biometricAvailable{
                            Button{pin="";Task{await lock.touchID();focus=true}}label:{Label("Touch ID",systemImage:"touchid")}
                        }
                        Button("فتح التطبيق"){submit()}.buttonStyle(.borderedProminent).disabled(remaining>0 || pin.isEmpty)
                    }.controlSize(.large).disabled(lock.busy)
                }
            }
            Button("إنهاء محاسبي"){NSApp.terminate(nil)}.buttonStyle(.link).foregroundStyle(.secondary)
        }.padding(22).frame(width:408,height:340)
        .background(Color(nsColor:.windowBackgroundColor))
        .preferredColorScheme(theme==1 ? .light:theme==2 ? .dark:nil)
        .onAppear{focus=true}
        .onReceive(NotificationCenter.default.publisher(for:NSApplication.didResignActiveNotification)){_ in pin=""}
    }
    private func submit(){
        guard !pin.isEmpty,!lock.busy else{return}
        let value=pin;pin=""
        Task{await lock.enter(value);focus=true}
    }
}

struct SecuritySection:View {
    @ObservedObject var lock:AppLock
    @SwiftUI.State private var editing=false
    var body:some View{
        Section {
            HStack(spacing:12){
                Image(systemName:lock.record==nil ? "lock.open":"lock.shield.fill").font(.title2).foregroundStyle(.teal)
                VStack(alignment:.leading,spacing:4){
                    Text(lock.record==nil ? "قفل التطبيق غير مفعّل":"قفل التطبيق مفعّل").font(.headline)
                    Text(lock.record==nil ? "احمِ فتح محاسبي برمز من ٤ أرقام.":"يلزم الرمز عند بدء التشغيل ويمكنك القفل يدوياً باستخدام ⌘L.").foregroundStyle(.secondary)
                }
                Spacer()
                Button(lock.record==nil ? "تعيين رمز…":"تعديل الحماية…"){editing=true}
            }
            if let record=lock.record{
                LabeledContent("القفل عند مغادرة التطبيق",value:record.delay.label)
                Button{lock.lockNow()}label:{Label("قفل الآن",systemImage:"lock.fill")}
            }
            LabeledContent{
                Text(!lock.biometricAvailable ? "غير متاح حالياً":lock.record?.touch==true ? "مفعّل":"غير مفعّل").foregroundStyle(.secondary)
            }label:{Label("Touch ID",systemImage:"touchid")}
        }header:{Text("الخصوصية والحماية")}
        .onAppear{lock.refreshBiometry()}
        .onReceive(NotificationCenter.default.publisher(for:NSApplication.didBecomeActiveNotification)){_ in lock.refreshBiometry()}
        .sheet(isPresented:$editing){LockEditor(lock:lock).environment(\.layoutDirection,.rightToLeft)}
    }
}

private struct LockEditor:View {
    @ObservedObject var lock:AppLock
    @Environment(\.dismiss) private var dismiss
    @SwiftUI.State private var delay:LockDelay
    @SwiftUI.State private var touch:Bool
    @SwiftUI.State private var change=false
    @SwiftUI.State private var old=""
    @SwiftUI.State private var new=""
    @SwiftUI.State private var repeatPin=""
    @SwiftUI.State private var error=""
    @SwiftUI.State private var disable=false
    init(lock:AppLock){
        self.lock=lock
        _delay=SwiftUI.State(initialValue:lock.record?.delay ?? .minute)
        _touch=SwiftUI.State(initialValue:lock.record?.touch ?? false)
    }
    var body:some View{
        VStack(spacing:14){
            HStack{
                Label(lock.record==nil ? "تعيين رمز التطبيق":"تعديل الحماية",systemImage:"lock.shield").font(.title2.bold())
                Spacer()
            }
            Grid(alignment:.leading,horizontalSpacing:16,verticalSpacing:14){
                if lock.record != nil{
                    GridRow{Text("الرمز الحالي");SecureField("٤ أرقام",text:$old)}
                    GridRow{Text("رمز التطبيق");Toggle("تغيير الرمز",isOn:$change)}
                }
                if lock.record==nil || change {
                    GridRow{Text("الرمز الجديد");SecureField("٤ أرقام",text:$new)}
                    GridRow{Text("تأكيد الرمز");SecureField("أعد إدخال الرمز",text:$repeatPin)}
                }
                GridRow{
                    Text("عند مغادرة التطبيق")
                    Picker("مدة القفل",selection:$delay){ForEach(LockDelay.allCases,id:\.self){v in Text(v.label).tag(v)}}.labelsHidden()
                }
                GridRow{
                    Text("البصمة")
                    Toggle("فتح باستخدام Touch ID",isOn:$touch).disabled(!lock.biometricAvailable && !touch)
                }
            }.textFieldStyle(.roundedBorder)
            Text("احفظ الرمز في مكان آمن. ستحتاجه لتغيير الإعدادات أو تعطيل القفل. القفل خاص بهذا الماك ولا يشفّر ملفات النسخ المصدّرة.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            if !error.isEmpty{Text(error).foregroundStyle(.red).fixedSize(horizontal:false,vertical:true)}
            Divider()
            HStack{
                if lock.record != nil{Button("تعطيل القفل…",role:.destructive){disable=true}}
                Spacer()
                Button("إلغاء"){dismiss()}.keyboardShortcut(.cancelAction)
                Button("حفظ"){save(false)}.keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent)
            }
        }.padding(22).frame(width:460).disabled(lock.busy).interactiveDismissDisabled(lock.busy)
        .confirmationDialog("تعطيل قفل التطبيق على هذا الماك؟",isPresented:$disable,titleVisibility:.visible){
            Button("تعطيل القفل",role:.destructive){save(true)}
        }
        .onChange(of:lock.locked){_,value in if value{old="";new="";repeatPin="";error=""}}
    }
    private func save(_ remove:Bool){
        guard !lock.busy else{return}
        let changing = !remove && (lock.record==nil || change)
        error=""
        if changing {
            guard let first=try? LockRecord.digits(new) else{error=LockIssue.invalid.localizedDescription;return}
            guard first==(try? LockRecord.digits(repeatPin)) else{error="الرمزان غير متطابقين.";return}
        }
        Task{
            do{
                try await lock.configure(current:old,new:changing ? new:nil,delay:remove ? nil:delay,touch:touch)
                dismiss()
            }catch{
                old=""
                let remaining=lock.record?.remaining(Date()) ?? 0
                self.error=remaining>0 ? "أعد المحاولة بعد \(remaining) ثانية":error.localizedDescription
            }
        }
    }
}
