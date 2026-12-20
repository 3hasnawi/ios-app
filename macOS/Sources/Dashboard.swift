import SwiftUI
import CryptoKit

// Keep only the latest small dashboard response in the revision directory.
// Archive exports never include this file. Bump the schema when review rules change.
struct OverviewCache {
    let url:URL
    let key:Data
    private let limit=512*1024
    init(archive:URL,revision:LocalRevision,month:String){
        url=archive.deletingLastPathComponent().appendingPathComponent("dashboard.cache")
        let build=Bundle.main.object(forInfoDictionaryKey:"CFBundleVersion") as? String ?? ""
        key=Data("dashboard-v1|\(build)|\(revision.id)|\(revision.digest)|\(month)|".utf8)
    }
    func read()->Data? {
        guard let info=try? url.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey]),
              info.isRegularFile==true,info.isSymbolicLink != true,let size=info.fileSize,size>32,size<=limit+32,
              let bytes=try? Data(contentsOf:url),bytes.count==size else{return nil}
        let body=Data(bytes.dropFirst(32))
        guard bytes.prefix(32).elementsEqual(SHA256.hash(data:key+body)) else{return nil}
        return body
    }
    func save(_ bytes:Data){
        guard bytes.count<=limit,!Task.isCancelled else{return}
        let file=Data(SHA256.hash(data:key+bytes))+bytes
        try? file.write(to:url,options:.atomic)
    }
}

struct MonthlyOverview:Decodable,Sendable {
    struct Rank:Decodable,Sendable {let category,title:String;let count:Int}
    struct Agency:Decodable,Sendable {
        let name,month:String
        enum CodingKeys:String,CodingKey{case name="Agency",month="Month"}
    }
    struct Review:Decodable,Sendable,Identifiable {
        let section,title,action,note:String
        let priority:Int,count:Int?
        let agencies:[Agency]?
        var id:String{section+"|"+title}
        var category:String{section=="salary" ? "الرواتب":section=="agency" ? "جهات التنفيذ":"الاستقطاعات"}
        var urgency:String{priority==0 ? "أولوية عالية":priority==1 ? "تحتاج مراجعة":"للاطلاع"}
    }
    let month:String,previous:String?,priorPay:String?,bank:String?
    let ranks:[Rank],alerts:[Review],blocked:Bool
    var revisionID:UUID?=nil
    static func load(month:String,revision:LocalRevision?,store:PayrollStore = .standard)throws->Self{
        try Task.checkCancellation()
        let cache=revision.map{OverviewCache(archive:store.archive($0.id),revision:$0,month:month)}
        func decode(_ bytes:Data)throws->Self {
            var result=try JSONDecoder().decode(Self.self,from:bytes)
            guard result.month==month else{throw StoreProblem.damaged}
            result.revisionID=revision?.id
            return result
        }
        if let revision,let bytes=cache?.read(),let result=try? decode(bytes),try store.history().current==revision{
            return result
        }
        return try ReportSession.shared.request(["operation":"report","kind":"dashboard","month":month],revision:revision,store:store){bytes,_ in
            let result=try decode(bytes)
            if let revision,try store.history().current==revision{cache?.save(bytes)}
            return result
        }
    }
}

private struct HomeRankStrip:View {
    let ranks:[MonthlyOverview.Rank]?
    let eastern:Bool
    let open:(String)->Void
    private static let groups:[(title:String,icon:String,color:Color)]=[
        ("ضباط","star.fill",DeskPalette.amber),
        ("مفوضون","shield.lefthalf.filled",DeskPalette.blue),
        ("مراتب","person.2.fill",DeskPalette.violet),
        ("موظفون","briefcase.fill",DeskPalette.teal),
        ("عقود","doc.text.fill",DeskPalette.rose)
    ]
    @State private var hovered:String?

