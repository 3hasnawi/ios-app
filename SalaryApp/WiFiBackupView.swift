import SwiftUI
import SwiftData
import BackgroundTasks
import AVFoundation
import VisionKit

@_silgen_name("payroll_wifi_phone_sends") private func wifiPhoneSends(_ code: UnsafePointer<CChar>) -> Int32
@_silgen_name("payroll_wifi_new") private func wifiNew() -> UInt64
@_silgen_name("payroll_wifi_cancel") private func wifiCancel(_ id: UInt64)
@_silgen_name("payroll_wifi_free") private func wifiFree(_ id: UInt64)
@_silgen_name("payroll_wifi_client") private func wifiClient(_ id: UInt64, _ code: UnsafePointer<CChar>, _ path: UnsafePointer<CChar>, _ send: Int32, _ progress: @convention(c) (Int32, Int64, Int64) -> Void) -> UnsafeMutablePointer<CChar>?
@_silgen_name("payroll_sync_free") private func wifiFreeError(_ result: UnsafeMutablePointer<CChar>)

private final class WiFiConnection: @unchecked Sendable {
    let id = wifiNew()
    deinit { wifiFree(id) }
    func transfer(code: String, file: URL, send: Bool) async throws {
        try await withTaskCancellationHandler {
            try await Task.detached(priority: .userInitiated) { [self] in
                try code.withCString { invite in
                    try file.path.withCString { path in
                        let error = wifiClient(id, invite, path, send ? 1 : 0) { _, done, total in
                            DispatchQueue.main.async {
                                WiFiTransfer.shared.bytes(done, total)
                            }
                        }
                        if let error {
                            defer { wifiFreeError(error) }
                            switch String(cString: error) {
                            case "direction": throw AccountError(tr("اختر الرفع على أحد الجهازين والاستيراد على الآخر.", "Choose upload on one device and import on the other."))
                            case "qr": throw AccountError(tr("امسح رمز الواي فاي الظاهر داخل برنامج الحسابات على الحاسبة.", "Scan the Wi-Fi code displayed by the desktop payroll app."))
                            case "identity", "pairing": throw AccountError(tr("تعذّر التحقق من الجلسة. افتح رمزاً جديداً على الحاسبة.", "Could not verify the session. Open a new code on the computer."))
                            default: throw AccountError(tr("تعذّر نقل الملف. تأكد من اتصال الجهازين بالشبكة نفسها ومن سماح النظام بالاتصال المحلي، ثم امسح رمزاً جديداً.", "Transfer failed. Check the local network and local network permission, then scan a new code."))
                            }
                        }
                    }
                }
            }.value
        } onCancel: { wifiCancel(self.id) }
    }
}

private struct BackupQRScanner: UIViewControllerRepresentable {
    let found: (String) -> Void
    let failed: () -> Void
    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeUIViewController(context: Context) -> DataScannerViewController {
        let scanner = DataScannerViewController(recognizedDataTypes: [.barcode(symbologies: [.qr])], recognizesMultipleItems: false)
        scanner.delegate = context.coordinator
        do { try scanner.startScanning() } catch { DispatchQueue.main.async { failed() } }
        return scanner
    }
    func updateUIViewController(_ controller: DataScannerViewController, context: Context) {}
    static func dismantleUIViewController(_ controller: DataScannerViewController, coordinator: Coordinator) { controller.stopScanning() }
    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        let owner: BackupQRScanner
        var taken = false
        init(_ owner: BackupQRScanner) { self.owner = owner }
        func dataScanner(_ scanner: DataScannerViewController, didAdd addedItems: [RecognizedItem], allItems: [RecognizedItem]) {
            guard !taken else { return }
            for case .barcode(let barcode) in addedItems {
                if let value = barcode.payloadStringValue {
                    taken = true
                    scanner.stopScanning()
                    owner.found(value)
                    break
                }
            }
        }
        func dataScanner(_ scanner: DataScannerViewController, becameUnavailableWithError error: DataScannerViewController.ScanningUnavailable) { owner.failed() }
    }
}

// تحتفظ العملية بالاتصال والملف حتى عند مغادرة شاشة الماسح.
@MainActor @Observable
final class WiFiTransfer {
    static let shared = WiFiTransfer()
    private let identifier = (Bundle.main.bundleIdentifier ?? "com.example.SalaryApp") + ".wifi.transfer"
    private let directory: URL
    private var received: URL { directory.appendingPathComponent("received.zip") }
    private(set) var pending = false
    private(set) var active = false
    private(set) var status = ""
    private(set) var fraction: Double?
    private(set) var limitedBackgroundTime = false
    private let fallback = BackupFallbackActivity()
    private(set) var failed = false
    private(set) var uploading = false
    private var registered = false
    @ObservationIgnored private var grace = UIBackgroundTaskIdentifier.invalid
    private var stageTitle = ""
    private enum Phase { case idle, preparing, upload, download, checking, restoring, finished }
    private var phase = Phase.idle
    private var job: UUID?
    @ObservationIgnored private var execute: ((BGContinuedProcessingTask) -> Void)?
    @ObservationIgnored private var systemTask: BGContinuedProcessingTask?
    @ObservationIgnored private var worker: Task<Void, Never>?
    private var store: BackupManager { .shared }

