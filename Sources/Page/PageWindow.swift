import AppKit
import PageCore
import UniformTypeIdentifiers

/// Keeps the page exactly as wide as the window, whatever order views are laid out in.
private final class PageScroll: NSScrollView {
    override func tile() {
        super.tile()
        guard let page = documentView, contentSize.width > 0, page.frame.width != contentSize.width else { return }
        page.setFrameSize(NSSize(width: contentSize.width, height: page.frame.height))
    }
}

extension NSWindow {
    static func sheetOfPaper() -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 960, height: 820),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.toolbar = NSToolbar()            // centres the traffic lights in a taller strip
        window.toolbarStyle = .unifiedCompact
        window.titlebarSeparatorStyle = .none
        window.tabbingMode = .disallowed
        window.minSize = NSSize(width: 420, height: 320)
        window.acceptsMouseMovedEvents = true
        return window
    }
}

/// The window is the page: one sheet, edge to edge, with a quiet title above it.
final class PageWindow: NSWindowController, NSWindowDelegate, EditorDelegate {
    let editor = Editor()
    private let frameView = Surface(Theme.page)
    private let strip = Surface(Theme.page)
    private let scroll = PageScroll()
    private let titleLabel = label("", 12, Theme.muted, .medium)
    private var overlay: Overlay?
    private var flashing: DispatchWorkItem?
    private var lastQuery = ""

    init() {
        let window = NSWindow.sheetOfPaper()
        super.init(window: window)
        window.delegate = self
        window.center()
        shouldCascadeWindows = true
        windowFrameAutosaveName = "Page"

        editor.owner = self
        scroll.documentView = editor
        scroll.hasVerticalScroller = true
        scroll.scrollerStyle = .overlay
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        scroll.automaticallyAdjustsContentInsets = false
        scroll.contentInsets.bottom = 120
        titleLabel.alignment = .center
        window.contentView = frameView
        for (v, parent) in [(scroll, frameView), (strip, frameView), (titleLabel, frameView)] as [(NSView, NSView)] {
            v.translatesAutoresizingMaskIntoConstraints = false
            parent.addSubview(v)
        }
        NSLayoutConstraint.activate([
            titleLabel.centerXAnchor.constraint(equalTo: frameView.centerXAnchor),
            titleLabel.centerYAnchor.constraint(equalTo: frameView.topAnchor, constant: 19),
            titleLabel.widthAnchor.constraint(lessThanOrEqualTo: frameView.widthAnchor, constant: -200),
            strip.topAnchor.constraint(equalTo: frameView.topAnchor), strip.heightAnchor.constraint(equalToConstant: 38),
            strip.leadingAnchor.constraint(equalTo: frameView.leadingAnchor), strip.trailingAnchor.constraint(equalTo: frameView.trailingAnchor),
            scroll.topAnchor.constraint(equalTo: strip.bottomAnchor), scroll.bottomAnchor.constraint(equalTo: frameView.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: frameView.leadingAnchor), scroll.trailingAnchor.constraint(equalTo: frameView.trailingAnchor),
        ])
        window.initialFirstResponder = editor
        window.makeFirstResponder(editor)
    }
    required init?(coder: NSCoder) { fatalError() }

    private var article: Document? { document as? Document }
    var articleURL: URL? { article?.fileURL }

    func windowDidBecomeKey(_ n: Notification) { editor.focusChanged(); ImageStore.shared.retry() }
    func windowDidResignKey(_ n: Notification) { editor.focusChanged() }
    func windowWillReturnUndoManager(_ window: NSWindow) -> UndoManager? { article?.undoManager }
    func windowWillEnterFullScreen(_ n: Notification) { window?.toolbar?.isVisible = false }
    func windowWillExitFullScreen(_ n: Notification) { window?.toolbar?.isVisible = true }

    // MARK: Title

    override func synchronizeWindowTitleWithDocumentName() { super.synchronizeWindowTitleWithDocumentName(); refreshTitle() }
    func refreshTitle() {
        guard flashing == nil else { return }
        let name = article?.displayName ?? ""
        titleLabel.stringValue = articleURL == nil ? name : (name as NSString).deletingPathExtension
        titleLabel.toolTip = articleURL?.path
    }

    var titleText: String { titleLabel.stringValue }