    private func count(_ value:Int)->String {
        TableAppearance.display(value.formatted(.number.locale(Locale(identifier:"en_US"))),eastern:eastern)
    }

    var body:some View {
        HStack(spacing:0) {
            ForEach(Self.groups.indices,id:\.self){index in
                let group=Self.groups[index]
                let items=ranks?.filter{$0.category==group.title} ?? []
                let amount=ranks == nil ? "…":count(items.reduce(0){$0+$1.count})
                if index>0 {Divider().frame(height:30)}
                Menu {
                    ForEach(items,id:\.title){rank in
                        Button(rank.title+"   "+count(rank.count)){open(rank.title)}
                    }
                } label:{
                    HStack(spacing:4){
                        Image(systemName:group.icon)
                            .font(.system(size:14,weight:.medium)).foregroundStyle(group.color)
                            .frame(width:27,height:27)
                            .background(group.color.opacity(0.13),in:RoundedRectangle(cornerRadius:9))
                        VStack(alignment:.leading,spacing:2){
                            Text(group.title).font(.callout).foregroundStyle(.secondary)
                            Text(amount).font(.system(size:16,weight:.semibold,design:.rounded)).monospacedDigit()
                        }.lineLimit(1).minimumScaleFactor(0.72).layoutPriority(1)
                        Spacer(minLength:0)
                        Image(systemName:"chevron.down").font(.system(size:9,weight:.semibold)).foregroundStyle(.secondary)
                    }.padding(.horizontal,5).frame(maxWidth:.infinity,minHeight:52)
                        .background { DeskGlass(shape: RoundedRectangle(cornerRadius:12), color:group.color, strength:hovered==group.title ? 0.12:0.045) }
                        .contentShape(Rectangle())
                }.menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
                    .disabled(items.isEmpty)
                    .onHover{inside in
                        if inside && !items.isEmpty {hovered=group.title}
                        else if hovered==group.title {hovered=nil}
                    }
                    .accessibilityLabel(group.title).accessibilityValue(amount)
            }
        }.padding(4).background(DeskPalette.card,in:RoundedRectangle(cornerRadius:14))
            .overlay(RoundedRectangle(cornerRadius:14).stroke(.quaternary))
    }
}

