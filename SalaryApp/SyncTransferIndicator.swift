import SwiftUI

/// Keep the transfer control above the current tab or sheet as the user navigates.
struct SyncTransferIndicator: UIViewRepresentable {
    let symbol: String
    let title: String
    let fraction: Double?
    let open: () -> Void

    func makeUIView(context: Context) -> Anchor { Anchor() }
    func updateUIView(_ view: Anchor, context: Context) {
        view.update(symbol: symbol, title: title, fraction: fraction, open: open)
    }
    static func dismantleUIView(_ view: Anchor, coordinator: ()) { view.button.removeFromSuperview() }

    final class Anchor: UIView {
        fileprivate let button = UIButton(type: .system)
        private var open: (() -> Void)?
        private var buttonConstraints: [NSLayoutConstraint] = []

        override func didMoveToWindow() {
            super.didMoveToWindow()
            NSLayoutConstraint.deactivate(buttonConstraints)
            button.removeFromSuperview()
            guard let window else { return }
            button.translatesAutoresizingMaskIntoConstraints = false
            window.addSubview(button)
            button.addTarget(self, action: #selector(tapped), for: .touchUpInside)
            buttonConstraints = [
                button.trailingAnchor.constraint(equalTo: window.safeAreaLayoutGuide.trailingAnchor, constant: -12),
                button.bottomAnchor.constraint(equalTo: window.safeAreaLayoutGuide.bottomAnchor, constant: -62),
                button.heightAnchor.constraint(greaterThanOrEqualToConstant: 44),
                button.widthAnchor.constraint(greaterThanOrEqualToConstant: 44)
            ]
            NSLayoutConstraint.activate(buttonConstraints)
        }

        @objc private func tapped() { open?() }

        func update(symbol: String, title: String, fraction: Double?, open: @escaping () -> Void) {
            var config = UIButton.Configuration.tinted()
            config.cornerStyle = .capsule
            config.background.backgroundColor = .secondarySystemBackground
            config.image = UIImage(systemName: symbol)
            config.imagePadding = 4
            config.title = fraction.map { Num.digits("\(Int(($0 * 100).rounded()))%") }
            button.configuration = config
            button.accessibilityLabel = title
            button.accessibilityValue = config.title
            self.open = open
            window?.bringSubviewToFront(button)
        }
    }
}
