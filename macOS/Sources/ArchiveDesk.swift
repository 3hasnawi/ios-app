import SwiftUI
import PDFKit
import UniformTypeIdentifiers

@MainActor final class ArchiveCatalog:ObservableObject {
    @Published var books=[ArchivedDocument]()
    @Published var pages=[UUID:[Int:ArchiveText]]()
    @Published var done=0
    @Published var total=0
    @Published var failed=0
    @Published var busy=true
    @Published var arabic=true
    @Published var error=""
    private var completed:UUID?
    private var operation=UUID()
    func load(_ url:URL,revision:UUID)async {
        guard completed != revision else{return}
        completed=nil
        let ticket=UUID()
        operation=ticket
        busy=true;done=0;failed=0;total=0;pages=[:];error=""
        let worker=Task.detached(priority:.utility){ [self] in
            do {
                let archive=try ArchiveIndex(url)
                let books=Array(archive.books.reversed())
                try Task.checkCancellation()
                await MainActor.run{guard self.operation==ticket else{return};self.books=books;self.total=books.reduce(0){$0+$1.pages}}
                let ocr=ArchiveOCR(revision:revision)
                await MainActor.run{guard self.operation==ticket else{return};self.arabic=ocr.languages.contains{$0.hasPrefix("ar-")}}
                ocr.prune(books)
                var pending=[ArchivedDocument]()
                var batch=[UUID:[Int:ArchiveText]]()
                func publish(_ updates:[UUID:[Int:ArchiveText]])async{
                    guard !updates.isEmpty else{return}
                    let added=updates.values.reduce(0){$0+$1.count}
                    await MainActor.run{
                        guard self.operation==ticket else{return}
                        self.pages.merge(updates){_,new in new}
                        self.done+=added
                    }
                }
                for book in books {
                    try Task.checkCancellation()
                    if let cached=try? ocr.cached(book,archive.read(book)){
                        let rows=Dictionary(uniqueKeysWithValues:cached.enumerated().map{($0.offset,ArchiveText($0.element))})
                        batch[book.id]=rows
                        if batch.count>=64{await publish(batch);batch.removeAll(keepingCapacity:true)}
                    }else{pending.append(book)}
                }
                await publish(batch)
                for book in pending {
                    try Task.checkCancellation()
                    do {
                        let count=try await ocr.extract(book,archive.read(book)){ i,text in
                            let row=ArchiveText(text)
                            await MainActor.run{guard self.operation==ticket else{return};self.pages[book.id,default:[:]][i]=row;self.done+=1}
                        }
                        await MainActor.run{guard self.operation==ticket else{return};self.failed+=count}
                    }catch is CancellationError{throw CancellationError()}
                    catch{await MainActor.run{guard self.operation==ticket else{return};self.failed+=book.pages;self.done+=book.pages}}
                }
            }catch is CancellationError{return}
            catch{await MainActor.run{guard self.operation==ticket else{return};self.error=error.localizedDescription}}
            await MainActor.run{
                guard self.operation==ticket else{return}
                self.busy=false
                if self.failed==0 && self.error.isEmpty && self.done==self.total{self.completed=revision}
            }
        }
        await withTaskCancellationHandler(operation:{await worker.value},onCancel:{worker.cancel()})
    }
}

struct ArchiveViewer:NSViewRepresentable {
    let document:PDFDocument,page:Int
    func makeNSView(context:Context)->PDFView {
        let view=PDFView()
        view.displayMode = .singlePage
        view.autoScales=true
        return view
    }
    static func dismantleNSView(_ view:PDFView,coordinator:()) {
        view.document=nil
    }
    func updateNSView(_ view:PDFView,context:Context){
        if view.document !== document{view.document=document}
        if let target=document.page(at:page),view.currentPage !== target{view.go(to:target)}
    }
}

