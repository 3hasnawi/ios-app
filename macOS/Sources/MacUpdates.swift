import AppKit
import Sparkle

@MainActor
final class MacUpdates: NSObject, SPUUpdaterDelegate {
    static let shared = MacUpdates()
    var workspaceBusy = false
    private var started = false
    private lazy var controller = SPUStandardUpdaterController(
        startingUpdater: false, updaterDelegate: self, userDriverDelegate: nil
    )

    func launch() {
        guard !started else { return }
        do {
            try controller.updater.start()
            started = true
            setAutomatic(UserDefaults.standard.bool(forKey: "autoCheckMac"))
        } catch {
            NSLog("Updater initialization failed: %@", error.localizedDescription)
        }
    }

    func setAutomatic(_ enabled: Bool) {
        if started, controller.updater.automaticallyChecksForUpdates != enabled {
            controller.updater.automaticallyChecksForUpdates = enabled
        }
    }

    func check() {
        guard !AppLock.shared.locked else { return }
        guard started else {
            let alert = NSAlert()
            alert.messageText = "تعذّر تشغيل خدمة التحديث"
            alert.informativeText = "تأكد من تشغيل محاسبي من مجلد التطبيقات ثم أعد المحاولة."
            alert.runModal()
            return
        }
        controller.checkForUpdates(nil)
    }

    private var shouldWait: Bool {
        workspaceBusy || AppLock.shared.locked ||
            NSApp.windows.contains { $0 is PayrollFrame && $0.attachedSheet != nil }
    }

    func updater(_ updater: SPUUpdater, shouldPostponeRelaunchForUpdate item: SUAppcastItem,
                 untilInvokingBlock installHandler: @escaping () -> Void) -> Bool {
        guard shouldWait else { return false }
        Task { @MainActor in
            let alert = NSAlert()
            alert.messageText = "التحديث جاهز للتثبيت"
            alert.informativeText = "احفظ تعديلاتك وأغلق النوافذ الفرعية. سيُعاد تشغيل محاسبي تلقائياً بعد انتهاء العمليات الجارية وفتح القفل."
            alert.addButton(withTitle: "متابعة")
            alert.runModal()
            while shouldWait { try? await Task.sleep(for: .milliseconds(500)) }
            installHandler()
        }
        return true
    }
}
