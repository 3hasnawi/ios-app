import SwiftUI
import SwiftData

@main
struct SalaryApp: App {
    @UIApplicationDelegateAdaptor(DriveAppDelegate.self) private var driveDelegate
    @State private var drive = DriveTransfer.shared
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage(AppSettings.languageKey) private var language = AppLanguage.arabic.rawValue
    @AppStorage(AppSettings.appearanceKey) private var appearance = AppAppearance.system.rawValue
    @AppStorage(AppSettings.numeralsKey) private var numerals = AppNumerals.latin.rawValue
    @AppStorage(AppSettings.textSizeKey) private var textSize = -1

    init() {
        // قياس السلاسة يعمل في اختبار المحاكي فقط (-perfLog YES).
        PerfLog.startIfEnabled()
        // النسخ من «الملفات» يدوي. تُلغى مهام النسخ المجدولة من الإصدارات السابقة.
        DriveTransfer.shared.registerRefresh()
        WiFiTransfer.shared.register()
        LocalBackupWork.shared.register()
        BackupBackground.register()
        BackupBackground.schedule()
        AuditNotifications.registerDefaults()
    }

    private var wifi: WiFiTransfer { .shared }
    private var local: LocalBackupWork { .shared }

    private var importing: ImportProgress { .shared }
    private var showingImport: Bool { importing.isActive && !drive.hasJob && !local.active && !wifi.active }

    @ViewBuilder private var transferIndicator: some View {
        if local.active {
            SyncTransferIndicator(symbol: local.stage == .restoring ? "arrow.counterclockwise" : "doc.zipper",
                                  title: local.title, fraction: local.fraction, stage: local.stage)
        } else if wifi.active {
            SyncTransferIndicator(symbol: wifi.uploading ? "arrow.up" : "arrow.down",
                                  title: wifi.status, fraction: wifi.fraction,
                                  detail: wifi.limitedBackgroundTime ? tr("أبقِ التطبيق مفتوحاً لإكمال النقل.", "Keep the app open to finish.") : "Wi-Fi")
        } else if showingImport {
            SyncTransferIndicator(symbol: "square.and.arrow.down", title: importing.title,
                                  fraction: importing.fraction, identifier: "importProgress", detail: importing.detail)
        } else if drive.visible {
            let needsAction = drive.review || drive.canDiscard || drive.message != nil || drive.state.stage == .waiting
            SyncTransferIndicator(symbol: drive.state.symbol, title: drive.title,
                                  fraction: drive.state.fraction, stage: drive.state.stage,
                                  detail: drive.state.stage.label(english: AppSettings.isEnglish),
                                  manage: needsAction ? { drive.detailPresented = true } : nil)
        } else if wifi.pending || wifi.failed {
            SyncTransferIndicator(symbol: "exclamationmark.circle", title: wifi.pending ? tr("مراجعة النسخة المستلمة", "Review received backup") : wifi.status, fraction: nil, stage: .review, manage: { drive.detailPresented = true })
        }
    }

    var body: some Scene {
        WindowGroup {
            AppLockGate {
                DatabaseLaunchView()
                    .background {
                        if scenePhase == .active, !drive.detailPresented, !AppLock.shared.isLocked, !AppLock.shared.pendingForegroundCheck {
                            transferIndicator.frame(width: 0, height: 0)
                        }
                    }
                    .onChange(of: showingImport) { wasImporting, active in
                        if wasImporting && !active { drive.detailPresented = false }
                    }
                    .onOpenURL { url in
                        if url.scheme == "payroll-transfer" && url.host == "status" { drive.detailPresented = true }
                    }
                    .sheet(isPresented: $drive.detailPresented) {
                        NavigationStack {
                            List {
                                if local.active {
                                    Label(local.title, systemImage: "doc.zipper")
                                    ProgressView(value: local.fraction)
                                } else if showingImport {
                                    Label(importing.title, systemImage: "square.and.arrow.down")
                                    ProgressView(value: importing.fraction) {
                                        Text(importing.detail)
                                    } currentValueLabel: {
                                        Text(Num.digits("\(Int((importing.fraction * 100).rounded(.down)))%"))
                                    }
                                } else if drive.visible && !wifi.active {
                                    DriveTransferStatus()
                                } else if wifi.active || wifi.pending || wifi.failed {
                                    WiFiBackupView(operation: nil, autoScan: false)
                                    if wifi.failed && !wifi.pending {
                                        Button(tr("إغلاق التنبيه", "Dismiss notice")) { wifi.dismissFailure(); drive.detailPresented = false }
                                    }
                                } else { Text(tr("لا توجد عملية نقل جارية", "No active transfer")) }
                            }
                            .navigationTitle(tr("نقل البيانات", "Data transfer"))
                            .navigationBarTitleDisplayMode(.inline)
                            .toolbar { ToolbarItem(placement: .confirmationAction) { Button(tr("تم", "Done")) { drive.detailPresented = false } } }
                        }.presentationDetents([.medium, .large])
                    }
            }
                .task(id: scenePhase) {
                    if scenePhase == .active { await drive.resume() }
                    else if scenePhase == .background { drive.schedule() }
                }
                .onReceive(NotificationCenter.default.publisher(for: UIApplication.protectedDataDidBecomeAvailableNotification)) { _ in
                    Task { await drive.resume() }
                }
                .onChange(of: AppLock.shared.pendingForegroundCheck) { _, pending in
                    if !pending { Task { await drive.resume() } }
                }
                .onChange(of: AppLock.shared.isLocked) { _, locked in
                    if !locked { Task { await drive.resume() } }
                }
                .environment(\.layoutDirection, language == AppLanguage.english.rawValue ? .leftToRight : .rightToLeft)
                .environment(\.locale, AppSettings.locale)
                .preferredColorScheme(AppAppearance(rawValue: appearance)?.colorScheme)
                // حجم النص والأيقونات داخل التطبيق (من الإعدادات ← العرض)، أو حجم الآيفون.
                .modifier(TextSizeModifier(index: textSize))
        }
    }
}

/// يطبّق حجم النص المختار على كل الشاشات والنوافذ، أو يترك حجم الآيفون.
struct TextSizeModifier: ViewModifier {
    let index: Int
    func body(content: Content) -> some View {
        if let size = AppSettings.textSize(index) {
            content.dynamicTypeSize(size)
        } else {
            content
        }
    }
}
