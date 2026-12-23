import SwiftUI

struct RefundBatchPanel:View {
    private var style=DeskTableStyle()
    let page:FinancePage
    let batch:FinancePage.RefundDetail
    @Binding var tab:Int
    let perform:(FinanceCommand,String)->Void
    @LocalState private var search=""

    private func action(_ op:String)->FinanceCommand? {page.actions.first{$0.op==op}}
    private func rows(_ op:String)->[FinancePage.Row] {page.rows.filter{$0.commands.first?.op==op}}

    var body:some View {
        VStack(spacing:12){
            HStack(spacing:14){
                Image(systemName:"arrow.uturn.backward.circle.fill").font(.largeTitle).foregroundStyle(DeskPalette.teal)
                VStack(alignment:.leading,spacing:4){
                    Text(batch.source.isEmpty ? batch.payer:batch.source).font(.headline)
                    if !batch.source.isEmpty && batch.source != batch.payer {Text(batch.payer).foregroundStyle(.secondary)}
                    Text(batch.account).font(.system(.callout,design:.monospaced)).textSelection(.enabled)
                        .environment(\.layoutDirection,.leftToRight)
                }.lineLimit(1).help([batch.source,batch.payer,batch.account].joined(separator:"\n"))
                Spacer(minLength:0)
                VStack(alignment:.trailing,spacing:5){
                    Text(style.display(batch.total)+" د.ع").font(.title2.bold()).monospacedDigit().foregroundStyle(DeskPalette.teal)
                    Text("\(batch.count) منتسب  ·  \(batch.banks.count) مصرف").foregroundStyle(.secondary)
                }.fixedSize()
            }.padding(14).background(DeskPalette.card,in:RoundedRectangle(cornerRadius:16))
            DeskTabs("تفاصيل الإعادة",selection:$tab,options:[(0,"مصارف الدفعة"),(1,"الكشف"),(2,"الكتب وملفات CSV")])
            if let add=action("refundFind"){
                HStack{
                    Button(add.title){perform(add,"")}
                    Spacer()
                    if let finish=action("refundFinal"){
                        Button(finish.title){perform(finish,"")}.deskButtons(primary:true)
                    }
                }
            }
            ScrollView {
                LazyVStack(alignment:.leading,spacing:0,pinnedViews:[.sectionHeaders]){
                    ForEach(page.warnings,id:\.self){Text($0).foregroundStyle(DeskPalette.amber)}
                    if batch.count==0 {
                        ContentUnavailableView("لا يوجد منتسبون في الدفعة",systemImage:"person.2")
                    }else if tab==2{
                        files
                    }else{
                        if tab==1,let list=action("refundList"){
                            HStack{
                                Text("ملخص المصارف").font(.headline)
                                Spacer()
                                Button{perform(list,"")}label:{Label("معاينة الكشف وطباعته",systemImage:"doc.text.magnifyingglass")}
                                    .deskButtons(primary:true)
                            }.padding(12)
                        }
                        if !batch.banks.isEmpty{banks}
                        if tab==1 && !batch.banks.isEmpty {Color.clear.frame(height:12)}
                        if tab==1 || batch.banks.isEmpty{people}
                    }
                }.font(style.font)
            }.workspaceBounds().background(DeskPalette.card)
                .clipShape(RoundedRectangle(cornerRadius:11)).id(tab)
        }
    }

