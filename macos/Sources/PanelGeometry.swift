import AppKit

enum PanelGeometry {
    static func available(on screen: NSScreen) -> CGRect {
        let frame = screen.frame
        // A floating timer can use the Dock strip. Keep the menu bar accessible.
        return CGRect(x: frame.minX, y: frame.minY, width: frame.width, height: screen.visibleFrame.maxY - frame.minY)
    }

    static func prefersCompact(_ size: CGSize, fromCompact: Bool) -> Bool {
        let margin: CGFloat = fromCompact ? 9 : 0
        return size.height <= 224 + margin ||
            (size.width <= 202 + margin && size.height <= 237 + margin)
    }

    static func balanced(_ size: CGSize, drawer: CGFloat) -> CGSize {
        let horizontal = max(0, min(1, (250 - size.width) / 70))
        let vertical = max(0, min(1, (284 - (size.height - drawer)) / 144))
        return CGSize(width: min(max(180, size.width), 382 - 172 * vertical),
                      height: min(max(140, size.height - drawer), 366 - 210 * horizontal) + drawer)
    }

    static func contained(_ frame: CGRect, in area: CGRect) -> CGRect {
        var result = frame
        result.size.width = min(result.width, area.width)
        result.size.height = min(result.height, area.height)
        result.origin.x = max(area.minX, min(result.minX, area.maxX - result.width))
        result.origin.y = max(area.minY, min(result.minY, area.maxY - result.height))
        return result
    }
}

final class ResizeBorder: NSView {
    typealias Position = NSCursor.FrameResizePosition
    private var grabbed: Position?
    private var initialFrame = CGRect.zero
    private var initialPointer = CGPoint.zero
    private var regions: [NSTrackingArea] = []

    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private var zones: [(Position, CGRect)] {
        let w = bounds.width, h = bounds.height, c: CGFloat = 17, e: CGFloat = 6
        return [
            (.bottomLeft, CGRect(x:0, y:0, width:c, height:c)),
            (.bottomRight, CGRect(x:w-c, y:0, width:c, height:c)),
            (.topLeft, CGRect(x:0, y:h-c, width:c, height:c)),
            (.topRight, CGRect(x:w-c, y:h-c, width:c, height:c)),
            (.left, CGRect(x:0, y:c, width:e, height:h-2*c)),
            (.right, CGRect(x:w-e, y:c, width:e, height:h-2*c)),
            (.top, CGRect(x:c, y:h-e, width:w-2*c, height:e)),
            (.bottom, CGRect(x:c, y:0, width:w-2*c, height:e))
        ]
    }

    private func position(at point: CGPoint) -> Position? { zones.first { $0.1.contains(point) }?.0 }
    override func hitTest(_ point: NSPoint) -> NSView? {
        position(at: convert(point, from: superview)) == nil ? nil : self
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        for (edge, rect) in zones {
            addCursorRect(rect, cursor: .frameResize(position: edge, directions: .all))
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for area in regions { removeTrackingArea(area) }
        regions = zones.map { _, rect in
            let area = NSTrackingArea(rect: rect, options: [.activeAlways, .mouseMoved, .mouseEnteredAndExited, .cursorUpdate],
                                      owner: self, userInfo: nil)
            addTrackingArea(area)
            return area
        }
    }

    func updateCursor(_ event: NSEvent) {
        if PanelDragSurface.grabOwner != nil { NSCursor.closedHand.set(); return }
        if let edge = grabbed ?? position(at: convert(event.locationInWindow, from: nil)) {
            NSCursor.frameResize(position: edge, directions: .all).set()
        }
    }
    override func cursorUpdate(with event: NSEvent) { updateCursor(event) }
    override func mouseEntered(with event: NSEvent) { updateCursor(event) }
    override func mouseMoved(with event: NSEvent) { updateCursor(event) }
    override func mouseExited(with event: NSEvent) {
        if grabbed == nil { PanelDragSurface.restoreCursor(in: window, for: event) }
    }

    override func mouseDown(with event: NSEvent) {
        guard let window else { return }
        grabbed = position(at: convert(event.locationInWindow, from: nil))
        initialFrame = window.frame
        initialPointer = NSEvent.mouseLocation
        updateCursor(event)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let edge = grabbed, let window, let screen = window.screen else { return }
        let now = NSEvent.mouseLocation
        let dx = now.x - initialPointer.x, dy = now.y - initialPointer.y
        let area = PanelGeometry.available(on: screen)
        let minimum = window.contentMinSize, maximum = window.contentMaxSize
        var next = initialFrame
        if [.left, .topLeft, .bottomLeft].contains(edge) {
            next.size.width = min(maximum.width, initialFrame.maxX - area.minX, max(minimum.width, initialFrame.width - dx))
            next.origin.x = initialFrame.maxX - next.width
        }
        if [.right, .topRight, .bottomRight].contains(edge) {
            next.size.width = min(maximum.width, area.maxX - initialFrame.minX, max(minimum.width, initialFrame.width + dx))
        }
        if [.bottom, .bottomLeft, .bottomRight].contains(edge) {
            next.size.height = min(maximum.height, initialFrame.maxY - area.minY, max(minimum.height, initialFrame.height - dy))
            next.origin.y = initialFrame.maxY - next.height
        }
        if [.top, .topLeft, .topRight].contains(edge) {
            next.size.height = min(maximum.height, area.maxY - initialFrame.minY, max(minimum.height, initialFrame.height + dy))
        }
        let prior = next
        next.size = PanelGeometry.balanced(next.size, drawer: max(0, window.contentMinSize.height - 140))
        if [.left, .topLeft, .bottomLeft].contains(edge) { next.origin.x = prior.maxX - next.width }
        if [.bottom, .bottomLeft, .bottomRight].contains(edge) { next.origin.y = prior.maxY - next.height }
        window.setFrame(PanelGeometry.contained(next, in: area), display: true)
        updateCursor(event)
    }

    override func mouseUp(with event: NSEvent) {
        grabbed = nil
        updateCursor(event)
    }
}
