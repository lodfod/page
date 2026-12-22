import AppKit
import XCTest
@testable import Page

/// The test process has no Info.plist, so it needs telling what the app's says about documents.
final class TestDocumentController: NSDocumentController {
    static func install() { _ = NSApplication.shared; _ = once }
    private static let once = TestDocumentController()
    override var defaultType: String? { "net.daringfireball.markdown" }
    override var documentClassNames: [String] { ["PageDocument"] }
    override func documentClass(forType typeName: String) -> AnyClass? { Document.self }
    override func typeForContents(of url: URL) throws -> String { "net.daringfireball.markdown" }
    override func noteNewRecentDocumentURL(_ url: URL) {}
    override func presentError(_ error: Error) -> Bool { print("PRESENTED:", error); XCTFail("\(error)"); return false }
}

/// Files held over a window.
final class Drag: NSObject, NSDraggingInfo {
    let draggingPasteboard = NSPasteboard(name: .init(UUID().uuidString))
    init(_ files: [URL]) { draggingPasteboard.clearContents(); draggingPasteboard.writeObjects(files as [NSURL]) }
    deinit { draggingPasteboard.releaseGlobally() }
    var draggingDestinationWindow: NSWindow? { nil }
    var draggingSourceOperationMask: NSDragOperation { .every }
    var draggingLocation: NSPoint { .zero }
    var draggedImageLocation: NSPoint { .zero }
    var draggedImage: NSImage? { nil }
    var draggingSource: Any? { nil }
    var draggingSequenceNumber: Int { 1 }
    var draggingFormation: NSDraggingFormation = .default
    var animatesToDestination = false
    var numberOfValidItemsForDrop = 1
    var springLoadingHighlight: NSSpringLoadingHighlight { .none }
    func slideDraggedImage(to screenPoint: NSPoint) {}
    func enumerateDraggingItems(options: NSDraggingItemEnumerationOptions, for view: NSView?, classes: [AnyClass], searchOptions: [NSPasteboard.ReadingOptionKey: Any], using block: @escaping (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void) {}
    func resetSpringLoading() {}
}
