import SwiftUI

// Display-only filtering. Keep identifiers with leading zeros and nonzero fractions intact.
enum ProfileDisplay {
    static func value(_ raw: String?) -> String? {
        guard let text = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        var digits = ArabicText.latinDigits(text).filter { !$0.isWhitespace && $0.unicodeScalars.first?.properties.generalCategory != .format }
        if ["", "-", "–", "—", "لايوجد", "غيرمتوفر", "غيرمسجل", "null", "n/a"].contains(digits.lowercased()) { return nil }
        for unit in ["د.ع.", "د.ع", "دينار", "IQD", "%", "٪"] where digits.hasSuffix(unit) {
            digits.removeLast(unit.count)
        }
        if digits.contains("0"), digits.allSatisfy({ "0.,٫٬+-−/()".contains($0) }) { return nil }
        return text
    }

    static func label(_ raw: String) -> String {
        raw.split(whereSeparator: { $0 == "_" || $0.isWhitespace }).joined(separator: " ")
    }

    static func key(_ raw: String) -> String {
        ArabicText.matchKey(label(raw).replacingOccurrences(of: "/", with: " "))
    }
}

struct ServiceStatus {
    enum State { case current, retired, resigned, deceased, absent, other }
    let title: String
    let state: State
    let date: String?
    let dateKeys: Set<String>
    static let statusKeys = Set(["الحالة الوظيفية", "حالة المنتسب", "حالة العمل", "حالة الخدمة"].map(ProfileDisplay.key))

    init?(_ staff: PersonFile.Staff) {
        let fields = staff.sections.lazy.flatMap(\.fields)
        let fallback = fields.first { Self.statusKeys.contains(ProfileDisplay.key($0.label)) && ProfileDisplay.value($0.value) != nil }
        guard let status = ProfileDisplay.value(staff.status) ?? ProfileDisplay.value(fallback?.value) else { return nil }
        self.init(title:status, fields:fields)
    }

    init?(summary: String) {
        guard let title = ProfileDisplay.value(summary) else { return nil }
        self.init(title:title, fields:[PersonFile.Field]())
    }

    private init(title status: String, fields: some Sequence<PersonFile.Field>) {
        title = status
        let key = ArabicText.normalize(status)
        let labels: [String]
        if key.hasPrefix("هارب") || key.hasPrefix("هروب") || key == "الهروب" || key == "الهارب" || key.hasPrefix("فار من الخدمه") {
            state = .absent
            labels = ["تاريخ الهروب", "تاريخ هروبه", "تاريخ الهروب من الخدمة", "تاريخ وقوع الهروب"]
        } else if key.hasPrefix("متقاعد") || key.hasPrefix("تقاعد") || key == "التقاعد" || key == "المتقاعد" ||
                    (key.contains("تقاعد") && (key.hasPrefix("محال") || key.hasPrefix("احاله"))) {
            state = .retired
            labels = ["تاريخ التقاعد", "تاريخ الإحالة إلى التقاعد", "تاريخ الاحالة على التقاعد", "تاريخ الاحالة للتقاعد", "تاريخ احالته الى التقاعد", "تاريخ الإحالة"]
        } else if key.hasPrefix("مستقيل") || key.hasPrefix("استقاله") || key == "الاستقاله" || key == "المستقيل" {
            state = .resigned
            labels = ["تاريخ الاستقالة", "تاريخ قبول الاستقالة"]
        } else if key.hasPrefix("متوف") || key.hasPrefix("المتوف") || ["وفاه","الوفاه","توفي"].contains(key) {
            state = .deceased
            labels = []
        } else if key.hasPrefix("مستمر") || key == "بالخدمه" || key == "علي راس الخدمه" {
            state = .current
            labels = []
        } else {
            state = .other
            labels = []
        }
        let ordered = (labels.isEmpty ? [] : labels + ["تاريخ الحالة الوظيفية", "تاريخ حالة المنتسب", "تاريخ الحالة", "تاريخ حالة الخدمة"]).map(ProfileDisplay.key)
        dateKeys = Set(ordered)
        var dates = [String:String]()
        if !ordered.isEmpty {
            for field in fields {
                let key = ProfileDisplay.key(field.label)
                if dateKeys.contains(key), dates[key] == nil { dates[key] = ProfileDisplay.value(field.value) }
            }
        }
        date = ordered.compactMap { dates[$0] }.first
    }

