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
| ⇧⌘O | Library |
| ⌘K | Search pages, headings and every command |
| ⇧⌘R | Reading mode (then J, K, Space, G) |
| ⌘F | Find; ↑ and ↓ step through matches |
| ⌘B ⌘I ⌘E ⌘L | Bold, italic, code, link |
| ⌘1 ⌘2 ⌘3 ⌘0 | Title, heading, subheading, body |
| ⇧⌘8 ⇧⌘7 ⇧⌘9 ⌘' | Bullets, numbers, tasks, quote |
| ⌘↩ | Tick a task |
| ⇧⌘I | Insert image |
| ⌥⌘I | Import files or folders |
| ⇧⌘E | Export |
| ⇧⌘L | Relink images |
| ⌘+ ⌘− | Text size |

The first line of a blank page becomes its title. Return starts a new paragraph; ⇧Return breaks the line. Tab indents lists, and moves from the title to the text. ⌘-click follows a link; in reading mode a plain click does.

## Links, footnotes and contents

- **Headings:** `[words](#a-heading)` jumps to a heading, and `other.md#a-heading` to one in another page. Names work as on GitHub, so a second “Notes” is `#notes-1`. Type `#` where the link goes, after ⌘L or in the link menu, to pick from the page's headings.
- **Footnotes:** write `[^1]` in the text and `[^1]: The note` on its own line. The mark shows as a small number that leads to the note, and the note's number leads back.
- **Contents:** `/contents` on an empty line lists the headings as ordinary links. It doesn't update itself: delete it and add it again after changing headings.

## Menus

- **Words:** select with the mouse for bold, italic, code, link, heading and quote. Selecting from the keyboard shows nothing.
- **Empty line:** type `/` for an image, heading, list, tasks, quote, code block, divider or contents. Keep typing to filter.
- **Image:** click one to edit its caption, set its URL, replace it or remove it. Return edits the caption, ⌫ removes the image.

## Library

The home page is a feed of every Markdown file in a folder you choose, newest first. They stay ordinary files. Type to search titles and text, ↑ and ↓ to move, Return to open. A page you start is saved to that folder when you go back to the library, named after its title or first line. When searching, the last row starts a new page named after what you typed, and ⌘↩ does the same from anywhere in the list.

**Importing:** drop any mix of Markdown files and folders on the library, or press ⌥⌘I. They are copied in with the images they use, and the originals stay as they are. Folders keep their shape and pages keep their dates. Nothing is replaced: a name that's taken becomes “Name 2”. Images from outside a dropped folder go to `images/` beside the page, with the link updated. Other attachments, such as PDFs, are left behind.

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
- Animated GIFs show their first frame.

## Code

`Sources/PageCore` is the Markdown scanner, image paths and export, with no UI. `Sources/Page` is the app; `Commands.swift` is the single list behind both the menus and ⌘K.
