import SwiftUI
import UIKit

// يظل شريط التبويب مسؤولاً عن النقر العادي والحركة أثناء التمرير.
private struct SettingsBackupMenu: UIViewRepresentable {
    let select: (BackupOperation) -> Void

    final class Probe: UIView, UIContextMenuInteractionDelegate {
        var select: ((BackupOperation) -> Void)?
        private weak var bar: UITabBar?
        private weak var settingsButton: UIView?
        private lazy var menu = UIContextMenuInteraction(delegate: self)

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if window == nil { detach() }
            else { DispatchQueue.main.async { [weak self] in self?.attach() } }
        }

        func detach() {
            bar?.removeInteraction(menu)
            bar = nil
        }

        func attach() {
            guard let root = window?.rootViewController else { return }
            func find(_ controller: UIViewController) -> UITabBar? {
                if let tabs = controller as? UITabBarController { return tabs.tabBar }
                for child in controller.children {
                    if let result = find(child) { return result }
                }
                return nil
            }
            guard let target = find(root), bar !== target else { return }
            detach()
            target.addInteraction(menu)
            bar = target
        }

        private func settings(at point: CGPoint, in bar: UITabBar) -> UIView? {
            let title = tr("الإعدادات", "Settings")
            guard let items = bar.items, let index = items.firstIndex(where: { $0.title == title }) else { return nil }
            // نستعمل موضع الزر الفعلي، بما فيه انعكاس اتجاه العربية وتصغير الشريط.
            var node = bar.hitTest(point, with: nil)
            while let view = node, view !== bar {
                if let label = view.accessibilityLabel, items.contains(where: { $0.title == label }) {
                    return label == title ? view : nil
                }
                node = view.superview
            }
            func controls(in view: UIView) -> [UIView] {
                if view.isHidden || view.alpha < 0.1 { return [] }
                if view is UIControl && view.bounds.width >= 32 { return [view] }
                return view.subviews.flatMap { controls(in: $0) }
            }
            let buttons = bar.subviews.flatMap { controls(in: $0) }.sorted {
                $0.convert($0.bounds, to: bar).midX < $1.convert($1.bounds, to: bar).midX
            }
            guard buttons.count == items.count else { return nil }
            let position = bar.effectiveUserInterfaceLayoutDirection == .rightToLeft ? items.count - 1 - index : index
            let button = buttons[position]
            return button.convert(button.bounds, to: bar).contains(point) ? button : nil
        }

        private func preview() -> UITargetedPreview? {
            guard let button = settingsButton, button.window != nil else { return nil }
            let parameters = UIPreviewParameters()
            parameters.backgroundColor = .secondarySystemBackground
            parameters.visiblePath = UIBezierPath(roundedRect: button.bounds, cornerRadius: button.bounds.height / 2)
            return UITargetedPreview(view: button, parameters: parameters)
        }

        func contextMenuInteraction(_ interaction: UIContextMenuInteraction, configuration: UIContextMenuConfiguration,
                                    highlightPreviewForItemWithIdentifier identifier: NSCopying) -> UITargetedPreview? {
            preview()
        }

        func contextMenuInteraction(_ interaction: UIContextMenuInteraction, configuration: UIContextMenuConfiguration,
                                    dismissalPreviewForItemWithIdentifier identifier: NSCopying) -> UITargetedPreview? {
            preview()
        }

        func contextMenuInteraction(_ interaction: UIContextMenuInteraction,
                                    configurationForMenuAtLocation location: CGPoint) -> UIContextMenuConfiguration? {
            guard let bar, let button = settings(at: location, in: bar), QuickBackupAccess.ready else { return nil }
            settingsButton = button
            return UIContextMenuConfiguration(identifier: "settings.backup" as NSString, previewProvider: {
                let preview = MenuPreview(title: tr("النسخ الاحتياطي", "Backup"), icon: "icloud.fill",
                                          detail: tr("الإعدادات", "Settings"))
                let controller = UIHostingController(rootView: preview)
                controller.view.backgroundColor = .clear
                controller.preferredContentSize = controller.sizeThatFits(in: CGSize(width: 292, height: 320))
                return controller
            }) { [weak self] _ in
                UIMenu(children: [BackupOperation.restore, .upload].map { operation in
                    UIAction(title: operation.quickTitle, image: UIImage(systemName: operation.quickSymbol)) { [weak self] _ in
                        self?.select?(operation)
                    }
                })
            }
        }
    }

    func makeUIView(context: Context) -> Probe {
        let view = Probe()
        view.isUserInteractionEnabled = false
        return view
    }
    func updateUIView(_ view: Probe, context: Context) {
        view.select = select
        view.attach()
    }
    static func dismantleUIView(_ view: Probe, coordinator: ()) { view.detach() }
}

private extension BackupOperation {
    var quickTitle: String {
        self == .restore ? tr("استيراد نسخة", "Import backup") : tr("تصدير نسخة", "Export backup")
    }
    var quickSymbol: String { self == .restore ? "square.and.arrow.down" : "square.and.arrow.up" }
}

struct QuickBackupAccess: ViewModifier {
    private struct Destination: Identifiable {
        let id = UUID()
        let operation: BackupOperation
        let wifi: Bool
    }
    @State private var choice: BackupOperation?
    @State private var launcher = CloudBackupLauncher()
    @State private var destination: Destination?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var phase

    static var ready: Bool {
        !AppLock.shared.isLocked && !AppLock.shared.pendingForegroundCheck && !SharedModel.health.restoring
    }
    private var busy: Bool {
        BackupManager.shared.isWorking || BackupManager.shared.pendingRestore != nil ||
        WorkspaceSync.shared.busy || WiFiTransfer.shared.active || LocalBackupWork.shared.active ||
        ImportCenter.shared.isBusy || StaffImportState.shared.isImporting
    }

