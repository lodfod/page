import AppKit
import PageCore
import UniformTypeIdentifiers

/// The home page: a feed of the articles in one folder.
final class Library: NSWindowController, NSTextFieldDelegate, NSWindowDelegate {
    static let shared = Library()

    static var folder: URL? {
        get { UserDefaults.standard.string(forKey: "library").map { URL(fileURLWithPath: $0) } }
        set { UserDefaults.standard.set(newValue?.path, forKey: "library") }
    }

    let field = Overlay.field(27)
    let feed = Feed()
    private let scroll = NSScrollView()
    private let notice = label("", 12, Theme.muted, .medium)      // where a page has its title
    private var fading: DispatchWorkItem?
    private(set) var importing = false
    private lazy var search: NSTextView = {
        let t = SearchText()
        t.isFieldEditor = true
        return t
    }()
    private let empty = label("", 15, Theme.muted)
    private lazy var choose = PillButton("Choose folder  ↩") { [weak self] in self?.chooseFolder() }
    private var articles: [Article] = []
    private var generation = 0
    private var scanned = false
    private var top: NSLayoutConstraint!, tall: NSLayoutConstraint!
    /// With no pages yet there is nothing to search, only a page to start.
    private(set) var isBlank = false
    private let queue = DispatchQueue(label: "library", qos: .userInitiated)

    var visibleFrame: NSRect? { window?.isVisible == true ? window?.frame : nil }

    private init() {
        let window = NSWindow.sheetOfPaper()
        super.init(window: window)
        window.title = "Library"
        window.isRestorable = false
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.center()
        shouldCascadeWindows = false
        windowFrameAutosaveName = "Library"

        let page = DropSurface(Theme.page), column = NSLayoutGuide()
        window.contentView = page
        page.addLayoutGuide(column)
        field.cell?.usesSingleLineMode = false   // it clips tall serif placeholders
        field.cell?.lineBreakMode = .byClipping
        field.delegate = self
        let prompt = "Search or start writing"
        field.font = Theme.serif(27)
        field.placeholderAttributedString = NSAttributedString(string: prompt, attributes: [.foregroundColor: Theme.faint, .font: field.font!])
        field.setAccessibilityLabel(prompt)
        top = field.topAnchor.constraint(equalTo: page.topAnchor, constant: 70); tall = field.heightAnchor.constraint(equalToConstant: 40)
        feed.onOpen = { [weak self] in self?.open($0) }
        scroll.documentView = feed
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true; scroll.scrollerStyle = .overlay; scroll.autohidesScrollers = true
        scroll.automaticallyAdjustsContentInsets = false
        scroll.contentInsets.bottom = 60
        page.onHover = { [weak self] in self?.say($0 ? "Drop to add to your library" : nil) }
        page.onDrop = { [weak self] in self?.bring($0) }
        notice.alignment = .center
        empty.alignment = .center
        for v in [scroll, field, empty, choose, notice] as [NSView] { v.translatesAutoresizingMaskIntoConstraints = false; page.addSubview(v) }
        let wide = column.widthAnchor.constraint(equalToConstant: Feed.measure)
        wide.priority = .defaultHigh
        NSLayoutConstraint.activate([
            wide, column.widthAnchor.constraint(lessThanOrEqualTo: page.widthAnchor, constant: -64), column.centerXAnchor.constraint(equalTo: page.centerXAnchor),
            top, tall,
            field.leadingAnchor.constraint(equalTo: column.leadingAnchor, constant: -2), field.trailingAnchor.constraint(equalTo: column.trailingAnchor),
            scroll.topAnchor.constraint(equalTo: field.bottomAnchor, constant: 12), scroll.bottomAnchor.constraint(equalTo: page.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: page.leadingAnchor), scroll.trailingAnchor.constraint(equalTo: page.trailingAnchor),
            notice.centerXAnchor.constraint(equalTo: page.centerXAnchor), notice.centerYAnchor.constraint(equalTo: page.topAnchor, constant: 19),
            notice.widthAnchor.constraint(lessThanOrEqualTo: page.widthAnchor, constant: -200),
            empty.centerXAnchor.constraint(equalTo: page.centerXAnchor), empty.centerYAnchor.constraint(equalTo: page.centerYAnchor, constant: -28),
            choose.centerXAnchor.constraint(equalTo: page.centerXAnchor), choose.topAnchor.constraint(equalTo: empty.bottomAnchor, constant: 16),
        ])
        update()
    }
    required init?(coder: NSCoder) { fatalError() }

