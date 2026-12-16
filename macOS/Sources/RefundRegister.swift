import SwiftUI

// The date belongs to the refund, while a beneficiary's payroll period may differ.
struct RefundBatchEntry:Identifiable,Sendable {
    let index:Int
    let command:FinanceCommand
    let date,source,subtitle,amount,payrollMonth,search:String
    var id:String { command.id }
    var period:String {String(date.prefix(7))}
    var draft:Bool {id=="draft"}

    init(index:Int,row:FinancePage.Row)throws {
        guard let data=row.refund,let open=row.commands.first(where:{$0.op=="refundOpen"}),
              !open.id.isEmpty else{throw StoreProblem.damaged}
        self.index=index
        command=open
        date=data.date
        source=data.source
        subtitle=row.detail
        amount=row.value
        payrollMonth=data.payrollMonth
        let shortDate=data.date.split(separator:"-").reversed().joined(separator:"/")
        search=PayrollSnapshot.key([row.title,row.detail,row.value,data.names,Self.label(data.date),shortDate].joined(separator:" "))
    }

    static func label(_ date:String)->String {
        guard let number=Int(date.dropFirst(5).prefix(2)),(1...12).contains(number) else{return date}
        return ContractMonth.labels[number-1]+" "+String(date.prefix(4))
    }
}

struct RefundRegister:View {
    let revision:LocalRevision
    let months:[String]
    let query:String
    let saved:(LocalSession)->Void
    private struct Route:Identifiable {
        let command:FinanceCommand
        let month:String
        var id:String {command.op+command.id}
    }
    @LocalState private var route:Route?
    @LocalState private var latest:LocalSession?
    @LocalState private var page:FinancePage?
    @LocalState private var entries:[RefundBatchEntry]=[]
    @LocalState private var error=""
    @LocalState private var retry=0
    @LocalState private var preview:PersonDocument?
    @LocalState private var preparing=false

    var body:some View {
        VStack(alignment:.leading,spacing:10) {
            if let page {
                let term=PayrollSnapshot.key(query)
                let matches=entries.filter{term.isEmpty || $0.search.contains(term)}
                let groups=Dictionary(grouping:matches,by:\.period)
                HStack(spacing:10){
                    Label("دفعات الإعادة",systemImage:"calendar").font(.headline)
                    Text("\(matches.count)").monospacedDigit().foregroundStyle(.secondary)
                    Spacer()
                    if !matches.isEmpty {
                        Button{printList(page,matches)}label:{Image(systemName:"printer")}
                            .help("معاينة الدفعات الظاهرة وطباعتها").keyboardShortcut("p")
                            .disabled(preparing || preview != nil)
                    }
                    if let csv=page.actions.first(where:{$0.op=="refundRead"}){
                        Menu("استرجاع CSV"){
                            Section("اختر شهر الرواتب"){
                                ForEach(months,id:\.self){period in
                                    Button(period){route=Route(command:csv,month:period)}
                                }
                            }
                        }.fixedSize().disabled(months.isEmpty)
                    }
                    if let add=page.actions.first(where:{$0.op=="refundNew"}){
                        Button{route=Route(command:add,month:months.first ?? "")}label:{
                            Label(add.title,systemImage:"plus")
                        }.deskButtons(primary:true)
                    }
                }
                if matches.isEmpty {
                    ContentUnavailableView(term.isEmpty ? "لا توجد دفعات إعادة" : "لا توجد دفعات مطابقة",
                                           systemImage:term.isEmpty ? "tray":"magnifyingglass")
                } else {
                    ScrollView {
                        LazyVStack(alignment:.leading,spacing:6){
                            ForEach(groups.keys.sorted(by:>),id:\.self){period in
                                Text(RefundBatchEntry.label(period)).font(.headline)
                                    .foregroundStyle(DeskPalette.teal).padding(.top,8).padding(.bottom,3)
                                ForEach(groups[period] ?? []){entry in
                                    Button{
                                        let fallback=months.first{PayrollSnapshot.period($0)==Int(period.replacingOccurrences(of:"-",with:""))}
                                        route=Route(command:entry.command,month:entry.payrollMonth.isEmpty ? (fallback ?? months.first ?? ""):entry.payrollMonth)
                                    }label:{RefundBatchLabel(entry:entry)}.buttonStyle(.plain)
                                }
                            }
                        }.padding(.bottom,10)
                    }.id(term)
                }
            }else if error.isEmpty{
                ProgressView("تحميل الدفعات…").frame(maxWidth:.infinity,maxHeight:.infinity)
            }
            if !error.isEmpty{
                Text(error).foregroundStyle(DeskPalette.rose)
                if page==nil{Button("إعادة المحاولة"){retry+=1}}
            }
        }
        .frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading)
        .task(id:retry){
            error=""
            let call=FinanceCall(revision:revision,month:"",page:"refunds",command:FinanceCommand("refunds"))
            do{
                let (result,batches)=try await letterTask {
                    let result=try call.run().page
                    let batches=try result.rows.enumerated().map{try RefundBatchEntry(index:$0.offset,row:$0.element)}
                    return (result,batches)
                }
                guard !Task.isCancelled else{return}
                entries=batches
                page=result
            }catch{self.error=error.localizedDescription}
        }
        .sheet(item:$route,onDismiss:{
            if let latest {self.latest=nil;saved(latest)}
        }){item in
            FinanceDesk(section:.refunds,month:item.month,original:revision,latest:$latest,
                        initialCommand:item.command,refundMonths:months)
                .environment(\.layoutDirection,.rightToLeft)
                .environment(\.locale,Locale(identifier:"ar_IQ"))
        }
        .sheet(item:$preview){PersonPreview(item:$0)}
    }

    private func printList(_ page:FinancePage,_ matches:[RefundBatchEntry]){
        guard !preparing else{return}
        preparing=true;error=""
        Task{
            defer{preparing=false}
            var output=WindowsReport.Result()
            output.html=page.printHTML(month:"كل الأشهر",indices:matches.map(\.index),query:query)
            output.landscape=true
            do{preview=try await WindowsReport(kind:"finance",month:"",revision:revision).document(output,title:page.title)}
            catch{self.error=error.localizedDescription}
        }
    }
}

private struct RefundBatchLabel:View {
    let entry:RefundBatchEntry
    @LocalState private var hovered=false
    var body:some View {
        HStack(spacing:12){
            Text(String(entry.date.suffix(2))).font(.title3.bold()).monospacedDigit()
                .foregroundStyle(DeskPalette.teal).frame(width:38,height:38)
                .background(DeskPalette.teal.opacity(0.11),in:RoundedRectangle(cornerRadius:11))
                .accessibilityLabel(entry.date)
            VStack(alignment:.leading,spacing:4){
                HStack{
                    Text(entry.source).font(.headline).lineLimit(2)
                    if entry.draft {
                        Text("مسودة").font(.caption.bold()).foregroundStyle(DeskPalette.amber)
                            .padding(.horizontal,8).padding(.vertical,3).background(DeskPalette.amber.opacity(0.12),in:Capsule())
                    }
                }
                Text(entry.subtitle).font(.callout).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            Text(entry.amount+" د.ع").font(.headline).monospacedDigit().layoutPriority(1)
            Image(systemName:"chevron.forward").foregroundStyle(.secondary)
        }
        .padding(.horizontal,14).padding(.vertical,10)
        .background(hovered ? DeskPalette.selected:DeskPalette.card,in:RoundedRectangle(cornerRadius:14))
        .contentShape(Rectangle()).onHover{hovered=$0}
    }
}
