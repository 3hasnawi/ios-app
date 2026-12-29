import SwiftUI
import UIKit

/// Only the selected value is stored by the caller. An empty selection can be restored by tapping it again.
struct CompactFilter<Value: Hashable, Label: View>: View {
    let title: String
    let values: [Value]
    let selection: Binding<Value>
    let reset: Value
    let text: (Value) -> String
    var toggleSelection = false
    var swap: (() -> Void)?
    var resetAction: (() -> Void)?
    @ViewBuilder let label: () -> Label
    @State private var presented = false

    var body: some View {
        Button { presented = true } label: { label() }
            .buttonStyle(.plain)
            .popover(isPresented: $presented) {
                VStack(spacing: 4) {
                    HStack {
                        Text(title).font(.headline)
                        Spacer()
                        if let swap {
                            Button(tr("تبديل الشهرين", "Swap months"), systemImage: "arrow.left.arrow.right") {
                                swap()
                                presented = false
                            }.labelStyle(.iconOnly)
                        }
                        if let resetAction {
                            Button(tr("آخر شهرين", "Latest pair")) { resetAction(); presented = false }.font(.subheadline)
                        } else {
                            Button(tr("مسح", "Reset")) { choose(reset) }.font(.subheadline).disabled(selection.wrappedValue == reset)
                        }
                    }.padding(.horizontal, 12).frame(minHeight: 44)
                    Divider()
                    ScrollViewReader { reader in
                        ScrollView {
                            LazyVStack(spacing: 2) {
                                ForEach(values, id: \.self) { value in
                                    let checked = selection.wrappedValue == value
                                    Button { choose(checked && toggleSelection ? reset : value) } label: {
                                        HStack {
                                            Text(text(value)).foregroundStyle(.primary).multilineTextAlignment(.leading)
                                            Spacer()
                                            if checked { Image(systemName: "checkmark").foregroundStyle(.teal) }
                                        }
                                        .padding(.horizontal, 12).frame(minHeight: 46)
                                        .background(.teal.opacity(checked ? 0.13 : 0), in: RoundedRectangle(cornerRadius: 14))
                                        .contentShape(Rectangle())
                                    }.buttonStyle(.plain).id(value)
                                        .accessibilityAddTraits(checked ? .isSelected : [])
                                }
                            }
                        }
                        .scrollBounceBehavior(.basedOnSize)
                        .onAppear { reader.scrollTo(selection.wrappedValue, anchor: .center) }
                    }
                }
                .padding(10).frame(width: 282, height: CGFloat(min(6, max(1, values.count))) * 48 + 76)
                .presentationCompactAdaptation(.popover)
                .environment(\.layoutDirection, AppSettings.isEnglish ? .leftToRight : .rightToLeft)
            }
    }

    private func choose(_ value: Value) {
        selection.wrappedValue = value
        presented = false
    }
}

struct CopyAmount: View {
    let amount: Double?
    init(_ amount: Double?) { self.amount = amount }
    var body: some View {
        if let amount, amount.isFinite {
            Button(tr("نسخ المبلغ", "Copy amount"), systemImage: "doc.on.doc") {
                if let text = ClipboardAmount.text(amount) { copyToClipboard(text) }
            }
        }
    }
}

struct CopyAccount: View {
    let account: String
    init(_ account: String) { self.account = account }
    var body: some View {
        if !account.isEmpty && account != "—" {
            Button(tr("نسخ الحساب", "Copy account"), systemImage: "doc.on.doc") { copyToClipboard(account) }
        }
    }
}

extension View {
    func amountMenu(_ value: Double?) -> some View {
        appContextMenu(Money.format(value), icon: "banknote.fill", enabled: value?.isFinite == true) { CopyAmount(value) }
    }
    func accountMenu(_ value: String) -> some View {
        appContextMenu(tr("رقم الحساب", "Account number"), icon: "building.columns.fill", enabled: !value.isEmpty && value != "—") { CopyAccount(value) }
    }
}

struct PrintPreviewButton: View {
    let url: URL?
    var body: some View {
        Button(tr("طباعة", "Print"), systemImage: "printer") {
            guard let url, let view = FilePicker.topController()?.view else { return }
            let printer = UIPrintInteractionController.shared
            printer.printingItem = url
            printer.present(from: CGRect(x: view.bounds.midX, y: view.safeAreaInsets.top, width: 1, height: 1), in: view, animated: true)
        }.disabled(url == nil || !UIPrintInteractionController.isPrintingAvailable)
    }
}
