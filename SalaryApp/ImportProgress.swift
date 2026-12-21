import SwiftUI
import QuartzCore

/// تقدّم الاستيراد (رواتب أو ملاك)، يظهر في مؤشر العمليات أياً كان التبويب.
@MainActor @Observable
final class ImportProgress {
    static let shared = ImportProgress()

    var isActive = false
    var title = ""
    var detail = ""
    /// من 0 إلى 1.
    var fraction: Double = 0

    func begin(_ title: String) {
        self.title = title
        detail = ""
        fraction = 0
        isActive = true
    }

    func end() {
        fraction = 1
        // بدون حركة: الحركة كانت تتأجل أحياناً خلف رسالة النتيجة فيبقى الشريط ظاهراً.
        isActive = false
    }

    /// مرحلة من العمل: [start, end] من الشريط كله، مع وصفها.
    func sink(_ start: Double, _ end: Double, _ detail: String) -> ProgressSink {
        self.detail = detail
        if fraction < start { fraction = start }
        return ProgressSink(start: start, end: end, detail: detail)
    }
}

/// يُمرَّر إلى أعمال الخلفية. يرسل التقدّم إلى الواجهة بحد أقصى نحو 15 مرة في الثانية،
/// حتى لا يُشغل خيط الواجهة أثناء الاستيراد.
nonisolated struct ProgressSink: Sendable {
    let start: Double
    let end: Double
    let detail: String
    private let throttle = Throttle()

    private let report: (@MainActor @Sendable (Double) -> Void)?
    init(start: Double, end: Double, detail: String, report: (@MainActor @Sendable (Double) -> Void)? = nil) {
        self.report = report
        self.start = start
        self.end = end
        self.detail = detail
    }

    /// value من 0 إلى 1 داخل هذه المرحلة.
    func callAsFunction(_ value: Double) {
        let overall = start + (end - start) * min(max(value, 0), 1)
        guard throttle.allow(overall) else { return }
        let detail = detail
        Task { @MainActor in
            if let report { report(overall); return }
            let p = ImportProgress.shared
            if overall > p.fraction { p.fraction = overall }
            p.detail = detail
        }
    }

    /// جزء من هذه المرحلة.
    func sub(_ from: Double, _ to: Double, _ detail: String? = nil) -> ProgressSink {
        ProgressSink(start: start + (end - start) * from, end: start + (end - start) * to, detail: detail ?? self.detail, report: report)
    }

    private final class Throttle: @unchecked Sendable {
        private let lock = NSLock()
        private var last: Double = -1
        private var lastTime: CFTimeInterval = 0

        func allow(_ value: Double) -> Bool {
            lock.lock()
            defer { lock.unlock() }
            let now = CACurrentMediaTime()
            guard value - last >= 0.004, now - lastTime >= 0.066 || value >= 1 else { return false }
            last = value
            lastTime = now
            return true
        }
    }
}
