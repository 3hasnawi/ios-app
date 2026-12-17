import SwiftUI

/// The interactive payslip and the neutral image used for copying and export.
struct PayslipDocument: View {
    enum Style { case screen, export }

    struct Line: Hashable {
        let title: String
        let note: String
        let amount: Double?
    }

    let style: Style
    let name: String
    let rank: String
    let workplace: String
    let paymentMethod: String
    let status: String
    let month: String
    let net: Double?
    let lines: [Line]

    static let green = Color(red: 0.06, green: 0.24, blue: 0.18)
    private static let ink = Color(red: 0.055, green: 0.16, blue: 0.20)
    private static let teal = Color(red: 0, green: 0.37, blue: 0.35)
    private static let muted = Color(red: 0.32, green: 0.40, blue: 0.43)

    private var total: Double { lines.reduce(0) { $0 + ($1.amount ?? 0) } }

    private var paymentLabel: String {
        let raw = paymentMethod.trimmingCharacters(in: .whitespacesAndNewlines)
        let value = ArabicText.normalize(raw)
        if value.contains("بطاق") || value.contains("كارت") || value.contains("ماستر") { return tr("بطاقة", "Card") }
        if value.contains("كاش") || value.contains("نقد") { return tr("كاش", "Cash") }
        // الرواتب القديمة قد لا تحفظ طريقة الدفع؛ لا نستنتجها من الحساب أو الرتبة.
        return raw.isEmpty ? tr("غير محدد", "Not specified") : raw
    }

    private var detailRows: [(String, String)] {
        [(tr("الرتبة", "Rank"), rank), (tr("محل العمل", "Workplace"), workplace),
         (tr("نوع الدفع", "Payment type"), paymentLabel)]
            .filter { !$0.1.trimmingCharacters(in: .whitespaces).isEmpty }
    }

    var body: some View {
        if style == .screen { screenSummary } else { document }
    }

