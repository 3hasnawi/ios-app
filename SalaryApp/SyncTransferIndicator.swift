import SwiftUI

/// مؤشر واحد عائم فوق التبويب الحالي، مع إبقاء باقي النافذة قابلة للمس.
struct SyncTransferIndicator: UIViewRepresentable {
    let symbol: String
    let title: String
    let fraction: Double?
    var stage: TransferActivityState.Stage = .preparing
    var identifier = "transferProgress"
    var detail = ""
    var manage: (() -> Void)? = nil

    func makeUIView(context: Context) -> Anchor { Anchor() }
    func updateUIView(_ view: Anchor, context: Context) {
        view.update(self)
    }
    static func dismantleUIView(_ view: Anchor, coordinator: ()) { view.detach() }

    final class Anchor: UIView {
        private lazy var host = UIHostingController(rootView: Dial(indicator: nil, toggle: {}))
        private var card: UIHostingController<StageCard>?
        private var current: SyncTransferIndicator?
        private let backdrop = UIControl()
        private var constraintsForDial: [NSLayoutConstraint] = []

        func detach() {
            hideCard(animated: false)
            NSLayoutConstraint.deactivate(constraintsForDial)
            constraintsForDial = []
            host.view.removeFromSuperview()
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            detach()
            guard let window else { return }
            let button = host.view!
            button.backgroundColor = .clear
            button.translatesAutoresizingMaskIntoConstraints = false
            window.addSubview(button)
            constraintsForDial = [
                button.trailingAnchor.constraint(equalTo: window.safeAreaLayoutGuide.trailingAnchor, constant: -14),
                button.bottomAnchor.constraint(equalTo: window.safeAreaLayoutGuide.bottomAnchor, constant: -66),
                button.heightAnchor.constraint(equalToConstant: 56),
                button.widthAnchor.constraint(equalToConstant: 56)
            ]
            NSLayoutConstraint.activate(constraintsForDial)
        }

        func update(_ value: SyncTransferIndicator) {
            current = value
            host.rootView = Dial(indicator: value) { [weak self] in self?.toggle() }
            card?.rootView = content(value)
            window?.bringSubviewToFront(host.view)
        }

        private func content(_ item: SyncTransferIndicator) -> StageCard {
            StageCard(item: item, dismissCard: { [weak self] in self?.hideCard(animated: true) })
        }

        private func toggle() {
            if card != nil { hideCard(animated: true); return }
            guard let window, let current else { return }
            let panel = UIHostingController(rootView: content(current))
            panel.sizingOptions = .intrinsicContentSize
            panel.safeAreaRegions = []
            card = panel
            let view = panel.view!
            view.backgroundColor = .clear
            view.translatesAutoresizingMaskIntoConstraints = false
            view.accessibilityViewIsModal = true
            backdrop.frame = window.bounds
            backdrop.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            backdrop.addTarget(self, action: #selector(close), for: .touchUpInside)
            window.insertSubview(backdrop, belowSubview: host.view)
            window.addSubview(view)
            let guide = window.safeAreaLayoutGuide
            let width = view.widthAnchor.constraint(equalToConstant: 238)
            width.priority = .defaultHigh
            NSLayoutConstraint.activate([
                width, view.widthAnchor.constraint(lessThanOrEqualTo: guide.widthAnchor, constant: -28),
                view.trailingAnchor.constraint(equalTo: host.view.trailingAnchor),
                view.bottomAnchor.constraint(equalTo: host.view.topAnchor, constant: -9),
                view.topAnchor.constraint(greaterThanOrEqualTo: guide.topAnchor, constant: 6)
            ])
            window.layoutIfNeeded()
            view.transform = collapsedTransform(view)
            view.alpha = 0
            UIView.animate(withDuration: UIAccessibility.isReduceMotionEnabled ? 0.15 : 0.32,
                           delay: 0, usingSpringWithDamping: 0.88, initialSpringVelocity: 0,
                           options: [.allowUserInteraction, .beginFromCurrentState]) {
                view.transform = .identity
                view.alpha = 1
            }
            UIAccessibility.post(notification: .layoutChanged, argument: view)
        }

        private func collapsedTransform(_ view: UIView) -> CGAffineTransform {
            guard !UIAccessibility.isReduceMotionEnabled else { return .identity }
            return CGAffineTransform(translationX: host.view.center.x - view.center.x,
                                     y: host.view.center.y - view.center.y).scaledBy(x: 0.22, y: 0.22)
        }

        @objc private func close() { hideCard(animated: true) }

        private func hideCard(animated: Bool) {
            backdrop.removeFromSuperview()
            guard let panel = card else { return }
            card = nil
            let view = panel.view!
            view.isUserInteractionEnabled = false
            guard animated else { view.removeFromSuperview(); return }
            let transform = collapsedTransform(view)
            UIView.animate(withDuration: 0.17, delay: 0, options: [.beginFromCurrentState, .curveEaseIn]) {
                view.transform = transform
                view.alpha = 0
            } completion: { _ in panel.view.removeFromSuperview() }
            UIAccessibility.post(notification: .layoutChanged, argument: host.view)
        }
    }

