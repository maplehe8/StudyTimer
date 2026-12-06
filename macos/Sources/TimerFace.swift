import AppKit
import SwiftUI

private typealias ViewState<Value> = SwiftUI.State<Value>

// A panel-level drag target covers the clock and all surrounding whitespace.
struct PanelControlRegion: NSViewRepresentable {
    @MainActor static let views = NSHashTable<NSView>.weakObjects()
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        view.setAccessibilityElement(false)
        Self.views.add(view)
        return view
    }
    func updateNSView(_ view: NSView, context: Context) {}
}

class PanelDragSurface: NSView {
    private var grabOffset = CGPoint.zero
    private var tracking: NSTrackingArea?
    private(set) static weak var grabOwner: PanelDragSurface?
    private weak var cursorRectsWindow: NSWindow?
    var idleCursor: NSCursor { .arrow }
    var grabsOnPress: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    override func hitTest(_ point: CGPoint) -> NSView? {
        let local = convert(point, from: superview)
        guard bounds.contains(local) else { return nil }
        let control = PanelControlRegion.views.allObjects.contains { view in
            view.window === window && !view.isHiddenOrHasHiddenAncestor &&
            view.bounds.intersection(view.visibleRect).contains(view.convert(local, from: self))
        }
        return control ? nil : self
    }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero, options: [.activeAlways, .inVisibleRect, .mouseEnteredAndExited, .mouseMoved, .cursorUpdate], owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
    }
    private func beginGrab() {
        if PanelDragSurface.grabOwner !== self {
            PanelDragSurface.grabOwner?.endGrab()
            PanelDragSurface.grabOwner = self
            if let window, window.areCursorRectsEnabled {
                window.disableCursorRects()
                cursorRectsWindow = window
            }
        }
        NSCursor.closedHand.set()
    }
    private func endGrab() {
        guard PanelDragSurface.grabOwner === self else { return }
        PanelDragSurface.grabOwner = nil
        cursorRectsWindow?.enableCursorRects()
        cursorRectsWindow = nil
    }
    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow !== window, PanelDragSurface.grabOwner === self {
            endGrab()
            NSCursor.arrow.set()
        }
        super.viewWillMove(toWindow: newWindow)
    }
    private func hover(_ event: NSEvent) {
        if PanelDragSurface.grabOwner != nil {
            NSCursor.closedHand.set()
            return
        }
        guard let root = window?.contentView,
              let surface = root.hitTest(root.convert(event.locationInWindow, from: nil)) as? PanelDragSurface else { return }
        surface.idleCursor.set()
    }
    override func mouseEntered(with event: NSEvent) { hover(event) }
    override func mouseMoved(with event: NSEvent) { hover(event) }
    override func cursorUpdate(with event: NSEvent) { hover(event) }
    override func mouseDown(with event: NSEvent) {
        grabOffset = event.locationInWindow
        if grabsOnPress { beginGrab() }
    }
    override func mouseDragged(with event: NSEvent) {
        guard let window else { return }
        let pointer = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(pointer) }) ?? window.screen else { return }
        let proposed = CGRect(origin: CGPoint(x: pointer.x - grabOffset.x, y: pointer.y - grabOffset.y),
                              size: window.frame.size)
        beginGrab()
        window.setFrameOrigin(PanelGeometry.contained(proposed, in: PanelGeometry.available(on: screen)).origin)
    }
    override func mouseUp(with event: NSEvent) {
        endGrab()
        PanelDragSurface.restoreCursor(in: window, for: event)
    }
    static func refreshHandleCursor(in window: NSWindow) {
        if grabOwner?.window === window { NSCursor.closedHand.set(); return }
        guard let root = window.contentView,
              let surface = root.hitTest(root.convert(window.mouseLocationOutsideOfEventStream, from: nil)) as? PanelDragSurface,
              surface.grabsOnPress else { return }
        surface.idleCursor.set()
    }
    static func cancelGrab(in window: NSWindow) {
        guard let owner = grabOwner, owner.window === window else { return }
        owner.endGrab()
        NSCursor.arrow.set()
    }
    static func restoreCursor(in window: NSWindow?, for event: NSEvent) {
        if grabOwner != nil { NSCursor.closedHand.set(); return }
        let root = window?.contentView
        let hit = root.flatMap { $0.hitTest($0.convert(event.locationInWindow, from: nil)) }
        if let border = hit as? ResizeBorder { border.updateCursor(event) }
        else { ((hit as? PanelDragSurface)?.idleCursor ?? .arrow).set() }
    }
    override func scrollWheel(with event: NSEvent) {
        if let scroll = PanelScrollRegistry.views.allObjects.first(where: { view in
            view.window === window && view.bounds.intersection(view.visibleRect).contains(view.convert(event.locationInWindow, from: nil))
        }) { scroll.scrollWheel(with: event) }
        else { super.scrollWheel(with: event) }
    }
}

