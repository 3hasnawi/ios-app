import Foundation

func tr(_ arabic: String, _ english: String) -> String { english }
enum BackupError: Error { case sourceChanged }
enum UIBackgroundTaskIdentifier { case invalid, grace }
@MainActor final class UIApplication {
    func beginBackgroundTask(withName name: String, expirationHandler: @escaping () -> Void) -> UIBackgroundTaskIdentifier { .grace }
    func endBackgroundTask(_ id: UIBackgroundTaskIdentifier) {}
    static let shared = UIApplication()
    enum State { case active, background }
    var applicationState = State.active
    var isProtectedDataAvailable = true
    static let protectedDataDidBecomeAvailableNotification = Notification.Name("unlock")
}
@MainActor final class WorkspaceSync { static let shared = WorkspaceSync(); var busy = false }
enum SharedModel {
    struct Health { var restartRequired = false }
    struct Container { struct Context { var hasChanges = false }; let mainContext = Context() }
    static let health = Health(), container = Container()
}
enum RestoreSafety { static let pending = false }
struct BackupSizes {
    let total: Int64 = 500
    let createdAt: Date? = nil
    static func read(_ file: URL) throws -> Self { _ = try Data(contentsOf: file); return Self() }
}
enum BackupFormat { static func removeExport(_ file: URL) { try? FileManager.default.removeItem(at: file) } }
struct ProgressSink {
    let update: @MainActor (Double) -> Void
    init(start: Double, end: Double, detail: String, report: @escaping @MainActor (Double) -> Void) { update = report }
}

@MainActor final class BackupManager {
    static let shared = BackupManager()
    var workSyncStamp = "initial"
    var authorized: UUID?
    var applied = 0
    var remembered = 0
    func authorizeWiFi(_ id: UUID) throws {
        guard authorized == nil, UIApplication.shared.applicationState == .active else { throw BackupError.sourceChanged }
        authorized = id
    }
    func endWiFi(_ id: UUID) { if authorized == id { authorized = nil } }
    func workSyncExport(wifi id: UUID, progress: ProgressSink) async throws -> URL {
        precondition(authorized == id)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data("backup".utf8).write(to: url)
        progress.update(1)
        return url
    }
    func workSyncValidate(_ file: URL, progress: ProgressSink) async throws -> URL {
        if !UIApplication.shared.isProtectedDataAvailable { throw CocoaError(.fileReadNoPermission) }
        guard try Data(contentsOf: file) == Data("backup".utf8) else { throw CocoaError(.fileReadCorruptFile) }
        progress.update(1)
        let dir = file.deletingLastPathComponent().appendingPathComponent("verified")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }
    func workSyncApply(_ folder: URL, expected: String, wifi id: UUID, progress: ProgressSink) async throws -> String {
        guard expected == workSyncStamp, authorized == id else { throw BackupError.sourceChanged }
        progress.update(0.66); progress.update(1); applied += 1
        return expected
    }
    func rememberArchive(_ sizes: BackupSizes) { remembered += 1 }
}

class BGTask {
    var expirationHandler: (() -> Void)?
    var outcomes: [Bool] = []
    func setTaskCompleted(success: Bool) { outcomes.append(success) }
}
final class BGContinuedProcessingTask: BGTask {
    var subtitle = ""
    let progress = Progress(totalUnitCount: 0)
    func updateTitle(_ title: String, subtitle: String) { self.subtitle = subtitle }
}
final class BGContinuedProcessingTaskRequest {
    enum Strategy { case fail }
    var strategy = Strategy.fail
    init(identifier: String, title: String, subtitle: String) {}
}
@MainActor final class BGTaskScheduler {
    static let shared = BGTaskScheduler()
    var launch: ((BGTask) -> Void)?
    var reject = false
    func register(forTaskWithIdentifier id: String, using queue: DispatchQueue?, launchHandler: @escaping (BGTask) -> Void) -> Bool { launch = launchHandler; return true }
    func cancel(taskRequestWithIdentifier id: String) {}
    func submit(_ request: BGContinuedProcessingTaskRequest) throws { if reject { throw CocoaError(.featureUnsupported) } }
}
@MainActor struct WiFiConnection {
    static var connected = false
    static var proceed = false
    func transfer(code: String, file: URL, send: Bool) async throws {
        Self.connected = true
        defer { Self.connected = false; Self.proceed = false }
        while !Self.proceed { try await Task.sleep(for: .milliseconds(2)) }
        if send { precondition(FileManager.default.fileExists(atPath: file.path)) }
        else { try Data("backup".utf8).write(to: file) }
    }
}