struct HomeOverview:View {
    let salary:MonthStats?,cuts:MonthStats?
    let month:String,revision:LocalRevision?
    @Binding var cached:MonthlyOverview?
    let open:(Desk,String)->Void
    let manage:()->Void
    @LocalState private var error=""
    @LocalState private var retry=0
    @LocalState private var selected:MonthlyOverview.Review?
    @AppStorage("deskEastern") private var eastern=false
    private var data:MonthlyOverview?{cached?.month==month && cached?.revisionID==revision?.id ? cached:nil}
    private var loading:Bool{data==nil && error.isEmpty}
    private func metric(_ title:String,_ value:String,_ caption:String,_ section:Desk,_ tint:Color)->some View{
        Button{open(section,"")}label:{
            VStack(alignment:.leading,spacing:7){
                HStack{
                    Image(systemName:section.icon).foregroundStyle(tint)
                    Text(title).font(.headline).lineLimit(1).minimumScaleFactor(0.75)
                    Spacer(minLength:0)
                }
                Text(TableAppearance.display(value,eastern:eastern)).font(.system(size:24,weight:.semibold,design:.rounded))
                    .monospacedDigit().lineLimit(1).minimumScaleFactor(0.48)
                Text(TableAppearance.display(caption,eastern:eastern)).font(.callout).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.75)
            }.padding(12).frame(maxWidth:.infinity,alignment:.leading)
                .background { DeskGlass(shape: RoundedRectangle(cornerRadius:14),color:tint,strength:0.11) }
        }.buttonStyle(.plain)
    }
    var body:some View{
        VStack(alignment:.leading,spacing:12){
            HStack(spacing:10){
                metric("صافي الرواتب",salary?.amount ?? "—","\(salary?.count ?? 0) منتسب · د.ع",.salary,DeskPalette.teal)
                metric("إجمالي الاستقطاعات",cuts?.amount ?? "—","\(cuts?.count ?? 0) قيد · د.ع",.deduction,DeskPalette.amber)
                metric("مجموع كشف البنك",data?.bank ?? (loading ? "…":"—"),"كشف الشهر · د.ع",.bank,DeskPalette.blue)
            }
            if loading || data?.ranks.isEmpty == false {
                HomeRankStrip(ranks:data?.ranks,eastern:eastern){open(.salary,$0)}
            }
            if let salary,salary.missing>0 {
                Label("صافي ناقص في \(salary.missing) قيد",systemImage:"exclamationmark.triangle").foregroundStyle(Color.reviewWarning)
            }
            if let cuts,cuts.missing>0 {
                Label("مبلغ ناقص في \(cuts.missing) قيد",systemImage:"exclamationmark.triangle").foregroundStyle(Color.reviewWarning)
            }
            DailyColumns{
                PinnedPanel{open($0,"")}
                ReviewPanel(data:data,error:error,retry:{retry+=1},action:{review($0)})
            }
        }
        .task(id:(revision?.id.uuidString ?? "demo")+month+String(retry)){
            guard data==nil else{return}
            let source=revision,period=month
            error=""
            guard !period.isEmpty else{error="اختر شهر العمل لعرض الحالات.";return}
            do{
                let result=try await letterTask{try MonthlyOverview.load(month:period,revision:source)}
                if !Task.isCancelled{cached=result}
            }catch{if !Task.isCancelled{self.error=error.localizedDescription}}
        }
        .sheet(item:$selected){review in
            AgencyCases(review:review,revision:revision)
                .environment(\.layoutDirection,.rightToLeft)
        }
    }
    @ViewBuilder private func review(_ item:MonthlyOverview.Review)->some View{
            switch item.action{
            case "report":
                ReportButton(title:"عرض الكشف",request:.init(kind:"homeDeductions",month:month,revision:revision,name:item.title))
            case "agency":
                Button("عرض الجهات"){selected=item}
            case "import":
                Button("استيراد بيانات",action:manage)
            case "audit":
                Button("فتح التدقيق"){open(.audit,item.count==nil ? "":item.title)}
            default:
                Button("فتح القسم"){open(item.action=="bank" ? .bank:.deduction,"")}
            }
    }
}

private struct AgencyCases:View {
    let review:MonthlyOverview.Review,revision:LocalRevision?
    @Environment(\.dismiss) private var dismiss
    @LocalState private var query=""
    var body:some View{
        let entries=(review.agencies ?? []).filter{query.isEmpty || PayrollSnapshot.key($0.name).contains(PayrollSnapshot.key(query))}
        VStack(alignment:.leading,spacing:14){
            HStack{Text(review.title).font(.title2.bold());Spacer();Button("تم"){dismiss()}.keyboardShortcut(.cancelAction)}
            TextField("بحث في الجهات",text:$query).textFieldStyle(.roundedBorder)
            List(entries,id:\.name){entry in
                HStack{
                    VStack(alignment:.leading,spacing:4){
                        Text(entry.name).font(.headline)
                        Text(entry.month).foregroundStyle(.secondary)
                    }
                    Spacer()
                    ReportButton(title:"كشف الجهة",request:.init(kind:"agencies",month:entry.month,revision:revision,entity:entry.name))
                }.padding(.vertical,5).deskRowSeparator()
            }.listStyle(.inset).scrollContentBackground(.hidden).background(DeskPalette.card)
            .workspaceBounds().overlay{if entries.isEmpty{Text("لا توجد جهات مطابقة").foregroundStyle(.secondary)}}
        }.padding(20).frame(width:560,height:425)
    }
}

