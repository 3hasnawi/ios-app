import SwiftUI

struct RegisterAction:Identifiable,Sendable{
    enum Kind:Sendable {case statement,agency,reference}
    let id=UUID()
    let row:RegisterPage.Entry,kind:Kind
    var title:String{switch kind{case .statement:"كشف استقطاعات المنتسب";case .agency:"توحيد جهة التنفيذ";case .reference:"توحيد رقم الإضبارة"}}
    struct Range:Codable,Equatable,Sendable {
        var reference:String,start=0,end=0,amount:String? = nil
        var encoded:String{let encoder=JSONEncoder();encoder.outputFormatting = .sortedKeys;return String(decoding:(try? encoder.encode(self)) ?? Data(),as:UTF8.self)}
    }
    struct Options:Decodable,Sendable{
        struct Period:Decodable,Sendable{let key:Int,title:String}
        let periods:[Period],references,agencies,amounts:[String],reference,total:String,start,end,count,months:Int,complete:Bool
    }
    struct Preview:Decodable,Sendable{
        let target:String,choices:[String],count,months:Int,account:String?
    }
    func read<T:Decodable>(_ kind:String,_ compare:String,_ agency:String,_ revision:LocalRevision?,_ store:PayrollStore)throws->T{
        try ReportSession.shared.request(["operation":"report","kind":kind,"name":row.person,"entity":agency,"compare":compare],revision:revision,store:store){bytes,_ in
            try JSONDecoder().decode(T.self,from:bytes)
        }
    }
    func options(_ agency:String,_ range:Range,_ revision:LocalRevision?,store:PayrollStore = .standard)throws->Options{
        try read("personOptions",range.encoded,agency,revision,store)
    }
    func preview(_ target:String,_ revision:LocalRevision,store:PayrollStore = .standard)throws->Preview{
        let json=try JSONSerialization.data(withJSONObject:["reference":row.reference,"target":target,"agency":kind == .agency,"month":row.month] as [String:Any])
        return try read("mergePreview",String(decoding:json,as:UTF8.self),row.agency,revision,store)
    }
    func commit(_ target:String,_ revision:LocalRevision,store:PayrollStore = .standard)throws->LocalSession{
        let op=kind == .agency ? "mergeAgency":"mergeReference"
        let call=FinanceCall(revision:revision,month:row.month,page:"deduction",command:.init(op),
            fields:["person":row.person,"agency":row.agency,"reference":row.reference,"target":target])
        guard let result=try call.run(store:store).session else{throw StoreProblem.damaged}
        return result
    }
}