    init(directory: URL = URL.applicationSupportDirectory.appendingPathComponent("WiFiReceipt", isDirectory: true)) {
        self.directory = directory
        pending = FileManager.default.fileExists(atPath: received.path)
    }

    func register() {
        guard !registered else { return }
        registered = BGTaskScheduler.shared.register(forTaskWithIdentifier: identifier, using: .main) { raw in
            MainActor.assumeIsolated {
                guard let task = raw as? BGContinuedProcessingTask, let run = self.execute else {
                    raw.setTaskCompleted(success: false)
                    return
                }
                self.execute = nil
                run(task)
            }
        }
    }

    func start(code: String?, send: Bool) {
        guard !active else { return }
        guard !WorkspaceSync.shared.busy, UIApplication.shared.applicationState == .active else {
            status = tr("افتح التطبيق وانتظر انتهاء النقل الجاري.", "Open the app and wait for the current transfer to finish.")
            return
        }
        guard code == nil ? pending && !send : !pending else { return }
        let id = UUID()
        do {
            try store.authorizeWiFi(id)
            let stamp = store.workSyncStamp
            failed = false
            uploading = send
            active = true
            job = id
            stageTitle = send ? tr("إرسال نسخة عبر الواي فاي", "Wi-Fi backup upload") : tr("استيراد نسخة عبر الواي فاي", "Wi-Fi backup restore")
            status = tr("بدء العملية…", "Starting…")
            fraction = nil
            let request = BGContinuedProcessingTaskRequest(identifier: identifier, title: stageTitle, subtitle: status)
            request.strategy = .fail
            execute = { [weak self] task in
                guard let self, self.job == id else { task.setTaskCompleted(success: false); return }
                self.systemTask = task
                task.progress.totalUnitCount = 1000
                task.expirationHandler = { Task { @MainActor in self.expire(id) } }
                self.worker = Task { await self.run(code: code, send: send, id: id, expected: stamp) }
            }
            if registered, (try? BGTaskScheduler.shared.submit(request)) != nil { return }
            execute = nil
            limitedBackgroundTime = true
            fallback.start(upload: send)
            grace = UIApplication.shared.beginBackgroundTask(withName: "Wi-Fi backup") {
                Task { @MainActor in self.expire(id) }
            }
            worker = Task { await self.run(code: code, send: send, id: id, expected: stamp) }
        } catch {
            execute = nil
            active = false
            job = nil
            store.endWiFi(id)
            status = error.localizedDescription
        }
    }

    private func endGrace() {
        if grace != .invalid {
            UIApplication.shared.endBackgroundTask(grace)
            grace = .invalid
        }
    }

    private func expire(_ id: UUID) {
        guard job == id else { return }
        store.endWiFi(id)
        worker?.cancel()
        fallback.update(.failed, fraction: nil)
        status = tr("توقفت العملية. يمكنك المحاولة مجددًا.", "Transfer stopped. You can retry.")
        systemTask?.setTaskCompleted(success: false)
        systemTask = nil
        endGrace()
    }

    private func report(_ text: String, fraction: Double?, overall: Double) {
        status = text
        self.fraction = fraction
        switch phase {
        case .preparing: fallback.update(.preparing, fraction: fraction)
        case .upload: fallback.update(.uploading, fraction: fraction)
        case .download: fallback.update(.downloading, fraction: fraction)
        case .checking: fallback.update(.checking, fraction: fraction)
        case .restoring: fallback.update(.restoring, fraction: fraction)
        default: break
        }
        guard let task = systemTask else { return }
        if task.subtitle != text { task.updateTitle(stageTitle, subtitle: text) }
        task.progress.completedUnitCount = max(task.progress.completedUnitCount, Int64(overall * 1000))
    }

    private func beginPhase(_ next: Phase, _ text: String, from: Double, to: Double) -> ProgressSink {
        phase = next
        let session = job
        report(text, fraction: nil, overall: from)
        return ProgressSink(start: 0, end: 1, detail: "") { value in
            guard self.job == session, self.phase == next, self.worker?.isCancelled == false else { return }
            self.report(text, fraction: value, overall: from + value * (to - from))
        }
    }

