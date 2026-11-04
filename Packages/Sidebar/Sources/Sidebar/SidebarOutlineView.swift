import AppKit
import Design

/// Mouse and key routing the outline hands to the controller.
protocol SidebarOutlineEvents: AnyObject {
    func outlineMiddleClicked(row: Int)
    /// Keyboard focus keys (spec §I.13); `false` passes the event on.
    func outlineKeyDown(_ event: NSEvent) -> Bool
    func outlineMenu(forRow row: Int) -> NSMenu?
    func outlineHoverChanged(row: Int?)
    /// Double-click below the rows: a new tab (spec §F).
    func outlineEmptyAreaDoubleClicked()
    /// A drag left the outline (hide the insertion line).
    func outlineDragExited()
    /// A drag of rows moved to `screenPoint` (B-96: past the drag-out distance the image stops sliding back).
    func outlineDragMoved(_ session: NSDraggingSession, to screenPoint: NSPoint)
    /// The outline became or stopped being first responder (focus ring).
    /// `byKeyboard`: Tab or ⇧Tab brought the focus (5.3a: the ring shows on the selected row).
    func outlineFocusChanged(_ focused: Bool, byKeyboard: Bool)
    /// The row the keyboard focus ring is on (VoiceOver follows it, 5.3a).
    var outlineFocusedRow: Int? { get }
}