    private var progress: Double? {
        fraction.flatMap { $0.isFinite ? min(1, max(0, $0)) : nil }
    }
    private var percentage: String? {
        progress.map { Num.digits("\(Int(($0 * 100).rounded(.down)))%") }
    }

    private struct StageCard: View {
        let item: SyncTransferIndicator
        let dismissCard: () -> Void
        @Environment(\.colorScheme) private var scheme

        var body: some View {
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 8) {
                    Text(item.title).font(.subheadline.weight(.semibold))
                    Spacer(minLength: 0)
                    if let percent = item.percentage {
                        Text(percent).font(.subheadline.bold().monospacedDigit()).fixedSize()
                    }
                }
                if !item.detail.isEmpty && item.detail != item.title {
                    Text(item.detail).font(.footnote).foregroundStyle(.primary.opacity(0.82))
                }
                if let progress = item.progress {
                    ProgressView(value: progress).tint(scheme == .dark ? .mint : .teal)
                        .accessibilityHidden(true)
                }
                if let manage = item.manage {
                    Button(tr("خيارات العملية", "Manage transfer")) {
                        dismissCard()
                        manage()
                    }.font(.footnote.bold()).buttonStyle(.bordered)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(15)
            .glassEffect(.regular, in: .rect(cornerRadius: 21))
            .environment(\.layoutDirection, AppSettings.isEnglish ? .leftToRight : .rightToLeft)
            .accessibilityAction(.escape, dismissCard)
        }
    }

    private struct Dial: View {
        let indicator: SyncTransferIndicator?
        let toggle: () -> Void
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @Environment(\.colorScheme) private var scheme

        var body: some View {
            if let item = indicator {
                let waiting = item.stage == .network || item.stage == .waiting
                let alert = item.stage == .failed || item.stage == .review
                let finished = item.stage == .done
                let value = item.progress
                let percent = item.percentage
                let tint: Color = alert || waiting ? .orange : finished ? .green :
                    (scheme == .dark ? .mint : Color(red: 0, green: 0.46, blue: 0.49))
                Button(action: toggle) {
                    ZStack {
                        Circle().stroke(tint.opacity(0.16), lineWidth: 3.5)
                        if finished || waiting || alert {
                            Image(systemName: item.symbol).font(.system(size: 19, weight: .bold))
                                .foregroundStyle(tint)
                        } else if let value, let percent {
                            Circle().trim(from: 0, to: value)
                                .stroke(tint, style: StrokeStyle(lineWidth: 3.5, lineCap: .round))
                                .rotationEffect(.degrees(-90))
                                .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: value)
                            Text(percent)
                                .font(.system(size: 15, weight: .bold, design: .rounded).monospacedDigit())
                                .lineLimit(1).minimumScaleFactor(0.72).frame(width: 39)
                                .foregroundStyle(.primary)
                        } else if reduceMotion {
                            Image(systemName: item.symbol).foregroundStyle(tint)
                        } else {
                            ProgressView().tint(tint)
                        }
                    }
                    .frame(width: 46, height: 46)
                    .frame(width: 56, height: 56)
                    .contentShape(Circle())
                    .glassEffect(.regular.interactive(), in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier(item.identifier)
                .accessibilityLabel(Text(item.title))
                .accessibilityValue(Text(percent ?? item.stage.label(english: AppSettings.isEnglish)))
                .accessibilityHint(Text(tr("عرض تفاصيل العملية", "Show operation details")))
            }
        }
    }
}