    func bytes(_ done: Int64, _ total: Int64) {
        guard active, worker?.isCancelled == false, phase == .upload || phase == .download, total > 0 else { return }
        let value = min(1, Double(done) / Double(total))
        let upload = phase == .upload
        let label = upload ? tr("إرسال", "Sending") : tr("استلام", "Receiving")
        let subtitle = label + " · " + String(Int(value * 100)) + "%"
        report(subtitle, fraction: value, overall: upload ? 0.5 + value * 0.49 : value * 0.5)
    }

    // بعض المرفقات محمية بمفتاح لا يتيحه النظام أثناء القفل.
    private func withProtectedFiles<T>(_ operation: () async throws -> T) async throws -> T {
        do { return try await operation() }
        catch {
            try Task.checkCancellation()
            guard !UIApplication.shared.isProtectedDataAvailable, !SharedModel.health.restartRequired,
                  !RestoreSafety.pending else { throw error }
            let unlocked = NotificationCenter.default.notifications(named: UIApplication.protectedDataDidBecomeAvailableNotification)
            let message = tr("بانتظار فتح قفل الجهاز", "Waiting for device unlock")
            status = message
            systemTask?.updateTitle(stageTitle, subtitle: message)
            if !UIApplication.shared.isProtectedDataAvailable {
                for await _ in unlocked { break }
            }
            try Task.checkCancellation()
            return try await operation()
        }
    }

    private func run(code: String?, send: Bool, id: UUID, expected: String) async {
        var success = false
        var exported: URL?
        let part = directory.appendingPathComponent("incoming.part")
        defer {
            if let exported { BackupFormat.removeExport(exported) }
            try? FileManager.default.removeItem(at: part)
            pending = FileManager.default.fileExists(atPath: received.path)
            systemTask?.expirationHandler = nil
            systemTask?.setTaskCompleted(success: success)
            systemTask = nil
            fallback.update(success ? .done : .failed, fraction: nil)
            failed = !success
            endGrace()
            limitedBackgroundTime = false
            store.endWiFi(id)
            active = false
            worker = nil
            job = nil
        }
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
            var excluded = directory
            var attributes = URLResourceValues()
            attributes.isExcludedFromBackup = true
            try excluded.setResourceValues(attributes)
            if let code {
                if send {
                    let sink = beginPhase(.preparing, tr("تجهيز النسخة", "Preparing backup"), from: 0, to: 0.5)
                    let file = try await withProtectedFiles { try await self.store.workSyncExport(wifi: id, progress: sink) }
                    exported = file
                    try FileManager.default.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication], ofItemAtPath: file.path)
                    guard store.workSyncStamp == expected else { throw BackupError.sourceChanged }
                } else {
                    try? FileManager.default.removeItem(at: part)
                }
                try Task.checkCancellation()
                phase = send ? .upload : .download
                report(send ? tr("إرسال النسخة", "Sending backup") : tr("استلام النسخة", "Receiving backup"), fraction: 0, overall: send ? 0.5 : 0)
                try await WiFiConnection().transfer(code: code, file: exported ?? part, send: send)
                if send {
                    if let exported, let sizes = try? await Task.detached(priority: .utility, operation: { try BackupSizes.read(exported) }).value {
                        store.rememberArchive(sizes)
                    }
                } else {
                    try FileManager.default.moveItem(at: part, to: received)
                    pending = true
                }
            }
            try Task.checkCancellation()
            if !send {
                try await withProtectedFiles {
                    let checked = self.beginPhase(.checking, tr("فحص النسخة", "Verifying backup"), from: 0.5, to: 0.65)
                    let folder = try await self.store.workSyncValidate(self.received, progress: checked)
                    defer { try? FileManager.default.removeItem(at: folder) }
                    try Task.checkCancellation()
                    guard self.store.workSyncStamp == expected, !SharedModel.container.mainContext.hasChanges else {
                        throw BackupError.sourceChanged
                    }
                    let installing = self.beginPhase(.restoring, tr("استرجاع البيانات", "Restoring data"), from: 0.65, to: 0.99)
                    _ = try await self.store.workSyncApply(folder, expected: expected, wifi: id, progress: installing)
                }
                try FileManager.default.removeItem(at: received)
            }
            phase = .finished
            report(send ? tr("اكتمل إرسال النسخة", "Backup sent") : tr("اكتمل استيراد النسخة", "Backup restored"), fraction: 1, overall: 1)
            success = true
        } catch {
            phase = .finished
            fraction = nil
            if !Task.isCancelled {
                status = (pending && error as? BackupError == .sourceChanged)
                    ? tr("النسخة محفوظة. تغيّرت البيانات على الآيفون، راجعها قبل تأكيد الاستيراد.", "Backup retained. Local data changed. Review before confirming the import.")
                    : error.localizedDescription
            }
            systemTask?.updateTitle(stageTitle, subtitle: pending ? tr("النسخة محفوظة للمراجعة", "Backup retained for review") : tr("توقفت العملية", "Transfer stopped"))
        }
    }

    func receiptDetails() async -> String {
        let file = received
        guard let sizes = try? await Task.detached(priority: .utility, operation: { try BackupSizes.read(file) }).value else { return "" }
        return [sizes.createdAt?.formatted(date: .abbreviated, time: .shortened),
                ByteCountFormatter.string(fromByteCount: sizes.total, countStyle: .file)]
            .compactMap { $0 }.joined(separator: " · ") + "\n"
    }

    func dismissFailure() { failed = false }

    func discard() {
        guard !active else { return }
        do { try FileManager.default.removeItem(at: received); pending = false; failed = false; status = "" }
        catch { status = error.localizedDescription }
    }
}

