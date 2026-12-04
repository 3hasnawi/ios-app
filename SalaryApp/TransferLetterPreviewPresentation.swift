import SwiftUI

extension View {
    @ViewBuilder
    func transferLetterPreview<Preview: View>(
        inline: Bool, presented: Binding<Bool>, preparing: Bool,
        onClose: @escaping () -> Void, @ViewBuilder viewer: @escaping () -> Preview
    ) -> some View {
        if inline {
            ZStack {
                if presented.wrappedValue {
                    viewer()
                } else if preparing {
                    ProgressView(tr("إعداد المعاينة", "Preparing preview"))
                } else {
                    self
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .onChange(of: presented.wrappedValue) { wasOpen, isOpen in
                if wasOpen && !isOpen { onClose() }
            }
        } else {
            self.sheet(isPresented: presented, onDismiss: onClose) {
                NavigationStack { viewer() }
            }
        }
    }
}
