import SwiftUI
import SwiftData
import PhotosUI
import VisionKit
import UniformTypeIdentifiers

struct ScannedBookDraft: Identifiable {
    let id = UUID()
    let images: [Data]
    var replacing: OfficialBook? = nil
    var suggestedTitle = ""
    var importedPhotos = false
}

/// ملف PDF مختار من «الملفات» قبل تسميته وربطه بشهر.
struct ImportedBookDraft: Identifiable {
    let id = UUID()
    let pdf: Data
    let pageCount: Int
    let suggestedTitle: String
}

/// أرشيف الكتب المرتبطة بالأشهر؛ البحث بالاسم أو الشهر أو الجهة المرتبطة.
struct OfficialBooksView: View {
    var linkedEntity: String? = nil
    var suggestedMonth: String = ""
    @Query(sort: [SortDescriptor(\PayrollMonth.sortKey, order: .reverse), SortDescriptor(\PayrollMonth.importedAt, order: .reverse)])
    private var months: [PayrollMonth]
    @State private var store = OfficialBookStore.shared
    @State private var documentPreview: UUID?
    @AppStorage("phone.archive.month") private var selectedMonth = ""
    @State private var search = ""
    @State private var contents = ArchiveContentSearch()
    @State private var showingScanner = false
    @State private var draft: ScannedBookDraft?
    @State private var editing: OfficialBook?
    @State private var deleting: OfficialBook?
    @State private var error: String?
    @State private var showingImporter = false
    @State private var reading = false
    @State private var showingPhotos = false
    @State private var selection: [PhotosPickerItem] = []
    @State private var importTask: Task<Void, Never>?
    @State private var imported: ImportedBookDraft?
    /// الكتاب الذي يُستبدل ملفه (بالمسح أو من «الملفات») مع إبقاء معرّفه وارتباطاته.
    @State private var replacing: OfficialBook?

    private var monthNames: [String] { months.map(\.name) }
    private var scoped: [OfficialBook] {
        store.books.filter { book in
            (linkedEntity.map { ArabicText.normalize(book.entity ?? "") == ArabicText.normalize($0) } ?? true) &&
                (selectedMonth.isEmpty || book.month == selectedMonth)
        }
    }
    private var visible: [OfficialBook] {
        let terms = ArchivePageIndex.terms(search)
        guard !terms.isEmpty else { return scoped }
        return scoped.filter { book in
            let fields = ArchivePageIndex.fold(book.searchFields.joined(separator:" "))
            return terms.allSatisfy { fields.contains($0) }
        }
    }

    private struct PageResult: Identifiable {
        let book: OfficialBook
        let hit: ArchivePageHit
        var id: String { hit.id }
    }
    private var pageMatches: [PageResult] {
        guard !search.isEmpty, contents.term == search else { return [] }
        let books = Dictionary(uniqueKeysWithValues: scoped.map { ($0.id,$0) })
        return contents.hits.compactMap { hit in
            guard let book = books[hit.book], contents.ready[hit.book] == hit.digest else { return nil }
            return PageResult(book:book,hit:hit)
        }
    }
    private struct SearchKey: Equatable { let text: String; let checked: Int; let revision: Int }

    @ScaledMetric(relativeTo: .body) private var symbolWidth: CGFloat = 26

    private func archiveSymbol(_ name: String) -> some View {
        Image(systemName: name).font(.title3).foregroundStyle(.tint)
            .frame(width: symbolWidth).accessibilityHidden(true)
    }

    private func pageLink(_ row: PageResult) -> some View {
        let caption = tr("الصفحة", "Page") + " " + Num.format(row.hit.page)
        return NavigationLink {
            OfficialBookDetailView(id: row.book.id, initialPage: row.hit.page)
        } label: {
            HStack(spacing: 12) {
                archiveSymbol("doc.text.magnifyingglass")
                VStack(alignment: .leading, spacing: 4) {
                    Text(row.book.title).font(.body.weight(.semibold)).lineLimit(2)
                    Text(caption)
                        .font(.caption).foregroundStyle(.secondary)
                    Text(row.hit.snippet).lineLimit(2).font(.subheadline)
                }
            }
        }
    }

