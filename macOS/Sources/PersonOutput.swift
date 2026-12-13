import SwiftUI
import PDFKit
import UniformTypeIdentifiers

struct SalaryTicket:View {
    let name:String
    let salary:PersonFile.Salary
    private let green = Color(red:0.067,green:0.275,blue:0.204)
    private var payment:String {
        let value = salary.slip.info.first { $0.title == "طريقة الدفع" }?.value ?? ""
        if ["بطاق","كارت","ماستر"].contains(where:value.contains) { return "بطاقة" }
        if ["كاش","نقد"].contains(where:value.contains) { return "كاش" }
        return value.isEmpty ? "غير محدد" : value
    }
    private let secondary=Color(red:0.349,green:0.4,blue:0.373)
    private var rule:some View {Color(red:0.851,green:0.89,blue:0.871).frame(height:1)}
    private func detail(_ label:String,_ value:String)->some View {
        HStack(alignment:.top) {
            Text(label).foregroundStyle(secondary).fixedSize()
            Spacer(minLength:12)
            Text(value).multilineTextAlignment(.trailing)
        }.padding(.top,7)
    }
    var body:some View {
        VStack(spacing:0) {
            VStack(alignment:.leading,spacing:0) {
                Text(salary.month)
                Color(red:0.302,green:0.455,blue:0.404).frame(height:1).padding(.vertical,12)
                Text("صافي الراتب")
                Text(DeskLine.money(salary.slip.net)).font(.system(size:37,weight:.bold)).lineLimit(1).minimumScaleFactor(0.45)
            }.padding(.horizontal,22).padding(.vertical,18).foregroundStyle(.white).background(green)
            VStack(alignment:.leading,spacing:0) {
                Text(name).font(.system(size:22,weight:.bold))
                if !salary.rank.isEmpty {detail("الرتبة",salary.rank)}
                if !salary.workplace.isEmpty {detail("محل العمل",salary.workplace)}
                detail("نوع الدفع",payment)
                rule.padding(.top,18).padding(.bottom,14)
                Text("الاستقطاعات").font(.system(size:17,weight:.bold)).padding(.bottom,8)
                if salary.active.isEmpty { Text("لا توجد استقطاعات لهذا الشهر").foregroundStyle(secondary) }
                else {
                    HStack {Text("جهة الاستقطاع");Spacer();Text("المبلغ")}
                        .font(.system(size:12)).foregroundStyle(secondary).padding(.vertical,6)
                    ForEach(salary.active.indices,id:\.self) { i in
                        let item = salary.active[i]
                        rule
                        HStack(alignment:.top) {
                            VStack(alignment:.leading,spacing:3) {
                                Text(item.title.isEmpty ? "—":item.title)
                                if !item.note.isEmpty { Text(item.note).font(.system(size:12)).foregroundStyle(secondary) }
                            }
                            Spacer()
                            Text(DeskLine.money(item.amount)).bold().fixedSize()
                        }.padding(.vertical,9)
                    }
                    rule
                    HStack {
                        Text("مجموع الاستقطاعات")
                        Spacer()
                        Text(DeskLine.money(salary.active.reduce(Decimal.zero){$0+($1.amount ?? 0)}))
                    }.bold().foregroundStyle(green).padding(.top,12)
                }
            }.padding(.horizontal,22).padding(.vertical,18).foregroundStyle(Color(red:0.102,green:0.169,blue:0.149))
        }.font(.system(size:15)).frame(width:390).fixedSize(horizontal:false,vertical:true).background(.white)
        .environment(\.colorScheme,.light).environment(\.layoutDirection,.rightToLeft)
    }
    @MainActor func render(png:Bool) throws -> Data {
        let renderer = ImageRenderer(content:self)
        renderer.scale = 3
        let height = NSHostingController(rootView:self).view.fittingSize.height
        guard height > 0,height < 10920 else { throw StoreProblem("القسيمة تتجاوز طول الصفحة. راجع عدد القيود.") }
        if png {
            guard let image = renderer.cgImage,let data = NSBitmapImageRep(cgImage:image).representation(using:.png,properties:[:]) else { throw StoreProblem("تعذّر إنشاء الصورة.") }
            return data
        }
        let buffer = NSMutableData()
        renderer.render { size,draw in
            var box = CGRect(origin:.zero,size:size)
            guard let consumer = CGDataConsumer(data:buffer), let context = CGContext(consumer:consumer,mediaBox:&box,nil) else { return }
            context.beginPDFPage(nil);draw(context);context.endPDFPage();context.closePDF()
        }
        guard buffer.length>0 else { throw StoreProblem("تعذّر إنشاء القسيمة.") }
        return buffer as Data
    }
}

