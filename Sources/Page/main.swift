import AppKit

let app = NSApplication.shared
_ = DocumentController()        // the first one made becomes the shared one
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
