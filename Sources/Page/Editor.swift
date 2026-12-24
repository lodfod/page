import AppKit
import PageCore

protocol EditorDelegate: AnyObject {
    var articleURL: URL? { get }
    func editorDidChange()
    func open(_ url: URL, at section: String?)
    func flash(_ message: String)
    func leave()
}

final class Editor: NSTextView, NSTextStorageDelegate {
    weak var owner: EditorDelegate?
    private let storage = NSTextStorage()
    let manager = PageLayoutManager()
    private(set) var markdown = Markdown("")
    private var active = IndexSet()
    private let caret = NSTextInsertionIndicator()
    private var editedFrom = Int.max, editedToEnd = Int.max   // untouched characters before / after the edit
    private var tracking = false
    private var stepping = false             // moving by line, which may pass through a gap
    let bar = InlineBar()
    var slash: SlashMenu?
    var changingImage = false
    var startsWithTitle = false { didSet { needsDisplay = true } }
    var chosenImage: ImageChoice? {
        didSet {
            manager.chosen = chosenImage.map { (markdown.lines[$0.line].range.location, $0.index) }
            needsDisplay = true
        }
    }

    var reading = false {
        didSet { isEditable = !reading; dismissMenus(); chosenImage = nil; chosenLink = nil; refreshActive(); placeCaret() }
    }
    /// The link Tab has reached in reading mode.
    private(set) var chosenLink: NSRange? {
        didSet {
            let all = NSRange(location: 0, length: storage.length)
            for k in [NSAttributedString.Key.foregroundColor, .underlineColor] { manager.removeTemporaryAttribute(k, forCharacterRange: all) }
            guard let r = chosenLink else { return }
            manager.addTemporaryAttributes([.foregroundColor: NSColor.controlAccentColor, .underlineColor: NSColor.controlAccentColor], forCharacterRange: r)
        }
    }
    var baseURL: URL? { owner?.articleURL?.deletingLastPathComponent() }

