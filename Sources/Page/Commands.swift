import AppKit

/// Every command once: the menu bar and the palette are both built from this list.
struct Command {
    var menu: String, title: String, key: String, mods: NSEvent.ModifierFlags, action: Selector
    var symbol = "command", inPalette = true

    init(_ menu: String, _ title: String, _ key: String = "", _ mods: NSEvent.ModifierFlags = .command, _ action: Selector, _ symbol: String = "", palette: Bool = true) {
        self.menu = menu; self.title = title; self.key = key; self.mods = mods; self.action = action
        self.symbol = symbol; inPalette = palette
    }

    var keys: String {
        guard !key.isEmpty else { return "" }
        return (mods.contains(.control) ? "⌃" : "") + (mods.contains(.option) ? "⌥" : "") + (mods.contains(.shift) ? "⇧" : "")
            + (mods.contains(.command) ? "⌘" : "") + (["\r": "↩", Self.up: "↑", Self.down: "↓"][key] ?? key.uppercased())
    }

    func item(_ name: String? = nil) -> Palette.Item {
        Palette.Item(title: name ?? title, detail: "", symbol: symbol, keys: keys, always: true) { [action] in NSApp.sendAction(action, to: nil, from: nil) }
    }

    static let up = "\u{F700}", down = "\u{F701}"

