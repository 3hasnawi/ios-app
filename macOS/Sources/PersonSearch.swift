import SwiftUI

struct PersonMatch: Identifiable, Sendable {
    let id: String
    let name: String
    var detail = ""
    var service = ""
    var lookups = [PersonLookup]()
    var leave = [DeskLine]()
    var sources = Set<Desk>()
    static let categories: [Desk] = [.salary, .deduction, .people, .trust, .leave]

    static func directory(_ snapshot: PayrollSnapshot) throws -> [Self] {
        var names = [String: Self]()
        for seed in try snapshot.personSeeds() {
            try Task.checkCancellation()
            // Same identity normalization as PersonProfiles.Key in the report engine.
            let key = ArabicText.matchKey(seed.name)
            guard !key.isEmpty else { continue }
            var entry = names[key] ?? Self(id: key, name: seed.name)
            // A profile cannot disambiguate multiple roster entries with the same name.
            if seed.source == .people {
                entry.service = entry.sources.contains(.people) ? "" : seed.status
            }
            entry.sources.insert(seed.source)
            if entry.detail.isEmpty || seed.source == .people {
                entry.detail = [seed.rank,seed.place].filter { !$0.isEmpty }.joined(separator: " · ")
            }
            if seed.source == .leave { entry.leave += seed.leave }
            names[key] = entry
        }
        let lookups=try snapshot.fetchPersonLookups?() ?? snapshot.extra.personLookups
        for (name,keys) in lookups {
            try Task.checkCancellation()
            names[ArabicText.matchKey(name)]?.lookups.append(contentsOf:keys)
        }
        return names.values.sorted { $0.id < $1.id }
    }

    static func find(_ text: String, in names: [Self], source: Desk?) throws -> [Self] {
        let term = ArabicText.matchKey(text)
        let fieldTerm=PersonLookup.normalize(text)
        let numeric=fieldTerm.contains(where:{$0.isNumber})
        guard !term.isEmpty else { return [] }
        let parts = ArabicText.normalize(text).split(separator: " ").map(String.init)
        var ranked = [[Self]](repeating: [], count: 4)
        for var person in names {
            try Task.checkCancellation()
            if let source, !person.sources.contains(source) { continue }
            var rank=4
            if person.id == term { rank = 0 }
            else if person.id.hasPrefix(term) { rank = 1 }
            else if person.id.contains(term) { rank = 2 }
            else if parts.count > 1 && parts.allSatisfy({ person.id.contains($0) }) { rank = 3 }
            var hit:PersonLookup?
            if rank > 0 && !fieldTerm.isEmpty {
                for item in person.lookups {
                    if item.field == .mother && numeric { continue }
                    if item.field == .job && !numeric { continue }
                    let score = item.key == fieldTerm ? 0 : item.key.hasPrefix(fieldTerm) ? 1 : item.key.contains(fieldTerm) ? 2 : 4
                    if score < rank || (score == rank && hit?.field == .iban && item.field == .job) {
                        rank=score
                        hit=item
                    }
                }
            }
            guard rank < ranked.count else {continue}
            if let hit {
                let reason = switch hit.field {
                case .job: "الرقم الوظيفي"
                case .mother: "اسم الأم"
                case .iban: "الآيبان •••• " + hit.key.suffix(4)
                }
                person.detail = person.detail.isEmpty ? reason : reason + " · " + person.detail
            }
            if ranked[rank].count < 51 { ranked[rank].append(person) }
        }
        return Array(ranked.joined().prefix(51))
    }
}

