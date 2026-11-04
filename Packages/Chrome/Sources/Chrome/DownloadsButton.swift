import AppKit
import Design

/// The footer's downloads button (spec §F): a down-arrow; while something
/// downloads, a progress ring around it (spinning when a size is unknown);
/// on completion it bounces and shows a count badge until the popover opens.
public final class DownloadsButton: PressableView {
    public var onClick: (() -> Void)?
    /// Right-click: the button's menu (Open Library, Show Downloads Folder).
    public var menuProvider: (() -> NSMenu?)?

    /// AppKit's glass button, as the footer's New and the top bar's (5.13: a glass circle under the
    /// chrome's own rounded-square hover fill read as two controls); its hover and press are AppKit's.
    private let glass = HoverButton()
    /// The ring and the badge, above the glass and never hit.
    private let ornament = PassThroughView()
    private let track = CAShapeLayer()
    private let ring = CAShapeLayer()
    private let badge = NSTextField(labelWithString: "")
    private let badgeBackground = CALayer()
    /// The glass button's (disabled: AppKit draws the hover); kept for the motion and matrix spikes.
    public var feedback: ControlFeedback { glass.feedback }

    public override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        glass.makeGlass()
        glass.image = Symbol.downloadsButton.image(.control, accessibilityDescription: "Downloads")
        glass.target = self
        glass.action = #selector(glassClicked)
        // This view is the key view and the accessibility element; the glass is only its look and its click.
        glass.refusesFirstResponder = true
        glass.setAccessibilityElement(false)
        glass.cell?.setAccessibilityElement(false)
        addSubview(glass)
        ornament.wantsLayer = true
        addSubview(ornament)
        for shape in [track, ring] {
            shape.fillColor = nil
            shape.lineWidth = DownloadsMetrics.ringWidth
            shape.lineCap = .round
            shape.isHidden = true
            // Only explicit animations (5.1b: the motion harness found the implicit 0.25 s ones).
            shape.actions = CALayer.noImplicitActions.merging(["strokeEnd": NSNull()]) { $1 }
            ornament.layer?.addSublayer(shape)
        }
        ring.strokeEnd = 0
        badgeBackground.isHidden = true
        badgeBackground.actions = CALayer.noImplicitActions
        ornament.layer?.addSublayer(badgeBackground)
        badge.font = Typography.badge
        badge.textColor = .white
        badge.alignment = .center
        badge.isHidden = true
        ornament.addSubview(badge)
        toolTip = "Downloads (⇧⌘J)"
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel("Downloads")
        setAccessibilityHelp("⇧⌘J")
        setAccessibilityIdentifier("downloads")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    nonisolated public override var isFlipped: Bool { true }
    public override var mouseDownCanMoveWindow: Bool { false }
    public override var wantsUpdateLayer: Bool { true }
    /// The glass's rim and shadow reach past the square (as `makeGlass`).
    public override var clipsToBounds: Bool { get { false } set {} }

    // MARK: State

    /// 0…1 while downloading, `-1` while a size is unknown, `nil` when idle (`DownloadRules.progress`).
    public var progress: Double? {
        didSet {
            guard progress != oldValue else { return }
            updateRing(animated: oldValue != nil)
        }
    }

    /// Finished downloads not seen yet; 0 hides the badge.
    public var badgeCount = 0 {
        didSet {
            guard badgeCount != oldValue else { return }
            badge.stringValue = badgeCount > 99 ? "99+" : "\(badgeCount)"
            badge.isHidden = badgeCount == 0
            badgeBackground.isHidden = badgeCount == 0
            needsLayout = true
        }
    }

