import SwiftUI

struct DeskSidebar:View {
    static let sections:[Desk]=[.home,.deduction,.transfers,.bank,.archive,.accounts]
    let selected:Desk
    let navigate:(Desk)->Void
    var openSettings:((SettingsShortcut)->Void)?
    var findPerson:(()->Void)?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @LocalState private var hovered:Desk?
    @FocusState private var focus:Desk?
    @Namespace private var highlight

    static func parent(_ desk:Desk)->Desk{
        if Desk.transferPages.contains(desk){return .transfers}
        return desk.registerDestination
    }
    private func name(_ desk:Desk)->String{
        desk == .transfers ? "تحويلات مالية":desk.title
    }
    var body:some View{
        VStack(spacing:0){
            if let findPerson {
                Button(action:findPerson){
                    HStack(spacing:7){
                        Image(systemName:"magnifyingglass").font(.system(size:14,weight:.medium))
                        Text("بحث عن منتسب").lineLimit(1).minimumScaleFactor(0.8)
                        Spacer(minLength:0)
                        Text("⌘F").font(.caption.monospaced()).environment(\.layoutDirection,.leftToRight)
                    }
                    .foregroundStyle(DeskPalette.railText).padding(.horizontal,11).frame(height:34)
                    .background { DeskGlass(shape: Capsule(style: .circular),color:.white,strength:0.09).environment(\.colorScheme,.dark) }.contentShape(Capsule())
                }.buttonStyle(.plain).padding(.horizontal,12).padding(.top,12)
                .help("البحث الشامل عن منتسب  ⌘F")
            }
            ScrollView{
                VStack(spacing:6){
                    ForEach(Self.sections){desk in
                        row(desk)
                    }
                }.padding(.horizontal,9).padding(.vertical,14)
            }.scrollBounceBehavior(.basedOnSize)
            Divider().padding(.horizontal,14)
            TransferControl()
            HStack(spacing:8){
                SettingsGear { item in
                    if let openSettings {openSettings(item)} else {navigate(.settings)}
                }
                Spacer(minLength:0)
                Text("محاسبي").font(.callout.weight(.semibold)).foregroundStyle(DeskPalette.railText)
            }.padding(.horizontal,15).padding(.vertical,11)
        }
        .frame(maxWidth:.infinity,maxHeight:.infinity)
        .background { DeskPalette.rail.ignoresSafeArea() }
        .animation(reduceMotion ? nil:.easeInOut(duration:0.2),value:selected)
        .navigationTitle("محاسبي")
    }
    private func row(_ desk:Desk)->some View{
        let chosen=selected==desk
        let over=hovered==desk
        let color=DeskPalette.highlight
        let shape=RoundedRectangle(cornerRadius:16,style:.continuous)
        return Button{focus=desk; navigate(desk)}label:{
            HStack(spacing:11){
                Image(systemName: desk.icon)
                    .font(.system(size:16,weight:.semibold)).symbolRenderingMode(.monochrome)
                    .foregroundStyle(chosen ? color : DeskPalette.railText).frame(width:32,height:32)
                    .background(.white.opacity(chosen ? 0.13 : 0.06),in:RoundedRectangle(cornerRadius:9,style:.continuous))
                    .overlay(RoundedRectangle(cornerRadius:9).stroke(.white.opacity(0.21),lineWidth:0.7))
                    .scaleEffect(over && !reduceMotion ? 1.06:1)
                Text(name(desk)).foregroundStyle(chosen ? Color.white : DeskPalette.railText).font(.system(size:14,weight:chosen ? .bold:.medium))
                    .lineLimit(1).minimumScaleFactor(0.80)
                Spacer(minLength:0)
                if chosen{
                    Capsule().fill(color).frame(width:4,height:19)
                }
            }
            .padding(.horizontal,10).frame(maxWidth:.infinity,minHeight:50)
            .background{
                if chosen{
                    DeskGlass(shape: shape,
                              color:color, strength:0.12)
                        .environment(\.colorScheme,.dark)
                        .matchedGeometryEffect(id:"selected",in:highlight)
                }else if over || focus == desk{
                    shape.fill(Color.white.opacity(0.085))
                }
            }.contentShape(Rectangle())
        }.buttonStyle(.plain)
        .focusable().focusEffectDisabled().focused($focus,equals:desk)

        .onHover{inside in
            withAnimation(reduceMotion ? nil:.easeOut(duration:0.13)){
                if inside{hovered=desk}else if hovered==desk{hovered=nil}
            }
        }
        .onMoveCommand{direction in
            guard direction == .up || direction == .down,let i=Self.sections.firstIndex(of:desk) else{return}
            let next=i+(direction == .up ? -1:1)
            guard Self.sections.indices.contains(next) else{return}
            focus=Self.sections[next]
            navigate(Self.sections[next])
        }
        .accessibilityLabel(name(desk))
        .accessibilityAddTraits(chosen ? .isSelected:[])
    }
}

