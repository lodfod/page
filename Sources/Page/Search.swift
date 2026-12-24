import AppKit
import PageCore

/// One search for the whole app: every page by name or text, the open page's headings, and commands.
final class Palette: Overlay, NSTextFieldDelegate {
    struct Item {
        var title: String, detail: String, symbol: String, keys = "", always: Bool, run: () -> Void
        var marks: [NSRange] = [], detailMark: NSRange?
    }
    /// An item with its words prepared for matching.
    private struct Entry {
        var item: Item, title: Fuzzy.Text, context: Fuzzy.Text? = nil, alias: Fuzzy.Text? = nil, bonus: Double
    }

    private let field = Overlay.field(21)
    let list = PaletteList()
    private let foot: NSTextField
    private var extras: [Entry] = [], pages: [Entry] = [], articles: [Article] = []
    private let current: URL?
    private let open: (URL, String?) -> Void
    private var generation = 0
    private(set) var isSearching = false
    private static let queue = DispatchQueue(label: "search", qos: .userInitiated)
    override var focus: NSView? { field }

    /// `open` shows a page, at the given words if there are any.
    init(current: URL?, headings: [Item], commands: [Item], footer: String, open: @escaping (URL, String?) -> Void) {
        self.current = current?.standardizedFileURL; self.open = open
        foot = label(footer, 11.5, Theme.faint)
        super.init(width: 640, top: 110)
        // On a tie a page comes before a heading, and a heading before a command.
        extras = headings.map { Entry(item: $0, title: .init($0.title), bonus: 3) } + commands.map { Entry(item: $0, title: .init($0.title), bonus: 0) }
        field.delegate = self
        let prompt = "Search pages and commands"
        field.placeholderAttributedString = NSAttributedString(string: prompt, attributes: [.foregroundColor: Theme.faint, .font: field.font!])
        field.setAccessibilityLabel(prompt)
        let footGap: CGFloat = footer.isEmpty ? 0 : 6, footInset: CGFloat = footer.isEmpty ? 0 : -12
        add(field, to: panel); add(list, to: panel); add(foot, to: panel)
        NSLayoutConstraint.activate([
            field.topAnchor.constraint(equalTo: panel.topAnchor, constant: 18),
            field.leadingAnchor.constraint(equalTo: panel.leadingAnchor, constant: 20),
            field.trailingAnchor.constraint(equalTo: panel.trailingAnchor, constant: -20),
            list.topAnchor.constraint(equalTo: field.bottomAnchor, constant: 15),
            list.leadingAnchor.constraint(equalTo: panel.leadingAnchor, constant: 8),
            list.trailingAnchor.constraint(equalTo: panel.trailingAnchor, constant: -8),
            foot.topAnchor.constraint(equalTo: list.bottomAnchor, constant: footGap),
            foot.leadingAnchor.constraint(equalTo: panel.leadingAnchor, constant: 20),
            foot.bottomAnchor.constraint(equalTo: panel.bottomAnchor, constant: footInset),
        ])
        list.onRun = { [weak self] in self?.run($0) }
        load(Library.shared.articles, force: true)
        // The library may have changed, or not been read yet.
        Library.shared.refresh { [weak self] in self?.load(Library.shared.articles) }
    }
    required init?(coder: NSCoder) { fatalError() }