    static let all: [Command] = [
        Command("File", "New", "n", .command, #selector(NSDocumentController.newDocument(_:)), "square.and.pencil"),
        Command("File", "Open…", "o", .command, #selector(NSDocumentController.openDocument(_:)), "folder"),
        Command("File", "Library", "o", [.command, .shift], #selector(AppDelegate.showLibrary(_:)), "books.vertical"),
        Command("File", "Save", "s", .command, #selector(NSDocument.save(_:)), "arrow.down.doc"),
        Command("File", "Duplicate", "s", [.command, .shift], #selector(NSDocument.duplicate(_:)), "", palette: false),
        Command("File", "Rename…", "", .command, #selector(NSDocument.rename(_:)), "", palette: false),
        Command("File", "Move To…", "", .command, #selector(NSDocument.move(_:)), "", palette: false),
        Command("File", "Export…", "e", [.command, .shift], #selector(PageWindow.exportArticle(_:)), "square.and.arrow.up"),
        Command("File", "Relink Images…", "l", [.command, .shift], #selector(PageWindow.relinkImages(_:)), "link"),
        Command("File", "Import…", "i", [.command, .option], #selector(AppDelegate.importPages(_:)), "square.and.arrow.down"),
        Command("File", "Pin or Unpin", "p", [.command, .option], #selector(PageWindow.pinPage(_:)), "pin"),
        Command("File", "Choose Library Folder…", "", .command, #selector(AppDelegate.chooseLibrary(_:)), "folder.badge.gearshape"),
        Command("File", "Close", "w", .command, #selector(NSWindow.performClose(_:)), "", palette: false),

        Command("View", "Search…", "k", .command, #selector(PageWindow.showPalette(_:)), "", palette: false),
        Command("View", "Reading Mode", "r", [.command, .shift], #selector(PageWindow.toggleReading(_:)), "book"),
        Command("Edit", "Find…", "f", .command, #selector(PageWindow.find(_:)), "magnifyingglass"),
        Command("Edit", "Find Next", "g", .command, #selector(PageWindow.findNext(_:)), "", palette: false),
        Command("Edit", "Find Previous", "g", [.command, .shift], #selector(PageWindow.findPrevious(_:)), "", palette: false),

        Command("Format", "Insert Image…", "i", [.command, .shift], #selector(Editor.insertImage(_:)), "photo"),
        Command("Format", "Link", "l", .command, #selector(Editor.link(_:)), "link"),
        Command("Format", "Bold", "b", .command, #selector(Editor.bold(_:)), "bold"),
        Command("Format", "Italic", "i", .command, #selector(Editor.italic(_:)), "italic"),
        Command("Format", "Strikethrough", "x", [.command, .shift], #selector(Editor.strike(_:)), "strikethrough"),
        Command("Format", "Code", "e", .command, #selector(Editor.inlineCode(_:)), "chevron.left.forwardslash.chevron.right"),
        Command("Format", "Title", "1", .command, #selector(Editor.heading1(_:)), "textformat.size.larger"),
        Command("Format", "Heading", "2", .command, #selector(Editor.heading2(_:)), "textformat.size"),
        Command("Format", "Subheading", "3", .command, #selector(Editor.heading3(_:)), "textformat.size.smaller"),
        Command("Format", "Body", "0", .command, #selector(Editor.plainParagraph(_:)), "paragraphsign"),
        Command("Format", "Bulleted List", "8", [.command, .shift], #selector(Editor.bulletList(_:)), "list.bullet"),
        Command("Format", "Numbered List", "7", [.command, .shift], #selector(Editor.numberedList(_:)), "list.number"),
        Command("Format", "Task List", "9", [.command, .shift], #selector(Editor.taskList(_:)), "checklist"),
        Command("Format", "Complete Task", "\r", .command, #selector(Editor.completeTask(_:)), "checkmark.square"),
        Command("Format", "Quote", "'", .command, #selector(Editor.blockQuote(_:)), "text.quote"),
        Command("Format", "Join Wrapped Lines", "", .command, #selector(Editor.unwrap(_:)), "arrow.right.to.line"),

        Command("Go", "Next Page", down, [.command, .option], #selector(PageWindow.nextPage(_:)), "arrow.down"),
        Command("Go", "Previous Page", up, [.command, .option], #selector(PageWindow.previousPage(_:)), "arrow.up"),
        Command("Go", "Follow Link", "\r", [.command, .option], #selector(Editor.followLink(_:)), "arrow.up.forward"),

        Command("View", "Larger Text", "+", .command, #selector(PageWindow.bigger(_:)), "plus.magnifyingglass"),
        Command("View", "Smaller Text", "-", .command, #selector(PageWindow.smaller(_:)), "minus.magnifyingglass"),
        Command("View", "Actual Size", "0", [.command, .option], #selector(PageWindow.actualSize(_:)), "1.magnifyingglass"),
    ]
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationWillFinishLaunching(_ n: Notification) { NSApp.mainMenu = menu() }
    func applicationDidFinishLaunching(_ n: Notification) { NSApp.activate() }
    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool { true }

    /// Launching, or clicking the Dock icon with nothing open, lands in the library.
    func applicationOpenUntitledFile(_ app: NSApplication) -> Bool { showLibrary(nil); return true }

    @objc func showLibrary(_ sender: Any?) {
        if let page = NSApp.keyWindow?.windowController as? PageWindow { page.leave() } else { Library.shared.show(at: nil) }
    }
    /// Reached only when no window is there to answer.
    @objc func showPalette(_ sender: Any?) { showLibrary(nil); Library.shared.showPalette(nil) }
    @objc func chooseLibrary(_ sender: Any?) { showLibrary(nil); Library.shared.chooseFolder() }

    @objc func importPages(_ sender: Any?) { showLibrary(nil); Library.shared.importFiles() }

    private func menu() -> NSMenu {
        let bar = NSMenu()
        func submenu(_ title: String, _ items: [NSMenuItem]) -> NSMenu {
            let m = NSMenu(title: title), holder = NSMenuItem()
            items.forEach(m.addItem)
            holder.submenu = m
            bar.addItem(holder)
            return m
        }
        func item(_ t: String, _ a: Selector?, _ k: String = "", _ mods: NSEvent.ModifierFlags = .command) -> NSMenuItem {
            let i = NSMenuItem(title: t, action: a, keyEquivalent: k)
            i.keyEquivalentModifierMask = mods
            return i
        }
        func commands(_ menu: String) -> [NSMenuItem] { Command.all.filter { $0.menu == menu }.map { item($0.title, $0.action, $0.key, $0.mods) } }

        _ = submenu("Page", [
            item("About Page", #selector(NSApplication.orderFrontStandardAboutPanel(_:))), .separator(),
            item("Hide Page", #selector(NSApplication.hide(_:)), "h"),
            item("Hide Others", #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option]),
            item("Show All", #selector(NSApplication.unhideAllApplications(_:))), .separator(),
            item("Quit Page", #selector(NSApplication.terminate(_:)), "q"),
        ])
        _ = submenu("File", commands("File"))
        _ = submenu("Edit", [
            item("Undo", Selector(("undo:")), "z"), item("Redo", Selector(("redo:")), "z", [.command, .shift]), .separator(),
            item("Cut", #selector(NSText.cut(_:)), "x"), item("Copy", #selector(NSText.copy(_:)), "c"), item("Paste", #selector(NSText.paste(_:)), "v"),
            item("Select All", #selector(NSText.selectAll(_:)), "a"), .separator(),
        ] + commands("Edit") + [.separator(), item("Check Spelling While Typing", #selector(NSTextView.toggleContinuousSpellChecking(_:)))])
        _ = submenu("Format", commands("Format"))
        let view = submenu("View", commands("View") + [.separator(), item("Enter Full Screen", #selector(NSWindow.toggleFullScreen(_:)), "f", [.command, .control])])
        // ⌘= as well as ⌘+
        let plus = item("Larger Text", #selector(PageWindow.bigger(_:)), "=")
        plus.isHidden = true; plus.allowsKeyEquivalentWhenHidden = true
        view.addItem(plus)
        _ = submenu("Go", commands("Go"))
        NSApp.windowsMenu = submenu("Window", [item("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m"), item("Zoom", #selector(NSWindow.performZoom(_:)))])
        return bar
    }
}
