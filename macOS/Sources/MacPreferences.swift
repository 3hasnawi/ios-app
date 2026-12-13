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
        case .updates: "تحديث التطبيق"
        case .all: "كل الإعدادات"
        }
    }
    var symbol:String {
        switch self {
        case .backup: "icloud.fill"
        case .appearance: "paintpalette.fill"
        case .storage: "internaldrive.fill"
        case .security: "lock.shield.fill"
        case .updates: "arrow.triangle.2.circlepath"
        case .all: "gearshape.fill"
        }
    }
    var tint:Color {
        switch self {
        case .backup:.blue
        case .appearance:.purple
        case .storage:.indigo
        case .security:.teal
        case .updates:.green
        case .all:.secondary
        }
    }
    var height:CGFloat {
        switch self {
        case .backup:440
        case .appearance,.all:520
        case .storage:560
        case .security:325
        case .updates:350
        }
    }
    func badge(_ size:CGFloat)->some View {
        Image(systemName:symbol).font(.system(size:size*0.53,weight:.semibold))
            .foregroundStyle(.white).frame(width:size,height:size)
            .background(tint.gradient,in:RoundedRectangle(cornerRadius:size*0.25,style:.continuous))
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
                    }.padding(8).background(selection==item ? item.tint.opacity(0.15):.clear,in:RoundedRectangle(cornerRadius:9))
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
            channel("OneDrive","cloud.fill",.blue,.upload,.cloud,"رفع")
            Divider()
            channel("ملف محلي","folder.fill",.indigo,.export,.local,"تصدير")
            Divider()
            channel("الواي فاي","wifi",.teal,.send,.receive,"إرسال")
        }.buttonStyle(.bordered)
    }
    var body:some View {
        HStack(spacing:0){
            if shortcut == .all {rail;Divider()}
            VStack(spacing:0){
                HStack(spacing:12){
                    pane.badge(36)
                    VStack(alignment:.leading,spacing:2){
                        Text(pane.title).font(.title2.bold())
                        Text(shortcut == .all ? "كل الإعدادات":"إعدادات محاسبي").font(.callout).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("تم"){dismiss()}.keyboardShortcut(.cancelAction).buttonStyle(.borderedProminent)
                }.padding(.horizontal,20).padding(.vertical,14)
                Divider()
                MacPreferences(snapshot:snapshot,revision:revision,lock:.shared,tools:AnyView(transferTools),pane:pane,
                               importData:{perform(.manage)},reconnect:{perform(.reconnect)}).id(pane)
            }.background(Color(nsColor:.windowBackgroundColor))
        }.frame(width:shortcut == .all ? 760:550,height:shortcut.height)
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
                        Button("إعادة ربط حساب OneDrive…") {reconnect?()}.buttonStyle(.link)
                    }
                }
            }
            if shows(.security){SecuritySection(lock:lock)}
            if shows(.appearance) {
                Section("عام"){
                    Picker("صفحة البداية عند فتح البيانات",selection:$start){
                        ForEach(TableAppearance.pages){p in Label(p.title,systemImage:p.icon).tag(p.rawValue)}
                    }
                    Picker("ألوان التطبيق",selection:$theme){
                        Text("تلقائي").tag(0);Text("فاتح").tag(1);Text("داكن").tag(2)
                    }.pickerStyle(.segmented)
                    Button("استعادة الكشوف المثبّتة الافتراضية"){pinned=Desk.defaults.map(\.rawValue).joined(separator:",")}
                }
                Section("جداول السجلات"){
                    Picker("الخط",selection:$family){
                        Text("خط النظام").tag("system")
                        Text("Arial").tag("Arial")
                    }
                    Stepper("حجم الخط  \(size)",value:$size,in:12...17)
                    Picker("شكل الأرقام",selection:$eastern){
                        Text("123").tag(false);Text("١٢٣").tag(true)
                    }.pickerStyle(.segmented)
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
                                .buttonStyle(.borderedProminent).controlSize(.large)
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
                    UpdateSettings()
                    LabeledContent("إصدار الماك",value:Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String ?? "—")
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
        let metadata=size("revision.json")+bytes(store.root.appendingPathComponent("current.json"))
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
        let main=[("الرواتب",Color.blue),("الاستقطاعات",Color.orange),("الملاك",Color.teal),("أرشيف الكتب",Color.purple)]
        var result=main.map{Slice(id:$0.0,size:data.entries[$0.0] ?? 0,color:$0.1)}
        let rest=data.archiveBytes-result.reduce(Int64(0)){$0+$1.size}
        if !zipOnly {
            result.append(Slice(id:"قاعدة البيانات",size:data.database,color:.indigo))
            result.append(Slice(id:"الفهرس المحلي",size:data.index+data.ocr,color:.pink))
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
                Picker("نطاق المساحة",selection:$zipOnly){
                    Text("على الماك").tag(false)
                    Text("داخل النسخة").tag(true)
                }.pickerStyle(.segmented).labelsHidden().frame(maxWidth:245).onChange(of:zipOnly){selected=nil}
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

struct MacRelease:Decodable {
    struct Asset:Decodable{let name:String;let size:Int64}
    let tag_name:String,prerelease:Bool,draft:Bool,assets:[Asset]
    var version:String{String(tag_name.dropFirst("macos-v".count))}
    private static func parts(_ s:String)->[Int]?{
        let pieces=s.split(separator:".",omittingEmptySubsequences:false)
        let numbers=pieces.compactMap{Int($0)}
        guard (2...3).contains(numbers.count),numbers.allSatisfy({$0>=0}),
              numbers.map({String($0)}).joined(separator:".")==s else{return nil}
        return numbers.count==2 ? numbers+[0]:numbers
    }
    static func newest(_ data:Data,installed:String)throws->String?{
        guard let current=parts(installed) else{throw URLError(.cannotParseResponse)}
        var best=current,result:String?
        for release in try JSONDecoder().decode([Self].self,from:data){
            guard !release.prerelease,!release.draft,release.tag_name.hasPrefix("macos-v"),
                  let next=parts(release.version),best.lexicographicallyPrecedes(next),
                  release.assets.contains(where:{$0.name=="MahasibiMac.dmg" && $0.size>0}) else{continue}
            best=next;result=release.version
        }
        return result
    }
}

@MainActor final class MacUpdates:ObservableObject{
    static let shared=MacUpdates()
    @Published var message=""
    @Published var available:String?
    @Published var checking=false
    func check(automatic:Bool)async{
        let defaults=UserDefaults.standard
        let last=defaults.double(forKey:"macLastCheck")
        guard !checking,let installed=Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String else{return}
        if automatic,Date().timeIntervalSince1970-last<86400{return}
        checking=true
        defer{checking=false}
        do{
            var request=URLRequest(url:URL(string:"https://api.github.com/repos/3hasnawi/ios-app/releases?per_page=100")!,timeoutInterval:20)
            request.setValue("MahasibiMac/"+installed,forHTTPHeaderField:"User-Agent")
            let session=URLSession(configuration:.ephemeral)
            defer{session.finishTasksAndInvalidate()}
            let (data,response)=try await session.data(for:request)
            guard (response as? HTTPURLResponse)?.statusCode==200,data.count<=8*1024*1024 else{throw URLError(.badServerResponse)}
            available=try MacRelease.newest(data,installed:installed)
            defaults.set(Date().timeIntervalSince1970,forKey:"macLastCheck")
            defaults.set(available ?? "",forKey:"macAvailable")
            defaults.set(installed,forKey:"macCheckedVersion")
            message=available==nil ? "لا يوجد إصدار ماك أحدث منشور.":""
        }catch{if !Task.isCancelled{message="تعذّر فحص الإصدارات المنشورة. حاول لاحقاً."}}
    }
    func launch() async{
        let defaults=UserDefaults.standard
        if defaults.string(forKey:"macCheckedVersion")==Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String{
            if let saved=defaults.string(forKey:"macAvailable"),!saved.isEmpty{available=saved}
        }else{defaults.removeObject(forKey:"macLastCheck")}
        if defaults.bool(forKey:"autoCheckMac"){await check(automatic:true)}
    }
}
private struct UpdateSettings:View{
    @ObservedObject var updates=MacUpdates.shared
    @AppStorage("autoCheckMac") private var automatic=false
    var body:some View{
        Toggle("فحص تحديثات الماك عند التشغيل مرة باليوم",isOn:$automatic)
            .onChange(of:automatic){_,on in if on{Task{await updates.check(automatic:true)}}}
        HStack{
            Button("فحص التحديثات الآن"){Task{await updates.check(automatic:false)}}.disabled(updates.checking)
            if updates.checking{ProgressView().controlSize(.small)}
            if let version=updates.available,let url=URL(string:"https://github.com/3hasnawi/ios-app/releases/tag/macos-v"+version){
                Link("عرض إصدار \(version) على GitHub",destination:url)
            }
        }
        if !updates.message.isEmpty{Text(updates.message).foregroundStyle(.secondary)}
        Text("يبحث في إصدارات GitHub العامة دون إرسال ملفاتك. اختر فتح صفحة الإصدار للتنزيل والتثبيت يدوياً.").font(.caption)
    }
}
