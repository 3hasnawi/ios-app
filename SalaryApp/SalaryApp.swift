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
        UserDefaults.standard.set(false, forKey: BackupServerConfig.enabledKey)
        DriveTransfer.shared.registerRefresh()
        BackupBackground.register()
        BackupBackground.schedule()
        AuditNotifications.registerDefaults()
    }

    var body: some Scene {
        WindowGroup {
            AppLockGate {
                DatabaseLaunchView()
                    .background {
                        if drive.visible, scenePhase == .active, !AppLock.shared.isLocked, !AppLock.shared.pendingForegroundCheck {
                            SyncTransferIndicator().frame(width: 0, height: 0)
                        }
                    }
                    .onOpenURL { url in
                        if url.scheme == "payroll-transfer" && url.host == "status" { drive.detailPresented = true }
                    }
                    .sheet(isPresented: $drive.detailPresented) {
                        NavigationStack {
                            List {
                                if drive.visible { DriveTransferStatus() }
                                else { Text(WorkspaceSync.shared.status) }
                            }
                            .navigationTitle(tr("نقل البيانات", "Data transfer"))
                            .navigationBarTitleDisplayMode(.inline)
                            .toolbar { ToolbarItem(placement: .confirmationAction) { Button(tr("تم", "Done")) { drive.detailPresented = false } } }
                        }.presentationDetents([.medium, .large])
                    }
            }
                .task(id: scenePhase) {
                    if scenePhase == .active { await drive.checkChanges() }
                    else if scenePhase == .background { drive.schedule() }
                }
                .onReceive(NotificationCenter.default.publisher(for: UIApplication.protectedDataDidBecomeAvailableNotification)) { _ in
                    Task { await drive.checkChanges() }
                }
                .onChange(of: AppLock.shared.pendingForegroundCheck) { _, pending in
                    if !pending { Task { await drive.resume() } }
                }
                .onChange(of: AppLock.shared.isLocked) { _, locked in
                    if !locked { Task { await drive.checkChanges() } }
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