private struct PanelGrabber: NSViewRepresentable {
    final class Grip: PanelDragSurface {
        override var idleCursor: NSCursor { .openHand }
        override var grabsOnPress: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? {
            bounds.contains(convert(point, from: superview)) ? self : nil
        }
        override func resetCursorRects() {
            super.resetCursorRects()
            addCursorRect(visibleRect, cursor: .openHand)
        }
        override func draw(_ dirtyRect: NSRect) {
            let mark = NSRect(x: bounds.midX - 12, y: bounds.midY - 1.5, width: 24, height: 3)
            NSColor.tertiaryLabelColor.setFill()
            NSBezierPath(roundedRect: mark, xRadius: 1.5, yRadius: 1.5).fill()
        }
        override func mouseExited(with event: NSEvent) {
            PanelDragSurface.restoreCursor(in: window, for: event)
        }
    }

    func makeNSView(context: Context) -> Grip {
        let view = Grip()
        view.setAccessibilityElement(false)
        PanelControlRegion.views.add(view)
        return view
    }
    func updateNSView(_ view: Grip, context: Context) {}
}

private let clockOrange = NSColor(srgbRed: 1, green: 146.0 / 255, blue: 48.0 / 255, alpha: 1)

private struct Dial: View, Animatable {
    var color = Color(nsColor: clockOrange)
    nonisolated var progress: Double
    nonisolated var flat: Double
    nonisolated var animatableData: AnimatablePair<Double, Double> {
        get { AnimatablePair(progress, flat) }
        set { progress = newValue.first; flat = newValue.second }
    }

    static func compactFont(in size: CGSize) -> CGFloat {
        min(52, 32 + max(0, size.height - 66) * 0.19)
    }

    static func radius(in size: CGSize) -> CGFloat {
        max(8, min(size.width / 2 - 12, (size.height - 9) / 2))
    }

    var body: some View {
        Canvas { context, size in
            let radius = Self.radius(in: size)
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            let barY = max(4, center.y - Self.compactFont(in: size) * 0.62 - 15)
            let accent = GraphicsContext.Shading.color(color)
            let track = GraphicsContext.Shading.color(Color(nsColor: .labelColor).opacity(0.14))
            let ringStroke = StrokeStyle(lineWidth: 4.5, lineCap: .round)
            if flat < 1 {
                var ring = context
                ring.opacity = max(0, 1 - flat / 0.8)
                ring.translateBy(x: center.x, y: center.y + (barY - center.y) * flat)
                ring.scaleBy(x: 1, y: 1 - 0.78 * flat)
                let circle = CGRect(x: -radius, y: -radius, width: 2 * radius, height: 2 * radius)
                ring.stroke(Path(ellipseIn: circle), with: track, style: ringStroke)
                if progress > 0 {
                    var active = Path()
                    active.addArc(center: .zero, radius: radius, startAngle: .degrees(-90),
                                  endAngle: .degrees(-90 + progress * 360), clockwise: false)
                    ring.stroke(active, with: accent, style: ringStroke)
                }
            }
            if flat > 0 {
                var bar = context
                bar.opacity = min(1, max(0, (flat - 0.18) / 0.82))
                let start = CGPoint(x: 18, y: barY)
                func line(_ amount: Double) -> Path {
                    var path = Path()
                    path.move(to: start)
                    path.addLine(to: CGPoint(x: start.x + (size.width - 36) * amount, y: start.y))
                    return path
                }
                let stroke = StrokeStyle(lineWidth: 3.5, lineCap: .round)
                bar.stroke(line(1), with: track, style: stroke)
                if progress > 0 { bar.stroke(line(progress), with: accent, style: stroke) }
            }
        }
        .accessibilityHidden(true)
    }
}