extension Desk {
    var color: Color {
        switch self {
        case .contracts,.funding,.bank,.tax,.zero,.leave: DeskPalette.teal
        case .health,.audit,.refunds: DeskPalette.rose
        case .deduction,.history,.individual,.agencies,.grouped,.trust: DeskPalette.violet
        case .food,.archive,.fund: DeskPalette.amber
        case .custom,.csv,.variance: DeskPalette.violet
        default: DeskPalette.blue
        }
    }
}
enum HomePins {
    static let directoryItems=Desk.reports + [.deferred,.refunds,.custom,.salary,.people]
    static let options=directoryItems + [.directory]
    static func decode(_ raw:String)->[Desk]{
        var seen=Set<Desk>()
        return raw.split(separator:",").compactMap{
            guard let item=Desk(rawValue:String($0))?.registerDestination,options.contains(item),seen.insert(item).inserted else{return nil}
            return item
        }
    }
    static func encode(_ items:[Desk])->String{items.map(\.rawValue).joined(separator:",")}
}

struct PinEditor:View{
    @Binding var saved:String
    @LocalState var draft:[Desk]
    @LocalState private var search=""
    @Environment(\.dismiss) private var dismiss
    var body:some View{
        VStack(alignment:.leading,spacing:14){
            HStack{
                Label("تخصيص كشوفي المثبتة",systemImage:"pin.fill").font(.title2.bold())
                Spacer()
                Button("إلغاء"){dismiss()}.keyboardShortcut(.cancelAction)
                Button("حفظ"){saved=HomePins.encode(draft);dismiss()}.keyboardShortcut(.defaultAction)
            }
            Divider()
            HStack(alignment:.top,spacing:18){
                VStack(alignment:.leading,spacing:10){
                    HStack{
                        Text("المثبتة  \(draft.count)").font(.headline)
                        Spacer()
                        Button("استعادة الافتراضي"){draft=Desk.defaults}.deskButtons().controlSize(.small)
                    }.frame(height:28)
                    List{
                        ForEach(Array(draft.enumerated()),id:\.element){index,item in
                            HStack{
                                icon(item)
                                Text(item.title)
                                Spacer()
                                Button{draft.swapAt(index,index-1)}label:{Image(systemName:"chevron.up")}.disabled(index==0).help("نقل للأعلى")
                                Button{draft.swapAt(index,index+1)}label:{Image(systemName:"chevron.down")}.disabled(index+1==draft.count).help("نقل للأسفل")
                                Button{draft.removeAll{$0==item}}label:{Image(systemName:"minus.circle").foregroundStyle(.red)}.help("إلغاء التثبيت")
                            }.buttonStyle(.borderless).padding(.vertical,5).deskRowSeparator()
                        }.onMove{draft.move(fromOffsets:$0,toOffset:$1)}
                    }.workspaceBounds().overlay{if draft.isEmpty{Text("أضف كشفاً من القائمة").foregroundStyle(.secondary)}}
                }.frame(maxWidth:.infinity)
                VStack(alignment:.leading,spacing:10){
                    TextField("بحث في الكشوف المتاحة",text:$search).textFieldStyle(.roundedBorder).frame(height:28)
                    let available=HomePins.options.filter{!draft.contains($0) && (search.isEmpty || PayrollSnapshot.key($0.title).contains(PayrollSnapshot.key(search)))}
                    List(available){item in
                        Button{if !draft.contains(item){draft.append(item)}}label:{
                            HStack{
                                icon(item);Text(item.title);Spacer()
                                Image(systemName:"plus.circle.fill").foregroundStyle(DeskPalette.accent)
                            }.padding(.vertical,5).contentShape(Rectangle())
                        }.buttonStyle(.plain).deskRowSeparator()
                    }.workspaceBounds().overlay{if available.isEmpty{Text("لا توجد كشوف إضافية").foregroundStyle(.secondary)}}
                }.frame(maxWidth:.infinity)
            }.listStyle(.inset).scrollContentBackground(.hidden).background(DeskPalette.card)
        }.padding(20).frame(width:680,height:430).background(DeskPalette.paper)
    }
    private func icon(_ desk:Desk)->some View{
        Image(systemName:desk.icon).foregroundStyle(desk.color).frame(width:20)
    }
}