    private var cardTransition: AnyTransition {
        guard !reduceMotion else { return .opacity }
        return .asymmetric(
            insertion: .scale(scale: 0.84, anchor: .bottomTrailing)
                .combined(with: .offset(y: 24)).combined(with: .opacity),
            removal: .scale(scale: 0.96).combined(with: .offset(y: 8)).combined(with: .opacity)
        )
    }

    func body(content: Content) -> some View {
        content
            .background {
                if UIDevice.current.userInterfaceIdiom == .phone {
                    SettingsBackupMenu { operation in
                        guard phase == .active, Self.ready, destination == nil else { return }
                        choice = operation
                    }
                }
            }
            .allowsHitTesting(choice == nil)
            .accessibilityHidden(choice != nil)
            .overlay {
                ZStack {
                    if let operation = choice {
                        Color.black.opacity(0.22).ignoresSafeArea().onTapGesture { choice = nil }
                            .accessibilityHidden(true)
                            .transition(.opacity)
                        QuickBackupCard(operation: operation, busy: busy, close: { choice = nil }) { wifi in
                            guard !busy, Self.ready, phase == .active, choice == operation else { return }
                            choice = nil
                            if !wifi && operation == .upload { launcher.start() }
                            else { destination = Destination(operation: operation, wifi: wifi) }
                        }
                        .transition(cardTransition)
                    }
                }
                .animation(reduceMotion || choice == nil ? .easeOut(duration: 0.17) : .spring(duration: 0.4, bounce: 0.12), value: choice)
            }
            .onChange(of: phase) { _, next in if next == .background { choice = nil } }
            .cloudBackupErrors(launcher)
            .sheet(item: $destination) { route in
                NavigationStack {
                    Group {
                        if route.wifi { WiFiBackupView(operation: route.operation) }
                        else {
                            OneDriveBackupView { point in
                                destination = nil
                                launcher.start(point: point)
                            }
                        }
                    }
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button(tr("إغلاق", "Close"), systemImage: "xmark") { destination = nil }
                        }
                    }
                }
            }
    }
}

private struct QuickBackupCard: View {
    let operation: BackupOperation
    let busy: Bool
    let close: () -> Void
    let choose: (Bool) -> Void
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var revealed = false
    private var incoming: Bool { operation == .restore }

    var body: some View {
        ViewThatFits(in: .vertical) {
            panel
            ScrollView { panel }
        }
        .frame(maxWidth: typeSize.isAccessibilitySize ? 310 : 252)
        .glassEffect(.regular, in: .rect(cornerRadius: 30))
        .contentShape(.rect(cornerRadius: 30))
        .onAppear { revealed = true }
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
        .accessibilityAddTraits(.isModal)
        .accessibilityAction(.escape, close)
    }

    private var panel: some View {
        VStack(spacing: 8) {
            Text(incoming ? tr("استيراد", "Import") : tr("تصدير", "Export"))
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 10))
            layout {
                option(wifi: false, name: "OneDrive", symbol: "cloud.fill",
                       hint: incoming ? tr("اختيار نسخة", "Choose backup") : tr("رفع النسخة", "Upload backup"))
                option(wifi: true, name: tr("الواي فاي", "Wi-Fi"), symbol: "wifi",
                       hint: tr("مسح رمز QR", "Scan QR code"))
            }
            .disabled(busy)
            if busy {
                Text(tr("انتظر اكتمال العملية الحالية.", "Wait for the current operation to finish."))
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 17)
        .padding(.bottom, 13)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func option(wifi: Bool, name: String, symbol: String, hint: String) -> some View {
        let colors: [Color] = wifi
            ? [Color(red: 0.06, green: 0.79, blue: 0.75), Color(red: 0.01, green: 0.47, blue: 0.61)]
            : [Color(red: 0.21, green: 0.68, blue: 1), Color(red: 0.09, green: 0.29, blue: 0.81)]
        let visible = revealed || reduceMotion
        return Button { choose(wifi) } label: {
            VStack(spacing: 8) {
                Image(systemName: symbol)
                    .resizable().scaledToFit()
                    .frame(width: 27, height: 23)
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.12), radius: 1, y: 1)
                    .frame(width: 52, height: 52)
                    .background {
                        Circle().fill(LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing))
                            .overlay {
                                Circle().fill(LinearGradient(colors: [.white.opacity(0.32), .clear, .black.opacity(0.07)],
                                                             startPoint: .top, endPoint: .bottom))
                            }
                            .shadow(color: colors[1].opacity(0.28), radius: 7, y: 4)
                    }
                    .accessibilityHidden(true)
                Text(name).font(.subheadline.weight(.semibold))
            }
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(TransferButtonStyle())
        .opacity(visible ? 1 : 0)
        .offset(y: visible ? 0 : 9)
        .animation(reduceMotion ? nil : .spring(duration: 0.32, bounce: 0.1).delay(wifi ? 0.09 : 0.045), value: revealed)
        .accessibilityHint(Text(hint))
        .accessibilityIdentifier(wifi ? "quickBackupWiFi" : "quickBackupOneDrive")
    }

    private struct TransferButtonStyle: ButtonStyle {
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        func makeBody(configuration: Configuration) -> some View {
            configuration.label
                .scaleEffect(configuration.isPressed && !reduceMotion ? 0.94 : 1)
                .opacity(configuration.isPressed ? 0.78 : 1)
                .animation(reduceMotion ? nil : .snappy(duration: 0.18), value: configuration.isPressed)
        }
    }
}