    // MARK: Showing

    func show(at frame: NSRect?) {
        if let frame, visibleFrame == nil { window?.setFrame(frame, display: false) }
        field.stringValue = ""
        feed.clear()
        update()
        scroll.contentView.scroll(to: .zero)
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
        focus()
        refresh()
    }

    func windowDidBecomeKey(_ n: Notification) { refresh() }
    func windowWillEnterFullScreen(_ n: Notification) { window?.toolbar?.isVisible = false }
    func windowWillExitFullScreen(_ n: Notification) { window?.toolbar?.isVisible = true }
    @objc func showPalette(_ sender: Any?) { focus() }
    @objc func find(_ sender: Any?) { focus() }

    func refresh(then done: (() -> Void)? = nil) {
        guard let folder = Self.folder else { articles = []; update(); done?(); return }
        generation += 1
        let mine = generation, known = articles
        queue.async {
            let found = Shelf.scan(folder, known: known)
            DispatchQueue.main.async {
                if mine == self.generation, found != self.articles || !self.scanned {
                    self.articles = found; self.scanned = true; self.update()
                }
                done?()
            }
        }
    }

    private func focus() { window?.makeFirstResponder(field.isHidden ? nil : field) }

    private var query: String { field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func update() {
        let ready = Self.folder != nil
        field.isHidden = !ready || isBlank; scroll.isHidden = !ready
        choose.isHidden = ready; empty.isHidden = ready
        empty.stringValue = "Choose a folder to keep your pages in."
        guard ready else { return }
        // Until the folder has been read there's nothing to say about it.
        field.alphaValue = scanned ? 1 : 0; scroll.alphaValue = scanned ? 1 : 0
        let blank = scanned && articles.isEmpty
        if blank != isBlank {
            isBlank = blank
            field.stringValue = ""; field.isHidden = blank
            top.constant = blank ? 86 : 70; tall.constant = blank ? 0 : 40
            focus()
        }
        let q = query
        let titled = q.isEmpty ? articles : articles.filter { $0.title.range(of: q, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
        let rest = q.isEmpty ? [] : articles.filter { a in a.matches(q) && !titled.contains { $0.file == a.file } }
        feed.show(titled + rest, grouped: q.isEmpty, create: q.isEmpty && !articles.isEmpty ? nil : q, root: Self.folder)
    }

    // MARK: Doing

    private func open(_ entry: Feed.Entry) {
        switch entry {
        case let .article(a): display(a.file)
        case let .create(title): create(title)
        case .header: break
        }
    }

    private func create(_ title: String) {
        guard !title.isEmpty else { NSDocumentController.shared.newDocument(nil); return }
        guard let folder = Self.folder else { return }
        do { display(try Shelf.create(title, in: folder), writing: true) } catch { NSDocumentController.shared.presentError(error) }
    }

    private func display(_ file: URL, writing: Bool = false) {
        NSDocumentController.shared.openDocument(withContentsOf: file, display: true) { document, _, error in
            if let error { NSDocumentController.shared.presentError(error); self.refresh(); return }
            guard writing, let page = document?.windowControllers.first as? PageWindow else { return }
            page.editor.setSelectedRange(NSRange(location: (page.editor.string as NSString).length, length: 0))
        }
    }

    // MARK: Importing

    /// Says something where a page has its title. Stays until replaced unless it is `brief`.
    private func say(_ message: String?, brief: Bool = false) {
        guard brief || !importing else { return }
        fading?.cancel(); fading = nil
        notice.stringValue = message ?? ""
        guard brief, let message else { return }
        let end = DispatchWorkItem { [weak self] in self?.notice.stringValue = "" }
        fading = end
        DispatchQueue.main.asyncAfter(deadline: .now() + 5, execute: end)
        if let window { NSAccessibility.post(element: window, notification: .announcementRequested, userInfo: [.announcement: message]) }
    }
    var noticeText: String { notice.stringValue }

    func importFiles() {
        guard let window, window.attachedSheet == nil else { return }
        guard Self.folder != nil else { chooseFolder { self.importFiles() }; return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true; panel.canChooseFiles = true; panel.allowsMultipleSelection = true
        panel.allowedContentTypes = Shelf.extensions.compactMap { UTType(filenameExtension: $0) }
        panel.prompt = "Import"
        panel.message = "Choose Markdown files or folders to copy into your library, with their images."
        panel.beginSheetModal(for: window) { if $0 == .OK { self.bring(panel.urls) } }
    }

    /// Copies files and folders in. The originals stay as they are.
    func bring(_ files: [URL]) {
        guard !importing, !files.isEmpty else { return }
        guard let folder = Self.folder else { chooseFolder { self.bring(files) }; return }
        say("Adding…")
        importing = true
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Importer.run(files, into: folder)
            DispatchQueue.main.async {
                self.importing = false
                self.say(result.summary, brief: true)
                self.refresh()
            }
        }
    }

    func windowWillReturnFieldEditor(_ sender: NSWindow, to client: Any?) -> Any? { (client as? NSTextField) === field ? search : nil }

    func chooseFolder(then done: (() -> Void)? = nil) {
        guard let window else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true; panel.canChooseFiles = false; panel.canCreateDirectories = true
        panel.prompt = "Choose"
        panel.message = "Page shows the Markdown files in this folder. They stay where they are."
        panel.directoryURL = Self.folder
        panel.beginSheetModal(for: window) { response in
            guard response == .OK, let url = panel.url else { return }
            Self.folder = url
            self.articles = []; self.scanned = false
            self.update(); self.refresh()
            self.focus()
            if let done { DispatchQueue.main.async(execute: done) }
        }
    }

    // MARK: Keys

    func controlTextDidChange(_ n: Notification) {
        feed.clear()
        update()
        scroll.contentView.scroll(to: .zero)
    }

    func control(_ c: NSControl, textView: NSTextView, doCommandBy s: Selector) -> Bool {
        switch s {
        case #selector(moveUp(_:)), #selector(insertBacktab(_:)): feed.move(-1)
        case #selector(moveDown(_:)), #selector(insertTab(_:)): feed.move(1)
        case #selector(scrollPageDown(_:)), #selector(NSResponder.pageDown(_:)): feed.move(5)
        case #selector(scrollPageUp(_:)), #selector(NSResponder.pageUp(_:)): feed.move(-5)
        case #selector(insertNewline(_:)): if let e = feed.current { open(e) }
        case #selector(cancelOperation(_:)): field.stringValue = ""; feed.clear(); update()
        default: return false
        }
        return true
    }

    // ⌘↩ (shared with Complete Task) starts a page; Return picks a folder when there isn't one.
    @objc func completeTask(_ sender: Any?) { if Self.folder != nil { create(query) } }
    override func keyDown(with e: NSEvent) {
        let enter = e.keyCode == 36 || e.keyCode == 76
        if Self.folder == nil, enter { chooseFolder(); return }
        guard isBlank, e.modifierFlags.intersection([.command, .control]).isEmpty, let c = e.characters?.unicodeScalars.first,
              enter || (c.value > 32 && c.value != 127 && !(0xF700...0xF8FF).contains(c.value)) else { super.keyDown(with: e); return }
        // Return starts a page, and so does simply typing.
        create("")
        if !enter, let page = NSDocumentController.shared.documents.last?.windowControllers.first as? PageWindow { page.editor.interpretKeyEvents([e]) }
    }
}

/// The search field's text, which leaves dropped files to the page behind it.
private final class SearchText: NSTextView {
    override var acceptableDragTypes: [NSPasteboard.PasteboardType] { [] }
}

/// Titles, first lines and pictures, drawn directly so thousands of files stay light.
final class Feed: NSView {
    enum Entry { case header(String), article(Article), create(String) }
    private struct Row { var entry: Entry; var y: CGFloat = 0; var height: CGFloat = 0 }
    static let measure: CGFloat = 680
    private static let thumb = NSSize(width: 116, height: 80), pad: CGFloat = 16

    var onOpen: (Entry) -> Void = { _ in }
    private var rows: [Row] = []
    private var choices: [Int] = []          // rows that can be selected
    private var root: URL?
    private var marked: Int?                 // where the arrow keys are
    private var hovered: Int?
    override var isFlipped: Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        autoresizingMask = .width
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
        NotificationCenter.default.addObserver(self, selector: #selector(redraw), name: ImageStore.loaded, object: nil)
        setAccessibilityLabel("Articles")
    }
    required init?(coder: NSCoder) { fatalError() }
    @objc private func redraw() { needsDisplay = true }

    var current: Entry? { choices.isEmpty ? nil : rows[choices[marked ?? 0]].entry }
    func clear() { marked = nil; hovered = nil; needsDisplay = true }
    var titles: [String] {
        rows.compactMap { switch $0.entry { case let .article(a): return a.title; case let .create(t): return "+" + t; case .header: return nil } }
    }

    func show(_ articles: [Article], grouped: Bool, create: String?, root: URL?) {
        self.root = root
        rows = []
        var last = ""
        for a in articles {
            let group = Self.group(a.modified)
            if grouped, group != last { rows.append(Row(entry: .header(group))); last = group }
            rows.append(Row(entry: .article(a)))
        }
        if let create { rows.append(Row(entry: .create(create))) }
        choices = rows.indices.filter { if case .header = rows[$0].entry { return false }; return true }
        marked = choices.isEmpty ? nil : marked.map { min($0, choices.count - 1) }
        hovered = nil
        arrange()
    }

    static func group(_ date: Date, now: Date = Date()) -> String {
        let c = Calendar.current
        if c.isDate(date, inSameDayAs: now) || date > now { return "Today" }
        let days = c.dateComponents([.day], from: c.startOfDay(for: date), to: c.startOfDay(for: now)).day ?? 0
        if days == 1 { return "Yesterday" }
        if days < 7 { return "This week" }
        if days < 31 { return "This month" }
        return c.isDate(date, equalTo: now, toGranularity: .year) ? date.formatted(.dateTime.month(.wide)) : date.formatted(.dateTime.year())
    }

    // MARK: Layout

    private var column: NSRect {
        let w = min(Self.measure, bounds.width - 64)
        return NSRect(x: ((bounds.width - w) / 2).rounded(), y: 0, width: w, height: 0)
    }
    private func textWidth(_ a: Article) -> CGFloat { column.width - (a.image == nil ? 0 : Self.thumb.width + 28) }

    private func excerpt(_ a: Article, _ color: NSColor = Theme.muted) -> NSAttributedString {
        let p = NSMutableParagraphStyle()
        p.lineSpacing = 3
        return NSAttributedString(string: a.excerpt, attributes: [.font: Theme.serif(16.5), .foregroundColor: color, .paragraphStyle: p])
    }
    private func excerptHeight(_ a: Article) -> CGFloat {
        guard !a.excerpt.isEmpty else { return 0 }
        return min(48, ceil(excerpt(a).boundingRect(with: NSSize(width: textWidth(a), height: 1000), options: .usesLineFragmentOrigin).height))
    }

    private func arrange() {
        var y: CGFloat = 0
        for i in rows.indices {
            rows[i].y = y
            switch rows[i].entry {
            case .header: rows[i].height = 48
            case .create: rows[i].height = 58
            case let .article(a):
                let text = 30 + (a.excerpt.isEmpty ? 0 : excerptHeight(a) + 4) + 24
                rows[i].height = max(text, a.image == nil ? 0 : Self.thumb.height) + Self.pad * 2
            }
            y += rows[i].height
        }
        let height = max(y, 1)
        if frame.height != height { super.setFrameSize(NSSize(width: frame.width, height: height)) }
        needsDisplay = true
        window?.invalidateCursorRects(for: self)
    }

    override func setFrameSize(_ size: NSSize) {
        let changed = size.width != frame.width
        super.setFrameSize(NSSize(width: size.width, height: frame.height))
        if changed { arrange() }
    }

    // MARK: Selection

    func move(_ d: Int) {
        guard !choices.isEmpty else { return }
        let next = marked.map { min(max($0 + d, 0), choices.count - 1) } ?? 0
        marked = next; hovered = nil
        let i = choices[next], row = rows[i]
        // Bring the group's heading along when moving up into its first article.
        let top = i > 0 && !choices.contains(i - 1) ? rows[i - 1].y : row.y
        scrollToVisible(NSRect(x: 0, y: top, width: 1, height: row.y + row.height - top + 20))
        needsDisplay = true
        if let window {
            let name: String
            switch row.entry { case let .article(a): name = a.title; case let .create(t): name = "New page \(t)"; case let .header(t): name = t }
            NSAccessibility.post(element: window, notification: .announcementRequested, userInfo: [.announcement: name])
        }
    }

    private func choice(at e: NSEvent) -> Int? {
        let p = convert(e.locationInWindow, from: nil)
        return choices.firstIndex { target(rows[$0]).contains(p) }
    }
    /// The part of a row that can be clicked. A new page is only as wide as its words.
    private func target(_ row: Row) -> NSRect {
        var w = column.width
        if case let .create(t) = row.entry { w = min(w, (Self.create(t) as NSString).size(withAttributes: [.font: Theme.serif(19)]).width) }
        return NSRect(x: column.minX - 18, y: row.y, width: w + 36, height: row.height)
    }
    private static func create(_ title: String) -> String { title.isEmpty ? "+ New page…" : "+ New page “\(title)”…" }
    override func resetCursorRects() { for i in choices { addCursorRect(target(rows[i]), cursor: .pointingHand) } }
    override func mouseMoved(with e: NSEvent) { let i = choice(at: e); if i != hovered { hovered = i; needsDisplay = true } }
    override func mouseExited(with e: NSEvent) { hovered = nil; needsDisplay = true }
    // Rows move under a still pointer; the next mouse movement picks the row again.
    override func scrollWheel(with e: NSEvent) { if hovered != nil { hovered = nil; needsDisplay = true }; super.scrollWheel(with: e) }
    override func mouseDown(with e: NSEvent) { if let i = choice(at: e) { onOpen(rows[choices[i]].entry) } }

    // MARK: Drawing

    override func draw(_ dirty: NSRect) {
        let c = column, over = hovered.map { choices[$0] }, on = marked.map { choices[$0] }
        let line: NSString.DrawingOptions = [.usesLineFragmentOrigin, .truncatesLastVisibleLine]
        func text(_ s: String, _ font: NSFont, _ color: NSColor, _ r: NSRect) {
            NSAttributedString(string: s, attributes: [.font: font, .foregroundColor: color]).draw(with: r, options: line)
        }
        for (i, row) in rows.enumerated() where row.y < dirty.maxY && row.y + row.height > dirty.minY {
            if i == on {
                Theme.ink.setFill()
                NSBezierPath(roundedRect: NSRect(x: c.minX - 14, y: row.y + Self.pad + 3, width: 2, height: 20), xRadius: 1, yRadius: 1).fill()
            }
            var y = row.y + Self.pad
            switch row.entry {
            case let .header(t):
                text(t, .systemFont(ofSize: 12.5, weight: .medium), Theme.faint, NSRect(x: c.minX, y: row.y + 22, width: c.width, height: 18))
            case let .create(t):
                text(Self.create(t), Theme.serif(19), i == on || i == over ? Theme.ink : Theme.muted, NSRect(x: c.minX, y: y, width: c.width - 60, height: 26))
            case let .article(a):
                let w = textWidth(a)
                text(a.title, Theme.serif(21, bold: true), Theme.ink, NSRect(x: c.minX, y: y, width: w, height: 28))
                y += 30
                if !a.excerpt.isEmpty {
                    let h = excerptHeight(a)
                    excerpt(a, i == over ? Theme.ink : Theme.muted).draw(with: NSRect(x: c.minX, y: y, width: w, height: h), options: line)
                    y += h + 4
                }
                text(meta(a), .systemFont(ofSize: 12.5), i == over ? Theme.muted : Theme.faint, NSRect(x: c.minX, y: y + 5, width: w, height: 18))
                if let image = a.image {
                    draw(image, NSRect(x: c.maxX - Self.thumb.width, y: row.y + Self.pad + 3, width: Self.thumb.width, height: Self.thumb.height))
                }
            }
        }
    }

    private func meta(_ a: Article) -> String {
        var parts = a.words == 0 ? [] : ["\(a.minutes) min read"]
        let folder = a.file.deletingLastPathComponent().path
        if let root = root?.standardizedFileURL.path, folder.hasPrefix(root + "/") { parts.append(String(folder.dropFirst(root.count + 1))) }
        return parts.joined(separator: " · ")
    }

    private func draw(_ location: ImageLocation, _ r: NSRect) {
        let url: URL
        switch location { case let .local(u), let .remote(u): url = u }
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(roundedRect: r, xRadius: 7, yRadius: 7).addClip()
        Theme.fill.blended(withFraction: 0.04, of: .black)?.setFill()
        r.fill()
        if case let .ready(image) = ImageStore.shared.state(url, pixels: 480) {
            let k = max(r.width / image.size.width, r.height / image.size.height)
            let s = NSSize(width: image.size.width * k, height: image.size.height * k)
            image.draw(in: NSRect(x: r.midX - s.width / 2, y: r.midY - s.height / 2, width: s.width, height: s.height),
                       from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        }
        NSGraphicsContext.restoreGraphicsState()
    }
}
