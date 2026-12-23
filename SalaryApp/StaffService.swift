import SwiftUI

// Presentation only. Never infer a service state from payroll or deductions.
struct StaffService {
    enum State { case current, retired, resigned, deceased, absent, dismissed, other }
    let state: State
    let labels: [String]

    init(_ status: String) {
        let key = ArabicText.normalize(status)

        let dismissal = ["طرد","الطرد","مطرود","مطروده","المطرود","المطروده","تم طرده","تم طردها"]
        if dismissal.contains(where: { key == $0 || key.hasPrefix($0 + " ") }) {
            state = .dismissed
            labels = ["تاريخ الطرد", "تاريخ طرده", "تاريخ الطرد من الخدمة"]
        } else if key.hasPrefix("هارب") || key.hasPrefix("هروب") || key == "الهروب" || key == "الهارب" || key.hasPrefix("فار من الخدمه") {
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
    }

    func tint(_ scheme: ColorScheme) -> Color {
        switch state {
        case .current: scheme == .dark ? .green : Color(red:0.02,green:0.42,blue:0.20)
        case .retired, .resigned, .deceased, .absent, .dismissed: scheme == .dark ? Color(red:1,green:0.45,blue:0.43) : Color(red:0.76,green:0.10,blue:0.13)
        case .other: .secondary
        }
    }
}