struct PersonDocument:Identifiable {
    let id = UUID()
    let title:String
    let data:Data
    let png:Data?
    var excel:Data?=nil
    var offersFixedCopy=false
    var excelRequest:WindowsReport?=nil
}
struct DocumentPrintButton:View {
    let document:PDFDocument?
    var compact=false
    @State private var failed=false
    static func operation(_ document:PDFDocument,info:NSPrintInfo)->NSPrintOperation? {
        guard document.pageCount>0,document.allowsPrinting else{return nil}
        return document.printOperation(for:info,scalingMode:.pageScaleToFit,autoRotate:true)
    }
    var body:some View {
        Button {
            guard let document,let info=NSPrintInfo.shared.copy() as? NSPrintInfo,
                  let operation=Self.operation(document,info:info) else {failed=true;return}
            operation.showsPrintPanel=true
            operation.showsProgressPanel=true
            operation.run()
        } label:{
            if compact { Image(systemName:"printer") }
            else { Label("طباعة",systemImage:"printer").fixedSize() }
        }
        .accessibilityLabel("طباعة").help("طباعة ⌘P")
        .keyboardShortcut("p",modifiers:.command)
        .disabled(document == nil || document?.pageCount == 0)
        .alert("تعذّر تجهيز الطباعة",isPresented:$failed) {
            Button("حسناً",role:.cancel){}
        } message:{
            Text(document?.allowsPrinting == false ? "هذا المستند لا يسمح بالطباعة." : "أعد فتح المعاينة ثم حاول مرة أخرى.")
        }
    }
}