enum PanelAppearance: String, CaseIterable {
    case system = "System"
    case light = "Light"
    case dark = "Dark"

    var windowAppearance: NSAppearance? {
        switch self {
        case .system: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
    }
}

@MainActor
final class DrawerState: ObservableObject {
    @Published var progressColor: Color = {
        guard let rgb = UserDefaults.standard.array(forKey: "progressColor") as? [Double], rgb.count == 3 else {
            return Color(nsColor: clockOrange)
        }
        return Color(.sRGB, red: rgb[0], green: rgb[1], blue: rgb[2])
    }()

    func setProgressColor(_ newColor: Color) {
        guard let rgb = NSColor(newColor).usingColorSpace(.sRGB) else { return }
        UserDefaults.standard.set([Double(rgb.redComponent), Double(rgb.greenComponent), Double(rgb.blueComponent)], forKey: "progressColor")
        progressColor = Color(nsColor: rgb)
    }
    @Published var isChangingMaterial = false
    @Published var keyboardNavigation = false
    @Published var fullGlass = UserDefaults.standard.object(forKey: "fullLiquidGlass") as? Bool ?? true
    @Published var fixedBaseHeight: CGFloat?
    @Published var panelExtent: CGFloat = TimerFace.editorHeight
    @Published var editorExtent: CGFloat = TimerFace.editorHeight
    @Published var reveal: CGFloat = 0
    @Published var isOpen = false
    @Published var height: CGFloat = 0
    @Published var appearance = PanelAppearance(rawValue: UserDefaults.standard.string(forKey: "panelAppearance") ?? "") ?? .system
}

struct TimerFace: View {
    static let baseSize = CGSize(width: 267, height: 366)
    static let minimumSize = CGSize(width: 180, height: 140)
    static let regularMinimum = CGSize(width: 250, height: 284)
    static let maximumSize = CGSize(width: 382, height: 366)
    static let editorHeight: CGFloat = 340
    @ObservedObject var store: TimerStore
    @ObservedObject var drawer: DrawerState
    let minimize: () -> Void
    let setAppearance: (PanelAppearance) -> Void
    let setExpanded: (Bool) -> Void
    var setGlass: (Bool) -> Void = { _ in }
    @ViewState private var compactLayout: Bool?
    @ViewState private var skipProgress: Double?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geometry in
            let base = drawer.fixedBaseHeight ?? geometry.size.height - drawer.height
            let size = CGSize(width: geometry.size.width, height: base)
            let compact = compactLayout ?? PanelGeometry.prefersCompact(size, fromCompact: false)
            let content = face(compact: compact, height: base)
                .frame(width: geometry.size.width)
            Group {
                if drawer.editorExtent > drawer.panelExtent {
                    PanelScroll(extendsUnderScroller: true) { content }
                } else {
                    content
                }
            }
                .frame(width: geometry.size.width, height: geometry.size.height, alignment: .top)
                .onChange(of: size, initial: true) { previous, current in
                    let next = PanelGeometry.prefersCompact(current, fromCompact: compact)
                    guard compactLayout != next else { return }
                    withAnimation(previous == current || reduceMotion ? nil : .easeInOut(duration: 0.26)) {
                        compactLayout = next
                    }
                }
        }
    }

    private func face(compact: Bool, height: CGFloat) -> some View {
        let scrollWholePanel = drawer.editorExtent > drawer.panelExtent
        return VStack(spacing: 0) {
            timer(compact: compact, height: height).frame(height: height)
            if drawer.isOpen || drawer.reveal > 0 {
                VStack(spacing: 0) {
                    Divider().padding(.horizontal, 17)
                    DurationEditor(options: Binding(get: { store.session.settings }, set: store.setSettings),
                                   drawer: drawer, setAppearance: setAppearance, setGlass: setGlass,
                                   duration: store.session.settingsDuration, setDuration: store.setDuration)
                }
                .background(PanelControlRegion())
                .frame(height: scrollWholePanel ? nil : drawer.editorExtent)
                .frame(height: scrollWholePanel && drawer.reveal == 1 ? nil : drawer.editorExtent * drawer.reveal, alignment: .top)
                .clipped()
                .disabled(store.session.timeEdit != nil)
                .allowsHitTesting(drawer.isOpen && drawer.reveal >= 0.99 && store.session.timeEdit == nil)
            }
        }
        .environment(\.controlActiveState, .key)
        .environment(\.appearsActive, true)
        .environmentObject(drawer)
    }

    private func timer(compact: Bool, height: CGFloat) -> some View {
        let buttonSize: CGFloat = compact ? 25 : min(38, max(26, 26 + (height - 240) / 6))
        let headerControl: CGFloat = 22
        let headerHeight: CGFloat = compact ? headerControl : 29
        let headerInset: CGFloat = compact ? 13 : 16
        return VStack(spacing: 0) {
            HStack(spacing: 0) {
                NativeTimerButton(symbol: "minus", title: nil, label: "Minimize to menu bar",
                                  symbolSize: 11, action: minimize)
                    .frame(width: headerControl, height: headerControl)
                if !compact && store.session.timeEdit == nil && store.session.availablePhases.count > 1 {
                    modePicker.frame(maxWidth: 332).layoutPriority(1)
                        .padding(.horizontal, 5)
                        .transition(.opacity)
                }
                Spacer(minLength: 0)
                if store.session.timeEdit == nil || drawer.isOpen { settingsButton.frame(width: headerControl, height: headerControl) }
            }
            .frame(maxWidth: .infinity, alignment: .topTrailing)
            .frame(height: headerHeight)
            .overlay {
                ZStack {
                    if compact, let finish = store.session.deadline {
                        finishTime(finish, fontSize: 11)
                    }
                }
                .allowsHitTesting(false)
                .animation(playbackAnimation, value: store.isRunning)
            }
            .padding(.horizontal, headerInset)
            .padding(.top, headerInset - (headerHeight - headerControl) / 2)
            .padding(.bottom, compact ? 0 : 3)

            if let draft = store.session.planner, store.session.isPlanning {
                PlanEditor(draft: draft, store: store, compact: compact, buttonSize: buttonSize)
                    .transition(.opacity.combined(with: .scale(scale: 0.97)))
            } else if let edit = store.session.timeEdit {
                RemainingTimeEditor(store: store, edit: edit, compact: compact, buttonSize: buttonSize)
                    .transition(.opacity)
            } else {
                countdown(compact: compact, buttonSize: buttonSize)
                    .transition(.opacity.combined(with: .scale(scale: 0.97)))
            }
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: store.session.isPlanning)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: store.session.timeEdit != nil)
        .overlay(alignment: .top) {
            PanelGrabber()
                .frame(width: 52, height: 12)
                .padding(.top, 6)
        }
    }

    private func countdown(compact: Bool, buttonSize: CGFloat) -> some View {
        VStack(spacing: 0) {
            GeometryReader { area in
                let size = area.size
                let radius = Dial.radius(in: size)
                ZStack {
                    TimelineView(.animation(minimumInterval: 1.0 / 60, paused: !store.isRunning || skipProgress != nil)) { frame in
                        let progress = store.session.progress(at: frame.date)
                        Dial(color: drawer.progressColor, progress: skipProgress ?? (1 - progress), flat: compact ? 1 : 0)
                    }
                    let clockSize = compact ? Dial.compactFont(in: size) : min(67, radius * 0.61)
                    let pencilSize: CGFloat = compact ? 10 : 12
                    VStack(spacing: compact ? 3 : 6) {
                        if !compact, let finish = store.session.deadline {
                            finishTime(finish, fontSize: min(13, max(11, radius * 0.12)))
                        }
                        Text(store.timeText)
                            .contentTransition(.identity)
                            .font(.system(size: clockSize, weight: .light))
                            .monospacedDigit()
                            .lineLimit(1)
                            .minimumScaleFactor(0.5)
                            .overlay(alignment: .trailing) {
                                Image(systemName: "pencil")
                                    .font(.system(size: pencilSize, weight: .regular))
                                    .foregroundStyle(.secondary)
                                    .alignmentGuide(.trailing) { $0[.leading] - 3 }
                            }
                            .padding(.horizontal, pencilSize + 3)
                            .frame(width: compact ? size.width - 28 : radius * 1.80,
                                   height: clockSize * 0.92)
                            .accessibilityHidden(true)
                            .overlay {
                                ClockEditTarget(time: store.timeText, open: store.beginTimeEdit)
                            }
                        Text(sessionCaption)
                            .font(.system(size: compact ? 11 : min(13, max(11, radius * 0.12))))
                            .foregroundStyle(Color(nsColor: .secondaryLabelColor))
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(.top, compact ? (store.isRunning && !reduceMotion ? 15 : 9) : 0)
                    .animation(playbackAnimation, value: store.isRunning)
                }
            }
            .padding(.top, compact ? 3 : 4)
            .padding(.bottom, compact ? 6 : 5)

            controls(size: buttonSize, compact: compact).frame(maxWidth: 340)
                .padding(.horizontal, 18)
                .padding(.bottom, 8)
        }
    }

    private var playbackAnimation: Animation? {
        reduceMotion ? nil : .easeInOut(duration: 0.22)
    }

    private func finishTime(_ finish: Date, fontSize: CGFloat) -> some View {
        let time = finish.formatted(date: .omitted, time: .shortened)
        return HStack(spacing: 4) {
            Image(systemName: "bell.fill").font(.system(size: min(10, fontSize - 2)))
            Text(time).monospacedDigit()
        }
        .font(.system(size: fontSize, weight: .medium))
        .foregroundStyle(Color(nsColor: .secondaryLabelColor))
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Ends at \(time)")
        .transition(.opacity.combined(with: .offset(y: 5)))
    }

    private var settingsButton: some View {
        SettingsButton(isOpen: drawer.isOpen, toggle: { setExpanded(!drawer.isOpen) })
    }

    private var sessionCaption: String {
        guard store.session.phase == .focus else { return "Break" }
        return "Period \(store.session.round) of \(store.session.rounds)"
    }

    private var modePicker: some View {
        GeometryReader { geometry in
            SessionSelector(phase: store.session.phase, options: store.session.availablePhases, width: geometry.size.width, reduceMotion: reduceMotion, keyboardNavigation: drawer.keyboardNavigation, select: store.select)
                .frame(width: geometry.size.width, height: 24)
                .background(PanelControlRegion())
                .position(x: geometry.size.width / 2, y: geometry.size.height / 2)
        }
        .frame(height: 29)
    }

    private func skip() {
        guard skipProgress == nil else { return }
        guard !reduceMotion else { store.advance(); return }
        let phase = store.session.phase
        let round = store.session.round
        withAnimation(.easeInOut(duration: 0.22), completionCriteria: .logicallyComplete) {
            skipProgress = 1
        } completion: {
            if store.session.phase == phase && store.session.round == round { store.advance() }
            withAnimation(.easeOut(duration: 0.24), completionCriteria: .logicallyComplete) {
                skipProgress = 0
            } completion: {
                withAnimation(.easeOut(duration: 0.16)) { skipProgress = nil }
            }
        }
    }

    private func controls(size: CGFloat, compact: Bool) -> some View {
        return HStack(spacing: 8) {
            if compact {
                NativeTimerButton(symbol: "arrow.counterclockwise", title: nil, label: "Restart session",
                                  enabled: !store.isFresh, small: size < 33, action: store.reset)
                    .frame(width: size, height: size)
            } else {
                NativeTimerButton(symbol: nil, title: "Cancel", label: "Cancel session", capsule: true,
                                  enabled: !store.isFresh, small: size < 33, action: store.reset)
                    .frame(maxWidth: .infinity).frame(height: size)
            }
            NativeTimerButton(symbol: compact ? (store.isRunning ? "pause.fill" : "play.fill") : nil,
                              title: compact ? nil : store.actionTitle, label: "\(store.actionTitle) \(store.session.phase.title)",
                              symbolSize: 12, capsule: true, tint: drawer.progressColor, small: size < 33, action: store.toggle)
                .frame(maxWidth: .infinity).frame(height: size)
            NativeTimerButton(symbol: "forward.end", title: nil, label: "Skip to next session", symbolSize: size < 33 ? 11 : 14, small: size < 33, action: skip)
                .frame(width: size, height: size)
        }
    }
}

