import SwiftUI

struct RegisterFilter:Equatable,Sendable {
    let query:String
    var agency="",year=0,number=0,offset=0
    var period:String{"\(year):\(number):\(offset)"}
    func report(_ revision:LocalRevision?)->WindowsReport{
        .init(kind:"ledgerReport",month:"",revision:revision,name:query,compare:"\(year):\(number):0",entity:agency)
    }
    func load(_ revision:LocalRevision?,store:PayrollStore = .standard)throws->RegisterPage{
        try ReportSession.shared.request(["operation":"report","kind":"ledgerRows","month":"","name":query,
            "compare":period,"entity":agency],revision:revision,store:store){bytes,_ in
            try JSONDecoder().decode(RegisterPage.self,from:bytes)
        }
    }
}
struct RegisterPage:Decodable,Sendable {
    struct Entry:Decodable,Sendable {
        let month,person,rank,agency,reference,amount,status:String
    }
    let rows:[Entry],count,people,size:Int,total:String,agencies,months:[String],years:[Int]
}
extension RegisterPage.Entry {
    func selectedReport(_ revision:LocalRevision?)->WindowsReport? {
        let key=PayrollSnapshot.period(month)
        guard key>=190001,(1...12).contains(key%100),!person.isEmpty else{return nil}
        let range=RegisterAction.Range(reference:reference,start:key,end:key)
        return WindowsReport(kind:"personRange",month:"",revision:revision,name:person,compare:range.encoded,entity:agency)
    }
}

struct DeductionRegister:View {
    struct Periods {
        let latest:Int
        let years:[Int]

