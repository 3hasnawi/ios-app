import SwiftUI
import AppKit

// A Unicode line separator survives JSON round trips as text. Unlike a
// paragraph break it asks the renderer to justify the preceding line.
final class LetterBodyTextView: NSTextView {
    override func keyDown(with event: NSEvent) {
        let modifiers = event.modifierFlags.intersection([.shift,.control,.option,.command])
        if (event.keyCode == 36 || event.keyCode == 76), modifiers == .shift, !hasMarkedText() {
            insertText("\u{2028}", replacementRange:selectedRange())
            return
        }
        super.keyDown(with:event)
    }
}

struct LetterBodyEditor: NSViewRepresentable {
    @Binding var text: String
    let bold: Bool

    final class Coordinator: NSObject, NSTextViewDelegate {
        var binding: Binding<String>
        init(_ binding:Binding<String>) { self.binding = binding }
        func textDidChange(_ notification:Notification) {
            guard let view = notification.object as? NSTextView else { return }
            binding.wrappedValue = view.string
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator($text) }

    func makeNSView(context:Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        let view = LetterBodyTextView(frame:scroll.contentView.bounds)
        view.drawsBackground = false
        view.isRichText = false
        view.allowsUndo = true
        view.isAutomaticTextReplacementEnabled = false
        view.isAutomaticDashSubstitutionEnabled = false
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isVerticallyResizable = true
        view.isHorizontallyResizable = false
        view.autoresizingMask = [.width]
        view.maxSize = NSSize(width:CGFloat.greatestFiniteMagnitude,height:CGFloat.greatestFiniteMagnitude)
        view.textContainer?.containerSize = NSSize(width:scroll.contentSize.width,height:CGFloat.greatestFiniteMagnitude)
        view.textContainer?.widthTracksTextView = true
        view.setAccessibilityLabel("متن الكتاب")
        let style = NSMutableParagraphStyle()
        style.baseWritingDirection = .rightToLeft
        style.alignment = .justified
        style.lineSpacing = 4
        view.defaultParagraphStyle = style
        view.typingAttributes = [.paragraphStyle:style,.foregroundColor:NSColor.labelColor]
        view.delegate = context.coordinator
        scroll.documentView = view
        return scroll
    }

    func updateNSView(_ scroll:NSScrollView,context:Context) {
        context.coordinator.binding = $text
        guard let view = scroll.documentView as? LetterBodyTextView, !view.hasMarkedText() else { return }
        if view.string != text {
            let insertion = min(view.selectedRange().location,text.utf16.count)
            view.string = text
            view.setSelectedRange(NSRange(location:insertion,length:0))
        }
        let font = NSFont.systemFont(ofSize:16,weight:bold ? .bold : .regular)
        if view.font != font { view.font = font }
        if view.textColor != .labelColor { view.textColor = .labelColor }
    }
}