private struct MaterialControl<Glass: View, Solid: View>: View {
    @EnvironmentObject private var drawer: DrawerState
    @ViewBuilder var glass: () -> Glass
    @ViewBuilder var solid: () -> Solid

    var body: some View {
        ZStack {
            // Native glass is composited outside the button layer. Keep it live
            // behind the incoming solid face until that face is fully opaque.
            if drawer.fullGlass || drawer.isChangingMaterial {
                glass().allowsHitTesting(drawer.fullGlass)
                    .accessibilityHidden(!drawer.fullGlass)
                    .transition(.identity)
            }
            if !drawer.fullGlass { solid().compositingGroup().transition(.opacity) }
        }
    }
}

struct NativeTimerButton: View {
    let symbol: String?
    let title: String?
    let label: String
    var symbolSize: CGFloat = 14
    var capsule = false
    var tint: Color?
    var enabled = true
    var small = false
    let action: () -> Void

    var body: some View {
        MaterialControl {
            Face(config: self, bezel: .glass)
        } solid: {
            Face(config: self, bezel: .push)
                .background(Color(nsColor: .windowBackgroundColor), in: Capsule())
        }
    }

    private struct Face: NSViewRepresentable {
        let config: NativeTimerButton
        let bezel: NSButton.BezelStyle

