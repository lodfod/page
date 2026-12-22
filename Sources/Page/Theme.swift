import AppKit

extension NSColor {
    convenience init(_ light: UInt32, _ dark: UInt32) {
        self.init(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? NSColor(hex: dark) : NSColor(hex: light) }
    }
    convenience init(hex: UInt32) {
        self.init(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1)
    }
}

enum Theme {
    static let page = NSColor(0xFFFFFF, 0x1B1B1D)
    static let ink = NSColor(0x242424, 0xE6E6E4)
    static let muted = NSColor(0x757575, 0x98989C)
    static let faint = NSColor(0xA8A8A8, 0x6A6A6E)
    static let hairline = NSColor(0xE6E6E6, 0x38383B)
    static let fill = NSColor(0xF4F4F3, 0x29292C)
    static let raised = NSColor(0xFFFFFF, 0x242427)
    static let selected = NSColor(0xF0F0EF, 0x353539)
    static let warning = NSColor(0xB4472F, 0xE58A74)

    static let changed = Notification.Name("PageThemeChanged")

    static var scale: CGFloat {
        get { let v = UserDefaults.standard.double(forKey: "scale"); return v == 0 ? 1 : v }
        set {
            UserDefaults.standard.set(Double(min(1.6, max(0.7, newValue))), forKey: "scale")
            NotificationCenter.default.post(name: changed, object: nil)
        }
    }

    static var measure: CGFloat { 680 * scale }
    static var bodySize: CGFloat { 20 * scale }

    static func serif(_ size: CGFloat, bold: Bool = false, italic: Bool = false) -> NSFont {
        let name = bold && italic ? "Charter-BlackItalic" : bold ? "Charter-Bold" : italic ? "Charter-Italic" : "Charter-Roman"
        if bold && italic, let f = NSFont(name: "Charter-BoldItalic", size: size) { return f }
        if let f = NSFont(name: name, size: size) { return f }
        var traits: NSFontDescriptor.SymbolicTraits = []
        if bold { traits.insert(.bold) }
        if italic { traits.insert(.italic) }
        let d = NSFont.systemFont(ofSize: size).fontDescriptor.withDesign(.serif)!.withSymbolicTraits(traits)
        return NSFont(descriptor: d, size: size)!
    }
    static func mono(_ size: CGFloat) -> NSFont { .monospacedSystemFont(ofSize: size, weight: .regular) }
}

/// A flat rounded rectangle that follows light and dark mode.
class Surface: NSView {
    var fill: NSColor { didSet { needsDisplay = true } }
    var stroke: NSColor?
    init(_ fill: NSColor, radius: CGFloat = 0, stroke: NSColor? = nil) {
        self.fill = fill; self.stroke = stroke
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = radius
        layer?.cornerCurve = .continuous
    }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() {
        layer?.backgroundColor = fill.cgColor
        layer?.borderColor = stroke?.cgColor
        layer?.borderWidth = stroke == nil ? 0 : 0.5
    }
}

/// A page that files can be dropped on.
final class DropSurface: Surface {
    var onHover: (Bool) -> Void = { _ in }
    var onDrop: ([URL]) -> Void = { _ in }
    override init(_ fill: NSColor, radius: CGFloat = 0, stroke: NSColor? = nil) {
        super.init(fill, radius: radius, stroke: stroke)
        registerForDraggedTypes([.fileURL])
    }
    required init?(coder: NSCoder) { fatalError() }

    private func files(_ info: NSDraggingInfo) -> [URL] {
        info.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
    }
    override func draggingEntered(_ info: NSDraggingInfo) -> NSDragOperation {
        guard info.draggingSourceOperationMask.contains(.copy), !files(info).isEmpty else { return [] }
        onHover(true)
        return .copy
    }
    override func draggingExited(_ info: NSDraggingInfo?) { onHover(false) }
    override func draggingEnded(_ info: NSDraggingInfo) { onHover(false) }
    override func performDragOperation(_ info: NSDraggingInfo) -> Bool {
        let dropped = files(info)
        onHover(false)
        guard !dropped.isEmpty else { return false }
        // Let the drag finish first, so the Finder isn't kept waiting.
        DispatchQueue.main.async { self.onDrop(dropped) }
        return true
    }
}

func label(_ s: String, _ size: CGFloat, _ color: NSColor, _ weight: NSFont.Weight = .regular) -> NSTextField {
    let l = NSTextField(labelWithString: s)
    l.font = .systemFont(ofSize: size, weight: weight)
    l.textColor = color
    l.lineBreakMode = .byTruncatingMiddle
    l.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    return l
}
