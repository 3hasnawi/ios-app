import SwiftUI

struct RegisterFilter:Equatable,Sendable {
    let month,query:String
    var individual=false,agency="",year=0,number=0,offset=0
    var period:String{"\(year):\(number):\(offset)"}
    func report(_ revision:LocalRevision?)->WindowsReport{
        .init(kind:"ledgerReport",month:month,revision:revision,name:query,compare:"\(year):\(number):0",entity:agency)
    }
    func load(_ revision:LocalRevision?,store:PayrollStore = .standard)throws->RegisterPage{
        try ReportSession.shared.request(["operation":"report","kind":individual ? "personRows":"ledgerRows","month":month,"name":query,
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

struct RegisterPeriodPickers:View {
    @Binding var month:String
    let periods:[String]
    var body:some View {
        let key=PayrollSnapshot.period(month)
        let valid=periods.map{(label:$0,key:PayrollSnapshot.period($0))}.filter{$0.key>=190001 && (1...12).contains($0.key%100)}
        let years=Set(valid.map{$0.key/100}).sorted(by:>)
        let choices=valid.filter{$0.key/100==key/100}.sorted{$0.key<$1.key}
        Picker("الشهر",selection:$month){
            ForEach(choices,id:\.label){item in
                Text(MonthEngine.ImportFile.labels[item.key%100-1]).tag(item.label)
            }
        }.frame(width:123).disabled(choices.isEmpty)
        Picker("السنة",selection:Binding(get:{key/100},set:{year in
            let available=valid.filter{$0.key/100==year}
            if let next=available.first(where:{$0.key%100==key%100}) ?? available.max(by:{$0.key<$1.key}){
                month=next.label
            }
        })){
            ForEach(years,id:\.self){Text(String($0)).tag($0)}
        }.frame(width:85).disabled(years.isEmpty)
    }
}

struct DeductionRegister:View {
    @Binding var workMonth:String
    let periods:[String]
    let monthly:Bool
    let revision:LocalRevision?
    private var month:String{monthly ? workMonth:""}
    @FocusState private var searching:Bool
    @Binding var query:String
    let individual:Bool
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
    private var style=DeskTableStyle()
    private var filter:RegisterFilter{
        RegisterFilter(month:month,query:query,individual:individual,agency:agency,year:year,number:number,offset:offset)
    }
    private func display(_ text:String)->String{style.display(text)}
    private var filtered:Bool { !query.isEmpty || year != 0 || number != 0 || !agency.isEmpty }
    private func resetFilters(){query="";year=0;number=0;agency="";offset=0}
    private var controls:some View{
        HStack(spacing:8){
            HStack(spacing:6){
                Image(systemName:"magnifyingglass").foregroundStyle(.secondary)
                TextField(individual ? "اسم المنتسب":"بحث في السجلات",text:$query)
                    .textFieldStyle(.plain).focused($searching)
                    .onExitCommand{if query.isEmpty{searching=false}else{query=""}}
                if !query.isEmpty{
                    Button{query="";searching=true}label:{Image(systemName:"xmark.circle.fill")}
                        .buttonStyle(.plain).accessibilityLabel("مسح البحث")
                }
            }.padding(.horizontal,10).frame(minWidth:110,maxWidth:.infinity,minHeight:30)
                .background(.quaternary.opacity(0.55),in:Capsule())
                .overlay{Capsule().stroke(searching ? Color.accentColor:Color.secondary.opacity(0.2),lineWidth:1).allowsHitTesting(false)}
                .background(Button("بحث"){searching=true}.keyboardShortcut("f").hidden())
            Picker("جهة التنفيذ",selection:$agency){
                Text("كل الجهات").tag("")
                ForEach((data?.agencies ?? []).filter{!$0.isEmpty},id:\.self){Text($0).tag($0)}
            }.frame(minWidth:100,maxWidth:260).help(agency.isEmpty ? "كل جهات التنفيذ":agency)
            if monthly{
                RegisterPeriodPickers(month:$workMonth,periods:periods)
            }else{
                Picker("الشهر",selection:$number){
                    Text("كل الأشهر").tag(0)
                    ForEach(Array(MonthEngine.ImportFile.labels.enumerated()),id:\.offset){i,m in Text(m).tag(i+1)}
                }.frame(width:123)
                Picker("السنة",selection:$year){
                    Text("كل السنوات").tag(0)
                    ForEach(data?.years ?? [],id:\.self){Text(String($0)).tag($0)}
                }.frame(width:108)
            }
            Button(action:resetFilters){Image(systemName:"arrow.counterclockwise")}
                .help("مسح البحث والمرشّحات").accessibilityLabel("مسح البحث والمرشّحات")
                .disabled(!filtered && offset==0)
        }.labelsHidden().lineLimit(1)
    }
    var body:some View{
        VStack(spacing:10){
            controls
            if individual && query.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty{
                ContentUnavailableView("اكتب اسم المنتسب لعرض استقطاعاته",systemImage:"person.text.rectangle")
            }else if loaded==filter,let data{
                HStack{
                    Text("القيود  \(data.count)")
                    Divider().frame(height:15)
                    Text("المنتسبون  \(data.people)")
                    Spacer(minLength:0)
                    Text("المجموع  "+display(data.total)+" د.ع").font(.headline).textSelection(.enabled)
                    if !individual && data.count>0{
                        ReportButton(title:"كشف النتائج",request:filter.report(revision))
                            .id(filter.report(revision).cacheKey)
                    }
                }.lineLimit(1).minimumScaleFactor(0.75).monospacedDigit().padding(10).background(.indigo.opacity(0.09),in:RoundedRectangle(cornerRadius:10))
                if data.count==0{
                    ContentUnavailableView {
                        Label(filtered ? "لا توجد استقطاعات مطابقة":"لا توجد استقطاعات",systemImage:"line.3.horizontal.decrease.circle")
                    } actions: {
                        if filtered {Button("مسح البحث والمرشّحات",action:resetFilters)}
                    }
                }else{
                    GeometryReader { bounds in
                        grid(data,compact:bounds.size.width<720)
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
        .task{if !monthly{searching=true}}
        .onChange(of:month){offset=0}
        .onChange(of:query){offset=0}
        .onChange(of:year){offset=0}
        .onChange(of:number){offset=0}
        .onChange(of:agency){offset=0}
        .task(id:Load(filter:filter,retry:retry)){await refresh()}
        .sheet(item:$action){job in
            RegisterDialog(action:job,revision:revision,saved:saved).environment(\.layoutDirection,.rightToLeft)
        }
    }
    @LocalState private var detailIndex:Int?
    private func footer(_ data:RegisterPage,compact:Bool)->some View{
        HStack(spacing:compact ? 6:10){
            if let selection,data.rows.indices.contains(selection){
                let row=data.rows[selection]
                if let report=row.selectedReport(revision){
                    ReportButton(title:"معاينة",request:report)
                        .id(report.cacheKey).keyboardShortcut("p",modifiers:.command)
                        .help("معاينة استقطاعات المنتسب للشهر والجهة والإضبارة المحددة ⌘P")
                }
                Button("كشف المنتسب"){action = .init(row:row,kind:.statement)}
                    .buttonStyle(.borderedProminent)
                Button("ملف المنتسب"){profile(row.person,row.month)}.disabled(row.person.isEmpty)
                if !row.agency.isEmpty{
                    ReportButton(title:"كشف الجهة",request:.init(kind:"agencies",month:row.month,revision:revision,entity:row.agency)).id(selection)
                }
            }else{
                Text("اختر قيداً لعرض خياراته").font(.callout).foregroundStyle(.secondary)
            }
            Spacer(minLength:0)
            Button{offset=max(0,offset-data.size)}label:{
                if compact{Image(systemName:"chevron.backward")}else{Text("السابق")}
            }.disabled(offset==0).help("السابق").accessibilityLabel("السابق")
            Text("\(offset+1) – \(offset+data.rows.count) من \(data.count)").monospacedDigit()
            Button{offset+=data.size}label:{
                if compact{Image(systemName:"chevron.forward")}else{Text("التالي")}
            }.disabled(offset+data.rows.count>=data.count).help("التالي").accessibilityLabel("التالي")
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
    private func grid(_ data:RegisterPage,compact:Bool)->some View{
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
                    }.width(min:100,ideal:170)
                    TableColumn("جهة التنفيذ"){i in Text(data.rows[i.id].agency).help(data.rows[i.id].agency)}
                    TableColumn("رقم الإضبارة"){i in Text(display(data.rows[i.id].reference))}
                    TableColumn("الشهر"){i in Text(display(data.rows[i.id].month))}
                    TableColumn("الاستقطاع"){i in Text(display(data.rows[i.id].amount)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)}.width(min:86,ideal:110)
                }
            }
        }.font(style.font).contextMenu(forSelectionType:Int.self){ids in
            if let i=ids.first,data.rows.indices.contains(i){
                let r=data.rows[i]
                Button("تفاصيل القيد"){selection=i;detailIndex=i}
                Button("كشف استقطاعات المنتسب"){action = .init(row:r,kind:.statement)}
                if revision != nil && !r.agency.isEmpty{
                    Button("توحيد جهة التنفيذ"){action = .init(row:r,kind:.agency)}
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
            if let i=ids.first,data.rows.indices.contains(i){action = .init(row:data.rows[i],kind:.statement)}
        }
    }
    @LocalState private var retry=0
    private func fetch(){retry+=1}
    private func refresh()async{
        let request=filter,source=revision
        selection=nil;detailIndex=nil;error="";loaded=nil
        if individual && request.query.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty{return}
        do{
            if !request.query.isEmpty{try await Task.sleep(for:.milliseconds(180))}
            let value=try await letterTask{try request.load(source)}
            try Task.checkCancellation()
            guard request==filter else{return}
            data=value;loaded=request
        }catch{if !Task.isCancelled{self.error=error.localizedDescription}}
    }
}