    func tint(_ scheme: ColorScheme) -> Color {
        switch state {
        case .current: scheme == .dark ? .green : Color(red:0.02,green:0.42,blue:0.20)
        case .retired, .resigned, .deceased, .absent: scheme == .dark ? Color(red:1,green:0.45,blue:0.43) : Color(red:0.76,green:0.10,blue:0.13)
        case .other: .secondary
        }
    }
}

struct ServiceBadge: View {
    let status: ServiceStatus
    var compact = false
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        VStack(spacing: 4) {
            HStack(spacing: 6) {
                Circle().fill(status.tint(scheme)).frame(width: compact ? 6 : 7,height: compact ? 6 : 7)
                Text(status.title).font(compact ? .caption.bold() : .callout.bold())
                    .lineLimit(compact ? 1 : nil).fixedSize(horizontal: false,vertical: true)
            }
            if !compact, let date = status.date {
                Text(date).monospacedDigit().font(.callout.weight(.medium))
                    .environment(\.layoutDirection,.leftToRight).textSelection(.enabled)
            }
        }
        .foregroundStyle(status.tint(scheme))
        .padding(.horizontal,compact ? 8 : 13).padding(.vertical,compact ? 3 : 7)
        .background(status.tint(scheme).opacity(0.11),in:RoundedRectangle(cornerRadius:13))
        .accessibilityElement(children:.combine)
    }
}

struct PersonFieldGrid: View {
    let fields: [PersonFile.Field]
    var minimum: CGFloat = 215

    var body: some View {
        LazyVGrid(columns:[GridItem(.adaptive(minimum:minimum),spacing:10,alignment:.topLeading)],alignment:.leading,spacing:10) {
            ForEach(fields.indices,id:\.self) { n in
                let field = fields[n]
                let iban = field.label.uppercased() == "IBAN" || ProfileDisplay.key(field.label).contains("ايبان")
                VStack(alignment:.leading,spacing:5) {
                    HStack(spacing:6) {
                        Text(field.label).font(.callout.weight(.medium)).foregroundStyle(.secondary)
                        if iban {
                            Button {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(field.value,forType:.string)
                            } label:{ Image(systemName:"doc.on.doc") }
                            .buttonStyle(.borderless).help("نسخ الآيبان").accessibilityLabel("نسخ الآيبان")
                        }
                    }
                    Text(field.value).font(.system(size:14,weight:.semibold)).monospacedDigit()
                        .lineLimit(iban ? 1:nil).minimumScaleFactor(iban ? 0.7:1)
                        .fixedSize(horizontal:false,vertical:true).textSelection(.enabled)
                }
                .padding(.horizontal,13).padding(.vertical,10)
                .frame(maxWidth:.infinity,minHeight:62,alignment:.leading)
                .background(.quaternary.opacity(0.6),in:RoundedRectangle(cornerRadius:11))
            }
        }.frame(maxWidth:.infinity,alignment:.leading)
    }
}

extension PersonFile.Field {
    static func visible(_ label:String,_ raw:String?) -> Self? {
        guard let value=ProfileDisplay.value(raw) else {return nil}
        return Self(label:ProfileDisplay.label(label),value:value)
    }
}

struct RosterFields: View {
    let member: PersonFile.Staff
    var body: some View {
        let primary = [
            ("الاسم",member.name), ("اسم الأم",member.mother), ("الرتبة",member.rank),
            ("الرقم الإحصائي",member.stat), ("الرقم الموحّد",member.unified), ("محل العمل",member.workplace)
        ].compactMap { PersonFile.Field.visible($0.0,$0.1) }
        let status = ServiceStatus(member)
        if !primary.isEmpty { PersonFieldGrid(fields:primary) }
        ForEach(member.sections.indices,id:\.self) { index in
            let section=member.sections[index]
            let fields=section.fields.compactMap { field -> PersonFile.Field? in
                guard let item=PersonFile.Field.visible(field.label,field.value) else {return nil}
                let key=ProfileDisplay.key(item.label)
                if ServiceStatus.statusKeys.contains(key), item.value == status?.title {return nil}
                if status?.dateKeys.contains(key) == true, item.value == status?.date {return nil}
                if primary.contains(where:{$0.value==item.value && ProfileDisplay.key($0.label)==key}) {return nil}
                return item
            }
            if !fields.isEmpty {
                if let title=ProfileDisplay.value(section.title) {
                    Text(ProfileDisplay.label(title)).font(.headline).padding(.top,4)
                }
                PersonFieldGrid(fields:fields)
            }
        }
    }
}
