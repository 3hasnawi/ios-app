import SwiftUI

struct ContractDesk:View {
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
                metrics(r)
                actions(r)
                ContractReports(month:r.month,revision:revision,periods:r.approvals,periodKey:r.key)
                if let offer=r.offer,!rejected {
                    HStack {
                        Label("اقتراح تسوية الفرق",systemImage:"wand.and.stars").bold()
                        Text("المتبقي  "+offer.remaining).monospacedDigit()
                        Spacer()
                        Button("رفض"){rejected=true}
                        Button("مراجعة"){edit=ContractEdit(action:"accept",title:offer.complete ? "قبول واعتماد الشهر":"قبول التسوية الجزئية")}.disabled(revision==nil)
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
                    }.frame(maxHeight:100).background(.quaternary,in:RoundedRectangle(cornerRadius:9))
                }
                ContractGrid(record:r,query:query).id(r.month).frame(minHeight:100)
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
    private func load() async {
        busy=true;error=nil;rejected=false;history=false;details=false
        let call=ContractCall(revision:revision,month:selected)
        do {
            let cache=reader
            let reply=try await letterTask {try cache.read(call)}
            if let session=reply.session {saved(session,reply.month);return}
            try Task.checkCancellation()
            record=reply.month.isEmpty ? nil:try reply.decode(ContractMonth.self)
        } catch {
            if Task.isCancelled {return}
            self.error=error.localizedDescription
        }
        busy=false
    }
    @ViewBuilder private func periodPicker(_ r:ContractMonth)->some View {
        Picker("السنة",selection:Binding(get:{r.key/100},set:{selected=r.label($0,r.key%100)})){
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
                                RoundedRectangle(cornerRadius:2).fill(active ? Color.teal:Color.clear).frame(width:3,height:20)
                                Text(ContractMonth.labels[n-1])
                                Spacer()
                                Label(title,systemImage:["circle","circle.dashed","circle.lefthalf.filled","checkmark.circle.fill"][status])
                                    .font(.callout).foregroundStyle(status==3 ? Color.green:status==2 ? .orange:.secondary)
                            }.padding(6).background(.teal.opacity(active ? 0.14:0),in:RoundedRectangle(cornerRadius:7)).contentShape(Rectangle())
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
            metric(r.partial ? "الفرق الأولي":"الفرق",r.difference,r.difference=="0" ? .green:r.difference=="—" ? .secondary:.orange)
        }
    }
    private func metric(_ title:String,_ value:String,_ color:Color)->some View {
        VStack(alignment:.leading,spacing:4){
            Text(title).font(.callout).foregroundStyle(.secondary)
            Text(value).font(.title3.bold()).monospacedDigit().foregroundStyle(color).lineLimit(1).minimumScaleFactor(0.65).textSelection(.enabled)
        }.frame(maxWidth:.infinity,alignment:.leading).padding(10).background(.teal.opacity(0.085),in:RoundedRectangle(cornerRadius:10))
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
                Button("تسوية الضمان"){edit=ContractEdit(action:"edit",title:"تسوية ضمان العقود")}.buttonStyle(.borderedProminent).tint(.teal)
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
    let record:ContractMonth
    let query:String
    var body:some View {
        let key=PayrollSnapshot.key(query)
        let indices=record.rows.indices.filter{key.isEmpty || PayrollSnapshot.key(record.rows[$0].joined(separator:" ")).contains(key)}
        let widths=record.columns.indices.map{CGFloat($0==0 ? 48:$0==2 ? 200:$0==1 ? 88:128)}
        GeometryReader {g in
            ScrollView([.horizontal,.vertical]) {
                LazyVStack(alignment:.leading,spacing:0,pinnedViews:[.sectionHeaders]){
                    Section {
                        ForEach(indices,id:\.self){i in
                            row(record.rows[i],widths,g.size.width)
                                .background(i.isMultiple(of:2) ? Color.clear:Color.secondary.opacity(0.05))
                            Divider()
                        }
                    } header:{
                        row(record.columns,widths,g.size.width).font(.headline).background(.regularMaterial)
                    }
                }.frame(minWidth:g.size.width,alignment:.leading)
            }.environment(\.layoutDirection,.rightToLeft)
            .overlay {if indices.isEmpty {Text(query.isEmpty ? "لا توجد أسماء لهذا الشهر":"لا توجد نتائج مطابقة").foregroundStyle(.secondary)}}
        }.background(.background,in:RoundedRectangle(cornerRadius:10)).clipShape(RoundedRectangle(cornerRadius:10))
    }
    private func row(_ values:[String],_ widths:[CGFloat],_ available:CGFloat)->some View {
        HStack(spacing:0){
            ForEach(values.indices,id:\.self){i in
                Text(values[i]).monospacedDigit().textSelection(.enabled)
                    .padding(.horizontal,6).frame(width:widths[i]+(i==2 ? max(0,available-widths.reduce(0,+)):0),alignment:.leading)
                    .contextMenu{Button("نسخ قيمة الحقل"){NSPasteboard.general.clearContents();NSPasteboard.general.setString(values[i],forType:.string)}}
            }
        }.padding(.vertical,8)
    }
}

struct ContractBankButton:View {
    let revision:LocalRevision
    let month:String
    let saved:ContractSave
    @LocalState private var show=false
    @LocalState private var bank:ContractBank?
    @LocalState private var unavailable=false
    private struct Availability:Decodable {let unavailable:Bool?}
    var body:some View {
        Group {
            if let bank,bank.approved {
                Button("المبلغ النهائي المستخدم  "+bank.amount){show=true}
                    .help("تعديل مبلغ ضمان العقود")
                    .contextMenu {Button("تعديل المبلغ"){show=true}}
            } else if !unavailable {
                Button("اعتماد ضمان العقود"){show=true}
            }
        }.task(id:month){
            let call=ContractCall(revision:revision,month:month,action:"bankRead")
            do {
                let response=try await letterTask {try call.run()}
                unavailable=try response.decode(Availability.self).unavailable==true
                if !unavailable {bank=try response.decode(ContractBank.self)}
            } catch {unavailable=false}
        }
            .sheet(isPresented:$show){
                ContractForm(revision:revision,month:month,record:nil,edit:.init(action:"bank",title:bank?.approved==true ? "تعديل مبلغ ضمان العقود":"اعتماد ضمان العقود"),saved:saved)
            }
    }
}
