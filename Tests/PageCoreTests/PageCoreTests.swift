import XCTest
@testable import PageCore

final class PageCoreTests: XCTestCase {
    var dir: URL!
    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).standardizedFileURL
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("a"), withIntermediateDirectories: true)
        try Data([1]).write(to: dir.appendingPathComponent("a/my shot.png"))
        try Data([2]).write(to: dir.appendingPathComponent("photo.png"))
        try Data([3]).write(to: dir.appendingPathComponent("a/photo.png"))
    }
    override func tearDown() { try? FileManager.default.removeItem(at: dir) }

    func kinds(_ s: String) -> [Line.Kind] { Markdown(s).lines.map(\.kind) }
    func read(_ p: String) throws -> String { try String(contentsOf: dir.appendingPathComponent(p), encoding: .utf8) }

    func testBlocks() {
        XCTAssertEqual(kinds("# Hi\n\ntext\n> q\n---\n"), [.heading(1), .blank, .paragraph, .quote, .rule, .blank])
        XCTAssertEqual(kinds("- a\n  - b\n1. c\n- [x] d"), [.bullet(level: 0), .bullet(level: 1), .ordered(level: 0), .task(level: 0, done: true)])
        XCTAssertEqual(kinds("```\n# no\n```\n# yes"), [.fence, .code, .fence, .heading(1)])
        XCTAssertEqual(kinds("Title\n===\nSub\n---"), [.heading(1), .underline, .heading(2), .underline])
        XCTAssertEqual(kinds("---\ntitle: x\n---\nhi"), [.meta, .meta, .meta, .paragraph])
        XCTAssertEqual(kinds("|a|b|\n|-|-|\n|1|2|\n\nx"), [.table, .table, .table, .blank, .paragraph])
        XCTAssertEqual(kinds("#no\n\n    code"), [.paragraph, .blank, .code])
        XCTAssertEqual(kinds(""), [.blank])
    }

    func testInline() {
        func spans(_ s: String) -> [Span] { let m = Markdown(s); return m.spans(for: m.lines[0]) }
        XCTAssertEqual(spans("a **b** *c* ~~d~~ `e`").map(\.kind), [.bold, .italic, .strike, .code])
        XCTAssertEqual(spans("**a *b***").first?.children.map(\.kind), [.italic])
        XCTAssertEqual(spans("*a **b***").first?.children.map(\.kind), [.bold])
        XCTAssertEqual(spans("snake_case_name 2 * 3 * 4"), [])
        XCTAssertEqual(spans("[a](https://x.y/z_(w))").map(\.kind), [.link("https://x.y/z_(w)")])
        XCTAssertEqual(spans("see https://x.com/a_b.").map(\.kind), [.link("https://x.com/a_b")])
        XCTAssertEqual(spans("`**x**` \\*y\\*").map(\.kind), [.code, .escape, .escape])
        XCTAssertEqual(spans("** ** *** [ ]( ![").count, 0)
        XCTAssertEqual(spans("👩‍👩‍👧 **b**").first?.inner.length, 1)
    }

    func testAnchors() {
        let m = Markdown("# What's *next*?\n## Notes\n## Notes\n## Notes-1\n## Été 2026\n## A & B[^1]\n\n[^1]: x")
        XCTAssertEqual(m.headings.map(\.anchor), ["whats-next", "notes", "notes-1", "notes-1-1", "été-2026", "a--b"])
        XCTAssertEqual(m.location(ofAnchor: "notes-1"), m.headings[2].location)
        XCTAssertEqual(m.location(ofAnchor: "%C3%A9t%C3%A9-2026"), m.headings[4].location)
        XCTAssertEqual(m.location(ofAnchor: "Notes"), m.headings[1].location)
        XCTAssertEqual(m.location(ofAnchor: "top"), 0)
        XCTAssertNil(m.location(ofAnchor: "gone"))
    }

    func testContents() {
        let s = "# Title\n\n## Contents\n\n\n## One\n#### Deep\n### Mid\n## A [b] `c_d`"
        XCTAssertEqual(Markdown(s).contents(at: 22), "- [One](#one)\n  - [Deep](#deep)\n  - [Mid](#mid)\n- [A \\[b\\] c\\_d](#a-b-c_d)")
        XCTAssertEqual(Markdown("# Title\n\ntext").contents(at: 9), "")
        XCTAssertEqual(Markdown("# A\n# B").contents(at: 7), "- [A](#a)")
    }

    func testNotes() {
        let m = Markdown("One[^1] two[^x] `[^1]`\n\n[^1]: A *note*\n[^2]:")
        XCTAssertEqual(m.lines.map(\.kind), [.paragraph, .blank, .note("1"), .note("2")])
        XCTAssertEqual(m.spans(for: m.lines[0]).map(\.kind), [.note("1"), .code], "a mark without a note stays text")
        XCTAssertEqual(m.spans(for: m.lines[2]).map(\.kind), [.italic])
        XCTAssertEqual(m.mention(ofNote: "1"), 3); XCTAssertNil(m.mention(ofNote: "2"))
    }

    func testFindsEveryImageForm() {
        let s = "![a](https://x.com/1.png \"t\")\n\n![b](<my shot.png>)\n\n[![c](c.png)](https://l)\n\n![d][ref]\n\n<img alt='e' src=\"e.png\">\n\n```\n![no](no.png)\n```\n\n[ref]: d.png"
        let m = Markdown(s)
        XCTAssertEqual(m.images.map(\.url), ["https://x.com/1.png", "my shot.png", "c.png", "d.png", "e.png"])
        for i in m.images { XCTAssertEqual((s as NSString).substring(with: i.destination), i.url) }
    }

    func testMalformedInputNeverTraps() {
        let bits = ["*", "_", "`", "[", "]", "(", ")", "!", "<", ">", "\\", "\n", " ", "a", "~", "|", "-", "#", ":", "http://", "<img src=", "\"", "1. ", "[^a]", "[^a]: ", "é", "👍"]
        var seed: UInt64 = 7
        for _ in 0..<20000 {
            var s = ""
            for _ in 0..<14 { seed = seed &* 6364136223846793005 &+ 1442695040888963407; s += bits[Int((seed >> 33) % UInt64(bits.count))] }
            let m = Markdown(s)
            _ = m.images; _ = m.headings; _ = m.unwrapped; _ = m.contents(at: 0); _ = m.mention(ofNote: "a")
        }
    }

    func testExportCopiesAndRelinks() throws {
        let text = "![](a/my%20shot.png)\n![](photo.png)\n![](a/photo.png)\n![](photo.png)\n![](https://x.com/r.png)\n![](gone.png)"
        var relink = Relink()
        relink.links[dir.appendingPathComponent("a/photo.png").standardizedFileURL] = "https://cdn.com/p.png"
        try Exporter.write(text, source: nil, base: dir, relink: relink, to: dir.appendingPathComponent("Out"))
        XCTAssertEqual(try read("Out/Out.md"), "![](images/my%20shot.png)\n![](images/photo.png)\n![](https://cdn.com/p.png)\n![](images/photo.png)\n![](https://x.com/r.png)\n![](gone.png)")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: dir.appendingPathComponent("Out/images").path).sorted(), ["my shot.png", "photo.png"])
    }

    /// Every file under a folder, by its path from there.
    private func tree(_ root: URL) -> [String] {
        (FileManager.default.subpaths(atPath: root.path) ?? []).filter { !root.appendingPathComponent($0).hasDirectoryPathOnDisk }.sorted()
    }

    func testImport() throws {
        let fm = FileManager.default
        let library = dir.appendingPathComponent("Library"), blog = dir.appendingPathComponent("Blog.old")
        for d in [library, blog.appendingPathComponent("posts"), blog.appendingPathComponent("pics"), blog.appendingPathComponent("empty"), blog.appendingPathComponent(".git")] {
            try fm.createDirectory(at: d, withIntermediateDirectories: true)
        }
        func put(_ p: String, _ s: String) throws { try Data(s.utf8).write(to: dir.appendingPathComponent(p)) }
        try put("Blog.old/pics/in.png", "in"); try put("Blog.old/unused.png", "no"); try put("Blog.old/notes.txt", "no"); try put("Blog.old/.git/x.md", "no")
        let inside = "\u{FEFF}![](../pics/in.png)\r\n[next](two.md)"
        try put("Blog.old/posts/one.md", inside)
        try put("Blog.old/posts/two.md", "![a](../../photo.png) ![b](<../../a/photo.png>) ![c](gone.png) ![d](https://x.com/y.png)")
        try put("loose.md", "![](a/my%20shot.png)"); try put("Library/loose.md", "mine")
        let old = Date(timeIntervalSince1970: 1_000_000_000)
        try fm.setAttributes([.modificationDate: old], ofItemAtPath: blog.appendingPathComponent("posts/one.md").path)
        let before = tree(blog)

        let r = Importer.run([blog, blog.appendingPathComponent("posts/one.md"), dir.appendingPathComponent("loose.md"), dir.appendingPathComponent("photo.png")], into: library)
        XCTAssertEqual(r.summary, "Added 3 pages, 1 image missing"); XCTAssertEqual(r.failed, 0)
        XCTAssertEqual(tree(library), ["Blog.old/pics/in.png", "Blog.old/posts/images/photo 2.png",
            "Blog.old/posts/images/photo.png", "Blog.old/posts/one.md", "Blog.old/posts/two.md", "images/my shot.png", "loose 2.md", "loose.md"])
        XCTAssertEqual(try Data(contentsOf: library.appendingPathComponent("Blog.old/posts/one.md")), Data(inside.utf8), "untouched when nothing had to move")
        XCTAssertEqual(try read("Library/Blog.old/posts/two.md"), "![a](images/photo.png) ![b](<images/photo%202.png>) ![c](gone.png) ![d](https://x.com/y.png)")
        XCTAssertEqual(try read("Library/loose 2.md"), "![](images/my%20shot.png)"); XCTAssertEqual(try read("Library/loose.md"), "mine")
        XCTAssertEqual(try fm.attributesOfItem(atPath: library.appendingPathComponent("Blog.old/posts/one.md").path)[.modificationDate] as? Date, old)
        XCTAssertEqual(tree(blog), before)

        // Every image still resolves from where the pages now are.
        for page in ["Blog.old/posts/one.md", "Blog.old/posts/two.md", "loose 2.md"] {
            let f = library.appendingPathComponent(page)
            for i in LocalImage.all(in: try String(contentsOf: f, encoding: .utf8), base: f.deletingLastPathComponent()) where i.name != "gone.png" { XCTAssertTrue(i.exists, "\(page) \(i.file)") }
        }
        // Again: nothing replaced, and the library never swallows itself.
        XCTAssertEqual(Importer.run([blog], into: library).pages, 2); XCTAssertTrue(fm.fileExists(atPath: library.appendingPathComponent("Blog.old 2/posts/one.md").path))
        XCTAssertEqual(Importer.run([library.appendingPathComponent("loose.md"), library], into: library).summary, "Already in your library")
        XCTAssertEqual(Importer.run([dir.appendingPathComponent("photo.png")], into: library).summary, "No Markdown files there")
        let count = tree(library).filter { $0.hasSuffix(".md") }.count
        XCTAssertEqual(Importer.run([dir], into: library).pages, 3, "the library inside a dropped folder is left out")
        XCTAssertEqual(tree(library).filter { $0.hasSuffix(".md") }.count, count + 3)
    }

    func testDuplicateNamesStayDistinct() {
        XCTAssertEqual(LocalImage.all(in: "![](photo.png) ![](a/photo.png)", base: dir).map(\.name), ["photo.png", "photo-2.png"])
    }

    func testBaseURLMakesASingleFile() throws {
        var relink = Relink(); relink.base = "https://cdn.com/post"
        try Exporter.write("![](a/my%20shot.png)", source: nil, base: dir, relink: relink, to: dir.appendingPathComponent("one.md"))
        XCTAssertEqual(try read("one.md"), "![](https://cdn.com/post/my%20shot.png)")
    }

    func testRefusesToReplaceTheSource() throws {
        let src = dir.appendingPathComponent("a/post.md")
        try Data().write(to: src)
        XCTAssertThrowsError(try Exporter.write("![](photo.png)", source: src, base: dir.appendingPathComponent("a"), relink: Relink(), to: dir.appendingPathComponent("a")))
        XCTAssertTrue(FileManager.default.fileExists(atPath: src.path))
    }

    func testPastedListMatchesByNameThenOrder() {
        let images = LocalImage.all(in: "![](photo.png) ![](a/my%20shot.png) ![](z.png)", base: dir)
        var r = Relink()
        XCTAssertEqual(r.assign(pasted: "https://c.com/qq.png\n![x](https://c.com/my%20shot.webp)\nhttps://c.com/photo-8fa.png", to: images), 3)
        XCTAssertEqual(images.map { r.destination(for: $0) }, ["https://c.com/photo-8fa.png", "https://c.com/my%20shot.webp", "https://c.com/qq.png"])
    }

    func testUnwrap() {
        XCTAssertEqual(Markdown("one\ntwo\n\n- a\n  b\n- c\n\n```\nx\ny\n```\n").unwrapped, "one two\n\n- a b\n- c\n\n```\nx\ny\n```\n")
    }
}

private extension URL {
    var hasDirectoryPathOnDisk: Bool { (try? resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true }
}