struct RegisterDialog:View {
    let action:RegisterAction,revision:LocalRevision?
    let saved:(LocalSession)->Void
    @Environment(\.dismiss) private var dismiss
    @LocalState private var agency=""
    @LocalState private var range=RegisterAction.Range(reference:"")
    @LocalState private var loadedKey=""
    @LocalState private var options:RegisterAction.Options?
    @LocalState private var target=""
    @LocalState private var choices:[String]=[]
    @LocalState private var preview:RegisterAction.Preview?
    @LocalState private var error=""
    @LocalState private var busy=false
    @LocalState private var initialized=false
    private var row:RegisterPage.Entry{action.row}
    private var isAgency:Bool{action.kind == .agency}
    private var request:WindowsReport{
        .init(kind:"personRange",month:"",revision:revision,name:row.person,compare:range.encoded,entity:agency)
    }
    @AppStorage("deskEastern") private var eastern=false
    private func display(_ text:String)->String{TableAppearance.display(text,eastern:eastern)}
    private var isStatement:Bool{action.kind == .statement}
    private var valid:Bool{
        loadedKey==request.cacheKey && error.isEmpty && range.start>0 && range.start<=range.end && (options?.count ?? 0)>0
    }
    var body:some View{
        VStack(alignment:.leading,spacing:0){
            HStack(spacing:13){
                Image(systemName:isStatement ? "doc.text.magnifyingglass":"arrow.triangle.merge")
                    .font(.system(size:23,weight:.medium)).foregroundStyle(DeskPalette.accent)
                    .frame(width:46,height:46).background(DeskPalette.accent.opacity(0.13),in:RoundedRectangle(cornerRadius:13))
                VStack(alignment:.leading,spacing:4){
                    Text(action.title).font(.callout.weight(.medium)).foregroundStyle(.secondary)
                    Text(isAgency ? row.agency:row.person).font(.system(size:19,weight:.semibold))
                        .fixedSize(horizontal:false,vertical:true).textSelection(.enabled)
                }
                Spacer(minLength:0)
                if isStatement && !row.rank.isEmpty{
                    Text(row.rank).font(.callout.weight(.medium)).padding(.horizontal,12).padding(.vertical,5)
                        .background(.quaternary,in:Capsule())
                }
            }.padding(.horizontal,24).padding(.vertical,19)
            Divider()
            VStack(alignment:.leading,spacing:16){
                if isStatement{statement}
                else if let revision{merge(revision)}
                if !error.isEmpty{
                    Label(error,systemImage:"exclamationmark.triangle").foregroundStyle(.red)
                        .fixedSize(horizontal:false,vertical:true)
                }
            }.padding(.horizontal,24).padding(.vertical,20)
            Divider()
            HStack(spacing:10){
                Button("إلغاء"){dismiss()}.keyboardShortcut(.cancelAction).disabled(busy)
                Spacer()
                if isStatement{
                    ReportButton(title:"معاينة وطباعة",request:request)
                        .id(request.cacheKey).deskButtons(primary:true).disabled(!valid)
                        .keyboardShortcut("p",modifiers:.command)
                }else if let revision{
                    if busy{ProgressView().controlSize(.small)}
                    if let preview{
                        Button("رجوع"){self.preview=nil;error=""}.disabled(busy)
                        Button("تأكيد التوحيد"){submit(revision,preview.target,save:true)}
                            .deskButtons(primary:true).disabled(busy)
                    }else{
                        Button("مراجعة التغيير"){submit(revision,target,save:false)}
                            .deskButtons(primary:true).disabled(busy || target.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
                    }
                }
            }.controlSize(.large).padding(.horizontal,24).padding(.vertical,15)
        }.frame(width:560).background(DeskPalette.paper).interactiveDismissDisabled(busy)
        .onAppear{
            agency=row.agency;range.reference=row.reference
            initialized=true
        }
        .task(id:initialized ? request.cacheKey:""){
            guard initialized,action.kind == .statement else{return}
            guard loadedKey != request.cacheKey || !error.isEmpty else{return}
            let selected=agency,pick=range,source=revision,job=action
            error=""
            do{
                let result=try await letterTask{try job.options(selected,pick,source)}
                try Task.checkCancellation()
                options=result
                range = .init(reference:result.reference,start:result.start,end:result.end,amount:pick.amount)
                loadedKey=request.cacheKey
            }catch{if !Task.isCancelled{self.error=error.localizedDescription}}
        }
    }
    private func field(_ title:String,_ icon:String,_ value:String,items:[String],choose:@escaping(String)->Void)->some View{
        HStack(spacing:12){
            Label(title,systemImage:icon).foregroundStyle(.secondary).frame(width:145,alignment:.leading)
            Menu{
                ForEach(items,id:\.self){item in
                    Button{choose(item)}label:{
                        if item==value{Label(item,systemImage:"checkmark")}else{Text(item)}
                    }
                }
            }label:{
                HStack{
                    Text(display(value)).fontWeight(.medium).multilineTextAlignment(.leading)
                        .fixedSize(horizontal:false,vertical:true)
                    Spacer(minLength:4)
                    Image(systemName:"chevron.up.chevron.down").font(.caption.bold()).foregroundStyle(.secondary)
                }.contentShape(Rectangle())
            }.menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
                .frame(maxWidth:.infinity,alignment:.leading)
                .accessibilityLabel(title).accessibilityValue(value)
        }.padding(.horizontal,15).frame(maxWidth:.infinity,minHeight:44,alignment:.leading)
    }
    private func period(_ title:String,_ choice:Binding<Int>,_ periods:[RegisterAction.Options.Period])->some View{
        VStack(alignment:.leading,spacing:7){
            Text(title).font(.callout.weight(.medium)).foregroundStyle(.secondary).frame(maxWidth:.infinity)
            DeskChoice(title, display: periods.first(where:{$0.key==choice.wrappedValue}).map { display($0.title) } ?? "—", showTitle: false, selection:choice){
                if choice.wrappedValue==0{Text("—").tag(0)}
                ForEach(periods,id:\.key){Text(display($0.title)).tag($0.key)}
            }.labelsHidden().controlSize(.large).frame(width:225)
        }.frame(maxWidth:.infinity)
    }
    private var statement:some View{
        Group{
            if let options{
                VStack(spacing:0){
                    field("جهة التنفيذ","building.columns",agency,items:options.agencies){value in
                        if agency != value{agency=value;range = .init(reference:"")}
                    }
                    Divider().padding(.horizontal,14)
                    field("رقم الإضبارة وتاريخها","folder",range.reference.isEmpty ? "كل الإضبارات":range.reference,
                          items:["كل الإضبارات"]+options.references){value in
                        let reference = value=="كل الإضبارات" ? "":value
                        if reference != range.reference { range = .init(reference:reference) }
                    }
                    Divider().padding(.horizontal,14)
                    field("مبلغ الاستقطاع","banknote",range.amount ?? "كل المبالغ",items:["كل المبالغ"]+options.amounts){value in
                        let amount = value=="كل المبالغ" ? nil:value
                        if amount != range.amount { range = .init(reference:range.reference,amount:amount) }
                    }.disabled(options.amounts.isEmpty)
                }.background(DeskPalette.card,in:RoundedRectangle(cornerRadius:12))
                    .overlay(RoundedRectangle(cornerRadius:12).stroke(.quaternary))
                HStack(alignment:.bottom,spacing:12){
                    period("بداية الفترة",$range.start,options.periods)
                    Image(systemName:"arrow.left").foregroundStyle(.secondary).padding(.bottom,8)
                    period("نهاية الفترة",$range.end,options.periods)
                }
                HStack{
                    if range.start>range.end{
                        Label("اختر نهاية لا تسبق بداية الفترة.",systemImage:"exclamationmark.triangle").foregroundStyle(Color.reviewWarning)
                    }else if valid{
                        VStack(alignment:.leading,spacing:6){
                            Text(options.complete ? "مجموع الاستقطاعات":"مجموع القيود المتحققة").font(.callout)
                            HStack(alignment:.firstTextBaseline,spacing:5){
                                Text(display(options.total)).font(.system(size:24,weight:.semibold,design:.rounded)).monospacedDigit()
                                    .lineLimit(1).minimumScaleFactor(0.65).textSelection(.enabled)
                                Text("د.ع").foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        VStack(alignment:.leading,spacing:7){
                            Label("عدد الأشهر   \(options.months)",systemImage:"calendar")
                            Label("عدد القيود   \(options.count)",systemImage:"list.bullet")
                        }.font(.callout).monospacedDigit()
                    }else if loadedKey==request.cacheKey{Text("لا توجد قيود مؤرخة ضمن هذه الفترة.")}
                    else if error.isEmpty{ProgressView().controlSize(.small)}
                }.padding(.horizontal,16).frame(maxWidth:.infinity,minHeight:82,alignment:.leading)
                    .background(DeskPalette.accent.opacity(0.10),in:RoundedRectangle(cornerRadius:12))
            }else if error.isEmpty{ProgressView().frame(maxWidth:.infinity,minHeight:270)}
        }
    }
    private func merge(_ revision:LocalRevision)->some View{
        VStack(alignment:.leading,spacing:12){
            if !isAgency{Text(row.agency+" · "+row.reference)}
            Text(isAgency ? "اختر التسمية من الأشهر السابقة. يتغيّر اسم الجهة لجميع منتسبيها في \(row.month) فقط.":"يشمل التغيير الإضبارة المحددة لهذا المنتسب لدى هذه الجهة في كل الأشهر المحفوظة.").foregroundStyle(.secondary)
            if let preview{
                LabeledContent("القيمة المعتمدة",value:preview.target).font(.headline)
                    .padding(14).background(DeskPalette.accent.opacity(0.1),in:RoundedRectangle(cornerRadius:10))
                if isAgency {
                    LabeledContent("الحساب المرتبط بالتسمية",value:preview.account ?? "غير مرتبط")
                    Text("عدد القيود \(preview.count) · تبقى المبالغ والأشهر السابقة والكتب والاعتمادات كما هي.")
                } else {
                    Text("سيتغير \(preview.count) قيد في \(preview.months) شهر. تبقى المبالغ كما هي.")
                }
            }else if isAgency {
                field("التسمية السابقة","clock.arrow.circlepath",target.isEmpty ? "اختر الجهة" : target,items:choices){target=$0;error=""}
                    .background(.quaternary,in:RoundedRectangle(cornerRadius:10))
            }else{
                HStack{
                    TextField("الرقم المعتمد",text:$target).textFieldStyle(.roundedBorder).controlSize(.large)
                    Menu("اختيار من المحفوظ"){ForEach(choices,id:\.self){value in Button(value){target=value}}}.fixedSize().disabled(choices.isEmpty)
                }
            }
        }.disabled(busy).task{
            let job=action
            do{
                choices=try await letterTask{try job.preview("",revision)}.choices
                if isAgency && choices.isEmpty {error="لا توجد تسمية أخرى محفوظة في الأشهر السابقة."}
            }
            catch{self.error=error.localizedDescription}
        }
    }
    private func submit(_ revision:LocalRevision,_ value:String,save:Bool){
        busy=true;error=""
        let job=action
        Task{
            defer{busy=false}
            do{
                if save{
                    let session=try await letterTask{try job.commit(value,revision)}
                    dismiss();saved(session)
                }else{
                    let result=try await letterTask{try job.preview(value,revision)}
                    if result.count==0{error="لا توجد قيود تحتاج إلى تغيير."}else{preview=result}
                }
            }catch{self.error=error.localizedDescription}
        }
    }
}
