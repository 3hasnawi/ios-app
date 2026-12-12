import SwiftUI
import UniformTypeIdentifiers

@main
struct MahasibiMac: App {
    var body: some Scene {
        Window("محاسبي", id: "payroll") {
            PayrollWindow()
                .environment(\.layoutDirection, .rightToLeft)
                .environment(\.locale, Locale(identifier: "ar_IQ"))
                .frame(minWidth: 780, minHeight: 480)
        }
        .defaultSize(width: 1080, height: 720)
    }
}

private struct PayrollWindow: View {
    @State private var snapshot: PayrollSnapshot?
    @State private var sourceName = ""
    @State private var choosing = false
    @State private var loading: Task<Void, Never>?
    @State private var failure: String?
    @State private var generation = UUID()

    private var openButton: some View {
        Button { choosing = true } label: {
            Label("فتح نسخة احتياطية", systemImage: "folder")
        }
        .keyboardShortcut("o", modifiers: .command)
        .disabled(loading != nil)
    }

    var body: some View {
        Group {
            if let snapshot {
                PayrollBrowser(snapshot: snapshot).id(generation)
            } else {
                ContentUnavailableView {
                    Label("محاسبي", systemImage: "book.pages")
                } description: {
                    Text("اختر نسخة الرواتب من ويندوز أو الآيفون لمراجعتها للقراءة فقط.")
                } actions: {
                    openButton.buttonStyle(.borderedProminent)
                }
            }
        }
        .disabled(loading != nil)
        .overlay {
            if let loading {
                ZStack {
                    Rectangle().fill(.regularMaterial)
                    VStack(spacing: 16) {
                        ProgressView()
                        Text("جارٍ فحص النسخة وتجهيز البحث…")
                        Button("إلغاء") { loading.cancel() }.keyboardShortcut(.cancelAction)
                    }
                }
            }
        }
        .toolbar {
            if snapshot != nil {
                ToolbarItem { openButton }
                ToolbarItem {
                    Button("إغلاق النسخة", systemImage: "xmark.circle") {
                        snapshot = nil
                        sourceName = ""
                    }.disabled(loading != nil)
                }
            }
        }
        .navigationSubtitle(sourceName.isEmpty ? "للقراءة فقط" : sourceName + " · للقراءة فقط")
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.zip]) { result in
            switch result {
            case .success(let url): open(url)
            case .failure: failure = "تعذّر الوصول إلى الملف المحدد."
            }
        }
        .alert("تعذّر فتح النسخة", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
            Button("موافق") { failure = nil }
        } message: { Text(failure ?? "") }
        .onDisappear { loading?.cancel() }
    }

    private func open(_ url: URL) {
        guard loading == nil else { return }
        loading = Task { @MainActor in
            defer { loading = nil }
            let reader = Task.detached(priority: .utility) { try PayrollSnapshot.open(url) }
            do {
                let candidate = try await withTaskCancellationHandler {
                    try await reader.value
                } onCancel: { reader.cancel() }
                try Task.checkCancellation()
                snapshot = candidate
                sourceName = url.lastPathComponent
                generation = UUID()
            } catch {
                if !Task.isCancelled {
                    failure = (error as? LocalizedError)?.errorDescription ?? "تحقق من أن الملف نسخة رواتب مكتملة."
                }
            }
        }
    }
}

private struct PayrollBrowser: View {
    typealias Kind = PayrollSnapshot.Kind
    struct Filter: Equatable {
        var month: String
        var kind: Kind
        var query = ""
    }
    let snapshot: PayrollSnapshot
    @State private var filter: Filter
    @State private var displayed: Filter?
    @State private var rows: [PayrollSnapshot.Row] = []
    @State private var selection: Int?

    init(snapshot: PayrollSnapshot) {
        self.snapshot = snapshot
        let month = snapshot.months.first { name in
            Kind.allCases.contains { snapshot.records[$0]?[name]?.isEmpty == false }
        } ?? ""
        let kind: Kind = snapshot.records[.salary]?[month]?.isEmpty == false ? .salary : .deduction
        _filter = State(initialValue: Filter(month: month, kind: kind))
    }

    var body: some View {
        NavigationSplitView {
            List(snapshot.months, id: \.self, selection: Binding<String?>(
                get: { filter.month }, set: { if let month = $0 { filter.month = month } }
            )) { month in
                Label(month, systemImage: "calendar").tag(month)
            }
            .navigationTitle("الأشهر")
            .navigationSplitViewColumnWidth(min: 165, ideal: 195)
        } detail: {
            VStack(spacing: 0) {
                HStack {
                    Picker("القسم", selection: $filter.kind) {
                        ForEach(Kind.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }.pickerStyle(.segmented).labelsHidden().frame(maxWidth: 230)
                    Spacer()
                    if displayed == filter { Text("عدد السجلات  \(rows.count)").foregroundStyle(.secondary) }
                }.padding()
                Divider()
                if displayed != filter {
                    ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if rows.isEmpty {
                    ContentUnavailableView("لا توجد سجلات مطابقة", systemImage: "magnifyingglass")
                } else {
                    Table(rows, selection: $selection) {
                        TableColumn("الاسم", value: \.name)
                        TableColumn("الرتبة", value: \.rank).width(min: 65, ideal: 90)
                        TableColumn(filter.kind == .salary ? "مكان العمل" : "جهة التنفيذ", value: \.place)
                        TableColumn(filter.kind == .salary ? "الصافي" : "الاستقطاع") { row in
                            Text(Money.format(row.amount)).monospacedDigit().frame(maxWidth: .infinity, alignment: .trailing)
                        }.width(min: 108, ideal: 124)
                    }
                    if let selection, let row = rows.first(where: { $0.id == selection }) {
                        Divider()
                        VStack(alignment: .leading, spacing: 6) {
                            Text(row.name + " · " + row.rank).font(.headline)
                            Text(row.place)
                            if !row.note.isEmpty { Text(row.note).foregroundStyle(.secondary) }
                        }.textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding()
                    }
                }
            }
            .navigationTitle(filter.month)
            .searchable(text: $filter.query, placement: .toolbar, prompt: "الاسم أو الرتبة أو الجهة")
        }
        .task(id: filter) {
            let requested = filter
            selection = nil
            if !requested.query.isEmpty { try? await Task.sleep(for: .milliseconds(150)) }
            guard !Task.isCancelled else { return }
            let search = Task.detached(priority: .userInitiated) { [snapshot] in
                try snapshot.filter(month: requested.month, kind: requested.kind, query: requested.query)
            }
            let matches = await withTaskCancellationHandler {
                try? await search.value
            } onCancel: { search.cancel() }
            guard !Task.isCancelled, let matches, requested == filter else { return }
            rows = matches
            displayed = requested
        }
    }
}
