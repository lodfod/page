import AppKit
import XCTest
@testable import Page
@testable import PageCore

final class LibraryTests: XCTestCase {
    var dir: URL!
    lazy var library = Library.shared   // after setUp has installed the document controller
    var before: URL?

    override func setUpWithError() throws {
        TestDocumentController.install()
        before = Library.folder
        dir = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("Travel"), withIntermediateDirectories: true)
        Library.folder = dir
    }
    override func tearDown() {
        NSDocumentController.shared.documents.forEach { $0.close() }
        library.window?.orderOut(nil)
        Library.folder = before
        try? FileManager.default.removeItem(at: dir)
    }

    func write(_ name: String, _ text: String, daysAgo: Double) throws {
        let f = dir.appendingPathComponent(name)
        try Data(text.utf8).write(to: f)
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-86400 * daysAgo)], ofItemAtPath: f.path)
    }
    func load() { let e = expectation(description: "scan"); library.refresh { e.fulfill() }; wait(for: [e], timeout: 5) }
    func search(_ q: String) {
        library.field.stringValue = q
        library.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification))
    }
    func press(_ s: Selector) { _ = library.control(library.field, textView: NSTextView(), doCommandBy: s) }
    func settle(_ s: Double = 0.6) { RunLoop.main.run(until: Date().addingTimeInterval(s)) }

    func testSummary() {
        let a = Article(file: URL(fileURLWithPath: "/x/file.md"), modified: Date(), text: "# The *title*\n\n![c](p.png)\n\nFirst **line**\nwraps [on](u).\n\nSecond.")
        XCTAssertEqual(a.title, "The title"); XCTAssertEqual(a.excerpt, "First line wraps on.")
        XCTAssertEqual(a.image, .local(URL(fileURLWithPath: "/x/p.png")))
        XCTAssertEqual(Article(file: a.file, modified: Date(), text: "---\ntitle: \"From meta\"\n---\n\nHi").title, "From meta")
        XCTAssertEqual(Article(file: a.file, modified: Date(), text: "").title, "file")
    }

    func testOrderAndSearch() throws {
        try write("a.md", "# Old\n\nabout trams", daysAgo: 40)
        try write("Travel/b.md", "# New\n\nabout boats", daysAgo: 0)
        try write("c.md", "# Trams\n\nhm", daysAgo: 90)
        try write("skip.log", "# No", daysAgo: 0)
        library.show(at: nil); load()
        XCTAssertEqual(library.feed.titles, ["New", "Old", "Trams"])
        search("trams")
        XCTAssertEqual(library.feed.titles, ["Trams", "Old", "+trams"])
        press(#selector(NSResponder.cancelOperation(_:)))
        XCTAssertEqual(library.feed.titles.count, 3)
    }

    func testReturnOpensInPlaceAndLibraryComesBack() throws {
        try write("a.md", "# Hello\n\ntext", daysAgo: 0)
        library.show(at: NSRect(x: 100, y: 100, width: 900, height: 700)); load()
        let frame = library.window!.frame
        press(#selector(NSResponder.insertNewline(_:))); settle()
        let doc = try XCTUnwrap(NSDocumentController.shared.documents.first as? Document)
        XCTAssertEqual(doc.windowControllers[0].window!.frame, frame)
        XCTAssertFalse(library.window!.isVisible)

        let page = doc.windowControllers[0] as! PageWindow
        page.editor.insertText(" more", replacementRange: NSRange(location: 13, length: 0))
        library.show(at: page.window!.frame); doc.putAway(); settle(1)
        XCTAssertTrue(NSDocumentController.shared.documents.isEmpty)
        XCTAssertEqual(try String(contentsOf: dir.appendingPathComponent("a.md"), encoding: .utf8), "# Hello\n\ntext more")
    }

    func front() -> PageWindow? { NSDocumentController.shared.documents.last?.windowControllers.first as? PageWindow }
    func escape(_ w: NSWindow, again: Bool = false) {
        w.sendEvent(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber,
                                     context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: again, keyCode: 53)!)
    }

    func testEscapeReturnsToTheLibrary() throws {
        try write("a.md", "# Hello\n\ntext", daysAgo: 0)
        library.show(at: NSRect(x: 100, y: 100, width: 900, height: 700)); load()
        for reading in [false, true] {
            press(#selector(NSResponder.insertNewline(_:))); settle()
            let page = try XCTUnwrap(front()), w = page.window!
            w.makeFirstResponder(page.editor)
            if !reading {
                page.editor.insertText("\n\n", replacementRange: NSRange(location: 13, length: 0)); page.editor.setSelectedRange(NSRange(location: 15, length: 0))
                page.editor.insertText("/", replacementRange: page.editor.selectedRange())
                XCTAssertNotNil(page.editor.slash)
                escape(w); XCTAssertNil(page.editor.slash); XCTAssertFalse(library.window!.isVisible, "the menu closes first")
                page.editor.insertText("", replacementRange: NSRange(location: 13, length: 3))
                page.editor.insertText(" more", replacementRange: NSRange(location: 13, length: 0))
            }
            page.show(reading: reading)
            escape(w); settle(1)
            XCTAssertTrue(library.window!.isVisible); XCTAssertTrue(NSDocumentController.shared.documents.isEmpty)
            XCTAssertEqual(try String(contentsOf: dir.appendingPathComponent("a.md"), encoding: .utf8), "# Hello\n\ntext more")
        }
    }

    func testTurningPages() throws {
        for (i, n) in ["a", "b", "c"].enumerated() { try write("\(n).md", "# \(n)", daysAgo: Double(i + 1)) }
        try write("Travel/t.md", "# t", daysAgo: 9)
        Pins.toggle(dir.appendingPathComponent("c.md")); defer { Pins.all = [] }
        library.show(at: NSRect(x: 100, y: 100, width: 900, height: 700)); load()
        XCTAssertEqual(library.feed.titles, ["c", "a", "b", "t"])
        press(#selector(NSResponder.insertNewline(_:))); settle()
        func name() -> String? {
            XCTAssertEqual(NSDocumentController.shared.documents.count, 1, "one takes over from the other")
            return front()?.articleURL?.deletingPathExtension().lastPathComponent
        }
        let frame = front()!.window!.frame
        front()!.previousPage(nil); settle(0.3); XCTAssertEqual(name(), "c"); XCTAssertEqual(front()!.titleText, "That’s the first page")
        front()!.nextPage(nil); settle(); XCTAssertEqual(name(), "a"); XCTAssertEqual(front()!.window!.frame, frame)
        front()!.nextPage(nil); settle(); XCTAssertEqual(name(), "b")
        // An edit makes b the newest, but the order holds while turning.
        front()!.editor.insertText("!", replacementRange: NSRange(location: 3, length: 0)); front()!.show(reading: true)
        front()!.nextPage(nil); settle(1); XCTAssertEqual(name(), "t"); XCTAssertTrue(front()!.editor.reading)
        XCTAssertEqual(try String(contentsOf: dir.appendingPathComponent("b.md"), encoding: .utf8), "# b!")
        front()!.nextPage(nil); settle(0.3); XCTAssertEqual(front()!.titleText, "That’s the last page")
        front()!.previousPage(nil); settle(); XCTAssertEqual(name(), "b"); front()!.previousPage(nil); settle(); XCTAssertEqual(name(), "a")
        // Inside a folder, only that folder.
        front()!.leave(); settle(1); library.look(in: "Travel"); press(#selector(NSResponder.insertNewline(_:))); settle()
        front()!.previousPage(nil); settle(0.3); XCTAssertEqual(name(), "t"); XCTAssertEqual(front()!.titleText, "That’s the first page")
        library.look(in: "")
    }

    func testUnsavedPageIsNeverClosed() {
        Library.folder = nil   // nowhere to put it
        let doc = try! NSDocumentController.shared.openUntitledDocumentAndDisplay(true) as! Document
        (doc.windowControllers[0] as! PageWindow).editor.insertText("draft", replacementRange: NSRange(location: 0, length: 0))
        doc.putAway(); settle(0.3)
        XCTAssertEqual(NSDocumentController.shared.documents.count, 1)
        doc.updateChangeCount(.changeCleared)
    }

    func key(_ c: String, _ code: UInt16) {
        let w = library.window!
        w.sendEvent(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber,
                                     context: nil, characters: c, charactersIgnoringModifiers: c, isARepeat: false, keyCode: code)!)
    }

    func testEmptyLibraryOnlyOffersANewPage() throws {
        library.show(at: nil); load()
        XCTAssertTrue(library.isBlank); XCTAssertTrue(library.field.isHidden); XCTAssertEqual(library.feed.titles, ["+"])
        key("\r", 36); settle(0.3)
        var doc = try XCTUnwrap(NSDocumentController.shared.documents.first as? Document)
        XCTAssertEqual(doc.text, "")
        library.show(at: nil); doc.putAway(); settle(0.3)
        XCTAssertTrue(NSDocumentController.shared.documents.isEmpty, "an untouched page leaves nothing behind")

        library.show(at: nil); load(); key("h", 4); settle(0.3)
        doc = try XCTUnwrap(NSDocumentController.shared.documents.first as? Document)
        XCTAssertEqual(doc.text, "# h")
        (doc.windowControllers[0] as! PageWindow).editor.insertText("ello there\n\nmore", replacementRange: NSRange(location: 3, length: 0))
        library.show(at: nil); doc.putAway(); settle(1); load()
        XCTAssertTrue(NSDocumentController.shared.documents.isEmpty)
        XCTAssertEqual(try String(contentsOf: dir.appendingPathComponent("hello there.md"), encoding: .utf8), "# hello there\n\nmore")
        XCTAssertFalse(library.isBlank); XCTAssertFalse(library.field.isHidden); XCTAssertEqual(library.feed.titles, ["hello there"])
        XCTAssertNotNil(library.field.currentEditor(), "typing goes to search again")
    }

    func testArrowsStartAtTheTop() throws {
        try write("a.md", "# A", daysAgo: 0); try write("b.md", "# B", daysAgo: 1)
        library.show(at: nil); load()
        func now() -> String { if case let .article(a)? = library.feed.current { return a.title }; return "" }
        XCTAssertEqual(now(), "A")
        press(#selector(NSResponder.moveDown(_:))); XCTAssertEqual(now(), "A")
        press(#selector(NSResponder.moveDown(_:))); XCTAssertEqual(now(), "B")
        search("a"); XCTAssertEqual(now(), "A")
    }

    func testCreateFromSearch() throws {
        library.show(at: nil); load()
        search("A/B: test"); press(#selector(NSResponder.insertNewline(_:))); settle()
        XCTAssertEqual(try String(contentsOf: dir.appendingPathComponent("A B  test.md"), encoding: .utf8), "# A/B: test\n\n")
        let page = NSDocumentController.shared.documents.first?.windowControllers.first as? PageWindow
        XCTAssertEqual(page?.editor.selectedRange().location, 13)
        XCTAssertEqual(try Shelf.create("A/B: test", in: dir).lastPathComponent, "A B  test 2.md")
    }

    func testFoldersAndPins() throws {
        defer { Pins.all = [] }
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("Travel/Asia"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("Work"), withIntermediateDirectories: true)
        try write("a.md", "# A", daysAgo: 0); try write("Travel/b.md", "# B", daysAgo: 1); try write("Travel/Asia/c.md", "# C\n\nwords", daysAgo: 2); try write("Work/d.md", "# D", daysAgo: 60)
        library.show(at: NSRect(x: 0, y: 0, width: 900, height: 700)); load()
        func names() -> [String] { library.feed.folders.map { ($0.isCurrent ? "*" : "") + $0.name } }
        XCTAssertEqual(names(), ["*All", "Travel", "Work"]); XCTAssertEqual(library.feed.titles, ["A", "B", "C", "D"])
        press(#selector(NSResponder.moveRight(_:)))
        XCTAssertEqual(names(), ["All", "*Travel", "Asia"]); XCTAssertEqual(library.feed.titles, ["B", "C"])
        search("a"); XCTAssertEqual(library.feed.titles, ["+a"], "search stays in the folder")
        press(#selector(NSResponder.cancelOperation(_:))); XCTAssertEqual(names(), ["All", "*Travel", "Asia"])
        library.look(in: "Travel/Asia"); XCTAssertEqual(names(), ["All", "Travel", "*Asia"]); XCTAssertEqual(library.feed.titles, ["C"])
        XCTAssertEqual(library.home?.path, dir.appendingPathComponent("Travel/Asia").path)
        press(#selector(NSResponder.moveLeft(_:))); XCTAssertEqual(names(), ["All", "*Travel", "Asia"])
        press(#selector(NSResponder.cancelOperation(_:))); XCTAssertEqual(names(), ["*All", "Travel", "Work"])

        // Down to C, then pin it.
        for _ in 0..<3 { press(#selector(NSResponder.moveDown(_:))) }
        library.pinPage(nil)
        XCTAssertEqual(library.feed.titles, ["C", "A", "B", "D"]); XCTAssertEqual(library.feed.headers.first, "Pinned")
        library.look(in: "Work"); XCTAssertEqual(library.feed.titles, ["D"]); XCTAssertNotEqual(library.feed.headers.first, "Pinned")
        library.look(in: "Travel"); XCTAssertEqual(library.feed.titles, ["C", "B"])
        let old = dir.appendingPathComponent("Travel/Asia/c.md"), new = dir.appendingPathComponent("Work/c.md")
        try FileManager.default.moveItem(at: old, to: new); Pins.follow(old, to: new)
        library.look(in: ""); load(); XCTAssertEqual(library.feed.titles, ["C", "A", "B", "D"])
        XCTAssertEqual(library.feed.folders.map(\.name), ["All", "Travel", "Work"])

        // Clicking a folder's name, and “Unpin” under the pointer.
        func click(_ x: CGFloat, _ y: CGFloat) {
            let at = library.feed.convert(NSPoint(x: library.feed.bounds.midX - Feed.measure / 2 + x, y: y), to: nil)
            library.feed.mouseDown(with: NSEvent.mouseEvent(with: .leftMouseDown, location: at, modifierFlags: [], timestamp: 0, windowNumber: library.window!.windowNumber,
                                                            context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!)
        }
        click(40, 16); XCTAssertEqual(names(), ["All", "*Travel"])
        click(5, 16); XCTAssertEqual(names(), ["*All", "Travel", "Work"])
        let meta = ("1 min read · Work · " as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 12.5)]).width
        click(meta + 8, 30 + 48 + 16 + 30 + 27 + 10); settle(0.2)
        XCTAssertEqual(library.feed.titles, ["A", "B", "C", "D"]); XCTAssertTrue(NSDocumentController.shared.documents.isEmpty)
    }

    func testSearchEverywhere() throws {
        try write("a.md", "# Quiet tools\n\nThe trams are half empty.", daysAgo: 0); try write("Travel/b.md", "# Lisbon\n\nBoats, mostly.", daysAgo: 1)
        library.show(at: nil); load()
        func palette(_ v: NSView?) throws -> Palette { try XCTUnwrap(v?.subviews.last as? Palette) }
        func results(_ p: Palette, _ q: String) -> [String] {
            p.query = q
            for _ in 0..<100 where p.isSearching { settle(0.02) }
            return p.list.items.map(\.title)
        }
        // From the library.
        library.showPalette(nil); settle(0.1)
        var p = try palette(library.window!.contentView)
        XCTAssertEqual(p.list.items.prefix(2).map(\.title), ["Quiet tools", "Lisbon"])
        XCTAssertTrue(p.list.items.contains { $0.title == "Import…" }); XCTAssertFalse(p.list.items.contains { ["Bold", "Export…", "Library", "Pin or Unpin"].contains($0.title) })
        XCTAssertEqual(results(p, "lsbon"), ["Lisbon", "New page “lsbon”"])
        XCTAssertEqual(results(p, "travel lis").first, "Lisbon")
        XCTAssertEqual(results(p, "trams"), ["Quiet tools", "New page “trams”"])
        XCTAssertEqual(p.list.items[0].detail, "The trams are half empty.")
        XCTAssertEqual(results(p, "impot").first, "Import…")
        library.showPalette(nil); XCTAssertNil(library.overlay); library.showPalette(nil)
        p = try palette(library.window!.contentView); _ = results(p, "trams")
        _ = p.control(p.focus as! NSTextField, textView: NSTextView(), doCommandBy: #selector(NSResponder.insertNewline(_:))); settle()
        XCTAssertNil(library.overlay)
        let page = try XCTUnwrap(NSDocumentController.shared.documents.first?.windowControllers.first as? PageWindow)
        XCTAssertEqual((page.editor.string as NSString).substring(with: page.editor.selectedRange()), "trams", "opens where the words are")

        // From a page, without the library on screen.
        page.showPalette(nil); settle(0.1)
        p = try palette(page.window!.contentView)
        XCTAssertEqual(p.list.items.first?.title, "Lisbon", "the open page isn't offered until asked for")
        XCTAssertTrue(p.list.items.contains { $0.title == "Bold" })
        XCTAssertEqual(results(p, "quiet").prefix(2), ["Quiet tools", "Quiet tools"], "the page and its heading")
        XCTAssertEqual(results(p, "boats").first, "Lisbon")
        _ = results(p, "lisbon"); _ = p.control(p.focus as! NSTextField, textView: NSTextView(), doCommandBy: #selector(NSResponder.insertNewline(_:))); settle()
        XCTAssertEqual(NSDocumentController.shared.documents.count, 2)

        // The library's own field forgives slips too.
        library.show(at: nil); load(); search("lisbno"); XCTAssertEqual(library.feed.titles, ["Lisbon", "+lisbno"])
    }

    func testDroppingFilesAddsThem() throws {
        let outside = dir.deletingLastPathComponent().appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: outside) }
        for i in 1...300 { try Data("# Page \(i)\n\nWords.".utf8).write(to: outside.appendingPathComponent("\(i).md")) }
        library.show(at: nil); load()
        let page = library.window!.contentView as! DropSurface
        XCTAssertTrue(page.registeredDraggedTypes.contains(.fileURL))
        XCTAssertEqual(library.window!.fieldEditor(true, for: library.field)!.registeredDraggedTypes, [], "a drop on the search field goes to the page")
        let drag = Drag([outside])
        XCTAssertEqual(page.draggingEntered(drag), .copy); XCTAssertEqual(library.noticeText, "Drop to add to your library")
        page.draggingExited(drag); XCTAssertEqual(library.noticeText, "")
        _ = page.draggingEntered(drag); XCTAssertTrue(page.performDragOperation(drag)); page.draggingEnded(drag)
        for _ in 0..<100 where library.feed.titles.count < 300 { settle(0.05) }
        XCTAssertEqual(library.feed.titles.count, 300); XCTAssertEqual(library.noticeText, "Added 300 pages")
        XCTAssertEqual(NSDocumentController.shared.documents.count, 0, "importing opens nothing")
        XCTAssertEqual(page.draggingEntered(Drag([])), [])
    }

    func testSnapshots() throws {
        let env = ProcessInfo.processInfo.environment
        guard let out = env["PAGE_SNAPSHOTS"], let sample = env["PAGE_SAMPLE"] else { throw XCTSkip("PAGE_SNAPSHOTS not set") }
        let shots = URL(fileURLWithPath: sample).deletingLastPathComponent().appendingPathComponent("shots")
        try FileManager.default.copyItem(at: shots, to: dir.appendingPathComponent("shots"))
        try write("1.md", "# On quiet tools\n\nThe best software *recedes*. You notice the **work**, not the window around it, and after a week you stop noticing the software at all.\n\n![](shots/morning%20light.jpg)", daysAgo: 0)
        try write("2.md", "# Notes from the edit room\n\nThree weeks of cutting taught me to distrust any scene I loved on the first pass.\n" + String(repeating: "word ", count: 1600), daysAgo: 0)
        try write("3.md", "# What a caption is for\n\nA caption should say the one thing the picture cannot.", daysAgo: 1)
        try write("Travel/4.md", "# Lisbon, in the off season\n\n![](https://picsum.photos/id/1015/600/400)\n\nThe trams are half empty and nobody is in a hurry. Bring a coat, and a book you have already read once.", daysAgo: 4)
        try write("5.md", "# Letters to a new editor\n\nYou will be asked for notes before you have opinions. That is fine.", daysAgo: 60)
        library.show(at: NSRect(x: 0, y: 0, width: 960, height: 900)); load(); settle(2.5)
        func shot(_ name: String) {
            settle(0.2)
            let v = library.window!.contentView!
            v.layoutSubtreeIfNeeded(); v.displayIfNeeded()
            let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds)!
            v.cacheDisplay(in: v.bounds, to: rep)
            try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "\(out)/\(name).png"))
        }
        library.window!.appearance = NSAppearance(named: .aqua); shot("L1-feed")
        func hover(_ y: CGFloat) {
            let at = library.feed.convert(NSPoint(x: library.feed.bounds.midX, y: y), to: nil)
            library.feed.mouseMoved(with: NSEvent.mouseEvent(with: .mouseMoved, location: at, modifierFlags: [], timestamp: 0, windowNumber: library.window!.windowNumber,
                                                             context: nil, eventNumber: 0, clickCount: 0, pressure: 0)!)
        }
        let drop = library.window!.contentView as! DropSurface
        drop.onHover(true); shot("L8-drop"); drop.onHover(false)
        hover(230); shot("L6-hover")
        library.window!.appearance = NSAppearance(named: .darkAqua); shot("L7-hover-dark"); library.window!.appearance = NSAppearance(named: .aqua)
        Pins.toggle(dir.appendingPathComponent("3.md")); defer { Pins.all = [] }
        library.look(in: ""); hover(150); shot("L9-pinned"); library.look(in: "Travel"); shot("L10-folder"); library.look(in: "")
        library.showPalette(nil); shot("S1-empty")
        let p = library.overlay as! Palette; p.query = "the"; settle(0.3); shot("S2-query"); p.query = "lsbon"; settle(0.3)
        library.window!.appearance = NSAppearance(named: .darkAqua); shot("S3-typo"); library.window!.appearance = NSAppearance(named: .aqua); library.showPalette(nil)
        search("off season"); shot("L2-search")
        search(""); library.feed.move(1); library.feed.move(3); library.window!.appearance = NSAppearance(named: .darkAqua); shot("L3-dark")
        library.window!.appearance = NSAppearance(named: .aqua); Library.folder = nil; library.show(at: nil); shot("L4-empty")
        let bare = dir.appendingPathComponent("bare")
        try FileManager.default.createDirectory(at: bare, withIntermediateDirectories: true)
        Library.folder = bare; library.show(at: nil); load(); library.window!.appearance = NSAppearance(named: .darkAqua); shot("L5-blank")
        library.window!.appearance = nil
    }
}
