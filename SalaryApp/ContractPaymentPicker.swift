import SwiftUI

nonisolated struct ContractPaymentPerson: Decodable, Identifiable, Sendable {
    let name, rank, workplace, first, last: String
    let payments: [Int:Decimal]
    let ambiguous: Bool
    var id: String { name }

    static func label(_ key: Int) -> String {
        let names = ["كانون الثاني","شباط","آذار","نيسان","أيار","حزيران","تموز","آب","أيلول","تشرين الأول","تشرين الثاني","كانون الأول"]
        guard (1...12).contains(key % 100) else { return "—" }
        return names[key % 100 - 1] + " " + String(key / 100)
    }

    func selected(_ start: Int, _ end: Int) -> [Int:Decimal] {
        payments.filter { (start == 0 && end == 0) || ($0.key >= start && $0.key <= end) }
    }
}

struct ContractPaymentPicker: View {
    let load: () async throws -> [ContractPaymentPerson]
    #if os(macOS)
    let month: String
    let revision: LocalRevision?
    #else
    let make: (ContractPaymentPerson, Int, Int, Bool) async throws -> StatementPDF
    private struct Preview: Identifiable {
        let file: StatementPDF
        let load: () async throws -> StatementPDF
        var id: UUID { file.id }
    }
    @AppStorage("phone.contract.limited") private var rememberLimited = false
    @AppStorage("phone.contract.from") private var rememberedFrom = 0
    @AppStorage("phone.contract.to") private var rememberedTo = 0
    @SwiftUI.State private var preview: Preview?
    @SwiftUI.State private var preparing = false
    #endif
    @Environment(\.dismiss) private var dismiss
    @SwiftUI.State private var people: [ContractPaymentPerson] = []
    @SwiftUI.State private var options: [Int] = []
    @SwiftUI.State private var selected: ContractPaymentPerson?
    @SwiftUI.State private var query = ""
    @SwiftUI.State private var limited = false
    @SwiftUI.State private var from = 0
    @SwiftUI.State private var to = 0
    @SwiftUI.State private var loading = true
    @SwiftUI.State private var failure: String?
    @FocusState private var searching: Bool

