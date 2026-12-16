import SwiftUI
import PDFKit
import ImageIO
import UniformTypeIdentifiers

struct BookSheet:Identifiable {
    let id=UUID()
    let source:PDFDocument,page:PDFPage
    static func decode(_ data:Data)throws->[Self] {
        guard data.count<=60_000_000 else{throw ArchiveFailure("حجم الملف يتجاوز ٦٠ ميغابايت")}
        let pdf:PDFDocument
        if !data.starts(with:Data("%PDF-".utf8)),let images=CGImageSourceCreateWithData(data as CFData,nil),CGImageSourceGetType(images) != UTType.pdf.identifier as CFString {
            pdf=PDFDocument()
            let settings=[kCGImageSourceCreateThumbnailFromImageAlways:true,kCGImageSourceCreateThumbnailWithTransform:true,kCGImageSourceThumbnailMaxPixelSize:3508] as CFDictionary
            for i in 0..<CGImageSourceGetCount(images) {
                guard let cg=CGImageSourceCreateThumbnailAtIndex(images,i,settings),let page=PDFPage(image:NSImage(cgImage:cg,size:.zero)) else{throw ArchiveFailure("تعذّرت قراءة الصورة")}
                pdf.insert(page,at:pdf.pageCount)
            }
        }else if let loaded=PDFDocument(data:data),!loaded.isLocked{pdf=loaded}
        else{throw ArchiveFailure("اختر صورة أو ملف PDF صالحاً وغير مقفل")}
        guard pdf.pageCount>0 else{throw ArchiveFailure("الملف بلا صفحات")}
        return try (0..<pdf.pageCount).map{i in
            guard let page=pdf.page(at:i) else{throw BackupError.notBackup}
            return Self(source:pdf,page:page)
        }
    }
    static func encode(_ sheets:[Self])throws->Data {
        let pdf=PDFDocument()
        for item in sheets {
            guard let copy=item.page.copy() as? PDFPage else{throw BackupError.notBackup}
            pdf.insert(copy,at:pdf.pageCount)
        }
        guard let data=pdf.dataRepresentation(),data.count<=60_000_000 else{throw ArchiveFailure("تعذّر إنشاء كتاب ضمن حد ٦٠ ميغابايت")}
        return data
    }
}

