import AppKit
import XCTest
@testable import Page
@testable import PageCore

/// Drives the real window and editor. Set PAGE_SNAPSHOTS to a folder to also get pictures,
/// and PAGE_SAMPLE to the article they should show.
final class EditorTests: XCTestCase {
    var document: Document!
    var window: PageWindow!
    var editor: Editor { window.editor }

    override func setUp() {
        TestDocumentController.install()
        open("")
    }
    override func tearDown() { document.updateChangeCount(.changeCleared); document.close() }

    func open(_ text: String, url: URL? = nil) {
        document = Document()
        try! document.read(from: Data(text.utf8), ofType: "net.daringfireball.markdown")
        if let url { document.fileURL = url }
        document.makeWindowControllers()
        window = document.windowControllers[0] as? PageWindow
        window.window!.setFrame(NSRect(x: 0, y: 0, width: 960, height: 900), display: false)
        editor.startsWithTitle = false
        editor.restyleAll()
    }

    func type(_ s: String) {
        for c in s {
            if c == "\n" { editor.insertNewline(nil) } else { editor.insertText(String(c), replacementRange: editor.selectedRange()) }
        }
    }
    func caret(_ i: Int, _ n: Int = 0) { editor.setSelectedRange(NSRange(location: i, length: n)) }
    func attribute(_ k: NSAttributedString.Key, _ i: Int) -> Any? { editor.textStorage!.attribute(k, at: i, effectiveRange: nil) }

    func testReturnStartsParagraphsAndContinuesLists() {
        type("# Title\nOne\nTwo")
        XCTAssertEqual(editor.string, "# Title\n\nOne\n\nTwo")
        editor.load("")
        type("- a\nb\n\nafter")
        XCTAssertEqual(editor.string, "- a\n- b\nafter")
        editor.load("")
        type("9. a\nb")
        XCTAssertEqual(editor.string, "9. a\n10. b")
        editor.load("")
        type("- [x] a\nb")
        XCTAssertEqual(editor.string, "- [x] a\n- [ ] b")
    }

    func testBackspaceUndoesStructure() {
        type("One\n"); editor.deleteBackward(nil)
        XCTAssertEqual(editor.string, "One")
        editor.load("- a"); caret(2); editor.deleteBackward(nil)
        XCTAssertEqual(editor.string, "a")
    }

    func testIndent() {
        editor.load("- a\n- b"); caret(7); editor.insertTab(nil)
        XCTAssertEqual(editor.string, "- a\n  - b")
        XCTAssertEqual(editor.selectedRange().location, 9)
        editor.insertBacktab(nil)
        XCTAssertEqual(editor.string, "- a\n- b")
        for (text, at) in [("", 0), ("One", 0), ("One", 3), ("One\n\n", 5)] {
            editor.load(text); caret(at); editor.insertTab(nil); XCTAssertEqual(editor.string, text)
        }
        editor.load("```\nx\n```"); caret(4); editor.insertTab(nil); XCTAssertEqual(editor.string, "```\n    x\n```")
        editor.load("# T"); editor.startsWithTitle = true; caret(3); editor.insertTab(nil); XCTAssertEqual(editor.string, "# T\n\n")
    }

    func testFormattingToggles() {
        editor.load("one two"); caret(5)
        editor.bold(nil); XCTAssertEqual(editor.string, "one **two**")
        editor.italic(nil); XCTAssertEqual(editor.string, "one ***two***")
        editor.italic(nil); XCTAssertEqual(editor.string, "one **two**")
        editor.bold(nil); XCTAssertEqual(editor.string, "one two")
        editor.heading2(nil); XCTAssertEqual(editor.string, "## one two")
        editor.heading1(nil); XCTAssertEqual(editor.string, "# one two")
        editor.plainParagraph(nil); XCTAssertEqual(editor.string, "one two")
        editor.taskList(nil); editor.completeTask(nil); XCTAssertEqual(editor.string, "- [x] one two")
    }

