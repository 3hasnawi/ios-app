import SwiftUI

// Shared screen preferences. Printed reports retain their approved typography.
struct DeskTableStyle:DynamicProperty {
    @AppStorage("deskDense") var dense=false
    @AppStorage("deskSize") var size=13
    @AppStorage("deskFont") var family="system"
    @AppStorage("deskEastern") var eastern=false
    var font:Font {TableAppearance.font(size,family)}
    var rowInset:CGFloat {dense ? 4:8}
    func display(_ value:String)->String {TableAppearance.display(value,eastern:eastern)}
}

extension Color {
    static let reviewWarning=Color(nsColor:NSColor(name:nil){ appearance in
        appearance.bestMatch(from:[.aqua,.darkAqua]) == .darkAqua
            ? NSColor.systemOrange : NSColor(srgbRed:0.60,green:0.29,blue:0.01,alpha:1)
    })
}

enum TableAppearance {
    static func display(_ text:String,eastern:Bool)->String{
        guard eastern else{return text}
        return String(String.UnicodeScalarView(text.unicodeScalars.map{
            (48...57).contains($0.value) ? UnicodeScalar($0.value+0x660-48)!:$0
        }))
    }
    static func font(_ size:Int,_ family:String)->Font{
        let points=CGFloat(min(17,max(12,size)))
        return family=="Arial" ? .custom("Arial",fixedSize:points):.system(size:points)
    }
    static let pages:[Desk]=[.home,.directory,.salary,.deduction,.bank,.transfers,.contracts,.archive,.people]
    static var initial:Desk {
        let value=UserDefaults.standard.string(forKey:"deskStart") ?? ""
        return pages.first{$0.rawValue==value} ?? .home
    }
}

enum SettingsShortcut:String,CaseIterable,Identifiable {
    case backup,appearance,storage,security,updates,all
    var id:String {rawValue}
    static let panes=allCases.filter{$0 != .all}
    var title:String {
        switch self {
        case .backup: "النسخ الاحتياطي"
        case .appearance: "المظهر والأرقام"
        case .storage: "البيانات على الماك"
        case .security: "قفل التطبيق"
        case .updates: "حول"
        case .all: "كل الإعدادات"
        }
    }
    var symbol:String {
        switch self {
        case .backup: "icloud.fill"
        case .appearance: "paintpalette.fill"
        case .storage: "internaldrive.fill"
        case .security: "lock.shield.fill"
        case .updates: "info.circle.fill"
        case .all: "gearshape.fill"
        }
    }
    var tint:Color {
        switch self {
        case .backup:DeskPalette.blue
        case .appearance:DeskPalette.violet
        case .storage:DeskPalette.violet
        case .security:DeskPalette.teal
        case .updates:DeskPalette.teal
        case .all:.secondary
        }
    }
    var height:CGFloat {
        switch self {
        case .backup:440
        case .appearance,.all:520
        case .storage:560
        case .security:325
        case .updates:340
        }
    }
    func badge(_ size:CGFloat)->some View {
        Image(systemName:symbol).font(.system(size:size*0.53,weight:.semibold))
            .foregroundStyle(.white).frame(width:size,height:size)
            .background(DeskPalette.action,in:RoundedRectangle(cornerRadius:size*0.25,style:.continuous))
            .accessibilityHidden(true)
    }
}

enum SettingsAction {
    case upload,export,send,cloud,local,receive,reconnect,manage
}

