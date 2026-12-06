import AppKit
import SwiftUI

struct ClockEditTarget: NSViewRepresentable {
    let time: String
    let open: () -> Void

    final class Target: PanelDragSurface {
        var open: (() -> Void)?
        private var start = NSPoint.zero
        private var moved = false

        override func hitTest(_ point: NSPoint) -> NSView? {
            bounds.contains(convert(point, from: superview)) ? self : nil
        }
        override func mouseDown(with event: NSEvent) {
            moved = false
            start = NSEvent.mouseLocation
            super.mouseDown(with: event)
        }
        override func mouseDragged(with event: NSEvent) {
            let p = NSEvent.mouseLocation
            if hypot(p.x - start.x, p.y - start.y) >= 3 { moved = true }
            if moved { super.mouseDragged(with: event) }
        }
        override func mouseUp(with event: NSEvent) {
            super.mouseUp(with: event)
            if !moved && bounds.contains(convert(event.locationInWindow, from: nil)) { open?() }
        }
        override func accessibilityPerformPress() -> Bool { open?(); return true }
    }

    func makeNSView(context: Context) -> Target {
        let target = Target()
        target.setAccessibilityElement(true)
        target.setAccessibilityRole(.button)
        target.setAccessibilityLabel("Edit remaining time")
        PanelControlRegion.views.add(target)
        return target
    }
    func updateNSView(_ target: Target, context: Context) {
        target.open = open
        target.setAccessibilityValue(time)
    }
}