    private func columns(_ name:String,_ detail:String,_ count:String,_ total:String)->some View {
        HStack(spacing:12){
            Text(name).frame(maxWidth:.infinity,alignment:.leading)
            Text(detail).monospacedDigit().frame(width:136,alignment:.leading)
            Text(count).monospacedDigit().frame(width:110)
            Text(total).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7).frame(width:160,alignment:.trailing)
        }.padding(.horizontal,12)
    }

    @ViewBuilder private var banks:some View {
        Section {
            ForEach(batch.banks,id:\.bic){bank in
                columns(bank.name,bank.bic,style.display(String(bank.count)),style.display(bank.total))
                    .textSelection(.enabled).padding(.vertical,style.rowInset)
                Divider()
            }
            columns("الإجمالي","",style.display(String(batch.count)),style.display(batch.total))
                .bold().padding(.vertical,style.rowInset).background(DeskPalette.teal.opacity(0.1))
        } header:{
            columns("المصرف","SWIFT","عدد المنتسبين","المبلغ بالدينار").refundTableHeader()
        }
    }

    private func personColumns(_ name:String,_ detail:String,_ amount:String,commands:[FinanceCommand]=[])->some View {
        HStack(spacing:12){
            VStack(alignment:.leading,spacing:3){
                Text(name)
                if !detail.isEmpty {Text(detail).font(.callout).foregroundStyle(.secondary)}
            }.textSelection(.enabled).frame(maxWidth:.infinity,alignment:.leading)
            Text(amount).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7).frame(width:145,alignment:.trailing)
            HStack{
                if commands.isEmpty {Text("الإجراءات")}
                ForEach(commands,id:\.op){cmd in
                    Button(cmd.title,role:cmd.mode=="delete" ? .destructive:nil){perform(cmd,name)}
                }
            }.frame(width:action("refundFind")==nil ? 100:180,alignment:.trailing)
        }.padding(.horizontal,12)
    }

    @ViewBuilder private var people:some View {
        let term=PayrollSnapshot.key(search)
        let matches=rows("refundEdit").filter{term.isEmpty || PayrollSnapshot.key($0.title+" "+$0.detail).contains(term)}
        Section{
            if matches.isEmpty {Text("لا توجد نتائج مطابقة").foregroundStyle(.secondary).padding()}
            ForEach(matches.indices,id:\.self){i in
                let row=matches[i]
                personColumns(row.title,row.detail,style.display(row.value),commands:row.commands)
                    .padding(.vertical,style.rowInset)
                Divider()
            }
        }header:{
            VStack(spacing:0){
                HStack{
                    Text("المنتسبون").font(.headline)
                    Text("\(matches.count) من \(batch.count)").foregroundStyle(.secondary)
                    Spacer()
                    TextField("بحث بالاسم أو الحساب",text:$search).textFieldStyle(.roundedBorder).frame(width:245)
                }.padding(12)
                if !term.isEmpty {Text("البحث يصفّي الأسماء هنا فقط. يشمل الكشف كامل الدفعة.").font(.caption).foregroundStyle(.secondary).padding(.bottom,6)}
                personColumns("اسم المنتسب والحساب","","المبلغ بالدينار").refundTableHeader()
            }.background(DeskPalette.card)
        }
    }

    @ViewBuilder private var files:some View {
        if let bundle=action("refundBundle"){
            HStack{
                Text("ملفات الدفعة").font(.headline)
                Spacer()
                Button{perform(bundle,"")}label:{Label(bundle.title,systemImage:"square.and.arrow.down")}
                    .deskButtons(primary:true).help("حفظ الكتب والكشف وملفات CSV في ملف ZIP")
            }.padding(12)
            documents("refundLetter",letter:true)
            documents("refundCsv",letter:false)
        }
    }

    private func fileColumns(_ name:String,_ detail:String,_ amount:String,_ action:String,icon:String?=nil)->some View {
        HStack(spacing:12){
            VStack(alignment:.leading){
                Text(name)
                if !detail.isEmpty {Text(detail).font(.caption.monospaced()).foregroundStyle(.secondary)}
            }.frame(maxWidth:.infinity,alignment:.leading)
            Text(amount).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7).frame(width:155,alignment:.trailing)
            Group{
                if let icon {Label(action,systemImage:icon).foregroundStyle(DeskPalette.teal)}
                else {Text(action)}
            }.frame(width:155,alignment:.trailing)
        }.padding(.horizontal,12)
    }

    @ViewBuilder private func documents(_ op:String,letter:Bool)->some View {
        let items=rows(op)
        Section {
            ForEach(items.indices,id:\.self){i in
                let row=items[i]
                if let command=row.commands.first{
                    Button{perform(command,row.title)}label:{
                        fileColumns(row.title,row.detail,style.display(row.value),letter ? "معاينة وطباعة":"حفظ CSV",
                                    icon:letter ? "printer":"arrow.down.circle")
                            .padding(.vertical,style.rowInset).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                    Divider()
                }
            }
        }header:{
            fileColumns(letter ? "الكتب":"ملفات المصارف CSV","","المبلغ بالدينار","الإجراء").refundTableHeader()
        }
    }
}

private extension View {
    func refundTableHeader()->some View {
        font(.headline).padding(.vertical,9).background(.quaternary.opacity(0.55))
            .background(.regularMaterial).overlay(alignment:.bottom){Divider()}
    }
}

struct RefundRosterPreview: View {
    let original: PersonDocument
    let call: FinanceCall
    @State private var alternate: PersonDocument?
    @State private var workplace = false
    @State private var failure: String?

    var body: some View {
        let item = workplace ? alternate ?? original : original
        PersonPreview(item:item, refundWorkplace:$workplace)
            .id(item.id)
            .disabled(workplace && alternate == nil)
            .overlay { if workplace && alternate == nil { ProgressView() } }
            .task(id:workplace) {
                guard workplace, alternate == nil else { return }
                do {
                    var request = call
                    request.fields["workplace"] = "1"
                    let run = request
                    let result = try await letterTask { try run.run() }
                    try Task.checkCancellation()
                    guard let data = result.data, let excel = result.excel else { throw StoreProblem.damaged }
                    alternate = PersonDocument(title:original.title,data:data,png:nil,excel:excel)
                } catch {
                    guard !Task.isCancelled else { return }
                    workplace = false
                    failure = error.localizedDescription
                }
            }
            .alert("تعذّر عرض محل العمل",isPresented:Binding(get:{failure != nil},set:{if !$0 {failure=nil}})) {
                Button("حسناً") {}
            } message: { Text(failure ?? "") }
    }
}