struct SettingsPanel:View {
    let shortcut:SettingsShortcut
    let snapshot:PayrollSnapshot?
    let revision:LocalRevision?
    let perform:(SettingsAction)->Void
    @State private var selection=SettingsShortcut.backup
    @Environment(\.dismiss) private var dismiss
    private var pane:SettingsShortcut {shortcut == .all ? selection:shortcut}
    private var rail:some View {
        VStack(spacing:5){
            ForEach(SettingsShortcut.panes){item in
                Button{selection=item}label:{
                    HStack(spacing:9){
                        item.badge(25)
                        Text(item.title).font(.body.weight(selection==item ? .semibold:.regular))
                        Spacer(minLength:0)
                    }.padding(8).background { if selection==item { DeskGlass(shape: RoundedRectangle(cornerRadius:12), color:item.tint, strength:0.15) } }
                    .contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityAddTraits(selection==item ? .isSelected:[])
                .onMoveCommand {direction in
                    guard direction == .up || direction == .down,
                          let i=SettingsShortcut.panes.firstIndex(of:selection) else{return}
                    let next=i+(direction == .up ? -1:1)
                    if SettingsShortcut.panes.indices.contains(next){selection=SettingsShortcut.panes[next]}
                }
            }
            Spacer()
        }.padding(10).frame(width:185).background(.regularMaterial)
    }
    private func channel(_ title:String,_ icon:String,_ tint:Color,_ send:SettingsAction,_ receive:SettingsAction,_ verb:String)->some View {
        HStack(spacing:10) {
            Image(systemName:icon).font(.title3.weight(.medium)).foregroundStyle(tint)
                .frame(width:32,height:32).background(tint.opacity(0.12),in:RoundedRectangle(cornerRadius:9))
            Text(title).fontWeight(.medium)
            Spacer()
            Button {perform(send)} label:{Label(verb,systemImage:"arrow.up").frame(minWidth:74)}
                .disabled(revision==nil).accessibilityLabel(verb+" · "+title)
            Button {perform(receive)} label:{Label("استيراد",systemImage:"arrow.down").frame(minWidth:74)}
                .accessibilityLabel("استيراد · "+title)
        }.padding(.vertical,3)
    }
    private var transferTools:some View {
        VStack(spacing:8) {
            channel("OneDrive","cloud.fill",DeskPalette.blue,.upload,.cloud,"رفع")
            Divider()
            channel("ملف محلي","folder.fill",DeskPalette.violet,.export,.local,"تصدير")
            Divider()
            channel("الواي فاي","wifi",DeskPalette.teal,.send,.receive,"إرسال")
        }.deskButtons()
    }
    var body:some View {
        HStack(spacing:0){
            if shortcut == .all {rail;Divider()}
            VStack(spacing:0){
                HStack(spacing:12){
                    if pane == .updates {
                        Image(nsImage:NSApp.applicationIconImage).resizable().frame(width:34,height:34)
                            .accessibilityHidden(true)
                    } else {pane.badge(36)}
                    VStack(alignment:.leading,spacing:2){
                        Text(pane == .updates ? "حول محاسبي":pane.title).font(.title2.bold())
                        if pane != .updates {
                            Text(shortcut == .all ? "كل الإعدادات":"إعدادات محاسبي").font(.callout).foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    Button("تم"){dismiss()}.keyboardShortcut(.cancelAction).deskButtons(primary:true)
                }.padding(.horizontal,shortcut == .updates ? 14:20).padding(.vertical,shortcut == .updates ? 9:14)
                Divider()
                if pane == .updates {
                    AboutMahasibi().padding(.horizontal,20).padding(.vertical,12)
                } else {
                    MacPreferences(snapshot:snapshot,revision:revision,lock:.shared,tools:AnyView(transferTools),pane:pane,
                                   importData:{perform(.manage)},reconnect:{perform(.reconnect)}).id(pane)
                }
            }.background(DeskPalette.paper)
        }.frame(width:shortcut == .all ? 760:(shortcut == .updates ? 350:550),height:shortcut.height)
         .environment(\.layoutDirection,.rightToLeft)
    }
}

struct MacPreferences:View {
    let snapshot:PayrollSnapshot?,revision:LocalRevision?
    @AppStorage("deskTheme") private var theme=0
    @AppStorage("deskDense") private var dense=false
    @AppStorage("deskPins") private var pinned=Desk.defaults.map(\.rawValue).joined(separator:",")
    @AppStorage("deskStart") private var start="home"
    @AppStorage("deskSize") private var size=13
    @AppStorage("deskEastern") private var eastern=false
    @AppStorage("deskFont") private var family="system"
    @ObservedObject var lock:AppLock
    var tools:AnyView?=nil
    var pane:SettingsShortcut = .all
    var importData:(()->Void)?
    var reconnect:(()->Void)?
    private func shows(_ section:SettingsShortcut)->Bool {pane == .all || pane == section}
    var body:some View {
        Form{
            if shows(.backup),let tools {
                Section("نقل النسخة") {
                    tools
                    if pane == .backup {
                        if let revision {
                            LabeledContent("حجم النسخة",value:ByteCountFormatter.string(fromByteCount:revision.bytes,countStyle:.file))
                            LabeledContent("آخر حفظ محلي",value:revision.imported.formatted(.dateTime.day().month(.abbreviated).year().hour().minute().locale(Locale(identifier:"ar_IQ"))))
                        } else {Text("استورد نسخة لبدء العمل وتفعيل الرفع.").foregroundStyle(.secondary)}
                        Button("إعادة ربط حساب OneDrive…") {reconnect?()}.deskButtons().controlSize(.small)
                    }
                }
            }
            if shows(.security){SecuritySection(lock:lock)}
            if shows(.appearance) {
                Section("عام"){
                    DeskChoice("صفحة البداية عند فتح البيانات", display: Desk(rawValue:start)?.title ?? "الرئيسية", selection:$start){
                        ForEach(TableAppearance.pages){p in Label(p.title,systemImage:p.icon).tag(p.rawValue)}
                    }
                    LabeledContent("ألوان التطبيق") { DeskTabs("ألوان التطبيق", selection: $theme, options: [(0,"تلقائي"), (1,"فاتح"), (2,"داكن")]) }
                    Button("استعادة الكشوف المثبّتة الافتراضية"){pinned=Desk.defaults.map(\.rawValue).joined(separator:",")}
                }
                Section("جداول السجلات"){
                    DeskChoice("الخط", display: family=="system" ? "خط النظام" : family, selection:$family){
                        Text("خط النظام").tag("system")
                        Text("Arial").tag("Arial")
                    }
                    Stepper("حجم الخط  \(size)",value:$size,in:12...17)
                    LabeledContent("شكل الأرقام") { DeskTabs("شكل الأرقام", selection: $eastern, options: [(false,"123"), (true,"١٢٣")]) }
                    Toggle("صفوف متقاربة",isOn:$dense)
                    HStack{
                        Text("صافي الراتب")
                        Spacer()
                        Text(TableAppearance.display("1,250,000",eastern:eastern)).monospacedDigit()
                    }.font(TableAppearance.font(size,family)).padding(.vertical,dense ? 4:8)
                    Button("استعادة مظهر الجداول"){size=13;family="system";dense=false;eastern=false}
                }
            }
            if shows(.storage) {
                if let importData {
                    Section {
                        HStack {
                            Button(action:importData){Label("استيراد بيانات",systemImage:"square.and.arrow.down")}
                                .deskButtons(primary:true).controlSize(.large)
                            Spacer()
                            Text("⌘I").foregroundStyle(.secondary).environment(\.layoutDirection,.leftToRight)
                        }
                        Text("اختر ملفاً أو عدة ملفات وراجع نوع كل ملف وشهره قبل اعتماد الدفعة.").font(.callout).foregroundStyle(.secondary)
                        if snapshot==nil {Text("لا توجد بيانات مفتوحة حالياً.").foregroundStyle(.secondary)}
                    }
                }
                if let snapshot{
                    Section(revision==nil ? "البيانات التجريبية":"النسخة المفتوحة"){
                        if let revision{
                            StorageDetails(revision:revision).id(revision.id)
                            Text("يحتفظ التطبيق بنسخة محلية واحدة فقط. يمكنك تصدير ملف ZIP قبل الاستبدال.").font(.callout).foregroundStyle(.secondary)
                            LabeledContent("آخر حفظ محلي",value:revision.imported.formatted(.dateTime.day().month(.abbreviated).year().hour().minute().locale(Locale(identifier:"ar_IQ"))))
                        }
                        LabeledContent("الأشهر",value:String(snapshot.months.count))
                        LabeledContent("سجلات الرواتب",value:String(snapshot.stats[.salary]?.values.reduce(0){$0+$1.count} ?? 0))
                        LabeledContent("قيود الاستقطاع",value:String(snapshot.stats[.deduction]?.values.reduce(0){$0+$1.storedCount} ?? 0))
                    }
                }
            }
            if shows(.updates) {
                Section("حول محاسبي"){
                    AboutMahasibi().padding(.vertical,12)
                }
            }
        }.formStyle(.grouped)
    }
}

import ZIPFoundation

struct StorageBreakdown:Sendable {
    let entries:[String:Int64]
    let database,index,ocr,metadata:Int64
    let created:Date?
    let counts:[String:Int]
    var archiveBytes:Int64{entries.values.reduce(0,+)}
    var total:Int64{archiveBytes+database+index+ocr+metadata}
    static func read(_ revision:LocalRevision,store:PayrollStore = .standard)throws->Self{
        let zip=store.archive(revision.id)
        var entries=[String:Int64](),counts=[String:Int]()
        let archive=try Archive(url:zip,accessMode:.read)
        let cache=FileManager.default.urls(for:.cachesDirectory,in:.userDomainMask)[0].appendingPathComponent("Mahasibi/ArchiveOCR-v1")
        var created:Date?,bookIDs=Set<String>()
        for entry in archive{
            try Task.checkCancellation()
            if entry.path=="manifest.json"{
                let bytes=try CheckedArchive.data(entry,from:archive,limit:8<<20)
                let manifest=try JSONDecoder().decode(BackupFormat.Manifest.self,from:bytes)
                created=manifest.createdAt
                counts=["الرواتب":manifest.employees,"الاستقطاعات":manifest.deductions,"الملاك":manifest.staff,
                        "أرشيف الكتب":manifest.books ?? 0,"حسابات IBAN":manifest.accounts ?? 0]
            }
            let name:String
            switch entry.path.split(separator:"/").first.map(String.init){
            case "books":
                name="أرشيف الكتب"
                if let id=UUID(uuidString:((entry.path as NSString).lastPathComponent as NSString).deletingPathExtension){
                    bookIDs.insert(id.uuidString+".json")
                }
            case "employees.jsonl","payroll-headers.json":name="الرواتب"
            case "months.jsonl":name="بيانات الأشهر"
            case "deductions.jsonl":name="الاستقطاعات"
            case "salary-trust.plist":name="أمانات الرواتب"
            case "accounts.jsonl":name="حسابات IBAN"
            case "staff.jsonl":name="الملاك"
            case "refunds.jsonl":name="إعادة المبالغ"
            case "settings.json":name="الإعدادات والقوالب"
            case "ledger-parts.json":name="بيانات السجل المرفقة"
            default:name=entry.path.hasPrefix("ledger-part-") ? "بيانات السجل المرفقة":"ملفات أخرى"
            }
            entries[name,default:0]+=Int64(entry.compressedSize)
        }
        let overhead=revision.bytes-entries.values.reduce(0,+)
        guard overhead>=0 else{throw StoreProblem.damaged}
        entries["بنية ملف ZIP"]=overhead
        func bytes(_ url:URL)->Int64{
            Int64((try? url.resourceValues(forKeys:[.fileSizeKey]).fileSize) ?? 0)
        }
        func size(_ name:String)->Int64{bytes(zip.deletingLastPathComponent().appendingPathComponent(name))}
        var ocr:Int64=0
        if store.root==PayrollStore.standard.root,!bookIDs.isEmpty,
           let items=try? FileManager.default.contentsOfDirectory(at:cache,includingPropertiesForKeys:[.fileSizeKey],options:.skipsHiddenFiles){
            for item in items where bookIDs.contains(item.lastPathComponent) {
                try Task.checkCancellation()
                ocr+=bytes(item)
            }
        }
        let metadata=(revision.sections?.overhead ?? 0)+size("revision.json")+bytes(store.root.appendingPathComponent("current.json"))
        let database=size("records.sqlite")+size("records.sqlite-wal")+size("records.sqlite-shm")
        let index=size("reports.db")+size("reports.db.stamp")+size("reports.db-wal")+size("reports.db-shm")
        return Self(entries:entries,database:database,index:index,ocr:ocr,metadata:metadata,created:created,counts:counts)
    }
}

private struct StorageDetails:View {
    let revision:LocalRevision
    @State private var details:StorageBreakdown?
    @State private var failed=false
    @State private var retry=0
    @State private var selected:String?
    @State private var zipOnly=false
    private struct Slice:Identifiable {
        let id:String
        let size:Int64
        let color:Color
    }
    private func size(_ value:Int64)->String{
        value==0 ? "0 KB":ByteCountFormatter.string(fromByteCount:value,countStyle:.file)
    }
    private func slices(_ data:StorageBreakdown)->[Slice] {
        let main=[("الرواتب",DeskPalette.storage[0]),("الاستقطاعات",DeskPalette.storage[1]),("الملاك",DeskPalette.storage[2]),("أرشيف الكتب",DeskPalette.storage[3])]
        var result=main.map{Slice(id:$0.0,size:data.entries[$0.0] ?? 0,color:$0.1)}
        let rest=data.archiveBytes-result.reduce(Int64(0)){$0+$1.size}
        if !zipOnly {
            result.append(Slice(id:"قاعدة البيانات",size:data.database,color:DeskPalette.storage[4]))
            result.append(Slice(id:"الفهرس المحلي",size:data.index+data.ocr,color:DeskPalette.storage[5]))
        }
        result.append(Slice(id:"أخرى",size:rest+(zipOnly ? 0:data.metadata),color:.gray))
        return result
    }
    private func graph(_ data:StorageBreakdown)->some View{
        let parts=slices(data)
        let total=zipOnly ? data.archiveBytes:data.total
        let active=parts.first{$0.id==selected}
        let divisor=Double(max(1,total))
        return HStack(spacing:22) {
            ZStack {
                Circle().stroke(.quaternary,lineWidth:16)
                ForEach(parts.indices,id:\.self){i in
                    let start=parts.prefix(i).reduce(Int64(0)){$0+$1.size}
                    let part=parts[i]
                    Circle().trim(from:Double(start)/divisor,to:Double(start+part.size)/divisor)
                        .stroke(part.color,lineWidth:selected==part.id ? 20:16)
                        .rotationEffect(.degrees(-90))
                        .opacity(selected==nil || selected==part.id ? 1:0.24)
                }
                VStack(spacing:4){
                    Text(active?.id ?? (zipOnly ? "النسخة":"الإجمالي")).font(.caption).foregroundStyle(.secondary)
                    Text(size(active?.size ?? total)).font(.headline).monospacedDigit().lineLimit(1).minimumScaleFactor(0.65)
                    if let active {
                        Text((Double(active.size)/divisor).formatted(.percent.precision(.fractionLength(0...2)))).font(.caption).foregroundStyle(.secondary)
                    }
                }.frame(width:100)
            }.frame(width:134,height:134).padding(10)
            VStack(spacing:2) {
                ForEach(parts){part in
                    Button {
                        selected=selected==part.id ? nil:part.id
                    }label:{
                        HStack(spacing:7){
                            Circle().fill(part.color).frame(width:9,height:9)
                            Text(part.id)
                            Spacer(minLength:4)
                            Text(size(part.size)).monospacedDigit().foregroundStyle(.secondary)
                        }.lineLimit(1).padding(.horizontal,6).frame(height:22)
                         .background(part.color.opacity(part.id==selected ? 0.15:0),in:RoundedRectangle(cornerRadius:6))
                         .contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityAddTraits(selected==part.id ? .isSelected:[])
                     .help("عرض نسبة "+part.id+" من الإجمالي")
                }
            }
        }
    }
    var body:some View {
        VStack(alignment:.leading,spacing:10){
            HStack {
                DeskTabs("نطاق المساحة", selection: $zipOnly, options: [(false,"على الماك"), (true,"داخل النسخة")]).frame(maxWidth:245).onChange(of:zipOnly){selected=nil}
                Spacer()
                Button{retry+=1}label:{Image(systemName:"arrow.clockwise")}.buttonStyle(.borderless)
                    .accessibilityLabel("تحديث المساحة").help("تحديث المساحة")
            }
            if let details {
                graph(details)
                Text(zipOnly ? "حجم كل قسم بعد الضغط داخل ملف ZIP.":"يشمل ملف النسخة وقاعدة البيانات والفهارس. اختر قسماً لعرض نسبته.")
                    .font(.callout).foregroundStyle(.secondary)
                DisclosureGroup("تفاصيل الملفات والسجلات"){
                    VStack(alignment:.leading,spacing:8){
                        LabeledContent("حجم ملف النسخة",value:size(details.archiveBytes)).fontWeight(.semibold)
                        ForEach(details.entries.keys.sorted(),id:\.self){name in
                            let count=details.counts[name].map{" · "+$0.formatted()} ?? ""
                            LabeledContent(name+count,value:size(details.entries[name] ?? 0))
                        }
                        if !zipOnly {
                            Divider()
                            Text("خارج النسخة").fontWeight(.semibold)
                            LabeledContent("قاعدة البيانات",value:size(details.database))
                            LabeledContent("فهرس الكشوف",value:size(details.index))
                            LabeledContent("فهرس النصوص في صور الأرشيف",value:size(details.ocr))
                            LabeledContent("ملفات تعريف النسخة المحلية",value:size(details.metadata))
                        }
                        if let created=details.created{
                            LabeledContent("تاريخ إنشاء النسخة",value:created.formatted(.dateTime.day().month(.abbreviated).year().hour().minute().locale(Locale(identifier:"ar_IQ"))))
                        }
                    }.padding(.vertical,8).monospacedDigit()
                }
            }else if failed {Text("تعذّرت قراءة تفاصيل النسخة. أعد المحاولة.")}
            else {ProgressView("جارٍ حساب المساحة…").controlSize(.small)}
        }.padding(.vertical,5).task(id:retry){
            failed=false
            let job=Task.detached(priority:.utility){[revision] in try StorageBreakdown.read(revision)}
            do{
                let value=try await withTaskCancellationHandler{try await job.value}onCancel:{job.cancel()}
                if !Task.isCancelled{details=value}
            }catch{if !Task.isCancelled{failed=true;details=nil}}
        }
    }
}

private struct AboutMahasibi:View {
    @AppStorage("autoCheckMac") private var automatic=false
    @Environment(\.dismiss) private var dismiss
    private var version:String {
        Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String ?? "—"
    }

    var body:some View {
        VStack(spacing:9){
            VStack(spacing:1){
                Text("الإصدار المثبّت").font(.headline).foregroundStyle(.secondary)
                Text(verbatim:version)
                    .font(.system(size:36,weight:.bold,design:.rounded)).monospacedDigit()
                    .foregroundStyle(DeskPalette.accent).lineLimit(1).minimumScaleFactor(0.65)
                    .environment(\.layoutDirection,.leftToRight)
                    .textSelection(.enabled).accessibilityIdentifier("appVersion")
            }
            Button {
                dismiss()
                MacUpdates.shared.check()
            } label: {
                Label("فحص التحديثات",systemImage:"arrow.triangle.2.circlepath")
                    .frame(minWidth:148)
            }.deskButtons(primary:true).controlSize(.large)
            Toggle("فحص التحديثات تلقائياً كل يوم",isOn:$automatic)
                .toggleStyle(.switch).controlSize(.small)
                .onChange(of:automatic){_,on in MacUpdates.shared.setAutomatic(on)}
            Divider()
            VStack(spacing:3){
                Image(nsImage:NSImage(named:"DeveloperPortrait") ?? NSApp.applicationIconImage)
                    .resizable().scaledToFill().frame(width:62,height:62).clipShape(Circle())
                    .overlay(Circle().strokeBorder(.white.opacity(0.8),lineWidth:2))
                    .shadow(color:.black.opacity(0.14),radius:5,y:2)
                    .accessibilityLabel("صورة المطوّر").accessibilityIdentifier("developerPortrait")
                Text("تطوير").font(.callout).foregroundStyle(.secondary)
                Text(verbatim:"Emad Hasnawi").font(.title3.weight(.semibold))
            }
        }.frame(maxWidth:.infinity)
    }
}
