import SwiftUI
import UniformTypeIdentifiers

typealias ContractSave = (LocalSession,String)->Void

struct ContractImportButton:View {
    let revision:LocalRevision?
    let saved:ContractSave
    @LocalState private var show=false
    var body:some View {
        Button {show=true} label:{Label("استيراد رواتب العقود",systemImage:"square.and.arrow.down")}
            .sheet(isPresented:$show){ContractImportForm(revision:revision,saved:saved)}
    }
}

private struct ContractImportForm:View {
    let revision:LocalRevision?
    let saved:ContractSave
    @Environment(\.dismiss) private var dismiss
    @LocalState private var year=2025
    @LocalState private var input:URL?
    @LocalState private var busy=false
    @LocalState private var error:String?
    var body:some View {
        VStack(alignment:.leading,spacing:16){
            Label("استيراد رواتب العقود",systemImage:"tablecells").font(.title2.bold())
            LabeledContent("السنة") { DeskTabs("السنة", selection: $year, options: [2025,2024,2023].map { ($0, String($0)) }) }.onChange(of:year){input=nil;error=nil}
            Text(year==2023 ? "ملف Excel بورقتي 11 و12.":"ملف Excel للسنة كاملة بأوراق من 1 إلى 12.")
            Text("الأعمدة المطلوبة هي الاسم والراتب الاسمي والتوقيفات. تُحفظ البيانات في أرشيف العقود المحلي.").foregroundStyle(.secondary)
            Button(input?.lastPathComponent ?? "اختيار ملف Excel…"){
                let panel=NSOpenPanel()
                panel.allowedContentTypes=[UTType(filenameExtension:"xlsx")!]
                if panel.runModal() == .OK {input=panel.url;error=nil}
            }
            if let error {Text(error).foregroundStyle(.red)}
            HStack {
                Button("إلغاء"){dismiss()}.keyboardShortcut(.cancelAction)
                Spacer()
                if busy {ProgressView().controlSize(.small)}
                Button("استيراد وحفظ"){
                    busy=true
                    let call=ContractCall(revision:revision,month:"",action:"import",fields:["year":String(year)],input:input)
                    Task {
                        defer {busy=false}
                        do {
                            let result=try await letterTask {try call.run()}
                            if let session=result.session {dismiss();saved(session,result.month)}
                        } catch {self.error=error.localizedDescription}
                    }
                }.keyboardShortcut(.defaultAction).disabled(input==nil)
            }
        }.padding(24).frame(width:460).disabled(busy).interactiveDismissDisabled(busy).environment(\.layoutDirection,.rightToLeft)
    }
}

struct ContractProposal:View {
    let offer:ContractMonth.Offer
    var body:some View {
        VStack(alignment:.leading,spacing:6){
            Text("صافي التعديل  "+offer.adjustment+"     المتبقي  "+offer.remaining).font(.headline)
            ScrollView {
                LazyVStack(alignment:.leading,spacing:8){
                    ForEach(offer.lines.indices,id:\.self){i in
                        let line=offer.lines[i]
                        Text([line.name,line.place].filter{!$0.isEmpty}.joined(separator:" · ")).bold()
                        Text("قبل  "+line.before+"    بعد  "+line.after)
                        if line.fiveAfter != "—" {
                            Text("١٢٪   قبل "+line.twelveBefore+"   بعد "+line.twelveAfter)
                            Text("٥٪    قبل "+line.fiveBefore+"   بعد "+line.fiveAfter)
                        }
                        Divider()
                    }
                }
            }.frame(height:118)
        }.monospacedDigit().textSelection(.enabled)
    }
}

