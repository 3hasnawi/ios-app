import ActivityKit
import BackgroundTasks
import CryptoKit
import Foundation
import Network
import SwiftUI

struct DriveTransferPlan: Codable {
    let url: URL
    let name, sha, folder, marker, etag, previous, revision, generation: String
    let size, at: Int64
    var fields: [String: Any] {
        ["url": url.absoluteString, "name": name, "sha": sha, "folder": folder, "marker": marker, "etag": etag,
         "previous": previous, "revision": revision, "generation": generation, "size": size, "at": at]
    }
}

private struct DriveJob: Codable {
    enum Step: String, Codable { case prepare, transfer, publish, verify, install, ack }
    var id = UUID()
    var upload: Bool
    // لتمييز العمليات التلقائية من النسخة التجريبية عند قراءة السجل القديم.
    var automatic: Bool? = nil
    var head, revision, stamp: String
    var step: Step = .prepare
    var checkedSHA: String?
    var plan: DriveTransferPlan?
    var offset: Int64 = 0
    var transaction: String?
    var error: String?
    var needsReview = false
}

@Observable @MainActor
final class DriveTransfer: NSObject, @preconcurrency URLSessionDownloadDelegate, @preconcurrency URLSessionDataDelegate {
    static let shared = DriveTransfer()
    static let sessionID = "com.example.SalaryApp.oneDriveTransfer"
    static let refreshID = "com.example.SalaryApp.oneDriveRefresh"
    private var job: DriveJob?
    private(set) var state = TransferActivityState.ContentState(stage: .preparing)
    private(set) var title = ""
    var detailPresented = false
    var hasJob: Bool { job != nil || storageError != nil }
    var visible: Bool { hasJob || state.stage == .done || state.stage == .failed || state.stage == .review }
    var message: String? { storageError ?? job?.error }
    var review: Bool { job?.needsReview == true }
    var canDiscard: Bool { job?.error != nil && !pumping }
    private var storageError: String?
    @ObservationIgnored private var pumping = false
    @ObservationIgnored private var repeatPump = false
    @ObservationIgnored var backgroundCompletion: (() -> Void)?
    @ObservationIgnored private var activity: Activity<TransferActivityState>?
    @ObservationIgnored private var activityTail: Task<Void, Never>?
    @ObservationIgnored private var pendingActivityUpdate: Task<Void, Never>?
    @ObservationIgnored private var lastActivityUpdate = Date.distantPast
    @ObservationIgnored private var usedResumeTask: Int?
    @ObservationIgnored private var networkMonitor: NWPathMonitor?
    @ObservationIgnored private var files = FileManager.default
    private var root: URL { URL.applicationSupportDirectory.appendingPathComponent("OneDriveTransfer", isDirectory: true) }
    private var journal: URL { root.appendingPathComponent("operation.json") }
    @ObservationIgnored private lazy var session: URLSession = {
        let config = URLSessionConfiguration.background(withIdentifier: Self.sessionID)
        config.sessionSendsLaunchEvents = true
        config.isDiscretionary = false
        config.waitsForConnectivity = true
        config.urlCache = nil
        config.httpShouldSetCookies = false
        return URLSession(configuration: config, delegate: self, delegateQueue: .main)
    }()