/// The sidebar tree: a view-based outline with no AppKit selection drawing
/// (the selected entry is marked by `SelectionPillView`), no disclosure
/// triangles (rows draw their own) and no indentation (rows indent
/// themselves). The empty area below the rows moves the window, as the
/// sidebar background does.
final class SidebarOutlineView: NSOutlineView {
    weak var events: SidebarOutlineEvents?
    let pill = SelectionPillView()
    private var hoverTracking: NSTrackingArea?
    private(set) var hoveredRow: Int? {
        didSet { if hoveredRow != oldValue { events?.outlineHoverChanged(row: hoveredRow) } }
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("main"))
        column.resizingMask = .autoresizingMask
        addTableColumn(column)
        outlineTableColumn = column
        headerView = nil
        style = .plain
        selectionHighlightStyle = .none
        backgroundColor = .clear
        intercellSpacing = .zero
        indentationPerLevel = 0
        indentationMarkerFollowsCell = false
        autoresizesOutlineColumn = false
        columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        allowsEmptySelection = true
        // AppKit's selection mirrors the ⌘/⇧-click multi-selection, so a drag
        // of a selected row carries the whole group (spec §A.9).
        allowsMultipleSelection = true
        draggingDestinationFeedbackStyle = .none
        setDraggingSourceOperationMask([.move, .copy], forLocal: true)
        // Outside Room nothing (4.8a): a drop there is the drag out to a new window (spec §A.9);
        // with ⌥ held the row's URL and title (B-97, `draggingSession(_:sourceOperationMaskFor:)`).
        setDraggingSourceOperationMask([], forLocal: false)
        allowsTypeSelect = false
        focusRingType = .none
        floatsGroupRows = false
        setAccessibilityIdentifier("sidebar-outline")
        setAccessibilityLabel("Tabs")
        addSubview(pill, positioned: .below, relativeTo: nil)
        addSubview(dropIndicator)
    }

    /// The 2 pt accent insertion line while a drag is over the outline (spec §A.9).
    let dropIndicator = DropIndicatorView()

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    /// B-108: a sidebar resize changes every row's width; the pill (a view
    /// of its own, placed per selection) follows at once.
    override func setFrameSize(_ newSize: NSSize) {
        let oldWidth = frame.width
        super.setFrameSize(newSize)
        guard newSize.width != oldWidth, !pill.isHidden else { return }
        let rows = SidebarRowView.pillRect(in: NSRect(x: 0, y: 0, width: newSize.width, height: 1))
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        pill.layer?.removeAllAnimations()
        pill.frame.origin.x = rows.minX
        pill.frame.size.width = rows.width
        CATransaction.commit()
    }

    // MARK: Dragging source (B-96, B-97)

    /// Inside Room AppKit's masks (move, ⌥ copy); outside, the URL only while ⌥ is held (`DragOutRule`).
    override func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        guard context == .outsideApplication else { return super.draggingSession(session, sourceOperationMaskFor: context) }
        return DragOutRule.outsideOperations(option: NSEvent.modifierFlags.contains(.option))
    }

    /// NSOutlineView keeps this to itself (its data source hears only begin and end): B-96 needs the moves.
    /// NSTableView does not implement it on macOS 27: calling super raised `unrecognized selector`,
    /// which AppKit swallows by ending the drag at its first move (B-160, every row drag in build 26).
    override func draggingSession(_ session: NSDraggingSession, movedTo screenPoint: NSPoint) {
        if Self.superMovesDrag { super.draggingSession(session, movedTo: screenPoint) }
        events?.outlineDragMoved(session, to: screenPoint)
    }

    static let superMovesDrag = NSOutlineView.instancesRespond(to: #selector(NSDraggingSource.draggingSession(_:movedTo:)))

    // Rows draw their own disclosure (folder icon, space-title chevron).
    override func frameOfOutlineCell(atRow row: Int) -> NSRect { .zero }

    override var mouseDownCanMoveWindow: Bool { false }

    /// A click while one of the window's own popovers has the keyboard (the folder preview's search
    /// field) acts at once: AppKit otherwise spends it making the window key again (5.11, the user on
    /// build 25: the first click on a folder only dismissed its preview). A window of the app that is
    /// not this one's (Settings) or another app keeps AppKit's first click.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        window?.isMainWindow == true || super.acceptsFirstMouse(for: event)
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if row(at: point) < 0 {
            if event.clickCount == 2 {
                events?.outlineEmptyAreaDoubleClicked()
            } else {
                window?.performDrag(with: event)
            }
            return
        }
        super.mouseDown(with: event)
    }

    override func otherMouseUp(with event: NSEvent) {
        let row = row(at: convert(event.locationInWindow, from: nil))
        if event.buttonNumber == 2, row >= 0 {
            events?.outlineMiddleClicked(row: row)
        } else {
            super.otherMouseUp(with: event)
        }
    }

    override func keyDown(with event: NSEvent) {
        if events?.outlineKeyDown(event) == true { return }
        super.keyDown(with: event)
    }

    override func becomeFirstResponder() -> Bool {
        let became = super.becomeFirstResponder()
        if became { events?.outlineFocusChanged(true, byKeyboard: window.map { $0.keyViewSelectionDirection != .directSelection } ?? false) }
        return became
    }

    override func resignFirstResponder() -> Bool {
        let resigned = super.resignFirstResponder()
        if resigned { events?.outlineFocusChanged(false, byKeyboard: false) }
        return resigned
    }

    // The focus ring follows the window's key state.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        NotificationCenter.default.removeObserver(self, name: NSWindow.didBecomeKeyNotification, object: nil)
        NotificationCenter.default.removeObserver(self, name: NSWindow.didResignKeyNotification, object: nil)
        guard let window else { return }
        for name in [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification] {
            NotificationCenter.default.addObserver(self, selector: #selector(keyStateChanged), name: name, object: window)
        }
    }

    /// The keyboard's row is Room's focus ring, not AppKit's selection (that mirrors the multi-selection):
    /// VoiceOver reads the focused row's cell.
    nonisolated override var accessibilityFocusedUIElement: Any? {
        // AppKit asks on the main thread (accessibility requests are served there).
        nonisolated(unsafe) var cell: NSView?
        MainActor.assumeIsolated { cell = focusedRowCell }
        return cell ?? super.accessibilityFocusedUIElement
    }

    private var focusedRowCell: NSView? {
        guard window?.firstResponder === self, let row = events?.outlineFocusedRow, row >= 0, row < numberOfRows else { return nil }
        return view(atColumn: 0, row: row, makeIfNecessary: false)
    }

    @objc private func keyStateChanged() { events?.outlineFocusChanged(window?.firstResponder === self, byKeyboard: false) }

    override func draggingExited(_ sender: (any NSDraggingInfo)?) {
        super.draggingExited(sender)
        events?.outlineDragExited()
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let row = row(at: convert(event.locationInWindow, from: nil))
        return row >= 0 ? events?.outlineMenu(forRow: row) : nil
    }

    // MARK: Hover (one tracking area for the whole outline)

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverTracking { removeTrackingArea(hoverTracking) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        hoverTracking = area
    }

    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        updateHover(event)
    }

    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        updateHover(event)
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        hoveredRow = nil
    }

    /// Where the pointer is, in the outline's coordinates (tests replace it).
    lazy var pointerLocation: () -> NSPoint? = { [weak self] in
        guard let self, let window else { return nil }
        return convert(window.mouseLocationOutsideOfEventStream, from: nil)
    }

    /// Re-evaluates hover after rows moved under a still pointer. B-109:
    /// the row index under the pointer often stays the same (a closed row's
    /// neighbour slides into its place), so the controller hears the row
    /// every time and compares the node, and the cell hears the pointer for
    /// its buttons.
    func refreshHover() {
        guard let point = pointerLocation() else { return }
        let row = visibleRect.contains(point) ? row(at: point) : -1
        hoveredRow = row >= 0 ? row : nil
        events?.outlineHoverChanged(row: hoveredRow)
        if row >= 0, let cell = view(atColumn: 0, row: row, makeIfNecessary: false) as? EntryCellView {
            cell.pointerMoved(to: cell.convert(point, from: self))
        }
    }

    /// The one tracking area also tells the hovered row's cell whether the
    /// pointer is on its icon (a tracking area per cell cost every scrolled-in row).
    private func updateHover(_ event: NSEvent) {
        let row = row(at: convert(event.locationInWindow, from: nil))
        hoveredRow = row >= 0 ? row : nil
        if row >= 0, let cell = view(atColumn: 0, row: row, makeIfNecessary: false) as? EntryCellView {
            cell.pointerMoved(to: cell.convert(event.locationInWindow, from: nil))
        }
    }
}

