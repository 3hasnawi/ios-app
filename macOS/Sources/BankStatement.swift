import SwiftUI

struct BankScreen:Decodable,Sendable {
    struct Row:Decodable,Sendable {
        let section,label,amount:String
        let matched:Bool?
        func contains(_ key:String)->Bool {
            key.isEmpty || PayrollSnapshot.key(section+" "+label+" "+amount.replacingOccurrences(of:",",with:"")).contains(key)
        }
    }
    let month:String
    let total,net,deductions:String?
    let warnings:[String]
    let rows,movements,suggestions:[Row]
    let openPeriods:Int
    let contract:ContractBank?
    var settings:FinancePage?=nil
    var revisionID:UUID?=nil
    static func read(_ month:String,_ revision:LocalRevision?,store:PayrollStore = .standard,kind:String="bankScreen")throws->Self{
        try ReportSession.shared.request(["operation":"report","kind":kind,"month":month],revision:revision,store:store){bytes,_ in
            var value=try JSONDecoder().decode(Self.self,from:bytes)
            value.revisionID=revision?.id
            guard value.month==month else{throw StoreProblem.damaged}
            return value
        }
    }
    enum Group:String,CaseIterable {
        case statement="كشف الشهر",unmatched="غير المطابق",pending="المقترحات",all="كل الحركات"
    }
    func filtered(_ group:Group,_ query:String)->[Row] {
        let source:[Row]
        switch group {
        case .statement:source=rows
        case .unmatched:source=movements.filter{$0.matched==false}
        case .pending:source=suggestions
        case .all:source=movements
        }
        let key=PayrollSnapshot.key(query.replacingOccurrences(of:",",with:"").replacingOccurrences(of:"٬",with:""))
        return source.filter{$0.contains(key)}
    }
}

// Keep one live set of controls when the window crosses the wrapping threshold.
private struct BankToolbar:Layout{
    func sizeThatFits(proposal:ProposedViewSize,subviews:Subviews,cache:inout ())->CGSize{
        let a=subviews[0].sizeThatFits(.unspecified),b=subviews[1].sizeThatFits(.unspecified)
        let needed=a.width+b.width+16
        let width=proposal.width ?? needed
        return CGSize(width:width,height:width<needed ? a.height+b.height+8:max(a.height,b.height))
    }
    func placeSubviews(in bounds:CGRect,proposal:ProposedViewSize,subviews:Subviews,cache:inout ()){
        let a=subviews[0].sizeThatFits(.unspecified),b=subviews[1].sizeThatFits(.unspecified)
        let wrap=bounds.width<a.width+b.width+16
        subviews[0].place(at:CGPoint(x:bounds.minX,y:wrap ? bounds.minY:bounds.midY-a.height/2),proposal:ProposedViewSize(a))
        subviews[1].place(at:CGPoint(x:bounds.maxX-b.width,y:wrap ? bounds.maxY-b.height:bounds.midY-b.height/2),proposal:ProposedViewSize(b))
    }
}

@Observable final class BankViews {
    var statement:BankScreen?
    var movements:BankScreen?
    var periods:BankPeriods?
}