struct ContractEdit:Identifiable {
    let action,title:String
    var id:String {action}
}
struct ContractForm:View {
    let revision:LocalRevision
    let month:String
    let record:ContractMonth?
    let edit:ContractEdit
    let saved:ContractSave
    var reader:ContractReader?=nil
    @Environment(\.dismiss) private var dismiss
    @LocalState private var mode="general"
    @LocalState private var amount=""
    @LocalState private var value=""
    @LocalState private var query=""
    @LocalState private var index:Int?
    @LocalState private var busy=false
    @LocalState private var error:String?
    @LocalState private var bank:ContractBank?
    @LocalState private var offer:ContractMonth.Offer?
    @LocalState private var consent=false
    private var action:String {edit.action=="edit" ? mode:edit.action}
    private var previewKey:String {action+"|"+amount}
    var body:some View {
        VStack(alignment:.leading,spacing:14){
            Text(edit.title).font(.title2.bold())
            Text(month).foregroundStyle(.secondary)
            FittingScrollPanel(limit:min(390,max(180,(NSScreen.main?.visibleFrame.height ?? 700)-265))) {
                if let r=record {fields(r)}
                else if let bank {
                    Text("المحتسب  "+bank.calculated+"   ·   عدد العقود  "+String(bank.count))
                    if bank.missing>0 && !bank.approved {Text("بلا راتب اسمي  "+String(bank.missing)).foregroundStyle(Color.reviewWarning)}
                    if bank.stale {Text("تغيّر أساس الاحتساب. راجع المبلغ قبل الاعتماد.").foregroundStyle(Color.reviewWarning)}
                    TextField("المبلغ النهائي بعد المراجعة",text:$amount)
                } else if error==nil {ProgressView()}
                if let error {Text(error).foregroundStyle(.red).fixedSize(horizontal:false,vertical:true)}
            }
            Divider()
            HStack{
                Button("إلغاء"){dismiss()}.keyboardShortcut(.cancelAction)
                Spacer()
                if busy {ProgressView().controlSize(.small)}
                Button(submitTitle){save()}.deskButtons(primary:true)
                    .disabled((action=="bank" && bank==nil) || (["allocate","person"].contains(action) && index==nil))
            }
        }.textFieldStyle(.roundedBorder).padding(22).frame(width:510)
        .environment(\.layoutDirection,.rightToLeft).disabled(busy).interactiveDismissDisabled(busy)
        .task {
            if let record { amount=record.actual=="—" || action=="manual" ? "":record.actual }
            else {
                let call=ContractCall(revision:revision,month:month,action:"bankRead")
                do {
                    let result=try await letterTask {try call.run()}
                    bank=try result.decode(ContractBank.self)
                    amount=bank?.amount ?? ""
                } catch {self.error=error.localizedDescription}
            }
        }
        .onChange(of:mode){
            index=nil;value="";error=nil;query=""
            if mode=="allocate" || record?.linked==true {amount=record?.actual ?? ""}
            if mode=="allocate" {value=record?.general.replacingOccurrences(of:"-",with:"") ?? ""}
        }
        .task(id:previewKey){await preview()}
    }
    private var submitTitle:String {
        switch action {
        case "general","allocate","person","manual":return record?.linked==true && action != "manual" ? "حفظ":"حفظ واعتماد عند المطابقة"
        case "clear":return "تأكيد المسح"
        case "bank":return "اعتماد المبلغ"
        default:return edit.title
        }
    }
    @ViewBuilder private func fields(_ r:ContractMonth)->some View {
        Text("مجموع الأسماء  "+r.total+"    ·    المحوّل  "+r.actual).monospacedDigit()
        if edit.action=="edit" {
            DeskChoice("نوع التسوية", display: ["general":"تسوية عامة للشهر","person":"تعديل مبلغ اسم","allocate":"توزيع الفرق على اسم"][mode] ?? (r.uses && !r.linked ? "مسح تعديلات الأسماء" : "إلغاء تسويات الشهر"), selection:$mode){
                Text("تسوية عامة للشهر").tag("general")
                Text("تعديل مبلغ اسم").tag("person")
                if r.general != "0" {Text("توزيع الفرق على اسم").tag("allocate")}
                if r.hasRecord {Text(r.uses && !r.linked ? "مسح تعديلات الأسماء":"إلغاء تسويات الشهر").tag("clear")}
            }
        }
        if ["manual","general","person","allocate"].contains(action){
            if action=="manual" {Text("يبقى المبلغ اليدوي مصدر الشهر حتى تختار كتاب التحويل.")}
            TextField("المبلغ المحوّل فعلياً",text:$amount).onChange(of:amount){consent=false;offer=nil}.disabled(action=="allocate" || (r.linked && action != "manual"))
        }
        if action=="person" || action=="allocate" {
            personFields(r)
        } else if action=="clear" {
            Text(r.uses && !r.linked ? "سيُحفظ مبلغ الشهر اليدوي وتُمسح تعديلات الأسماء.":"ستُلغى تسويات هذا الشهر.").foregroundStyle(Color.reviewWarning)
        } else if action=="letter" {
            Text(r.letter=="—" ? "ستنتظر القائمة اعتماد الكتاب. تبقى الاعتمادات السابقة في السجل.":"ستُراجع الأسماء على مبلغ الكتاب "+r.letter+" وتُعتمد عند المطابقة.")
        } else if action=="accept",let proposal=r.offer {ContractProposal(offer:proposal)}
        else if action=="general",let offer {
            ContractProposal(offer:offer)
            Toggle("تطبيق التوزيع المقترح عند الحفظ",isOn:$consent)
        } else if action=="reopen" {Text("ستُفتح القائمة للتعديل مع الاحتفاظ بالاعتماد السابق.")}
    }
    @ViewBuilder private func personFields(_ r:ContractMonth)->some View {
        TextField("بحث بالاسم أو محل العمل",text:$query).onChange(of:query){index=nil}
        let matches=r.choices.indices.filter { i in
            let p=r.choices[i]
            return query.isEmpty || PayrollSnapshot.key(p.name+" "+p.place).contains(PayrollSnapshot.key(query))
        }
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment:.leading,spacing:2) {
                    ForEach(matches,id:\.self) { i in
                        let p=r.choices[i]
                        Button {index=i} label:{
                            Text(p.name+" · "+p.place+" · "+p.amount)
                                .frame(maxWidth:.infinity,alignment:.leading)
                                .padding(.horizontal,8).padding(.vertical,5)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .background { if index==i { DeskGlass(shape: RoundedRectangle(cornerRadius:9),strength:0.16) } }
                        .accessibilityAddTraits(index==i ? .isSelected:[])
                        .id(i)
                    }
                }.padding(4)
            }
            .frame(height:118).background(DeskPalette.card,in:RoundedRectangle(cornerRadius:8)).clipped()
            .onMoveCommand { direction in
                guard !matches.isEmpty,direction == .up || direction == .down else{return}
                let current=index.flatMap{matches.firstIndex(of:$0)}
                let next=direction == .up ? max(0,(current ?? matches.count)-1):min(matches.count-1,(current ?? -1)+1)
                index=matches[next]
                proxy.scrollTo(matches[next])
            }
        }
        if action=="allocate" {Text("الفرق العام المتبقي  "+r.general)}
        TextField(action=="allocate" ? "حصة الاسم من الفرق":"مبلغ الاسم بعد التسوية",text:$value)
    }
    private func preview() async {
        consent=false;offer=nil
        guard action=="general",!amount.isEmpty else{return}
        let call=ContractCall(revision:revision,month:month,action:"preview",fields:["actual":amount])
        do {
            try await Task.sleep(for:.milliseconds(350))
            let cache=reader
            let response=try await letterTask {try cache?.read(call) ?? call.run()}
            try Task.checkCancellation()
            offer=try response.decode(ContractCall.Preview.self).offer
        } catch {}
    }
    private func save(){
        var fields=["actual":amount,"value":value,"consent":consent && offer != nil && action=="general" ? "yes":"no"]
        if let index,let p=record?.choices[index] {fields["name"]=p.name;fields["place"]=p.place}
        let call=ContractCall(revision:revision,month:month,action:action,fields:fields)
        busy=true
        Task {
            defer {busy=false}
            do{
                let result=try await letterTask {try call.run()}
                if let session=result.session {dismiss();saved(session,result.month)}
            }catch{self.error=error.localizedDescription}
        }
    }
}