struct WiFiBackupView: View {
    let operation: BackupOperation?
    var scanRequest = 0
    var hostingPhase: ScenePhase? = nil
    var autoScan = true
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var transfer = WiFiTransfer.shared
    @State private var camera = false
    @State private var cameraMessage = ""
    @State private var invite: String?
    @State private var confirming = false
    @State private var deleting = false
    @State private var reviewDetails = ""
    private var foreground: Bool { (hostingPhase ?? scenePhase) == .active }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if camera && foreground && !transfer.active {
                Text(tr("امسح رمز QR الظاهر على الحاسبة.", "Scan the QR code shown on your computer."))
                BackupQRScanner(found: scanned, failed: cameraFailed).frame(maxHeight: 360).clipShape(RoundedRectangle(cornerRadius: 16))
            } else {
                Text(cameraMessage.isEmpty ? transfer.status : cameraMessage)
                if transfer.active {
                    ProgressView(value: transfer.fraction)
                    if transfer.limitedBackgroundTime {
                        Text(tr("وقت الخلفية محدود حاليًا. أبقِ التطبيق مفتوحًا لإكمال العملية.", "Background time is limited. Keep the app open to finish."))
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                } else if transfer.pending {
                    Button(tr("استيراد النسخة المستلمة", "Import received backup")) {
                        Task {
                            reviewDetails = await transfer.receiptDetails()
                            invite = nil
                            confirming = true
                        }
                    }
                    Button(tr("حذف النسخة المستلمة", "Discard received backup"), role: .destructive) { deleting = true }
                } else {
                    Button(tr("مسح رمز QR", "Scan QR code")) { Task { await enableCamera() } }
                }
            }
            Spacer()
        }
        .padding().navigationTitle(tr("عبر الواي فاي", "Via Wi-Fi"))
        .task(id: scanRequest) {
            if autoScan && !transfer.active && !transfer.pending { await enableCamera() }
        }
        .onChange(of: transfer.active) { _, active in
            if active && hostingPhase == nil { dismiss() }
        }
        .alert(tr("استلام النسخة واستيرادها؟", "Receive and restore backup?"), isPresented: $confirming) {
            Button(tr("استيراد", "Restore"), role: .destructive) { transfer.start(code: invite, send: false); invite = nil }
            Button(tr("إلغاء", "Cancel"), role: .cancel) { invite = nil }
        } message: {
            Text(reviewDetails + tr("بعد التحقق، ستستبدل النسخة بيانات الآيفون. إذا تغيّرت بياناتك أثناء النقل سيُطلب تأكيدك مجددًا.",
                    "After verification the backup will replace the data on this iPhone. If local data changes, you will be asked again."))
        }
        .alert(tr("حذف النسخة المستلمة؟", "Discard received backup?"), isPresented: $deleting) {
            Button(tr("حذف", "Discard"), role: .destructive) { transfer.discard() }
            Button(tr("إلغاء", "Cancel"), role: .cancel) {}
        }
    }

    private func scanned(_ value: String) {
        camera = false
        cameraMessage = ""
        let role = value.utf8.contains(0) ? -1 : value.withCString { wifiPhoneSends($0) }
        guard role == 0 || role == 1 else { cameraMessage = tr("رمز الاقتران غير صالح.", "Invalid pairing code."); return }
        let send = role == 1
        guard operation.map({ ($0 == .upload) == send }) ?? true else {
            cameraMessage = tr("اختر الرفع على أحد الجهازين والاستيراد على الآخر.", "Select upload on one device and import on the other.")
            return
        }
        reviewDetails = ""
        if send { transfer.start(code: value, send: true) }
        else { invite = value; confirming = true }
    }

    private func enableCamera() async {
        cameraMessage = ""
        guard await AVCaptureDevice.requestAccess(for: .video), !Task.isCancelled,
              DataScannerViewController.isSupported, DataScannerViewController.isAvailable else { cameraFailed(); return }
        camera = true
    }
    private func cameraFailed() {
        camera = false
        cameraMessage = tr("تعذّر فتح الماسح. تحقّق من صلاحية الكاميرا.", "Scanner unavailable. Check camera permission.")
    }
}