struct BankStatement:View {
    let revision:LocalRevision?,month:String,query:String
    let saved:(LocalSession,String,Desk)->Void
    enum Tab:String,CaseIterable{
        case statement="كشف البنك",periods="مطابقة كشف المصرف"
    }
    enum Scope:String,CaseIterable{
        case periods="كل الفترات",current="فترات الشهر",unmatched="غير المطابق",suggestions="المقترحات",movements="كل الحركات"
        var group:BankScreen.Group?{
            switch self{
            case .periods,.current:nil
            case .unmatched:.unmatched
            case .suggestions:.pending
            case .movements:.all
            }
        }
    }
    private struct Editor:Identifiable{
        let id=UUID()
        let command:FinanceCommand,month:String
    }
    @Binding var tab:Tab
    @LocalState private var scope=Scope.periods
    @LocalState private var editor:Editor?
    @LocalState private var latest:LocalSession?
    var cached=BankViews()
    private var statement:BankScreen?{cached.statement}
    private var movements:BankScreen?{cached.movements}
    private var periods:BankPeriods?{cached.periods}
    @LocalState private var error=""
    @LocalState private var retry=0
    private var current:BankScreen?{statement?.month==month && statement?.revisionID==revision?.id ? statement:nil}
    private var phase:String{tab == .statement ? "bankMonthly":scope.group==nil ? "bankPeriods":"bankMovements"}
    private var tabs:some View{
        DeskTabs("كشف البنك", selection: $tab, options: Tab.allCases.map { ($0, $0.rawValue) }).frame(width:285)
    }
    @ViewBuilder private var actions:some View{
        if tab == .statement{
            if let revision,let contract=current?.contract{
                ContractBankButton(revision:revision,month:month,bank:contract){next,label in saved(next,label,.bank)}.id(month)
            }
            Button{editor=Editor(command:.init("bankSettings"),month:month)}label:{
                Label("إعدادات الكشف",systemImage:"gearshape")
            }.disabled(revision==nil).help(revision==nil ? "افتح نسخة محفوظة لتعديل الإعدادات":"إعدادات الكشف")
            ReportButton(title:"معاينة الكشف",request:.init(kind:"bank",month:month,revision:revision))
                .id(month).deskButtons(primary:true).disabled(current?.total==nil)
        }else{
            DeskChoice("عرض المطابقة", display: scope.rawValue, showTitle: false, selection:$scope){
                ForEach(Scope.allCases,id:\.self){item in Text(item.rawValue).tag(item)}
            }.labelsHidden().frame(width:145)
            Button{editor=Editor(command:.init("bankPeriod"),month:month)}label:{
                Label("فترة جديدة",systemImage:"plus")
            }.deskButtons(primary:true).disabled(revision==nil)
        }
    }
    var body:some View{
        VStack(alignment:.leading,spacing:10){
            BankToolbar{
                tabs
                HStack(spacing:8){actions}
            }
            if tab == .statement,let current{
                BankFigures(data:current,query:query)
            }else if tab == .periods,let group=scope.group,let movements,movements.month==month{
                BankFigures(data:movements,query:query,group:group)
            }else if tab == .periods,scope.group==nil,let periods{
                BankPeriodResults(periods:periods.visible(month:scope == .current ? month:"",query:query),
                                  revision:revision,filtered:scope == .current || !query.isEmpty,open:{period in
                    editor=Editor(command:.init("bankOpen",id:period.id.uuidString.lowercased()),month:period.month)
                }).id(query+(scope == .current ? month:""))
            }else if !error.isEmpty{
                ContentUnavailableView{Label("تعذّر فتح الكشف",systemImage:"exclamationmark.triangle")}
                    description:{Text(error)}actions:{Button("إعادة المحاولة"){retry+=1}}
            }else{
                ProgressView("جارٍ تحميل الكشف…").frame(maxWidth:.infinity,maxHeight:.infinity)
            }
        }.padding(.horizontal,16).padding(.vertical,10)
        .task(id:phase+month+String(retry)+(revision?.id.uuidString ?? "")){await load()}
        .sheet(item:$editor,onDismiss:{
            if let latest{self.latest=nil;saved(latest,month,.bank)}
        }){item in
            FinanceDesk(section:.bank,month:item.month,original:revision,latest:$latest,initialCommand:item.command,
                        initialPage:item.command.op=="bankSettings" && item.month==month ? current?.settings:nil)
                .environment(\.layoutDirection,.rightToLeft).environment(\.locale,Locale(identifier:"ar_IQ"))
        }
    }
    private func load()async{
        error=""
        let label=month,source=revision,kind=phase
        do{
            if kind=="bankPeriods"{
                guard periods==nil else{return}
                let value=try await letterTask{try BankPeriods.read(source)}
                try Task.checkCancellation()
                cached.periods=value
            }else{
                guard (kind=="bankMonthly" ? current:movements)?.month != label else{return}
                let value=try await letterTask{try BankScreen.read(label,source,kind:kind)}
                try Task.checkCancellation()
                if kind=="bankMonthly"{cached.statement=value}else{cached.movements=value}
            }
        }catch{if !Task.isCancelled{self.error=error.localizedDescription}}
    }
}