/// Row background: the 6% hover fill (spec §I.4), inset like the pill; the
/// multi-selection tint (§A.9); the drop-onto highlight (§A.6); the
/// keyboard focus ring (§I.13).
final class SidebarRowView: NSTableRowView {
    static let identifier = NSUserInterfaceItemIdentifier("sidebar-row")

    var isHovered = false { didSet { if isHovered != oldValue { needsDisplay = true } } }
    /// Rows that never show a hover fill (space title, separator).
    var showsHover = true
    /// The selected entry's row: the pill is drawn instead.
    var isSelectedEntry = false { didSet { if isSelectedEntry != oldValue { needsDisplay = true } } }
    /// In the ⌘/⇧-click multi-selection.
    var isMultiSelected = false { didSet { if isMultiSelected != oldValue { needsDisplay = true } } }
    /// A drag will drop onto this row (into the folder, or a new folder with it).
    var isDropTarget = false { didSet { if isDropTarget != oldValue { needsDisplay = true } } }
    var showsFocusRing = false { didSet { if showsFocusRing != oldValue { needsDisplay = true } } }

    nonisolated override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    override func drawBackground(in dirtyRect: NSRect) {
        let shape = NSBezierPath(roundedRect: Self.pillRect(in: bounds), xRadius: SidebarMetrics.pillCornerRadius, yRadius: SidebarMetrics.pillCornerRadius)
        if isDropTarget {
            Palette.sidebarMultiSelection.setFill()
            shape.fill()
        } else if isMultiSelected && !isSelectedEntry {
            Palette.sidebarMultiSelection.setFill()
            shape.fill()
        } else if isHovered, showsHover, !isSelectedEntry {
            Palette.sidebarHover.setFill()
            shape.fill()
        }
        if isDropTarget || showsFocusRing {
            let ring = NSBezierPath(roundedRect: Self.pillRect(in: bounds).insetBy(dx: 1, dy: 1),
                                    xRadius: SidebarMetrics.pillCornerRadius - 1, yRadius: SidebarMetrics.pillCornerRadius - 1)
            ring.lineWidth = SidebarMetrics.insertionLineWidth
            Palette.accent.setStroke()
            ring.stroke()
        }
    }