struct ArchiveDesk:View {
    private var style=DeskTableStyle()
    let revision:LocalRevision,month:String,months:[String],query:String
    var store:PayrollStore = .standard
    let saved:(LocalSession,String)->Void
    @ObservedObject var catalog:ArchiveCatalog
    init(revision:LocalRevision,month:String,months:[String],query:String,store:PayrollStore = .standard,catalog:ArchiveCatalog?=nil,saved:@escaping(LocalSession,String)->Void){
        self.revision=revision;self.month=month;self.months=months;self.query=query
        self.store=store;self.catalog=catalog ?? ArchiveCatalog();self.saved=saved
    }
    @LocalState private var period=""
    @LocalState private var agency=""
    @LocalState private var message=""
    @LocalState private var selected:ArchiveResult.ID?
    @LocalState private var hits=[ArchiveResult]()
    @LocalState private var lastQuery=""
    @LocalState private var document:PDFDocument?
    @LocalState private var page=0
    @LocalState private var attempt=0
    @LocalState private var editing=false
    @LocalState private var adding=false
    @LocalState private var confirm=false
    @LocalState private var saving=false
    private var url:URL{store.archive(revision.id)}
    private var hit:ArchiveHit?{hits.first{$0.id==selected}?.hit}
    private var agencies:[String]{Set(catalog.books.compactMap{$0.entity}.filter{!$0.isEmpty}).sorted()}
    private var periods:[String]{Set(catalog.books.map(\.month)).sorted()}
    private var searchID:String{[query,period,agency,query.isEmpty ? "":String(catalog.done),String(catalog.books.count),String(catalog.busy)].joined(separator:"\u{0}")}
    var body:some View {
        VStack(spacing:8){
            HStack {
                Button{adding=true}label:{Label("إضافة كتاب",systemImage:"plus")}.deskButtons(primary:true)
                DeskChoice("الشهر", display: period.isEmpty ? "كل الأشهر" : period, showTitle: false, selection:$period){Text("كل الأشهر").tag("");ForEach(periods,id:\.self){Text($0).tag($0)}}.labelsHidden().frame(maxWidth:165)
                DeskChoice("الجهة", display: agency.isEmpty ? "كل الجهات" : agency, showTitle: false, selection:$agency){Text("كل الجهات").tag("");ForEach(agencies,id:\.self){Text($0).tag($0)}}.labelsHidden().frame(maxWidth:175)
                Spacer()
                Text(query.isEmpty ? "\(hits.count) من \(catalog.books.count)":"النتائج · \(hits.count)").monospacedDigit().foregroundStyle(.secondary)
            }
            HSplitView {
                results.workspaceBounds().frame(minWidth:215,idealWidth:275,maxWidth:370)
                preview.workspaceBounds().frame(minWidth:300,maxWidth:.infinity,maxHeight:.infinity)
            }.workspaceBounds().background(DeskPalette.card,in:RoundedRectangle(cornerRadius:12)).clipShape(RoundedRectangle(cornerRadius:12))
            HStack {
                if catalog.busy {
                    ProgressView(value:Double(catalog.done),total:Double(max(1,catalog.total))).frame(width:110)
                        .environment(\.workDetail,"فهرسة الصور والنصوص\nالمكتمل \(catalog.done) صفحة · المتبقي \(max(0,catalog.total-catalog.done))")
                    Text("فهرسة الصور والنصوص  \(catalog.done) من \(catalog.total)  ·  المتبقي \(catalog.total-catalog.done)")
                }else if !catalog.error.isEmpty{Text(catalog.error)}
                else{Label("بحث محلي في \(catalog.total-catalog.failed) صفحة",systemImage:"text.viewfinder")}
                if !catalog.arabic{Text("قراءة الصور العربية غير متاحة على هذا الجهاز").foregroundStyle(Color.reviewWarning)}
                if catalog.failed>0{Text("تعذّرت قراءة \(catalog.failed) صفحة")}
                Spacer()
                if !catalog.busy && (catalog.failed>0 || !catalog.error.isEmpty){Button("إعادة المحاولة"){attempt+=1}}
            }.font(.callout).foregroundStyle(.secondary)
        }.padding(14)
        .task(id:attempt){await catalog.load(url,revision:revision.id)}
        .task(id:searchID){await search()}
        .task(id:selected?.book){await openBook()}
        .onChange(of:selected){_,new in page=new?.page ?? 0}
        .sheet(isPresented:$adding){editor(nil)}
        .sheet(isPresented:$editing){if let book=hit?.book{editor(book)}}
        .confirmationDialog("حذف الكتاب وجميع صفحاته من الأرشيف؟",isPresented:$confirm,titleVisibility:.visible){
            Button("حذف الكتاب",role:.destructive){if let book=hit?.book{remove(book)}}
        }message:{Text(hit?.book.title ?? "")}
        .disabled(saving).overlay{if saving{ProgressView("جارٍ الحفظ").padding().background(.regularMaterial,in:RoundedRectangle(cornerRadius:12))}}
        .alert("الأرشيف",isPresented:Binding(get:{!message.isEmpty},set:{if !$0{message=""}})){Button("حسناً"){} }message:{Text(message)}
    }
    private func editor(_ book:ArchivedDocument?)->some View {
        ArchiveEditor(revision:revision,book:book,initialMonth:period.isEmpty ? month:period,months:months,agencies:agencies,store:store,saved:saved)
    }
    private var results:some View {
        List(hits,selection:$selected){ item in
            VStack(alignment:.leading,spacing:5){
                Text(item.hit.book.title).font(style.font.weight(.semibold)).lineLimit(2).help(item.hit.book.title)
                Text([item.hit.book.number,item.hit.book.entity].compactMap{$0}.filter{!$0.isEmpty}.joined(separator:" · ")).lineLimit(1)
                Text("\(item.hit.book.month)  ·  \(item.hit.book.pages) ص").foregroundStyle(.secondary)
                if let first=item.page {
                    Label("ص \(first+1)  ·  \(item.snippet ?? query)",systemImage:"text.magnifyingglass").lineLimit(2).font(.callout)
                }
            }.padding(.vertical,style.rowInset).deskRowSeparator().tag(item.id)
        }.listStyle(.inset).scrollContentBackground(.hidden).background(DeskPalette.card)
        .overlay{if hits.isEmpty{Text(catalog.busy ? "جارٍ البحث…" : "لا توجد كتب مطابقة").foregroundStyle(.secondary)}}
    }
    @ViewBuilder private var preview:some View {
        if let hit {
            VStack(spacing:8){
                HStack{
                    Text(hit.book.title).font(.headline).lineLimit(1).help(hit.book.title)
                    Spacer()
                    Button{editing=true}label:{Label("تعديل",systemImage:"pencil")}
                    Button{export(hit.book)}label:{Image(systemName:"square.and.arrow.up")}.help("حفظ PDF")
                    DocumentPrintButton(document:document,compact:true)
                    Button(role:.destructive){confirm=true}label:{Image(systemName:"trash")}.help("حذف الكتاب")
                }.disabled(document==nil)
                if let document {
                    ArchiveViewer(document:document,page:page).workspaceBounds()
                    HStack {
                        Button{page-=1}label:{Image(systemName:"chevron.backward")}.disabled(page==0).help("الصفحة السابقة").accessibilityLabel("الصفحة السابقة")
                        Text("\(page+1) / \(hit.book.pages)").monospacedDigit()
                        Button{page+=1}label:{Image(systemName:"chevron.forward")}.disabled(page+1>=hit.book.pages).help("الصفحة التالية").accessibilityLabel("الصفحة التالية")
                        Spacer()
                        if !hit.matches.isEmpty {
                            Menu("المطابقات (\(hit.matches.count))"){ForEach(hit.matches,id:\.self){ i in Button("صفحة \(i+1)"){selected=ArchiveResult.ID(book:hit.id,page:i);page=i}}}.fixedSize()
                        }
                        if let text=catalog.pages[hit.id]?[page]?.text,!text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty {
                            Button{NSPasteboard.general.clearContents();NSPasteboard.general.setString(text,forType:.string)}label:{Image(systemName:"doc.on.doc")}.help("نسخ النص المستخرج")
                        }
                    }
                }else{Spacer();Text("المعاينة");Spacer()}
            }.padding(10)
        }else{ContentUnavailableView("الأرشيف",systemImage:"doc.text.magnifyingglass",description:Text("ابحث بالعنوان أو الرقم أو بكلمة داخل الصور والكتب"))}
    }
    @MainActor private func search()async {
        let books=catalog.books,pages=catalog.pages,q=query,m=period,a=agency
        if q != lastQuery && !q.isEmpty{try? await Task.sleep(for:.milliseconds(100))}
        guard !Task.isCancelled else{return}
        let work=Task.detached(priority:.userInitiated){ArchiveResult.search(books,pages,q,m,a)}
        let result=await withTaskCancellationHandler{await work.value}onCancel:{work.cancel()}
        guard !Task.isCancelled else{return}
        let previous=selected
        hits=result
        if !result.contains(where:{$0.id==previous}){
            selected=result.first{$0.id.book==previous?.book}?.id ?? result.first?.id
        }
        if q != lastQuery{page=selected?.page ?? 0}
        lastQuery=q
    }
    @MainActor private func openBook()async{
        document=nil
        guard let book=hit?.book else{return}
        page=selected?.page ?? 0
        let source=DeskPDF.file(url,book.path,nil)
        do{
            let data=try await letterTask{try source.read()}
            guard !Task.isCancelled else{return}
            document=PDFDocument(data:data)
            if document==nil{throw BackupError.notBackup}
        }catch{if !Task.isCancelled{message=error.localizedDescription}}
    }
    private func export(_ book:ArchivedDocument){
        let panel=NSSavePanel()
        panel.allowedContentTypes=[.pdf]
        panel.nameFieldStringValue=book.title.replacingOccurrences(of:"/",with:"-")+".pdf"
        guard panel.runModal() == .OK,let dest=panel.url else{return}
        do{try DeskPDF.file(url,book.path,nil).read().write(to:dest,options:.atomic)}
        catch{message=error.localizedDescription}
    }
    private func remove(_ book:ArchivedDocument){
        saving=true
        let job=ArchiveWrite(revision:revision,action:"delete",id:book.id,title:book.title,month:book.month,entity:"",number:"",data:nil)
        Task{
            defer{saving=false}
            do{let database=store;let session=try await letterTask{try job.run(store:database)};saved(session,month)}
            catch{message=error.localizedDescription}
        }
    }
}