struct BankFigures:View {
    private var style=DeskTableStyle()
    let data:BankScreen,query:String
    var group=BankScreen.Group.statement
    private var accent:Color{DeskPalette.teal}
    private func metric(_ name:String,_ value:String)->some View{
        VStack(alignment:.leading,spacing:6){
            Text(name).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8)
            Text(style.display(value)).font(.title3.weight(.semibold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.65).textSelection(.enabled)
        }.frame(maxWidth:.infinity,alignment:.leading).padding(10).background(DeskPalette.card,in:RoundedRectangle(cornerRadius:11))
    }
    var body:some View {
        let lines=data.filtered(group,query)
        VStack(alignment:.leading,spacing:10){
            if group == .statement,let total=data.total,let net=data.net,let deductions=data.deductions{
                HStack{
                    metric("مجموع كشف البنك",total).foregroundStyle(accent)
                    metric("صافي الرواتب",net)
                    metric("استقطاعات المصارف",deductions)
                }
            }
            if !data.warnings.isEmpty{
                FittingScrollPanel(limit:72) {
                    Label(data.warnings.joined(separator:"  ·  "),systemImage:"exclamationmark.triangle").font(.callout).foregroundStyle(Color.reviewWarning)
                }
            }
            if lines.isEmpty{
                ContentUnavailableView(empty,systemImage:"building.columns")
            }else{
                if group == .pending{Text("مبالغ متاحة للإضافة حسب فترة المطابقة. قد تتداخل بدائل التحويل.").font(.callout).foregroundStyle(.secondary)}
                VStack(spacing:0){
                    columns(group == .statement ? "القسم":group == .pending ? "الفترة":"التاريخ والاتجاه","البيان","المبلغ (دينار)")
                        .font(.headline).background(.quaternary)
                    ScrollView{
                        LazyVStack(spacing:0){
                            ForEach(lines.indices,id:\.self){i in
                                let row=lines[i]
                                let status=group == .all ? (row.matched==true ? " · مطابق":" · غير مطابق"):""
                                columns(row.section,row.label+status,style.display(row.amount)).font(style.font)
                                    .contentShape(Rectangle())
                                    .contextMenu{
                                        Button("نسخ المبلغ"){
                                            NSPasteboard.general.clearContents()
                                            NSPasteboard.general.setString(row.amount,forType:.string)
                                        }
                                        Button("نسخ القيد"){
                                            NSPasteboard.general.clearContents()
                                            NSPasteboard.general.setString([row.section,row.label+status,row.amount].joined(separator:"\t"),forType:.string)
                                        }
                                    }
                                    .fontWeight(row.section=="الإجمالي" ? .bold:.regular)
                                    .background(row.section=="الإجمالي" ? DeskPalette.teal.opacity(0.1):Color.clear)
                                Divider()
                            }
                        }
                    }.id(group.rawValue+query)
                }.background(DeskPalette.card,in:RoundedRectangle(cornerRadius:11)).clipShape(RoundedRectangle(cornerRadius:11))
            }
        }.frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.top)
    }
    private var empty:String{
        if !query.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty{return "لا توجد نتائج لهذا البحث"}
        switch group{
        case .statement:return "لا توجد رواتب محفوظة لشهر "+data.month
        case .unmatched:return data.movements.isEmpty ? "لا توجد حركات مسجّلة لهذا الشهر":"لا توجد حركات غير مطابقة"
        case .pending:return data.openPeriods==0 ? "افتح فترة من المطابقة البنكية لعرض المقترحات":"لا توجد مقترحات متاحة لهذه الفترة"
        case .all:return "لا توجد حركات مسجّلة لهذا الشهر"
        }
    }
    private func columns(_ section:String,_ label:String,_ amount:String)->some View{
        HStack(spacing:12){
            Text(section).frame(maxWidth:.infinity,alignment:.leading)
            Text(label).frame(maxWidth:.infinity,alignment:.leading)
            Text(amount).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7).frame(width:155,alignment:.trailing)
        }.textSelection(.enabled).padding(.horizontal,12).padding(.vertical,style.rowInset)
    }
}