struct ArchiveEditor:View {
    let revision:LocalRevision,book:ArchivedDocument?,initialMonth:String,months:[String],agencies:[String],store:PayrollStore
    let saved:(LocalSession,String)->Void
    @Environment(\.dismiss) private var dismiss
    @LocalState private var title=""
    @LocalState private var number=""
    @LocalState private var entity=""
    @LocalState private var month=""
    @LocalState private var message=""
    @LocalState private var sheets=[BookSheet]()
    @LocalState private var current=0
    @LocalState private var rotation=0
    @LocalState private var changed=false
    @LocalState private var loading=true
    @LocalState private var scanning=false
    @LocalState private var discard=false
    @LocalState private var remove=false
    @LocalState private var original:Data?
    @LocalState private var validMonths=[String]()
    private var dirty:Bool{changed || title != (book?.title ?? "") || number != (book?.number ?? "") || entity != (book?.entity ?? "") || month != (book?.month ?? initialMonth)}
    var body:some View {
        VStack(spacing:12){
            HStack{
                Text(book==nil ? "إضافة كتاب":"تعديل الكتاب").font(.title2.bold())
                Spacer()
                Button("إلغاء"){if dirty{discard=true}else{dismiss()}}.keyboardShortcut(.cancelAction)
                Button("حفظ الكتاب"){save()}.deskButtons(primary:true).keyboardShortcut(.defaultAction)
                    .disabled(sheets.isEmpty || title.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty || month.isEmpty || !dirty)
            }
            Divider()
            HStack(alignment:.top,spacing:16){
                VStack(alignment:.leading,spacing:10){
                    Text("بيانات الكتاب").font(.headline)
                    TextField("عنوان الكتاب",text:$title,axis:.vertical).lineLimit(1...3)
                    TextField("العدد",text:$number)
                    HStack {
                        TextField("الجهة",text:$entity)
                        Menu(""){ForEach(agencies,id:\.self){ item in Button(item){entity=item}}}.frame(width:26).disabled(agencies.isEmpty)
                    }
                    DeskChoice("الشهر", showTitle: false, selection:$month){ForEach(validMonths,id:\.self){Text($0).tag($0)}}.labelsHidden()
                    Divider()
                    Button{pick()}label:{Label("إضافة صور أو PDF",systemImage:"doc.badge.plus")}
                    Button{scanning=true}label:{Label("مسح ضوئي",systemImage:"scanner")}
                    Text("اسحب الصفحات لترتيبها أو استخدم الأسهم.").font(.callout).foregroundStyle(.secondary)
                    Spacer()
                    if !message.isEmpty{Text(message).foregroundStyle(.red).textSelection(.enabled)}
                }.frame(width:220)
                VStack{
                    if sheets.indices.contains(current) {
                        let item=sheets[current]
                        ArchiveViewer(document:item.source,page:item.source.index(for:item.page)).id(rotation)
                        HStack{
                            Button{move(current,current-1)}label:{Image(systemName:"arrow.backward")}.disabled(current==0).help("تقديم الصفحة")
                            Button{move(current,current+1)}label:{Image(systemName:"arrow.forward")}.disabled(current+1==sheets.count).help("تأخير الصفحة")
                            Text("\(current+1) / \(sheets.count)")
                            Spacer()
                            Button{rotate(-90)}label:{Image(systemName:"rotate.left")}.help("تدوير لليسار").accessibilityLabel("تدوير لليسار")
                            Button{rotate(90)}label:{Image(systemName:"rotate.right")}.help("تدوير لليمين").accessibilityLabel("تدوير لليمين")
                            Button(role:.destructive){remove=true}label:{Image(systemName:"trash")}.disabled(sheets.count<=1).help("حذف الصفحة").accessibilityLabel("حذف الصفحة")
                        }
                    }else{ContentUnavailableView("أضف صفحات الكتاب",systemImage:"doc.on.doc",description:Text("اختر ملفات أو استخدم الماسح الضوئي"))}
                }.frame(maxWidth:.infinity,maxHeight:.infinity)
            }
            thumbnails
        }.padding(18).frame(minWidth:740,idealWidth:865,minHeight:535,idealHeight:655)
        .disabled(loading).overlay{if loading{ProgressView()}}
        .task{await setup()}.interactiveDismissDisabled(dirty || loading)
        .confirmationDialog("ترك التعديلات دون حفظ؟",isPresented:$discard,titleVisibility:.visible){Button("تجاهل",role:.destructive){dismiss()}}
        .confirmationDialog("حذف الصفحة المحددة؟",isPresented:$remove,titleVisibility:.visible){
            Button("حذف الصفحة",role:.destructive){sheets.remove(at:current);current=min(current,sheets.count-1);modified()}
        }
        .sheet(isPresented:$scanning){
            VStack{
                ArchiveScanner(receive:{ data in
                    do{try append([data]);message=""}catch{message=error.localizedDescription}
                },failure:{message=$0})
                HStack{Text(message).foregroundStyle(.red);Spacer();Text("\(sheets.count) صفحة");Button("تم"){scanning=false}}
            }.padding().frame(width:845,height:560)
        }
    }
    private var thumbnails:some View {
        ScrollViewReader{ proxy in
            ScrollView(.horizontal){
                LazyHStack{
                    ForEach(Array(sheets.enumerated()),id:\.element.id){i,item in
                        VStack(spacing:2){
                            Image(nsImage:item.page.thumbnail(of:CGSize(width:72,height:80),for:.cropBox)).resizable().scaledToFit().frame(width:60,height:68)
                            Text("\(i+1)").font(.caption)
                        }.padding(4).background(current==i ? DeskPalette.accent.opacity(0.25):Color.clear,in:RoundedRectangle(cornerRadius:7))
                        .id(item.id).onTapGesture{current=i}.draggable(item.id.uuidString)
                        .dropDestination(for:String.self){ids,_ in
                            guard let from=sheets.firstIndex(where:{$0.id.uuidString==ids.first}) else{return false}
                            move(from,i);return true
                        }
                    }
                }
            }.frame(height:105).onChange(of:current){_,value in if sheets.indices.contains(value){proxy.scrollTo(sheets[value].id)}}
        }
    }
    @MainActor private func setup()async{
        defer{loading=false}
        title=book?.title ?? "";number=book?.number ?? "";entity=book?.entity ?? ""
        let url=store.archive(revision.id)
        do{
            let available=try await letterTask{try ArchiveIndex(url).months()}
            validMonths=months.filter{available.contains($0)}
            if let book,!validMonths.contains(book.month){validMonths.insert(book.month,at:0)}
            month=book?.month ?? (validMonths.contains(initialMonth) ? initialMonth:validMonths.first ?? "")
            if let book {
                let bytes=try await letterTask{try DeskPDF.file(url,book.path,nil).read()}
                sheets=try BookSheet.decode(bytes)
            }
            if validMonths.isEmpty{message="أضف شهر عمل أولاً"}
        }catch{message=error.localizedDescription}
    }
    private func modified(){changed=true;original=nil;rotation+=1}
    private func move(_ from:Int,_ to:Int){
        guard sheets.indices.contains(from),sheets.indices.contains(to),from != to else{return}
        let item=sheets.remove(at:from);sheets.insert(item,at:to);current=to;modified()
    }
    private func rotate(_ angle:Int){
        let page=sheets[current].page
        page.rotation=(page.rotation+angle+360)%360
        modified()
    }
    private func append(_ files:[Data])throws{
        let items=try files.flatMap{try BookSheet.decode($0)}
        let start=sheets.count
        sheets+=items;current=start;modified()
        if start==0,files.count==1,let bytes=files.first,bytes.starts(with:Data("%PDF-".utf8)){original=bytes}
    }
    private func pick(){
        let panel=NSOpenPanel()
        panel.allowedContentTypes=[.pdf,.jpeg,.png,.tiff,.heic]
        panel.allowsMultipleSelection=true
        guard panel.runModal() == .OK else{return}
        do{
            var size=0
            let files=try panel.urls.map{ url in
                let access=url.startAccessingSecurityScopedResource()
                defer{if access{url.stopAccessingSecurityScopedResource()}}
                let info=try url.resourceValues(forKeys:[.fileSizeKey,.isRegularFileKey])
                guard info.isRegularFile==true,let count=info.fileSize,count<=60_000_000-size else{throw ArchiveFailure("اختر ملفات بحجم إجمالي حتى ٦٠ ميغابايت")}
                size+=count
                return try Data(contentsOf:url)
            }
            try append(files)
            if title.isEmpty{title=panel.urls.first?.deletingPathExtension().lastPathComponent ?? ""}
            message=""
        }catch{message=error.localizedDescription}
    }
    private func save(){
        loading=true
        Task{
            defer{loading=false}
            do{
                let data:Data? = changed ? try (original ?? BookSheet.encode(sheets)):nil
                let job=ArchiveWrite(revision:revision,action:book==nil ? "create":"edit",id:book?.id ?? UUID(),title:title,month:month,entity:entity,number:number,data:data)
                let database=store
                let session=try await letterTask{try job.run(store:database)}
                dismiss();saved(session,month)
            }catch{message=error.localizedDescription}
        }
    }
}
