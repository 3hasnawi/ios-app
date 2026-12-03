import SwiftUI
import SwiftData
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
                                WiFiProgress.shared.done = done
                                WiFiProgress.shared.total = total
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

@Observable @MainActor
private final class WiFiProgress {
    static let shared = WiFiProgress()
    var active = false
    var done: Int64 = 0
    var total: Int64 = 0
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

struct WiFiBackupView: View {
    let operation: BackupOperation?
    var scanRequest = 0
    var hostingPhase: ScenePhase? = nil
    @State private var status = ""
    @Environment(\.scenePhase) private var scenePhase
    @State private var canRetry = false
    @State private var camera = false
    @State private var code: String?
    @State private var prepared: URL?
    @State private var receivedAgainst = ""
    @State private var reviewedStamp = ""
    @State private var viewIsVisible = false
    @State private var details = ""
    @State private var confirming = false
    @State private var working = false
    @State private var progress = WiFiProgress.shared
    private var store: BackupManager { .shared }

    private var activePhase: ScenePhase { hostingPhase ?? scenePhase }
    private var canInstall: Bool {
        activePhase == .active && !AppLock.shared.pendingForegroundCheck && store.workSyncAvailable &&
            !WorkspaceSync.shared.busy && !progress.active && !SharedModel.container.mainContext.hasChanges
    }
    private var changedWarning: String {
        tr("تغيّرت بيانات الآيفون منذ بدء الاستلام. تأكيد الاستيراد سيستبدل هذه التعديلات.",
           "The iPhone data changed since receipt began. Confirming import will replace those changes.")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if camera && code == nil {
                Text(tr("امسح رمز QR الظاهر على الحاسبة.", "Scan the QR code shown on your computer."))
                BackupQRScanner(found: { code = $0; camera = false }, failed: { camera = false; status = cameraError; canRetry = true })
                    .frame(maxHeight: 360).clipShape(RoundedRectangle(cornerRadius: 16))
            } else {
                Text(status)
                if working {
                    ProgressView(value: progress.total > 0 ? Double(progress.done)/Double(progress.total) : nil)
                    if progress.total > 0 {
                        Text(ByteCountFormatter.string(fromByteCount: progress.done, countStyle: .file) + " / " + ByteCountFormatter.string(fromByteCount: progress.total, countStyle: .file)).font(.footnote)
                    }
                }
            }
            if prepared != nil && !working {
                Button(tr("مراجعة النسخة المستلمة", "Review received backup")) { review() }
            } else if canRetry && !working {
                Button(tr("مسح رمز جديد", "Scan a new code")) {
                    code = nil
                    Task { await enableCamera() }
                }
            }
            Spacer()
        }
        .padding().navigationTitle(tr("عبر الواي فاي", "Via Wi-Fi"))
        .task(id: scanRequest) {
            guard !working, prepared == nil, !confirming, code == nil || scanRequest != 0 else { return }
            if code != nil { code = nil }
            await enableCamera()
        }
        .task(id: code) { if let code { await transfer(code) } }
        .onAppear { viewIsVisible = true }
        .onDisappear { viewIsVisible = false; discard() }
        .onChange(of: activePhase) { _, phase in
            if phase == .background {
                confirming = false
                guard prepared == nil, !working || code != nil else { return }
                code = nil; camera = false; canRetry = true
                status = tr("امسح الرمز عند العودة لمتابعة النقل.", "Scan the code again when you return.")
            }
        }
        .alert(tr("استيراد النسخة؟", "Import backup?"), isPresented: $confirming) {
            Button(tr("استيراد", "Import"), role: .destructive) { Task { await install() } }
            Button(tr("إلغاء", "Cancel"), role: .cancel) { discard(); canRetry = true; status = tr("أُلغي الاستيراد.", "Import cancelled.") }
        } message: {
            Text(receivedAgainst == reviewedStamp ? details : details + "\n" + changedWarning)
        }
    }
    private func enableCamera() async {
        canRetry = false
        if await AVCaptureDevice.requestAccess(for: .video), !Task.isCancelled,
           DataScannerViewController.isSupported, DataScannerViewController.isAvailable { camera = true }
        else { status = cameraError; canRetry = true }
    }
    private var cameraError: String { tr("تعذّر فتح ماسح الرمز. تحقق من صلاحية الكاميرا في إعدادات الآيفون.", "Scanner unavailable. Check camera permission in iPhone Settings.") }
    private func discard() {
        if let prepared { try? FileManager.default.removeItem(at: prepared); self.prepared = nil }
    }
    private func transfer(_ code: String) async {
        // An embedded NUL would truncate the invitation at the C boundary.
        let direction = code.utf8.contains(0) ? -1 : code.withCString { wifiPhoneSends($0) }
        guard direction == 0 || direction == 1 else {
            canRetry = true
            status = tr("امسح رمز الواي فاي الظاهر داخل برنامج الحسابات على الحاسبة.", "Scan the Wi-Fi code displayed by the desktop payroll app.")
            return
        }
        let send = direction == 1
        if let operation, (operation == .upload) != send {
            canRetry = true
            status = tr("اختر الرفع على أحد الجهازين والاستيراد على الآخر.", "Choose upload on one device and import on the other.")
            return
        }
        guard store.workSyncAvailable, !WorkspaceSync.shared.busy, !progress.active else {
            canRetry = true
            status = tr("انتظر انتهاء العملية الحالية وافتح التطبيق، ثم امسح الرمز مجدداً.", "Wait for the current operation to finish, then return to the app and scan again.")
            return
        }
        let expected = store.workSyncStamp
        working = true; progress.active = true; progress.total = 0
        defer { working = false; progress.active = false }
        let received = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".zip")
        var exported: URL?
        defer {
            if let exported { BackupFormat.removeExport(exported) }
            try? FileManager.default.removeItem(at: received)
        }
        var checkedExport: URL?
        defer { if let checkedExport { try? FileManager.default.removeItem(at: checkedExport) } }
        do {
            if send {
                status = tr("تجهيز النسخة الكاملة…", "Preparing full backup…")
                let file = try await store.workSyncExport()
                exported = file
                checkedExport = try await store.workSyncValidate(file)
                guard expected == store.workSyncStamp else { throw BackupError.sourceChanged }
            }
            try Task.checkCancellation()
            guard !AppLock.shared.isLocked else { throw BackupError.sourceChanged }
            status = send ? tr("إرسال النسخة إلى الحاسبة…", "Sending backup to computer…") : tr("استلام النسخة من الحاسبة…", "Receiving backup from computer…")
            try await WiFiConnection().transfer(code: code, file: exported ?? received, send: send)
            try Task.checkCancellation()
            if let checkedExport { store.rememberTransfer(from: checkedExport) }
            if send { status = tr("اكتمل إرسال الملف. أكمل الاستيراد على الحاسبة.", "File sent. Complete the import on the computer."); return }
            status = tr("فحص النسخة المستلمة…", "Verifying received backup…")
            let bytes = try received.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            let folder = try await store.workSyncValidate(received)
            var keep = false
            defer { if !keep { try? FileManager.default.removeItem(at: folder) } }
            try Task.checkCancellation()
            let manifest = try JSONDecoder().decode(BackupFormat.Manifest.self, from: Data(contentsOf: folder.appendingPathComponent("manifest.json")))
            details = manifest.createdAt.formatted(date: .abbreviated, time: .shortened) + " · " + ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file) + "\n" + tr("سيستبدل الاستيراد بيانات هذا الجهاز.", "Import will replace this device’s data.")
            receivedAgainst = expected
            prepared = folder; keep = true
            working = false; progress.active = false
            review()
        } catch { if !Task.isCancelled { status = error.localizedDescription; canRetry = true } }
    }
    private func review() {
        guard prepared != nil else { return }
        guard canInstall else {
            status = tr("النسخة المستلمة جاهزة. افتح التطبيق وانتظر انتهاء أي تعديل أو نقل جارٍ، ثم اضغط مراجعة النسخة المستلمة.",
                        "The received backup is ready. Return to the app and finish any edit or transfer, then review the backup.")
            return
        }
        reviewedStamp = store.workSyncStamp
        status = tr("اكتمل التحقق من النسخة.", "Backup verified.")
        confirming = true
    }

    private func install() async {
        guard !working, let folder = prepared else { return }
        guard canInstall else { review(); return }
        guard reviewedStamp == store.workSyncStamp else {
            status = changedWarning
            return
        }
        code = nil; prepared = nil; working = true; progress.active = true; progress.total = 0
        defer {
            working = false; progress.active = false
            if prepared != folder { try? FileManager.default.removeItem(at: folder) }
        }
        status = tr("جارٍ استيراد النسخة…", "Importing backup…")
        do {
            _ = try await store.workSyncApply(folder, expected: reviewedStamp)
            status = tr("اكتمل استيراد النسخة.", "Backup imported.")
        } catch BackupError.sourceChanged where viewIsVisible && FileManager.default.fileExists(atPath: folder.path) {
            prepared = folder
            status = tr("النسخة المستلمة محفوظة. راجعها مجدداً قبل تأكيد الاستيراد.",
                        "The received backup is still available. Review it again before confirming import.")
        } catch {
            status = error.localizedDescription
            canRetry = true
        }
    }
}