        final class Control: NSButton {
            var trigger: (() -> Void)?
            var currentSymbol: String?
            override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
            @objc func invoke() { trigger?() }
        }

        func makeNSView(context: Context) -> Control {
            let button = Control()
            button.setButtonType(.momentaryPushIn)
            button.bezelStyle = bezel
            button.wantsLayer = true
            button.target = button
            button.action = #selector(Control.invoke)
            button.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            PanelControlRegion.views.add(button)
            return button
        }

        func updateNSView(_ button: Control, context: Context) {
            button.borderShape = config.capsule ? .capsule : .circle
            button.controlSize = config.symbol == "minus" ? .mini : (config.small ? .small : .regular)
            if button.currentSymbol != config.symbol {
                button.image = config.symbol.flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: nil) }
                button.currentSymbol = config.symbol
            }
            button.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: config.symbolSize, weight: .regular)
            button.bezelColor = config.tint.map(NSColor.init)
            button.imagePosition = config.symbol == nil ? .noImage : (config.title == nil ? .imageOnly : .imageLeading)
            button.title = config.title ?? ""
            button.font = NSFont.systemFont(ofSize: config.small ? 11 : 13, weight: .medium)
            button.isEnabled = config.enabled
            button.setAccessibilityLabel(config.label)
            button.trigger = config.action
        }

        func sizeThatFits(_ proposal: ProposedViewSize, nsView: Control, context: Context) -> CGSize? {
            proposal.replacingUnspecifiedDimensions(by: nsView.intrinsicContentSize)
        }
    }
}