    override func drawSelection(in dirtyRect: NSRect) {}

    /// The pill / hover shape inside a row's bounds.
    static func pillRect(in bounds: NSRect) -> NSRect {
        bounds.insetBy(dx: SidebarMetrics.rowHorizontalInset, dy: SidebarMetrics.pillVerticalInset)
    }
}

/// The insertion line (spec §A.9): 2 pt, accent, rounded, indented to the
/// depth the drop lands at.
final class DropIndicatorView: NSView {
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        isHidden = true
        setAccessibilityElement(false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override var wantsUpdateLayer: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func updateLayer() {
        layer?.backgroundColor = Palette.accent.cgColor
        layer?.cornerRadius = SidebarMetrics.insertionLineWidth / 2
    }

    /// Shows the line at `y` (outline coordinates) from `x` to `maxX`; `nil` hides it.
    func show(y: CGFloat?, x: CGFloat, maxX: CGFloat) {
        guard let y else {
            isHidden = true
            return
        }
        let width = SidebarMetrics.insertionLineWidth
        frame = NSRect(x: x, y: y - width / 2, width: max(0, maxX - x), height: width)
        isHidden = false
    }
}

/// The selected entry's "slightly elevated" pill (Dia), one view under the
/// rows. A new selection switches the fill at once, with no movement (the
/// Room Browser design, 2026-10-07, replaced spec §I.1's slide); while the
/// selection stays, the pill follows its row as rows insert or leave.
final class SelectionPillView: NSView {
    /// The entry the pill marks.
    private(set) var entryID: UUID?
    /// Liquid Glass (5.10, the Room Browser design): the glass's own edge and depth replace
    /// B-112's drawn shadow; the row's cell adds its favicon's glow over it.
    private let glass = GlassPillView()

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        isHidden = true
        glass.frame = bounds
        glass.autoresizingMask = [.width, .height]
        addSubview(glass)
        setAccessibilityElement(false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// Marks `entry`'s row at `target` (`nil` hides the pill). Only the same
    /// entry's row moving animates, alongside the rows' own `Motion.standard`.
    func move(to target: NSRect?, entry: UUID?, animated: Bool) {
        let sameEntry = entry != nil && entry == entryID
        entryID = target == nil ? nil : entry
        guard let target else {
            isHidden = true
            return
        }
        let wasHidden = isHidden
        isHidden = false
        guard let layer, animated, sameEntry, !wasHidden, frame != target, SidebarMotion.pillFollow.animates else {
            layer?.removeAllAnimations()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            frame = target
            CATransaction.commit()
            return
        }
        let from = layer.presentation() ?? layer
        let fromPosition = from.position
        let fromBounds = from.bounds
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        frame = target
        CATransaction.commit()
        let moves: [(String, NSValue, NSValue)] = [
            ("position", NSValue(point: fromPosition), NSValue(point: layer.position)),
            ("bounds", NSValue(rect: fromBounds), NSValue(rect: layer.bounds)),
        ]
        for (key, fromValue, toValue) in moves {
            let animation = CABasicAnimation(keyPath: key)
            animation.fromValue = fromValue
            animation.toValue = toValue
            animation.duration = Motion.standard
            animation.timingFunction = CAMediaTimingFunction(name: .easeOut)
            layer.add(animation, forKey: key)
        }
    }
}
