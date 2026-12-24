# Page

A small, quiet Markdown reader and editor for the Mac. Native AppKit, no web view, no dependencies.

There is no toolbar and no sidebar: just the page. Text is formatted as you write, and Markdown symbols appear only on the line you're editing.

## Build

Needs Xcode 15 or later, and macOS 14 or later.

```sh
./build.sh run      # build and open build/Page.app
./build.sh install  # copy it to /Applications
swift test
```

## Keys

| Key | Does |
|---|---|
| Esc or ⇧⌘O | Back to the library |
| ⌥⌘↓ ⌥⌘↑ | Next and previous page |
| ⌘K | Search everything, from anywhere |
| ⇧⌘R | Reading mode (then J, K, Space, G; Tab and Return for links) |
| ⌥⌘↩ | Follow the link the cursor is in |
| ⌘F | Find; ↑ and ↓ step through matches |
| ⌘B ⌘I ⌘E ⌘L | Bold, italic, code, link |
| ⌘1 ⌘2 ⌘3 ⌘0 | Title, heading, subheading, body |
| ⇧⌘8 ⇧⌘7 ⇧⌘9 ⌘' | Bullets, numbers, tasks, quote |
| ⌘↩ | Tick a task |
| ⇧⌘I | Insert image |
| ⌥⌘I | Import files, folders or exports |
| ⌥⌘P | Pin or unpin a page |
| ⇧⌘E | Export |
| ⇧⌘L | Relink images |
| ⌘+ ⌘− | Text size |

The first line of a blank page becomes its title. Return starts a new paragraph; ⇧Return breaks the line. Tab indents lists, and moves from the title to the text. ⌘-click follows a link; in reading mode a plain click does.

Esc closes whatever is open first, such as a menu, then the page. Next and previous follow the order of the library, within the folder you were looking at, and the page keeps its window.

## Search

⌘K opens the same search over the library or any page. It finds pages by title or folder, the open page's headings, every command that applies, and then text inside pages. Return on a passage opens the page with those words selected. ↑ ↓ or Tab move, and Escape or ⌘K closes it.

Matching is loose: part of a word, words in any order, initials (`nfer` for “Notes from the edit room”), and small typos all work for names. Text inside pages has to be spelled as written. The last row starts a new page with what you typed.

## Links, footnotes and contents

- **Headings:** `[words](#a-heading)` jumps to a heading, and `other.md#a-heading` to one in another page. Names work as on GitHub, so a second “Notes” is `#notes-1`. Type `#` where the link goes, after ⌘L or in the link menu, to pick from the page's headings.
- **Footnotes:** write `[^1]` in the text and `[^1]: The note` on its own line. The mark shows as a small number that leads to the note, and the note's number leads back.
- **Contents:** `/contents` on an empty line lists the headings as ordinary links. It doesn't update itself: delete it and add it again after changing headings.

## Menus

- **Words:** select with the mouse for bold, italic, code, link, heading and quote. Selecting from the keyboard shows nothing.
- **Empty line:** type `/` for an image, heading, list, tasks, quote, code block, divider or contents. Keep typing to filter.
- **Image:** click one to edit its caption, set its URL, replace it or remove it. Return edits the caption, ⌫ removes the image.

## Library

The home page is a feed of every Markdown, MDX and text file in a folder you choose, newest first. They stay ordinary files. Type to filter by title, as loosely as ⌘K does, and by text; ↑ and ↓ to move, Return to open. A page you start is saved to the folder you're looking at when you go back to the library, named after its title or first line. When searching, the last row starts a new page named after what you typed, and ⌘↩ does the same from anywhere in the list.

**Folders:** if the library has subfolders, their names sit above the feed. Click one, or press ← and → while the search field is empty. Search then stays inside that folder, and Escape goes back to everything.

**Pins:** hover over a page and click *Pin*, or press ⌥⌘P there or in an open page, to keep it at the top. Pins are remembered by the app, not written to the file. One is lost if you rename or move the file outside Page.

**Importing:** drop any mix of files, folders and `.zip` exports on the library, or press ⌥⌘I. They are copied in, and the originals stay as they are. Folders keep their shape and pages keep their dates. Nothing is replaced: a name that's taken becomes “Name 2”.

- Images, PDFs, office documents, audio, video and archives come along with a folder, whether or not a page uses them. Anything else, such as code, is left out and counted in the message.
- Files a page uses from outside its folder go to `images/` or `files/` beside it, with the link updated.
- **Notion** (Markdown & CSV): ids are dropped from names, links between pages lead to the local copies, callouts become quotes and toggles are opened up. Databases stay as `.csv` files.
- **Obsidian:** wiki links and embeds become ordinary links and images, callouts become quotes, highlights become bold, and block ids are dropped. A link to a page that isn't there becomes plain words. An embedded note becomes a link to it. Outside a vault, only wiki links that lead to an imported file change.
- **Medium:** each post in the HTML export becomes a page with its original date. Images stay hosted by Medium.

## Images

Remote and local images both show in place, and the alt text becomes the caption.

- Paste an image URL, drop or paste a file, or paste a screenshot.
- Screenshots are saved to `images/` beside the article. Before the first save they wait in `~/Library/Application Support/Page/Drafts`, then move over with it.

**Exporting** lists every local image. Leave a field blank to copy the image into `images/` with a relative link, or give it a hosted URL. You can set one folder URL for all of them, or paste a whole list of URLs, which are matched by file name and then by order. If every image is hosted you get a single `.md` file.

**Relink Images** does the same to the open article, for when you upload the images later.

## Limits

- Tables show as monospaced Markdown source, not as a grid.
- Files hard-wrapped at a fixed column show those line breaks. *Join Wrapped Lines* in ⌘K fixes the file.
- A footnote is one paragraph.
- Components and imports in `.mdx` files show as their source.
- Animated GIFs show their first frame.

## Code

`Sources/PageCore` is the Markdown scanner, image paths, import and export, with no UI. `Sources/Page` is the app; `Commands.swift` is the single list behind both the menus and ⌘K.

## License

[MIT](LICENSE)
