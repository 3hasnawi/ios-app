import Foundation
import SwiftUI

@_silgen_name("payroll_sync") private func payrollSync(_ input: UnsafePointer<CChar>, _ transfer: @convention(c) (Int32, Int64, Int64) -> Void) -> UnsafeMutablePointer<CChar>?
@_silgen_name("payroll_sync_free") private func payrollSyncFree(_ output: UnsafeMutablePointer<CChar>)

struct WorkspacePoint: Decodable, Identifiable {
    let id: String
    let at: Int64
    var date: Date { Date(timeIntervalSince1970: Double(at)/1000) }
}
struct SyncReply: Decodable {
    let plan: DriveTransferPlan?
    let head: String?
    let points: [WorkspacePoint]?
    let status: String
    let error, file, transaction, warning: String?
}
@Observable @MainActor
final class WorkspaceSync {
    static let shared = WorkspaceSync()
    private let account = OneDriveAccount()
    private(set) var failed = false
    var linked = false
    var status = tr("نقل النسخ يدوي", "Manual backup transfer")
    var busy: Bool { readingHistory || DriveTransfer.shared.hasJob }
    private var readingHistory = false
    var points: [WorkspacePoint] = []
    var historyHead = ""
    init() {
        linked = (try? account.storedToken()) != nil
    }
    private func show(_ error: Error) {
        failed = true
        status = (error as? OneDriveAuthorizationReplyError)?.message ?? error.localizedDescription
    }
    var workspaceDirectory: URL {
        URL.applicationSupportDirectory.appendingPathComponent("OneDriveWorkspace", isDirectory: true)
    }

    func rememberPoint(_ reason: String) async {
        guard linked else { return }
        let dir = workspaceDirectory
        do { _ = try await call(["action":"note","reason":reason,"dir":dir.path]) }
        catch { show(error) }
    }
    func synchronize(action: String, point: WorkspacePoint? = nil, reconnect: Bool = false) async {
        guard !busy else { return }
        readingHistory = true
        defer { readingHistory = false }
        failed = false
        do {
            _ = try await account.backupAccess(reconnect: reconnect)
            linked = true
            if action == "history" {
                points = []; historyHead = ""
                let reply = try await driveCall("history")
                points = reply.points ?? []; historyHead = reply.head ?? ""
                status = points.isEmpty ? tr("لا توجد نسخة محفوظة على OneDrive.", "No backup saved on OneDrive.") : tr("اختر النسخة المراد استيرادها.", "Choose a backup to restore.")
            } else if action == "backup-upload" || (action == "backup-download" && point != nil) {
                try await DriveTransfer.shared.start(upload: action == "backup-upload", head: historyHead, revision: point?.id ?? "")
            }
        } catch { show(error) }
    }

    func driveCall(_ action: String, fields: [String: Any] = [:]) async throws -> SyncReply {
        var args = fields
        args["dir"] = workspaceDirectory.path
        args["action"] = action
        args["recentBackups"] = true
        if action != "backup-ack" { args["token"] = try await account.access() }
        return try await call(args)
    }
    private func call(_ args: [String:Any]) async throws -> SyncReply {
        let request = try JSONSerialization.data(withJSONObject:args)
        let bytes = try await Task.detached(priority:.utility) {
            try String(decoding:request,as:UTF8.self).withCString { input -> Data in
                let result = payrollSync(input) { _, _, _ in }
                guard let result else { throw AccountError("تعذّر تشغيل المزامنة.") }
                defer { payrollSyncFree(result) }
                return Data(bytes:result,count:strlen(result))
            }
        }.value
        let reply = try JSONDecoder().decode(SyncReply.self,from:bytes)
        if let error = reply.error { throw AccountError(error) }
        return reply
    }
}

// يبدأ النقل من الواجهة الأم حتى لا يلغيه اختفاء نافذة الاختيار.
@MainActor @Observable
final class CloudBackupLauncher {
    var error: String?
    private(set) var upload = false

    func start(point: WorkspacePoint? = nil, reconnect: Bool = false) {
        let sync = WorkspaceSync.shared
        guard !sync.busy, !WiFiTransfer.shared.active, !BackupManager.shared.isWorking,
              BackupManager.shared.pendingRestore == nil, !LocalBackupWork.shared.active,
              !ImportCenter.shared.isBusy, !StaffImportState.shared.isImporting,
              QuickBackupAccess.ready else {
            error = tr("انتظر انتهاء العملية الجارية ثم حاول مجدداً.", "Wait for the current operation to finish and try again.")
            upload = false
            return
        }
        upload = point == nil
        Task {
            await sync.synchronize(action: point == nil ? "backup-upload" : "backup-download",
                                   point: point, reconnect: reconnect)
            if sync.failed && !DriveTransfer.shared.hasJob { error = sync.status }
        }
    }
}

extension View {
    func cloudBackupErrors(_ launcher: CloudBackupLauncher) -> some View {
        alert("OneDrive", isPresented: Binding(get: { launcher.error != nil }, set: {
            if !$0 { launcher.error = nil }
        })) {
            if launcher.upload {
                Button(tr("إعادة المحاولة", "Try again")) { launcher.start() }
                Button(tr("إعادة ربط الحساب", "Reconnect account")) { launcher.start(reconnect: true) }
            }
            Button(tr("إغلاق", "Close"), role: .cancel) {}
        } message: { Text(launcher.error ?? "") }
    }
}

struct OneDriveBackupView: View {
    let onImport: (WorkspacePoint) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var sync = WorkspaceSync.shared
    @State private var selection: WorkspacePoint?
    @State private var confirmImport = false
    @State private var started = false

    private func start(reconnect: Bool = false) async {
        await sync.synchronize(action: "history", reconnect: reconnect)
    }

    var body: some View {
        List {
            if DriveTransfer.shared.hasJob {
                DriveTransferStatus()
            } else {
                HStack {
                    if sync.busy { ProgressView() }
                    Text(sync.status)
                }
            }
            if !sync.busy && !sync.failed {
                ForEach(sync.points) { point in
                    Button {
                        selection = point
                        confirmImport = true
                    } label: {
                        LabeledContent(point.id == sync.historyHead ? tr("أحدث نسخة", "Latest backup") : tr("النسخة السابقة", "Previous backup")) {
                            Text(point.date.formatted(date: .abbreviated, time: .standard))
                        }
                    }
                }
            }
            if sync.failed && !sync.busy {
                Button(tr("إعادة المحاولة", "Try again")) { Task { await start() } }
                Button(tr("إعادة ربط الحساب", "Reconnect account")) { Task { await start(reconnect: true) } }
            }
        }
        .onChange(of: DriveTransfer.shared.hasJob) { _, running in if running { dismiss() } }
        .navigationTitle(BackupOperation.restore.title + " · OneDrive")
        .task {
            guard !started else { return }
            started = true
            await start()
        }
        .alert(tr("استيراد النسخة؟", "Import backup?"), isPresented: $confirmImport, presenting: selection) { point in
            Button(tr("استيراد", "Import"), role: .destructive) {
                onImport(point)
            }
            Button(tr("إلغاء", "Cancel"), role: .cancel) {}
        } message: { point in
            Text(tr("ستُستبدل بيانات هذا الجهاز، بما فيها الدفعات، ببيانات نسخة", "This device’s data, including its batches, will be replaced with the backup from") + " " + point.date.formatted(date: .abbreviated, time: .standard))
        }
    }
}
