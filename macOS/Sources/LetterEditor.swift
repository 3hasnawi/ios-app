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

struct LetterPDFView:NSViewRepresentable {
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
    static func dismantleNSView(_ view:PDFView,coordinator:()) {
        view.document=nil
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
    let assist:()->Void
    let undoStyle:(()->Void)?
    var startTab=1
    var body:some View {
        VStack(spacing:0){
            HStack(spacing:12) {
                Image(systemName:"doc.richtext").font(.title2).foregroundStyle(DeskPalette.teal).frame(width:38,height:38).background(DeskPalette.teal.opacity(0.12),in:RoundedRectangle(cornerRadius:10))
                VStack(alignment:.leading,spacing:2) {
                    Text(draft.title.isEmpty ? "قالب الكتاب":draft.title).font(.headline).lineLimit(1)
                    Text((selection.kind=="custom" ? "مسودة":selection.kind=="refund" ? "كتاب إعادة مبالغ":"قالب أساسي")+"  ·  "+month).font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                if let undoStyle {
                    Button(action:undoStyle){Image(systemName:"arrow.uturn.backward")}
                        .help("تراجع عن تنسيق المساعد").accessibilityLabel("تراجع عن تنسيق المساعد")
                }
                Button(action:assist){Label("تنسيق ذكي",systemImage:"sparkles")}
                    .disabled(busy || draft.body.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
                Button("إلغاء",action:cancel).keyboardShortcut(.cancelAction)
                Button(action:save){Label(saving ? "جارٍ الحفظ":(selection.kind=="custom" ? "حفظ المسودة":"حفظ القالب"),systemImage:"checkmark")}.deskButtons(primary:true).keyboardShortcut("s").disabled(!canSave || saving)
            }.controlSize(.large).padding(.horizontal,20).padding(.vertical,14)
            Divider()
            GeometryReader {space in
                HStack(spacing:0) {
                    LetterForm(draft:$draft,kind:selection.kind,accounts:accounts,accountEnabled:selection.accountEnabled,refundCommittee:selection.refundCommittee,tab:startTab)
                        .frame(width:min(460,max(340,space.size.width*0.43)))
                    Divider()
                    VStack(spacing:12) {
                        HStack{
                            Label(selection.kind=="custom" || selection.kind=="refund" ? "معاينة الكتاب":"معاينة التنسيق",systemImage:"doc.viewfinder").font(.headline)
                            Spacer()
                            if busy {ProgressView().controlSize(.small)}
                            Button(action:expand){Label("عرض وطباعة",systemImage:"arrow.up.left.and.arrow.down.right")}.disabled(busy || document==nil || status != nil)
                                .keyboardShortcut("p")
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
                        if selection.kind != "custom" && selection.kind != "refund" {
                            Text("معاينة للتنسيق فقط. تُملأ مبالغ التحويل وحقوله عند الإصدار.").font(.callout).foregroundStyle(.secondary)
                        }
                    }.padding(18).frame(maxWidth:.infinity,maxHeight:.infinity).background(DeskPalette.paper)
                }
            }
            Divider()
            HStack {
                Label(canSave ? (selection.kind=="custom" ? "تُحفظ المسودة في النسخة المحلية":"يُحفظ القالب في النسخة المحلية"):"وضع التجربة · افتح نسخة محفوظة لتعديلها",systemImage:canSave ? "internaldrive":"eye")
                Spacer()
                if saving {ProgressView().controlSize(.small)}
                else {Text("⌘ S   حفظ").environment(\.layoutDirection,.leftToRight)}
            }.font(.callout).foregroundStyle(.secondary).padding(.horizontal,18).padding(.vertical,10)
        }.background(.regularMaterial).tint(DeskPalette.teal).disabled(saving)
    }
}

struct LetterEditor:View {
    let selection:LetterSelection
    let session:LetterSession
    let accounts:[LetterLibrary.Account]
    var refundSaved:((LetterDraft,PersonDocument)->Void)?
    let saved:(LocalSession)->Void
    @Environment(\.dismiss) private var dismiss
    @LocalState private var draft:LetterDraft
    @LocalState private var document:PDFDocument?
    @LocalState private var rendered:LetterDraft?
    @LocalState private var preview:PersonDocument?
    @LocalState private var status:String?
    @LocalState private var error:String?
    @LocalState private var saving=false
    @LocalState private var discard=false
    @LocalState private var assisting=false
    @LocalState private var priorStyle:LetterBodyStyle?
    @LocalState private var viewing:Bool
    init(selection:LetterSelection,session:LetterSession,accounts:[LetterLibrary.Account],showPreview:Bool,refundSaved:((LetterDraft,PersonDocument)->Void)?=nil,saved:@escaping(LocalSession)->Void){
        self.refundSaved=refundSaved
        self.selection=selection;self.session=session;self.accounts=accounts;self.saved=saved
        _draft=State(initialValue:selection.draft)
        _viewing=State(initialValue:showPreview)
    }
    private var dirty:Bool {draft != selection.draft}
    var body:some View {
        VStack(spacing:0) {
            if viewing {
                if let preview,rendered==draft {
                    PersonPreview(item:preview,editTemplate:{viewing=false},closeLetter:close,editTitle:selection.kind=="custom" ? "تعديل المسودة":"تعديل القالب",layoutOnly:selection.kind != "custom" && selection.kind != "refund")
                        .environment(\.layoutDirection,.leftToRight)
                } else {
                    VStack(spacing:16){
                        HStack {
                            Text(draft.title).font(.headline).lineLimit(1)
                            Spacer()
                            Button(selection.kind=="custom" ? "تعديل المسودة":"تعديل القالب"){viewing=false}
                            Button("إغلاق",action:close).keyboardShortcut(.cancelAction)
                        }.padding(12)
                        Divider()
                        Spacer()
                        if let status {
                            ContentUnavailableView("تعذّرت معاينة الكتاب",systemImage:"doc.badge.ellipsis",description:Text(status))
                        } else {ProgressView("جارٍ إعداد المعاينة…")}
                        Spacer()
                    }.frame(width:min(790,(NSScreen.main?.visibleFrame.width ?? 960)*0.9),height:min(750,(NSScreen.main?.visibleFrame.height ?? 800)*0.8))
                     .environment(\.layoutDirection,.leftToRight)
                }
            } else {
                Group {
                    if assisting {
                        LetterFormatting(book:draft,kind:selection.kind,session:session,original:document,
                            apply:{ style in
                                priorStyle=LetterBodyStyle(draft)
                                draft=style.applying(to:draft)
                                assisting=false
                            },cancel:{assisting=false})
                    } else {
                        LetterCanvas(draft:$draft,selection:selection,accounts:accounts,month:session.month,document:document,status:status,
                    busy:rendered != draft,saving:saving,canSave:session.revision != nil && (selection.kind != "refund" || (rendered==draft && preview != nil)),
                            save:save,cancel:close,expand:{viewing=true},assist:{assisting=true},
                            undoStyle:priorStyle == nil ? nil : undoFormatting)
                    }
                }
                .frame(width:min(1200,(NSScreen.main?.visibleFrame.width ?? 1150)*0.92),height:min(870,(NSScreen.main?.visibleFrame.height ?? 800)*0.88))
                .environment(\.layoutDirection,.rightToLeft)
            }
        }
        .disabled(saving)
        .task(id:draft){await refresh(draft)}
        .interactiveDismissDisabled(dirty || saving || assisting)
        .alert("تجاهل التعديلات؟",isPresented:$discard){
            Button("متابعة التحرير",role:.cancel){}
            Button("تجاهل التعديلات",role:.destructive){dismiss()}
        }
        .alert(selection.kind=="custom" ? "تعذّر حفظ المسودة":"تعذّر حفظ القالب",isPresented:Binding(get:{error != nil},set:{if !$0{error=nil}})){
            Button("موافق"){}
        } message:{Text(error ?? "")}
    }
    private func refresh(_ book:LetterDraft) async {
        status=nil
        do {
            if rendered != nil {try await Task.sleep(for:.milliseconds(350))}
            let pdf=try await letterTask { [session,selection] in try session.preview(book,kind:selection.kind) }
            guard !Task.isCancelled,book==draft else{return}
            guard let doc=PDFDocument(data:pdf),doc.pageCount>0 else{throw StoreProblem("تعذّرت قراءة صفحة المعاينة.")}
            document=doc
            rendered=book
            let name=book.title.isEmpty ? "كتاب":book.title
            let title=String(name.prefix(60)).replacingOccurrences(of:"/",with:"-").replacingOccurrences(of:":",with:"-")
            preview=PersonDocument(title:title,data:pdf,png:nil,printAtActualSize:true)
        } catch {
            guard !Task.isCancelled,book==draft else{return}
            status=error.localizedDescription;rendered=book;document=nil;preview=nil
        }
    }
    private func undoFormatting(){
        guard let priorStyle else{return}
        draft=priorStyle.applying(to:draft)
        self.priorStyle=nil
    }
    private func close(){
        if dirty {discard=true}else{dismiss()}
    }
    private func save(){
        guard !saving else{return}
        saving=true
        let book=draft, savedPreview=preview
        Task { @MainActor in
            do {
                let next=try await letterTask { [session,selection] in try session.commit(book,kind:selection.kind,original:selection.isNewDraft ? nil:selection.draft) }
                if let savedPreview {refundSaved?(book,savedPreview)}
                dismiss()
                saved(next)
            }catch{saving=false;self.error=error.localizedDescription}
        }
    }
}

// The payment engine identifies the template, even when several letters share a title.
struct TransferLetterPreview:View {
    let item:PersonDocument
    let kind:String
    let templateID:UUID?
    let month:String
    let revision:LocalRevision?
    let saved:(LocalSession)->Void
    private struct Editing:Sendable {
        let session:LetterSession
        let selection:LetterSelection
        let accounts:[LetterLibrary.Account]
    }
    @State private var editor:Editing?
    @State private var loading=false
    @State private var failure:String?
    var body:some View {
        if let editor {
            LetterEditor(selection:editor.selection,session:editor.session,accounts:editor.accounts,showPreview:false,saved:saved)
        } else {
            PersonPreview(item:item,editTemplate:{loading=true})
                .environment(\.layoutDirection,.leftToRight)
                .disabled(loading)
                .overlay{if loading {ProgressView().padding().background(.regularMaterial,in:RoundedRectangle(cornerRadius:12))}}
                .task(id:loading){
                    guard loading else{return}
                    defer{loading=false}
                    do {
                        let result=try await letterTask { [month,revision,kind,templateID] in
                            let session=try LetterSession(month:month,revision:revision)
                            let library=try session.list()
                            let selection:LetterSelection
                            if kind=="custom" {
                                guard let templateID,let draft=library.custom.first(where:{$0.id==templateID}) else{
                                    throw StoreProblem("لم يُعثر على القالب الأصلي لهذا الكتاب.")
                                }
                                selection=LetterSelection(draft:draft)
                            } else {selection=try session.open(kind)}
                            return Editing(session:session,selection:selection,accounts:library.accounts)
                        }
                        if !Task.isCancelled{editor=result}
                    }catch{if !Task.isCancelled{failure=error.localizedDescription}}
                }
                .alert("تعذّر فتح القالب",isPresented:Binding(get:{failure != nil},set:{if !$0{failure=nil}})){
                    Button("موافق"){}
                }message:{Text(failure ?? "")}
        }
    }
}

struct RefundPreview:View {
    let item:PersonDocument
    let draft:LetterDraft
    let committee:[String]?
    let month:String
    let revision:LocalRevision?
    let command:FinanceCommand
    let saved:(LocalSession)->Void
    @LocalState private var replacement:PersonDocument?
    @LocalState private var updated:LetterDraft?
    @LocalState private var editor:LetterSession?
    @LocalState private var error:String?
    var body:some View {
        PersonPreview(item:replacement ?? item,editTemplate:{
            do {editor=try LetterSession(month:month,revision:revision,refund:command)}
            catch {self.error=error.localizedDescription}
        })
        .id((replacement ?? item).id)
        .environment(\.layoutDirection,.leftToRight)
        .sheet(isPresented:Binding(get:{editor != nil},set:{if !$0 {editor=nil}})){
            if let editor {
                LetterEditor(selection:LetterSelection(draft:updated ?? draft,kind:"refund",accountEnabled:false,refundCommittee:committee),
                             session:editor,accounts:[],showPreview:false,refundSaved:{book,document in
                    updated=book
                    replacement=document
                },saved:saved)
            }
        }
        .alert("تعذّر فتح القالب",isPresented:Binding(get:{error != nil},set:{if !$0{error=nil}})){
            Button("موافق"){}
        }message:{Text(error ?? "")}
    }
}
