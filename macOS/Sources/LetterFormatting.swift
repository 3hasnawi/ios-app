import SwiftUI
import PDFKit

// Only these fields can cross the boundary between a proposal and a document.
struct LetterBodyStyle: Equatable, Sendable {
    var size: Int?
    var spacing, alignment, kashida: String?
    var bold: Bool?

    init(_ draft: LetterDraft) {
        size = draft.fontSizes?["body"]
        spacing = draft.bodySpacing
        alignment = draft.bodyAlignment
        kashida = draft.bodyKashida
        bold = draft.bodyBold
    }

    func applying(to draft: LetterDraft) -> LetterDraft {
        var result = draft
        var sizes = draft.fontSizes ?? [:]
        sizes["body"] = size
        result.fontSizes = sizes.isEmpty ? nil : sizes
        result.bodySpacing = spacing
        result.bodyAlignment = alignment
        result.bodyKashida = kashida
        result.bodyBold = bold
        return result
    }

    var level: String {
        get { kashida ?? (alignment == "justified" ? "auto" : "none") }
        set {
            alignment = "justified"
            kashida = newValue == "auto" ? nil : newValue
        }
    }

    // Keep the original size first. Never reduce an already small font.
    func candidates(fit: Bool) -> [Self] {
        guard fit else { return [self] }
        var options = [self]
        let start = size ?? 14
        for point in stride(from:start, through:min(start,12), by:-1) {
            var variant = self
            if point != start { variant.size = point }
            for gap in [spacing ?? "medium","medium","compact"] {
                if gap == "medium" && spacing == "compact" { continue }
                variant.spacing = gap == "medium" && spacing == nil ? nil : gap
                if !options.contains(variant) { options.append(variant) }
            }
        }
        return options
    }
}

struct LetterFormatting: View {
    let book: LetterDraft
    let kind: String
    let session: LetterSession
    let original: PDFDocument?
    let apply: (LetterBodyStyle) -> Void
    let cancel: () -> Void

    private struct Request: Equatable {
        var style: LetterBodyStyle
        var fit = false
    }
    @LocalState private var request: Request
    @LocalState private var result: (request:Request, style:LetterBodyStyle, pdf:PDFDocument)?
    @LocalState private var failure: String?
    @LocalState private var comparing = false
    @LocalState private var library: LetterLibrary?
    @LocalState private var loading = false
    @LocalState private var libraryError: String?

    init(book:LetterDraft, kind:String, session:LetterSession, original:PDFDocument?,
         apply:@escaping (LetterBodyStyle)->Void, cancel:@escaping ()->Void) {
        self.book = book
        self.kind = kind
        self.session = session
        self.original = original
        self.apply = apply
        self.cancel = cancel
        var style = LetterBodyStyle(book)
        style.level = "auto"
        _request = State(initialValue: Request(style:style))
    }

