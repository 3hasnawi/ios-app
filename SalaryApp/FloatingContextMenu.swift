import SwiftUI

private typealias ContextSelection = (@escaping () -> Void) -> Void

private extension EnvironmentValues {
    @Entry var selectContextAction: ContextSelection? = nil
}

/// The same action can also appear in a regular toolbar menu.
struct ContextAction<Label: View>: View {
    @Environment(\.selectContextAction) private var select
    let role: ButtonRole?
    let action: () -> Void
    let label: Label

    init(role: ButtonRole? = nil, action: @escaping () -> Void, @ViewBuilder label: () -> Label) {
        self.role = role
        self.action = action
        self.label = label()
    }

    var body: some View {
        Button(role: role) {
            if let select { select(action) } else { action() }
        } label: { label }
    }
}

extension ContextAction where Label == SwiftUI.Label<Text, Image> {
    init(_ title: String, systemImage: String, role: ButtonRole? = nil, action: @escaping () -> Void) {
        self.init(role: role, action: action) { SwiftUI.Label(title, systemImage: systemImage) }
    }
}

extension ContextAction where Label == Text {
    init(_ title: String, action: @escaping () -> Void) {
        self.init(action: action) { Text(title) }
    }
}

extension View {
    func floatingContextMenu<Actions: View>(
        enabled: Bool = true, @ViewBuilder actions: @escaping () -> Actions
    ) -> some View {
        floatingContextMenu(enabled: enabled, actions: actions) { EmptyView() }
    }

    func floatingContextMenu<Actions: View, Preview: View>(
        enabled: Bool = true, @ViewBuilder actions: @escaping () -> Actions,
        @ViewBuilder preview: @escaping () -> Preview
    ) -> some View {
        modifier(FloatingContextMenu(enabled: enabled, actions: actions, preview: preview))
    }
}

private struct FloatingContextMenu<Actions: View, Preview: View>: ViewModifier {
    let enabled: Bool
    @ViewBuilder let actions: () -> Actions
    @ViewBuilder let preview: () -> Preview
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @State private var showing = false
    @State private var selection: (() -> Void)?

    func body(content: Content) -> some View {
        content
            .gesture(ContextPress(enabled: enabled && isEnabled, open: open))
            .sensoryFeedback(.impact(weight: .light), trigger: showing) { _, isShowing in
                isShowing
            }
            .accessibilityActions {
                if enabled && isEnabled {
                    Button(tr("عرض الإجراءات", "Show actions"), action: open)
                }
            }
            .fullScreenCover(isPresented: $showing, onDismiss: {
                let action = selection
                selection = nil
                action?()
            }) {
                GeometryReader { geometry in
                    ZStack {
                        Button(action: close) { Color.black.opacity(0.24).ignoresSafeArea() }
                            .buttonStyle(.plain)
                            .accessibilityLabel(tr("إغلاق قائمة الإجراءات", "Close actions"))
                        ViewThatFits(in: .vertical) {
                            panel.fixedSize(horizontal: false, vertical: true)
                            ScrollView { panel }
                        }
                        .padding(14)
                        .frame(maxWidth: 314)
                        .background {
                            let shape = RoundedRectangle(cornerRadius: 30, style: .continuous)
                            if reduceTransparency { shape.fill(Color(.secondarySystemBackground)) }
                            else { shape.fill(.regularMaterial) }
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 30, style: .continuous))
                        .shadow(color: .black.opacity(0.16), radius: 18, y: 6)
                        .padding(20)
                    }
                    .frame(width: geometry.size.width, height: geometry.size.height)
                }
                .presentationBackground(.clear)
                .accessibilityAction(.escape) { close() }
            }
    }

    private var panel: some View {
        VStack(spacing: 8) {
            preview().allowsHitTesting(false)
            actions()
        }
        .labelStyle(.titleAndIcon)
        .foregroundStyle(.primary)
        .menuStyle(.button)
        .buttonStyle(ContextRowStyle())
        .environment(\.selectContextAction, { action in
            guard showing, selection == nil else { return }
            selection = action
            close()
        })
    }

    private func open() {
        guard !showing, enabled, isEnabled else { return }
        selection = nil
        present(true)
    }

    private func close() { present(false) }

    private func present(_ value: Bool) {
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) { showing = value }
    }
}

private struct ContextRowStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.semibold))
            .multilineTextAlignment(.center)
            .foregroundStyle(configuration.role == .destructive ? Color.red : .primary)
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, minHeight: 46)
            .background(.primary.opacity(configuration.isPressed ? 0.18 : 0.08), in: Capsule())
            .contentShape(Capsule())
            .opacity(isEnabled ? 1 : 0.42)
    }
}

/// Recognizing the hold cancels the underlying tap. Movement still allows the list to scroll.
private struct ContextPress: UIGestureRecognizerRepresentable {
    let enabled: Bool
    let open: () -> Void

    func makeUIGestureRecognizer(context: Context) -> UILongPressGestureRecognizer {
        let recognizer = UILongPressGestureRecognizer()
        recognizer.minimumPressDuration = 0.5
        recognizer.cancelsTouchesInView = true
        recognizer.isEnabled = enabled
        return recognizer
    }

    func updateUIGestureRecognizer(_ recognizer: UILongPressGestureRecognizer, context: Context) {
        recognizer.isEnabled = enabled
    }

    func handleUIGestureRecognizerAction(_ recognizer: UILongPressGestureRecognizer, context: Context) {
        if recognizer.state == .began { open() }
    }
}
