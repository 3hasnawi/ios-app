import SwiftUI
import UIKit

@MainActor
final class BackupShortcutSceneDelegate: NSObject, UIWindowSceneDelegate, ObservableObject {
    private static let action = "com.example.SalaryApp.scanBackupQR"
    @Published private(set) var request = 0
    @Published private(set) var scan = 0
    @Published private(set) var phase: ScenePhase = .inactive
    private(set) weak var scene: UIWindowScene?
    private weak var scanner: UIViewController?

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions) {
        self.scene = scene as? UIWindowScene
        if connectionOptions.shortcutItem?.type == Self.action { request += 1 }
    }

    func sceneDidBecomeActive(_ scene: UIScene) { phase = .active }
    func sceneWillResignActive(_ scene: UIScene) { phase = .inactive }
    func sceneDidEnterBackground(_ scene: UIScene) { phase = .background }

    func windowScene(_ windowScene: UIWindowScene, performActionFor shortcutItem: UIApplicationShortcutItem,
                     completionHandler: @escaping (Bool) -> Void) {
        let handled = shortcutItem.type == Self.action
        if handled {
            scene = windowScene
            request += 1
        }
        completionHandler(handled)
    }

    func dismissScanner() {
        scanner?.presentingViewController?.dismiss(animated: true)
        scanner = nil
    }

    func openScanner<V: View>(content: V) async {
        let target = request
        guard target != scan, let scene else { return }
        // قد تكون نافذة كشف أو محرّر مفتوحة عند الرجوع من الشاشة الرئيسية.
        while !Task.isCancelled, target == request, scene.activationState == .foregroundActive,
              !AppLock.shared.isLocked, !AppLock.shared.pendingForegroundCheck {
            let windows = scene.windows.filter { !$0.isHidden && $0.windowLevel == .normal }
            var top = (windows.first(where: \.isKeyWindow) ?? windows.first)?.rootViewController
            while let next = top?.presentedViewController { top = next }
            if let top, top.viewIfLoaded?.window != nil, !top.isBeingDismissed,
               !top.isBeingPresented, top.transitionCoordinator == nil, !(top is UIAlertController) {
                phase = .active
                scan = target
                if top !== scanner {
                    let controller = UIHostingController(rootView: content)
                    controller.modalPresentationStyle = .fullScreen
                    top.present(controller, animated: true)
                    scanner = controller
                }
                return
            }
            try? await Task.sleep(for: .milliseconds(120))
        }
    }
}

struct BackupShortcutPresenter: ViewModifier {
    @EnvironmentObject private var shortcut: BackupShortcutSceneDelegate
    @Environment(\.scenePhase) private var phase
    @Environment(\.layoutDirection) private var direction
    @Environment(\.locale) private var locale
    @Environment(\.dynamicTypeSize) private var size
    @Environment(\.colorScheme) private var appearance

    func body(content: Content) -> some View {
        let ready = phase == .active && !AppLock.shared.isLocked && !AppLock.shared.pendingForegroundCheck && !SharedModel.health.restoring
        content.task(id: ready ? shortcut.request : 0) {
            guard ready, shortcut.request != 0 else { return }
            await shortcut.openScanner(content: BackupShortcutScreen(shortcut: shortcut)
                .environment(\.layoutDirection, direction)
                .environment(\.locale, locale)
                .dynamicTypeSize(size)
                .preferredColorScheme(appearance))
        }
    }
}

private struct BackupShortcutScreen: View {
    @ObservedObject var shortcut: BackupShortcutSceneDelegate
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            WiFiBackupView(operation: nil, scanRequest: shortcut.scan, hostingPhase: shortcut.phase)
                .onChange(of: WiFiTransfer.shared.active) { _, active in
                    if active { shortcut.dismissScanner() }
                }
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(tr("إغلاق", "Close")) { dismiss() }
                    }
                }
        }
    }
}