private struct SettingsGear:View {
    let open:(SettingsShortcut)->Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var expanded=false
    @State private var pending:SettingsShortcut?

    var body:some View {
        Button {expanded.toggle()} label:{
            Image(systemName:"gearshape.fill").font(.system(size:19,weight:.medium))
                .rotationEffect(.degrees(expanded && !reduceMotion ? 90:0))
                .animation(reduceMotion ? nil:.easeInOut(duration:0.3),value:expanded)
                .foregroundStyle(expanded ? DeskPalette.highlight:DeskPalette.railText)
                .frame(width:36,height:34)
                .background { DeskGlass(shape: Capsule(style: .circular),color:.white,strength:0.09).environment(\.colorScheme,.dark) }
                .contentShape(Rectangle())
        }.buttonStyle(.plain)
        .help("الوصول السريع إلى الإعدادات").accessibilityLabel("الإعدادات")
        .popover(isPresented:$expanded,arrowEdge:.bottom){
            SettingsActions {item in
                pending=item
                expanded=false
            }.onDisappear {
                if let pending {
                    self.pending=nil
                    open(pending)
                }
            }
        }
    }
}

struct SettingsActions:View {
    let select:(SettingsShortcut)->Void
    @State private var hovered:SettingsShortcut?
    var body:some View {
        VStack(spacing:2){
            ForEach(SettingsShortcut.allCases){item in
                if item == .all {Divider().padding(.vertical,4)}
                Button {select(item)} label:{
                    HStack(spacing:10){
                        item.badge(24)
                        Text(item.title).font(.body.weight(.medium))
                        Spacer()
                        Image(systemName:"chevron.forward").font(.caption.bold()).foregroundStyle(.secondary)
                    }.padding(.horizontal,9).frame(height:38)
                    .background { if hovered == item { DeskGlass(shape: RoundedRectangle(cornerRadius:10), strength:0.14) } }
                    .contentShape(Rectangle())
                }.buttonStyle(.plain)
                .onHover {inside in
                    if inside {hovered=item} else if hovered == item {hovered=nil}
                }
            }
        }.padding(8).frame(width:234).environment(\.layoutDirection,.rightToLeft)
    }
}

// The worker owns the transfer. Closing this popover or folding the sidebar
// only stops the progress display, never the underlying operation.
struct TransferContext {
    enum Kind:String {
        case sync="مزامنة",upload="رفع نسخة",download="تنزيل نسخة",send="إرسال",receive="استلام",export="تصدير",restore="استيراد",save="حفظ",open="فتح البيانات"
        var symbol:String{
            switch self{
            case .upload:"icloud.and.arrow.up"
            case .download:"icloud.and.arrow.down"
            case .send,.receive:"wifi"
            case .export:"square.and.arrow.up"
            case .restore:"square.and.arrow.down"
            case .save:"internaldrive"
            case .open:"folder"
            case .sync:"arrow.triangle.2.circlepath"
            }
        }
    }
    var kind:Kind?
    var message=""
    var meter:DriveMeter?
    var wifi:WiFiSession?
    var canPause=false,canCancel=true
    var stop:()->Void={}
    var showDetail:()->Void={}
    var reading:DriveMeter.Reading?{
        if let state=wifi?.status,state.total>0 {
            return .init(total:state.total,received:min(state.total,max(0,state.done)),checked:nil)
        }
        guard let r=meter?.reading,r.total>0 else{return nil}
        return r
    }
    var caption:String{
        if reading?.checked != nil{return "فحص النسخة"}
        if wifi?.status.code != nil{return "رمز الاقتران"}
        return kind?.rawValue ?? "المزامنة والنقل"
    }
}
private enum TransferContextKey:EnvironmentKey{
    static let defaultValue=TransferContext()
}
extension EnvironmentValues{
    var transferContext:TransferContext{
        get{self[TransferContextKey.self]}
        set{self[TransferContextKey.self]=newValue}
    }
}


