import AppKit
import PageCore

/// The three inline menus: for selected words, for an empty line, and for an image.
extension Editor {
    struct ImageChoice: Equatable { var line: Int, index: Int }

    // MARK: Placing

    private func place(_ panel: FloatingPanel, above target: NSRect, inside: Bool = false, preferBelow: Bool = false) {
        let size = panel.frame.size, visible = visibleRect
        let above = target.minY - size.height - 8, below = target.maxY + 8
        var y = preferBelow ? below : above
        if inside { y = target.height > 90 ? max(target.minY + 12, visible.minY + 12) : above }
        if !preferBelow, y < visible.minY + 4 { y = inside ? target.minY + 6 : below }
        if preferBelow, below + size.height > visible.maxY - 4, above > visible.minY { y = above }
        let x = min(max(target.midX - size.width / 2, 12), bounds.width - size.width - 12)
        panel.setFrameOrigin(NSPoint(x: x.rounded(), y: y.rounded()))
        if panel.superview !== self { addSubview(panel) }
    }

    func dismissMenus() {
        if bar.superview != nil { bar.removeFromSuperview() }
        closeSlash()
    }

    // MARK: Words

    /// Shown when a mouse selection ends; selecting from the keyboard leaves the page alone.
    func showSelectionBar() {
        let r = selectedRange()
        guard !reading, r.length > 0, markdown.lines[line(at: r.location)...line(at: NSMaxRange(r) - 1)].contains(where: { !$0.isVerbatim && $0.kind != .blank }) else { return }
        func act(_ change: @escaping () -> Void) -> () -> Void {
            { [weak self] in guard let self else { return }; self.window?.makeFirstResponder(self); change(); self.showSelectionBar() }
        }
        let l = markdown.lines[line(at: r.location)]
        let heading: Bool, quote = l.kind == .quote
        if case .heading = l.kind { heading = true } else { heading = false }
        let oneLine = line(at: r.location) == line(at: NSMaxRange(r) - 1)
        var items: [InlineBar.Item] = [
            .button("Bold ⌘B", symbol: "bold", on: isMarked("**"), run: act { self.bold(nil) }),
            .button("Italic ⌘I", symbol: "italic", on: isMarked("*"), run: act { self.italic(nil) }),
            .button("Code ⌘E", symbol: "chevron.left.forwardslash.chevron.right", on: isMarked("`"), run: act { self.inlineCode(nil) }),
        ]
        if oneLine { items.append(.button("Link ⌘L", symbol: "link", on: enclosingLink(r) != nil) { [weak self] in self?.askForLink() }) }
        items += [
            .separator,
            .button("Heading ⌘2", symbol: "textformat.size", on: heading, run: act { heading ? self.plainParagraph(nil) : self.heading2(nil) }),
            .button("Quote ⌘'", symbol: "text.quote", on: quote, run: act { self.blockQuote(nil) }),
        ]
        bar.show(items)
        let a = caretRect(at: r.location), b = caretRect(at: NSMaxRange(r))
        place(bar, above: abs(a.minY - b.minY) < 4 ? a.union(b) : NSRect(x: a.minX, y: a.minY, width: 160, height: max(b.maxY - a.minY, a.height)))
    }

    private func enclosingLink(_ r: NSRange) -> Span? {
        enclosing(r) { if case .link = $0.kind { return true }; return false }
    }

    private func askForLink() {
        let r = selectedRange(), old = enclosingLink(r)
        var value = NSPasteboard.general.string(forType: .string).flatMap(Self.webURL) ?? ""
        if case let .link(url)? = old?.kind { value = url }
        bar.ask("Paste a link", value, cancel: { [weak self] in self?.backToText(); self?.showSelectionBar() }) { [weak self] url in
            guard let self else { return }
            self.backToText()
            let s = self.string as NSString, target = Images.safe(url)
            if let old {
                if url.isEmpty {
                    self.insertText(s.substring(with: old.inner), replacementRange: old.full)
                    self.setSelectedRange(NSRange(location: old.full.location, length: old.inner.length))
                } else if let d = old.destination { self.insertText(target, replacementRange: d); self.setSelectedRange(r) }
            } else if !url.isEmpty {
                self.insertText("[\(s.substring(with: r))](\(target))", replacementRange: r)
                self.setSelectedRange(NSRange(location: r.location + 1, length: r.length))
            }
            self.dismissMenus()
        }
        bar.typed = { [weak self] in self?.suggestSections(for: $0) }
        bar.keys = { [weak self] in self?.slash != nil && self?.menuHandles($0) == true }
    }

