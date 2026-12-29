import SwiftUI

typealias ContextAction<Label: View> = Button<Label>

/// Shared by SwiftUI rows and the UIKit settings tab.
struct MenuPreview: View {
    let title: String
    let icon: String
    let detail: String

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.title3).foregroundStyle(.white)
                .frame(width: 42, height: 42)
                .background(.teal.gradient, in: Circle())
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.headline).lineLimit(2)
                if !detail.isEmpty {
                    Text(detail).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .frame(width: 260, alignment: .leading).padding(16)
        .background(.regularMaterial).privacySensitive()
        .environment(\.layoutDirection, AppSettings.isEnglish ? .leftToRight : .rightToLeft)
    }
}

extension View {
    @ViewBuilder
    func appContextMenu<Actions: View>(
        _ title: String, icon: String, detail: String = "", enabled: Bool = true,
        @ViewBuilder actions: @escaping () -> Actions
    ) -> some View {
        if enabled {
            contextMenu(menuItems: actions) {
                MenuPreview(title: title, icon: icon, detail: detail)
            }
        } else {
            self
        }
    }
}