    private var ready: Bool { result?.request == request }
    var body: some View {
        VStack(spacing:0) {
            HStack(spacing:12) {
                Label("مساعد تنسيق المتن",systemImage:"sparkles").font(.headline)
                Spacer()
                Button("إلغاء",action:cancel).keyboardShortcut(.cancelAction)
                Button {
                    if let result, ready { apply(result.style) }
                } label: { Label("تطبيق على المسودة",systemImage:"checkmark") }
                .deskButtons(primary:true).disabled(!ready || comparing)
            }.padding(18).controlSize(.large)
            Divider()
            HStack(spacing:0) {
                ScrollView {
                    VStack(alignment:.leading,spacing:16) {
                        Text("تمديد الحروف").font(.headline)
                        DeskTabs("الكشيدة",selection:$request.style.level,options:[
                            ("auto","ذكي"),("low","خفيف"),("medium","وسط"),("high","كبير"),("none","بدون")
                        ])
                        Text("يُوزّع المدّ بين الحروف المتصلة لضبط حافتي المتن، ويترك آخر سطر من كل فقرة بطوله الطبيعي.")
                            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                        Divider()
                        Toggle("احتواء الكتاب في صفحة واحدة",isOn:$request.fit).toggleStyle(.switch)
                        Text("يجرّب تقليل التباعد ثم حجم خط المتن حتى ١٢ نقطة. تبقى الترويسة والتواقيع بمقاساتها.")
                            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                        Divider()
                        templateMenu
                        if let libraryError { Text(libraryError).foregroundStyle(.secondary) }
                        if ready, let result {
                            VStack(alignment:.leading,spacing:10) {
                                LabeledContent("حجم المتن",value:"\(result.style.size ?? 14) نقطة")
                                LabeledContent("تباعد الأسطر",value:["wide":"واسع","compact":"متقارب"][result.style.spacing ?? ""] ?? "متوسط")
                                LabeledContent("عدد الصفحات",value:String(result.pdf.pageCount))
                            }.padding(14).background(DeskPalette.card,in:RoundedRectangle(cornerRadius:14))
                        }
                        if kind != "custom" && kind != "refund" {
                            Text("قد يتغيّر عدد الصفحات بعد تعبئة بيانات الدفعة.").font(.callout).foregroundStyle(.secondary)
                        }
                    }.padding(20)
                }.frame(width:350)
                Divider()
                VStack(spacing:12) {
                    DeskTabs("المقارنة",selection:$comparing,options:[(true,"الأصل"),(false,"المقترح")])
                        .frame(maxWidth:240).disabled(original == nil)
                    if comparing, let original {
                        LetterPDFView(document:original)
                    } else if ready, let result {
                        LetterPDFView(document:result.pdf)
                    } else if let failure {
                        ContentUnavailableView("تعذّر تطبيق التنسيق",systemImage:"doc.text",description:Text(failure))
                    } else {
                        Spacer()
                        ProgressView("جارٍ ضبط المتن…")
                        Spacer()
                    }
                }.frame(maxWidth:.infinity,maxHeight:.infinity).padding(16).background(DeskPalette.paper)
            }
        }.background(.regularMaterial).tint(DeskPalette.teal)
        .task(id:request) { await suggest(request) }
        .task(id:loading) {
            guard loading else { return }
            defer { loading = false }
            do { library = try await letterTask { [session] in try session.list() } }
            catch { if !Task.isCancelled { libraryError = error.localizedDescription } }
        }
    }

    @ViewBuilder private var templateMenu: some View {
        if let library {
            Menu("نسخ تنسيق المتن من كتاب") {
                ForEach(library.builtin,id:\.kind) { item in
                    Button(item.label) { request = Request(style:LetterBodyStyle(item.template)) }
                }
                Divider()
                ForEach(library.custom.filter { $0.id != book.id }) { item in
                    Button(item.title) { request = Request(style:LetterBodyStyle(item)) }
                }
            }
        } else {
            Button { libraryError = nil; loading = true } label: {
                Label(loading ? "جارٍ تحميل القوالب…" : "اختيار تنسيق من كتاب آخر",systemImage:"doc.on.doc")
            }.disabled(loading)
        }
    }

    private func suggest(_ input:Request) async {
        comparing = false
        failure = nil
        result = nil
        do {
            try await Task.sleep(for:.milliseconds(160))
            let proposal = try await letterTask { [book,kind,session] in
                for style in input.style.candidates(fit:input.fit) {
                    try Task.checkCancellation()
                    let data = try session.preview(style.applying(to:book),kind:kind)
                    guard let provider = CGDataProvider(data:data as CFData), let pdf = CGPDFDocument(provider), pdf.numberOfPages > 0
                    else { throw StoreProblem("تعذّرت قراءة ملف المعاينة.") }
                    if !input.fit || pdf.numberOfPages == 1 { return (style,data) }
                }
                throw StoreProblem("لم يتسع المتن في صفحة واحدة. اختصر النص أو أوقف خيار الاحتواء لعرض جميع الصفحات.")
            }
            guard !Task.isCancelled, request == input else { return }
            guard let pdf = PDFDocument(data:proposal.1) else { throw StoreProblem("تعذّرت قراءة ملف المعاينة.") }
            result = (input,proposal.0,pdf)
        } catch {
            if !Task.isCancelled, request == input { failure = error.localizedDescription }
        }
    }
}