    private func backToText() { window?.makeFirstResponder(self) }

    // MARK: Links to headings

    private func sectionMenu(_ run: @escaping (_ title: String, _ link: String) -> Void) -> SlashMenu? {
        let items = markdown.headings.filter { !$0.anchor.isEmpty }.map { h in
            (words: h.anchor, item: Palette.Item(title: h.title, detail: "", symbol: "number", always: true) { run(h.title, "#" + h.anchor) })
        }
        return items.isEmpty ? nil : SlashMenu(items, sections: true) { [weak self] in self?.pick($0) }
    }

    /// The `#…` around the caret in `[words](#…)`, and how much of it is before the caret.
    var sectionBeingTyped: (range: NSRange, query: String)? {
        let at = selectedRange(), l = markdown.lines[line(at: at.location)], s = string as NSString
        guard !reading, at.length == 0, !l.isVerbatim, at.location >= l.content.location else { return nil }
        let before = s.range(of: "\\]\\(#[^\\s()]*$", options: .regularExpression, range: NSRange(location: l.content.location, length: at.location - l.content.location))
        guard before.location != NSNotFound else { return nil }
        let after = s.range(of: "^[^\\s()]*", options: .regularExpression, range: NSRange(location: at.location, length: NSMaxRange(l.content) - at.location))
        let start = before.location + 2
        return (NSRange(location: start, length: at.location - start + (after.location == NSNotFound ? 0 : after.length)),
                s.substring(with: NSRange(location: start + 1, length: at.location - start - 1)))
    }

    func openSections() {
        slash = sectionMenu { [unowned self] title, link in
            guard let r = sectionBeingTyped?.range else { return }
            let s = string as NSString
            // `[](#` has no words yet, so the heading's own will do.
            let bare = r.location >= 3 && s.substring(with: NSRange(location: r.location - 3, length: 3)) == "[]("
            let from = bare ? r.location - 2 : r.location
            var whole = NSRange(location: from, length: NSMaxRange(r) - from)
            if NSMaxRange(whole) < s.length, s.character(at: NSMaxRange(whole)) == 41 { whole.length += 1 }
            insertText((bare ? Markdown.escape(title) + "](" : "") + link + ")", replacementRange: whole)
        }
        updateSlash()
    }

    /// The same list, for the link field.
    private func suggestSections(for typed: String) {
        guard typed.hasPrefix("#") else { closeSlash(); return }
        if slash == nil { slash = sectionMenu { [unowned self] _, link in bar.answer(link) } }
        guard let slash, slash.filter(String(typed.dropFirst())) else { closeSlash(); return }
        place(slash, above: bar.frame, preferBelow: true)
    }

    // MARK: Empty line

    func openSlash() {
        func item(_ title: String, _ symbol: String, _ keys: String, _ words: String, _ run: @escaping () -> Void) -> (words: String, item: Palette.Item) {
            (words, Palette.Item(title: title, detail: "", symbol: symbol, keys: keys, always: true, run: run))
        }
        let contents = markdown.contents(at: selectedRange().location)
        var items = [
            item("Image", "photo", "⇧⌘I", "image picture photo") { [unowned self] in insertImage(nil) },
            item("Heading", "textformat.size", "⌘2", "heading title h2") { [unowned self] in heading2(nil) },
            item("List", "list.bullet", "⇧⌘8", "list bullets") { [unowned self] in bulletList(nil) },
            item("Tasks", "checklist", "⇧⌘9", "tasks todo checklist") { [unowned self] in taskList(nil) },
            item("Quote", "text.quote", "⌘'", "quote blockquote") { [unowned self] in blockQuote(nil) },
            item("Code block", "curlybraces", "", "code block") { [unowned self] in insertCodeBlock() },
            item("Divider", "minus", "", "divider rule line") { [unowned self] in insertDivider() },
        ]
        // Only when there are headings to list.
        if !contents.isEmpty { items.append(item("Contents", "list.bullet.indent", "", "contents toc index") { [unowned self] in insertContents() }) }
        let menu = SlashMenu(items) { [weak self] in self?.pick($0) }
        slash = menu
        updateSlash()
    }

