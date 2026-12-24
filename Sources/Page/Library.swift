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

    /// The folder being looked at, relative to the library. Empty is all of it.
    private(set) var scope = ""
    /// Where new pages go.
    var home: URL? { Self.folder.map { scope.isEmpty ? $0 : $0.appendingPathComponent(scope) } }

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
    private(set) var articles: [Article] = []
    private(set) var overlay: Overlay?
    private var trail: [URL] = []            // pages being turned through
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
        feed.onFolder = { [weak self] in self?.look(in: $0) }
        feed.onPin = { [weak self] in Pins.toggle($0); self?.update() }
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
        trail = []
        if let frame, visibleFrame == nil { window?.setFrame(frame, display: false) }
        dismissOverlay()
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
    @objc func find(_ sender: Any?) { dismissOverlay(); focus() }

    @objc func showPalette(_ sender: Any?) {
        if overlay != nil { dismissOverlay(); return }
        guard let page = window?.contentView, window?.attachedSheet == nil else { return }
        // Only what can be done from here.
        let commands = Command.all.filter { c in
            guard c.inPalette, c.menu != "Format", ![#selector(find(_:)), #selector(AppDelegate.showLibrary(_:))].contains(c.action) else { return false }
            if c.action == #selector(pinPage(_:)) { return feed.picked != nil }
            return AppDelegate.instancesRespond(to: c.action) || NSDocumentController.instancesRespond(to: c.action)
        }
        let o = Palette(current: nil, headings: [], commands: commands.map { $0.item() }, footer: "") { [weak self] in self?.display($0, finding: $1) }
        overlay = o
        o.onClose = { [weak self] in self?.dismissOverlay() }
        o.frame = page.bounds
        o.autoresizingMask = [.width, .height]
        page.addSubview(o)
        o.layoutSubtreeIfNeeded()
        window?.makeFirstResponder(o.focus)
    }

    private func dismissOverlay() {
        guard let o = overlay else { return }
        overlay = nil
        o.removeFromSuperview()
        focus()
    }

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
            if overlay == nil { focus() }
        }
        if !scope.isEmpty, scanned, !articles.contains(where: { holds(scope, $0) }) { scope = "" }
        let q = query, here = articles.filter { holds(scope, $0) }, pins = q.isEmpty ? Pins.all : []
        let titled = q.isEmpty ? here.filter { !pins.contains(Self.path($0.file)) } : named(q, here)
        let taken = Set(titled.map(\.file)), rest = q.isEmpty ? [] : here.filter { !taken.contains($0.file) && $0.matches(q) }
        feed.show(titled + rest, pinned: here.filter { pins.contains(Self.path($0.file)) }, folders: folders(), grouped: q.isEmpty, create: q.isEmpty && !articles.isEmpty ? nil : q, root: Self.folder)
    }

    /// Titles that match, best first.
    private func named(_ q: String, _ here: [Article]) -> [Article] {
        let fuzzy = Fuzzy(q)
        return here.enumerated().compactMap { i, a in fuzzy.match(.init(a.title)).map { (score: $0.score, i: i, a: a) } }
            .sorted { ($0.score, $1.i) > ($1.score, $0.i) }.map(\.a)
    }

    // MARK: Folders

    /// Where a file is, relative to the library.
    static func path(_ file: URL) -> String {
        guard let root = folder?.standardizedFileURL.path, file.path.hasPrefix(root + "/") else { return "" }
        return String(file.path.dropFirst(root.count + 1))
    }
    private func holds(_ folder: String, _ a: Article) -> Bool { folder.isEmpty || Self.path(a.file).hasPrefix(folder + "/") }

    /// The pages in the order the library lists them, and where this one is.
    func order(around file: URL) -> (pages: [URL], index: Int)? {
        let file = file.standardizedFileURL
        func place(_ pages: [URL]) -> (pages: [URL], index: Int)? { pages.firstIndex(of: file).map { (pages, $0) } }
        trail.removeAll { $0 != file && !FileManager.default.fileExists(atPath: $0.path) }
        // Kept while turning pages: saving one would otherwise move it to the top.
        if let known = place(trail) { return known }
        if let folder = Self.folder, !articles.contains(where: { $0.file == file }) { articles = Shelf.scan(folder, known: articles); scanned = true; update() }
        for folder in [scope, ""] {
            let here = articles.filter { holds(folder, $0) }.map(\.file), pinned = here.filter(Pins.contains)
            if let found = place(pinned + here.filter { !pinned.contains($0) }) { trail = found.pages; return found }
        }
        return nil
    }

    /// The way back up, then the folders inside this one.
    private func folders() -> [Feed.Folder] {
        let depth = scope.isEmpty ? 0 : scope.split(separator: "/").count
        let inside = Set(articles.filter { holds(scope, $0) }.compactMap { a -> String? in
            let parts = Self.path(a.file).split(separator: "/")
            return parts.count > depth + 1 ? parts.prefix(depth + 1).joined(separator: "/") : nil
        }).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        guard depth > 0 || !inside.isEmpty else { return [] }
        let above = (0...depth).map { scope.split(separator: "/").prefix($0).joined(separator: "/") }
        return (above + inside).map { Feed.Folder(path: $0, isCurrent: $0 == scope) }
    }

    func look(in folder: String) {
        scope = folder
        feed.clear(); update()
        scroll.contentView.scroll(to: .zero)
    }

    /// ← and → walk the folder names from left to right.
    private func step(_ d: Int) {
        let all = folders()
        guard let i = all.firstIndex(where: \.isCurrent), all.indices.contains(i + d) else { return }
        look(in: all[i + d].path)
    }

    @objc func pinPage(_ sender: Any?) {
        guard let a = feed.picked else { NSSound.beep(); return }
        Pins.toggle(a.file); update()
    }

    // MARK: Doing

    private func open(_ entry: Feed.Entry) {
        switch entry {
        case let .article(a): display(a.file)
        case let .create(title): create(title)
        case .header, .folders: break
        }
    }

    func create(_ title: String) {
        guard !title.isEmpty else { NSDocumentController.shared.newDocument(nil); return }
        guard let folder = home else { return }
        do { display(try Shelf.create(title, in: folder), writing: true) } catch { NSDocumentController.shared.presentError(error) }
    }

    private func display(_ file: URL, writing: Bool = false, finding words: String? = nil) {
        NSDocumentController.shared.openDocument(withContentsOf: file, display: true) { document, _, error in
            if let error { NSDocumentController.shared.presentError(error); self.refresh(); return }
            guard let page = document?.windowControllers.first as? PageWindow else { return }
            if let words { page.window?.layoutIfNeeded(); page.show(words) }
            guard writing else { return }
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
        panel.allowedContentTypes = Importer.choosable.compactMap { UTType(filenameExtension: $0) }
        panel.prompt = "Import"
        panel.message = "Choose pages, folders or exports from Notion, Obsidian or Medium. They’re copied into your library."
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
        panel.message = "Page shows the Markdown and text files in this folder. They stay where they are."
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
        case #selector(moveLeft(_:)) where field.stringValue.isEmpty: step(-1)
        case #selector(moveRight(_:)) where field.stringValue.isEmpty: step(1)
        case #selector(cancelOperation(_:)):
            if field.stringValue.isEmpty { look(in: "") } else { field.stringValue = ""; feed.clear(); update() }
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

/// Pages kept at the top of the library. Remembered by the app, so the files stay untouched.
enum Pins {
    private static var saved: [String: [String]] {
        get { UserDefaults.standard.dictionary(forKey: "pins") as? [String: [String]] ?? [:] }
        set { UserDefaults.standard.set(newValue, forKey: "pins") }
    }
    static var all: Set<String> {
        get { Set(saved[Library.folder?.standardizedFileURL.path ?? ""] ?? []) }
        set { if let f = Library.folder?.standardizedFileURL.path { saved[f] = newValue.isEmpty ? nil : newValue.sorted() } }
    }

    static func contains(_ file: URL) -> Bool { all.contains(Library.path(file.standardizedFileURL)) }
    /// Whether the page is pinned now, or nil if it isn't in the library.
    @discardableResult static func toggle(_ file: URL) -> Bool? {
        let path = Library.path(file.standardizedFileURL)
        guard !path.isEmpty else { return nil }
        if all.remove(path) != nil { return false }
        all.insert(path)
        return true
    }
    /// Follows a page that was renamed or moved.
    static func follow(_ old: URL, to new: URL) {
        guard contains(old), !FileManager.default.fileExists(atPath: old.path) else { return }
        toggle(old)
        if !contains(new) { toggle(new) }
    }
}

/// Titles, first lines and pictures, drawn directly so thousands of files stay light.
final class Feed: NSView {
    enum Entry { case folders, header(String), article(Article), create(String) }
    struct Folder: Equatable {
        var path: String, isCurrent: Bool
        var name: String { path.isEmpty ? "All" : (path as NSString).lastPathComponent }
    }
    private struct Row { var entry: Entry; var y: CGFloat = 0; var height: CGFloat = 0 }
    static let measure: CGFloat = 680
    private static let thumb = NSSize(width: 116, height: 80), pad: CGFloat = 16

    var onOpen: (Entry) -> Void = { _ in }
    var onFolder: (String) -> Void = { _ in }
    var onPin: (URL) -> Void = { _ in }
    private(set) var folders: [Folder] = []
    private var places: [NSRect] = []        // where the folder names are
    private var hoveredFolder: Int?
    private var overPin = false
    private var pinned = Set<URL>()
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
    /// The page the arrow keys or pointer are on.
    var picked: Article? {
        guard let i = marked ?? hovered, choices.indices.contains(i), case let .article(a) = rows[choices[i]].entry else { return nil }
        return a
    }
    func clear() { marked = nil; unhover() }
    private func unhover() { hovered = nil; hoveredFolder = nil; overPin = false; needsDisplay = true }
    var titles: [String] {
        rows.compactMap { switch $0.entry { case let .article(a): return a.title; case let .create(t): return "+" + t; case .header, .folders: return nil } }
    }
    var headers: [String] { rows.compactMap { if case let .header(t) = $0.entry { return t }; return nil } }

    func show(_ articles: [Article], pinned: [Article] = [], folders: [Folder] = [], grouped: Bool, create: String?, root: URL?) {
        self.root = root
        self.folders = folders
        self.pinned = Pins.all.isEmpty ? [] : Set((articles + pinned).map(\.file).filter(Pins.contains))
        rows = folders.isEmpty ? [] : [Row(entry: .folders)]
        if !pinned.isEmpty { rows.append(Row(entry: .header("Pinned"))); rows += pinned.map { Row(entry: .article($0)) } }
        var last = ""
        for a in articles {
            let group = Self.group(a.modified)
            if grouped, group != last { rows.append(Row(entry: .header(group))); last = group }
            rows.append(Row(entry: .article(a)))
        }
        if let create { rows.append(Row(entry: .create(create))) }
        choices = rows.indices.filter { switch rows[$0].entry { case .header, .folders: return false; default: return true } }
        marked = choices.isEmpty ? nil : marked.map { min($0, choices.count - 1) }
        unhover()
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
            case .folders: placeFolders(); rows[i].height = (places.last?.maxY ?? 0) + 4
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

    private static let small = NSFont.systemFont(ofSize: 13, weight: .medium)
    private func placeFolders() {
        let c = column
        var x = c.minX, y: CGFloat = 8
        places = folders.map { f in
            let w = min(ceil((f.name as NSString).size(withAttributes: [.font: Self.small]).width), c.width)
            if x > c.minX, x + w > c.maxX { x = c.minX; y += 26 }
            defer { x += w + 18 }
            return NSRect(x: x, y: y, width: w, height: 18)
        }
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
        marked = next; unhover()
        let i = choices[next], row = rows[i]
        // Bring the group's heading along when moving up into its first article.
        let top = next == 0 ? 0 : i > 0 && !choices.contains(i - 1) ? rows[i - 1].y : row.y
        scrollToVisible(NSRect(x: 0, y: top, width: 1, height: row.y + row.height - top + 20))
        needsDisplay = true
        if let window {
            let name: String
            switch row.entry { case let .article(a): name = a.title; case let .create(t): name = "New page \(t)"; case let .header(t): name = t; case .folders: name = "" }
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
    override func resetCursorRects() {
        for i in choices { addCursorRect(target(rows[i]), cursor: .pointingHand) }
        if !folders.isEmpty { for r in places { addCursorRect(Self.around(r), cursor: .pointingHand) } }
    }
    private static func around(_ r: NSRect) -> NSRect { r.insetBy(dx: -8, dy: -4) }
    private func folder(at e: NSEvent) -> Int? {
        let p = convert(e.locationInWindow, from: nil)
        return folders.isEmpty ? nil : places.firstIndex { Self.around($0).contains(p) }
    }
    private func isOnPin(_ e: NSEvent, _ choice: Int?) -> Bool {
        guard let choice, let r = pinSpot(rows[choices[choice]]) else { return false }
        return r.insetBy(dx: -5, dy: -6).contains(convert(e.locationInWindow, from: nil))
    }
    /// “Pin” ends the last line of the page under the pointer.
    private func pinSpot(_ row: Row) -> NSRect? {
        guard case let .article(a) = row.entry else { return nil }
        let m = meta(a), font = NSFont.systemFont(ofSize: 12.5)
        func width(_ s: String) -> CGFloat { ceil((s as NSString).size(withAttributes: [.font: font]).width) }
        let word = width(pinned.contains(a.file) ? "Unpin" : "Pin"), y = row.y + Self.pad + 30 + (a.excerpt.isEmpty ? 0 : excerptHeight(a) + 4) + 5
        return NSRect(x: column.minX + min(m.isEmpty ? 0 : width(m + " · "), textWidth(a) - word), y: y, width: word + 2, height: 18)
    }
    override func mouseMoved(with e: NSEvent) {
        let i = choice(at: e), f = folder(at: e), pin = isOnPin(e, i)
        if i != hovered || f != hoveredFolder || pin != overPin { hovered = i; hoveredFolder = f; overPin = pin; needsDisplay = true }
    }
    override func mouseExited(with e: NSEvent) { unhover() }
    // Rows move under a still pointer; the next mouse movement picks the row again.
    override func scrollWheel(with e: NSEvent) { if hovered != nil || hoveredFolder != nil { unhover() }; super.scrollWheel(with: e) }
    override func mouseDown(with e: NSEvent) {
        if let f = folder(at: e) { onFolder(folders[f].path); return }
        guard let i = choice(at: e) else { return }
        if case let .article(a) = rows[choices[i]].entry, isOnPin(e, i) { onPin(a.file) } else { onOpen(rows[choices[i]].entry) }
    }

    override func menu(for e: NSEvent) -> NSMenu? {
        guard let i = choice(at: e), case let .article(a) = rows[choices[i]].entry else { return nil }
        let menu = NSMenu()
        for (title, action) in [(pinned.contains(a.file) ? "Unpin" : "Pin", #selector(pin(_:))), ("Show in Finder", #selector(showInFinder(_:)))] {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = self; item.representedObject = a.file
            menu.addItem(item)
        }
        return menu
    }
    @objc private func pin(_ sender: NSMenuItem) { if let f = sender.representedObject as? URL { onPin(f) } }
    @objc private func showInFinder(_ sender: NSMenuItem) { if let f = sender.representedObject as? URL { NSWorkspace.shared.activateFileViewerSelecting([f]) } }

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
            case .folders:
                for (n, f) in folders.enumerated() {
                    text(f.name, Self.small, f.isCurrent ? Theme.ink : n == hoveredFolder ? Theme.muted : Theme.faint, places[n].offsetBy(dx: 0, dy: row.y))
                }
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
                if i == over, let r = pinSpot(row) {
                    if !meta(a).isEmpty { text("·", .systemFont(ofSize: 12.5), Theme.muted, NSRect(x: r.minX - 7, y: r.minY, width: 8, height: 18)) }
                    text(pinned.contains(a.file) ? "Unpin" : "Pin", .systemFont(ofSize: 12.5), overPin ? Theme.ink : Theme.muted, r)
                }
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