private struct DurationEditor: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject private var audio = CompletionAudio.shared
    @Binding var options: TimerSettings
    @ObservedObject var drawer: DrawerState
    let setAppearance: (PanelAppearance) -> Void
    let setGlass: (Bool) -> Void
    let duration: (Phase) -> Int
    let setDuration: (Phase, Int, Bool) -> Void

    var body: some View {
        Group {
            if drawer.editorExtent > drawer.panelExtent {
                settingsRows
            } else {
                PanelScroll { settingsRows }
                    .padding(.trailing, -9)
            }
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 8)
        .onDisappear { audio.stopPreview() }
        .onChange(of: options.sound) { _, enabled in if !enabled { audio.silence() } }
        .onChange(of: options.volume) { _, volume in audio.setVolume(volume) }
        .onChange(of: options.tone) { _, _ in audio.stopPreview() }
    }
    private var settingsRows: some View {
        VStack(alignment: .leading, spacing: 3) {
            settingRow("Appearance") {
                SlidingSelector(options: PanelAppearance.allCases, value: drawer.appearance, title: \.rawValue,
                                label: "Appearance", width: 128, reduceMotion: reduceMotion,
                                keyboardNavigation: drawer.keyboardNavigation, slideDuration: 0.20, select: setAppearance)
                    .fixedSize()
            }
            .frame(minHeight: 27)
            optionToggle("Liquid Glass", isOn: Binding(get: { drawer.fullGlass }, set: { setGlass($0) }))
            SecondaryColorRow(color: drawer.progressColor, change: drawer.setProgressColor)
                .frame(height: 24)
            Divider().padding(.vertical, 4)
            sectionTitle("Durations")
            let phases = options.enabledPhases
            DurationFields(phases: phases, duration: duration, change: setDuration)
                .id(phases)
                .frame(height: CGFloat(phases.count * 27 - 3))
            Divider().padding(.vertical, 4)
            sectionTitle("Break schedule")
            optionToggle("Breaks", isOn: $options.shortBreakEnabled)
            optionToggle("Long breaks", isOn: $options.longBreakEnabled)
            Group {
                settingRow(options.longBreakEnabled ? "Long break after" : "Sessions per cycle") {
                    HStack(spacing: 5) {
                        Text("\(options.sessionsPerCycle) \(options.sessionsPerCycle == 1 ? "session" : "sessions")")
                            .monospacedDigit()
                        Stepper("Sessions per cycle", value: $options.sessionsPerCycle, in: 1...24)
                            .labelsHidden()
                    }.fixedSize()
                }
                .frame(minHeight: 24)
            }
            Divider().padding(.vertical, 4)
            sectionTitle("Start automatically")
            if phases.count > 1 { optionToggle("Breaks", isOn: $options.automaticBreaks) }
            optionToggle("Focus sessions", isOn: $options.automaticFocus)
            if options.automaticFocus && options.longBreakEnabled {
                optionToggle("Pause after long breaks", isOn: $options.pauseAfterLongBreak)
            }
            Divider().padding(.vertical, 4)
            sectionTitle("When a session ends")
            optionToggle("Show timer", isOn: $options.showAtCompletion)
            optionToggle("Play sound", isOn: $options.sound)
            if options.sound {
                settingRow("Sound") {
                    HStack(spacing: 5) {
                        Picker("Completion sound", selection: $options.tone) {
                            ForEach(CompletionTone.available, id: \.self) { tone in Text(tone.rawValue).tag(tone) }
                        }
                        .labelsHidden().fixedSize()
                        Button {
                            if audio.previewing { audio.stopPreview() }
                            else { audio.play(options, preview: true) }
                        } label: {
                            Image(systemName: audio.previewing ? "stop.fill" : "speaker.wave.2")
                                .frame(width: 18, height: 18)
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel(audio.previewing ? "Stop preview" : "Preview sound")
                    }
                }
                HStack {
                    Text("Volume")
                    Slider(value: $options.volume, in: 0...1)
                        .accessibilityLabel("Completion volume")
                        .accessibilityValue(options.volume.formatted(.percent.precision(.fractionLength(0))))
                }
            }
        }
        .font(.system(size: 12))
        .toggleStyle(.switch)
        .controlSize(.small)
        .padding(.horizontal, 2)
    }

    private func sectionTitle(_ text: String) -> some View {
        Text(text).font(.system(size: 11, weight: .semibold))
            .foregroundStyle(Color(nsColor: .secondaryLabelColor))
            .padding(.bottom, 2)
            .accessibilityAddTraits(.isHeader)
    }

    private func settingRow<Control: View>(_ title: String, @ViewBuilder control: () -> Control) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 6) {
                Text(title).fixedSize()
                Spacer(minLength: 0)
                control().fixedSize()
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                control()
            }
            .padding(.vertical, 2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func optionToggle(_ title: String, isOn: Binding<Bool>) -> some View {
        HStack(spacing: 4) {
            Text(title).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Toggle(title, isOn: isOn).labelsHidden().fixedSize()
        }
    }

}