private struct PinTile:View{
    let desk:Desk,compact:Bool,open:()->Void,remove:()->Void
    @LocalState private var hovered=false
    var body:some View{
        Button(action:open){
            let layout=compact ? AnyLayout(HStackLayout(spacing:10)):AnyLayout(VStackLayout(alignment:.leading,spacing:8))
            layout{
                Image(systemName:desk.icon).font(.system(size:compact ? 15:19,weight:.medium))
                    .foregroundStyle(desk.color).frame(width:compact ? 30:37,height:compact ? 30:37)
                    .background(desk.color.opacity(0.13),in:RoundedRectangle(cornerRadius:10))
                HStack(spacing:3){
                    Text(desk.title).font(.headline).lineLimit(2).minimumScaleFactor(0.83).multilineTextAlignment(.leading)
                    Spacer(minLength:0)
                    Image(systemName:"chevron.forward").font(.caption.bold()).foregroundStyle(.tertiary)
                }
            }.padding(.horizontal,12).frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.leading)
                .background { DeskGlass(shape: RoundedRectangle(cornerRadius:14), color:desk.color, strength:hovered ? 0.16:0.065) }
                .overlay(RoundedRectangle(cornerRadius:12).stroke(desk.color.opacity(hovered ? 0.42:0.1)))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).onHover{hovered=$0}
        .contextMenu{Button("إلغاء التثبيت",systemImage:"pin.slash",action:remove)}
    }
}

private struct PinnedPanel:View{
    @AppStorage("deskPins") private var raw=HomePins.encode(Desk.defaults)
    @LocalState private var editing=false
    @LocalState private var page=0
    private var items:[Desk]{HomePins.decode(raw)}
    let open:(Desk)->Void
    var body:some View{
        VStack(alignment:.leading,spacing:10){
            HStack{
                Text("كشوفي المثبتة").font(.title3.bold())
                Spacer(minLength:4)
                Button{editing=true}label:{Label("تخصيص",systemImage:"slider.horizontal.3")}.controlSize(.small)
            }.frame(height:24)
            GeometryReader{bounds in
                let compact=bounds.size.width<330
                let columns=compact ? 1:2
                let capacity=4
                let pages=max(1,(items.count+capacity-1)/capacity)
                let current=min(page,pages-1)
                let rows=capacity/columns
                let height=max(40,(bounds.size.height-CGFloat(rows-1)*8)/CGFloat(rows))
                if items.isEmpty{
                    VStack(spacing:12){
                        Image(systemName:"pin").font(.title).foregroundStyle(.secondary)
                        Text("ثبّت الكشوف التي تستخدمها يومياً").multilineTextAlignment(.center)
                        Button("اختيار الكشوف"){editing=true}
                    }.frame(maxWidth:.infinity,maxHeight:.infinity)
                }else{
                    LazyVGrid(columns:Array(repeating:GridItem(.flexible(minimum:0),spacing:8),count:columns),spacing:8){
                        ForEach(items.dropFirst(current*capacity).prefix(capacity)){item in
                            PinTile(desk:item,compact:compact,open:{open(item)},remove:{raw=HomePins.encode(items.filter{$0 != item})})
                                .frame(height:height)
                        }
                    }
                }
            }
            HStack{
                Button("دليل الكشوف"){open(.directory)}.deskButtons().controlSize(.small)
                Spacer()
                if items.count>4{
                    let pages=(items.count+3)/4
                    Button{page-=1}label:{Image(systemName:"chevron.backward")}.disabled(page==0).help("الصفحة السابقة")
                    Text("\(page+1) من \(pages)").font(.caption).monospacedDigit()
                    Button{page+=1}label:{Image(systemName:"chevron.forward")}.disabled(page+1>=pages).help("الصفحة التالية")
                }
            }.frame(height:22)
        }.padding(14).frame(maxWidth:.infinity,minHeight:339)
        .background(DeskPalette.card,in:RoundedRectangle(cornerRadius:17))
        .overlay(RoundedRectangle(cornerRadius:17).stroke(.quaternary))
        .onChange(of:raw){page=0}
        .sheet(isPresented:$editing){PinEditor(saved:$raw,draft:items).environment(\.layoutDirection,.rightToLeft)}
    }
}