    private func load(_ found: [Article], force: Bool = false) {
        guard force || found != articles else { return }
        articles = found
        let recent = NSDocumentController.shared.recentDocumentURLs.map(\.standardizedFileURL)
        let rank = Dictionary(recent.enumerated().map { ($1, $0) }, uniquingKeysWith: min), inside = Set(found.map(\.file))
        // What was open lately first, then the newest.
        let ordered = found.enumerated().sorted { (rank[$0.element.file] ?? .max, $0.offset) < (rank[$1.element.file] ?? .max, $1.offset) }.map(\.element)
        pages = ordered.map { a in entry(a.file, a.title, (Library.path(a.file) as NSString).deletingLastPathComponent) }
        pages += recent.filter { !inside.contains($0) }.map { f in
            entry(f, f.deletingPathExtension().lastPathComponent, (f.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath)
        }
        pages.removeAll { $0.item.title.isEmpty }
        search()
    }

    private func entry(_ file: URL, _ title: String, _ folder: String) -> Entry {
        let name = file.deletingPathExtension().lastPathComponent, isHere = file == current
        let item = Item(title: title, detail: isHere ? "Open now" : folder, symbol: "doc.text", always: !isHere) { [open] in open(file, nil) }
        return Entry(item: item, title: .init(title), context: folder.isEmpty ? nil : .init(folder), alias: name == title ? nil : .init(name), bonus: 6)
    }

    // MARK: Searching

    var query: String {
        get { field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines) }
        set { field.stringValue = newValue; search() }
    }

    func controlTextDidChange(_ n: Notification) { search() }

    private func search() {
        generation += 1
        let mine = generation, q = query
        guard !q.isEmpty else {
            isSearching = false
            list.items = pages.map(\.item).filter(\.always).prefix(5) + extras.map(\.item).filter(\.always)
            return
        }
        let fuzzy = Fuzzy(q)
        var hits: [(score: Double, order: Int, item: Item)] = []
        for (order, e) in (pages + extras).enumerated() {
            if let m = fuzzy.match(e.title, context: e.context) {
                var item = e.item; item.marks = m.ranges
                hits.append((m.score + e.bonus, order, item))
            } else if let alias = e.alias, let m = fuzzy.match(alias, context: e.context) { hits.append((m.score * 0.8, order, e.item)) }
        }
        hits.sort { ($0.score, $1.order) > ($1.score, $0.order) }
        list.items = hits.prefix(40).map(\.item)

        // Reading every page takes longer, so those follow, and never move what is already listed.
        isSearching = true
        let articles = articles, open = open
        Self.queue.async { [weak self] in
            var phrases: [Item] = [], scattered: [Item] = []
            for (n, a) in articles.enumerated() {
                // Give up as soon as something else has been typed.
                guard phrases.count < 20, n % 50 > 0 || DispatchQueue.main.sync(execute: { self?.generation == mine }) else { break }
                guard let p = Fuzzy.passage(q, in: a.text) else { continue }
                // The title is already matched by name.
                if p.words.count == q.count, a.title.range(of: q, options: [.caseInsensitive, .diacriticInsensitive]) != nil { continue }
                var item = Item(title: a.title, detail: p.snippet, symbol: "text.magnifyingglass", always: false) { open(a.file, p.words) }
                item.detailMark = p.mark
                if p.isPhrase { phrases.append(item) } else { scattered.append(item) }
            }
            DispatchQueue.main.async {
                guard let self, self.generation == mine else { return }
                self.isSearching = false
                var more = Array((phrases + scattered).prefix(20))
                // Last, and only once everything has been looked through, so Return never starts a page by surprise.
                if Library.folder != nil { more.append(Item(title: "New page “\(q)”", detail: "", symbol: "square.and.pencil", always: false) { Library.shared.create(q) }) }
                self.list.extend(more)
            }
        }
    }

    private func run(_ item: Item) { onClose(); item.run() }

    func control(_ c: NSControl, textView: NSTextView, doCommandBy s: Selector) -> Bool {
        switch s {
        case #selector(moveUp(_:)), #selector(insertBacktab(_:)): list.move(-1)
        case #selector(moveDown(_:)), #selector(insertTab(_:)): list.move(1)
        case #selector(scrollPageUp(_:)), #selector(NSResponder.pageUp(_:)): list.jump(-PaletteList.visible)
        case #selector(scrollPageDown(_:)), #selector(NSResponder.pageDown(_:)): list.jump(PaletteList.visible)
        case #selector(insertNewline(_:)): if let item = list.current { run(item) }
        case #selector(cancelOperation(_:)): onClose()
        default: return false
        }
        return true
    }
}