    /// The spring bounce on completion (spec §F: 0.5 s); a fade under Reduce Motion.
    public func bounce() {
        guard let layer else { return }
        switch ChromeMotion.downloadBounce.variant {
        case .full:
            // About the centre whatever the layer's anchor (AppKit's is the origin), as the press.
            let spring = Motion.toast.animation(keyPath: "transform")
            spring.fromValue = NSValue(caTransform3D: ControlFeedback.centredScale(DownloadsMetrics.bounceScale, in: layer))
            spring.toValue = NSValue(caTransform3D: CATransform3DIdentity)
            spring.initialVelocity = 8
            layer.add(spring, forKey: "bounce")
        case .crossfade:
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = DownloadsMetrics.bounceReducedAlpha
            fade.toValue = 1
            fade.duration = Motion.medium
            fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
            layer.add(fade, forKey: "bounce")
        case .instant:
            break
        }
    }

    /// The point downloads fly to, in `view`'s coordinates.
    public func target(in view: NSView) -> NSPoint {
        convert(NSPoint(x: bounds.midX, y: bounds.midY), to: view)
    }

    private func updateRing(animated: Bool) {
        let active = progress != nil
        track.isHidden = !active
        ring.isHidden = !active
        // The arrow shrinks into the ring while downloading.
        glass.image = (active ? Symbol.downloadInProgress : Symbol.downloadsButton)
            .image(active ? .downloadProgress : .control, accessibilityDescription: "Downloads")
        guard let progress else {
            ring.removeAnimation(forKey: "spin")
            return
        }
        CATransaction.begin()
        CATransaction.setDisableActions(!animated)
        if progress < 0 {
            ring.strokeEnd = 0.25
            if ring.animation(forKey: "spin") == nil, ChromeMotion.downloadSpinner.animates {
                let spin = CABasicAnimation(keyPath: "transform.rotation.z")
                spin.fromValue = 0
                spin.toValue = -2 * Double.pi
                spin.duration = 1
                spin.repeatCount = .infinity
                ring.add(spin, forKey: "spin")
            }
        } else {
            ring.removeAnimation(forKey: "spin")
            let from = ring.presentation()?.strokeEnd ?? ring.strokeEnd
            ring.strokeEnd = max(0.02, progress)
            if animated, ChromeMotion.downloadProgress.animates {
                let grow = CABasicAnimation(keyPath: "strokeEnd")
                grow.fromValue = from
                grow.toValue = ring.strokeEnd
                grow.duration = Motion.medium
                grow.timingFunction = CAMediaTimingFunction(name: .easeOut)
                ring.add(grow, forKey: "progress")
            }
        }
        CATransaction.commit()
        setAccessibilityValue(progress < 0 ? "Downloading" : "\(Int(progress * 100))%")
    }

    public override func updateLayer() {
        track.strokeColor = NSColor.tertiaryLabelColor.cgColor
        ring.strokeColor = NSColor.controlAccentColor.cgColor
        badgeBackground.backgroundColor = NSColor.controlAccentColor.cgColor
    }

    public override func layout() {
        super.layout()
        glass.frame = bounds
        ornament.frame = bounds
        let side = min(bounds.width, bounds.height) - 2 * DownloadsMetrics.ringInset
        let rect = CGRect(x: (bounds.width - side) / 2, y: (bounds.height - side) / 2, width: side, height: side)
        for shape in [track, ring] { shape.frame = bounds }
        // Starts at 12 o'clock and runs clockwise on screen, whichever way the layer's geometry is flipped.
        let flipped = ring.contentsAreFlipped()
        let path = CGMutablePath()
        path.addArc(center: CGPoint(x: rect.midX, y: rect.midY), radius: side / 2, startAngle: flipped ? -.pi / 2 : .pi / 2,
                    endAngle: flipped ? 1.5 * .pi : -1.5 * .pi, clockwise: !flipped)
        track.path = path
        ring.path = path
        let size = badge.cell?.cellSize ?? .zero
        let height = DownloadsMetrics.badgeHeight
        let width = max(height, ceil(size.width) + 6)
        // Inside the button's square (5.10: 3 pt past its corner, the layer's rounded clip cut it).
        let badgeRect = NSRect(x: bounds.maxX - width - 1, y: 1, width: width, height: height)
        badgeBackground.frame = badgeRect
        badgeBackground.cornerRadius = height / 2
        badge.frame = NSRect(x: badgeRect.minX, y: badgeRect.minY + (height - ceil(size.height)) / 2, width: width, height: ceil(size.height))
    }