    override init() {
        super.init()
        UserDefaults.standard.removeObject(forKey: "oneDriveBackgroundSync")
        reconnectJournal()
    }
    private func reconnectJournal() {
        guard job == nil, files.fileExists(atPath: journal.path) else { return }
        do {
            let saved = try JSONDecoder().decode(DriveJob.self, from: Data(contentsOf: journal))
            if saved.automatic == true {
                try clear(saved)
                storageError = nil
                Task {
                    for task in await session.allTasks where task.taskDescription == saved.id.uuidString { task.cancel() }
                    for activity in Activity<TransferActivityState>.activities where activity.attributes.id == saved.id {
                        await activity.end(nil, dismissalPolicy: .immediate)
                    }
                }
                return
            }
            job = saved
            storageError = nil
            attachActivity(saved)
            state = .init(stage: saved.needsReview ? .review : saved.error == nil ? .waiting : .failed)
        } catch { storageError = tr("تعذرت قراءة حالة النقل المحفوظة. افتح قفل الجهاز وأعد المحاولة.", "Unlock the device and retry reading the saved transfer.") }
    }
    private func save(_ value: DriveJob) throws {
        try JSONEncoder().encode(value).write(to: journal, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        job = value
    }
    private func file(_ j: DriveJob, _ name: String) -> URL {
        root.appendingPathComponent(j.id.uuidString, isDirectory: true).appendingPathComponent(name)
    }
    private func attachActivity(_ j: DriveJob) {
        let attrs = TransferActivityState(id: j.id, operation: j.upload ? .upload : .download,
                                         english: AppSettings.isEnglish)
        title = attrs.title
        activity = Activity.activities.first { $0.attributes.id == j.id && ($0.activityState == .active || $0.activityState == .stale) }
        if activity == nil, UIApplication.shared.applicationState == .active, ActivityAuthorizationInfo().areActivitiesEnabled {
            activity = try? Activity.request(attributes: attrs, content: .init(state: state, staleDate: nil), pushType: nil)
        }
    }
    func updateRestore(_ value: Double, transaction: String) {
        guard job?.transaction == transaction, state.stage == .restoring, value.isFinite else { return }
        let fraction = min(0.99, max(0, value))
        if fraction > (state.restoreFraction ?? 0) { display(.restoring, restored: fraction) }
    }
    private func display(_ stage: TransferActivityState.Stage, _ done: Int64 = 0, _ total: Int64 = 0, restored: Double? = nil, checkpoint: Bool = false) {
        let changed = state.stage != stage
        state = .init(stage: stage, bytes: done, total: total, restoreFraction: restored)
        guard let activity else { return }
        let remaining = 3 - Date().timeIntervalSince(lastActivityUpdate)
        if !changed && !checkpoint && remaining > 0 && !(done == total && total > 0) {
            if pendingActivityUpdate == nil {
                pendingActivityUpdate = Task {
                    do { try await Task.sleep(for: .seconds(remaining)) } catch { return }
                    pendingActivityUpdate = nil
                    if self.activity?.id == activity.id { publishActivity(activity) }
                }
            }
            return
        }
        pendingActivityUpdate?.cancel()
        pendingActivityUpdate = nil
        publishActivity(activity)
    }
    private func publishActivity(_ activity: Activity<TransferActivityState>) {
        lastActivityUpdate = .now
        let stage = state.stage
        let content = ActivityContent(state: state, staleDate: Date().addingTimeInterval(300))
        let previous = activityTail
        activityTail = Task {
            await previous?.value
            if stage == .done || stage == .failed {
                await activity.end(content, dismissalPolicy: .after(Date().addingTimeInterval(stage == .done ? 8 : 60)))
            } else { await activity.update(content) }
        }
        if stage == .failed || stage == .done { self.activity = nil }
    }

    func start(upload: Bool, head: String, revision: String) async throws {
        guard !hasJob, BackupManager.shared.workSyncAvailable else { throw BackupError.sourceChanged }
        let stamp = BackupManager.shared.workSyncStamp
        let j = DriveJob(upload: upload, head: head, revision: revision, stamp: stamp)
        try files.createDirectory(at: file(j, "backup.zip").deletingLastPathComponent(), withIntermediateDirectories: true,
                                  attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
        var dir = root
        var resources = URLResourceValues()
        resources.isExcludedFromBackup = true
        try dir.setResourceValues(resources)
        try save(j)
        schedule()
        state = .init(stage: .preparing)
        attachActivity(j)
        await Task { await pump() }.value
    }
    func retry(acceptChanges: Bool = false) async {
        reconnectJournal()
        guard var j = job, !pumping, !j.needsReview || acceptChanges else { return }
        guard !acceptChanges || (!AppLock.shared.isLocked && UIApplication.shared.applicationState == .active) else { return }
        if j.upload && (j.step == .prepare || j.checkedSHA == nil || j.error == BackupError.sourceChanged.localizedDescription) {
            j.step = .prepare
            j.plan = nil
            j.checkedSHA = nil
            j.offset = 0
            do {
                let old = file(j, "backup.zip")
                if files.fileExists(atPath: old.path) { try files.removeItem(at: old) }
                j.stamp = BackupManager.shared.workSyncStamp
            } catch { fail(error); return }
        }
        if acceptChanges { j.stamp = BackupManager.shared.workSyncStamp; j.needsReview = false }
        j.error = nil
        do { try save(j); attachActivity(j); await pump() } catch { fail(error) }
    }
    func discard() {
        guard let j = job, canDiscard else { return }
        do {
            try clear(j)
            if let activity { Task { await activity.end(nil, dismissalPolicy: .immediate) } }
            activity = nil
            state = .init(stage: .preparing)
        } catch { fail(error) }
    }
    private func clear(_ j: DriveJob) throws {
        try files.removeItem(at: journal)
        job = nil
        BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Self.refreshID)
        try? files.removeItem(at: file(j, "backup.zip").deletingLastPathComponent())
    }
    private func fail(_ error: Error) {
        guard var j = job else { return }
        if !UIApplication.shared.isProtectedDataAvailable {
            display(.waiting)
            return
        }
        if let error = error as? URLError, [.notConnectedToInternet, .networkConnectionLost, .timedOut].contains(error.code) {
            waitForNetwork()
            return
        }
        j.error = error.localizedDescription
        do { try save(j) } catch { storageError = error.localizedDescription }
        display(j.needsReview ? .review : .failed)
    }
    func resume() async {
        reconnectJournal()
        inspectedUpload = nil
        if let j = job, activity == nil, j.error == nil { attachActivity(j) }
        await pump()
    }
    func reconnectSession() {
        reconnectJournal()
        _ = session
    }
    private func pump() async {
        if pumping { repeatPump = true; return }
        guard job?.error == nil, job != nil else { return }
        pumping = true
        var grace = UIBackgroundTaskIdentifier.invalid
        grace = UIApplication.shared.beginBackgroundTask(withName: "OneDrive checkpoint") {
            if grace != .invalid { UIApplication.shared.endBackgroundTask(grace); grace = .invalid }
        }
        defer {
            if grace != .invalid { UIApplication.shared.endBackgroundTask(grace) }
            pumping = false
            if repeatPump { repeatPump = false; Task { await pump() } }
            else { finishWake() }
        }
        do {
            while !Task.isCancelled, let j = job, j.error == nil {
                if try await !advance(j) { break }
            }
        } catch { fail(error) }
    }
    private func finishWake() {
        guard !pumping, let completion = backgroundCompletion, eventsDelivered else { return }
        backgroundCompletion = nil; eventsDelivered = false
        let lastUpdate = activityTail
        Task { await lastUpdate?.value; completion() }
    }
    @ObservationIgnored private var eventsDelivered = false

    private func advance(_ current: DriveJob) async throws -> Bool {
        var j = current
        let cloud = WorkspaceSync.shared, store = BackupManager.shared
        let archive = file(j, "backup.zip")
        if !UIApplication.shared.isProtectedDataAvailable && j.step != .transfer {
            display(.waiting)
            return false
        }
        func changed() throws -> Bool {
            j.needsReview = !j.upload
            try save(j)
            throw BackupError.sourceChanged
        }
        switch j.step {
        case .prepare:
            _ = try await SharedModel.ensureReady()
            display(.preparing)
            var args: [String: Any] = ["head": j.head, "stamp": j.stamp, "revision": j.revision]
            if j.upload {
                guard store.workSyncAvailable else { display(.waiting); return false }
                guard j.stamp == store.workSyncStamp else { return try changed() }
                if !files.fileExists(atPath: archive.path) {
                    let source = try await store.workSyncExport()
                    defer { BackupFormat.removeExport(source) }
                    try files.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication], ofItemAtPath: source.path)
                    try files.moveItem(at: source, to: archive)
                }
                let (hash, size) = try await digest(archive)
                let validated = try await store.workSyncValidate(archive, rehearse: true)
                defer { try? files.removeItem(at: validated) }
                guard try await digest(archive) == (hash, size), j.stamp == store.workSyncStamp else { return try changed() }
                j.checkedSHA = hash
                if let receipt = try? Data(contentsOf: validated.appendingPathComponent(BackupSizes.receipt)) {
                    try receipt.write(to: file(j, BackupSizes.receipt), options: .atomic)
                }
                args["sha"] = hash; args["size"] = size
            }
            let reply = try await cloud.driveCall(j.upload ? "native-upload" : "native-download", fields: args)
            if reply.status == "legacy" {
                let old = try await cloud.driveCall("backup-download", fields: args)
                guard let path = old.file, let transaction = old.transaction else { throw BackupError.sourceChanged }
                try files.moveItem(at: URL(fileURLWithPath: path), to: archive)
                j.transaction = transaction; j.step = .install
            } else {
                guard let plan = reply.plan else { throw BackupError.sourceChanged }
                j.plan = plan; j.step = .transfer
            }
        case .transfer:
            guard let plan = j.plan else { throw BackupError.sourceChanged }
            let tasks = await session.allTasks
            guard job?.step == .transfer, job?.id == j.id, job?.error == nil else { return true }
            if let active = tasks.first(where: { isCurrent($0, for: j) && $0.state != .completed }) {
                if !j.upload && state.stage != .network {
                    let count = active.originalRequest?.value(forHTTPHeaderField: "Range") == nil ? active.countOfBytesReceived : j.offset + active.countOfBytesReceived
                    display(.downloading, min(plan.size, max(j.offset, count)), plan.size)
                }
                if active.state == .suspended {
                    if j.upload { try await verifyUpload(j, plan: plan) }
                    active.resume()
                }
                return false
            }
            if j.upload {
                try await verifyUpload(j, plan: plan)
                try await queueUpload(&j, plan: plan)
                return j.step == .publish
            }
            if files.fileExists(atPath: archive.path) { j.step = .verify; break }
            guard let part = DriveDownloadPart(offset: j.offset, total: plan.size) else { throw BackupError.notBackup }
            let incoming = file(j, "received-\(part.start)")
            if files.fileExists(atPath: incoming.path) {
                let partial = file(j, "partial.zip")
                try await Task.detached(priority: .utility) { try part.append(from: incoming, to: partial) }.value
                j.offset = part.end + 1
                if j.offset == plan.size {
                    try files.moveItem(at: partial, to: archive)
                    j.step = .verify
                }
                try save(j)
                try? files.removeItem(at: incoming)
                display(.downloading, j.offset, plan.size, checkpoint: true)
                return true
            }
            let resumeURL = file(j, "resume")
            let task: URLSessionDownloadTask
            if j.offset == 0, let data = try? Data(contentsOf: resumeURL) {
                task = session.downloadTask(withResumeData: data)
                usedResumeTask = task.taskIdentifier
                try? files.removeItem(at: resumeURL)
            } else {
                var request = URLRequest(url: plan.url)
                request.setValue(part.header, forHTTPHeaderField: "Range")
                request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
                task = session.downloadTask(with: request)
            }
            task.taskDescription = j.id.uuidString
            display(.downloading, j.offset, plan.size)
            task.resume()
            return false
        case .publish:
            display(.checking)
            guard let plan = j.plan else { throw BackupError.sourceChanged }
            try await verifyUpload(j, plan: plan, publishing: true)
            let result = try await cloud.driveCall("native-finish", fields: ["nativePlan": plan.fields, "stamp": j.stamp])
            guard result.status == "uploaded" else { throw AccountError(tr("لم يؤكّد OneDrive النسخة المرفوعة.", "OneDrive has not confirmed the uploaded backup.")) }
            store.rememberTransfer(from: archive.deletingLastPathComponent())
            try complete(j)
            return false
        case .verify:
            display(.checking)
            guard let plan = j.plan else { throw BackupError.sourceChanged }
            let (hash, size) = try await digest(archive)
            if hash != plan.sha || size != plan.size {
                try files.removeItem(at: archive)
                j.step = .prepare; j.plan = nil; j.offset = 0; try save(j)
                throw AccountError(tr("لم تتطابق النسخة المنزّلة. أعد التنزيل.", "The downloaded backup did not match. Retry the download."))
            }
            let reply = try await cloud.driveCall("native-received", fields: ["nativePlan": plan.fields, "sha": hash, "size": size])
            guard let transaction = reply.transaction else { throw BackupError.sourceChanged }
            j.transaction = transaction; j.step = .install
        case .install:
            _ = try await SharedModel.ensureReady()
            guard !AppLock.shared.pendingForegroundCheck else { display(.waiting); return false }
            if let receipt = UserDefaults.standard.dictionary(forKey: "oneDriveInstallReceipt"),
               let transaction = j.transaction, receipt["transaction"] as? String == transaction,
               let stamp = receipt["stamp"] as? String {
                j.stamp = stamp; j.step = .ack
                break
            }
            guard store.workSyncAvailable else { display(.waiting); return false }
            guard j.stamp == store.workSyncStamp else { return try changed() }
            display(.checking)
            let folder = try await BackupManager.extractForRestore(archive)
            defer { try? files.removeItem(at: folder) }
            guard store.workSyncAvailable else { display(.waiting); return false }
            guard store.workSyncStamp == j.stamp else { return try changed() }
            display(.restoring, restored: 0)
            do {
                j.stamp = try await store.workSyncApply(folder, expected: j.stamp, transaction: j.transaction)
            } catch BackupError.sourceChanged {
                if store.workSyncStamp != j.stamp || SharedModel.container.mainContext.hasChanges { return try changed() }
                display(.waiting)
                return false
            }
            j.step = .ack
        case .ack:
            guard let transaction = j.transaction else { throw BackupError.sourceChanged }
            _ = try await cloud.driveCall("backup-ack", fields: ["transaction": transaction, "stamp": j.stamp])
            try complete(j)
            return false
        }
        try save(j)
        return true
    }

    // البصمة الكاملة عند الاستئناف وقبل النشر، دون إعادة قراءة كامل الملف لكل جزء.
    @ObservationIgnored private var inspectedUpload: (UUID, Date, UInt64)?
    private func verifyUpload(_ job: DriveJob, plan: DriveTransferPlan, publishing: Bool = false) async throws {
        let url = file(job, "backup.zip")
        let attrs = try files.attributesOfItem(atPath: url.path)
        guard job.checkedSHA == plan.sha, let date = attrs[.modificationDate] as? Date,
              let inode = attrs[.systemFileNumber] as? NSNumber,
              (attrs[.size] as? NSNumber)?.int64Value == plan.size else { throw BackupError.sourceChanged }
        let key = (job.id, date, inode.uint64Value)
        if publishing || inspectedUpload.map({ $0 != key }) ?? true {
            guard try await digest(url) == (plan.sha, plan.size) else { throw BackupError.sourceChanged }
            try Task.checkCancellation()
            guard self.job?.id == job.id, self.job?.error == nil else { throw CancellationError() }
            inspectedUpload = key
        }
        if publishing && BackupManager.shared.workSyncStamp != job.stamp { throw BackupError.sourceChanged }
    }

    private func digest(_ url: URL) async throws -> (String, Int64) {
        let task = Task.detached(priority: .utility) {
            let input = try FileHandle(forReadingFrom: url)
            defer { try? input.close() }
            var hash = SHA256(), size: Int64 = 0
            while let chunk = try input.read(upToCount: 1 << 20), !chunk.isEmpty {
                try Task.checkCancellation()
                hash.update(data: chunk); size += Int64(chunk.count)
            }
            return (hash.finalize().map { String(format: "%02x", $0) }.joined(), size)
        }
        return try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
    }
    private func complete(_ j: DriveJob) throws {
        try clear(j)
        if !j.upload {
            WorkspaceSync.shared.points = []
        }
        display(.done)
        WorkspaceSync.shared.status = title + " · " + state.stage.label(english: AppSettings.isEnglish)
        Task {
            try? await Task.sleep(for: .seconds(5))
            if job == nil, state.stage == .done {
                state = .init(stage: .preparing)
            }
        }
    }
    private func queueUpload(_ j: inout DriveJob, plan: DriveTransferPlan) async throws {
        // اسأل الجلسة عن البايت التالي حتى لو أُغلق التطبيق بعد استلام الجزء وقبل حفظ الإيصال.
        let (data, response) = try await URLSession.shared.data(from: plan.url)
        let code = (response as? HTTPURLResponse)?.statusCode
        if code == 404 || code == 410 {
            try await verifyUpload(j, plan: plan, publishing: true)
            let final = try await WorkspaceSync.shared.driveCall("native-finish", fields: ["nativePlan": plan.fields, "stamp": j.stamp])
            if final.status == "uploaded" {
                BackupManager.shared.rememberTransfer(from: file(j, "backup.zip").deletingLastPathComponent())
                try complete(j)
                return
            }
            j.step = .prepare; j.plan = nil; j.offset = 0; try save(j)
            throw AccountError(tr("انتهت جلسة الرفع. أعد المحاولة لفتح جلسة جديدة.", "Upload session expired. Retry to start a new session."))
        }
        struct Ranges: Decodable { let nextExpectedRanges: [String] }
        guard code == 200, let range = try JSONDecoder().decode(Ranges.self, from: data).nextExpectedRanges.first,
              let offset = Int64(range.prefix(while: { $0 != "-" })), offset >= 0, offset < plan.size else {
            throw AccountError(tr("تعذّر تأكيد موضع الرفع من OneDrive.", "OneDrive could not confirm the upload offset."))
        }
        let count = Int(min(10 << 20, plan.size - offset))
        let directory = file(j, "backup.zip").deletingLastPathComponent()
        let chunk = directory.appendingPathComponent("part")
        try await Task.detached(priority: .utility) {
            let input = try FileHandle(forReadingFrom: directory.appendingPathComponent("backup.zip"))
            defer { try? input.close() }
            try input.seek(toOffset: UInt64(offset))
            guard let data = try input.read(upToCount: count), data.count == count else { throw BackupError.sourceChanged }
            try data.write(to: chunk, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        }.value
        var req = URLRequest(url: plan.url)
        req.httpMethod = "PUT"
        req.setValue("bytes \(offset)-\(offset + Int64(count)-1)/\(plan.size)", forHTTPHeaderField: "Content-Range")
        req.setValue(String(count), forHTTPHeaderField: "Content-Length")
        j.offset = offset; try save(j)
        let task = session.uploadTask(with: req, fromFile: chunk)
        task.taskDescription = j.id.uuidString
        display(.uploading, offset, plan.size); task.resume()
    }

    private func isCurrent(_ task: URLSessionTask, for job: DriveJob) -> Bool {
        guard job.step == .transfer, job.error == nil, task.taskDescription == job.id.uuidString else { return false }
        if job.upload { return true }
        let range = task.originalRequest?.value(forHTTPHeaderField: "Range")
        return DriveDownloadPart.isCurrent(range: range, offset: job.offset)
    }

    func urlSession(_ session: URLSession, taskIsWaitingForConnectivity task: URLSessionTask) {
        if let job, isCurrent(task, for: job) { display(.network) }
    }
    func urlSession(_ session: URLSession, task: URLSessionTask, didSendBodyData bytesSent: Int64,
                    totalBytesSent: Int64, totalBytesExpectedToSend: Int64) {
        guard let j = job, isCurrent(task, for: j), let plan = j.plan else { return }
        display(.uploading, min(plan.size, j.offset + totalBytesSent), plan.size)
    }
    func urlSession(_ session: URLSession, downloadTask task: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        guard let j = job, isCurrent(task, for: j), let plan = j.plan else { return }
        let base = (task.response as? HTTPURLResponse)?.statusCode == 206 && task.originalRequest?.value(forHTTPHeaderField: "Range") != nil ? j.offset : 0
        display(.downloading, min(base + totalBytesWritten, plan.size), plan.size)
    }
    func urlSession(_ session: URLSession, downloadTask task: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        guard let j = job, isCurrent(task, for: j),
              let plan = j.plan, let response = task.response as? HTTPURLResponse,
              response.statusCode == 200 || response.statusCode == 206 else { return }
        do {
            try files.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication], ofItemAtPath: location.path)
            let size = (try files.attributesOfItem(atPath: location.path)[.size] as? NSNumber)?.int64Value
            let destination: URL
            if size == plan.size {
                destination = file(j, "backup.zip")
            } else if let part = DriveDownloadPart(offset: j.offset, total: plan.size),
                      let size, part.matches(response: response, size: size) {
                destination = file(j, "received-\(part.start)")
            } else { throw BackupError.notBackup }
            if !files.fileExists(atPath: destination.path) { try files.moveItem(at: location, to: destination) }
        } catch { fail(error) }
    }
    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard var j = job, isCurrent(task, for: j) else { return }
        do {
            if let error = error as NSError? {
                if !j.upload && task.taskDescription == j.id.uuidString && usedResumeTask == task.taskIdentifier {
                    usedResumeTask = nil
                    try? files.removeItem(at: file(j, "resume"))
                    Task { await pump() }
                    return
                }
                if !j.upload, task.originalRequest?.value(forHTTPHeaderField: "Range") == nil, let data = error.userInfo[NSURLSessionDownloadTaskResumeData] as? Data {
                    try data.write(to: file(j, "resume"), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
                }
                if error.domain == NSURLErrorDomain && error.code == NSURLErrorCancelled {
                    display(.waiting)
                    return
                }
                throw error
            }
            let code = (task.response as? HTTPURLResponse)?.statusCode
            if j.upload && (code == 200 || code == 201) { j.step = .publish }
            else if !j.upload && (code == 200 || code == 206) {
                if files.fileExists(atPath: file(j, "backup.zip").path) { j.step = .verify }
                else if !files.fileExists(atPath: file(j, "received-\(j.offset)").path) { throw BackupError.notBackup }
            }
            else if !j.upload && (code == 401 || code == 403 || code == 404) {
                j.step = .prepare; j.plan = nil; try save(j)
                throw AccountError(tr("انتهى رابط التنزيل. أعد المحاولة لتجديده.", "Download link expired. Retry to renew it."))
            } else if !(j.upload && (code == 202 || code == 416)) {
                throw AccountError(tr("تعذّر نقل الملف إلى OneDrive أو منه.", "The OneDrive file transfer failed."))
            }
            try save(j)
            Task { await pump() }
        } catch { fail(error) }
    }
    func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        eventsDelivered = true
        Task { await pump(); finishWake() }
    }

    func registerRefresh() {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: Self.refreshID, using: .main) { task in
            Task { @MainActor in
                let work = Task { await self.resume() }
                task.expirationHandler = { work.cancel() }
                await work.value
                self.schedule()
                task.setTaskCompleted(success: !work.isCancelled && self.job?.error == nil)
            }
        }
        schedule()
    }
    private func waitForNetwork() {
        display(.network)
        guard networkMonitor == nil else { return }
        let monitor = NWPathMonitor()
        networkMonitor = monitor
        monitor.pathUpdateHandler = { path in
            guard path.status == .satisfied else { return }
            Task { @MainActor in
                monitor.cancel()
                self.networkMonitor = nil
                try? await Task.sleep(for: .seconds(5))
                await self.resume()
            }
        }
        monitor.start(queue: DispatchQueue(label: "oneDrive.connectivity"))
    }
    func schedule() {
        guard let job, job.error == nil else {
            BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Self.refreshID)
            return
        }
        let request = BGProcessingTaskRequest(identifier: Self.refreshID)
        request.requiresNetworkConnectivity = true
        request.earliestBeginDate = Date().addingTimeInterval(15 * 60)
        try? BGTaskScheduler.shared.submit(request)
    }

}