    func testFormattingPartsAndParagraphs() {
        editor.load("a **bold phrase** b"); caret(4, 4)
        XCTAssertTrue(editor.isMarked("**"))
        editor.bold(nil)
        XCTAssertEqual(editor.string, "a bold phrase b"); XCTAssertEqual(editor.selectedRange(), NSRange(location: 2, length: 4))
        editor.load("one\n\n- two \n\n```\nx\n```"); caret(0, 12)
        editor.bold(nil); XCTAssertEqual(editor.string, "**one**\n\n- **two** \n\n```\nx\n```")
        editor.bold(nil); XCTAssertEqual(editor.string, "one\n\n- two \n\n```\nx\n```")
        editor.load("one\n\ntwo"); caret(0, 8)
        editor.blockQuote(nil); XCTAssertEqual(editor.string, "> one\n\n> two")
        editor.numberedList(nil); XCTAssertEqual(editor.string, "1. one\n\n2. two")
        editor.numberedList(nil); XCTAssertEqual(editor.string, "one\n\ntwo")
    }

    // MARK: Inline menus

    func press(_ name: String) { editor.bar.buttons.first { $0.name.hasPrefix(name) }!.accessibilityPerformPress() }
    func answer(_ s: String) {
        editor.bar.field!.stringValue = s
        _ = editor.bar.control(editor.bar.field!, textView: NSTextView(), doCommandBy: #selector(NSResponder.insertNewline(_:)))
    }

    func testSelectionBar() {
        editor.load("one two three"); caret(4, 3)
        XCTAssertNil(editor.bar.superview, "keyboard selection stays quiet")
        editor.showSelectionBar(); XCTAssertNotNil(editor.bar.superview)
        press("Bold"); XCTAssertEqual(editor.string, "one **two** three")
        XCTAssertTrue(editor.bar.buttons[0].isOn)
        press("Bold"); XCTAssertEqual(editor.string, "one two three")
        press("Heading"); XCTAssertEqual(editor.string, "## one two three")
        press("Heading"); XCTAssertEqual(editor.string, "one two three")
        press("Link"); answer("https://x.com/a b"); XCTAssertEqual(editor.string, "one [two](https://x.com/a%20b) three")
        editor.showSelectionBar(); press("Link"); answer(""); XCTAssertEqual(editor.string, "one two three")
        editor.showSelectionBar(); type("x"); XCTAssertNil(editor.bar.superview)
    }

    func testSlashMenu() {
        type("Hi\n/")
        XCTAssertEqual(editor.slash?.list.items.count, 7)
        type("ta"); XCTAssertEqual(editor.slash?.list.items.map(\.title), ["Tasks"])
        editor.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        XCTAssertEqual(editor.string, "Hi\n\n- [ ] "); XCTAssertNil(editor.slash)
        editor.load(""); type("/div"); editor.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        XCTAssertEqual(editor.string, "---\n\n")
        editor.load("para\n"); caret(5); type("/line"); editor.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        XCTAssertEqual(editor.string, "para\n\n---\n\n")
        editor.load(""); type("/code"); editor.doCommand(by: #selector(NSResponder.insertNewline(_:))); type("x")
        XCTAssertEqual(editor.string, "```\nx\n```")
        editor.load(""); type("/zzz"); XCTAssertNil(editor.slash); XCTAssertEqual(editor.string, "/zzz")
        editor.load(""); type("/"); editor.doCommand(by: #selector(NSResponder.cancelOperation(_:))); type("q")
        XCTAssertNil(editor.slash); XCTAssertEqual(editor.string, "/q")
        editor.load("a"); caret(1); type("/"); XCTAssertNil(editor.slash)
    }

    func testCaretSitsOnTheBaseline() {
        // The same words must give the same caret with and without a line after them.
        for text in ["shhd", "# shhd", "## shhd", "> shhd", "- shhd", "One\n\n# shhd", "`shhd`"] {
            let end = (text as NSString).length
            editor.load(text); caret(end); let last = editor.caretRect(at: end)
            editor.load(text + "\n\nmore"); caret(end); let middle = editor.caretRect(at: end)
            XCTAssertEqual(last.minY, middle.minY, accuracy: 0.6, text); XCTAssertEqual(last.height, middle.height, text)
            let g = editor.manager.glyphIndexForCharacter(at: end - 1)
            let base = editor.textContainerOrigin.y + editor.manager.lineFragmentRect(forGlyphAt: g, effectiveRange: nil).minY + editor.manager.location(forGlyphAt: g).y
            XCTAssertTrue(middle.minY < base && base < middle.maxY, text)
        }
    }

    func testCaretSkipsParagraphGaps() {
        let text = "by archish arun\n\nHello."
        editor.load(text); caret(15)
        editor.moveRight(nil); XCTAssertEqual(editor.selectedRange().location, 17)
        editor.moveLeft(nil); XCTAssertEqual(editor.selectedRange().location, 15)
        caret(3); editor.moveDown(nil); XCTAssertGreaterThanOrEqual(editor.selectedRange().location, 18, "keeps its column")
        editor.moveUp(nil); XCTAssertEqual(editor.selectedRange().location, 3)
        caret(15); editor.deleteForward(nil); XCTAssertEqual(editor.string, "by archish arunHello.")
        // A new paragraph in the middle gets a full-size line to write on.
        editor.load(text); caret(15); type("\n")
        XCTAssertEqual(editor.string, "by archish arun\n\n\n\nHello."); XCTAssertEqual(editor.selectedRange().location, 17)
        let empty = editor.caretRect(at: 17); type("x"); let typed = editor.caretRect(at: 18)
        XCTAssertEqual(empty.height, typed.height, accuracy: 0.5); XCTAssertEqual(empty.minY, typed.minY, accuracy: 0.6)
        // Wherever the caret can rest, it is never shrunken.
        for t in [text, "# T\n\nA\n\n- b\n- c\n\n> d\n\n\ne"] {
            editor.load(t)
            for _ in 0..<40 { editor.moveRight(nil); XCTAssertGreaterThan(editor.caretRect(at: editor.selectedRange().location).height, 20) }
            XCTAssertEqual(editor.selectedRange().location, (t as NSString).length)
        }
    }

    func testBlankPageStartsWithItsTitle() {
        editor.load(""); editor.startsWithTitle = true
        let empty = editor.caretRect(at: 0)
        type("Hi"); XCTAssertEqual(editor.string, "# Hi")
        XCTAssertEqual(editor.caretRect(at: 4).minY, empty.minY, accuracy: 1); XCTAssertEqual(editor.caretRect(at: 4).height, empty.height, accuracy: 1)
        editor.doCommand(by: #selector(NSResponder.moveDown(_:))); type("body")
        XCTAssertEqual(editor.string, "# Hi\n\nbody")
        editor.load(""); type("H"); editor.doCommand(by: #selector(NSResponder.deleteBackward(_:))); editor.doCommand(by: #selector(NSResponder.deleteBackward(_:)))
        XCTAssertEqual(editor.string, "")
        for s in ["- a", "> a", "# a", "`a`"] { editor.load(""); type(s); XCTAssertEqual(editor.string, s) }
        editor.load(""); editor.insertText("a\nb", replacementRange: NSRange(location: 0, length: 0)); XCTAssertEqual(editor.string, "a\nb")
        editor.load(""); type("/"); XCTAssertNotNil(editor.slash)
    }

    /// The same path a key on the keyboard takes.
    private func press(_ s: Selector) { editor.doCommand(by: s) }

    func testHeadingSuggestionsWhileTyping() {
        let head = "# Title\n\n## First part\n\n## Second part\n\n"
        editor.load(head); caret((head as NSString).length)
        type("See [this](#"); XCTAssertEqual(editor.slash?.list.items.map(\.title), ["Title", "First part", "Second part"])
        type("part"); XCTAssertEqual(editor.slash?.list.items.count, 2)
        press(#selector(NSResponder.moveDown(_:))); press(#selector(NSResponder.insertNewline(_:)))
        XCTAssertEqual(editor.string, head + "See [this](#second-part)"); XCTAssertNil(editor.slash)
        XCTAssertEqual(editor.selectedRange().location, (editor.string as NSString).length)
        // Inside the brackets ⌘L leaves, with no words yet.
        editor.load(head + "[]()"); caret((head as NSString).length + 3); type("#fi"); press(#selector(NSResponder.insertNewline(_:)))
        XCTAssertEqual(editor.string, head + "[First part](#first-part)")
        editor.load(head); caret((head as NSString).length); type("[a](#zzz"); XCTAssertNil(editor.slash)
        editor.load(head); caret((head as NSString).length); type("#"); XCTAssertNil(editor.slash)
        editor.load(""); type("[a](#"); XCTAssertNil(editor.slash, "no headings, nothing to offer")
    }

    func testHeadingSuggestionsInTheLinkField() {
        editor.load("## First part\n\n## Second\n\ngo there"); caret(29, 5)
        editor.showSelectionBar(); press("Link")
        let bar = editor.bar, field = bar.field!
        field.stringValue = "#sec"; bar.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification))
        XCTAssertEqual(editor.slash?.list.items.map(\.title), ["Second"]); XCTAssertNotNil(editor.slash?.superview)
        _ = bar.control(field, textView: NSTextView(), doCommandBy: #selector(NSResponder.insertNewline(_:)))
        XCTAssertEqual(editor.string, "## First part\n\n## Second\n\ngo [there](#second)"); XCTAssertNil(editor.slash); XCTAssertNil(bar.superview)
    }

    func testContentsFromTheMenu() {
        editor.load("# T\n\n\n\n## One\n\n### Two"); caret(5); type("/toc")
        XCTAssertEqual(editor.slash?.list.items.map(\.title), ["Contents"])
        press(#selector(NSResponder.insertNewline(_:)))
        XCTAssertEqual(editor.string, "# T\n\n- [One](#one)\n  - [Two](#two)\n\n## One\n\n### Two")
    }

    func testLinksAndNotesLeadSomewhere() throws {
        let text = "# T\n\nSee [it](#later) and[^1] or [no](#gone).\n\n## Later\n\n[^1]: The note"
        editor.load(text)
        func at(_ s: String) -> Int { (text as NSString).range(of: s).location }
        XCTAssertEqual(attribute(.note, at("^1") + 1) as? String, "1"); XCTAssertNotNil(attribute(.baselineOffset, at("^1") + 1))
        XCTAssertNotNil(attribute(.hidden, at("^1")))
        editor.destination(at: at("it]"))!(); XCTAssertEqual(editor.selectedRange().location, at("## Later"))
        editor.destination(at: at("^1") + 1)!(); XCTAssertEqual(editor.selectedRange().location, (text as NSString).length)
        caret(0)
        let number = (text as NSString).range(of: "1]: ").location
        XCTAssertEqual(attribute(.mention, number) as? String, "1")
        editor.destination(at: number)!(); XCTAssertEqual(editor.selectedRange().location, at("[^1]"))
        editor.destination(at: at("no]"))!(); XCTAssertEqual(window.titleText, "No heading here matches #gone")
        editor.load("a[^1]\n\n"); XCTAssertNil(attribute(.note, 3)); caret(7); type("[^1]: n"); caret(7)
        XCTAssertEqual(attribute(.note, 3) as? String, "1", "a mark comes alive with its note")
    }

    func press(_ s: String, _ code: UInt16, _ mods: NSEvent.ModifierFlags = []) {
        let w = editor.window!
        w.sendEvent(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: mods, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber,
                                     context: nil, characters: s, charactersIgnoringModifiers: s, isARepeat: false, keyCode: code)!)
    }

    func testLinksFromTheKeyboard() {
        let filler = String(repeating: "Words.\n\n", count: 150)
        let text = "# T\n\nSee [it](#later) and[^1] or [no](#gone).\n\n" + filler + "## Later\n\n[Up](#t)\n\n" + filler + "[^1]: The note"
        editor.load(text)
        func at(_ s: String) -> Int { (text as NSString).range(of: s).location }
        func chosen() -> String? { editor.chosenLink.map { (text as NSString).substring(with: $0) } }
        // Writing: anywhere in the link, its address included.
        for i in [at("[it]"), at("it]"), at("later)"), at(" and")] { caret(i); editor.followLink(nil); XCTAssertEqual(editor.selectedRange().location, at("## Later"), "\(i)") }
        caret(at("See")); editor.followLink(nil)
        XCTAssertEqual(editor.selectedRange().location, at("See")); XCTAssertEqual(window.titleText, "Put the cursor in a link to follow it")
        // Reading: Tab walks, Return follows.
        editor.window!.makeFirstResponder(editor)
        window.show(reading: true); editor.scroll(.zero)
        press("\t", 48); XCTAssertEqual(chosen(), "it"); XCTAssertNotNil(editor.manager.temporaryAttribute(.foregroundColor, atCharacterIndex: at("it]"), effectiveRange: nil))
        press("\t", 48); XCTAssertEqual(chosen()?.contains("1"), true); press("\t", 48); XCTAssertEqual(chosen(), "no")
        press("\u{19}", 48, .shift); press("\u{19}", 48, .shift); XCTAssertEqual(chosen(), "it")
        press("\r", 36); XCTAssertNil(chosen()); XCTAssertTrue(editor.visibleRect.contains(editor.caretRect(at: at("## Later"))))
        XCTAssertNil(editor.manager.temporaryAttribute(.foregroundColor, atCharacterIndex: at("it]"), effectiveRange: nil))
        press("\t", 48); XCTAssertEqual(chosen(), "Up", "carries on from what's on screen")
        press("\u{1b}", 53); XCTAssertNil(chosen()); XCTAssertFalse(Library.shared.window!.isVisible, "the link is let go first")
        XCTAssertEqual(editor.string, text)
    }

    func testGoMenuAnswersItsKeys() throws {
        final class Probe: NSObject { var got: [String] = []; @objc func hit(_ i: NSMenuItem) { got.append(i.title) } }
        let old = NSApp.mainMenu; defer { NSApp.mainMenu = old }
        AppDelegate().applicationWillFinishLaunching(Notification(name: NSApplication.willFinishLaunchingNotification))
        let bar = try XCTUnwrap(NSApp.mainMenu), probe = Probe()
        for i in try XCTUnwrap(bar.items.compactMap(\.submenu).first { $0.title == "Go" }).items { i.target = probe; i.action = #selector(Probe.hit(_:)) }
        for (c, code, extra) in [("\u{F701}", 125, [.function, .numericPad]), ("\u{F700}", 126, [.function, .numericPad]), ("\r", 36, [])] as [(String, UInt16, NSEvent.ModifierFlags)] {
            XCTAssertTrue(bar.performKeyEquivalent(with: NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: extra.union([.command, .option]), timestamp: 0, windowNumber: 0,
                                                                          context: nil, characters: c, charactersIgnoringModifiers: c, isARepeat: false, keyCode: code)!))
        }
        XCTAssertEqual(probe.got, ["Next Page", "Previous Page", "Follow Link"])
    }

    func testLinkToAnotherPagesSection() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).standardizedFileURL
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let filler = String(repeating: "Words.\n\n", count: 200)
        try ("# Other\n\n" + filler + "## Far away\n\n" + filler).write(to: dir.appendingPathComponent("other.md"), atomically: true, encoding: .utf8)
        document.close()
        open("[x](other.md#far-away)", url: dir.appendingPathComponent("this.md"))
        editor.destination(at: 1)!()
        var other: Document?
        for _ in 0..<40 where other == nil {
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            other = NSDocumentController.shared.documents.compactMap { $0 as? Document }.first { $0.fileURL?.lastPathComponent == "other.md" && !$0.windowControllers.isEmpty }
        }
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        let e = try XCTUnwrap(other?.windowControllers.first as? PageWindow).editor
        let heading = (e.string as NSString).range(of: "## Far").location
        XCTAssertEqual(e.selectedRange().location, heading)
        XCTAssertTrue(e.visibleRect.contains(e.caretRect(at: heading)), "scrolled there")
        other?.close()
    }

    func testSlashMenuFromRealKeys() {
        let w = editor.window!
        w.makeFirstResponder(editor)
        func key(_ s: String, _ code: UInt16) {
            for kind in [NSEvent.EventType.keyDown, .keyUp] {
                w.sendEvent(NSEvent.keyEvent(with: kind, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber,
                                             context: nil, characters: s, charactersIgnoringModifiers: s, isARepeat: false, keyCode: code)!)
            }
        }
        editor.load("")
        key("/", 44)
        XCTAssertEqual(editor.string, "/"); XCTAssertNotNil(editor.slash?.superview)
        key("\u{F701}", 125); key("\r", 36)
        XCTAssertEqual(editor.string, "## "); XCTAssertNil(editor.slash)
    }

    func testImageMenu() {
        let text = "One\n\n![cap](gone.png)\n\nTwo"
        editor.load(text)
        editor.select(.init(line: 2, index: 0))
        XCTAssertNotNil(attribute(.hidden, 5), "source stays hidden while the image is selected")
        XCTAssertNotNil(editor.bar.superview)
        press("Change"); answer("https://x.com/i (1).png")
        XCTAssertEqual(editor.string, "One\n\n![cap](https://x.com/i%20%281%29.png)\n\nTwo")
        XCTAssertEqual(editor.chosenImage?.line, 2)
        editor.doCommand(by: #selector(NSResponder.insertNewline(_:))); type("!")
        XCTAssertTrue(editor.string.contains("![cap!]("))
        editor.select(.init(line: 2, index: 0)); editor.doCommand(by: #selector(NSResponder.deleteBackward(_:)))
        XCTAssertEqual(editor.string, "One\n\nTwo"); XCTAssertNil(editor.chosenImage)
        editor.load("[![a](x.png)](https://l) ![b](y.png)")
        editor.select(.init(line: 0, index: 0)); press("Remove")
        XCTAssertEqual(editor.string, " ![b](y.png)")
        editor.load(text)
        let r = editor.manager.imageRect(5, 0)!
        XCTAssertEqual(editor.image(at: NSPoint(x: r.midX + editor.textContainerOrigin.x, y: r.midY + editor.textContainerOrigin.y)), .init(line: 2, index: 0))
        XCTAssertNil(editor.image(at: NSPoint(x: r.midX, y: 5)))
    }

    func testUndoRestoresText() {
        editor.load("start"); caret(5)
        editor.breakUndoCoalescing()
        editor.insert(images: ["https://x.com/a.png"])
        XCTAssertEqual(editor.string, "start\n\n![](https://x.com/a.png)")
        XCTAssertEqual(editor.selectedRange().location, 9)
        document.undoManager!.undo()
        XCTAssertEqual(editor.string, "start")
    }

    func testSyntaxShowsOnlyOnTheEditedLine() {
        editor.load("**a**\n\n**b**"); caret(0)
        XCTAssertNil(attribute(.hidden, 0)); XCTAssertNotNil(attribute(.hidden, 7))
        caret(8)
        XCTAssertNotNil(attribute(.hidden, 0)); XCTAssertNil(attribute(.hidden, 7))
        editor.reading = true
        XCTAssertNotNil(attribute(.hidden, 0)); XCTAssertNotNil(attribute(.hidden, 7))
    }

    /// Only touched lines are restyled while typing; the result must match styling everything.
    func testIncrementalStylingMatchesFull() {
        let bits = ["a", " ", "\n", "\n\n", "# ", "**", "*", "- ", "  - ", "```\n", "> ", "`", "![x](y.png)", "[a](b)", "---", "===", "|a|b|\n|-|-|\n", "[r]: u\n", "[r]", "[^1]: ", "[^1]"]
        var seed: UInt64 = 11
        func random(_ n: Int) -> Int { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Int((seed >> 33) % UInt64(n)) }
        for round in 0..<40 {
            editor.load("")
            for step in 0..<25 {
                let n = (editor.string as NSString).length, at = random(n + 1)
                let length = random(4) == 0 ? random(min(6, n - at) + 1) : 0
                editor.insertText(length > 0 ? "" : bits[random(bits.count)], replacementRange: NSRange(location: at, length: length))
                if random(3) == 0 { caret(random((editor.string as NSString).length + 1)) }
                let incremental = styles()
                editor.restyleAll()
                guard incremental == styles() else { XCTFail("round \(round) step \(step): \(editor.string.debugDescription)"); return }
            }
        }
    }

    /// Attributes per character, with fonts compared by value: AppKit hands out equal fonts as distinct objects.
    private func styles() -> [NSDictionary] {
        (0..<editor.textStorage!.length).map { i in
            var a = editor.textStorage!.attributes(at: i, effectiveRange: nil)
            if let f = a[.font] as? NSFont { a[.font] = "\(f.fontName) \(f.pointSize)" }
            return a as NSDictionary
        }
    }

    func testTypingInALongArticleIsFast() {
        editor.load(String(repeating: "Some **bold** prose with a [link](https://x.com) and more words after it.\n\n- item\n\n", count: 1500))
        caret(60_000)
        let start = Date()
        for _ in 0..<20 { type("x") }
        let each = Date().timeIntervalSince(start) / 20 * 1000
        print("ms per keystroke:", each)
        #if DEBUG
        XCTAssertLessThan(each, 400)
        #else
        XCTAssertLessThan(each, 30)
        #endif
    }

    func testPaletteMatching() {
        func score(_ q: String, _ t: String) -> Double? { Fuzzy(q).match(.init(t))?.score }
        XCTAssertNotNil(score("rm", "Reading Mode"))
        XCTAssertNotNil(score("export", "Export…"))
        XCTAssertNil(score("zq", "Reading Mode"))
        XCTAssertGreaterThan(score("find", "Find…")!, score("find", "Refind")!)
    }

    func testCaretSitsOnItsLine() {
        editor.load("# Title\n\nSome words here\n\n- item\n")
        var last = NSRect.zero
        for (i, c) in Array(editor.string.utf16).enumerated() {
            let r = editor.caretRect(at: i)
            XCTAssertGreaterThan(r.height, 5); XCTAssertGreaterThanOrEqual(r.minX, editor.textContainerOrigin.x)
            if i > 0, c != 10, Array(editor.string.utf16)[i - 1] != 10 { XCTAssertGreaterThanOrEqual(r.minX, last.minX, "at \(i)") }
            XCTAssertGreaterThanOrEqual(r.minY, last.minY - 20)
            last = r
        }
        XCTAssertGreaterThan(editor.caretRect(at: (editor.string as NSString).length).minY, last.minY - 1)
    }

    func testSavingBringsPastedImagesAlong() throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        try fm.createDirectory(at: Drafts.folder, withIntermediateDirectories: true)
        let draft = Drafts.folder.appendingPathComponent("test-\(UUID().uuidString).png")
        try Data([1]).write(to: draft)
        defer { try? fm.removeItem(at: dir); try? fm.removeItem(at: draft) }

        editor.load("Hi\n\n![a](\(Images.escape(draft.path)))")
        let file = dir.appendingPathComponent("post.md"), saved = expectation(description: "saved")
        document.save(to: file, ofType: "net.daringfireball.markdown", for: .saveOperation) { XCTAssertNil($0); saved.fulfill() }
        wait(for: [saved], timeout: 5)
        RunLoop.main.run(until: Date().addingTimeInterval(1))
        let expected = "Hi\n\n![a](images/\(draft.lastPathComponent))"
        XCTAssertEqual(editor.string, expected)
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), expected)
        XCTAssertTrue(fm.fileExists(atPath: dir.appendingPathComponent("images/\(draft.lastPathComponent)").path))
    }

    func testWindowsLineEndingsSurvive() throws {
        document.close(); open("a\r\nb")
        XCTAssertEqual(editor.string, "a\nb")
        XCTAssertEqual(String(decoding: try document.data(ofType: "x"), as: UTF8.self), "a\r\nb")
    }

    // MARK: Pictures

    func testSnapshots() throws {
        let env = ProcessInfo.processInfo.environment
        guard let out = env["PAGE_SNAPSHOTS"], let sample = env["PAGE_SAMPLE"] else { throw XCTSkip("PAGE_SNAPSHOTS not set") }
        let url = URL(fileURLWithPath: sample)
        document.close()
        open(try String(contentsOf: url, encoding: .utf8), url: url)
        let w = window.window!
        w.orderBack(nil)
        func wait(_ s: Double) { RunLoop.main.run(until: Date().addingTimeInterval(s)) }
        func shot(_ name: String) {
            wait(0.2)
            let v = w.contentView!
            v.layoutSubtreeIfNeeded(); v.displayIfNeeded()
            let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds)!
            v.cacheDisplay(in: v.bounds, to: rep)
            try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "\(out)/\(name).png"))
        }
        func scroll(_ y: CGFloat) { editor.enclosingScrollView!.contentView.scroll(to: NSPoint(x: 0, y: y)); wait(0.05) }
        w.appearance = NSAppearance(named: .aqua)
        caret(20); wait(4)
        shot("1-top")
        scroll(700); shot("2-middle")
        scroll(1500); shot("3-code")
        scroll(2300); shot("4-end")
        scroll(0); caret((editor.string as NSString).range(of: "Morning light").location); shot("5-image-active")
        caret((editor.string as NSString).range(of: "recedes").location, 7); editor.showSelectionBar(); shot("M1-selection")
        press("Link"); shot("M2-link"); editor.dismissMenus()
        editor.select(.init(line: 4, index: 0)); shot("M3-image")
        caret(0); w.makeFirstResponder(editor)
        let keep = editor.string
        editor.load("# On quiet tools\n\nThe best software recedes.\n\n"); caret((editor.string as NSString).length); type("/"); shot("M4-slash")
        editor.load("# On quiet tools\n\n## Contents\n\n- [Fewer buttons](#fewer-buttons)\n- [Leaving things out](#leaving-things-out)\n  - [An example](#an-example)\n\n## Fewer buttons\n\nThe best software recedes,[^1] and what is left is the work.[^2] It was not always so.\n\n## Leaving things out\n\n### An example\n\n[^1]: A phrase borrowed from *calm technology*, which asks tools to stay at the edge of attention until they are needed, and to go back there after.\n[^2]: Or so one hopes.\n\n")
        caret((editor.string as NSString).length); shot("N1-notes")
        type("See [the example](#"); shot("N2-sections"); editor.dismissMenus()
        caret((editor.string as NSString).range(of: "left is").location, 4); editor.showSelectionBar(); press("Link")
        editor.bar.field!.stringValue = "#"; editor.bar.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification)); shot("N3-field"); editor.dismissMenus()
        editor.load(keep)
        editor.startsWithTitle = true
        editor.load(""); shot("P1-blank"); type("shhd"); shot("P2-title"); type("\n"); shot("P3-body"); type("Now"); shot("P4-written")
        editor.startsWithTitle = false; editor.load(keep)
        window.showPalette(nil); shot("6-palette"); window.showPalette(nil)
        window.exportArticle(nil); shot("7-export")
        (w.contentView!.subviews.last as! Overlay).onClose()
        w.makeFirstResponder(editor); window.show(reading: true); scroll(0); press("\t", 48); shot("K1-link"); window.show(reading: false)
        w.appearance = NSAppearance(named: .darkAqua)
        shot("8-dark")
        window.find(nil); shot("9-find")
        print("text height", editor.frame.height)
    }
}