    // MARK: Mouse

    @objc private func glassClicked() { onClick?() }

    public override func rightMouseDown(with event: NSEvent) {
        guard let menu = menuProvider?() else { return }
        NSMenu.popUpContextMenu(menu, with: event, for: self)
    }

    /// Space, Return and VoiceOver's press open the popover, as a click (5.3a).
    public override func performPress() { onClick?() }
}

/// The downloads popover (spec §F): an `NSPopover` on the footer button
/// with the list as a SwiftUI leaf (PLAN §4: downloads rows are SwiftUI).
public final class DownloadsPopover: NSObject, NSPopoverDelegate {
    private let list: DownloadList
    private var popover: NSPopover?

    public init(list: DownloadList) {
        self.list = list
    }

    public var isShown: Bool { popover?.isShown == true }
    /// The popover's content on screen (DEBUG captures, spikes).
    public var contentView: NSView? { popover?.contentViewController?.view }

    public func toggle(relativeTo view: NSView) {
        if let popover, popover.isShown {
            popover.performClose(nil)
            return
        }
        show(relativeTo: view)
    }

    /// Points at `rect` of `view` (its bounds by default).
    public func show(relativeTo view: NSView, rect: NSRect? = nil) {
        guard view.window != nil else { return }
        let popover = NSPopover()
        popover.behavior = .transient
        popover.animates = ChromeMotion.popover.animates
        popover.contentViewController = DownloadsViewController(list: list)
        popover.delegate = self
        self.popover = popover
        // Above the footer button (in a flipped view, minY is the top edge).
        popover.show(relativeTo: rect ?? view.bounds, of: view, preferredEdge: view.isFlipped ? .minY : .maxY)
        // Esc closes it (5.3a: opened with ⇧⌘J the popover is not key, so Esc went to the page and it stayed).
        if let escapeMonitor { NSEvent.removeMonitor(escapeMonitor) }
        escapeMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard event.keyCode == 53, event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty,
                  let self, self.isShown else { return event }
            self.close()
            return nil
        }
        list.markSeen()
    }

    private var escapeMonitor: Any?

    public func close() { popover?.performClose(nil) }

    public func popoverDidClose(_ notification: Notification) {
        list.markSeen()
        popover = nil
        if let escapeMonitor { NSEvent.removeMonitor(escapeMonitor) }
        escapeMonitor = nil
    }
}

/// Ring, badge and bounce sizes (chosen).
public enum DownloadsMetrics {
    public static let ringWidth: CGFloat = 2
    /// Inside the footer button (`ControlMetrics.size`): the ring stays 20 pt across (B-110; 4 in the 28 pt button before).
    public static let ringInset: CGFloat = 6
    public static let badgeHeight: CGFloat = 13
    public static let bounceScale: CGFloat = 1.3
    /// Reduce Motion: the bounce is a fade from this alpha (`Motion.medium`).
    public static let bounceReducedAlpha: CGFloat = 0.4
    /// The popover's list (chosen) and the rows' icon.
    public static let popoverWidth: CGFloat = 320
    public static let rowIconSize: CGFloat = 32
    public static let maxVisibleRows = 6
    /// The fly-in (spec §F, Zen): 1000 ms, ending at 45% scale.
    public static let flyDuration: TimeInterval = 1
    public static let flyEndScale: CGFloat = 0.45
    public static let flyIconSize: CGFloat = 32
    /// A click this recent starts the flight; otherwise it starts at the card's centre (chosen).
    public static let clickMemory: TimeInterval = 3
}

/// The downloads button's ring and badge: drawn above its glass, never the target of a click.
private final class PassThroughView: NSView {
    nonisolated override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
