import SwiftUI

struct ContractDesk:View {
    private var style=DeskTableStyle()
    let revision:LocalRevision?
    let query:String
    let saved:ContractSave
    @LocalState private var reader=ContractReader()
    @LocalState private var showMonths=false
    @LocalState private var selected:String
    @LocalState private var record:ContractMonth?
    @LocalState private var edit:ContractEdit?
    @LocalState private var error:String?
    @LocalState private var busy=true
    @LocalState private var rejected=false
    @LocalState private var details=false
    @LocalState private var history=false
    @LocalState private var reload=UUID()
    init(revision:LocalRevision?,month:String,query:String,saved:@escaping ContractSave){
        self.revision=revision;self.query=query;self.saved=saved
        _selected=State(initialValue:month)
    }
    var body:some View {
        desk.workspaceBounds()
    }
    private var desk:some View {
        VStack(alignment:.leading,spacing:10){
            HStack {
                if let r=record {periodPicker(r)}
                Spacer()
                if let revision {ContractImportButton(revision:revision,saved:saved)}
                else {Text("بيانات تجريبية · للعرض فقط").foregroundStyle(.secondary)}
            }
            if let error {
                ContentUnavailableView {
                    Label("تعذّر فتح العقود",systemImage:"exclamationmark.triangle")
                } description:{Text(error)} actions:{Button("إعادة المحاولة"){reload=UUID()}}
            } else if let r=record {
                GeometryReader { bounds in
                    VStack(alignment:.leading,spacing:10) {
                        FittingScrollPanel(limit:max(0,bounds.size.height-120)) {
                            controls(r)
                        }
                        ContractGrid(record:r,query:query,revision:revision).id(gridID)
                    }
                    .frame(width:bounds.size.width,height:bounds.size.height,alignment:.topLeading)
                }.clipped()
            } else if !busy {
                ContentUnavailableView("لا توجد بيانات عقود",systemImage:"doc.text",description:Text("استورد ملف رواتب العقود أو افتح نسخة محفوظة."))
            }
        }.frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading)
        .padding(.horizontal,16).padding(.vertical,10)
        .disabled(busy)
        .overlay {if busy {ZStack {Rectangle().fill(.regularMaterial);ProgressView("جارٍ مطابقة العقود…")}}}
        .task(id:selected+reload.uuidString){await load()}
        .sheet(item:$edit){choice in
            if let revision,let r=record {ContractForm(revision:revision,month:r.month,record:r,edit:choice,saved:saved,reader:reader)}
        }
    }
    @ViewBuilder private func controls(_ r:ContractMonth)->some View {
        metrics(r)
        actions(r)
        ContractReports(month:r.month,revision:revision,periods:r.approvals,periodKey:r.key)
        if let offer=r.offer,!rejected {
            HStack {
                Label("اقتراح تسوية الفرق",systemImage:"wand.and.stars").bold()
                Text("المتبقي  "+offer.remaining).monospacedDigit()
                Spacer()
                Button("رفض الاقتراح"){rejected=true}
                Button(offer.complete ? "مراجعة واعتماد الشهر":"مراجعة التسوية الجزئية"){edit=ContractEdit(action:"accept",title:offer.complete ? "قبول واعتماد الشهر":"قبول التسوية الجزئية")}.disabled(revision==nil)
            }.padding(8).background(.orange.opacity(0.12),in:RoundedRectangle(cornerRadius:9))
        }
        if details || history {
            ScrollView {
                VStack(alignment:.leading,spacing:7){
                    if details {
                        ForEach(r.details.indices,id:\.self){i in Text(r.details[i]).textSelection(.enabled)}
                    }
                    if history {
                        ForEach(r.history.indices.reversed(),id:\.self){i in
                            ReportButton(title:"اعتماد "+String(i+1)+" · "+r.history[i],request:.init(kind:"contractHistory",month:r.month,revision:revision,compare:String(i)))
                        }
                    }
                }.frame(maxWidth:.infinity,alignment:.leading).padding(8)
            }.frame(height:100).background(.quaternary,in:RoundedRectangle(cornerRadius:9))
        }
    }
    @LocalState private var gridID = UUID()
    private func load() async {
        busy=true;error=nil;rejected=false;history=false;details=false
        let call=ContractCall(revision:revision,month:selected)
        do {
            let cache=reader
            let reply=try await letterTask {try cache.read(call)}
            if let session=reply.session {saved(session,reply.month);return}
            try Task.checkCancellation()
            record=reply.month.isEmpty ? nil:try reply.decode(ContractMonth.self)
            gridID = UUID()
        } catch {
            if Task.isCancelled {return}
            self.error=error.localizedDescription
        }
        busy=false
    }
    @ViewBuilder private func periodPicker(_ r:ContractMonth)->some View {
        DeskChoice("السنة", showTitle: false, selection:Binding(get:{r.key/100},set:{selected=r.label($0,r.key%100)})){
            ForEach(r.years,id:\.self){Text(String($0)).tag($0)}
        }.labelsHidden().frame(width:90).accessibilityLabel("سنة العقود")
        Button {showMonths.toggle()} label:{
            HStack {Text(ContractMonth.labels[min(11,max(0,r.key%100-1))]);Spacer();Image(systemName:"chevron.down").font(.caption)}
                .frame(width:120)
        }.popover(isPresented:$showMonths,arrowEdge:.bottom) {
            ScrollView {
                VStack(spacing:2) {
                    ForEach((r.key/100==2023 ? 11:1)..<13,id:\.self){n in
                        let status=r.periods.first{$0.key==r.key/100*100+n}?.status ?? 0
                        let title=["بانتظار البيانات","لم تبدأ","قيد التسوية","معتمد"][status]
                        let active=r.key%100==n
                        Button {
                            showMonths=false
                            selected=r.label(r.key/100,n)
                        } label:{
                            HStack{
                                RoundedRectangle(cornerRadius:2).fill(active ? DeskPalette.teal:Color.clear).frame(width:3,height:20)
                                Text(ContractMonth.labels[n-1])
                                Spacer()
                                Label(title,systemImage:["circle","circle.dashed","circle.lefthalf.filled","checkmark.circle.fill"][status])
                                    .font(.callout).foregroundStyle(status==3 ? Color.green:status==2 ? .reviewWarning:.secondary)
                            }.padding(6).background { if active { DeskGlass(shape: RoundedRectangle(cornerRadius:9), color:DeskPalette.teal, strength:0.14) } }.contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                }.padding(8)
            }.frame(width:277,height:r.key/100==2023 ? 90:375).environment(\.layoutDirection,.rightToLeft)
        }
        Text(r.state).font(.callout.bold()).foregroundStyle(r.approved ? Color.green:Color.secondary)
            .fixedSize(horizontal:false,vertical:true).help(r.state)
    }
    private func metrics(_ r:ContractMonth)->some View {
        HStack(spacing:10){
            metric(r.partial ? "مجموع القيم المتاحة":"مجموع الأسماء",r.total,.primary)
            metric(r.linked ? "كتاب التحويل":"المحوّل يدوياً",r.actual,.primary)
            metric(r.partial ? "الفرق الأولي":"الفرق",r.difference,r.difference=="0" ? .green:r.difference=="—" ? .secondary:.reviewWarning)
        }
    }
    private func metric(_ title:String,_ value:String,_ color:Color)->some View {
        VStack(alignment:.leading,spacing:4){
            Text(title).font(.callout).foregroundStyle(.secondary)
            Text(style.display(value)).font(.title3.weight(.semibold)).monospacedDigit().foregroundStyle(color).lineLimit(1).minimumScaleFactor(0.65).textSelection(.enabled)
        }.frame(maxWidth:.infinity,alignment:.leading).padding(10).background(DeskPalette.teal.opacity(0.085),in:RoundedRectangle(cornerRadius:10))
    }
    private func actions(_ r:ContractMonth)->some View {
        let controls=HStack {
            if r.uses {
                Menu("مصدر المبلغ"){
                    Button(r.letter=="—" ? "انتظار اعتماد الكتاب":"كتاب التحويل · "+r.letter){
                        edit=ContractEdit(action:"letter",title:r.letter=="—" ? "انتظار كتاب التحويل":"استخدام كتاب التحويل")
                    }.disabled(r.linked)
                    Button("إدخال المحوّل يدوياً"){edit=ContractEdit(action:"manual",title:"تسوية يدوية")}.disabled(!r.linked)
                }.fixedSize()
            }
            if r.editable {
                Button("تسوية الضمان"){edit=ContractEdit(action:"edit",title:"تسوية ضمان العقود")}.deskButtons(primary:true).tint(DeskPalette.teal)
                if !r.linked {
                    Button("اعتماد القائمة"){edit=ContractEdit(action:"approve",title:"اعتماد القائمة")}.disabled(!r.canApprove)
                }
            } else if r.approved && !r.linked {
                Button("إلغاء الاعتماد"){edit=ContractEdit(action:"reopen",title:"إلغاء اعتماد القائمة")}
            }
        }.disabled(revision==nil)
        let tools=HStack {
            Toggle("تفاصيل المطابقة",isOn:$details).disabled(r.details.isEmpty)
            Toggle("الاعتمادات السابقة",isOn:$history).disabled(r.history.isEmpty)
        }.toggleStyle(.button)
        return ViewThatFits(in:.horizontal){
            HStack {controls;Spacer();tools}
            VStack(alignment:.leading){controls;tools}
        }
    }
}

private struct ContractGrid:View {
    @Environment(\.colorScheme) private var colorScheme
    private var style=DeskTableStyle()
    let record:ContractMonth
    let query:String
    let revision:LocalRevision?
    @LocalState private var target:ContractPaymentTarget?
    @LocalState private var keys:[String]=[]
    var body:some View {
        let key=ContractPaymentTarget.searchKey(query)
        let indices=record.rows.indices.filter { i in
            key.isEmpty || (keys.indices.contains(i) ? keys[i] : ContractPaymentTarget.searchKey(record.rows[i].joined(separator:" "))).contains(key)
        }
        GeometryReader {g in
            let widths=columnWidths(g.size.width)
            ScrollView([.horizontal,.vertical]) {
                LazyVStack(alignment:.leading,spacing:0,pinnedViews:[.sectionHeaders]){
                    Section {
                        ForEach(indices,id:\.self){i in
                            row(record.rows[i],widths).font(style.font)
                                .background(colorScheme == .light && !i.isMultiple(of:2) ? Color.secondary.opacity(0.05):Color.clear)
                            Divider()
                        }
                    } header:{
                        row(record.columns,widths,header:true).font(.headline).background(.regularMaterial)
                    }
                }.frame(minWidth:g.size.width,alignment:.leading)
            }.frame(width:g.size.width,height:g.size.height).environment(\.layoutDirection,.rightToLeft)
            .overlay {if indices.isEmpty {Text(query.isEmpty ? "لا توجد أسماء لهذا الشهر":"لا توجد نتائج مطابقة").foregroundStyle(.secondary)}}
        }.background(DeskPalette.card,in:RoundedRectangle(cornerRadius:10)).clipShape(RoundedRectangle(cornerRadius:10))
        .task {
            keys=record.rows.map {ContractPaymentTarget.searchKey($0.joined(separator:" "))}
        }
        .sheet(item:$target) { selected in
            ContractDirectPreview(name:selected.name,periods:record.approvals.sorted()) { start,end,split in
                let request=WindowsReport(kind:split ? "contractShares":"contractPerson",month:record.month,
                    revision:revision,name:selected.name,compare:String(start),entity:String(end))
                if let cached=RecentReports.shared.get(request){return cached}
                let output=try await letterTask { try request.load(mode:"preview") }
                let doc=try await request.document(output,title:"تسديدات ضمان العقود · "+selected.name)
                RecentReports.shared.put(doc,request)
                return doc
            }
        }
    }
    // Six columns normally, plus adjustment and final amount after settlement.
    private func columnWidths(_ available:CGFloat)->[CGFloat] {
        let minimum:[CGFloat] = record.columns.count>6
            ? [30,48,104,74,80,75,72,77] : [36,64,140,95,108,95]
        let base=record.columns.indices.map {minimum.indices.contains($0) ? minimum[$0]:96}
        let extra=max(0,available-base.reduce(0,+))
        return base.indices.map { i in
            let weight:CGFloat = i==2 ? 0.40:i==0 ? 0.04:i==1 ? 0.12:0.44/CGFloat(max(1,base.count-3))
            return base[i] + extra*weight
        }
    }
    private func row(_ values:[String],_ widths:[CGFloat],header:Bool=false)->some View {
        HStack(spacing:0){
            ForEach(widths.indices,id:\.self){i in
                let value=values.indices.contains(i) ? values[i]:""
                let person = !header && values.indices.contains(2) ? values[2].trimmingCharacters(in:.whitespacesAndNewlines) : ""
                Text(style.display(value)).monospacedDigit()
                    .lineLimit(header || i==1 || i==2 ? nil:1)
                    .minimumScaleFactor(0.65)
                    .fixedSize(horizontal:false,vertical:true)
                    .padding(.horizontal,4).frame(width:widths[i],alignment:i>=3 ? .trailing:.leading)
                    .contentShape(Rectangle())
                    .onTapGesture(count:2){if !person.isEmpty {target = .init(name:person)}}
                    .help(person.isEmpty ? value : value+" · انقر مرتين لكشف التسديدات")
                    .contextMenu{
                        if !person.isEmpty {
                            Button("كشف تسديدات المنتسب"){target = .init(name:person)}
                            Divider()
                        }
                        Button("نسخ قيمة الحقل"){NSPasteboard.general.clearContents();NSPasteboard.general.setString(value,forType:.string)}}
            }
        }.padding(.vertical,style.rowInset)
    }
}

struct ContractBankButton:View {
    let revision:LocalRevision
    let month:String
    let bank:ContractBank
    let saved:ContractSave
    @LocalState private var show=false
    var body:some View {
        Group {
            if bank.approved {
                Button("المبلغ النهائي المستخدم  "+bank.amount){show=true}
                    .help("تعديل مبلغ ضمان العقود")
                    .contextMenu {Button("تعديل المبلغ"){show=true}}
            } else {
                Button("اعتماد ضمان العقود"){show=true}
            }
        }
            .sheet(isPresented:$show){
                ContractForm(revision:revision,month:month,record:nil,edit:.init(action:"bank",title:bank.approved ? "تعديل مبلغ ضمان العقود":"اعتماد ضمان العقود"),saved:saved)
            }
    }
}