final class DriveAppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, configurationForConnecting session: UISceneSession,
                     options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        let configuration = UISceneConfiguration(name: nil, sessionRole: session.role)
        configuration.delegateClass = BackupShortcutSceneDelegate.self
        return configuration
    }

    func application(_ application: UIApplication, handleEventsForBackgroundURLSession identifier: String,
                     completionHandler: @escaping () -> Void) {
        guard identifier == DriveTransfer.sessionID else { completionHandler(); return }
        let drive = DriveTransfer.shared
        drive.backgroundCompletion = completionHandler
        drive.reconnectSession()
    }
}

struct DriveTransferStatus: View {
    @State private var drive = DriveTransfer.shared
    @State private var confirming = false
    var body: some View {
        Section {
            HStack(spacing: 12) {
                Image(systemName: drive.state.symbol).font(.headline)
                    .foregroundStyle(drive.state.stage == .failed ? Color.red : drive.state.stage == .done ? .green : .primary)
                    .frame(width: 32, height: 32).background(.quaternary, in: Circle())
                VStack(alignment: .leading, spacing: 3) {
                    Text(drive.title).font(.headline)
                    Text(drive.state.stage.label(english: AppSettings.isEnglish))
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer()
                if let value = drive.state.fraction { Text(value, format: .percent).monospacedDigit() }
            }
            if let message = drive.message { Text(message).font(.footnote) }
            if drive.review {
                Button(tr("مراجعة الاسترجاع", "Review restore")) { confirming = true }
            } else if drive.message != nil || drive.state.stage == .waiting {
                Button(tr("استئناف", "Resume")) { Task { await drive.retry() } }
            }
            if drive.canDiscard {
                Button(tr("إنهاء المحاولة", "Discard this attempt"), role: .destructive) { drive.discard() }
            }
        }
        .alert(tr("استبدال تعديلات هذا الجهاز بالنسخة المنزّلة؟", "Replace local changes with the downloaded backup?"), isPresented: $confirming) {
            Button(tr("استرجاع النسخة", "Restore backup"), role: .destructive) { Task { await drive.retry(acceptChanges: true) } }
            Button(tr("إلغاء", "Cancel"), role: .cancel) {}
        }
    }
}