    private var results: [ContractPaymentPerson] {
        let key = ArabicText.matchKey(query)
        return key.isEmpty ? people : people.filter { ArabicText.matchKey($0.name).contains(key) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading) {
                    Text("كشف تسديدات منتسب").font(.title3.bold())
                    Text("ضمان العقود ١٧٪ · الأشهر المعتمدة فقط").font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer()
                Button("إغلاق") { dismiss() }
            }
            TextField("بحث باسم المنتسب", text: $query).textFieldStyle(.roundedBorder).focused($searching)
                .onChange(of: query) { _,_ in selected = nil; failure = nil }
            if loading {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                let matches = results
                List(matches) { person in
                    Button {
                        selected = person
                        from = person.payments.keys.min() ?? 0
                        to = person.payments.keys.max() ?? 0
                        #if os(iOS)
                        limited = rememberLimited && ReportFilterMemory.validPeriod(rememberedFrom, rememberedTo, in: options)
                            && !person.selected(rememberedFrom, rememberedTo).isEmpty
                        if limited { from = rememberedFrom; to = rememberedTo }
                        #endif
                        searching = false
                        failure = nil
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(person.name).font(.headline)
                                Text(person.workplace).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if selected?.id == person.id { Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.accentColor) }
                        }.padding(.vertical, 4).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                    #if os(iOS)
                    .personMenu(person.name)
                    #endif
                }.listStyle(.plain).scrollDismissesKeyboard(.interactively)
                    .overlay { if matches.isEmpty && failure == nil { Text("لا توجد نتائج معتمدة").foregroundStyle(.secondary) } }
            }
            if let selected {
                if selected.ambiguous {
                    Text("تكرّر الاسم في الشهر نفسه. راجع القيود قبل إصدار الكشف.").foregroundStyle(.red)
                } else {
                    controls(selected)
                }
            }
            if let failure { Text(failure).font(.callout).foregroundStyle(.red) }
        }
        .padding(20)
        #if os(macOS)
        .frame(width: 520, height: 540)
        #else
        .disabled(preparing).interactiveDismissDisabled(preparing)
        .fullScreenCover(item: $preview) { item in
            ContractSharePreview(original:item.file,load:item.load,content:{ StatementPreview(file:$0,contractShares:$1) })
        }
        #endif
        .environment(\.layoutDirection, .rightToLeft)
        .task {
            defer { loading = false }
            do {
                people = try await load()
                let keys = people.flatMap { $0.payments.keys }
                if let a = keys.min(), let b = keys.max() {
                    options = (a...b).filter { (1...12).contains($0 % 100) }
                }
            } catch { failure = error.localizedDescription }
        }
    }

    @ViewBuilder private func controls(_ person: ContractPaymentPerson) -> some View {
        let start = limited ? from : 0
        let end = limited ? to : 0
        let paid = person.selected(start, end)
        Picker("الفترة", selection: $limited) {
            Text("كل السنوات").tag(false)
            Text("فترة محددة").tag(true)
        }.pickerStyle(.segmented).labelsHidden()
        #if os(iOS)
        .onChange(of: [start, end]) { _, _ in
            if !limited { rememberLimited = false }
            else if !paid.isEmpty && start <= end {
                rememberedFrom = start
                rememberedTo = end
                rememberLimited = true
            }
        }
        #endif
        if limited {
            HStack {
                period("من", $from)
                period("إلى", $to)
            }
        }
        if paid.isEmpty {
            Text(start > end ? "راجع بداية الفترة ونهايتها" : "لا توجد تسديدات معتمدة في هذه الفترة").foregroundStyle(.secondary)
        } else {
            let amount = paid.values.reduce(Decimal.zero,+).formatted(.number.locale(Locale(identifier:"en_US")).precision(.fractionLength(0...8)))
            HStack {
                Text("الأشهر المعتمدة  " + String(paid.count))
                Spacer()
                Text(amount + " د.ع").bold().monospacedDigit()
            }
            #if os(macOS)
            ReportButton(title:"معاينة الكشف",request:.init(kind:"contractPerson",month:month,revision:revision,name:person.name,compare:String(start),entity:String(end)))
                .id([person.name,String(start),String(end)])
            #else
            Button {
                preparing = true
                failure = nil
                Task {
                    defer { preparing = false }
                    do {
                        let file = try await make(person,start,end,false)
                        preview = Preview(file:file,load:{ try await make(person,start,end,true) })
                    }
                    catch { failure = error.localizedDescription }
                }
            } label: {
                Group {
                    if preparing { ProgressView() }
                    else { Label("معاينة الكشف",systemImage:"doc.text.magnifyingglass") }
                }.frame(maxWidth: .infinity)
            }.buttonStyle(.borderedProminent)
            #endif
        }
    }

    private func period(_ label: String, _ selection: Binding<Int>) -> some View {
        VStack(alignment: .leading) {
            Text(label).font(.caption).foregroundStyle(.secondary)
        #if os(iOS)
        CompactFilter(title: label, values: options, selection: selection,
                      reset: (label == "من" ? options.first : options.last) ?? selection.wrappedValue,
                      text: ContractPaymentPerson.label) {
            Label(ContractPaymentPerson.label(selection.wrappedValue), systemImage: "calendar")
                .lineLimit(1).minimumScaleFactor(0.7).frame(minHeight: 44)
        }
        #else
            Picker(label,selection:selection) {
                ForEach(options,id: \.self) { Text(ContractPaymentPerson.label($0)).tag($0) }
            }.labelsHidden().pickerStyle(.menu)
        #endif
        }.frame(maxWidth:.infinity,alignment:.leading)
    }
}

// Keep the original preview ready so switching back needs no disk or payroll work.
struct ContractSharePreview<Document: Identifiable, Content: View>: View {
    let original: Document
    let load: () async throws -> Document
    let content: (Document, Binding<Bool>) -> Content
    @SwiftUI.State private var detailed: Document?
    @SwiftUI.State private var split = false
    @SwiftUI.State private var failure: String?

