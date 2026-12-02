import SwiftUI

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
