import AppKit
import Testing
@testable import Sidebar

/// Build 29 crashed dragging several tabs (2026-11-05): for a multi-row drag
/// `beginDraggingSession` converts each item's frame on a dispatch worker,
/// and the walk up to the window reads `isFlipped` on every ancestor through
/// its Objective-C getter. A main-actor override traps there (Swift 6's
/// dynamic isolation check). The sidebar's views answer it from any thread.
@Suite("Geometry read off the main thread")
@MainActor
struct OffMainGeometryTests {
    @Test("isFlipped through the Objective-C getter on a worker thread")
    func flippedOffMain() async {
        let views: [NSView] = [SidebarBodyView(), ListContainerView(), SidebarOutlineView(frame: .zero)]
        let answers = await Task.detached {
            views.map { ($0.value(forKey: "flipped") as? Bool) ?? false }
        }.value
        #expect(answers == [true, true, true])
    }
}
