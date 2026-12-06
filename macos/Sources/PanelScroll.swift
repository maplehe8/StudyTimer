import AppKit
import SwiftUI

@MainActor enum PanelScrollRegistry {
    static let views = NSHashTable<NSScrollView>.weakObjects()
}

private final class DrawerScroller: NSScroller {
    override class var isCompatibleWithOverlayScrollers: Bool { false }
    override var isOpaque: Bool { false }
    override func draw(_ dirtyRect: NSRect) {
        guard isEnabled && knobProportion < 1 else { return }
        let knob = rect(for: .knob)
        let bar = NSRect(x: bounds.maxX - 6, y: knob.minY + 1,
                         width: 3, height: max(0, knob.height - 2))
        NSColor.secondaryLabelColor.withAlphaComponent(0.48).setFill()
        NSBezierPath(roundedRect: bar, xRadius: 1.5, yRadius: 1.5).fill()
    }
}

private struct DrawerDocument<Content: View>: View {
    var content: Content
    var width: CGFloat?

    var body: some View {
        content.frame(width: width, alignment: .topLeading).fixedSize(horizontal: false, vertical: true)
    }
}

private final class DrawerScrollView<Content: View>: NSScrollView {
    var extendsUnderScroller = false

    override func tile() {
        super.tile()
        if extendsUnderScroller {
            // A scrolling timer keeps the same width as the panel itself.
            contentView.frame = NSRect(x: bounds.minX, y: contentView.frame.minY,
                                       width: bounds.width, height: contentView.frame.height)
        }
        guard let host = documentView as? NSHostingView<DrawerDocument<Content>> else { return }
        let width = contentView.bounds.width
        if width > 0, host.rootView.width != width { host.rootView.width = width }
    }
}

struct PanelScroll<Content: View>: NSViewRepresentable {
    var extendsUnderScroller = false
    @ViewBuilder let content: () -> Content

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = DrawerScrollView<Content>()
        scroll.extendsUnderScroller = extendsUnderScroller
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        scroll.scrollerStyle = .legacy
        scroll.verticalScroller = DrawerScroller()
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = false
        scroll.autohidesScrollers = true
        let document = NSHostingView(rootView: DrawerDocument(content: content(), width: nil))
        document.sizingOptions = [.intrinsicContentSize]
        document.translatesAutoresizingMaskIntoConstraints = false
        scroll.documentView = document
        NSLayoutConstraint.activate([
            document.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
            document.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
            document.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor)
        ])
        PanelScrollRegistry.views.add(scroll)
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        (scroll.documentView as? NSHostingView<DrawerDocument<Content>>)?.rootView.content = content()
    }
}