    var body: some View {
        let loading = split && detailed == nil
        let current = split ? detailed ?? original : original
        content(current, $split)
            .id(current.id)
            .disabled(loading)
            .overlay { if loading { ProgressView("جارٍ تجهيز التفصيل…").padding().background(.regularMaterial,in:RoundedRectangle(cornerRadius:14)) } }
            .task(id: split) {
                guard loading else { return }
                do {
                    let result = try await load()
                    try Task.checkCancellation()
                    detailed = result
                } catch {
                    guard !Task.isCancelled else { return }
                    split = false
                    failure = error.localizedDescription
                }
            }
            .alert("تعذّر عرض التفصيل",isPresented:Binding(get:{ failure != nil },set:{ if !$0 { failure = nil } })) {
                Button("موافق") {}
            } message: { Text(failure ?? "") }
    }
}

// A row opens all approved years immediately. Changing the range replaces the
// preview, so an export can never refer to the previous range.
struct ContractPaymentTarget: Identifiable {
    let name: String
    var id: String { name }
    static func searchKey(_ text: String) -> String {
        ArabicText.matchKey(ArabicText.latinDigits(text))
    }
}

struct ContractDirectPreview: View {
    #if os(macOS)
    typealias Document = PersonDocument
    #else
    typealias Document = StatementPDF
    #endif
    let name: String
    let periods: [Int]
    let make: (Int, Int, Bool) async throws -> Document
    @Environment(\.dismiss) private var dismiss
    @SwiftUI.State private var start = 0
    @SwiftUI.State private var end = 0
    @SwiftUI.State private var document: Document?
    @SwiftUI.State private var failure: String?

    private func period(_ title: String, selection: Binding<Int>, options: [Int]) -> some View {
        #if os(iOS)
        CompactFilter(title: title, values: options, selection: selection,
                      reset: (title == "من" ? options.first : options.last) ?? selection.wrappedValue,
                      text: ContractPaymentPerson.label) {
            Label(title + " " + ContractPaymentPerson.label(selection.wrappedValue), systemImage: "calendar")
                .lineLimit(1).minimumScaleFactor(0.7).frame(minHeight: 44)
        }
        #else
        Menu {
            ForEach(options, id: \.self) { key in
                Button(ContractPaymentPerson.label(key)) { selection.wrappedValue = key }
            }
        } label: {
            Text(title + " " + ContractPaymentPerson.label(selection.wrappedValue)).lineLimit(1).minimumScaleFactor(0.7)
        }.fixedSize(horizontal: false, vertical: true)
        #endif
    }

    var body: some View {
        let from = start, to = end
        VStack(spacing: 0) {
            HStack {
                if from == 0 {
                    Text(name).font(.headline).lineLimit(1)
                        #if os(iOS)
                        .personMenu(name)
                        #endif
                    Spacer()
                    Button("كل السنوات", systemImage: "calendar") {
                        if let first = periods.first, let last = periods.last { start = first; end = last }
                    }.disabled(periods.isEmpty).help("اختيار فترة محددة")
                } else {
                    period("من", selection: $start, options: periods.filter { $0 <= to })
                    period("إلى", selection: $end, options: periods.filter { $0 >= from })
                    Button("الكل") { start = 0; end = 0 }
                }
            }.padding(.horizontal).padding(.vertical, 8)
            Divider()
            Group {
                if let document {
                    ContractSharePreview(original: document, load: { try await make(from, to, true) }) { file, split in
                        #if os(macOS)
                        PersonPreview(item: file, contractShares: split)
                        #else
                        StatementPreview(file: file, contractShares: split)
                        #endif
                    }.id(document.id)
                } else {
                    VStack(spacing: 16) {
                        if let failure { Text(failure).multilineTextAlignment(.center) }
                        else { ProgressView("جارٍ تجهيز التسديدات…") }
                        Button("إغلاق") { dismiss() }
                    }.padding().frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .task(id: [from, to]) {
                document = nil
                failure = nil
                do {
                    let result = try await make(from, to, false)
                    try Task.checkCancellation()
                    document = result
                } catch {
                    if !Task.isCancelled { failure = error.localizedDescription }
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 540, minHeight: 440)
        #endif
        .environment(\.layoutDirection, .rightToLeft)
    }
}