struct BankPeriods:Decodable,Sendable {
    struct Period:Decodable,Identifiable,Sendable {
        let id:UUID
        let month,start,end,opening,funding,credits,debits,balance:String
        let confirmed:String?
        let count:Int
        var range:String{start+" — "+end}
        func report(_ revision:LocalRevision?)->WindowsReport{
            WindowsReport(kind:"bankReconciliation",month:month,revision:revision,name:id.uuidString,compare:range)
        }
    }
    let periods:[Period]
    static func read(_ revision:LocalRevision?,store:PayrollStore = .standard)throws->Self{
        try ReportSession.shared.request(["operation":"report","kind":"bankPeriods"],revision:revision,store:store){bytes,_ in
            try JSONDecoder().decode(Self.self,from:bytes)
        }
    }
    func visible(month:String,query:String)->[Period]{
        let key=ArchiveText.fold(query)
        return periods.filter{p in
            guard month.isEmpty || p.month==month else{return false}
            return key.isEmpty || [p.month,p.range,p.opening,p.funding,p.credits,p.debits,p.balance,p.confirmed ?? ""].contains{ArchiveText.fold($0).contains(key)}
        }
    }
}

struct BankPeriodResults:View {
    let periods:[BankPeriods.Period],revision:LocalRevision?,filtered:Bool
    var open:((BankPeriods.Period)->Void)?=nil
    var body:some View {
        if periods.isEmpty {
            ContentUnavailableView(filtered ? "لا توجد فترات تطابق البحث أو الشهر":"لا توجد فترات مطابقة محفوظة",systemImage:"calendar",description:Text(filtered ? "اختر كل الفترات وامسح البحث لعرض السجل.":"اختر «فترة جديدة» لإضافة الحركات ومراجعتها قبل الاعتماد."))
                .frame(maxWidth:.infinity,maxHeight:.infinity)
        }else{
            ScrollView{
                LazyVStack(spacing:10){
                    ForEach(periods){period in
                        VStack(alignment:.leading,spacing:10){
                            HStack{
                                Text(period.month).font(.headline)
                                if let date=period.confirmed{
                                    Label("معتمدة · "+date,systemImage:"checkmark.seal.fill").foregroundStyle(DeskPalette.teal).font(.callout)
                                }else{Text("قيد المطابقة").foregroundStyle(.secondary)}
                                Spacer()
                                if let open,revision != nil{
                                    Button("فتح الفترة"){open(period)}
                                }
                                if period.count>0 {
                                    ReportButton(title:"معاينة الكشف",request:period.report(revision)).deskButtons(primary:true)
                                }else{Text("أضف حركة لعرض الكشف").foregroundStyle(.secondary)}
                            }
                            HStack{
                                Text(period.range).environment(\.layoutDirection,.leftToRight)
                                Text("·  \(period.count) حركة")
                            }.foregroundStyle(.secondary).monospacedDigit()
                            Divider()
                            HStack(spacing:8){
                                figure("الافتتاحي",period.opening)
                                figure("التمويل",period.funding)
                                figure("الدائن",period.credits)
                                figure("المدين",period.debits)
                                figure("الختامي",period.balance)
                            }
                        }.padding(14).background(DeskPalette.card,in:RoundedRectangle(cornerRadius:12)).overlay(RoundedRectangle(cornerRadius:12).stroke(.quaternary))
                    }
                }
            }
        }
    }
    private func figure(_ label:String,_ amount:String)->some View{
        VStack(alignment:.leading,spacing:4){
            Text(label).font(.callout).foregroundStyle(.secondary)
            Text(amount).monospacedDigit().fontWeight(.semibold).lineLimit(1).minimumScaleFactor(0.65).textSelection(.enabled).help(amount)
        }.frame(maxWidth:.infinity,alignment:.leading)
    }
}