        init(_ stats:[String:MonthStats]) {
            let keys=stats.compactMap { label, value -> Int? in
                guard value.storedCount>0 else {return nil}
                let key=PayrollSnapshot.period(label)
                return key>=190001 && (1...12).contains(key%100) ? key : nil
            }
            latest=keys.max() ?? 0
            years=Set(keys.map{$0/100}).sorted(by:>)
        }
    }
    let periods:Periods
    let revision:LocalRevision?
    @FocusState private var searching:Bool
    @Binding var query:String
    let saved:(LocalSession)->Void
    @LocalState private var action:RegisterAction?
    let profile:(String,String)->Void
    @LocalState private var agency=""
    @LocalState private var year=0
    @LocalState private var number=0
    @LocalState private var offset=0
    @LocalState private var loaded:RegisterFilter?
    @LocalState private var data:RegisterPage?
    @LocalState private var error=""
    @LocalState private var selection:Int?
    @Environment(\.colorScheme) private var colorScheme
    private var style=DeskTableStyle()
    init(periods:Periods, revision:LocalRevision?, query:Binding<String>,
         saved:@escaping (LocalSession)->Void, profile:@escaping (String,String)->Void) {
        self.periods=periods
        self.revision=revision
        _query=query
        self.saved=saved
        self.profile=profile
        let key=periods.latest
        _year=State(initialValue:key/100)
        _number=State(initialValue:key%100)
    }
    private var filter:RegisterFilter {
        // The engine gives a non-empty month label precedence over both selectors.
        RegisterFilter(query:query,agency:agency,year:year,number:number,offset:offset)
    }
    private func display(_ text:String)->String{style.display(text)}
    private var filtered:Bool { !query.isEmpty || year != 0 || number != 0 || !agency.isEmpty }
    private var controls:some View{
        HStack(spacing:8){
            HStack(spacing:6){
                Image(systemName:"magnifyingglass").foregroundStyle(.secondary)
                TextField("بحث في الاستقطاعات",text:$query)
                    .textFieldStyle(.plain).focused($searching)
                    .onExitCommand{if query.isEmpty{searching=false}else{query=""}}
                if !query.isEmpty{
                    Button{query="";searching=true}label:{Image(systemName:"xmark.circle.fill")}
                        .buttonStyle(.plain).accessibilityLabel("مسح البحث")
                }
            }.padding(.horizontal,10).frame(minWidth:110,maxWidth:.infinity,minHeight:30)
                .background { DeskGlass(shape: Capsule(style: .circular)) }
                .overlay{if searching {Capsule(style:.circular).strokeBorder(DeskPalette.accent,lineWidth:1).allowsHitTesting(false)}}
                .background(Button("بحث"){searching=true}.keyboardShortcut("f").hidden())
            DeskChoice("جهة التنفيذ", display: agency.isEmpty ? "كل الجهات" : agency, showTitle: false, selection:$agency){
                Text("كل الجهات").tag("")
                ForEach((data?.agencies ?? []).filter{!$0.isEmpty},id:\.self){Text($0).tag($0)}
            }.frame(minWidth:100,maxWidth:260).help(agency.isEmpty ? "كل جهات التنفيذ":agency)
            DeskChoice("الشهر", display: (1...12).contains(number) ? MonthEngine.ImportFile.labels[number-1] : "كل الأشهر", showTitle: false, selection:$number){
                Text("كل الأشهر").tag(0)
                ForEach(Array(MonthEngine.ImportFile.labels.enumerated()),id:\.offset){i,m in Text(m).tag(i+1)}
            }.frame(width:123)
            DeskChoice("السنة", display: year==0 ? "كل السنوات" : String(year), showTitle: false, selection:$year){
                Text("كل السنوات").tag(0)
                ForEach(periods.years,id:\.self){Text(String($0)).tag($0)}
            }.frame(width:108)
        }.labelsHidden().lineLimit(1)
    }
    var body:some View{
        VStack(spacing:10){
            controls
            if loaded==filter,let data{
                HStack{
                    Text("القيود  \(data.count)")
                    Divider().frame(height:15)
                    Text("المنتسبون  \(data.people)")
                    Spacer(minLength:0)
                    Text("المجموع  "+display(data.total)+" د.ع").font(.headline).textSelection(.enabled)
                    if agencyRequest != nil {ProgressView().controlSize(.small).help("جارٍ تجهيز كشف الجهة")}
                    if data.count>0{
                        ReportButton(title:"كشف النتائج",request:filter.report(revision))
                            .id(filter.report(revision).cacheKey)
                    }
                }.lineLimit(1).minimumScaleFactor(0.75).monospacedDigit().padding(10).background(DeskPalette.violet.opacity(0.09),in:RoundedRectangle(cornerRadius:10))
                if data.count==0{
                    ContentUnavailableView {
                        Label(filtered ? "لا توجد استقطاعات مطابقة":"لا توجد استقطاعات",systemImage:"line.3.horizontal.decrease.circle")
                    } description: {
                        if filtered {Text("جرّب تغيير البحث أو اختيار كل الجهات والأشهر والسنوات.")}
                    }
                }else{
                    GeometryReader { bounds in
                        grid(data,width:bounds.size.width)
                            .frame(width:bounds.size.width,height:bounds.size.height)
                    }.clipped()
                    GeometryReader { bounds in
                        footer(data,compact:bounds.size.width<690)
                            .frame(width:bounds.size.width,height:bounds.size.height)
                    }.frame(height:34)
                }
            }else if !error.isEmpty{
                ContentUnavailableView{Label("تعذر فتح السجل",systemImage:"exclamationmark.triangle")}description:{Text(error)}actions:{Button("إعادة المحاولة"){error="";fetch()}}
            }else{ProgressView().frame(maxWidth:.infinity,maxHeight:.infinity)}
        }
        .onChange(of:query){offset=0}
        .onChange(of:year*100+number){offset=0}
        .onChange(of:agency){offset=0}
        .task(id:Load(filter:filter,retry:retry)){await refresh()}
        .sheet(item:$agencyPreview){PersonPreview(item:$0)}
        .task(id:agencyRequest?.cacheKey) { await previewAgency() }
        .alert("تعذّر إعداد كشف الجهة",isPresented:Binding(get:{agencyError != nil},set:{if !$0{agencyError=nil}})){
            Button("موافق"){}
        } message: { Text(agencyError ?? "") }
        .sheet(item:$action){job in
            RegisterDialog(action:job,revision:revision,saved:saved).environment(\.layoutDirection,.rightToLeft)
        }
    }
    @LocalState private var agencyRequest:WindowsReport?
    @LocalState private var agencyPreview:PersonDocument?
    @LocalState private var agencyError:String?
    private func showAgency(_ row:RegisterPage.Entry) {
        guard !row.agency.isEmpty else{return}
        // The agency statement covers the selected period and all its employees.
        agencyRequest=RegisterFilter(query:"",agency:row.agency,year:year,number:number).report(revision)
    }
    @MainActor private func previewAgency() async {
        guard let request=agencyRequest else{return}
        defer {if !Task.isCancelled {agencyRequest=nil}}
        do {
            if let doc=RecentReports.shared.get(request){agencyPreview=doc;return}
            let output=try await letterTask{try request.load(mode:"preview")}
            try Task.checkCancellation()
            let doc=try await request.document(output,title:"كشف جهة التنفيذ · "+request.entity)
            try Task.checkCancellation()
            RecentReports.shared.put(doc,request)
            agencyPreview=doc
        }catch {if !Task.isCancelled {agencyError=error.localizedDescription}}
    }
    @LocalState private var detailIndex:Int?
    private func footer(_ data:RegisterPage,compact:Bool)->some View{
        HStack(spacing:compact ? 6:10){
            if let selection,data.rows.indices.contains(selection){
                let row=data.rows[selection]
                if let report=row.selectedReport(revision){
                    ReportButton(title:"معاينة المحدد",request:report)
                        .id(report.cacheKey).keyboardShortcut("p",modifiers:.command)
                        .help("معاينة استقطاعات المنتسب للشهر والجهة والإضبارة المحددة ⌘P")
                }
            }else{
                Text(compact && data.count > data.size ? "نقرتان لكشف المنتسب" : "انقر مرتين لكشف المنتسب، أو بزر الماوس الأيمن لكشف الجهة").font(.callout).foregroundStyle(.secondary)
            }
            Spacer(minLength:0)
            if data.count > data.size {
                Button{offset=max(0,offset-data.size)}label:{
                    if compact{Image(systemName:"chevron.backward")}else{Text("السابق")}
                }.disabled(offset==0).help("السابق").accessibilityLabel("السابق")
                Text("\(offset+1) – \(offset+data.rows.count) من \(data.count)").monospacedDigit()
                Button{offset+=data.size}label:{
                    if compact{Image(systemName:"chevron.forward")}else{Text("التالي")}
                }.disabled(offset+data.rows.count>=data.count).help("التالي").accessibilityLabel("التالي")
            }
        }.lineLimit(1).controlSize(compact ? .small:.regular)
        .onChange(of:selection){if detailIndex != selection {detailIndex=nil}}
        .popover(isPresented:Binding(get:{detailIndex != nil},set:{if !$0 {detailIndex=nil}})){
            if let index=detailIndex,data.rows.indices.contains(index){
                let row=data.rows[index]
                ScrollView{
                    VStack(alignment:.leading,spacing:12){
                        Text(row.person).font(.headline)
                        Divider()
                        LabeledContent("الرتبة",value:row.rank)
                        LabeledContent("جهة التنفيذ",value:row.agency)
                        LabeledContent("رقم الإضبارة",value:display(row.reference))
                        LabeledContent("الشهر",value:display(row.month))
                        LabeledContent("الاستقطاع",value:display(row.amount))
                        if !row.status.isEmpty{LabeledContent("الحالة",value:row.status)}
                    }.textSelection(.enabled).padding(18).frame(maxWidth:.infinity,alignment:.leading)
                }.frame(width:350,height:245).environment(\.layoutDirection,.rightToLeft)
            }
        }
    }
    private struct Load:Equatable{let filter:RegisterFilter,retry:Int}
    private struct Index:Identifiable{let id:Int}
    private func grid(_ data:RegisterPage,width:CGFloat)->some View{
        let compact=width<720
        let indices=data.rows.indices.map{Index(id:$0)}
        return Group{
            if compact{
                Table(indices,selection:$selection){
                    TableColumn("المنتسب"){i in
                        let row=data.rows[i.id]
                        VStack(alignment:.leading){
                            Text(row.person).fontWeight(.medium).help(row.person)
                            Text(row.rank).foregroundStyle(.secondary)
                        }.padding(.vertical,style.dense ? 2:4)
                        .deskRowSeparator(tableWidth:width)
                    }.width(min:95,ideal:145)
                    TableColumn("الجهة والإضبارة"){i in
                        let row=data.rows[i.id]
                        VStack(alignment:.leading){
                            Text(row.agency).help(row.agency)
                            Text(display(row.reference)).font(.callout).foregroundStyle(.secondary).help(row.reference)
                        }
                    }.width(min:100,ideal:165)
                    TableColumn("الاستقطاع والشهر"){i in
                        let row=data.rows[i.id]
                        VStack(alignment:.leading){
                            Text(display(row.amount)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
                            Text(display(row.month)).font(.callout).foregroundStyle(.secondary)
                        }
                    }.width(min:115,ideal:145)
                }
            }else{
                Table(indices,selection:$selection){
                    TableColumn("المنتسب"){i in
                        let row=data.rows[i.id]
                        VStack(alignment:.leading){
                            Text(row.person).fontWeight(.medium).help(row.person)
                            Text(row.rank).foregroundStyle(.secondary)
                        }.padding(.vertical,style.dense ? 2:4)
                        .deskRowSeparator(tableWidth:width)
                    }.width(min:100,ideal:170)
                    TableColumn("جهة التنفيذ"){i in Text(data.rows[i.id].agency).help(data.rows[i.id].agency)}
                    TableColumn("رقم الإضبارة"){i in Text(display(data.rows[i.id].reference))}
                    TableColumn("الشهر"){i in Text(display(data.rows[i.id].month))}
                    TableColumn("الاستقطاع"){i in Text(display(data.rows[i.id].amount)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)}.width(min:86,ideal:110)
                }
            }
        }
        .alternatingRowBackgrounds(colorScheme == .dark ? .disabled : .enabled)
        .scrollContentBackground(.hidden)
        .background(DeskPalette.card,in:RoundedRectangle(cornerRadius:12))
        .font(style.font).contextMenu(forSelectionType:Int.self){ids in
            if let i=ids.first,data.rows.indices.contains(i){
                let r=data.rows[i]
                Button("كشف المنتسب"){action = .init(row:r,kind:.statement)}.disabled(r.person.isEmpty)
                Button("كشف الجهة"){showAgency(r)}.disabled(r.agency.isEmpty || agencyRequest != nil)
                Divider()
                Button("تفاصيل القيد"){selection=i;detailIndex=i}
                if revision != nil && !r.agency.isEmpty{
                    Button("توحيد جهة التنفيذ"){action = .init(row:r,kind:.agency)}
                        .disabled(PayrollSnapshot.period(r.month) != periods.latest)
                    Button("توحيد رقم الإضبارة"){action = .init(row:r,kind:.reference)}.disabled(r.reference.isEmpty || r.person.isEmpty)
                    Divider()
                }
                Button("ملف المنتسب"){profile(r.person,r.month)}
                Button("تصفية حسب الجهة"){agency=r.agency}.disabled(r.agency.isEmpty)
                Button("نسخ القيد"){
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString([r.rank,r.person,r.agency,r.reference,r.month,r.amount,r.status].joined(separator:"\t"),forType:.string)
                }
            }
        }primaryAction:{ids in
            if let i=ids.first,data.rows.indices.contains(i),!data.rows[i].person.isEmpty{action = .init(row:data.rows[i],kind:.statement)}
        }
    }
    @LocalState private var retry=0
    private func fetch(){retry+=1}
    private func refresh()async{
        let request=filter,source=revision
        selection=nil;detailIndex=nil;error="";loaded=nil;agencyRequest=nil
        do{
            if !request.query.isEmpty{try await Task.sleep(for:.milliseconds(180))}
            let value=try await letterTask{try request.load(source)}
            try Task.checkCancellation()
            guard request==filter else{return}
            data=value;loaded=request
        }catch{if !Task.isCancelled{self.error=error.localizedDescription}}
    }
}