    init() {
        let container = NSTextContainer(size: NSSize(width: 680, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = true
        container.lineFragmentPadding = 0
        storage.addLayoutManager(manager)
        manager.addTextContainer(container)
        super.init(frame: NSRect(x: 0, y: 0, width: 800, height: 600), textContainer: container)
        storage.delegate = self
        isRichText = false
        importsGraphics = false
        allowsUndo = true
        drawsBackground = false
        isVerticallyResizable = true
        minSize = .zero
        maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        isAutomaticQuoteSubstitutionEnabled = false
        isAutomaticDashSubstitutionEnabled = false
        isAutomaticTextReplacementEnabled = false
        isAutomaticLinkDetectionEnabled = false
        isAutomaticDataDetectionEnabled = false
        smartInsertDeleteEnabled = false
        isContinuousSpellCheckingEnabled = false
        insertionPointColor = .clear
        typingAttributes = Styler.body
        caret.color = Theme.ink
        caret.displayMode = .hidden
        addSubview(caret)
        setAccessibilityLabel("Article")
        NotificationCenter.default.addObserver(self, selector: #selector(imageLoaded), name: ImageStore.loaded, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(themeChanged), name: Theme.changed, object: nil)
    }
    required init?(coder: NSCoder) { fatalError() }
    override init(frame: NSRect, textContainer: NSTextContainer?) { super.init(frame: frame, textContainer: textContainer) }

    // MARK: Text

    func load(_ text: String) {
        dismissMenus(); chosenImage = nil; chosenLink = nil
        storage.replaceCharacters(in: NSRange(location: 0, length: storage.length), with: text)
        undoManager?.removeAllActions()
        setSelectedRange(NSRange(location: 0, length: 0))
        restyleAll()
        scroll(.zero)
    }

    /// Replaces the whole text as one undoable edit.
    func replaceAll(with text: String) {
        guard text != string else { return }
        let caret = min(selectedRange().location, (text as NSString).length)
        insertText(text, replacementRange: NSRange(location: 0, length: storage.length))
        setSelectedRange(NSRange(location: caret, length: 0))
    }

    override func didChangeText() {
        super.didChangeText()
        if !hasMarkedText() { restyleEdited() }
        placeCaret()
        if storage.length < 400 { needsDisplay = true }   // placeholders come and go
        if slash != nil, editedFrom == .max { updateSlash() }
        owner?.editorDidChange()
    }

    func textStorage(_ s: NSTextStorage, didProcessEditing mask: NSTextStorageEditActions, range: NSRange, changeInLength: Int) {
        guard mask.contains(.editedCharacters) else { return }
        editedFrom = min(editedFrom, range.location)
        editedToEnd = min(editedToEnd, s.length - NSMaxRange(range))
    }

    // MARK: Styling

    func restyleAll() {
        markdown = Markdown(string)
        active = activeLines()
        restyle(IndexSet(integersIn: 0..<markdown.lines.count))
        editedFrom = .max; editedToEnd = .max
    }

    private func restyleEdited() {
        let old = markdown
        markdown = Markdown(string)
        let new = markdown.lines, was = old.lines
        let from = min(editedFrom, markdown.chars.count), delta = markdown.chars.count - old.chars.count
        let tail = markdown.chars.count - min(editedToEnd, markdown.chars.count)
        editedFrom = .max; editedToEnd = .max
        if markdown.definitions.mapValues(\.url) != old.definitions.mapValues(\.url) || Set(markdown.notes.keys) != Set(old.notes.keys) { restyleAll(); return }

        var head = 0
        while head < min(new.count, was.count), NSMaxRange(new[head].range) <= from, new[head] == was[head] { head += 1 }
        var end = 0
        while end < min(new.count, was.count) - head {
            var o = was[was.count - 1 - end]
            let n = new[new.count - 1 - end]
            o.range.location += delta; o.content.location += delta
            guard n.range.location > tail, n == o else { break }
            end += 1
        }
        let dirty = max(0, head - 1)..<min(new.count, new.count - end + 1)
        // Previously active lines shift with the edit; restyle whichever moved past it.
        let shift = new.count - was.count
        let before = IndexSet(active.map { $0 < head ? $0 : $0 + shift }.filter { new.indices.contains($0) })
        active = activeLines()
        restyle(IndexSet(integersIn: dirty).union(before.symmetricDifference(active)))
    }

    private func restyle(_ lines: IndexSet) {
        guard !lines.isEmpty else { return }
        let styler = Styler(markdown: markdown, base: baseURL)
        storage.beginEditing()
        for i in lines where markdown.lines[i].range.length > 0 { styler.apply(i, active: active.contains(i), to: storage) }
        storage.endEditing()
        for r in lines.rangeView {
            let a = markdown.lines[r.lowerBound].range.location, b = NSMaxRange(markdown.lines[r.upperBound - 1].range)
            guard b > a else { continue }
            let range = NSRange(location: a, length: b - a)
            manager.invalidateGlyphs(forCharacterRange: range, changeInLength: 0, actualCharacterRange: nil)
            manager.invalidateLayout(forCharacterRange: range, actualCharacterRange: nil)
        }
        typingAttributes = Styler.body
        needsDisplay = true
    }

    func line(at location: Int) -> Int {
        var lo = 0, hi = markdown.lines.count - 1
        while lo < hi {
            let mid = (lo + hi + 1) / 2
            if markdown.lines[mid].range.location <= location { lo = mid } else { hi = mid - 1 }
        }
        return lo
    }

    /// The line being edited, which is the only place syntax shows. Code blocks count as one line.
    private func activeLines() -> IndexSet {
        guard !reading, chosenImage == nil, selectedRange().location <= markdown.chars.count, !markdown.lines.isEmpty else { return [] }
        let a = line(at: selectedRange().location), b = line(at: min(NSMaxRange(selectedRange()), markdown.chars.count))
        guard a == b else { return [] }
        guard markdown.lines[a].isVerbatim else { return [a] }
        var lo = a, hi = a
        while lo > 0, markdown.lines[lo - 1].isVerbatim { lo -= 1 }
        while hi + 1 < markdown.lines.count, markdown.lines[hi + 1].isVerbatim { hi += 1 }
        return IndexSet(integersIn: lo...hi)
    }

    private func refreshActive() {
        guard editedFrom == .max, !tracking, !hasMarkedText() else { return }
        let now = activeLines(), changed = now.symmetricDifference(active)
        active = now
        restyle(IndexSet(changed.filter { markdown.lines.indices.contains($0) }))
    }

    override func setSelectedRanges(_ ranges: [NSValue], affinity: NSSelectionAffinity, stillSelecting: Bool) {
        var ranges = ranges
        if owner != nil, !stillSelecting, !stepping, editedFrom == .max, ranges.count == 1, let r = ranges.first?.rangeValue, r.length == 0,
           r.location != selectedRange().location, isGap(r.location) {
            let back = tracking || selectedRange().location > r.location
            ranges = [NSValue(range: NSRange(location: r.location + (back ? -1 : 1), length: 0))]
        }
        super.setSelectedRanges(ranges, affinity: affinity, stillSelecting: stillSelecting)
        guard owner != nil else { return }
        if !changingImage {
            if chosenImage != nil { chosenImage = nil }
            if bar.superview != nil, bar.field == nil { bar.removeFromSuperview() }
            // While typing, the menu follows the text; a move to another line closes it.
            if slash != nil, editedFrom == .max { updateSlash() }
        }
        if !stillSelecting { refreshActive() }
        typingAttributes = Styler.body
        placeCaret()
    }

    @objc private func imageLoaded(_ n: Notification) {
        guard let url = n.object as? URL else { return }
        storage.enumerateAttribute(.images, in: NSRange(location: 0, length: storage.length)) { value, r, _ in
            guard let urls = value as? [NSURL], urls.contains(url as NSURL) else { return }
            manager.invalidateLayout(forCharacterRange: r, actualCharacterRange: nil)
            needsDisplay = true
        }
        DispatchQueue.main.async { self.placeCaret(); self.showImageBar() }
    }

    @objc private func themeChanged() { dismissMenus(); chosenImage = nil; chosenLink = nil; fitMeasure(); restyleAll(); placeCaret() }

    // MARK: Geometry

    override func setFrameSize(_ size: NSSize) {
        fitMeasure(size.width)
        let narrower = size.width != frame.width
        super.setFrameSize(size)
        if narrower { dismissMenus(); chosenImage = nil }
        placeCaret()
    }

    private func fitMeasure(_ width: CGFloat? = nil) {
        let inset = NSSize(width: max(32, ((width ?? frame.width) - Theme.measure) / 2).rounded(), height: 72)
        if textContainerInset != inset { textContainerInset = inset }
    }

    func caretRect(at location: Int) -> NSRect {
        guard let container = textContainer else { return .zero }
        let origin = textContainerOrigin
        let body = Theme.serif(Theme.bodySize)
        let atEnd = location >= storage.length
        if storage.length == 0, startsWithTitle {
            let title = Theme.serif(40 * Theme.scale, bold: true)
            return NSRect(x: origin.x, y: origin.y, width: 2, height: title.ascender - title.descender)
        }
        if storage.length == 0 || (atEnd && string.hasSuffix("\n")) {
            manager.ensureLayout(for: container)
            let r = manager.extraLineFragmentRect
            return NSRect(x: origin.x + r.minX, y: origin.y + r.minY, width: 2, height: body.ascender - body.descender)
        }
        let index = atEnd ? storage.length - 1 : location
        let g = manager.glyphIndexForCharacter(at: index)
        let line = manager.lineFragmentRect(forGlyphAt: g, effectiveRange: nil)
        var count = 0
        let rects = manager.rectArray(forCharacterRange: NSRange(location: min(location, storage.length), length: 0),
                                      withinSelectedCharacterRange: NSRange(location: NSNotFound, length: 0), in: container, rectCount: &count)
        let x = count > 0 ? rects![0].minX : line.minX
        let onLineStart = location == 0 || (string as NSString).character(at: location - 1) == 10
        let font = storage.attribute(.font, at: onLineStart ? index : location - 1, effectiveRange: nil) as? NSFont ?? body
        let height = max(font.ascender - font.descender, 14)
        // From the baseline: the last line of the text has no line spacing under it, so its bottom can't be trusted.
        // An empty line reports its bottom as the baseline, so measure that one from the top.
        let bare = onLineStart && (string as NSString).character(at: index) == 10
        let baseline = line.minY + (bare ? font.ascender.rounded() : manager.location(forGlyphAt: g).y)
        return NSRect(x: origin.x + x, y: origin.y + baseline - font.ascender, width: 2, height: height)
    }

    private func placeCaret() {
        let show = !reading && chosenImage == nil && selectedRange().length == 0 && window?.firstResponder === self && window?.isKeyWindow == true && !hasMarkedText()
        caret.displayMode = show ? .automatic : .hidden
        guard show, editedFrom == .max else { return }
        caret.frame = caretRect(at: selectedRange().location)
    }

    func focusChanged() { placeCaret() }
    override func becomeFirstResponder() -> Bool { defer { DispatchQueue.main.async { self.placeCaret() } }; return super.becomeFirstResponder() }
    override func resignFirstResponder() -> Bool {
        if bar.field == nil { dismissMenus(); if chosenImage != nil { chosenImage = nil } }
        defer { DispatchQueue.main.async { self.placeCaret() } }; return super.resignFirstResponder()
    }
    override func draw(_ dirty: NSRect) { super.draw(dirty); drawPlaceholders() }
    override func drawInsertionPoint(in rect: NSRect, color: NSColor, turnedOn flag: Bool) {}

    func reveal(_ range: NSRange, select: Bool = true) {
        if select { setSelectedRange(range) }
        guard let scroll = enclosingScrollView else { return }
        let y = caretRect(at: range.location).minY - scroll.contentView.bounds.height * 0.3
        scroll.contentView.scroll(to: NSPoint(x: 0, y: max(0, min(y, frame.height - scroll.contentView.bounds.height))))
        scroll.reflectScrolledClipView(scroll.contentView)
    }

    // MARK: Mouse

    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        chosenLink = nil
        if let i = character(at: p) {
            if reading || event.modifierFlags.contains(.command), let go = destination(at: i) { go(); return }
        }
        if !reading, let i = nearestLine(at: p), case .task = markdown.lines[i].kind,
           let r = markRect(i), r.insetBy(dx: -4, dy: -4).contains(p) { toggleTask(i); return }
        if !reading, let hit = image(at: p) { window?.makeFirstResponder(self); select(hit); return }
        if isInBodyPrompt(p) { window?.makeFirstResponder(self); if enterBody() { return } }
        tracking = true
        super.mouseDown(with: event)
        tracking = false
        refreshActive(); placeCaret(); showSelectionBar()
    }

    private func character(at p: NSPoint) -> Int? {
        guard let container = textContainer, storage.length > 0 else { return nil }
        let q = NSPoint(x: p.x - textContainerOrigin.x, y: p.y - textContainerOrigin.y)
        let g = manager.glyphIndex(for: q, in: container)
        guard manager.boundingRect(forGlyphRange: NSRange(location: g, length: 1), in: container).contains(q) else { return nil }
        return manager.characterIndexForGlyph(at: g)
    }

    private func nearestLine(at p: NSPoint) -> Int? {
        storage.length == 0 ? nil : line(at: characterIndexForInsertion(at: p))
    }

    private func markRect(_ i: Int) -> NSRect? {
        let l = markdown.lines[i], g = manager.glyphIndexForCharacter(at: l.content.location + l.marker - 1)
        let r = manager.lineFragmentRect(forGlyphAt: g, effectiveRange: nil), at = manager.location(forGlyphAt: g), k = Theme.scale
        return NSRect(x: textContainerOrigin.x + r.minX + at.x, y: textContainerOrigin.y + r.minY + at.y - 14 * k, width: 17 * k, height: 15 * k)
    }

    override func mouseMoved(with event: NSEvent) {
        let here = convert(event.locationInWindow, from: nil)
        if [bar, slash].contains(where: { $0?.superview != nil && $0!.frame.contains(here) }) || (!reading && image(at: here) != nil) { NSCursor.arrow.set(); return }
        super.mouseMoved(with: event)
        if reading || event.modifierFlags.contains(.command), let i = character(at: convert(event.locationInWindow, from: nil)),
           destination(at: i) != nil { NSCursor.pointingHand.set() }
    }

    /// What a click on this character leads to: a link, a footnote, or back from one.
    func destination(at i: Int) -> (() -> Void)? {
        let a = storage.attributes(at: i, effectiveRange: nil)
        if let id = a[.note] as? String, let n = markdown.notes[id] {
            return { [unowned self] in jump(to: NSMaxRange(markdown.lines[n].content)) }
        }
        if let id = a[.mention] as? String, let back = markdown.mention(ofNote: id) { return { [unowned self] in jump(to: back) } }
        if let target = a[.target] as? String { return { [unowned self] in follow(target) } }
        return nil
    }

    /// Everything a click would follow, in order.
    private var links: [NSRange] {
        var out: [NSRange] = []
        for k in [NSAttributedString.Key.target, .note, .mention] {
            storage.enumerateAttribute(k, in: NSRange(location: 0, length: storage.length)) { value, r, _ in if value != nil { out.append(r) } }
        }
        return out.sorted { $0.location < $1.location }
    }

    /// Tab moves through the links, starting from what's on screen.
    private func stepLink(_ d: Int) {
        let all = links, seen = visibleRect
        guard !all.isEmpty else { owner?.flash("No links on this page"); return }
        let next: Int
        if let c = chosenLink, let i = all.firstIndex(of: c), seen.intersects(caretRect(at: c.location)) {
            next = (i + d + all.count) % all.count
        } else if d > 0 {
            next = all.firstIndex { caretRect(at: $0.location).minY >= seen.minY } ?? 0
        } else {
            next = all.lastIndex { caretRect(at: $0.location).maxY <= seen.maxY } ?? all.count - 1
        }
        chosenLink = all[next]
        if !seen.contains(caretRect(at: all[next].location)) { reveal(all[next], select: false) }
        if let window { NSAccessibility.post(element: window, notification: .announcementRequested, userInfo: [.announcement: "Link, " + text(all[next])]) }
    }

    /// Follows the link Tab has reached, or the one the caret is in.
    @objc func followLink(_ sender: Any?) {
        if reading {
            guard let r = chosenLink, let go = destination(at: r.location) else { owner?.flash("Press Tab to choose a link"); return }
            chosenLink = nil; go(); return
        }
        let at = selectedRange().location
        // The caret may be in the address, or just past the end.
        let span = enclosing(selectedRange()) { switch $0.kind { case .link, .note: return true; default: return false } }
        for i in [span?.inner.location, at, at - 1].compactMap({ $0 }) where i >= 0 && i < storage.length {
            if let go = destination(at: i) { go(); return }
        }
        owner?.flash("Put the cursor in a link to follow it")
    }

    private func jump(to location: Int) { reveal(NSRange(location: location, length: 0), select: !reading) }

    func jump(toSection name: String) {
        guard let at = markdown.location(ofAnchor: name) else { owner?.flash("No heading here matches #\(name.removingPercentEncoding ?? name)"); return }
        jump(to: at)
    }

    /// `other.md#section`, unless that is the file's real name.
    private func section(of target: String) -> (file: String, name: String)? {
        guard let hash = target.lastIndex(of: "#"), hash != target.startIndex, case let .local(u)? = ImageLocation(target, base: baseURL),
              target.lowercased().hasPrefix("file:") || !FileManager.default.fileExists(atPath: u.path) else { return nil }
        return (String(target[..<hash]), String(target[target.index(after: hash)...]))
    }

    private func follow(_ target: String) {
        if target.hasPrefix("#") { jump(toSection: String(target.dropFirst())); return }
        if target.lowercased().hasPrefix("mailto:"), let u = URL(string: target) { NSWorkspace.shared.open(u); return }
        let part = section(of: target)
        switch ImageLocation(part?.file ?? target, base: baseURL) {
        case let .remote(u)? where u.scheme != "data": NSWorkspace.shared.open(u)
        case let .local(u)?: owner?.open(u, at: part?.name)
        default: NSSound.beep()
        }
    }

    // MARK: Keys

    override func doCommand(by selector: Selector) {
        if menuHandles(selector) { return }
        if selector == #selector(moveDown(_:)), enterBody() { return }
        if selector == #selector(deleteBackward(_:)), startsWithTitle, string == "# " { insertText("", replacementRange: NSRange(location: 0, length: 2)); return }
        super.doCommand(by: selector)
    }

    override func insertText(_ string: Any, replacementRange: NSRange) {
        let typed = string as? String ?? (string as? NSAttributedString)?.string, at = selectedRange()
        // Typing on a selected image writes its caption.
        if chosenImage != nil, replacementRange.location == NSNotFound { editCaption() }
        let opens = typed == "/" && at.length == 0 && slash == nil && chosenImage == nil && !reading && current.content.length == 0
        var text = string
        if let typed, isTitle(typed) { text = "# " + typed }
        super.insertText(text, replacementRange: replacementRange)
        if opens { openSlash() } else if typed == "#", slash == nil, sectionBeingTyped != nil { openSections() }
    }

    override func keyDown(with event: NSEvent) {
        guard reading, event.modifierFlags.intersection([.command, .control, .option]).isEmpty else { super.keyDown(with: event); return }
        switch event.charactersIgnoringModifiers {
        case "j": scrollBy(80)
        case "k": scrollBy(-80)
        case " ": page(1)
        case "g": scrollToBeginningOfDocument(nil)
        case "G": scrollToEndOfDocument(nil)
        default:
            switch event.keyCode {
            case 48: stepLink(event.modifierFlags.contains(.shift) ? -1 : 1)
            case 36 where chosenLink != nil, 76 where chosenLink != nil: followLink(nil)
            case 53: if chosenLink != nil { chosenLink = nil } else if !event.isARepeat { owner?.leave() }
            case 125: scrollBy(80)
            case 126: scrollBy(-80)
            case 49: page(event.modifierFlags.contains(.shift) ? -1 : 1)
            default: super.keyDown(with: event)
            }
        }
    }

    private func page(_ direction: CGFloat) { scrollBy(direction * (enclosingScrollView?.contentView.bounds.height ?? 600) * 0.85) }
    private func scrollBy(_ dy: CGFloat) {
        guard let scroll = enclosingScrollView else { return }
        let clip = scroll.contentView
        let y = max(0, min(clip.bounds.minY + dy, frame.height - clip.bounds.height + scroll.contentInsets.bottom))
        NSAnimationContext.runAnimationGroup { c in
            c.duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : 0.14
            clip.animator().setBoundsOrigin(NSPoint(x: 0, y: y))
        }
        scroll.reflectScrolledClipView(clip)
    }

    private var current: Line { markdown.lines[line(at: selectedRange().location)] }
    private func text(_ r: NSRange) -> String { (string as NSString).substring(with: r) }

    override func insertNewline(_ sender: Any?) {
        guard !hasMarkedText() else { super.insertNewline(sender); return }
        let l = current, at = selectedRange()
        if l.isList || l.kind == .quote {
            if l.body.length == 0 || text(l.body).allSatisfy(\.isWhitespace) {
                insertText("", replacementRange: l.content); return   // an empty item ends the list
            }
            guard at.location >= l.body.location else { insertText("\n", replacementRange: at); return }
            insertText("\n" + nextMarker(l), replacementRange: at); return
        }
        switch l.kind {
        // Return starts a paragraph, as in any word processor; Shift-Return breaks the line.
        case .paragraph, .heading, .note: insertText(at.location == l.content.location ? "\n" : "\n\n", replacementRange: at)
        default: insertText("\n", replacementRange: at)
        }
    }

    override func insertLineBreak(_ sender: Any?) { insertText("\n", replacementRange: selectedRange()) }

    private func nextMarker(_ l: Line) -> String {
        let marker = text(NSRange(location: l.content.location, length: l.marker))
        switch l.kind {
        case .ordered:
            let lead = String(marker.prefix(l.indent)), digits = marker.dropFirst(l.indent).prefix(while: \.isNumber)
            return lead + String((Int(digits) ?? 0) + 1) + String(marker.dropFirst(l.indent + digits.count))
        case .task: return String(marker.prefix(l.indent + 2)) + "[ ] "
        default: return marker
        }
    }

    override func deleteBackward(_ sender: Any?) {
        let at = selectedRange(), l = current
        if at.length == 0, l.marker > 0, at.location == l.body.location, l.isList || l.kind == .quote || !active.isEmpty {
            // Unindent, then drop the marker, in single presses.
            if l.indent > 0 { insertBacktab(sender) } else { insertText("", replacementRange: NSRange(location: l.content.location, length: l.marker)) }
            return
        }
        if at.length == 0, at.location == l.content.location, at.location >= 2, !l.isVerbatim,
           text(NSRange(location: at.location - 2, length: 2)) == "\n\n" {
            insertText("", replacementRange: NSRange(location: at.location - 2, length: 2)); return
        }
        super.deleteBackward(sender)
    }

    /// The empty line that separates two paragraphs. It's spacing, not somewhere to write.
    private func isGap(_ location: Int) -> Bool {
        guard location <= markdown.chars.count else { return false }
        let i = line(at: location)
        return i > 0 && i + 1 < markdown.lines.count && markdown.lines[i].kind == .blank && markdown.lines[i].content.length == 0 && markdown.lines[i - 1].kind != .blank
    }
    private func step(_ move: () -> Void) {
        stepping = true
        move()
        if selectedRange().length == 0, isGap(selectedRange().location) { move() }
        stepping = false
    }
    override func moveUp(_ sender: Any?) { step { super.moveUp(sender) } }
    override func moveDown(_ sender: Any?) { step { super.moveDown(sender) } }

    override func deleteForward(_ sender: Any?) {
        let at = selectedRange()
        // Joins two paragraphs in one go, like backspace from the other side.
        if at.length == 0, !current.isVerbatim, at.location + 2 <= storage.length, text(NSRange(location: at.location, length: 2)) == "\n\n" {
            insertText("", replacementRange: NSRange(location: at.location, length: 2)); return
        }
        super.deleteForward(sender)
    }

    override func insertTab(_ sender: Any?) {
        let l = current
        guard l.isList else {
            // In prose a leading tab would quietly turn the line into a code block.
            if l.isVerbatim { insertText("    ", replacementRange: selectedRange()) } else { _ = enterBody() }
            return
        }
        let width: Int
        if case .ordered = l.kind { width = 3 } else { width = 2 }
        edit(l.content.location, 0, String(repeating: " ", count: width))
    }

    override func insertBacktab(_ sender: Any?) {
        let l = current
        guard l.isList, l.indent > 0 else { return }
        var width = 2
        if case .ordered = l.kind { width = 3 }
        edit(l.content.location, min(width, l.indent), "")
    }

    /// Replaces text at the start of a line while keeping the caret where it was in the words.
    private func edit(_ location: Int, _ length: Int, _ new: String) {
        let at = selectedRange(), delta = (new as NSString).length - length
        insertText(new, replacementRange: NSRange(location: location, length: length))
        setSelectedRange(NSRange(location: max(location, at.location + delta), length: at.length))
    }

    // MARK: Formatting

    /// Makes several replacements as one undoable edit and keeps the same words selected.
    private func apply(_ edits: [(range: NSRange, text: String)]) {
        guard let first = edits.map(\.range.location).min(), let last = edits.map({ NSMaxRange($0.range) }).max() else { return }
        let r = selectedRange(), sorted = edits.sorted { $0.range.location < $1.range.location }
        func moved(_ p: Int, start: Bool) -> Int {
            var out = p
            for e in sorted {
                let delta = (e.text as NSString).length - e.range.length
                if NSMaxRange(e.range) <= p, e.range.location < p || start { out += delta } else if e.range.location < p { out -= p - e.range.location }
            }
            return out
        }
        let whole = NSRange(location: first, length: last - first)
        let shifted = edits.map { (NSRange(location: $0.range.location - first, length: $0.range.length), $0.text) }
        let a = moved(r.location, start: true), b = r.length == 0 ? a : moved(NSMaxRange(r), start: false)
        insertText(Images.rewrite(text(whole), shifted), replacementRange: whole)
        setSelectedRange(NSRange(location: a, length: max(0, b - a)))
    }

    /// The innermost span of a kind that holds the whole range.
    func enclosing(_ r: NSRange, where matches: (Span) -> Bool) -> Span? {
        func find(_ spans: [Span]) -> Span? {
            for s in spans where s.full.location <= r.location && NSMaxRange(r) <= NSMaxRange(s.full) {
                return find(s.children) ?? (matches(s) ? s : nil)
            }
            return nil
        }
        return find(markdown.spans(for: markdown.lines[line(at: r.location)]))
    }

    private func marked(_ r: NSRange, _ mark: String) -> Span? {
        enclosing(r) {
            switch $0.kind {
            case .bold: return mark == "**"
            case .italic: return mark == "*"
            case .boldItalic: return mark == "**" || mark == "*"
            case .strike: return mark == "~~"
            case .code: return mark == "`"
            default: return false
            }
        }
    }

    /// The selected words, line by line, without surrounding spaces or markers.
    private func pieces(of r: NSRange) -> [NSRange] {
        guard r.length > 0 else { return [] }
        return (line(at: r.location)...line(at: NSMaxRange(r) - 1)).compactMap { i in
            let l = markdown.lines[i]
            var p = NSIntersectionRange(l.body, r)
            guard !l.isVerbatim, l.kind != .rule, p.length > 0 else { return nil }
            let s = Array(text(p).utf16)
            let lead = s.prefix { $0 == 32 || $0 == 9 }.count, trail = s.reversed().prefix { $0 == 32 || $0 == 9 }.count
            guard lead < s.count else { return nil }
            p.location += lead; p.length -= lead + trail
            return p
        }
    }

    func isMarked(_ mark: String) -> Bool {
        let p = pieces(of: selectedRange())
        return !p.isEmpty && p.allSatisfy { marked($0, mark) != nil }
    }

    private func wrap(_ mark: String) {
        guard !reading else { return }
        let n = (mark as NSString).length, s = string as NSString
        var r = selectedRange()
        if r.length == 0 {
            // Step out if we're just inside an empty pair, otherwise act on the word.
            if r.location >= n, r.location + n <= s.length, s.substring(with: NSRange(location: r.location - n, length: n)) == mark,
               s.substring(with: NSRange(location: r.location, length: n)) == mark, marked(r, mark) == nil {
                insertText("", replacementRange: NSRange(location: r.location - n, length: n * 2)); return
            }
            let word = selectionRange(forProposedRange: r, granularity: .selectByWord)
            guard text(word).rangeOfCharacter(from: .alphanumerics) != nil else {
                insertText(mark + mark, replacementRange: r)
                setSelectedRange(NSRange(location: r.location + n, length: 0)); return
            }
            setSelectedRange(word); r = word
        }
        let words = pieces(of: r)
        guard !words.isEmpty else { return }
        if isMarked(mark) {
            var seen = Set<Int>()
            apply(words.compactMap { marked($0, mark) }.filter { seen.insert($0.full.location).inserted }.flatMap { span in
                // Both halves of *** go together, so take only the part being switched off.
                [(range: NSRange(location: span.inner.location - n, length: n), text: ""), (range: NSRange(location: NSMaxRange(span.inner), length: n), text: "")]
            })
        } else {
            apply(words.filter { marked($0, mark) == nil }.flatMap { [(range: NSRange(location: $0.location, length: 0), text: mark), (range: NSRange(location: NSMaxRange($0), length: 0), text: mark)] })
        }
    }

    @objc func bold(_ sender: Any?) { wrap("**") }
    @objc func italic(_ sender: Any?) { wrap("*") }
    @objc func strike(_ sender: Any?) { wrap("~~") }
    @objc func inlineCode(_ sender: Any?) { wrap("`") }

    private func prefix(_ marker: String) {
        guard !reading else { return }
        let r = selectedRange(), a = line(at: r.location), b = r.length == 0 ? a : line(at: NSMaxRange(r) - 1)
        let chosen = (a...b).filter { a == b || (markdown.lines[$0].kind != .blank && !markdown.lines[$0].isVerbatim) }
        let old = chosen.map { i -> NSRange in
            let l = markdown.lines[i]
            var length = l.marker
            if case .heading = l.kind {} else if !l.isList && l.kind != .quote { length = 0 }
            return NSRange(location: l.content.location, length: length)
        }
        let numbered = marker == "1. "
        let same = old.allSatisfy { numbered ? text($0).hasSuffix(". ") : text($0) == marker }
        apply(old.enumerated().map { n, range in (range: range, text: same ? "" : numbered ? "\(n + 1). " : marker) })
    }

    @objc func heading1(_ sender: Any?) { prefix("# ") }
    @objc func heading2(_ sender: Any?) { prefix("## ") }
    @objc func heading3(_ sender: Any?) { prefix("### ") }
    @objc func plainParagraph(_ sender: Any?) { prefix("") }
    @objc func bulletList(_ sender: Any?) { prefix("- ") }
    @objc func numberedList(_ sender: Any?) { prefix("1. ") }
    @objc func taskList(_ sender: Any?) { prefix("- [ ] ") }
    @objc func blockQuote(_ sender: Any?) { prefix("> ") }

    @objc func completeTask(_ sender: Any?) {
        let i = line(at: selectedRange().location)
        if case .task = markdown.lines[i].kind { toggleTask(i) } else { NSSound.beep() }
    }

    private func toggleTask(_ i: Int) {
        guard case let .task(_, done) = markdown.lines[i].kind else { return }
        let l = markdown.lines[i]
        edit(NSIntersectionRange(l.content, NSRange(location: l.content.location + l.indent + 3, length: 1)).location, 1, done ? " " : "x")
    }

    @objc func link(_ sender: Any?) {
        guard !reading else { return }
        let r = selectedRange()
        let url = NSPasteboard.general.string(forType: .string).flatMap(Self.webURL) ?? ""
        insertText("[\(text(r))](\(url))", replacementRange: r)
        let words = r.location + 1 + r.length
        setSelectedRange(NSRange(location: r.length == 0 ? r.location + 1 : url.isEmpty ? words + 2 : words + 3 + (url as NSString).length, length: 0))
    }

    @objc func unwrap(_ sender: Any?) { guard !reading else { return }; replaceAll(with: markdown.unwrapped) }

    // MARK: Images

    /// Puts each image on its own line and leaves the caret in the first caption.
    func insert(images: [String]) {
        guard !reading, !images.isEmpty else { return }
        let r = selectedRange(), s = string as NSString
        let before = s.substring(to: r.location), after = s.substring(from: NSMaxRange(r))
        let lead = before.isEmpty || before.hasSuffix("\n\n") ? "" : before.hasSuffix("\n") ? "\n" : "\n\n"
        let trail = after.isEmpty || after.hasPrefix("\n\n") ? "" : after.hasPrefix("\n") ? "\n" : "\n\n"
        insertText(lead + images.map { "![](\($0))" }.joined(separator: "\n\n") + trail, replacementRange: r)
        setSelectedRange(NSRange(location: r.location + (lead as NSString).length + 2, length: 0))
        scrollRangeToVisible(selectedRange())
    }

    @objc func insertImage(_ sender: Any?) {
        guard !reading, let window else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = true
        panel.beginSheetModal(for: window) { if $0 == .OK { self.insert(files: panel.urls) } }
    }

    private func insert(files: [URL]) { insert(images: files.map { Images.path(to: $0, from: baseURL) }) }

    static func webURL(_ s: String) -> String? {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        guard t.lowercased().hasPrefix("http://") || t.lowercased().hasPrefix("https://"),
              t.rangeOfCharacter(from: .whitespacesAndNewlines) == nil, URL(string: t) != nil else { return nil }
        return t.replacingOccurrences(of: "(", with: "%28").replacingOccurrences(of: ")", with: "%29")
    }

    private static func isImage(_ path: String) -> Bool { Images.extensions.contains((path as NSString).pathExtension.lowercased()) }

    private func files(on pb: NSPasteboard) -> [URL] {
        pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
    }

    override func validateUserInterfaceItem(_ item: NSValidatedUserInterfaceItem) -> Bool {
        if item.action == #selector(paste(_:)) { return !reading }
        return super.validateUserInterfaceItem(item)
    }

    override func paste(_ sender: Any?) {
        guard !reading else { return }
        let pb = NSPasteboard.general
        let images = files(on: pb).filter { Self.isImage($0.path) }
        if !images.isEmpty { insert(files: images); return }
        if let s = pb.string(forType: .string) {
            let r = selectedRange()
            if let url = Self.webURL(s), !current.isVerbatim {
                let isURLSlot = r.location > 1 && text(NSRange(location: r.location - 2, length: 2)) == "]("
                if r.length > 0, !text(r).contains("\n"), Self.webURL(text(r)) == nil {
                    insertText("[\(text(r))](\(url))", replacementRange: r); return
                }
                if !isURLSlot, let path = URL(string: url)?.path, Self.isImage(path) { insert(images: [url]); return }
                insertText(isURLSlot ? url : s.trimmingCharacters(in: .whitespacesAndNewlines), replacementRange: r); return
            }
            insertText(s.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n"), replacementRange: r)
            return
        }
        if let image = NSImage(pasteboard: pb), let file = save(image) { insert(files: [file]); return }
        NSSound.beep()
    }

    /// Pasted pictures go next to the article, or into Drafts until it has been saved.
    private func save(_ image: NSImage) -> URL? {
        guard let tiff = image.tiffRepresentation, let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) else { return nil }
        let dir = baseURL?.appendingPathComponent("images") ?? Drafts.folder
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd-HHmmss"
        let file = Drafts.free("image-\(f.string(from: Date())).png", in: dir)
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try png.write(to: file, options: .withoutOverwriting)
            return file
        } catch { NSDocumentController.shared.presentError(error); return nil }
    }

    override var acceptableDragTypes: [NSPasteboard.PasteboardType] { super.acceptableDragTypes + [.fileURL] }

    override func draggingEntered(_ info: NSDraggingInfo) -> NSDragOperation {
        files(on: info.draggingPasteboard).isEmpty ? super.draggingEntered(info) : .copy
    }
    override func draggingUpdated(_ info: NSDraggingInfo) -> NSDragOperation {
        files(on: info.draggingPasteboard).isEmpty ? super.draggingUpdated(info) : .copy
    }
    override func performDragOperation(_ info: NSDraggingInfo) -> Bool {
        let dropped = files(on: info.draggingPasteboard)
        guard !dropped.isEmpty else { return super.performDragOperation(info) }
        let images = dropped.filter { Self.isImage($0.path) }
        if images.isEmpty { dropped.forEach { owner?.open($0, at: nil) }; return true }
        guard !reading else { return false }
        setSelectedRange(NSRange(location: characterIndexForInsertion(at: convert(info.draggingLocation, from: nil)), length: 0))
        insert(files: images)
        window?.makeFirstResponder(self)
        return true
    }

    // MARK: Find

    func highlight(_ matches: [NSRange], current: Int?) {
        let all = NSRange(location: 0, length: storage.length)
        manager.removeTemporaryAttribute(.backgroundColor, forCharacterRange: all)
        for (i, r) in matches.enumerated() where NSMaxRange(r) <= storage.length {
            let c = i == current ? NSColor(0xFFD95A, 0x8A6A10) : NSColor(0xFFF1BF, 0x4B4020)
            manager.addTemporaryAttribute(.backgroundColor, value: c, forCharacterRange: r)
        }
    }

    func matches(for query: String) -> [NSRange] {
        guard !query.isEmpty else { return [] }
        let s = string as NSString
        var out: [NSRange] = [], from = 0
        while from < s.length, out.count < 5000 {
            let r = s.range(of: query, options: [.caseInsensitive, .diacriticInsensitive], range: NSRange(location: from, length: s.length - from))
            if r.location == NSNotFound { break }
            out.append(r); from = NSMaxRange(r)
        }
        return out
    }
}

enum Drafts {
    static let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Page/Drafts").standardizedFileURL

    static func free(_ name: String, in dir: URL) -> URL {
        let n = name as NSString
        var url = dir.appendingPathComponent(name), i = 2
        while FileManager.default.fileExists(atPath: url.path) {
            url = dir.appendingPathComponent("\(n.deletingPathExtension)-\(i).\(n.pathExtension)"); i += 1
        }
        return url
    }
}
