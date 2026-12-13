import SwiftUI

struct PersonWindow:View {
    let request:PersonRequest
    var saved:((LocalSession)->Void)?=nil
    @Environment(\.dismiss) private var dismiss
    @LocalState private var file:PersonFile?
    @LocalState private var failure:String?
    var body:some View {
        VStack(spacing:12) {
            HStack {
                Image(systemName:"person.crop.circle.fill").font(.largeTitle).foregroundStyle(.teal)
                VStack(alignment:.leading) {
                    Text("ملف المنتسب").font(.caption).foregroundStyle(.secondary)
                    Text(request.name).font(.title2.bold()).textSelection(.enabled)
                }
                Spacer()
                Button("إغلاق") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            Divider()
            if let file { PersonDetails(file:file,request:request,saved:saved) }
            else if let failure { ContentUnavailableView("تعذّر عرض الملف",systemImage:"person.crop.circle.badge.exclamationmark",description:Text(failure)) }
            else { Spacer();ProgressView("جارٍ مطابقة السجلات…");Spacer() }
        }.padding(20)
        .frame(width:min(880,(NSScreen.main?.visibleFrame.width ?? 940)*0.91),height:min(710,(NSScreen.main?.visibleFrame.height ?? 750)*0.83))
        .task {
            let req=request
            let task = Task.detached(priority:.userInitiated) { try PersonFile.load(req) }
            do { file = try await withTaskCancellationHandler { try await task.value } onCancel:{ task.cancel() } }
            catch { failure = (error as? StoreProblem)?.errorDescription ?? "تعذّر التحقق من سجلات المنتسب في النسخة الحالية." }
        }
    }
}

private struct PersonDetails:View {
    let file:PersonFile
    @LocalState private var tab:Int
    @LocalState private var index:Int
    @LocalState private var prior:Int
    @LocalState private var filter=""
    @LocalState private var year:Int
    @LocalState private var rangeAction:RegisterAction?
    @LocalState private var entity:String
    @LocalState private var preview:PersonDocument?
    @LocalState private var failure:String?
    let request:PersonRequest
    let saved:((LocalSession)->Void)?
    @LocalState private var refund=false
    init(file:PersonFile,request:PersonRequest,saved:((LocalSession)->Void)?) {
        self.saved=saved
        self.file=file
        self.request=request
        let idx=file.salaries.firstIndex(where:{$0.month==request.month}) ?? 0
        _index=State(initialValue:idx)
        _prior=State(initialValue:idx+1)
        let history = [.deduction,.history,.individual].contains(request.page)
        _tab=State(initialValue:request.page == .people ? 1 : history ? 2 : 0)
        let yr=file.annual.map(\.year).max() ?? 0
        _year=State(initialValue:yr)
        _entity=State(initialValue:file.annual.first{$0.year==yr}?.entity ?? "")
    }
    private var salary:PersonFile.Salary? { file.salaries.indices.contains(index) ? file.salaries[index] : nil }
    private var years:[Int] { Array(Set(file.annual.map(\.year))).sorted(by:>) }
    private var agencies:[String] { file.annual.filter{$0.year==year}.map(\.entity) }
    private var statement:PersonFile.Annual? { file.annual.first{$0.year==year && $0.entity==entity} }
    var body:some View {
        VStack(alignment:.leading,spacing:12) {
            Picker("قسم الملف",selection:$tab) {
                Text("الراتب").tag(0)
                Text("الملاك").tag(1)
                Text("الاستقطاعات").tag(2)
                Text("المقارنة").tag(3)
                Text("الكشف السنوي").tag(4)
            }.pickerStyle(.segmented).labelsHidden()
            if file.matched {
                Label("تطابقت الرواتب والملاك بالرقم الموحّد. الاستقطاعات معروضة حسب الاسم.",systemImage:"checkmark.seal").foregroundStyle(.teal)
            } else {
                Label("نتائج حسب الاسم. لم تُثبت مطابقة الهوية بين السجلات. راجعها قبل المشاركة.",systemImage:"info.circle").foregroundStyle(.secondary)
            }
            if tab==0 || tab==3 {
                if let salary {
                    HStack {
                        Picker("شهر الراتب",selection:$index) {
                            ForEach(file.salaries.indices,id:\.self) { n in Text(file.salaries[n].month).tag(n) }
                        }.frame(maxWidth:270)
                        Spacer()
                        if tab==0 {
                            ReportButton(title:"كشف الراتب",request:.init(kind:"salary",month:salary.month,revision:request.revision,name:file.name)).id(salary.month)
                            if saved != nil,request.revision != nil{
                                Button("مبلغ الإعادة"){refund=true}
                            }
                            Button { ticket(salary) } label: { Label("معاينة القسيمة",systemImage:"doc.text.image") }.buttonStyle(.borderedProminent)
                        } else if index+1<file.salaries.count {
                            Picker("مقارنة مع",selection:$prior) {
                                ForEach(file.salaries.indices.filter{$0>index},id:\.self) { n in Text(file.salaries[n].month).tag(n) }
                            }.frame(maxWidth:270)
                        }
                    }
                }
            }
            ScrollView {
                VStack(alignment:.leading,spacing:14) {
                    switch tab {
                    case 0: if let salary { payroll(salary) } else { empty("لا توجد رواتب محفوظة لهذا الاسم") }
                    case 1: roster
                    case 2: history
                    case 3: comparison
                    default: annual
                    }
                }.textSelection(.enabled).padding(4).frame(maxWidth:.infinity,alignment:.leading)
            }.id(tab).frame(maxWidth:.infinity,maxHeight:.infinity)
        }.onChange(of:index) { _,n in prior=n+1 }
        .onChange(of:year) { _,_ in if !agencies.contains(entity) { entity=agencies.first ?? "" } }
        .sheet(isPresented:$refund){
            if let saved,let revision=request.revision,let salary{
                RefundAmount(name:file.name,month:salary.month,revision:revision,saved:saved)
                    .environment(\.layoutDirection,.rightToLeft)
            }
        }
        .sheet(item:$rangeAction){action in
            RegisterDialog(action:action,revision:request.revision,saved:{_ in}).environment(\.layoutDirection,.rightToLeft)
        }
        .sheet(item:$preview) { PersonPreview(item:$0) }
        .alert("تعذّر إعداد المستند",isPresented:Binding(get:{failure != nil},set:{if !$0 {failure=nil}})) {
            Button("موافق") {}
        } message: { Text(failure ?? "") }

    }
    private func empty(_ text:String)->some View {
        ContentUnavailableView(text,systemImage:"doc.text.magnifyingglass").frame(maxWidth:.infinity,minHeight:210)
    }
    private func metric(_ title:String,_ value:String)->some View {
        VStack(alignment:.leading,spacing:6) {
            Text(title).foregroundStyle(.secondary)
            Text(value).font(.title2.bold()).monospacedDigit().lineLimit(1).minimumScaleFactor(0.55)
        }.frame(maxWidth:.infinity,alignment:.leading).padding(14).background(.teal.opacity(0.09),in:RoundedRectangle(cornerRadius:12))
    }
    private func section(_ title:String,_ lines:[PersonFile.Item])->some View {
        GroupBox {
            VStack(alignment:.leading,spacing:9) {
                if lines.isEmpty { Text("لا توجد تفاصيل مسجلة").foregroundStyle(.secondary) }
                ForEach(lines.indices,id:\.self) { n in
                    if lines[n].title=="IBAN"{
                        LabeledContent("IBAN"){
                            Text(lines[n].value).monospacedDigit().environment(\.layoutDirection,.leftToRight)
                            Button{
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(lines[n].value,forType:.string)
                            }label:{Image(systemName:"doc.on.doc")}.buttonStyle(.borderless).help("نسخ الآيبان").accessibilityLabel("نسخ الآيبان")
                        }
                    }else{LabeledContent(lines[n].title,value:lines[n].value)}
                }
            }.frame(maxWidth:.infinity,alignment:.leading).padding(6)
        } label: { Text(title).font(.headline) }
    }
    @ViewBuilder private func payroll(_ salary:PersonFile.Salary)->some View {
        let slip=salary.slip
        Text([salary.rank,salary.workplace].filter{!$0.isEmpty}.joined(separator:"  ·  ")).font(.headline)
        HStack {
            metric("صافي الراتب · د.ع.",DeskLine.money(slip.net))
            metric("الاستحقاق",slip.gross?.value ?? "—")
            metric("مجموع الاستقطاعات",slip.totalDeductions?.value ?? "—")
        }
        HStack(alignment:.top) {
            section("الراتب والمخصصات",slip.allowances)
            section("استقطاعات الراتب",slip.deductions)
        }
        let payment=["IBAN","طريقة الدفع","توطين المصرف"]
        section("المعلومات الوظيفية",slip.info.filter{!payment.contains($0.title)})
        section("بيانات الدفع",slip.info.filter{payment.contains($0.title)})
        Text("سجل الرواتب").font(.headline)
        ForEach(file.salaries.indices,id:\.self) { n in
            let row=file.salaries[n]
            Button { index=n } label: {
                HStack { Text(row.month);Text(row.rank).foregroundStyle(.secondary);Spacer();Text(DeskLine.money(row.slip.net)).monospacedDigit() }
                    .padding(9).background(n==index ? Color.teal.opacity(0.13):Color.secondary.opacity(0.05),in:RoundedRectangle(cornerRadius:6))
            }.buttonStyle(.plain)
        }
    }
    @ViewBuilder private var roster:some View {
        if let member=file.roster {
            ReportButton(title:"كشف الملاك",request:.init(kind:"staff",month:"",revision:request.revision,name:file.name))
            Text(file.matched ? "المعلومات الشخصية والوظيفية" : "سجل الملاك بالاسم نفسه").font(.headline)
            GroupBox {
                VStack(spacing:9) {
                    LabeledContent("الاسم",value:member.name)
                    LabeledContent("اسم الأم",value:member.mother)
                    LabeledContent("الرقم الإحصائي",value:member.stat)
                    LabeledContent("الرقم الموحد",value:member.unified)
                    LabeledContent("الرتبة",value:member.rank)
                    LabeledContent("محل العمل",value:member.workplace)
                    LabeledContent("الحالة الوظيفية",value:member.status)
                }.padding(8)
            }
            ForEach(member.sections.indices,id:\.self) { n in
                let part=member.sections[n]
                section(part.title,part.fields.map{.init(title:$0.label,value:$0.value,note:"",amount:nil)})
            }
        } else { empty("لا يوجد سجل ملاك مطابق للاسم") }
    }
    private var history:some View {
        let term=PayrollSnapshot.key(filter)
        let entries=file.history.filter { term.isEmpty || PayrollSnapshot.key($0.month+" "+$0.title+" "+$0.note).contains(term) }
        return LazyVStack(alignment:.leading,spacing:9) {
            TextField("بحث بالشهر أو الجهة أو الإضبارة",text:$filter).textFieldStyle(.roundedBorder)
            if entries.isEmpty { empty("لا توجد استقطاعات مطابقة") }
            else {
                Text("عدد القيود "+String(entries.count)).foregroundStyle(.secondary)
                ForEach(entries.indices,id:\.self) { n in
                    let row=entries[n]
                    HStack {
                        Text(row.month).frame(width:140,alignment:.leading)
                        VStack(alignment:.leading) { Text(row.title).bold(); if !row.note.isEmpty { Text(row.note).foregroundStyle(.secondary) } }
                        Spacer()
                        Text(row.value).monospacedDigit()
                    }
                    Divider()
                }
            }
        }
    }
    @ViewBuilder private var comparison:some View {
        if let salary,file.salaries.indices.contains(prior),let pair=file.comparisons.first(where:{$0.after==salary.month && $0.before==file.salaries[prior].month}) {
            if pair.lines.isEmpty { empty("لا توجد فروقات مسجلة بين الشهرين") }
            else {
                Grid(alignment:.leading,horizontalSpacing:20,verticalSpacing:12) {
                    GridRow { Text("البند"); Text(pair.before); Text(pair.after); Text("الفرق") }.bold()
                    ForEach(pair.lines.indices,id:\.self) { n in
                        let row=pair.lines[n]
                        Divider()
                        GridRow { Text(row.title);Text(row.before);Text(row.after);Text(row.difference).foregroundStyle(.teal) }
                    }
                }.monospacedDigit()
            }
        } else { empty("اختر شهراً له راتب سابق للمقارنة") }
    }
    @ViewBuilder private var annual:some View {
        if file.unknown { Label("بعض أسماء الأشهر غير مفهومة. راجع سجل الاستقطاعات.",systemImage:"exclamationmark.triangle").foregroundStyle(Color.reviewWarning) }
        if years.isEmpty { empty("لا توجد قيود مؤرخة لإعداد الكشف") }
        else {
            HStack {
                Picker("السنة",selection:$year) { ForEach(years,id:\.self) { Text(String($0)).tag($0) } }.frame(width:150)
                Picker("الجهة",selection:$entity) { ForEach(agencies,id:\.self) { Text($0).tag($0) } }
                if statement?.statement != nil {
                    ReportButton(title:"كشف الاستقطاعات السنوي",request:.init(kind:"annual",month:"",revision:request.revision,name:file.name,compare:String(year),entity:entity)).id(String(year)+entity)
                }
            }

            Button("كشف لفترة محددة…"){
                rangeAction = .init(row:.init(month:"",person:file.name,rank:"",agency:entity,reference:"",amount:"",status:""),kind:.statement)
            }.disabled(entity.isEmpty)
            if let message=statement?.error { Text(message).foregroundStyle(Color.reviewWarning) }
            if let data=statement?.statement {
                metric(data.incomplete ? "مجموع القيود المتوفرة فقط" : "المجموع السنوي",DeskLine.money(data.total))
                if data.incomplete { Text("الشهر غير المتحقق لا يُحسب صفراً.").foregroundStyle(Color.reviewWarning) }
                ForEach(data.rows.indices,id:\.self) { n in
                    let row=data.rows[n]
                    LabeledContent(row.label,value:row.valueText).foregroundStyle(row.isUnavailable ? Color.secondary:.primary)
                    Divider()
                }
            }
        }
    }
    private func ticket(_ salary:PersonFile.Salary) {
        let ticket=SalaryTicket(name:file.name,salary:salary)
        do { preview=try PersonDocument(title:"قسيمة الراتب",data:ticket.render(png:false),png:ticket.render(png:true)) }
        catch { failure=error.localizedDescription }
    }
}

private struct RefundAmount:View{
    let name,month:String
    let revision:LocalRevision
    let saved:(LocalSession)->Void
    @Environment(\.dismiss) private var dismiss
    @LocalState private var info:FinancePage?
    @LocalState private var amount=""
    @LocalState private var failure=""
    @LocalState private var saving=false
    @FocusState private var focused:Bool

