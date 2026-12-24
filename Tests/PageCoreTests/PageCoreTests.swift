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
        try put("Blog.old/pics/in.png", "in"); try put("Blog.old/unused.png", "no"); try put("Blog.old/notes.txt", "plain [[words]]"); try put("Blog.old/build.log", "no"); try put("Blog.old/.git/x.md", "no")
        let inside = "\u{FEFF}![](../pics/in.png)\r\n[next](two.md)"
        try put("Blog.old/posts/one.md", inside)
        try put("Blog.old/posts/two.md", "![a](../../photo.png) ![b](<../../a/photo.png>) ![c](gone.png) ![d](https://x.com/y.png)")
        try put("loose.md", "![](a/my%20shot.png)"); try put("Library/loose.md", "mine")
        let old = Date(timeIntervalSince1970: 1_000_000_000)
        try fm.setAttributes([.modificationDate: old], ofItemAtPath: blog.appendingPathComponent("posts/one.md").path)
        let before = tree(blog)

        let r = Importer.run([blog, blog.appendingPathComponent("posts/one.md"), dir.appendingPathComponent("loose.md"), dir.appendingPathComponent("photo.png")], into: library)
        XCTAssertEqual(r.summary, "Added 4 pages and 5 files, 1 linked file missing, 1 other file left out"); XCTAssertEqual(r.failed, 0)
        XCTAssertEqual(tree(library), ["Blog.old/notes.txt", "Blog.old/pics/in.png", "Blog.old/posts/images/photo 2.png",
            "Blog.old/posts/images/photo.png", "Blog.old/posts/one.md", "Blog.old/posts/two.md", "Blog.old/unused.png", "images/my shot.png", "loose 2.md", "loose.md"])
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
        XCTAssertEqual(Importer.run([blog], into: library).pages, 3); XCTAssertTrue(fm.fileExists(atPath: library.appendingPathComponent("Blog.old 2/posts/one.md").path))
        XCTAssertEqual(Importer.run([library.appendingPathComponent("loose.md"), library], into: library).summary, "Already in your library")
        XCTAssertEqual(Importer.run([dir.appendingPathComponent("photo.png")], into: library).summary, "No pages there")
        let count = tree(library).filter { $0.hasSuffix(".md") }.count
        XCTAssertEqual(Importer.run([dir], into: library).pages, 4, "the library inside a dropped folder is left out")
        XCTAssertEqual(tree(library).filter { $0.hasSuffix(".md") }.count, count + 3)
    }

    private func make(_ files: [String: String]) throws {
        for (path, text) in files {
            let f = dir.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: f.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: f)
        }
    }

    private func zip(_ folder: String, _ name: String, keepParent: Bool = false) throws -> URL {
        let out = dir.appendingPathComponent(name), p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        p.arguments = ["-c", "-k"] + (keepParent ? ["--keepParent"] : []) + [dir.appendingPathComponent(folder).path, out.path]
        try p.run(); p.waitUntilExit()
        return out
    }

    func testAttachmentsTextAndMDX() throws {
        try make(["Library/x": "", "in/a.md": "[p](docs/p.pdf) [q](../out/q.pdf#page=2) [gone](gone.pdf) [code](run.py) [b](b.mdx#top) [m](mailto:a@b.co)", "in/docs/p.pdf": "p", "out/q.pdf": "q",
                  "in/run.py": "", "in/b.mdx": "import A from './a'\nimport {\n  B } from 'b'\n\n# Hi\n\n<A x={1}>\n\nThe words.", "extra.pdf": "e"])
        try Data([0x63, 0x61, 0x66, 0xE9]).write(to: dir.appendingPathComponent("in/latin.txt"))
        let library = dir.appendingPathComponent("Library")
        let r = Importer.run([dir.appendingPathComponent("in"), dir.appendingPathComponent("extra.pdf")], into: library)
        XCTAssertEqual(r.summary, "Added 3 pages and 3 files, 1 linked file missing, 1 other file left out")
        XCTAssertEqual(tree(library), ["files/extra.pdf", "in/a.md", "in/b.mdx", "in/docs/p.pdf", "in/files/q.pdf", "in/latin.txt", "x"])
        XCTAssertEqual(try read("Library/in/a.md"), "[p](docs/p.pdf) [q](files/q.pdf#page=2) [gone](gone.pdf) [code](run.py) [b](b.mdx#top) [m](mailto:a@b.co)")
        XCTAssertEqual(try Data(contentsOf: library.appendingPathComponent("in/latin.txt")).count, 4, "copied byte for byte")
        let shelf = Shelf.scan(library)
        XCTAssertEqual(Set(shelf.map(\.title)), ["a", "Hi", "latin"])
        XCTAssertEqual(shelf.first { $0.title == "Hi" }?.excerpt, "The words.")
        XCTAssertEqual(shelf.first { $0.title == "latin" }?.text, "café")
    }

    func testNotion() throws {
        let a = String(repeating: "a", count: 32), b = String(repeating: "b", count: 32), c = String(repeating: "c", count: 32), d = String(repeating: "d", count: 32)
        try make(["Library/x": "", "n/Trip \(a).md": """
            # Trip

            <aside>
            💡

            Pack light

            - socks
            </aside>

            ![Untitled](Trip%20\(a)/Untitled.png)

            ![The tram](Trip%20\(a)/tram.png)

            The tram

            [Day](Trip%20\(a)/Day%20\(b).md) [Other](https://www.notion.so/team/Day-\(c)?pvs=4) [away](https://www.notion.so/X-\(d))

            <details>
            <summary>More</summary>

            hidden

            </details>
            """, "n/Trip \(a)/Day \(b).md": "[up](../Trip%20\(a).md)", "n/Trip \(a)/Day \(c).md": "two", "n/Trip \(a)/Untitled.png": "u", "n/Trip \(a)/tram.png": "t",
            "n/Trip \(a)/Costs \(d)_all.csv": "x"])
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("outer"), withIntermediateDirectories: true)
        _ = try zip("n", "outer/ExportBlock-1234-Part-1.zip")
        let export = try zip("outer", "0a1b2c3d-1111-2222-3333-444455556666_ExportBlock-1234.zip")
        let library = dir.appendingPathComponent("Library")
        XCTAssertEqual(Importer.run([export], into: library).summary, "Added 3 pages and 3 files")
        let days = tree(library).filter { $0.contains("Day") }
        XCTAssertEqual(tree(library), ["Notion/Trip.md", "Notion/Trip/Costs_all.csv", "Notion/Trip/Day 2.md", "Notion/Trip/Day.md", "Notion/Trip/Untitled.png", "Notion/Trip/tram.png", "x"], "\(days)")
        let first = try read("Library/Notion/Trip/Day.md") == "two" ? ("Day%202.md", "Day.md") : ("Day.md", "Day%202.md")
        XCTAssertEqual(try read("Library/Notion/Trip.md"), """
            # Trip

            > 💡 Pack light
            >
            > - socks

            ![](Trip/Untitled.png)

            ![The tram](Trip/tram.png)

            [Day](Trip/\(first.0)) [Other](Trip/\(first.1)) [away](https://www.notion.so/X-\(d))

            **More**

            hidden

            """)
        XCTAssertEqual(try read("Library/Notion/Trip/" + first.0.removingPercentEncoding!), "[up](../Trip.md)")
    }

    func testObsidian() throws {
        try make(["Library/x": "", "v/.obsidian/app.json": "{}", "v/att/pic one.png": "1", "v/att/doc.pdf": "d", "v/deep/Other Note.md": "o", "v/Note.md": """
            ---
            up: "[[Other Note]]"
            ---
            [[Other Note]] [[other note#A Heading|there]] [[Other Note#A Heading]] [[#Mine]] [[Nowhere]] ==lit== `[[Other Note]]` ^abc-1
            ![[pic one.png|300]] ![[pic one.png|A view|300x20]] ![[doc.pdf]] ![[gone.png]] ![old|200](pic%20one.png)

            > [!warning]- Mind the gap
            > [!note]
            > body %%secret%%

            | a | b |
            |---|---|
            | [[Other Note\\|x]] | 1 |

            ```
            [[Other Note]] ==x==
            ```
            """])
        let library = dir.appendingPathComponent("Library")
        XCTAssertEqual(Importer.run([dir.appendingPathComponent("v")], into: library).summary, "Added 2 pages and 2 files, 1 linked file missing")
        XCTAssertEqual(try read("Library/v/Note.md"), """
            ---
            up: "[[Other Note]]"
            ---
            [Other Note](deep/Other%20Note.md) [there](deep/Other%20Note.md#a-heading) [Other Note > A Heading](deep/Other%20Note.md#a-heading) [Mine](#mine) Nowhere **lit** `[[Other Note]]`
            ![](att/pic%20one.png) ![A view](att/pic%20one.png) [doc.pdf](att/doc.pdf) ![](gone.png) ![old](att/pic%20one.png)

            > **Mind the gap**
            > **Note**
            > body <!--secret-->

            | a | b |
            |---|---|
            | [x](deep/Other%20Note.md) | 1 |

            ```
            [[Other Note]] ==x==
            ```
            """)
        // One note on its own still finds its pictures, but can't link to what stayed behind.
        try make(["v/deep/Solo.md": "![[pic one.png]] [[Note]]"])
        XCTAssertEqual(Importer.run([dir.appendingPathComponent("v/deep/Solo.md")], into: library).pages, 1)
        XCTAssertEqual(try read("Library/Solo.md"), "![](images/pic%20one.png) Note")
        // Outside a vault only links that lead somewhere change.
        try make(["w/a.md": "[[b]] [[zzz]] ==x==", "w/b.md": "b"])
        _ = Importer.run([dir.appendingPathComponent("w")], into: library)
        XCTAssertEqual(try read("Library/w/a.md"), "[b](b.md) [[zzz]] ==x==")
    }

    func testMedium() throws {
        try make(["Library/x": "", "m/README.html": "<html><body>hi</body></html>", "m/posts/2019-01-02_On-tools-abc123.html": """
            <!DOCTYPE html><html><head><title>On tools</title><style>p { a: "<b>" }</style></head><body><article class="h-entry"><header><h1 class="p-name">On tools</h1></header>
            <section data-field="subtitle" class="p-summary">Sub</section>
            <section data-field="body" class="e-content"><section name="a" class="section"><div class="section-divider"><hr class="section-divider"></div><div class="section-content"><div class="section-inner">
            <h3 name="1" class="graf graf--h3 graf--title">On tools</h3><h4 class="graf graf--h4 graf--subtitle">Sub</h4>
            <p class="graf graf--p">One <strong class="markup--strong">bold </strong><strong><em>both</em></strong> &amp; <a href="https://x.com/a_(b)" class="markup--anchor">a <em>link</em></a>, snake_case <code>a_b</code>.<br>Next&nbsp;line</p>
            <p class="graf graf--p">1. Not a list</p>
            <figure class="graf graf--figure"><img class="graf-image" src="https://cdn-images-1.medium.com/max/800/1*abc.png"><figcaption class="imageCaption">A <a href="https://y.com">view</a></figcaption></figure>
            <h3 class="graf graf--h3">Part</h3><h4 class="graf graf--h4">Smaller</h4><blockquote class="graf graf--blockquote">Quoted</blockquote>
            <ul class="postList"><li class="graf graf--li">a</li><li class="graf graf--li">b</li></ul><ol class="postList"><li>c</li><li>d</li></ol>
            <pre class="graf graf--pre">let a = 1 &lt; 2<br>  b</pre>
            <div class="graf graf--mixtapeEmbed"><a href="https://z.com"><strong>Zed</strong><br><em>About</em>z.com</a><a href="https://z.com" class="mixtapeImage"></a></div>
            <figure class="graf graf--figure graf--iframe"><script src="https://gist.github.com/me/1.js"></script></figure></div></div></section>
            <section name="b"><div class="section-divider"><hr class="section-divider"></div><div><p class="graf graf--p">End</p></div></section></section>
            <footer><p>By <a href="https://medium.com/@me" class="p-author h-card">Me</a> on <a href="https://medium.com/p/abc123"><time class="dt-published" datetime="2019-01-02T03:04:05.678Z">January 2, 2019</time></a>.</p></footer></article></body></html>
            """])
        let library = dir.appendingPathComponent("Library")
        XCTAssertEqual(Importer.run([try zip("m", "medium-export-99.zip")], into: library).summary, "Added 1 page, 1 other file left out")
        XCTAssertEqual(tree(library), ["Medium/posts/On tools.md", "x"])
        XCTAssertEqual(try read("Library/Medium/posts/On tools.md"), """
            # On tools

            *Sub*

            One **bold *both*** & [a *link*](https://x.com/a_%28b%29), snake\\_case `a_b`.\u{20}\u{20}
            Next line

            1\\. Not a list

            ![A view](https://cdn-images-1.medium.com/max/800/1*abc.png)

            ## Part

            ### Smaller

            > Quoted

            - a
            - b

            1. c
            2. d

            ```
            let a = 1 < 2
              b
            ```

            [Zed](https://z.com)

            [Embedded content](https://gist.github.com/me/1)

            ---

            End

            """)
        let date = try FileManager.default.attributesOfItem(atPath: library.appendingPathComponent("Medium/posts/On tools.md").path)[.modificationDate] as? Date
        XCTAssertEqual(date?.timeIntervalSince1970 ?? 0, 1_546_398_245.678, accuracy: 0.01)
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

    func testFuzzy() {
        func m(_ q: String, _ t: String, _ c: String? = nil) -> Fuzzy.Match? { Fuzzy(q).match(.init(t), context: c.map { .init($0) }) }
        XCTAssertEqual(m("lis", "Lisbon, in the off season")?.ranges, [NSRange(location: 0, length: 3)])
        XCTAssertEqual(m("season lisbon", "Lisbon, in the off season")?.ranges.count, 2, "any order")
        XCTAssertEqual(m("nfer", "Notes from the edit room")?.ranges.map(\.location), [0, 6, 15, 20], "initials")
        XCTAssertNotNil(m("lsbon", "Lisbon")); XCTAssertNotNil(m("lisbno", "Lisbon")); XCTAssertNotNil(m("quite", "On quiet tools")); XCTAssertNotNil(m("recieve", "What we receive"))
        XCTAssertNil(m("xyz", "Lisbon")); XCTAssertNil(m("lisbon paris", "Lisbon")); XCTAssertNil(m("oen", "Notes from the edit room")); XCTAssertNil(m("", "Lisbon"))
        XCTAssertNotNil(m("travel lisbon", "Lisbon", "Travel/2024")); XCTAssertNil(m("work lisbon", "Lisbon", "Travel"))
        XCTAssertEqual(m("cafe", "Le Café 👩‍👩‍👧 x")?.ranges, [NSRange(location: 3, length: 4)])
        XCTAssertEqual(m("x", "Le Café 👩‍👩‍👧 x")?.ranges, [NSRange(location: ("Le Café 👩‍👩‍👧 " as NSString).length, length: 1)])
        let order = ["Tools", "Tools for quiet", "On tools", "Footools", "The old open loose shed", "Tolos"].map { m("tools", $0)?.score ?? -1 }
        XCTAssertEqual(order, order.sorted(by: >)); XCTAssertGreaterThan(order[5], 0)

        let p = Fuzzy.passage("QUIET tools", in: "# Title\n\nSome words come before all the quiet tools we keep, and then some more.\nNext")!
        XCTAssertEqual((p.snippet as NSString).substring(with: p.mark), "quiet tools"); XCTAssertTrue(p.snippet.hasPrefix("…")); XCTAssertTrue(p.isPhrase); XCTAssertFalse(p.snippet.contains("Next"))
        XCTAssertEqual(Fuzzy.passage("tools before", in: "before the tools")?.isPhrase, false); XCTAssertNil(Fuzzy.passage("tools zz", in: "before the tools"))
        XCTAssertEqual(Fuzzy.passage("end", in: "the end")?.snippet, "the end"); XCTAssertEqual(Fuzzy.passage("title", in: "## Title")?.snippet, "Title")
        XCTAssertEqual(Fuzzy.passage("work", in: "the *whole* **work**, `now`")?.snippet, "the whole work, now")
    }

    func testFuzzySpeed() {
        let titles = (0..<5000).map { Fuzzy.Text("Notes from the edit room number \($0)") }, start = Date()
        for q in ["n", "notes", "nfter", "rooom 42"] { let f = Fuzzy(q); _ = titles.compactMap { f.match($0) } }
        XCTAssertLessThan(Date().timeIntervalSince(start), 4, "debug builds are many times slower than the app")
        print("FUZZY", Date().timeIntervalSince(start) / 4)
    }

    func testUnwrap() {
        XCTAssertEqual(Markdown("one\ntwo\n\n- a\n  b\n- c\n\n```\nx\ny\n```\n").unwrapped, "one two\n\n- a b\n- c\n\n```\nx\ny\n```\n")
    }
}

private extension URL {
    var hasDirectoryPathOnDisk: Bool { (try? resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true }
}
