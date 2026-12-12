import ActivityKit
import BackgroundTasks
import SwiftUI

/// When iOS cannot grant continued processing, report the available execution time through ActivityKit.
@MainActor
final class BackupFallbackActivity {
    private var activity: Activity<TransferActivityState>?
    private var tail: Task<Void, Never>?
    private var lastUpdate = Date.distantPast
    private var lastStage: TransferActivityState.Stage?

    func start(upload: Bool) {
        guard UIApplication.shared.applicationState == .active, ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        let attributes = TransferActivityState(id: UUID(), operation: upload ? .upload : .download, english: AppSettings.isEnglish)
        activity = try? Activity.request(attributes: attributes, content: .init(state: .init(stage: .preparing), staleDate: .now.addingTimeInterval(90)), pushType: nil)
        lastUpdate = .distantPast
        lastStage = nil
    }

    func update(_ stage: TransferActivityState.Stage, fraction: Double?) {
        guard let activity else { return }
        let terminal = stage == .done || stage == .failed
        guard terminal || lastStage != stage || Date().timeIntervalSince(lastUpdate) >= 3 else { return }
        lastUpdate = .now
        lastStage = stage
        let state = TransferActivityState.ContentState(stage: stage, restoreFraction: fraction)
        let content = ActivityContent(state: state, staleDate: .now.addingTimeInterval(90))
        let before = tail
        tail = Task {
            await before?.value
            if terminal { await activity.end(content, dismissalPolicy: .after(.now.addingTimeInterval(8))) }
            else { await activity.update(content) }
        }
        if terminal { self.activity = nil }
    }
}

@Observable @MainActor
final class LocalBackupWork {
    static let shared = LocalBackupWork()
    private let identifier = (Bundle.main.bundleIdentifier ?? "com.example.SalaryApp") + ".local.transfer"
    private let fallback = BackupFallbackActivity()
    private var registered = false
    private var session: UUID?
    @ObservationIgnored var cancelWork: (() -> Void)?
    private var expired = false
    private var systemTask: BGContinuedProcessingTask?
    private var grace = UIBackgroundTaskIdentifier.invalid
    private(set) var stage = TransferActivityState.Stage.preparing
    private(set) var fraction: Double?
    var active: Bool { session != nil }
    var title: String {
        guard stage == .preparing else { return stage.label(english: AppSettings.isEnglish) }
        switch fraction ?? 0 {
        case ..<0.31: return tr("تجهيز الرواتب", "Preparing payroll")
        case ..<0.37: return tr("تجهيز الاستقطاعات", "Preparing deductions")
        case ..<0.43: return tr("تجهيز الملاك", "Preparing staff")
        case ..<0.48: return tr("تجهيز الكتب والسجلات", "Preparing documents and records")
        case ..<0.7962: return tr("ضغط النسخة", "Compressing backup")
        case ..<0.99: return tr("التحقق من سلامة النسخة", "Checking backup integrity")
        default: return tr("تجهيز الحفظ في الملفات", "Preparing to save in Files")
        }
    }

    func register() {
        registered = BGTaskScheduler.shared.register(forTaskWithIdentifier: identifier, using: .main) { raw in
            MainActor.assumeIsolated {
                guard let task = raw as? BGContinuedProcessingTask, let id = self.session, !self.expired else {
                    raw.setTaskCompleted(success: false)
                    return
                }
                self.systemTask = task
                task.progress.totalUnitCount = 1000
                task.progress.completedUnitCount = Int64((self.fraction ?? 0) * 1000)
                task.expirationHandler = { Task { @MainActor in self.expire(id) } }
            }
        }
    }

    func begin(_ stage: TransferActivityState.Stage) {
        let id = UUID()
        session = id
        expired = false
        self.stage = stage
        fraction = nil
        let request = BGContinuedProcessingTaskRequest(identifier: identifier, title: tr("النسخ الاحتياطي", "Backup"), subtitle: title)
        request.strategy = .fail
        if registered, (try? BGTaskScheduler.shared.submit(request)) != nil { return }
        fallback.start(upload: stage == .preparing)
        fallback.update(stage, fraction: nil)
        grace = UIApplication.shared.beginBackgroundTask(withName: "Local backup") {
            Task { @MainActor in self.expire(id) }
        }
    }

    private func expire(_ id: UUID) {
        guard session == id else { return }
        expired = true
        cancelWork?()
        release(success: false)
    }

    func check() throws { if expired { throw CancellationError() } }

    func sink() -> ProgressSink {
        let id = session
        return ProgressSink(start: 0, end: 1, detail: "") { value in
            guard let id, self.session == id, !self.expired else { return }
            self.fraction = min(0.99, max(self.fraction ?? 0, value))
            if let task = self.systemTask, self.stage == .preparing, task.subtitle != self.title {
                task.updateTitle(tr("النسخ الاحتياطي", "Backup"), subtitle: self.title)
            }
            self.systemTask?.progress.completedUnitCount = Int64((self.fraction ?? 0) * 1000)
            self.fallback.update(self.stage, fraction: self.fraction)
        }
    }

    private func release(success: Bool) {
        systemTask?.expirationHandler = nil
        if success { systemTask?.progress.completedUnitCount = 1000 }
        systemTask?.setTaskCompleted(success: success)
        systemTask = nil
        BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: identifier)
        fallback.update(success ? .done : .failed, fraction: nil)
        if grace != .invalid { UIApplication.shared.endBackgroundTask(grace); grace = .invalid }
    }

    func finish(success: Bool) {
        if !expired { release(success: success) }
        session = nil
        cancelWork = nil
    }
}