// Keep the work scoped to this window. A disappearing progress view removes
// only its own entry, even if another job has started in the meantime.
@Observable final class WindowActivity {
    struct Job:Identifiable { let id:UUID;var fraction:Double?;let label:ProgressViewStyleConfiguration.Label?;var detail:String? }
    var jobs:[Job]=[]
}
private struct WorkDetailKey:EnvironmentKey {static let defaultValue:String?=nil}
private struct ActivityKey:EnvironmentKey {
    static let defaultValue:WindowActivity?=nil
}
extension EnvironmentValues {
    var workDetail:String? {
        get{self[WorkDetailKey.self]}
        set{self[WorkDetailKey.self]=newValue}
    }
    var windowActivity:WindowActivity? {
        get{self[ActivityKey.self]}
        set{self[ActivityKey.self]=newValue}
    }
}
struct WorkProgressStyle:ProgressViewStyle {
    let activity:WindowActivity
    func makeBody(configuration:Configuration)->some View {
        Tracked(configuration:configuration,activity:activity)
    }
    private struct Tracked:View {
        let configuration:ProgressViewStyleConfiguration
        let activity:WindowActivity
        @Environment(\.workDetail) private var detail
        @LocalState private var id=UUID()
        var body:some View {
            ProgressView(configuration).progressViewStyle(.automatic)
                .onAppear{
                    if !activity.jobs.contains(where:{$0.id==id}){
                        activity.jobs.append(.init(id:id,fraction:configuration.fractionCompleted,label:configuration.label,detail:detail))
                    }
                }
                .onChange(of:detail){_,value in
                    if let i=activity.jobs.firstIndex(where:{$0.id==id}){activity.jobs[i].detail=value}
                }
                .onChange(of:configuration.fractionCompleted){_,fraction in
                    if let i=activity.jobs.firstIndex(where:{$0.id==id}){activity.jobs[i].fraction=fraction}
                }
                .onDisappear{activity.jobs.removeAll{$0.id==id}}
        }
    }
}

struct TransferControl:View {
    var compact=false
    @Environment(\.transferContext) private var state
    @Environment(\.windowActivity) private var activity
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @LocalState private var shown=false
    @LocalState private var hover=false
    @LocalState private var pinned=false
    var body:some View {
        if state.kind != nil || activity?.jobs.isEmpty==false {
            Group{
                if state.kind != nil {
                    Button{pinned=true;shown=true}label:{
                        if state.meter != nil || state.wifi != nil {
                            TimelineView(.periodic(from:.now,by:0.5)){_ in
                                ring(state.reading.map{Double($0.checked ?? $0.received)/Double($0.total)},state.caption)
                            }
                        }else{ring(nil,state.caption)}
                    }
                    .buttonStyle(.plain)
                }else if let job=activity?.jobs.last{
                    ring(job.fraction,job.detail ?? "عملية جارية")
                }
            }
            .onHover{hover=$0}
            .task(id:hover){
                if !hover{if !pinned{shown=false};return}
                do{try await Task.sleep(for:.milliseconds(300))}catch{return}
                if hover && !AppLock.shared.locked{shown=true}
            }
            .popover(isPresented:$shown,arrowEdge:compact ? .bottom:.leading){
                Group{
                    if pinned && state.kind != nil{
                        TransferPopover(state:state,close:{shown=false})
                    }else if state.kind != nil{
                        TransferHint(state:state)
                    }else if let job=activity?.jobs.last{
                        Group{
                            if let detail=job.detail{Text(detail)}
                            else if let label=job.label{label}
                            else{Text("جارٍ معالجة البيانات…")}
                        }.font(.callout).padding(12)
                    }
                }
                .environment(\.layoutDirection,.rightToLeft)
                .progressViewStyle(.automatic)
            }
            .onChange(of:shown){_,visible in if !visible{pinned=false}}
            .onReceive(AppLock.shared.$locked){if $0{shown=false}}
            .onDisappear{shown=false;hover=false;pinned=false}
            .frame(maxWidth:compact ? 36:.infinity,alignment:.leading)
            .padding(.horizontal,compact ? 0:15).padding(.top,compact ? 0:10)
        }
    }
    private func ring(_ progress:Double?,_ title:String)->some View {
        let fraction=progress.flatMap{$0.isFinite ? min(1,max(0,$0)):nil}
        let text=fraction.map{String(Int(($0*100).rounded(.down)))+"٪"} ?? ""
        return ZStack{
            Circle().stroke((compact ? Color.secondary : DeskPalette.railText).opacity(0.24),lineWidth:3)
            if let fraction{
                Circle().trim(from:0,to:fraction).stroke(compact ? DeskPalette.accent : DeskPalette.highlight,style:StrokeStyle(lineWidth:3,lineCap:.round))
                    .rotationEffect(.degrees(-90))
                    .animation(reduceMotion ? nil:.linear(duration:0.2),value:fraction)
                Text(text).foregroundStyle(compact ? Color.primary : DeskPalette.railText).font(.system(size:10,weight:.bold,design:.rounded)).monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.7).frame(width:27)
            }else{
                ProgressView().progressViewStyle(.circular).controlSize(.small)
            }
        }
        .frame(width:32,height:32).frame(width:36,height:36).contentShape(Circle())
        .environment(\.layoutDirection,.leftToRight)
        .accessibilityElement(children:.ignore).accessibilityLabel(title).accessibilityValue(text)

    }
}

