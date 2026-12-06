import AppKit
import SwiftUI

private final class PanelContentView: NSView {
    var onAppearanceChange: (() -> Void)?

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        onAppearanceChange?()
    }
}

private final class TimerPanel: NSWindow {
    var onToggle: (() -> Void)?
    var onHide: (() -> Void)?
    var onKeyboardNavigation: ((Bool) -> Void)?
    var acceptsKeyboard = false
    override var canBecomeKey: Bool { acceptsKeyboard }
    override var canBecomeMain: Bool { false }

    // AppKit uses window appearance separately from actual keyboard ownership.
    // Keep the material lit while the user types in another application.
    @objc(_hasActiveAppearance) func timerHasActiveAppearance() -> Bool { true }
    @objc(_hasKeyAppearance) func timerHasKeyAppearance() -> Bool { true }
    @objc(_hasActiveControls) func timerHasActiveControls() -> Bool { true }
    @objc(hasKeyAppearance) func timerKeepsAppearance() -> Bool { true }

    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        guard let screen else { return frameRect }
        return PanelGeometry.contained(frameRect, in: PanelGeometry.available(on: screen))
    }

    override func keyDown(with event: NSEvent) {
        let modifiers = event.modifierFlags.intersection([.command, .control, .option, .shift])
        if modifiers.isEmpty, event.keyCode == 53 {
            onHide?()
        } else if modifiers.isEmpty, event.keyCode == 49 {
            if !event.isARepeat { onToggle?() }
        } else {
            super.keyDown(with: event)
        }
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .leftMouseDown { onKeyboardNavigation?(false) }
        if event.type == .keyDown, [48, 123, 124].contains(event.keyCode) { onKeyboardNavigation?(true) }
        super.sendEvent(event)
        switch event.type {
        case .cursorUpdate, .mouseMoved, .mouseEntered, .mouseExited, .leftMouseDown, .leftMouseDragged, .leftMouseUp:
            PanelDragSurface.refreshHandleCursor(in: self)
        default: break
        }
    }

    override func cancelOperation(_ sender: Any?) { onHide?() }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuDelegate {
    private let store = TimerStore()
    private let status = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let panel = TimerPanel(contentRect: .zero, styleMask: [.borderless, .resizable],
                                   backing: .buffered, defer: false)
    private let menu = NSMenu()
    private var positioning = false
    private let drawer = DrawerState()
    private let backdrop = NSVisualEffectView()
    private let glass = NSGlassEffectView()
    private let solidSurface = NSView()
    private var materialChange = 0
    private var drawerLink: CADisplayLink?
    private var drawerStart = CACurrentMediaTime()
    private var drawerFrom = CGRect.zero
    private var drawerTo = CGRect.zero
    private var initialDrawerHeight: CGFloat = 0
    private var initialReveal: CGFloat = 0
    private var drawerTiming = NSAnimation(duration: 0.16, animationCurve: .easeOut)
    private var animation: MenuBarTransition?
    private var wantsPanelVisible = false
    private var displayFrames: [UInt32: CGRect] = [:]
    private var overlaySpace: PanelOverlaySpace?
    private let positionKey = "floatingPanelOrigin"

    func applicationDidFinishLaunching(_ notification: Notification) {
        UserDefaults.standard.register(defaults: ["showMenuCountdown": true])
        PointerFeedback.configureConnection()
        status.autosaveName = "Interval"
        if let button = status.button {
            let symbol = NSImage(systemSymbolName: "timer", accessibilityDescription: nil)
            symbol?.isTemplate = true
            button.image = symbol
            button.font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)
            button.target = self
            button.action = #selector(statusClicked(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        menu.delegate = self
        configurePanel()
        displayFrames = currentDisplayFrames()
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(spaceChanged),
                                                          name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
        store.onChange = { [weak self] in self?.updateStatus() }
        store.onFinish = { [weak self] in
            guard let self else { return }
            let settings = self.store.session.settings
            CompletionAudio.shared.play(settings)
            if settings.showAtCompletion && !self.wantsPanelVisible { self.showPanel() }
        }
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(refresh), name: NSWorkspace.didWakeNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(screensChanged),
                                               name: NSApplication.didChangeScreenParametersNotification, object: nil)
        store.refresh()
        showPanel(animated: false)
    }

    private func configurePanel() {
        panel.title = "StudyTimer"
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.acceptsMouseMovedEvents = true
        panel.isExcludedFromWindowsMenu = true
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue - 1)
        panel.hidesOnDeactivate = false
        panel.isMovableByWindowBackground = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.animationBehavior = .none
        panel.setAccessibilityLabel("StudyTimer")
        panel.onHide = { [weak self] in self?.minimize() }
        panel.onToggle = { [weak self] in self?.store.toggle() }
        panel.onKeyboardNavigation = { [weak self] value in
            guard let self, self.drawer.keyboardNavigation != value else { return }
            self.drawer.keyboardNavigation = value
        }

        let face = TimerFace(store: store, drawer: drawer, minimize: { [weak self] in self?.minimize() },
                             setAppearance: { [weak self] in self?.applyAppearance($0) },
                             setExpanded: { [weak self] in self?.setExpanded($0) },
                             setGlass: { [weak self] in self?.setGlass($0) })
        let hosting = NSHostingView(rootView: face)
        hosting.sizingOptions = []
        let size = TimerFace.baseSize
        let root = PanelContentView(frame: NSRect(origin: .zero, size: size))
        root.wantsLayer = true
        root.layer?.cornerRadius = 26
        root.layer?.cornerCurve = .continuous
        root.layer?.masksToBounds = true

        // Anchor the glass to macOS's active popover material even when a text
        // field in the drawer takes or relinquishes keyboard focus.
        backdrop.frame = root.bounds
        backdrop.material = .popover
        backdrop.blendingMode = .behindWindow
        backdrop.state = .active
        backdrop.autoresizingMask = [.width, .height]
        root.addSubview(backdrop)
        // Put the material's hard rim outside the panel's continuous clipping edge.
        let rimInset: CGFloat = 2
        glass.frame = root.bounds.insetBy(dx: -rimInset, dy: -rimInset)
        glass.style = .clear
        glass.cornerRadius = 26 + rimInset
        glass.autoresizingMask = [.width, .height]
        glass.contentView = NSView(frame: glass.bounds)
        glass.contentView?.wantsLayer = true
        root.addSubview(glass)
        solidSurface.wantsLayer = true
        solidSurface.frame = root.bounds
        solidSurface.autoresizingMask = [.width, .height]
        solidSurface.setAccessibilityElement(false)
        root.addSubview(solidSurface)
        hosting.frame = root.bounds
        hosting.autoresizingMask = [.width, .height]
        root.addSubview(hosting)
        let drag = PanelDragSurface(frame: root.bounds)
        drag.autoresizingMask = [.width, .height]
        drag.setAccessibilityElement(false)
        root.addSubview(drag)
        let border = ResizeBorder(frame: root.bounds)
        border.autoresizingMask = [.width, .height]
        border.setAccessibilityElement(false)
        root.addSubview(border)
        panel.contentView = root
        root.onAppearanceChange = { [weak self] in self?.updateMaterial(animateAppearance: true) }
        panel.appearance = drawer.appearance.windowAppearance
        updateMaterial()
        showMaterial(animated: false)
        panel.contentMinSize = TimerFace.minimumSize
        panel.contentMaxSize = TimerFace.maximumSize
        panel.setContentSize(size)
        panel.delegate = self
        overlaySpace = PanelOverlaySpace(for: panel)
    }

    @objc private func refresh() { store.refresh() }

    private func updateStatus() {
        panel.acceptsKeyboard = drawer.isOpen || store.session.isPlanning || store.session.timeEdit != nil
        guard let button = status.button else { return }
        if store.session.isPlanning {
            button.imagePosition = .imageOnly
            button.title = ""
            button.setAccessibilityLabel("StudyTimer, plan your next round")
            return
        }
        let state = store.isRunning || store.isFresh ? "" : ", paused"
        let showCountdown = UserDefaults.standard.bool(forKey: "showMenuCountdown")
        button.imagePosition = showCountdown ? .imageLeading : .imageOnly
        button.title = showCountdown ? " " + store.timeText : ""
        let summary = "\(store.session.phase.title), \(store.timeText)\(state)"
        button.setAccessibilityLabel("StudyTimer, \(summary)")
    }

    @objc private func statusClicked(_ sender: NSStatusBarButton) {
        let event = NSApp.currentEvent
        if event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true {
            status.menu = menu
            sender.performClick(nil)
        } else if wantsPanelVisible {
            minimize()
        } else {
            showPanel()
        }
    }

    private func showPanel(animated: Bool = true) {
        if NSApp.isHidden { NSApp.unhideWithoutActivation() }
        let alreadyVisible = wantsPanelVisible && panel.isVisible
        wantsPanelVisible = true
        if !panel.isVisible { positionPanel() }
        if !animated {
            if let animation { animation.finish(open: true) }
            else { MenuBarTransition.showWithoutWarp(panel) }
        } else if alreadyVisible { panel.orderFrontRegardless() }
        else { transition(open: true) }
    }

    private func positionPanel() {
        var size = PanelGeometry.balanced(panel.frame.size, drawer: drawer.height)
        let button = status.button
        let anchor = button.flatMap { $0.window?.convertToScreen($0.convert($0.bounds, to: nil)) }
        let screens = NSScreen.screens
        guard var screen = button?.window?.screen ?? NSScreen.main ?? screens.first else { return }
        var origin = CGPoint(x: (anchor?.midX ?? screen.visibleFrame.maxX) - size.width / 2,
                             y: (anchor?.minY ?? screen.visibleFrame.maxY) - size.height - 6)
        if let raw = UserDefaults.standard.string(forKey: positionKey) {
            let saved = NSPointFromString(raw)
            let rect = CGRect(origin: saved, size: size)
            if let match = screens.first(where: { $0.frame.contains(CGPoint(x: rect.midX, y: rect.midY)) }) {
                screen = match
                origin = saved
            }
        }
        let usable = PanelGeometry.available(on: screen)
        size.width = min(size.width, usable.width)
        size.height = min(size.height, usable.height)
        origin.x = max(usable.minX, min(origin.x, usable.maxX - size.width))
        origin.y = max(usable.minY, min(origin.y, usable.maxY - size.height))
        positioning = true
        panel.setFrame(CGRect(origin: origin, size: size), display: true)
        positioning = false
    }

    func windowDidMove(_ notification: Notification) {
        guard !positioning, panel.isVisible else { return }
        if let screen = panel.screen {
            let allowed = PanelGeometry.contained(panel.frame, in: PanelGeometry.available(on: screen))
            if panel.frame != allowed {
                positioning = true
                panel.setFrame(allowed, display: true)
                positioning = false
            }
        }
        UserDefaults.standard.set(NSStringFromPoint(panel.frame.origin), forKey: positionKey)
    }

    func windowWillResize(_ sender: NSWindow, to proposed: NSSize) -> NSSize {
        PanelGeometry.balanced(proposed, drawer: drawer.height)
    }

    func windowDidResize(_ notification: Notification) {
        guard !positioning, panel.isVisible else { return }
        UserDefaults.standard.set(NSStringFromPoint(panel.frame.origin), forKey: positionKey)
    }

    private func applyAppearance(_ style: PanelAppearance) {
        guard drawer.appearance != style else { return }
        drawer.appearance = style
        UserDefaults.standard.set(style.rawValue, forKey: "panelAppearance")
        NSAnimationContext.runAnimationGroup { context in
            context.duration = appearanceFade
            panel.appearance = style.windowAppearance
            updateMaterial(animateAppearance: true)
        }
    }

    private var appearanceFade: TimeInterval {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : 0.20
    }

    private func setGlass(_ enabled: Bool) {
        guard drawer.fullGlass != enabled else { return }
        let animated = panel.isVisible && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        drawer.isChangingMaterial = animated
        withAnimation(animated ? .easeInOut(duration: 0.18) : nil) { drawer.fullGlass = enabled }
        UserDefaults.standard.set(enabled, forKey: "fullLiquidGlass")
        showMaterial(animated: animated)
    }

    private func showMaterial(animated: Bool) {
        materialChange += 1
        let change = materialChange
        let useGlass = drawer.fullGlass
        let target: CGFloat = useGlass ? 0 : 1
        if animated || useGlass {
            backdrop.isHidden = false
            glass.isHidden = false
        }
        if animated {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.18
                context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                solidSurface.animator().alphaValue = target
            } completionHandler: { [weak self] in
                Task { @MainActor in
                    guard let self, self.materialChange == change else { return }
                    self.backdrop.isHidden = !useGlass
                    self.glass.isHidden = !useGlass
                    self.drawer.isChangingMaterial = false
                }
            }
        } else {
            solidSurface.alphaValue = target
            backdrop.isHidden = !useGlass
            glass.isHidden = !useGlass
        }
    }

    private func updateMaterial(animateAppearance: Bool = false) {
        let light = panel.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) != .darkAqua
        backdrop.alphaValue = light ? 0.36 : 0.54
        panel.effectiveAppearance.performAsCurrentDrawingAppearance {
            let fill = NSColor.windowBackgroundColor
            updateFill(solidSurface.layer, color: fill.cgColor, animate: animateAppearance)
            updateFill(glass.contentView?.layer, color: fill.withAlphaComponent(light ? 0.29 : 0.52).cgColor, animate: animateAppearance)
        }
        if #available(macOS 27.0, *) { glass.effectIsInteractive = false }
    }

    private func updateFill(_ surface: CALayer?, color target: CGColor, animate: Bool) {
        guard let layer = surface, layer.backgroundColor != target else { return }
        let fade = CABasicAnimation(keyPath: "backgroundColor")
        fade.fromValue = layer.presentation()?.backgroundColor ?? layer.backgroundColor
        fade.toValue = target
        fade.duration = appearanceFade
        fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.backgroundColor = target
        if animate && panel.isVisible && fade.duration > 0 {
            layer.add(fade, forKey: "appearanceFade")
        } else {
            layer.removeAnimation(forKey: "appearanceFade")
        }
        CATransaction.commit()
    }

    private func setExpanded(_ value: Bool) {
        guard drawer.isOpen != value else { return }
        if !value { panel.makeFirstResponder(nil) }
        drawerLink?.invalidate()
        drawerLink = nil
        let frame = panel.frame
        let base = frame.height - drawer.height
        drawer.fixedBaseHeight = base
        drawer.isOpen = value
        panel.acceptsKeyboard = value || store.session.isPlanning || store.session.timeEdit != nil
        positioning = true
        panel.contentMinSize = TimerFace.minimumSize
        panel.contentMaxSize = CGSize(width: TimerFace.maximumSize.width, height: TimerFace.maximumSize.height + TimerFace.editorHeight)
        drawerFrom = frame
        initialDrawerHeight = drawer.height
        if value {
            let bottom = panel.screen.map { PanelGeometry.available(on: $0).minY } ?? 0
            drawer.panelExtent = min(TimerFace.editorHeight, max(0, frame.maxY - base - bottom))
            drawer.editorExtent = drawer.panelExtent < 168 ? TimerFace.editorHeight + 48 : drawer.panelExtent
        }
        initialReveal = drawer.reveal
        let height = base + (value ? drawer.panelExtent : 0)
        drawerTo = CGRect(x: frame.minX, y: frame.maxY - height, width: frame.width, height: height)
        let duration = min(0.18, max(0.12, panel.animationResizeTime(drawerTo)))
        drawerTiming = NSAnimation(duration: duration, animationCurve: .easeOut)
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            updateDrawer(1)
        } else {
            drawerStart = CACurrentMediaTime()
            drawerLink = panel.contentView?.displayLink(target: self, selector: #selector(animateDrawer))
            drawerLink?.add(to: .main, forMode: .common)
            if drawerLink == nil { updateDrawer(1) }
        }
    }

    @objc private func animateDrawer() {
        let t = min(1, (CACurrentMediaTime() - drawerStart) / drawerTiming.duration)
        drawerTiming.currentProgress = Float(t)
        updateDrawer(t == 1 ? 1 : CGFloat(drawerTiming.currentValue))
    }

    private func updateDrawer(_ t: CGFloat) {
        func mix(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a + (b - a) * t }
        drawer.height = mix(initialDrawerHeight, drawer.isOpen ? drawer.panelExtent : 0)
        drawer.reveal = mix(initialReveal, drawer.isOpen ? 1 : 0)
        let frame = CGRect(x: mix(drawerFrom.minX, drawerTo.minX), y: mix(drawerFrom.minY, drawerTo.minY),
                           width: mix(drawerFrom.width, drawerTo.width), height: mix(drawerFrom.height, drawerTo.height))
        panel.setFrame(frame, display: true)
        guard t >= 1 else { return }
        drawerLink?.invalidate()
        drawerLink = nil
        let minimum = TimerFace.minimumSize
        panel.contentMinSize = CGSize(width: minimum.width, height: minimum.height + drawer.height)
        panel.contentMaxSize = CGSize(width: TimerFace.maximumSize.width, height: TimerFace.maximumSize.height + drawer.height)
        drawer.fixedBaseHeight = nil
        if !drawer.isOpen {
            panel.makeFirstResponder(nil)
            if !store.session.isPlanning && store.session.timeEdit == nil { panel.resignKey() }
            drawer.editorExtent = TimerFace.editorHeight
            drawer.panelExtent = TimerFace.editorHeight
        }
        positioning = false
        UserDefaults.standard.set(NSStringFromPoint(panel.frame.origin), forKey: positionKey)
    }

    private func minimize() {
        PanelDragSurface.cancelGrab(in: panel)
        wantsPanelVisible = false
        if drawerLink != nil { updateDrawer(1) }
        transition(open: false)
    }

    private func transition(open: Bool) {
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
           let button = status.button, let host = button.window {
            if animation == nil {
                let anchor = host.convertToScreen(button.convert(button.bounds, to: nil))
                let target = CGRect(x: anchor.midX - 8, y: anchor.midY - 2, width: 16, height: 4)
                animation = MenuBarTransition(panel: panel, destination: target) { [weak self] in self?.animation = nil }
            }
            animation?.move(open: open)
        } else if let animation {
            animation.finish(open: open)
        } else if open {
            MenuBarTransition.showWithoutWarp(panel)
        } else {
            panel.orderOut(nil)
        }
    }

    private func currentDisplayFrames() -> [UInt32: CGRect] {
        var frames: [UInt32: CGRect] = [:]
        for screen in NSScreen.screens {
            if let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber {
                frames[number.uint32Value] = screen.frame
            }
        }
        return frames
    }

    @objc private func screensChanged() {
        let frames = currentDisplayFrames()
        guard frames != displayFrames else { return }
        displayFrames = frames
        if panel.isVisible { positionPanel() }
    }

    @objc private func spaceChanged() {
        // AppKit handles desktop membership when the independent overlay is unavailable.
        if overlaySpace == nil && wantsPanelVisible && animation == nil { panel.orderFrontRegardless() }
    }

    func applicationWillTerminate(_ notification: Notification) {
        panel.orderOut(nil)
        overlaySpace = nil
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showPanel(animated: false)
        return false
    }

    func applicationOpenUntitledFile(_ sender: NSApplication) -> Bool {
        if panel.delegate != nil { showPanel(animated: false) }
        return true
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        addItem(wantsPanelVisible ? "Hide Timer" : "Show Timer", action: #selector(togglePanel))
        if !store.session.isPlanning && store.session.timeEdit == nil {
            addItem("\(store.actionTitle) \(store.session.phase.title)", action: #selector(toggleTimer))
            addItem("Skip to Next Session", action: #selector(advanceTimer))
        }
        menu.addItem(.separator())
        addItem("Show Countdown in Menu Bar", action: #selector(toggleMenuCountdown))
        menu.items.last?.state = UserDefaults.standard.bool(forKey: "showMenuCountdown") ? .on : .off
        menu.addItem(.separator())
        addItem("Quit StudyTimer", action: #selector(quit), key: "q")
    }

    private func addItem(_ title: String, action: Selector, key: String = "") {
        let item = menu.addItem(withTitle: title, action: action, keyEquivalent: key)
        item.target = self
    }

    func menuDidClose(_ menu: NSMenu) { status.menu = nil }

    @objc private func togglePanel() {
        if wantsPanelVisible { minimize() } else { showPanel() }
    }
    @objc private func toggleTimer() { store.toggle() }
    @objc private func advanceTimer() { store.advance() }
    @objc private func toggleMenuCountdown() {
        let defaults = UserDefaults.standard
        defaults.set(!defaults.bool(forKey: "showMenuCountdown"), forKey: "showMenuCountdown")
        updateStatus()
    }
    @objc private func quit() { NSApplication.shared.terminate(nil) }
}