    private var screenSummary: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(tr("صافي الراتب · \(month)", "Net salary · \(month)")).font(.subheadline)
                Text(Money.format(net)).font(.title.bold()).monospacedDigit()
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding()
            .foregroundStyle(.white).background(Self.green, in: RoundedRectangle(cornerRadius: 14))
            if !name.trimmingCharacters(in: .whitespaces).isEmpty {
                LabeledContent(tr("الاسم", "Name"), value: name)
            }
            ForEach(Array(detailRows.enumerated()), id: \.offset) { _, row in
                LabeledContent(row.0, value: row.1)
            }
            if !status.isEmpty { Text(status).font(.caption).foregroundStyle(.secondary) }
            Divider()
            Text(tr("استقطاعات الشهر", "Monthly deductions")).font(.headline)
            if lines.isEmpty { Text(tr("لا توجد استقطاعات", "No deductions")).foregroundStyle(.secondary) }
            ForEach(Array(lines.enumerated()), id: \.offset) { _, item in
                VStack(alignment: .leading, spacing: 3) {
                    LabeledContent(item.title, value: Money.format(item.amount)).monospacedDigit()
                    if !item.note.isEmpty { Text(item.note).font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
                }
            }
            if !lines.isEmpty { LabeledContent(tr("مجموع الاستقطاعات", "Total deductions"), value: Money.format(total)).font(.headline) }
        }.padding().background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
    }

    private var document: some View {
        VStack(spacing: 0) {
            exportHeader
            identity
            Rectangle().fill(Self.ink.opacity(0.065)).frame(height: 6)
            deductionRows
        }
        .foregroundStyle(Self.ink)
        .background(.white)
        .environment(\.colorScheme, .light)
    }

    private var exportHeader: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text(tr("صافي الراتب", "Net salary")).font(.system(size: 17, weight: .semibold))
                Spacer()
                Label(Num.digits(month), systemImage: "calendar")
                    .font(.system(size: 13, weight: .medium))
                    .padding(.horizontal, 11).padding(.vertical, 7)
                    .background(.white.opacity(0.12), in: Capsule())
                    .overlay(Capsule().stroke(.white.opacity(0.26), lineWidth: 0.6))
            }
            HStack(alignment: .firstTextBaseline, spacing: 9) {
                Text(Money.format(net))
                    .font(.system(size: 42, weight: .bold, design: .rounded))
                    .monospacedDigit().lineLimit(1).minimumScaleFactor(0.45)
                if net != nil {
                    Text(tr("د.ع", "IQD"))
                        .font(.system(size: 19, weight: .medium)).fixedSize()
                        .foregroundStyle(Color(red: 0.69, green: 0.96, blue: 0.87))
                }
            }
        }
        .padding(.horizontal, 21).padding(.top, 17).padding(.bottom, 22)
        .foregroundStyle(.white)
        .background {
            ZStack {
                LinearGradient(colors: [Color(red: 0.025, green: 0.18, blue: 0.23), Self.teal,
                                        Color(red: 0.02, green: 0.46, blue: 0.39)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                ForEach(0..<14) { i in
                    Ellipse().stroke(.white.opacity(0.105), lineWidth: 0.65)
                        .frame(width: CGFloat(245 + i * 9), height: CGFloat(122 + i * 6))
                        .rotationEffect(.degrees(32)).offset(x: 165, y: 94)
                }
            }
        }
        .clipped()
    }

    private var identity: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !rank.isEmpty {
                HStack(alignment: .top, spacing: 9) {
                    Text(Num.digits(name)).font(.system(size: 20, weight: .bold))
                    Spacer(minLength: 0)
                    if !rank.isEmpty {
                        Text(Num.digits(rank))
                            .font(.system(size: 13, weight: .semibold))
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 11).padding(.vertical, 4)
                            .foregroundStyle(Self.teal)
                            .background(Self.teal.opacity(0.08), in: RoundedRectangle(cornerRadius: 14))
                            .layoutPriority(1)
                    }
                }
            }
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                if !workplace.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Image(systemName: "building.2")
                    Text(Num.digits(workplace))
                }
                Spacer(minLength: 0)
                Image(systemName: "creditcard")
                Text(Num.digits(paymentLabel)).layoutPriority(1)
            }
            .font(.system(size: 14)).foregroundStyle(Self.muted)
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 21).padding(.vertical, 19)
    }

    @ViewBuilder
    private var deductionRows: some View {
        VStack(spacing: 0) {
            HStack {
                Text(tr("استقطاعات الشهر", "Monthly deductions")).font(.system(size: 17, weight: .bold))
                Spacer()
                if !lines.isEmpty {
                    Text(tr("المبلغ بالدينار", "Amount in IQD")).font(.system(size: 12)).foregroundStyle(Self.muted)
                }
            }
            .padding(.bottom, 12)
            if lines.isEmpty {
                Text(tr("لا توجد استقطاعات لهذا الشهر", "No deductions this month"))
                    .font(.system(size: 15)).foregroundStyle(Self.muted)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.bottom, 18)
            }
            ForEach(Array(lines.enumerated()), id: \.offset) { _, item in
                Rectangle().fill(Self.ink.opacity(0.11)).frame(height: 0.55)
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(Num.digits(item.title.orDash))
                        if !item.note.isEmpty {
                            Text(Num.digits(item.note)).font(.system(size: 12)).foregroundStyle(Self.muted)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Text(Money.format(item.amount)).fontWeight(.medium).monospacedDigit()
                        .fixedSize(horizontal: true, vertical: false)
                }
                .font(.system(size: 15)).fixedSize(horizontal: false, vertical: true)
                .padding(.vertical, 11)
            }
        }
        .padding(.horizontal, 21).padding(.top, 18)
        if !lines.isEmpty {
            HStack(alignment: .firstTextBaseline) {
                Text(tr("مجموع الاستقطاعات", "Total deductions")).font(.system(size: 15, weight: .semibold))
                Spacer(minLength: 0)
                Text(Money.format(total)).monospacedDigit().font(.system(size: 18, weight: .bold))
                    .lineLimit(1).minimumScaleFactor(0.7).layoutPriority(1)
                Text(tr("د.ع", "IQD")).font(.system(size: 13, weight: .semibold)).fixedSize()
            }
            .foregroundStyle(Self.teal)
            .padding(.horizontal, 13).padding(.vertical, 13)
            .background(Self.teal.opacity(0.085), in: RoundedRectangle(cornerRadius: 12))
            .padding(.horizontal, 9).padding(.top, 3).padding(.bottom, 10)
        }
    }
}

extension PayslipDocument {
    /// من سجل الرواتب (واختيارياً سجل الملاك).
    init(style: Style, employee: Employee, staff: StaffMember? = nil, deductions: [Deduction]) {
        self.init(
            style: style,
            name: employee.name,
            rank: employee.rank.isEmpty ? (staff?.rank ?? "") : employee.rank,
            workplace: employee.workplace.isEmpty ? (staff?.workplace ?? "") : employee.workplace,
            paymentMethod: employee.details["طريقة الدفع"] ?? "",
            status: staff?.status ?? "",
            month: employee.month,
            net: employee.netSalary,
            lines: deductions.map { Line(title: $0.title, note: $0.note, amount: $0.amount) }
        )
    }
}
