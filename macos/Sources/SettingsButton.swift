import AppKit
import SwiftUI

struct SettingsButton: NSViewRepresentable {
    let isOpen: Bool
    let toggle: () -> Void

    final class Control: NSButton {
        var toggle: (() -> Void)?
        @objc func invoke() { toggle?() }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    }

    func makeNSView(context: Context) -> Control {
        let button = Control()
        button.title = ""
        button.isBordered = false
        button.setButtonType(.momentaryPushIn)
        button.imagePosition = .imageOnly
        button.image = NSImage(systemSymbolName: "gearshape", accessibilityDescription: nil)
        button.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 12, weight: .regular)
        button.contentTintColor = .secondaryLabelColor
        button.target = button
        button.action = #selector(Control.invoke)
        PanelControlRegion.views.add(button)
        return button
    }

    func updateNSView(_ button: Control, context: Context) {
        button.setAccessibilityLabel(isOpen ? "Close settings" : "Settings")
        button.toggle = toggle
    }
}