    func updateSlash() {
        guard let slash, bar.field == nil else { return }
        if slash.sections {
            guard let link = sectionBeingTyped, slash.filter(link.query) else { closeSlash(); return }
            var at = caretRect(at: link.range.location)
            at.size.width = slash.frame.width
            place(slash, above: at, preferBelow: true)
            return
        }
        let l = markdown.lines[line(at: selectedRange().location)], s = (string as NSString).substring(with: l.content)
        guard s.hasPrefix("/"), selectedRange() == NSRange(location: NSMaxRange(l.content), length: 0), slash.filter(String(s.dropFirst())) else { closeSlash(); return }
        var at = caretRect(at: l.content.location)
        at.size.width = slash.frame.width
        place(slash, above: at, preferBelow: true)
    }

    func closeSlash() { slash?.removeFromSuperview(); slash = nil }

    private func pick(_ item: Palette.Item) {
        let clears = slash?.sections == false
        closeSlash()
        guard clears else { item.run(); return }
        insertText("", replacementRange: markdown.lines[line(at: selectedRange().location)].content)
        item.run()
    }

    private func insertCodeBlock() {
        let at = selectedRange().location
        insertText("```\n\n```", replacementRange: selectedRange())
        setSelectedRange(NSRange(location: at + 4, length: 0))
    }

    private func insertContents() {
        let at = selectedRange(), list = markdown.contents(at: at.location)
        insertText(list + (at.location == (string as NSString).length ? "\n\n" : ""), replacementRange: at)
    }

    private func insertDivider() {
        let i = line(at: selectedRange().location)
        // Right under a paragraph, --- would turn that paragraph into a heading.
        let gap = i > 0 && markdown.lines[i - 1].kind != .blank ? "\n" : ""
        insertText(gap + "---\n\n", replacementRange: selectedRange())
    }

    // MARK: Images

    private func spans(ofImagesIn i: Int) -> [(image: Span, outer: Span)] {
        func walk(_ s: Span, _ outer: Span) -> [(Span, Span)] {
            if case .image = s.kind { return [(s, outer)] }
            return s.children.flatMap { walk($0, $0.full == s.inner && s.children.count == 1 ? outer : $0) }
        }
        guard markdown.lines.indices.contains(i) else { return [] }
        return markdown.spans(for: markdown.lines[i]).flatMap { walk($0, $0) }.filter { $0.0.destination != nil }.map { (image: $0.0, outer: $0.1) }
    }

    func image(at p: NSPoint) -> ImageChoice? {
        guard let hit = manager.image(at: NSPoint(x: p.x - textContainerOrigin.x, y: p.y - textContainerOrigin.y)) else { return nil }
        return ImageChoice(line: line(at: hit.character), index: hit.index)
    }

    func select(_ choice: ImageChoice) {
        let all = spans(ofImagesIn: choice.line)
        guard !reading, all.indices.contains(choice.index) else { return }
        dismissMenus()
        chosenImage = nil
        changingImage = true
        chosenImage = choice
        setSelectedRange(NSRange(location: markdown.lines[choice.line].content.location, length: 0))
        changingImage = false
        showImageBar()
    }

    func showImageBar() {
        guard let choice = chosenImage, bar.field == nil, let rect = manager.imageRect(markdown.lines[choice.line].range.location, choice.index),
              case let all = spans(ofImagesIn: choice.line), all.indices.contains(choice.index), case let .image(_, url) = all[choice.index].image.kind else { return }
        let hosted: Bool
        if case .remote? = ImageLocation(url, base: baseURL) { hosted = true } else { hosted = false }
        bar.show([
            .button("Edit caption ↩", symbol: "captions.bubble", title: "Caption") { [weak self] in self?.editCaption() },
            .button("Change where the image comes from", symbol: "link", title: "Set URL") { [weak self] in self?.askForImageURL() },
            .button("Use another file", symbol: "arrow.triangle.2.circlepath", title: "Replace") { [weak self] in self?.replaceImage() },
            .separator,
            .button("Remove ⌫", symbol: "trash") { [weak self] in self?.removeImage() },
            .label(hosted ? "Hosted" : "Local file"),
        ])
        place(bar, above: rect.offsetBy(dx: textContainerOrigin.x, dy: textContainerOrigin.y), inside: true)
        needsDisplay = true
    }