    /// Says something briefly where the title is, instead of putting up a dialog.
    func flash(_ message: String) {
        flashing?.cancel()
        titleLabel.stringValue = message
        titleLabel.textColor = Theme.ink
        let end = DispatchWorkItem { [weak self] in
            self?.flashing = nil; self?.titleLabel.textColor = Theme.muted; self?.refreshTitle()
        }
        flashing = end
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5, execute: end)
        if let window { NSAccessibility.post(element: window, notification: .announcementRequested, userInfo: [.announcement: message]) }
    }

    // MARK: Editor

    func editorDidChange() {}
    func open(_ url: URL, at section: String?) {
        let text = Shelf.extensions.union(["text"]).contains(url.pathExtension.lowercased())
        guard text else {
            // Never launch something just because an article linked to it.
            if FileManager.default.fileExists(atPath: url.path) { NSWorkspace.shared.activateFileViewerSelecting([url]) } else { flash("\(url.lastPathComponent) isn’t there") }
            return
        }
        let reading = editor.reading
        Self.open(url) { page in
            if reading { page.show(reading: true) }
            if let section { page.editor.jump(toSection: section) }
        }
    }

    // MARK: Going places

    /// Back to the library, in the same spot.
    func leave() {
        Library.shared.show(at: window?.frame)
        article?.putAway()
    }

    @objc func nextPage(_ sender: Any?) { turn(1) }
    @objc func previousPage(_ sender: Any?) { turn(-1) }

    /// Swaps this page for its neighbour in the library.
    private func turn(_ d: Int) {
        guard let file = articleURL, let (pages, i) = Library.shared.order(around: file) else { flash("Only pages in your library have a next one"); return }
        guard pages.indices.contains(i + d) else { flash(d > 0 ? "That’s the last page" : "That’s the first page"); return }
        let next = pages[i + d], reading = editor.reading
        // One that's already open keeps its own place.
        if NSDocumentController.shared.document(for: next) == nil { Document.place = window?.frame }
        Self.open(next) { [weak self] page in
            guard let self, page !== self else { return }
            if reading { page.show(reading: true) }
            self.article?.putAway()
        }
    }

    private static func open(_ url: URL, then: @escaping (PageWindow) -> Void) {
        NSDocumentController.shared.openDocument(withContentsOf: url, display: true) { document, _, e in
            Document.place = nil
            if let e { NSDocumentController.shared.presentError(e) }
            guard let page = document?.windowControllers.first as? PageWindow else { return }
            page.window?.layoutIfNeeded()
            then(page)
        }
    }

    /// Opens a page where it says `words`.
    private func open(_ url: URL, finding words: String?) { Self.open(url) { $0.show(words) } }
    func show(_ words: String?) {
        guard let words else { return }
        let r = (editor.string as NSString).range(of: words, options: [.caseInsensitive, .diacriticInsensitive])
        if r.location != NSNotFound { lastQuery = words; editor.reveal(r) }
    }

    func show(reading: Bool) {
        editor.reading = reading
        refreshTitle()
    }

    @objc func pinPage(_ sender: Any?) {
        guard let file = document?.fileURL ?? nil, let pinned = Pins.toggle(file) else { flash("Only pages in your library can be pinned"); return }
        flash(pinned ? "Pinned in your library" : "Unpinned")
    }

    @objc func toggleReading(_ sender: Any?) {
        show(reading: !editor.reading)
        flash(editor.reading ? "Reading" : "Editing")
    }

    // MARK: Overlays

    private func present(_ o: Overlay) {
        dismissOverlay()
        overlay = o
        o.onClose = { [weak self] in self?.dismissOverlay() }
        o.frame = frameView.bounds
        o.autoresizingMask = [.width, .height]
        frameView.addSubview(o)
        o.layoutSubtreeIfNeeded()
        window?.makeFirstResponder(o.focus)
    }

    private func dismissOverlay() {
        guard let o = overlay else { return }
        overlay = nil
        o.removeFromSuperview()
        editor.highlight([], current: nil)
        window?.makeFirstResponder(editor)
    }

    @objc func showPalette(_ sender: Any?) {
        if overlay is Palette { dismissOverlay(); return }
        let headings = editor.markdown.headings.map { h in
            Palette.Item(title: h.title, detail: "Heading", symbol: "number", always: false) { [weak self] in
                guard let self else { return }
                self.editor.reveal(NSRange(location: h.location, length: 0), select: !self.editor.reading)
            }
        }
        let commands = Command.all.filter(\.inPalette).map { $0.item($0.action == #selector(toggleReading) && editor.reading ? "Edit" : nil) }
        present(Palette(current: articleURL, headings: headings, commands: commands, footer: stats()) { [weak self] in self?.open($0, finding: $1) })
    }

    private func stats() -> String {
        var words = 0
        let s = editor.string
        s.enumerateSubstrings(in: s.startIndex..., options: [.byWords, .substringNotRequired]) { _, _, _, _ in words += 1 }
        guard words > 0 else { return "" }
        return "\(words.formatted()) \(words == 1 ? "word" : "words") · \(max(1, Int((Double(words) / 238).rounded()))) min read"
    }

    @objc func find(_ sender: Any?) {
        let r = editor.selectedRange()
        if r.length > 0, r.length < 100 { lastQuery = (editor.string as NSString).substring(with: r) }
        present(FindBar(editor: editor, query: lastQuery) { [weak self] in self?.lastQuery = $0 })
    }

    @objc func findNext(_ sender: Any?) { step(1) }
    @objc func findPrevious(_ sender: Any?) { step(-1) }
    private func step(_ d: Int) {
        if let f = overlay as? FindBar { f.step(d); return }
        let m = editor.matches(for: lastQuery)
        guard !m.isEmpty else { NSSound.beep(); return }
        let at = editor.selectedRange()
        let i = d > 0 ? m.firstIndex { $0.location >= NSMaxRange(at) } ?? 0 : m.lastIndex { NSMaxRange($0) <= at.location } ?? m.count - 1
        editor.reveal(m[i])
    }

    // MARK: Text size

    @objc func bigger(_ sender: Any?) { Theme.scale += 0.1 }
    @objc func smaller(_ sender: Any?) { Theme.scale -= 0.1 }
    @objc func actualSize(_ sender: Any?) { Theme.scale = 1 }

    // MARK: Export

    @objc func exportArticle(_ sender: Any?) {
        let images = LocalImage.all(in: editor.string, base: editor.baseURL)
        if images.isEmpty { chooseDestination(Relink()); return }
        present(RelinkPanel(images: images, action: "Export") { [weak self] in self?.dismissOverlay(); self?.chooseDestination($0) })
    }

    @objc func relinkImages(_ sender: Any?) {
        let images = LocalImage.all(in: editor.string, base: editor.baseURL)
        guard !images.isEmpty else { flash("No local images in this article"); return }
        guard !editor.reading else { flash("Switch to editing to relink images"); return }
        present(RelinkPanel(images: images, action: "Relink") { [weak self] relink in
            guard let self else { return }
            self.dismissOverlay()
            let n = images.filter { relink.destination(for: $0) != nil }.count
            self.editor.replaceAll(with: Exporter.relinked(self.editor.string, base: self.editor.baseURL, relink))
            self.flash(n == 0 ? "Nothing to relink" : "Relinked \(n) \(n == 1 ? "image" : "images")")
        })
    }

    private func chooseDestination(_ relink: Relink) {
        guard let window else { return }
        let text = editor.string, base = editor.baseURL
        let images = LocalImage.all(in: text, base: base)
        let folder = Exporter.needsFolder(images, relink)
        let panel = NSSavePanel()
        panel.prompt = "Export"
        panel.message = folder ? "Saves a folder with the article and its images." : "Saves a single Markdown file."
        panel.nameFieldLabel = "Name:"
        let name = article?.title ?? articleURL?.deletingPathExtension().lastPathComponent ?? "Untitled"
        panel.nameFieldStringValue = folder ? name : name + ".md"
        if !folder, let md = UTType(filenameExtension: "md") { panel.allowedContentTypes = [md] }
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let url = panel.url, let self else { return }
            do {
                try Exporter.write(text, source: self.articleURL, base: base, relink: relink, to: url)
                self.flash("Exported to \(url.lastPathComponent)")
            } catch { self.window?.presentError(error, modalFor: window, delegate: nil, didPresent: nil, contextInfo: nil) }
        }
    }
}
