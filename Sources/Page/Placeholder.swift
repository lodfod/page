import AppKit
import PageCore

/// The prompts on a blank page. They're only drawn, never part of the text.
extension Editor {
    /// Nothing under the title yet.
    private var onlyTitle: Bool {
        guard startsWithTitle, storageLength > 0, case .heading = markdown.lines[0].kind, NSMaxRange(markdown.lines[0].content) > markdown.lines[0].content.location + markdown.lines[0].marker else { return false }
        return markdown.lines.dropFirst().allSatisfy { $0.kind == .blank }
    }
    private var storageLength: Int { textStorage?.length ?? 0 }
    private var emptyTitle: Bool { startsWithTitle && (string.isEmpty || string == "# ") }

    /// Where the body will start: one title line and one gap down, as if Return had been pressed.
    private var bodyTop: CGFloat {
        if onlyTitle, string.hasSuffix("\n") { return caretRect(at: storageLength).minY }
        let k = Theme.scale, title = Theme.serif(40 * k, bold: true)
        let last = emptyTitle ? textContainerOrigin.y : caretRect(at: storageLength).minY
        return last + manager.defaultLineHeight(for: title) + 3 * k + manager.defaultLineHeight(for: Theme.serif(Styler.titleGap * k))
    }

    func drawPlaceholders() {
        guard !reading, emptyTitle || onlyTitle else { return }
        func text(_ s: String, _ font: NSFont, _ x: CGFloat, _ y: CGFloat) {
            NSAttributedString(string: s, attributes: [.font: font, .foregroundColor: Theme.faint]).draw(at: NSPoint(x: x, y: y))
        }
        if emptyTitle { text("Title", Theme.serif(40 * Theme.scale, bold: true), string.isEmpty ? textContainerOrigin.x : caretRect(at: 2).minX, textContainerOrigin.y) }
        text("Start writing, or type / for more", Theme.serif(Theme.bodySize), textContainerOrigin.x, bodyTop)
    }

    /// Moves from a lone title into the body, as Return does.
    func enterBody() -> Bool {
        guard !reading, onlyTitle, !string.hasSuffix("\n") else { return false }
        setSelectedRange(NSRange(location: storageLength, length: 0))
        insertNewline(nil)
        return true
    }
    func isInBodyPrompt(_ p: NSPoint) -> Bool { onlyTitle && !string.hasSuffix("\n") && p.y >= bodyTop - 8 }

    /// The first words on a blank page are its title, unless they're already Markdown.
    func isTitle(_ typed: String) -> Bool {
        guard startsWithTitle, !reading, let c = typed.first, !typed.contains("\n"), !c.isWhitespace, !"#->*+`![|/<~=_".contains(c) else { return false }
        return string.isEmpty || (hasMarkedText() && markedRange() == NSRange(location: 0, length: storageLength))
    }
}