struct PersonPreview:View {
    let item:PersonDocument
    var editTemplate:(()->Void)?
    var closeLetter:(()->Void)?
    var editTitle="تعديل القالب"
    var layoutOnly=false
    private var fileTitle:String {
        let clean=item.title.components(separatedBy:CharacterSet(charactersIn:"/:").union(.controlCharacters)).joined(separator:"-")
        return clean.isEmpty ? "كتاب":String(clean.prefix(72))
    }
    @Environment(\.dismiss) private var dismiss
    @LocalState private var failure = false
    @LocalState private var exporting=false
    @LocalState private var fixedJob:Task<Void,Never>?
    @LocalState private var shareURL:URL?
    @LocalState private var preparedID:UUID?
    @LocalState private var document:PDFDocument?
    @LocalState private var temporary:TemporaryBackup?
    var body:some View {
        VStack {
            HStack {
                Text(item.title).font(.headline).lineLimit(1).help(item.title)
                Spacer()
                if let png = item.png {
                    Button("حفظ صورة") { save(png,.png) }
                    if let image = NSImage(data:png) {
                        Button{
                            NSPasteboard.general.clearContents()
                            if !NSPasteboard.general.writeObjects([image]){failure=true}
                        }label:{Image(systemName:"doc.on.doc")}.help("نسخ الصورة").accessibilityLabel("نسخ الصورة")
                        ShareLink(item:Image(nsImage:image),preview:SharePreview(item.title,image:Image(nsImage:image))) { Image(systemName:"photo.on.rectangle") }.help("مشاركة الصورة")
                    }
                }
                if let excel=item.excel,let type=UTType(filenameExtension:"xlsx") {
                    Button("حفظ Excel"){save(excel,type)}
                } else if let request=item.excelRequest,let type=UTType(filenameExtension:"xlsx") {
                    Button(exporting ? "جارٍ تجهيز Excel…":"حفظ Excel"){
                        exporting=true
                        Task {
                            defer {exporting=false}
                            do {
                                let output=try await Task.detached(priority:.userInitiated){try request.load(mode:"excel")}.value
                                guard let bytes=output.excel else {throw StoreProblem.damaged}
                                if exporting {save(bytes,type)}
                            } catch {failure=true}
                        }
                    }.disabled(exporting).onDisappear{exporting=false}
                }
                if item.offersFixedCopy{
                    Menu{
                        Button("حفظ PDF عالي الجودة"){save(item.data,.pdf)}
                        Button("حفظ نسخة ثابتة للتوافق…"){saveFixedCopy()}
                    }label:{Text(fixedJob == nil ? "حفظ PDF":"جارٍ التجهيز…")}
                    primaryAction:{save(item.data,.pdf)}
                    .fixedSize().disabled(fixedJob != nil)
                    .help("يحفظ الملف الأصلي بنص قابل للتحديد. النسخة الثابتة متاحة للقارئات التي تواجه صعوبة في عرض العربية.")
                    .onDisappear{fixedJob?.cancel();fixedJob=nil}
                }else{
                    Button("حفظ PDF") { save(item.data,.pdf) }.disabled(document == nil)
                }
                if let shareURL { ShareLink(item:shareURL) { Image(systemName:"square.and.arrow.up") }.help("مشاركة PDF") }
                DocumentPrintButton(document:document)
                if let editTemplate {
                    Button(editTitle,action:editTemplate)
                    Button {if let closeLetter {closeLetter()} else {dismiss()}} label:{Image(systemName:"xmark")}
                        .help("إغلاق المعاينة").accessibilityLabel("إغلاق المعاينة").keyboardShortcut(.cancelAction)
                } else {
                    Button("إغلاق") { dismiss() }.keyboardShortcut(.cancelAction)
                }
            }.padding(12)
            if layoutOnly {
                Label("معاينة للتنسيق فقط. تُملأ مبالغ التحويل وحقوله عند الإصدار.",systemImage:"info.circle")
                    .font(.callout).foregroundStyle(.secondary)
            }
            if preparedID != item.id {ProgressView()}
            else if let document {
                DocumentView(document:document)
                    .padding(.horizontal,8).padding(.top,6)
            }
            else { ContentUnavailableView("تعذّرت قراءة الكشف",systemImage:"doc.badge.ellipsis") }
        }.frame(width:min(790,(NSScreen.main?.visibleFrame.width ?? 960)*0.9),height:min(750,(NSScreen.main?.visibleFrame.height ?? 800)*0.8))
        .task(id:item.id) {
            document=PDFDocument(data:item.data)
            preparedID=item.id
            shareURL=nil
            temporary=nil
            guard document != nil,let copy = try? TemporaryBackup() else { return }
            let url = copy.url.deletingLastPathComponent().appendingPathComponent(fileTitle+".pdf")
            do {
                let bytes=item.data
                let writer=Task.detached(priority:.utility) { [copy] in
                    defer {withExtendedLifetime(copy) {}}
                    try Task.checkCancellation()
                    try bytes.write(to:url,options:.atomic)
                }
                try await withTaskCancellationHandler {try await writer.value} onCancel:{writer.cancel()}
                try Task.checkCancellation()
                temporary=copy;shareURL=url
            } catch {if !Task.isCancelled {failure=true}}
        }.alert("تعذّر حفظ الملف",isPresented:$failure) { Button("موافق") {} }
    }
    private func saveFixedCopy(){
        let source=item.data
        fixedJob=Task { @MainActor in
            defer{fixedJob=nil}
            let worker=Task.detached(priority:.userInitiated){try PrintCopy.make(source,fixed:true)}
            do{
                let data=try await withTaskCancellationHandler{try await worker.value}onCancel:{worker.cancel()}
                if !Task.isCancelled{save(data,.pdf,suffix:" ثابت")}
            }catch{if !Task.isCancelled{failure=true}}
        }
    }
    private func save(_ data:Data,_ type:UTType,suffix:String="") {
        let panel=NSSavePanel()
        panel.allowedContentTypes=[type]
        panel.nameFieldStringValue=fileTitle+suffix+"."+(type.preferredFilenameExtension ?? "pdf")
        guard panel.runModal() == .OK,let url=panel.url else { return }
        do { try data.write(to:url,options:.atomic) } catch { failure=true }
    }
}