    private var chosenSpan: (image: Span, outer: Span)? {
        guard let c = chosenImage, case let all = spans(ofImagesIn: c.line), all.indices.contains(c.index) else { return nil }
        return all[c.index]
    }

    func editCaption() {
        guard let span = chosenSpan?.image else { return }
        backToText()
        setSelectedRange(NSRange(location: NSMaxRange(span.inner), length: 0))
        scrollRangeToVisible(selectedRange())
    }

    private func point(_ choice: ImageChoice, at destination: NSRange, to new: String) {
        insertText(new, replacementRange: destination)
        select(choice)
    }

    private func askForImageURL() {
        guard let choice = chosenImage, case let .image(_, url)? = chosenSpan?.image.kind, let d = chosenSpan?.image.destination else { return }
        let hosted: Bool
        if case .remote? = ImageLocation(url, base: baseURL) { hosted = true } else { hosted = false }
        let value = hosted ? url : NSPasteboard.general.string(forType: .string).flatMap(Self.webURL) ?? ""
        bar.ask("Paste the image’s URL", value, cancel: { [weak self] in self?.backToText(); self?.select(choice) }) { [weak self] new in
            guard let self else { return }
            self.backToText()
            if new.isEmpty || new == url { self.select(choice) } else { self.point(choice, at: d, to: Images.safe(new)) }
        }
        if let rect = manager.imageRect(markdown.lines[choice.line].range.location, choice.index) {
            place(bar, above: rect.offsetBy(dx: textContainerOrigin.x, dy: textContainerOrigin.y), inside: true)
        }
    }

    private func replaceImage() {
        guard let window, let choice = chosenImage, let d = chosenSpan?.image.destination else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.beginSheetModal(for: window) { [weak self] in
            guard let self, $0 == .OK, let file = panel.url else { return }
            self.point(choice, at: d, to: Images.path(to: file, from: self.baseURL))
        }
    }

    func removeImage() {
        guard let choice = chosenImage, let span = chosenSpan else { return }
        backToText()
        let l = markdown.lines[choice.line]
        var r = span.outer.full
        if markdown.isFigure(l, markdown.spans(for: l)), spans(ofImagesIn: choice.line).count == 1 {
            r = l.range
            if choice.line + 1 < markdown.lines.count, markdown.lines[choice.line + 1].kind == .blank { r.length += markdown.lines[choice.line + 1].range.length }
        }
        insertText("", replacementRange: r)
    }

    // MARK: Keys

    /// Lets an open menu have the key first. True when it used it.
    func menuHandles(_ s: Selector) -> Bool {
        if let slash {
            switch s {
            case #selector(moveUp(_:)): slash.list.move(-1); return true
            case #selector(moveDown(_:)): slash.list.move(1); return true
            case #selector(insertNewline(_:)), #selector(insertTab(_:)): if let i = slash.list.current { pick(i) }; return true
            case #selector(cancelOperation(_:)), #selector(complete(_:)): closeSlash(); return true
            default: return false
            }
        }
        if chosenImage != nil {
            switch s {
            case #selector(insertNewline(_:)): editCaption(); return true
            case #selector(deleteBackward(_:)), #selector(deleteForward(_:)): removeImage(); return true
            case #selector(cancelOperation(_:)), #selector(complete(_:)): setSelectedRange(selectedRange()); return true
            default: return false
            }
        }
        if s == #selector(cancelOperation(_:)), bar.superview == nil {
            // Nothing left to close but the page. Holding the key down only closes the menu.
            if let e = NSApp.currentEvent, e.type == .keyDown, e.isARepeat { return true }
            owner?.leave(); return true
        }
        if s == #selector(cancelOperation(_:)) || s == #selector(complete(_:)) { dismissMenus(); return true }
        return false
    }
}
