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
    private static let exportGreen = Color(red: 17/255, green: 70/255, blue: 52/255)
    private static let exportRule = Color(red: 0.85, green: 0.89, blue: 0.87)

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
        VStack(alignment: .leading, spacing: 0) {
            exportHeader
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 7) {
                    if !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Text(Num.digits(name))
                            .font(.title2.bold())
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    ForEach(Array(detailRows.enumerated()), id: \.offset) { _, row in
                        HStack(alignment: .firstTextBaseline, spacing: 12) {
                            Text(row.0).foregroundStyle(.secondary)
                            Spacer(minLength: 0)
                            Text(Num.digits(row.1)).multilineTextAlignment(.trailing)
                        }
                        .font(.subheadline)
                        .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.vertical, 18)
                rule
                Text(tr("الاستقطاعات", "Deductions"))
                    .font(.headline)
                    .padding(.top, 14)
                    .padding(.bottom, 8)
                if lines.isEmpty {
                    Text(tr("لا توجد استقطاعات لهذا الشهر", "No deductions this month"))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                } else {
                    deductionRows
                }
            }
            .padding(.horizontal, 22)
            .padding(.bottom, 18)
        }
        .foregroundStyle(Color(red: 0.10, green: 0.17, blue: 0.15))
        .background(.white)
        .environment(\.colorScheme, .light)
    }

    private var exportHeader: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(Num.digits(month)).font(.subheadline)
            Rectangle().fill(.white.opacity(0.25))
                .frame(height: ReportTableStyle.borderWidth)
                .padding(.vertical, 12)
            Text(tr("صافي الراتب", "Net salary")).font(.subheadline)
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(Money.format(net))
                    .font(.system(size: 37, weight: .bold))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                Text(tr("د.ع", "IQD")).font(.subheadline)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 22)
        .padding(.vertical, 18)
        .foregroundStyle(.white)
        .background(Self.exportGreen)
    }

    private var rule: some View {
        Rectangle().fill(Self.exportRule).frame(height: ReportTableStyle.borderWidth)
    }

    private var deductionRows: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(tr("جهة الاستقطاع", "Deduction entity"))
                Spacer()
                Text(tr("المبلغ (د.ع)", "Amount (IQD)"))
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .padding(.vertical, 6)
            ForEach(Array(lines.enumerated()), id: \.offset) { _, item in
                rule
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(Num.digits(item.title.orDash))
                        if !item.note.isEmpty {
                            Text(Num.digits(item.note)).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Text(Money.format(item.amount)).fontWeight(.semibold).monospacedDigit()
                        .fixedSize(horizontal: true, vertical: false)
                }
                .font(.subheadline)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.vertical, 9)
            }
            rule
            HStack {
                Text(tr("مجموع الاستقطاعات", "Total deductions"))
                Spacer()
                Text(Money.format(total)).monospacedDigit()
            }
            .font(.subheadline.bold())
            .foregroundStyle(Self.exportGreen)
            .padding(.top, 11)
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