struct PersonSearch: View {
    let snapshot: PayrollSnapshot
    @Binding var directory: [PersonMatch]?
    let close: () -> Void
    let open: (PersonMatch, Desk?) -> Void
    @State private var text = ""
    @State private var scope = 0
    @State private var cursor = 0
    @State private var matches = [PersonMatch]()
    @State private var completed: Filter?
    @State private var failed = false
    @State private var retry = 0
    @FocusState private var typing: Bool
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.accessibilityReduceTransparency) private var opaque
    private struct Filter: Equatable {
        let term: String
        let scope: Int
        let loaded: Bool
    }
    private var filter: Filter {
        Filter(term: text.trimmingCharacters(in: .whitespacesAndNewlines), scope: scope, loaded: directory != nil)
    }
    private var source: Desk? { scope == 0 ? nil : PersonMatch.categories[scope-1] }
    private var ready: Bool { completed == filter && !filter.term.isEmpty }
    private var visibleCount: Int { min(matches.count,50) }

    var body: some View {
        GeometryReader { bounds in
            let width = min(640, max(300, bounds.size.width - 48))
            let step = min(60, max(0,width-210) / CGFloat(PersonMatch.categories.count))
            let top = min(90, max(16,bounds.size.height * 0.11))
            ZStack(alignment: .top) {
                Color.black.opacity(0.19).contentShape(Rectangle()).onTapGesture(perform:close)
                VStack(spacing: 10) {
                    HStack(spacing: 0) {
                        field.frame(width: width - (scope == 0 ? 0 : step * CGFloat(PersonMatch.categories.count)),height: 59)
                            .background { surface(Capsule()) }
                        ForEach(PersonMatch.categories.indices,id: \.self) { n in
                            let desk = PersonMatch.categories[n]
                            Button { select(scope == n+1 ? 0 : n+1) } label: {
                                Image(systemName: desk.icon).font(.system(size: 21,weight: .medium))
                                    .foregroundStyle(scope == n+1 ? Color.white : .primary)
                                    .frame(width:min(step,54),height:min(step,54))
                                    .background { surface(Circle(),active: scope == n+1) }
                                    .contentShape(Circle())
                            }
                            .buttonStyle(.plain).focusable(false).help(desk.title).accessibilityLabel(desk.title)
                            .scaleEffect(scope == 0 ? 0.55 : 1).opacity(scope == 0 ? 0 : 1)
                            .frame(width: scope == 0 ? 0 : step,alignment: .trailing)
                            .allowsHitTesting(scope != 0).accessibilityHidden(scope == 0)
                        }
                    }
                    .animation(reduced ? nil : .spring(duration:0.34,bounce:0.07),value:scope)
                    if failed || !filter.term.isEmpty {
                        results(maxHeight: max(120,bounds.size.height-top-98))
                            .frame(width:width).background { surface(RoundedRectangle(cornerRadius:22)) }
                    }
                }.frame(width:width).padding(.top,top)
            }
        }
        .background(PersonSearchKeys(handle: key))
        .task { await Task.yield(); typing = true }
        .task(id:retry) {
            guard directory == nil else {return}
            let job = Task.detached(priority:.userInitiated) { [snapshot] in try PersonMatch.directory(snapshot) }
            do {
                let found = try await withTaskCancellationHandler { try await job.value } onCancel: { job.cancel() }
                if !Task.isCancelled { directory = found }
            } catch { if !Task.isCancelled { failed = true } }
        }
        .task(id:filter) { await lookup(filter) }
        .onExitCommand(perform:close)
    }

    @ViewBuilder private func surface<S: Shape>(_ shape: S, active: Bool = false) -> some View {
        Group {
            if opaque {
                shape.fill(active ? DeskPalette.solidAccent : DeskPalette.paper)
            } else if #available(macOS 26, *) {
                shape.fill(active ? DeskPalette.solidAccent.opacity(0.9) : DeskPalette.paper.opacity(0.62))
                    .glassEffect(.regular, in:shape)
            } else {
                shape.fill(.regularMaterial).overlay(shape.fill(active ? DeskPalette.solidAccent : .clear))
            }
        }
        .overlay(shape.stroke(.primary.opacity(0.12),lineWidth:0.7))
        .shadow(color:.black.opacity(0.2),radius:14,y:5)
    }

    private var field: some View {
        HStack(spacing:12) {
            Button { select(scope == 0 ? 1 : 0) } label: {
                Image(systemName:"magnifyingglass").font(.system(size:24,weight:.medium)).foregroundStyle(.secondary)
            }.buttonStyle(.plain).focusable(false).help("تصفية حسب المصدر").accessibilityLabel("تصفية حسب المصدر")
            TextField(scope == 0 ? "الاسم، اسم الأم، الرقم الوظيفي أو الآيبان" : "بحث في السجلات",text:$text)
                .multilineTextAlignment(.trailing).environment(\.layoutDirection,.leftToRight)
                .textFieldStyle(.plain).focused($typing)
                .font(.system(size:22)).accessibilityLabel("ابحث بالاسم أو اسم الأم أو الرقم الوظيفي أو الآيبان")
            if !text.isEmpty {
                Button { text="";typing=true } label:{Image(systemName:"xmark.circle.fill").foregroundStyle(.secondary)}
                    .buttonStyle(.plain).focusable(false).accessibilityLabel("مسح البحث")
            }
            if let source {
                Button(source == .leave ? "الإجازات" : source.title) { select(0) }.buttonStyle(.plain).focusable(false)
                    .font(.caption.bold()).foregroundStyle(DeskPalette.accent).fixedSize()
            } else if text.isEmpty {
                Button("كل السجلات") { select(1) }.buttonStyle(.plain).focusable(false)
                    .foregroundStyle(.secondary).help("استخدم السهم الأيسر لتحديد المصدر")
            }
        }.padding(.horizontal,21)
    }

    @ViewBuilder private func results(maxHeight:CGFloat) -> some View {
        if failed {
            HStack {
                Text("تعذّر تحميل أسماء المنتسبين")
                Button("إعادة المحاولة"){failed=false;retry+=1}
            }.padding()
        } else if !ready {
            HStack {ProgressView().controlSize(.small);Text("جارٍ البحث في جميع الأشهر…")}.padding()
        } else if matches.isEmpty {
            Text("لا يوجد تطابق في \(source?.title ?? "السجلات")").padding()
        } else {
            VStack(spacing:0) {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing:2) {
                            ForEach(Array(matches.prefix(50).enumerated()),id:\.element.id){ n,person in
                                Button { open(person,source) } label: {
                                    HStack(spacing:12) {
                                        Image(systemName:"person.fill").foregroundStyle(DeskPalette.teal)
                                            .frame(width:36,height:36).background(DeskPalette.teal.opacity(0.13),in:Circle())
                                        VStack(alignment:.leading,spacing:3) {
                                            HStack(spacing:8) {
                                                Text(person.name).font(.system(size:15,weight:.semibold))
                                                    .help(person.name)
                                                if let status = ServiceStatus(summary:person.service) {
                                                    ServiceBadge(status:status,compact:true)
                                                        .frame(maxWidth:145,alignment:.leading)
                                                        .fixedSize(horizontal:true,vertical:false)
                                                        .help(status.title)
                                                }
                                            }
                                            if !person.detail.isEmpty {Text(person.detail).font(.caption).foregroundStyle(.secondary)}
                                        }.lineLimit(1)
                                        Spacer(minLength:4)
                                        ForEach(PersonMatch.categories.filter{person.sources.contains($0)}) { desk in
                                            Image(systemName:desk.icon).foregroundStyle(.secondary).help(desk.title).accessibilityLabel(desk.title)
                                        }
                                        Image(systemName:"return").opacity(cursor == n ? 1 : 0)
                                    }
                                    .padding(.horizontal,12).frame(height:55)
                                    .background(cursor == n ? DeskPalette.selected : .clear,in:RoundedRectangle(cornerRadius:13))
                                    .contentShape(Rectangle())
                                }.buttonStyle(.plain).focusable(false).id(n)
                                .accessibilityAddTraits(cursor == n ? .isSelected : [])
                            }
                        }.padding(8)
                    }.frame(height:min(maxHeight-38,CGFloat(visibleCount)*57+14))
                    .onChange(of:cursor){_,n in proxy.scrollTo(n)}
                }
                Divider()
                HStack {
                    Text(matches.count > 50 ? "أول ٥٠ نتيجة • أكمل البحث للتحديد" : "جميع الأشهر")
                    Spacer()
                    Text("↑ ↓  تنقّل     ↵  فتح الملف     esc  رجوع")
                }.font(.caption).foregroundStyle(.secondary).padding(.horizontal,18).frame(height:36)
            }
        }
    }

    private func select(_ n:Int) { scope=n;typing=true }
    private func key(_ code:UInt16) -> Bool {
        switch code {
        case 53: if scope == 0 {close()} else {select(0)}
        case 123,124,48:
            let next = code == 48 ? (scope+1) % (PersonMatch.categories.count+1) : scope+(code == 123 ? 1 : -1)
            guard (0...PersonMatch.categories.count).contains(next) else {return false}
            select(next)
        case 125,126:
            if ready { cursor=max(0,min(visibleCount-1,cursor+(code == 125 ? 1 : -1))) }
        case 36,76:
            if ready && matches.indices.contains(cursor) {open(matches[cursor],source)}
        default: return false
        }
        return true
    }

    private func lookup(_ input:Filter) async {
        completed=nil; cursor=0; matches=[]
        guard let directory,!input.term.isEmpty else {return}
        let source=self.source
        let job=Task.detached(priority:.userInitiated) {
            try await Task.sleep(for:.milliseconds(80))
            return try PersonMatch.find(input.term,in:directory,source:source)
        }
        let found = try? await withTaskCancellationHandler {try await job.value} onCancel:{job.cancel()}
        guard !Task.isCancelled,filter == input,let found else {return}
        matches=found; completed=input
    }
}

private struct PersonSearchKeys:NSViewRepresentable {
    let handle:(UInt16)->Bool
    final class Anchor:NSView {
        var monitor:Any?
        var handle:((UInt16)->Bool)?
    }
    func makeNSView(context:Context)->Anchor {
        let view=Anchor()
        view.monitor=NSEvent.addLocalMonitorForEvents(matching:.keyDown) { [weak view] event in
            guard let view,let window=view.window,window.isKeyWindow,event.window === window,
                  window.attachedSheet==nil,
                  event.modifierFlags.intersection([.command,.option,.control,.shift]).isEmpty,
                  (window.firstResponder as? NSTextView)?.hasMarkedText() != true else{return event}
            return view.handle?(event.keyCode)==true ? nil:event
        }
        return view
    }
    func updateNSView(_ view:Anchor,context:Context){view.handle=handle}
    static func dismantleNSView(_ view:Anchor,coordinator:()){
        if let monitor=view.monitor {NSEvent.removeMonitor(monitor)}
        view.handle=nil
    }
}