    var body:some View{
        VStack(alignment:.leading,spacing:14){
            Label("مبلغ الإعادة",systemImage:"arrow.uturn.backward.circle").font(.title2.bold())
            if let info{
                Text(info.title).font(.headline)
                Text(info.info).foregroundStyle(.secondary).monospacedDigit()
                if info.marker != month{
                    Text("سيُضاف المبلغ لشهر المسودة المفتوحة.").foregroundStyle(Color.reviewWarning)
                }
                TextField("مبلغ الإعادة بالدينار",text:$amount).focused($focused).textFieldStyle(.roundedBorder)
                ForEach(info.warnings,id:\.self){Text($0).foregroundStyle(Color.reviewWarning)}
            }else if failure.isEmpty{ProgressView("جارٍ مطابقة الراتب مع المسودة…")}
            if !failure.isEmpty{Text(failure).foregroundStyle(.red).fixedSize(horizontal:false,vertical:true)}
            Divider()
            HStack{
                Button("إلغاء"){dismiss()}.keyboardShortcut(.cancelAction)
                Spacer()
                if saving{ProgressView().controlSize(.small)}
                Button("حفظ في المسودة"){
                    saving=true
                    Task{await perform(true);saving=false}
                }.keyboardShortcut(.defaultAction).disabled(info==nil || amount.isEmpty)
            }
        }.padding(22).frame(width:430).disabled(saving).interactiveDismissDisabled(saving)
        .task{await perform(false)}
    }
    @MainActor private func perform(_ save:Bool)async{
        failure=""
        let call=FinanceCall(revision:revision,month:month,page:"refunds",
            command:FinanceCommand(save ? "refundProfileSave":"refundProfile"),fields:["person":name,"amount":amount])
        do{
            let result=try await letterTask{try call.run()}
            if save{
                guard let session=result.session else{throw StoreProblem.damaged}
                saved(session)
            }else{
                info=result.page
                amount=result.page.fields.first{$0.key=="amount"}?.value ?? ""
                focused=true
            }
        }catch{if !Task.isCancelled{failure=error.localizedDescription}}
    }
}
