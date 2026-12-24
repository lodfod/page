import AppKit
import PageCore
import UniformTypeIdentifiers

@objc(PageDocument)
final class Document: NSDocument {
    private var loaded = ""
    private var crlf = false
    private var written = ""      // what the file holds
    private var page: PageWindow? { windowControllers.first as? PageWindow }
    var text: String { page?.editor.string ?? loaded }

    override class var autosavesInPlace: Bool { true }

    override func makeWindowControllers() {
        let c = PageWindow()
        addWindowController(c)
        c.editor.startsWithTitle = true
        c.editor.load(loaded)
        c.show(reading: false)
    }

    /// Where the next page to open should go, when it takes over from another.
    static var place: NSRect?

    override func showWindows() {
        let frame = Library.shared.visibleFrame ?? Self.place
        if let frame { page?.shouldCascadeWindows = false; page?.window?.setFrame(frame, display: false) }
        super.showWindows()
        if let frame { page?.window?.setFrame(frame, display: true); Library.shared.window?.orderOut(nil) }
    }

    /// Steps aside for the library, keeping anything that hasn't been saved to a file.
    func putAway() {
        guard fileURL != nil else {
            if text.trimmingCharacters(in: CharacterSet(charactersIn: "# \n\t")).isEmpty { updateChangeCount(.changeCleared); close(); return }
            // A page started here belongs in the library, named after its title or first line.
            guard let folder = Library.shared.home, let type = fileType else { return }
            let first = text.split(separator: "\n").first { !$0.allSatisfy(\.isWhitespace) }.map { String($0.prefix(60)) }
            save(to: Shelf.free(title ?? first ?? "", in: folder), ofType: type, for: .saveOperation) { error in
                if let error { self.presentError(error) } else { self.putAway(); Library.shared.refresh() }
            }
            return
        }
        // Compare the words themselves: the edited flag can trail the last keystroke.
        page?.editor.breakUndoCoalescing()
        guard text != written || hasUnautosavedChanges || isDocumentEdited else { close(); return }
        if !hasUnautosavedChanges { updateChangeCount(.changeDone) }
        autosave(withImplicitCancellability: false) { error in
            if let error { self.presentError(error) } else if self.text == self.written { self.close(); Library.shared.refresh() }
        }
    }

    override func read(from data: Data, ofType type: String) throws {
        guard let s = Shelf.decode(data) else { throw CocoaError(.fileReadInapplicableStringEncoding) }
        crlf = s.contains("\r\n")
        loaded = s.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        written = loaded
        page?.editor.load(loaded)
    }

    override func data(ofType type: String) throws -> Data {
        Data((crlf ? text.replacingOccurrences(of: "\n", with: "\r\n") : text).utf8)
    }

    // MARK: Naming

    var title: String? {
        guard let h = Markdown(text).headings.first?.title else { return nil }
        let clean = h.components(separatedBy: CharacterSet(charactersIn: "/:\\\n")).joined(separator: " ").trimmingCharacters(in: CharacterSet(charactersIn: ". "))
        return clean.isEmpty ? nil : String(clean.prefix(80))
    }
    override func defaultDraftName() -> String { title ?? super.defaultDraftName() }

    override func prepareSavePanel(_ panel: NSSavePanel) -> Bool {
        if fileURL == nil, let title { panel.nameFieldStringValue = title + ".md" }
        return super.prepareSavePanel(panel)
    }
    override func fileNameExtension(forType type: String, saveOperation: NSDocument.SaveOperationType) -> String? {
        fileURL.map(\.pathExtension).flatMap { $0.isEmpty ? nil : $0 } ?? "md"
    }

    // MARK: Saving

    override func save(to url: URL, ofType type: String, for op: NSDocument.SaveOperationType, completionHandler done: @escaping (Error?) -> Void) {
        let old = fileURL?.deletingLastPathComponent()
        let saving = text
        super.save(to: url, ofType: type, for: op) { error in
            if error == nil, url == self.fileURL || op != .autosaveElsewhereOperation { self.written = saving }
            if error == nil, op == .saveOperation || op == .saveAsOperation { self.settleImages(from: old, to: url.deletingLastPathComponent()) }
            done(error)
        }
    }

    /// Keeps image links working when an article gets its first home, or a new one.
    private func settleImages(from old: URL?, to new: URL) {
        var edits: [(NSRange, String)] = []
        for image in LocalImage.all(in: text, base: old ?? new) where image.exists {
            var file = image.file
            if file.path.hasPrefix(Drafts.folder.path + "/") {
                let dir = new.appendingPathComponent("images"), copy = Drafts.free(image.name, in: dir)
                do {
                    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                    try FileManager.default.copyItem(at: file, to: copy)
                } catch { presentError(error); continue }
                file = copy
            } else if old?.standardizedFileURL == new.standardizedFileURL { continue }
            edits += image.ranges.map { ($0, Images.path(to: file, from: new)) }
        }
        let fixed = Images.rewrite(text, edits)
        guard fixed != text, let page else { return }
        page.editor.replaceAll(with: fixed)
        save(nil)
    }

    override var fileURL: URL? {
        didSet {
            guard fileURL != oldValue else { return }
            if let oldValue, let fileURL { Pins.follow(oldValue, to: fileURL) }
            DispatchQueue.main.async { self.page?.editor.restyleAll(); self.page?.refreshTitle() }
        }
    }
}

/// The system doesn't know `.mdx`, or may think it belongs to another app.
final class DocumentController: NSDocumentController {
    override func typeForContents(of url: URL) throws -> String {
        url.pathExtension.lowercased() == "mdx" ? "net.daringfireball.markdown" : try super.typeForContents(of: url)
    }
}
