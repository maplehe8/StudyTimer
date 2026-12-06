import AppKit
import QuartzCore
import Darwin

// WindowServer applies the mesh after it composites the panel's glass and controls.
private struct WindowWarp {
    typealias Apply = @convention(c) (UInt32, UInt32, Int32, Int32, UnsafeRawPointer?) -> Int32
    let connection: UInt32
    let apply: Apply

    static let shared: Self? = {
        guard let library = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY),
              let getConnection = dlsym(library, "CGSMainConnectionID"),
              let apply = dlsym(library, "CGSSetWindowWarp") else { return nil }
        let connection = unsafeBitCast(getConnection, to: (@convention(c) () -> UInt32).self)()
        return Self(connection: connection, apply: unsafeBitCast(apply, to: Apply.self))
    }()
}

@MainActor
final class MenuBarTransition: NSObject {
    private let panel: NSWindow
    private let source: CGRect
    private let destination: CGRect
    private let completion: () -> Void
    private var link: CADisplayLink?
    private var warp = WindowWarp.shared
    private let rows = 28
    private var mesh: [Float]
    private var progress: CGFloat
    private var from: CGFloat = 0
    private var to: CGFloat = 0
    private var started: CFTimeInterval = 0
    private var duration: CFTimeInterval = 0

    init(panel: NSWindow, destination: CGRect, completion: @escaping () -> Void) {
        self.panel = panel
        self.completion = completion
        let desktopTop = NSScreen.screens.first?.frame.maxY ?? NSMaxY(panel.frame)
        func quartzRect(_ frame: CGRect) -> CGRect {
            CGRect(x: frame.minX, y: desktopTop - frame.maxY, width: frame.width, height: frame.height)
        }
        source = quartzRect(panel.frame)
        self.destination = quartzRect(destination)
        mesh = Array(repeating: 0, count: (rows + 1) * 8)
        progress = panel.isVisible ? 0 : 1
    }

    func move(open: Bool) {
        from = progress
        to = open ? 0 : 1
        duration = 0.50 * abs(to - from)
        guard duration > 0.001 else { finish(open: open); return }
        panel.ignoresMouseEvents = true
        render()
        if open && !panel.isVisible {
            panel.orderFrontRegardless()
            panel.displayIfNeeded()
            render()
        }
        started = CACurrentMediaTime()
        if link == nil {
            // Opening starts at zero opacity, so a window-bound display link can be suspended.
            link = (panel.screen ?? NSScreen.main)?.displayLink(target: self, selector: #selector(tick))
            link?.add(to: .main, forMode: .common)
            if link == nil { finish(open: open) }
        }
    }

    func finish(open: Bool) {
        link?.invalidate()
        link = nil
        if open {
            Self.showWithoutWarp(panel)
        } else {
            // Ordering out and changing a warp are separate compositor operations.
            // Keep the last tiny mesh in place for the entire time the window is hidden.
            panel.alphaValue = 0
            panel.orderOut(nil)
        }
        panel.ignoresMouseEvents = false
        completion()
    }

    static func showWithoutWarp(_ panel: NSWindow) {
        if let warp = WindowWarp.shared {
            _ = warp.apply(warp.connection, UInt32(panel.windowNumber), 0, 0, nil)
        }
        panel.alphaValue = 1
        panel.orderFrontRegardless()
    }

    @objc private func tick() {
        let elapsed = min(1, (CACurrentMediaTime() - started) / duration)
        progress = from + (to - from) * elapsed
        if elapsed >= 1 { finish(open: to == 0) } else { render() }
    }

    private func render() {
        if let warp {
            for row in 0...rows {
                let fraction = CGFloat(row) / CGFloat(rows)
                let t = max(0, min(1, (progress - 0.28 * fraction) / 0.72))
                let eased = t * t * (3 - 2 * t)
                let localY = source.height * fraction
                let startY = source.minY + localY
                let endY = destination.minY + destination.height * fraction
                let y = Float(startY + (endY - startY) * eased)
                let width = source.width + (destination.width - source.width) * eased
                let x = source.midX + (destination.midX - source.midX) * eased
                let i = row * 8
                // Each vertex consists of two local and two global Float coordinates.
                mesh[i] = 0; mesh[i + 1] = Float(localY)
                mesh[i + 2] = Float(x - width / 2); mesh[i + 3] = y
                mesh[i + 4] = Float(source.width); mesh[i + 5] = Float(localY)
                mesh[i + 6] = Float(x + width / 2); mesh[i + 7] = y
            }
            let status = mesh.withUnsafeBytes {
                warp.apply(warp.connection, UInt32(panel.windowNumber), 2, Int32(rows + 1), $0.baseAddress)
            }
            if status == 0 {
                panel.alphaValue = min(1, max(0, (1 - progress) / 0.12))
                return
            }
            _ = warp.apply(warp.connection, UInt32(panel.windowNumber), 0, 0, nil)
            self.warp = nil
        }
        panel.alphaValue = 1 - progress
    }
}
