import SwiftUI
import PDFKit

private struct LetterPreviewPage:View {
    let document:PDFDocument
    @LocalState private var page: NSImage?
    var body:some View {
        Group {
            if let page {
                Image(nsImage:page).resizable().scaledToFit().shadow(radius:3)
            } else {ProgressView()}
        }.onAppear {
            page=document.page(at:0)?.thumbnail(of:NSSize(width:1450,height:2050),for:.mediaBox)
        }
    }
}

private struct LetterPDFView:NSViewRepresentable {
    let document:PDFDocument
    func makeNSView(context:Context)->PDFView{
        let view=PDFView()
        view.displayMode = .singlePageContinuous
        view.displayDirection = .vertical
        view.backgroundColor = .underPageBackgroundColor
        view.document=document
        view.autoScales=true
        return view
    }
    func updateNSView(_ view:PDFView,context:Context){
        guard view.document !== document else{return}
        let index=view.currentPage.flatMap{view.document?.index(for:$0)} ?? 0
        let scale=view.autoScales ? nil:view.scaleFactor
        view.document=document
        if let scale {view.scaleFactor=scale}else{view.autoScales=true}
        if index>0,let target=document.page(at:min(index,document.pageCount-1)){view.go(to:target)}
    }
}

struct LetterCanvas:View {
    @Binding var draft:LetterDraft
    let selection:LetterSelection
    let accounts:[LetterLibrary.Account]
    let month:String
    let document:PDFDocument?
    let status:String?
    let busy:Bool
    let saving:Bool
    let canSave:Bool
    let save:()->Void
    let cancel:()->Void
    let expand:()->Void
    var startTab=1
    var body:some View {
        VStack(spacing:0){
            HStack(spacing:12) {
                Image(systemName:"doc.richtext").font(.title2).foregroundStyle(.teal).frame(width:38,height:38).background(.teal.opacity(0.12),in:RoundedRectangle(cornerRadius:10))
                VStack(alignment:.leading,spacing:2) {
                    Text(draft.title.isEmpty ? "قالب الكتاب":draft.title).font(.headline).lineLimit(1)
                    Text((selection.kind=="custom" ? "كتاب مخصص":"قالب أساسي")+"  ·  "+month).font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                Button("إلغاء",action:cancel).keyboardShortcut(.cancelAction)
                Button(action:save){Label(saving ? "جارٍ الحفظ":"حفظ القالب",systemImage:"checkmark")}.buttonStyle(.borderedProminent).keyboardShortcut("s").disabled(!canSave || saving)
            }.controlSize(.large).padding(.horizontal,20).padding(.vertical,14)
            Divider()
            GeometryReader {space in
                HStack(spacing:0) {
                    LetterForm(draft:$draft,kind:selection.kind,accounts:accounts,accountEnabled:selection.accountEnabled,tab:startTab)
                        .frame(width:min(460,max(340,space.size.width*0.43)))
                    Divider()
                    VStack(spacing:12) {
                        HStack{
                            Label(selection.kind=="custom" ? "معاينة الكتاب":"معاينة التنسيق",systemImage:"doc.viewfinder").font(.headline)
                            Spacer()
                            if busy {ProgressView().controlSize(.small)}
                            if selection.kind=="custom" {
                                Button(action:expand){Label("عرض وطباعة",systemImage:"arrow.up.left.and.arrow.down.right")}.disabled(busy || document==nil || status != nil)
                                    .keyboardShortcut("p")
                            }
                        }
                        if let status {
                            ContentUnavailableView("المعاينة غير متاحة",systemImage:"doc.badge.ellipsis",description:Text(status))
                        } else if let document {
                            Group {
                                if document.pageCount==1 {
                                    LetterPreviewPage(document:document).id(ObjectIdentifier(document))
                                } else {LetterPDFView(document:document)}
                            }.frame(maxWidth:.infinity,maxHeight:.infinity).opacity(busy ? 0.5:1)
                            if document.pageCount>1 {
                                Text("عدد الصفحات  "+String(document.pageCount)).font(.caption).foregroundStyle(.secondary)
                            }
                        } else {Spacer();Text("جارٍ إعداد المعاينة…").foregroundStyle(.secondary);Spacer()}
                        if selection.kind != "custom" {
                            Text("معاينة للتنسيق فقط. تُملأ مبالغ التحويل وحقوله عند الإصدار.").font(.callout).foregroundStyle(.secondary)
                        }
                    }.padding(18).frame(maxWidth:.infinity,maxHeight:.infinity).background(Color(nsColor:.underPageBackgroundColor))
                }
            }
            Divider()
            HStack {
                Label(canSave ? "يُحفظ القالب في النسخة المحلية":"وضع التجربة · افتح نسخة محفوظة لتعديلها",systemImage:canSave ? "internaldrive":"eye")
                Spacer()
                if saving {ProgressView().controlSize(.small)}
                else {Text("⌘ S   حفظ").environment(\.layoutDirection,.leftToRight)}
            }.font(.callout).foregroundStyle(.secondary).padding(.horizontal,18).padding(.vertical,10)
        }.background(.regularMaterial).tint(.teal).disabled(saving)
    }
}

struct LetterEditor:View {
    let selection:LetterSelection
    let session:LetterSession
    let accounts:[LetterLibrary.Account]
    let saved:(LocalSession)->Void
    @Environment(\.dismiss) private var dismiss
    @LocalState private var draft:LetterDraft
    @LocalState private var document:PDFDocument?
    @LocalState private var rendered:LetterDraft?
    @LocalState private var data:Data?
    @LocalState private var preview:PersonDocument?
    @LocalState private var status:String?
    @LocalState private var error:String?
    @LocalState private var saving=false
    @LocalState private var discard=false
    @LocalState private var autoOpen:Bool
    init(selection:LetterSelection,session:LetterSession,accounts:[LetterLibrary.Account],showPreview:Bool,saved:@escaping(LocalSession)->Void){
        self.selection=selection;self.session=session;self.accounts=accounts;self.saved=saved
        _draft=State(initialValue:selection.draft)
        _autoOpen=State(initialValue:showPreview)
    }
    private var dirty:Bool {draft != selection.draft}
    var body:some View {
        LetterCanvas(draft:$draft,selection:selection,accounts:accounts,month:session.month,document:document,status:status,
            busy:rendered != draft,saving:saving,canSave:session.revision != nil,
            save:save,cancel:{if dirty {discard=true}else{dismiss()}},expand:expand)
        .frame(width:min(1200,(NSScreen.main?.visibleFrame.width ?? 1150)*0.92),height:min(870,(NSScreen.main?.visibleFrame.height ?? 800)*0.88))
        .environment(\.layoutDirection,.rightToLeft)
        .task(id:draft){await refresh(draft)}
        .interactiveDismissDisabled(dirty || saving)
        .sheet(item:$preview){PersonPreview(item:$0,returnToEdit:true)}
        .alert("تجاهل التعديلات؟",isPresented:$discard){
            Button("متابعة التحرير",role:.cancel){}
            Button("تجاهل التعديلات",role:.destructive){dismiss()}
        }
        .alert("تعذّر حفظ القالب",isPresented:Binding(get:{error != nil},set:{if !$0{error=nil}})){
            Button("موافق"){}
        } message:{Text(error ?? "")}
    }
    private func refresh(_ book:LetterDraft) async {
        status=nil
        do {
            try await Task.sleep(for:.milliseconds(350))
            let pdf=try await letterTask { [session,selection] in try session.preview(book,kind:selection.kind) }
            guard !Task.isCancelled,book==draft else{return}
            guard let doc=PDFDocument(data:pdf),doc.pageCount>0 else{throw StoreProblem("تعذّرت قراءة صفحة المعاينة.")}
            document=doc
            data=pdf;rendered=book
            if autoOpen {autoOpen=false;expand()}
        } catch {
            guard !Task.isCancelled,book==draft else{return}
            status=error.localizedDescription;rendered=book;document=nil;data=nil;autoOpen=false
        }
    }
    private func expand(){
        guard let data,draft==rendered,selection.kind=="custom" else{return}
        let title=String(draft.title.prefix(60)).replacingOccurrences(of:"/",with:"-").replacingOccurrences(of:":",with:"-")
        preview=PersonDocument(title:title,data:data,png:nil)
    }
    private func save(){
        guard !saving else{return}
        saving=true
        let book=draft
        Task { @MainActor in
            do {
                let next=try await letterTask { [session,selection] in try session.commit(book,kind:selection.kind) }
                dismiss()
                saved(next)
            }catch{saving=false;self.error=error.localizedDescription}
        }
    }
}