private struct DailyColumns:Layout{
    func sizeThatFits(proposal:ProposedViewSize,subviews:Subviews,cache:inout ())->CGSize{
        let width=proposal.width.flatMap{$0.isFinite ? $0:nil} ?? 780
        let column=ProposedViewSize(width:max(0,width-12)/2,height:nil)
        return CGSize(width:width,height:max(339,subviews[1].sizeThatFits(column).height))
    }
    func placeSubviews(in bounds:CGRect,proposal:ProposedViewSize,subviews:Subviews,cache:inout ()){
        let width=max(0,bounds.width-12)/2
        for (i,view) in subviews.enumerated(){
            view.place(at:CGPoint(x:bounds.minX+CGFloat(i)*(width+12),y:bounds.minY),proposal:.init(width:width,height:bounds.height))
        }
    }
}

private struct ReviewPanel<Action:View>:View{
    let data:MonthlyOverview?,error:String
    let retry:()->Void
    let action:(MonthlyOverview.Review)->Action
    @LocalState private var paused=false
    @LocalState private var hover=""
    @LocalState private var indices:[String:Int]=[:]
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Environment(\.controlActiveState) private var active
    private let sections=["salary","deduction","agency"]
    private func entries(_ section:String)->[MonthlyOverview.Review]{data?.alerts.filter{$0.section==section} ?? []}
    @LocalState private var lowPower=ProcessInfo.processInfo.isLowPowerModeEnabled
    private var shouldRotate:Bool{rotates && !paused && !reduce && active != .inactive && !lowPower}
    private var rotates:Bool{sections.contains{entries($0).count>1}}
    private func move(_ section:String,_ step:Int){
        let count=entries(section).count
        guard count>1 else{return}
        withAnimation(reduce ? nil:.easeInOut(duration:0.22)){
            indices[section]=((indices[section] ?? 0)+count+step)%count
        }
    }
    var body:some View{
        VStack(alignment:.leading,spacing:10){
            HStack{
                Text("حالات المراجعة").font(.title3.bold())
                Spacer()
                if rotates{
                    Menu{
                        ForEach(sections,id:\.self){key in
                            let cases=entries(key)
                            if let first=cases.first{
                                Section(first.category){
                                    ForEach(Array(cases.enumerated()),id:\.element.id){position,entry in
                                        Button(entry.title){indices[key]=position;paused=true}
                                    }
                                }
                            }
                        }
                    }label:{Image(systemName:"list.bullet")}.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("اختيار حالة المراجعة")
                }
                if rotates && !reduce && !lowPower{
                    Button{paused.toggle()}label:{Image(systemName:paused ? "play.fill":"pause.fill")}
                        .buttonStyle(.borderless).help(paused ? "استئناف التبديل":"إيقاف التبديل")
                }
            }.frame(height:24)
            if let data{
                ForEach(sections,id:\.self){section in
                    card(section,data)
                }
                let prior=data.blocked ? nil:data.previous
                if let prior,prior==data.priorPay{
                    Label("المقارنة مع "+prior,systemImage:"calendar").font(.callout).foregroundStyle(.secondary).frame(height:22)
                }else{
                    VStack(alignment:.leading,spacing:2){
                        Text("مقارنة الرواتب · "+(data.priorPay ?? "غير متاحة"))
                        Text("الاستقطاعات والجهات · "+(prior ?? "غير متاحة"))
                    }.font(.caption).foregroundStyle(.secondary)
                }
            }else if !error.isEmpty{
                VStack(spacing:10){
                    Label(error,systemImage:"exclamationmark.triangle")
                    Button("إعادة المحاولة",action:retry)
                }.frame(maxWidth:.infinity,maxHeight:.infinity)
            }else{
                ProgressView("جارٍ فحص قيود الشهر…").frame(maxWidth:.infinity,maxHeight:.infinity)
            }
        }.padding(14).frame(maxWidth:.infinity,minHeight:339,alignment:.topLeading)
        .background(DeskPalette.card,in:RoundedRectangle(cornerRadius:17))
        .overlay(RoundedRectangle(cornerRadius:17).stroke(.quaternary))
        .onReceive(NotificationCenter.default.publisher(for:.NSProcessInfoPowerStateDidChange)){_ in
            lowPower=ProcessInfo.processInfo.isLowPowerModeEnabled
        }
        .task(id:shouldRotate){
            guard shouldRotate else{return}
            while !Task.isCancelled{
                do{try await Task.sleep(for:.seconds(5))}catch{return}
                guard NSApp.isActive,NSApp.keyWindow?.sheetParent==nil else{continue}
                for section in sections where section != hover{move(section,1)}
            }
        }
    }
    private func card(_ section:String,_ report:MonthlyOverview)->some View{
        let rows=entries(section)
        let index=indices[section] ?? 0
        let item=rows.indices.contains(index) ? rows[index]:rows.first
        let desk:Desk=section=="salary" ? .salary:section=="agency" ? .agencies:.deduction
        let blocked=section=="agency" && report.blocked
        let tint:Color=item?.priority==0 ? .red:item?.priority==1 || blocked ? .reviewWarning:item==nil ? .secondary:DeskPalette.blue
        return VStack(alignment:.leading,spacing:6){
            HStack(spacing:6){
                Image(systemName:desk.icon).foregroundStyle(desk.color)
                Text(desk.title).font(.callout.weight(.semibold))
                Spacer(minLength:1)
                if rows.count>1{
                    Button{move(section,-1)}label:{Image(systemName:"chevron.backward")}.help("الحالة السابقة")
                    Text("\(index+1) من \(rows.count)").font(.caption).monospacedDigit()
                    Button{move(section,1)}label:{Image(systemName:"chevron.forward")}.help("الحالة التالية")
                }
            }.buttonStyle(.borderless)
            if let item{
                HStack(spacing:8){
                    if let count=item.count{
                        Text("\(count)").font(.system(size:22,weight:.semibold,design:.rounded)).foregroundStyle(tint).monospacedDigit()
                    }
                    Text(item.title.replacingOccurrences(of:" (نفس الجهة والإضبارة)",with:""))
                        .font(.callout.weight(.medium)).fixedSize(horizontal:false,vertical:true).help(item.title)
                    Spacer(minLength:0)
                    action(item).controlSize(.small).fixedSize()
                }.help(item.urgency).id(item.id)
                    .transition(.opacity).animation(reduce ? nil:.easeInOut(duration:0.2),value:item.id)
                if !item.note.isEmpty{Text(item.note).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)}
            }else{
                Text(blocked ? "لا تتوفر بيانات كافية للمقارنة.":"لا توجد حالات للمراجعة").font(.callout).foregroundStyle(.secondary)
            }
        }.padding(.horizontal,12).padding(.vertical,8).frame(maxWidth:.infinity,minHeight:74,alignment:.leading)
            .background(desk.color.opacity(0.085),in:RoundedRectangle(cornerRadius:12))
            .onHover{inside in if inside{hover=section}else if hover==section{hover=""}}
    }
}
