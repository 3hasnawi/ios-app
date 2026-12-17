import SwiftUI
import PDFKit

enum LetterEditorPart: CaseIterable, Hashable {
    case info, phrases, body, committee, copies
    var title: String {
        switch self {
        case .info: tr("بيانات الكتاب", "Letter details")
        case .phrases: tr("الافتتاحية والختامية", "Opening and closing")
        case .body: tr("المتن", "Body")
        case .committee: tr("اللجنة والتواقيع", "Committee and signatures")
        case .copies: tr("المرفقات والنسخ", "Attachments and copies")
        }
    }
}

struct LetterPartMenu: View {
    @Binding var part: LetterEditorPart
    var body: some View {
        Menu {
            Picker(tr("أقسام القالب", "Template sections"), selection: $part) {
                ForEach(LetterEditorPart.allCases, id: \.self) { Text($0.title).tag($0) }
            }
        } label: {
            HStack(spacing: 4) {
                Text(part.title).font(.subheadline.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.8)
                Image(systemName: "chevron.down").font(.caption2)
            }
        }
    }
}

struct LetterPhraseFields: View {
    @Binding var template: CustomTransferTemplate
    var body: some View {
        phrase(tr("الافتتاحية", "Opening"), \.openingText, CustomTransferTemplate.defaultOpening)
        phrase(tr("الختامية", "Closing"), \.closingText, CustomTransferTemplate.defaultClosing)
    }
    private func phrase(_ title: String, _ key: WritableKeyPath<CustomTransferTemplate, String?>, _ standard: String) -> some View {
        Section(title) {
            TextField(title, text: Binding(get: { template[keyPath: key] ?? standard }, set: {
                template[keyPath: key] = $0 == standard ? nil : $0
            }), axis: .vertical).lineLimit(1...6)
            if template[keyPath: key] != nil {
                Button(tr("استعادة النص الأصلي", "Restore original text")) { template[keyPath: key] = nil }
            }
        }
    }
}

struct SignatureArrows: View {
    @Binding var x: Int?
    @Binding var y: Int?
    var body: some View {
        HStack(spacing: 0) {
            arrow("arrow.left", tr("تحريك لليسار", "Move left"), dx: -5)
            arrow("arrow.right", tr("تحريك لليمين", "Move right"), dx: 5)
            arrow("arrow.up", tr("تحريك للأعلى", "Move up"), dy: -5)
            arrow("arrow.down", tr("تحريك للأسفل", "Move down"), dy: 5)
            if (x ?? 0) != 0 || (y ?? 0) != 0 {
                Button { x = 0; y = 0 } label: {
                    Image(systemName: "arrow.counterclockwise").frame(width: 44, height: 44)
                }.accessibilityLabel(tr("إعادة موضع التواقيع", "Reset signature position"))
            }
        }.buttonStyle(.borderless).environment(\.layoutDirection, .leftToRight)
    }
    private func arrow(_ symbol: String, _ title: String, dx: Int = 0, dy: Int = 0) -> some View {
        let nextX = max(-30, min(30, (x ?? 0) + dx)), nextY = max(-60, min(60, (y ?? 0) + dy))
        return Button {
            if dx != 0 { x = nextX }
            if dy != 0 { y = nextY }
        } label: {
            Image(systemName: symbol).frame(width: 44, height: 44)
        }.accessibilityLabel(title).disabled(nextX == (x ?? 0) && nextY == (y ?? 0))
    }
}

extension LetterEditorPart {
    var shortTitle: String {
        switch self {
        case .info: tr("البيانات", "Details")
        case .phrases: tr("العبارات", "Phrases")
        case .body: tr("المتن", "Body")
        case .committee: tr("التواقيع", "Signers")
        case .copies: tr("المرفقات", "Files")
        }
    }
}

@MainActor final class LetterBodyInput: UITextView {
    override var keyCommands: [UIKeyCommand]? {
        let command = UIKeyCommand(input: "\r", modifierFlags: .shift, action: #selector(extendLine))
        command.discoverabilityTitle = tr("تمديد السطر", "Stretch line")
        command.wantsPriorityOverSystemBehavior = true
        return [command] + (super.keyCommands ?? [])
    }

    @objc private func extendLine() { lineBreak(stretch: true) }

    func lineBreak(stretch: Bool) {
        guard isEditable else { return }
        becomeFirstResponder()
        unmarkText()
        // An action breaks the line at the caret without deleting highlighted content.
        let end = NSMaxRange(selectedRange)
        guard end <= text.utf16.count else { return }
        selectedRange = NSRange(location: end, length: 0)
        insertText(stretch ? "\u{2028}" : "\n")
        scrollRangeToVisible(selectedRange)
    }
}

@MainActor final class LetterBodyHandle {
    weak var input: LetterBodyInput?
}

struct LetterBodyField: UIViewRepresentable {
    @Binding var text: String
    let handle: LetterBodyHandle

    final class Coordinator: NSObject, UITextViewDelegate {
        var binding: Binding<String>
        init(_ binding: Binding<String>) { self.binding = binding }
        func textViewDidChange(_ textView: UITextView) {
            binding.wrappedValue = textView.text
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator($text) }
    func makeUIView(context: Context) -> LetterBodyInput {
        let input = LetterBodyInput()
        input.font = .preferredFont(forTextStyle: .body)
        input.adjustsFontForContentSizeCategory = true
        input.backgroundColor = .clear
        input.textAlignment = .right
        input.textContainer.lineFragmentPadding = 0
        input.accessibilityLabel = tr("المتن", "Body")
        input.accessibilityIdentifier = "letterBody"
        input.delegate = context.coordinator
        input.text = text
        input.selectedRange = NSRange(location: text.utf16.count, length: 0)
        handle.input = input
        return input
    }

    func updateUIView(_ input: LetterBodyInput, context: Context) {
        context.coordinator.binding = $text
        if input.markedTextRange == nil && input.text != text {
            let caret = min(input.selectedRange.location, text.utf16.count)
            input.text = text
            input.selectedRange = NSRange(location: caret, length: 0)
        }
    }
}

struct PhoneLetterPreview: View {
    let template: CustomTransferTemplate
    let month: String
    let builtIn: Bool
    @State private var image: UIImage?
    @State private var error: String?

    var body: some View {
        ZStack {
            Color(uiColor: .systemGray5)
            if let image {
                ScrollView(.vertical) {
                    Image(uiImage: image).resizable().scaledToFit()
                        .accessibilityLabel(tr("الصفحة الأولى", "First page"))
                }
            } else if let error {
                Text(error).font(.caption).foregroundStyle(.secondary).padding()
            } else { ProgressView() }
        }
        .task(id: template) {
            let form = template
            do {
                try await Task.sleep(for: .milliseconds(280))
                let work = Task.detached(priority: .userInitiated) { [month, builtIn] in
                    try Task.checkCancellation()
                    let file = try LetterTemplateQuickPreview.make(template: form, month: month, includeAccount: true, builtIn: builtIn)
                    defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
                    try Task.checkCancellation()
                    guard let document = PDFDocument(url: file), let page = document.page(at: 0) else {
                        throw TransferAdaptivePDF.Failure.damaged
                    }
                    return page.thumbnail(of: CGSize(width: 595, height: 842), for: .mediaBox)
                }
                let next = try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
                try Task.checkCancellation()
                image = next
                error = nil
            } catch {
                guard !Task.isCancelled else { return }
                image = nil
                self.error = error.localizedDescription
            }
        }
    }
}