struct TransferHint:View {
    let state:TransferContext
    var body:some View{
        Group{
            if state.meter != nil || state.wifi != nil {
                TimelineView(.periodic(from:.now,by:0.5)){_ in details(state.reading)}
            }else{details(nil)}
        }.padding(13).frame(width:250)
    }
    private func details(_ reading:DriveMeter.Reading?)->some View{
        let title = switch state.kind {
        case .send: "إرسال النسخة عبر الواي فاي"
        case .receive: "استلام النسخة عبر الواي فاي"
        case .download where reading != nil: reading?.checked != nil ? "التحقق من بصمة النسخة":"تنزيل النسخة من OneDrive"
        case .upload where reading != nil: "رفع النسخة إلى OneDrive"
        default: state.message
        }
        return VStack(alignment:.leading,spacing:8){
            Label(title,systemImage:state.kind?.symbol ?? "clock").font(.headline)
            if let reading{
                let done=min(reading.total,max(0,reading.checked ?? reading.received))
                row(reading.checked == nil ? "المكتمل":"تم فحصه",done)
                row("المتبقي",reading.total-done)
            }else if state.wifi != nil{
                Text("بانتظار اتصال الجهاز الآخر…").foregroundStyle(.secondary)
            }
        }.frame(maxWidth:.infinity,alignment:.leading).fixedSize(horizontal:false,vertical:true)
    }
    private func row(_ title:String,_ bytes:Int64)->some View{
        HStack{
            Text(title).foregroundStyle(.secondary)
            Spacer()
            Text(TransferPanel.bytes(bytes)).monospacedDigit()
        }.font(.callout)
    }
}

struct TransferPopover:View{
    let state:TransferContext
    let close:()->Void
    var body:some View{
        VStack(alignment:.leading,spacing:14){
            HStack{
                Text(state.kind?.rawValue ?? "حالة العملية").font(.title3.bold())
                Spacer()
                Button(action:close){Image(systemName:"xmark.circle.fill").foregroundStyle(.secondary)}
                    .buttonStyle(.plain).accessibilityLabel("إغلاق").keyboardShortcut(.cancelAction)
            }
            if let kind=state.kind{
                if state.meter==nil && state.wifi==nil{
                    Label(state.message,systemImage:kind.symbol).fixedSize(horizontal:false,vertical:true)
                }
                if state.meter != nil || state.wifi != nil{
                    TimelineView(.periodic(from:.now,by:0.5)){_ in
                        if let read=state.reading{
                            TransferPanel(reading:read,wifiSend:state.wifi?.send,uploading:kind == .upload)
                        }else if state.wifi != nil{
                            Button("عرض تفاصيل الاقتران"){close();state.showDetail()}
                        }
                    }
                }else{ProgressView().progressViewStyle(.linear)}
                HStack{
                    Button("متابعة بالخلفية",action:close)
                    Spacer()
                    if state.canCancel{
                        Button(state.canPause ? "إيقاف مؤقت":"إلغاء العملية"){close();state.stop()}
                    }
                }
            }
        }.padding(18).frame(width:state.kind != nil && (state.meter != nil || state.wifi != nil) ? 520:340)
    }
}