    private var archiveList: some View {
        let books = visible
        let matches = pageMatches
        let hasQuery = !search.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let waiting = hasQuery && (contents.searching || contents.term != search)
        return List {
            Section {
                HStack {
                    Text(tr("الشهر", "Month"))
                    Spacer()
                    CompactFilter(title: tr("الشهر", "Month"), values: [""] + monthNames, selection: $selectedMonth, reset: "",
                                  text: { $0.isEmpty ? tr("كل الأشهر", "All months") : $0 }) {
                        Text(selectedMonth.isEmpty ? tr("كل الأشهر", "All months") : selectedMonth)
                    }
                }
                Menu {
                    Button(tr("مسح بالكاميرا", "Scan with camera"), systemImage: "doc.viewfinder") {
                        replacing = nil
                        if VNDocumentCameraViewController.isSupported { showingScanner = true }
                        else { error = OfficialBookError.unavailableCamera.localizedDescription }
                    }
                    Button(tr("اختيار من الصور", "Choose from Photos"), systemImage: "photo.on.rectangle") {
                        replacing = nil
                        showingPhotos = true
                    }
                    Button(tr("صور أو PDF من الملفات", "Photos or PDF from Files"), systemImage: "folder") {
                        replacing = nil
                        showingImporter = true
                    }
                } label: {
                    Label(tr("إضافة كتاب", "Add document"), systemImage: "doc.badge.plus")
                }
                .disabled(monthNames.isEmpty)
                .accessibilityIdentifier("addOfficialBook")
            }

            if !contents.progress.isEmpty || !contents.failure.isEmpty || (waiting && matches.isEmpty && books.isEmpty) {
                Section {
                    if !contents.progress.isEmpty || (waiting && matches.isEmpty && books.isEmpty) {
                        ProgressView {
                            Text(contents.progress.isEmpty ? tr("جارٍ البحث…", "Searching…") : contents.progress)
                        }
                        .progressViewStyle(.circular)
                        .frame(maxWidth: .infinity)
                        .font(.footnote)
                    }
                    if !contents.failure.isEmpty {
                        Label(contents.failure, systemImage: "exclamationmark.triangle")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
            }
            if !matches.isEmpty {
                Section(tr("من داخل الكتب", "Inside documents")) {
                    ForEach(matches) { row in
                        pageLink(row)
                    }
                }
            }
            Section(tr("الكتب المحفوظة", "Saved documents")) {
                if let loadError = store.loadError {
                    Text(loadError).foregroundStyle(.red)
                } else if books.isEmpty && matches.isEmpty && !waiting && (!hasQuery || (contents.progress.isEmpty && contents.failure.isEmpty)) {
                    ContentUnavailableView(!hasQuery ? tr("لا توجد كتب لهذا الشهر", "No documents for this month")
                                                          : tr("لا توجد نتائج", "No results"), systemImage: "doc.text.magnifyingglass")
                        .listRowBackground(Color.clear)
                }
                ForEach(books) { book in
                    NavigationLink {
                        OfficialBookDetailView(id: book.id)
                    } label: {
                        HStack(spacing: 12) {
                            archiveSymbol("doc.richtext")
                            VStack(alignment: .leading, spacing: 4) {
                                Text(book.title).font(.body.weight(.semibold)).lineLimit(2)
                                Text("\(book.month) · \(tr("\(Num.format(book.pages)) صفحات", "\(book.pages) pages"))")
                                    .font(.caption).foregroundStyle(.secondary)
                                if let number = book.number {
                                    Text(tr("رقم الكتاب", "Document number") + " " + number).font(.caption).foregroundStyle(.secondary)
                                }
                                if let entity = book.entity { Text(entity).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                            }
                        }
                    }
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        Button(tr("مشاركة PDF", "Share PDF"), systemImage: "square.and.arrow.up") {
                            do { try OfficialBookShare.present(book) } catch { self.error = error.localizedDescription }
                        }.tint(.teal)
                        Button(tr("معاينة", "Preview"), systemImage: "eye") { documentPreview = book.id }.tint(.blue)
                    }
                    .appContextMenu(book.title, icon: "doc.text.fill", detail: book.month) {
                        ContextAction(tr("مشاركة PDF", "Share PDF"), systemImage: "square.and.arrow.up") {
                            do { try OfficialBookShare.present(book) } catch { self.error = error.localizedDescription }
                        }
                        ContextAction(tr("تعديل بيانات الكتاب", "Edit document details"), systemImage: "pencil") { editing = book }
                        Menu(tr("استبدال الملف", "Replace file")) {
                            ContextAction(tr("مسح صفحات جديدة", "Scan new pages"), systemImage: "doc.viewfinder") {
                                if VNDocumentCameraViewController.isSupported { replacing = book; showingScanner = true }
                                else { error = OfficialBookError.unavailableCamera.localizedDescription }
                            }
                            ContextAction(tr("اختيار من الصور", "Choose from Photos"), systemImage: "photo.on.rectangle") { replacing = book; showingPhotos = true }
                            ContextAction(tr("صور أو PDF من الملفات", "Photos or PDF from Files"), systemImage: "folder") { replacing = book; showingImporter = true }
                        }
                        ContextAction(tr("حذف الكتاب", "Delete document"), systemImage: "trash", role: .destructive) { deleting = book }
                    }
                }
            }
        }
    }

    var body: some View {
        archiveList
        .onDrop(of: [.pdf, .image], isTargeted: nil) { providers in
            guard !reading, !monthNames.isEmpty else { return false }
            load(for: nil) { try await OfficialBookImport.dropped(providers) }
            return true
        }
        .disabled(reading)
        .overlay { if reading { ProgressView(tr("تجهيز الكتاب…", "Preparing document…")).padding().background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14)) } }
        .onChange(of: monthNames, initial: true) { _, names in
            if !names.contains(selectedMonth) { selectedMonth = "" }
        }
        .task(id:store.revision) { await contents.index(store.books) }
        .task(id:SearchKey(text:search,checked:contents.ready.count,revision:store.revision)) { await contents.find(search,books:store.books) }
        .searchable(text: $search, prompt: tr("ابحث في بيانات الكتاب ونص صفحاته", "Search document details and page text"))
        .navigationDestination(item: $documentPreview) { OfficialBookDetailView(id: $0) }
        .navigationTitle(tr("الأرشيف", "Archive"))
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showingScanner) {
            OfficialBookScanner(onComplete: { images in
                showingScanner = false
                let target = replacing
                replacing = nil
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(250))
                    draft = ScannedBookDraft(images: images, replacing: target)
                }
            }, onFailure: { message in
                showingScanner = false
                replacing = nil
                error = message
            }, onCancel: { showingScanner = false; replacing = nil })
        }
        .fileImporter(isPresented: $showingImporter, allowedContentTypes: [.pdf, .jpeg], allowsMultipleSelection: true) { result in
            let target = replacing
            replacing = nil
            load(for: target) {
                let urls = try result.get()
                return try await Task.detached(priority: .userInitiated) { try OfficialBookImport.files(urls) }.value
            }
        }
        .photosPicker(isPresented: $showingPhotos, selection: $selection, maxSelectionCount: nil,
                      selectionBehavior: .ordered, matching: .images)
        .onChange(of: selection) { _, items in
            guard !items.isEmpty else { return }
            let target = replacing
            replacing = nil
            selection = []
            load(for: target) { try await OfficialBookImport.library(items) }
        }
        .onDisappear { importTask?.cancel() }
        .sheet(item: $imported) { file in
            OfficialBookEditor(months: monthNames, initialMonth: selectedMonth.isEmpty ? (monthNames.contains(suggestedMonth) ? suggestedMonth : monthNames.first ?? "") : selectedMonth,
                               images: nil, existing: nil, pdf: file.pdf, pdfPageCount: file.pageCount, suggestedTitle: file.suggestedTitle, suggestedEntity: linkedEntity)
        }
        .sheet(item: $draft) { draft in
            OfficialBookEditor(months: draft.replacing.map { book in monthNames.contains(book.month) ? monthNames : [book.month] + monthNames } ?? monthNames,
                               initialMonth: draft.replacing?.month ?? (selectedMonth.isEmpty ? (monthNames.contains(suggestedMonth) ? suggestedMonth : monthNames.first ?? "") : selectedMonth),
                               images: draft.images, existing: draft.replacing, suggestedTitle: draft.suggestedTitle, suggestedEntity: linkedEntity, importedPhotos: draft.importedPhotos)
        }
        .sheet(item: $editing) { book in
            OfficialBookEditor(months: monthNames.contains(book.month) ? monthNames : [book.month] + monthNames, initialMonth: book.month, images: nil, existing: book)
        }
        .confirmationDialog(tr("حذف الكتاب؟", "Delete document?"), isPresented: Binding(
            get: { deleting != nil }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible) {
            Button(tr("حذف نهائي", "Delete permanently"), role: .destructive) {
                if let deleting {
                    do { try store.delete(deleting) } catch { self.error = error.localizedDescription }
                    self.deleting = nil
                }
            }
        } message: {
            Text(tr("سيُحذف ملف PDF من هذا الجهاز ومن النسخة الاحتياطية التالية.",
                    "The PDF will be removed from this device and the next backup."))
        }
        .alert(tr("الأرشيف", "Archive"), isPresented: Binding(
            get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button(tr("حسناً", "OK"), role: .cancel) {}
        } message: { Text(error ?? "") }
    }

    private func load(for target: OfficialBook?, _ operation: @escaping () async throws -> OfficialBookImport) {
        guard !reading else { return }
        reading = true
        importTask = Task { @MainActor in
            defer { reading = false; importTask = nil }
            do {
                let result = try await operation()
                try Task.checkCancellation()
                switch result {
                case let .pdf(data, name, count):
                    if let target { try store.replaceFile(target, pdf: data) }
                    else { imported = ImportedBookDraft(pdf: data, pageCount: count, suggestedTitle: Self.meaningfulName(name)) }
                case let .photos(pages, name):
                    draft = ScannedBookDraft(images: pages, replacing: target, suggestedTitle: Self.meaningfulName(name), importedPhotos: true)
                }
            } catch {
                if !Task.isCancelled && (error as NSError).code != NSUserCancelledError {
                    self.error = error.localizedDescription
                }
            }
        }
    }

    /// أسماء ملفات الماسح والكاميرا (Scan_0001، IMG_1234…) ليست اسماً للكتاب؛ يُطلب من المستخدم كتابة اسم.
    static func meaningfulName(_ name: String) -> String {
        let value = name.replacingOccurrences(of: "_", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = value.lowercased()
        let generic = ["scan", "scanned", "img", "image", "doc", "document", "page", "pdf", "untitled", "photo", "dsc", "whatsapp", "screenshot", "مستند", "صورة", "مسح"]
        if generic.contains(where: { lower.hasPrefix($0) }) && value.filter(\.isLetter).count <= 12 { return "" }
        return value.filter(\.isLetter).count >= 3 ? value : ""
    }
}

/// تأكيد اسم الكتاب وشهره بعد المسح، أو تعديل الاسم والجهة دون تغيير الملف.
struct OfficialBookEditor: View {
    let months: [String]
    let existing: OfficialBook?
    private let onSaved: ((OfficialBook) -> Void)?
    private struct Page: Identifiable {
        let id = UUID()
        var data: Data
    }
    @State private var images: [Page]?
    @State private var number: String
    @State private var title: String
    @State private var month: String
    @State private var entity: String
    @State private var saving = false
    @State private var rotatingPage: Int?
    @State private var retakePage: Int?
    @State private var showingRetake = false
    @State private var scanMode: OfficialBookScanEnhancement.Mode = .gentle
    @State private var scanQuality: OfficialBookScanEnhancement.Quality = .high
    @State private var reviewPage: Int?
    @State private var error: String?
    @Environment(\.dismiss) private var dismiss
    @State private var store = OfficialBookStore.shared

    /// ملف PDF من «الملفات» بدل صور الماسح.
    private let pdf: Data?
    private let pdfPageCount: Int?
    init(months: [String], initialMonth: String, images: [Data]?, existing: OfficialBook?, pdf: Data? = nil, pdfPageCount: Int? = nil, suggestedTitle: String = "", suggestedEntity: String? = nil, importedPhotos: Bool = false, onSaved: ((OfficialBook) -> Void)? = nil) {
        self.months = months
        self.existing = existing
        self.onSaved = onSaved
        self.pdfPageCount = pdfPageCount
        self.pdf = pdf
        _images = State(initialValue: images?.map { Page(data: $0) })
        _number = State(initialValue: existing?.number ?? "")
        _scanMode = State(initialValue: importedPhotos ? .original : .gentle)
        _title = State(initialValue: existing?.title ?? suggestedTitle)
        _month = State(initialValue: initialMonth)
        _entity = State(initialValue: existing?.entity ?? suggestedEntity ?? "")
    }

    var body: some View {
        NavigationStack {
            Form {
                Section(tr("بيانات الكتاب", "Document details")) {
                    TextField(tr("اسم الكتاب", "Document name"), text: $title)
                        .textInputAutocapitalization(.sentences)
                    TextField(tr("رقم الكتاب (اختياري)", "Document number (optional)"), text: $number)
                        .autocorrectionDisabled()
                    Picker(tr("الشهر", "Month"), selection: $month) {
                        ForEach(months, id: \.self) { Text($0).tag($0) }
                    }
                    if existing == nil {
                        LabeledContent(tr("عدد الصفحات", "Pages"), value: Num.format(pdfPageCount ?? images?.count ?? 0))
                    }
                    TextField(tr("جهة التنفيذ المرتبطة (اختياري)", "Related entity (optional)"), text: $entity)
                }
                .disabled(existing != nil && images != nil)
                if let images {
                    Section {
                        Picker(tr("التحسين", "Enhancement"), selection: $scanMode) {
                            ForEach(OfficialBookScanEnhancement.Mode.allCases) { mode in Text(mode.title).tag(mode) }
                        }
                        Picker(tr("جودة الملف", "File quality"), selection: $scanQuality) {
                            ForEach(OfficialBookScanEnhancement.Quality.allCases) { quality in Text(quality.title).tag(quality) }
                        }
                        Text(tr("يُطبّق الاختيار على جميع الصفحات. التحسين الخفيف يحافظ على الألوان؛ راجع الأختام والتواقيع ويمكنك اختيار الأصل قبل الحفظ.", "The selected option applies to all pages. Gentle enhancement keeps colors; review stamps and signatures. You can choose the original before saving."))
                            .font(.footnote).foregroundStyle(.secondary)
                    } header: { Text(tr("تحسين المسح", "Scan enhancement")) }
                    .disabled(saving || rotatingPage != nil)
                    Section {
                        ForEach(Array(images.enumerated()), id: \.element.id) { index, page in
                            HStack(spacing: 12) {
                                OfficialBookScanThumbnail(data: page.data)
                                    .frame(width: 54, height: 68)
                                    .accessibilityHidden(true)
                                Text(tr("الصفحة \(Num.format(index + 1))", "Page \(index + 1)"))
                                    .font(.subheadline.weight(.semibold))
                                Spacer(minLength: 0)
                                Menu {
                                    Button(tr("معاينة", "Preview"), systemImage: "eye") { reviewPage = index }
                                    Button(tr("تدوير", "Rotate"), systemImage: "rotate.right") { rotate(index) }
                                    Button(tr("إعادة التصوير", "Retake"), systemImage: "camera") {
                                        retakePage = index
                                        showingRetake = true
                                    }
                                    .disabled(!VNDocumentCameraViewController.isSupported)
                                } label: {
                                    Image(systemName: "ellipsis.circle").frame(width: 44, height: 44)
                                }
                                .accessibilityLabel(tr("خيارات الصفحة", "Page options"))
                                .disabled(rotatingPage != nil || saving)
                            }
                            .moveDisabled(images.count < 2 || rotatingPage != nil || showingRetake || saving)
                        }
                        .onMove { source, destination in
                            guard rotatingPage == nil, !saving, !showingRetake else { return }
                            self.images?.move(fromOffsets: source, toOffset: destination)
                        }
                    } header: {
                        Text(tr("مراجعة الصفحات", "Review pages"))
                    } footer: {
                        Text(tr("اسحب مقبض الصفحة لتغيير ترتيبها في ملف PDF.",
                                "Drag a page handle to change its position in the PDF."))
                    }
                }
                Section {
                    Text(tr("يظهر الاسم ورقم الكتاب والشهر في البحث. الجهة المرتبطة تُحفظ لربط الكتاب بكشفها لاحقًا.",
                            "You can search by document name, number or month. The related entity is saved for future report links."))
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            .environment(\.editMode, .constant((images?.count ?? 0) > 1 ? .active : .inactive))
            .disabled(saving)
            .navigationTitle(existing == nil ? tr("حفظ الكتاب", "Save document") : (images == nil ? tr("تعديل الكتاب", "Edit document") : tr("استبدال صفحات الكتاب", "Replace document pages")))
            // الكتاب بلا اسم (مسح أو ملف باسم عام): يُكتب اسم يسهل البحث عنه.
            .navigationBarTitleDisplayMode(.inline)
            .interactiveDismissDisabled(saving)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(tr("إلغاء", "Cancel")) { dismiss() }.disabled(saving)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(tr("حفظ", "Save")) { save() }
                        .disabled(saving || rotatingPage != nil || title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || month.isEmpty)
                }
            }
            .sheet(isPresented: Binding(get: { reviewPage != nil }, set: { if !$0 { reviewPage = nil } })) {
                if let index = reviewPage, let pages = images, pages.indices.contains(index) {
                    OfficialBookScanPreview(data: pages[index].data, page: index + 1, mode: $scanMode)
                }
            }
            .sheet(isPresented: $showingRetake) {
                OfficialBookScanner(maxPages: 1, onComplete: { replacement in
                    showingRetake = false
                    if let index = retakePage, let page = replacement.first, images?.indices.contains(index) == true {
                        images?[index].data = page
                    }
                    retakePage = nil
                }, onFailure: { message in
                    showingRetake = false
                    retakePage = nil
                    error = message
                }, onCancel: {
                    showingRetake = false
                    retakePage = nil
                })
            }
            .alert(tr("تعذّر الحفظ", "Could not save"), isPresented: Binding(
                get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button(tr("حسناً", "OK"), role: .cancel) {}
            } message: { Text(error ?? "") }
        }
    }

    private func rotate(_ index: Int) {
        guard let data = images?[index].data else { return }
        rotatingPage = index
        Task {
            do {
                let rotated = try await Task.detached(priority: .userInitiated) {
                    try OfficialBookImage.rotateClockwise(data)
                }.value
                images?[index].data = rotated
            } catch {
                self.error = error.localizedDescription
            }
            rotatingPage = nil
        }
    }

    private func save() {
        saving = true
        Task {
            do {
                if let images {
                    let mode = scanMode, quality = scanQuality
                    let pages = images.map(\.data)
                    let processed = try await Task.detached(priority: .userInitiated) {
                        try OfficialBookScanEnhancement.prepare(pages, mode: mode, quality: quality)
                    }.value
                    if let existing {
                        try await store.replaceFile(existing, images: processed)
                    } else {
                        let book = try await store.save(title: title, month: month, entity: entity, number: number, images: processed, scheduleBackup: onSaved == nil)
                        onSaved?(book)
                        if onSaved != nil { Task { _ = await BackupManager.shared.autoBackup() } }
                    }
                } else if let existing {
                    try store.rename(existing, to: title, month: month, entity: entity, number: number)
                } else if let pdf {
                    let book = try await store.save(title: title, month: month, entity: entity, number: number, pdf: pdf)
                    onSaved?(book)
                }
                saving = false
                dismiss()
            } catch {
                saving = false
                self.error = error.localizedDescription
            }
        }
    }
}

/// تصغير الصفحات في الخلفية لتجنب فك صور المستند كاملة في القائمة.
private struct OfficialBookScanThumbnail: View {
    let data: Data
    @State private var thumbnail: Data?
    var body: some View {
        Group {
            if let thumbnail, let image = UIImage(data: thumbnail) {
                Image(uiImage: image).resizable().scaledToFit()
            } else {
                ProgressView()
            }
        }
        .task(id: data) {
            let source = data
            let result = await Task.detached(priority: .utility) {
                try? OfficialBookScanEnhancement.render(source, mode: .original, maxPixels: 220, jpegQuality: 0.8)
            }.value
            guard !Task.isCancelled else { return }
            thumbnail = result
        }
    }
}

/// معاينة صفحة واحدة مع مقارنة الصورة الملتقطة والمعالجة قبل حفظ أي ملف.
private struct OfficialBookScanPreview: View {
    let data: Data
    let page: Int
    @Binding var mode: OfficialBookScanEnhancement.Mode
    @Environment(\.dismiss) private var dismiss
    @State private var showOriginal = false
    @State private var originalPreview: Data?
    @State private var enhancedPreview: Data?
    @State private var loading = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            VStack(spacing: 10) {
                Picker(tr("التحسين", "Enhancement"), selection: $mode) {
                    ForEach(OfficialBookScanEnhancement.Mode.allCases) { option in Text(option.title).tag(option) }
                }
                .pickerStyle(.segmented).disabled(loading).padding(.horizontal)
                if mode != .original {
                    Picker(tr("المقارنة", "Compare"), selection: $showOriginal) {
                        Text(tr("قبل", "Before")).tag(true)
                        Text(tr("بعد", "After")).tag(false)
                    }
                    .pickerStyle(.segmented).disabled(loading).padding(.horizontal)
                }
                Group {
                    if loading {
                        ProgressView(tr("إعداد المعاينة…", "Preparing preview…"))
                    } else if let error {
                        ContentUnavailableView(tr("تعذّرت المعاينة", "Preview unavailable"), systemImage: "exclamationmark.triangle", description: Text(error))
                    } else if let data = (showOriginal || mode == .original ? originalPreview : enhancedPreview),
                              let image = UIImage(data: data) {
                        GeometryReader { geometry in
                            ScrollView([.horizontal, .vertical]) {
                                Image(uiImage: image).resizable().scaledToFit()
                                    .frame(width: max(1, geometry.size.width - 16)).padding(8)
                                    .accessibilityLabel(tr("معاينة الصفحة", "Page preview"))
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .navigationTitle(tr("الصفحة \(Num.format(page))", "Page \(page)"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button(tr("تم", "Done")) { dismiss() } } }
            .task(id: mode) {
                let selected = mode, source = data
                loading = true; error = nil
                do {
                    let result = try await Task.detached(priority: .userInitiated) {
                        let original = try OfficialBookScanEnhancement.render(source, mode: .original, maxPixels: 1400, jpegQuality: 0.9)
                        let enhanced: Data
                        if selected == .original {
                            enhanced = original
                        } else {
                            enhanced = try OfficialBookScanEnhancement.render(source, mode: selected, maxPixels: 1400, jpegQuality: 0.9)
                        }
                        return (original, enhanced)
                    }.value
                    guard !Task.isCancelled else { return }
                    originalPreview = result.0; enhancedPreview = result.1
                    showOriginal = false
                    loading = false
                } catch {
                    guard !Task.isCancelled else { return }
                    self.error = error.localizedDescription
                    loading = false
                }
            }
        }
    }
}

/// معاينة PDF ومشاركته من ملفه الأصلي عبر طريقة المشاركة المعتمدة في التطبيق.
struct OfficialBookDetailView: View {
    let id: UUID
    var initialPage: Int? = nil
    @State private var store = OfficialBookStore.shared
    @State private var error: String?

    private var book: OfficialBook? { store.books.first { $0.id == id } }
    private var url: URL { OfficialBookFiles.file(id) }

    var body: some View {
        Group {
            if let book, FileManager.default.fileExists(atPath: url.path) {
                ArchiveCopyPreview(url: url, initialPage: initialPage)
                    .navigationTitle(book.title)
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .primaryAction) {
                            Button(tr("مشاركة PDF", "Share PDF"), systemImage: "square.and.arrow.up") {
                                do { try OfficialBookShare.present(book) } catch { self.error = error.localizedDescription }
                            }
                        }
                    }
            } else {
                ContentUnavailableView(tr("ملف الكتاب غير موجود", "Document unavailable"), systemImage: "doc.badge.questionmark")
            }
        }
        .alert(tr("تعذّرت المشاركة", "Could not share"), isPresented: Binding(
            get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button(tr("حسناً", "OK"), role: .cancel) {}
        } message: { Text(error ?? "") }
    }
}