enum AppSettings { static let isEnglish = true }
protocol ActivityAttributes { associatedtype ContentState: Codable, Hashable }
struct ActivityContent<State> { let state: State; let staleDate: Date? }
struct ActivityAuthorizationInfo { let areActivitiesEnabled = true }
enum ActivityUIDismissalPolicy { case after(Date) }
@MainActor final class Activity<A: ActivityAttributes> {
    static func request(attributes: A, content: ActivityContent<A.ContentState>, pushType: String?) throws -> Activity<A> {
        Activity<A>()
    }
    func end(_ content: ActivityContent<A.ContentState>, dismissalPolicy: ActivityUIDismissalPolicy) async {}
    func update(_ content: ActivityContent<A.ContentState>) async {}
}

@main struct Checks {
    @MainActor static func main() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        var flow = WiFiTransfer(directory: root)
        let manager = BackupManager.shared
        func start(_ code: String?, send: Bool) -> BGContinuedProcessingTask {
            UIApplication.shared.applicationState = .active
            flow.register()
            flow.start(code: code, send: send)
            precondition(flow.active)
            let task = BGContinuedProcessingTask()
            UIApplication.shared.applicationState = .background
            BGTaskScheduler.shared.launch!(task)
            return task
        }
        func wait(_ until: () -> Bool) async throws {
            for _ in 0..<1000 { if until() { return }; try await Task.sleep(for: .milliseconds(3)) }
            throw CocoaError(.coderInvalidValue)
        }

        let first = start("receive", send: false)
        try await wait { WiFiConnection.connected }
        flow.bytes(60, 100)
        precondition(first.progress.fractionCompleted == 0.3)
        WiFiConnection.proceed = true
        try await wait { !flow.active }
        precondition(first.outcomes == [true] && manager.applied == 1 && !flow.pending)

        let changed = start("receive", send: false)
        try await wait { WiFiConnection.connected }
        manager.workSyncStamp = "edited"
        WiFiConnection.proceed = true
        try await wait { !flow.active }
        precondition(changed.outcomes == [false] && flow.pending && manager.applied == 1)
        flow = WiFiTransfer(directory: root)
        precondition(flow.pending)
        let retry = start(nil, send: false)
        try await wait { !flow.active }
        precondition(retry.outcomes == [true] && manager.applied == 2 && !flow.pending)

        let upload = start("send", send: true)
        try await wait { WiFiConnection.connected }
        WiFiConnection.proceed = true
        try await wait { !flow.active }
        precondition(upload.outcomes == [true] && manager.remembered == 1)

        let cancelled = start("receive", send: false)
        try await wait { WiFiConnection.connected }
        cancelled.expirationHandler?()
        try await wait { !flow.active }
        precondition(cancelled.outcomes == [false] && manager.applied == 2 && manager.authorized == nil && !flow.pending)
        let locked = start("receive", send: false)
        try await wait { WiFiConnection.connected }
        UIApplication.shared.isProtectedDataAvailable = false
        WiFiConnection.proceed = true
        try await wait { flow.status == "Waiting for device unlock" }
        precondition(flow.active && flow.pending && manager.applied == 2)
        UIApplication.shared.isProtectedDataAvailable = true
        NotificationCenter.default.post(name: UIApplication.protectedDataDidBecomeAvailableNotification, object: nil)
        try await wait { !flow.active }
        precondition(locked.outcomes == [true] && manager.applied == 3 && !flow.pending)

        BGTaskScheduler.shared.reject = true
        UIApplication.shared.applicationState = .active
        flow.start(code: "send", send: true)
        try await wait { WiFiConnection.connected }
        precondition(flow.limitedBackgroundTime)
        WiFiConnection.proceed = true
        try await wait { !flow.active }
        precondition(manager.remembered == 2 && !flow.limitedBackgroundTime)
        precondition(TransferActivityState.ContentState(stage: .uploading, bytes: 12, total: 24).fraction == 0.5)
        precondition(TransferActivityState.ContentState(stage: .checking, restoreFraction: 0.75).fraction == 0.75)
        let local = LocalBackupWork.shared
        local.register()
        BGTaskScheduler.shared.reject = false
        local.begin(.restoring)
        let task = BGContinuedProcessingTask()
        BGTaskScheduler.shared.launch!(task)
        let previous = local.sink()
        previous.update(0.42)
        precondition(local.active && task.progress.completedUnitCount == 420)
        var cancelledWork = false
        local.cancelWork = { cancelledWork = true }
        task.expirationHandler?()
        try await wait { cancelledWork }
        do { try local.check(); preconditionFailure("expired restore accepted") } catch is CancellationError {}
        local.finish(success: false)
        precondition(!local.active && task.outcomes == [false])
        local.begin(.preparing)
        previous.update(0.99)
        precondition(local.fraction == nil)
        let second = BGContinuedProcessingTask()
        BGTaskScheduler.shared.launch!(second)
        local.finish(success: true)
        precondition(second.outcomes == [true] && second.progress.completedUnitCount == 1000)
        print("PASS local progress, stale callback isolation, expiration before activation and successful completion")
        print("PASS background Wi-Fi progress, bidirectional transfer, staged import, changed-data review after reopening, device unlock, limited time and expiration")
    }
}
