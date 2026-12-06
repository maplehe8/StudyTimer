import AppKit
import SwiftUI

struct SecondaryColorRow: NSViewRepresentable {
    let color: Color
    let change: (Color) -> Void

    final class Row: NSStackView {
        let well = NSColorWell(style: .minimal)
        var change: ((Color) -> Void)?

        init() {
            super.init(frame: .zero)
            let label = NSButton(title: "Secondary color", target: self, action: #selector(togglePicker))
            label.isBordered = false
            label.alignment = .left
            label.font = .systemFont(ofSize: 12)
            label.setAccessibilityElement(false)
            label.refusesFirstResponder = true
            label.setContentHuggingPriority(.defaultLow, for: .horizontal)
            well.controlSize = .small
            well.supportsAlpha = false
            well.setAccessibilityLabel("Secondary color")
            well.pulldownTarget = self
            well.pulldownAction = #selector(togglePicker)
            well.target = self
            well.action = #selector(changed)
            spacing = 4
            alignment = .centerY
            addArrangedSubview(label)
            addArrangedSubview(well)
            well.widthAnchor.constraint(equalToConstant: 36).isActive = true
        }
        required init?(coder: NSCoder) { nil }

        @objc func togglePicker() {
            if well.isActive && NSColorPanel.shared.isVisible {
                closePicker()
            } else {
                well.activate(true)
                NSColorPanel.shared.makeKeyAndOrderFront(nil)
            }
        }

        func closePicker() {
            guard well.isActive else { return }
            well.deactivate()
            NSColorPanel.shared.close()
        }

        @objc private func changed() { change?(Color(nsColor: well.color)) }
    }

    func makeNSView(context: Context) -> Row { Row() }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: Row, context: Context) -> CGSize? {
        CGSize(width: proposal.width ?? nsView.fittingSize.width, height: 24)
    }

    func updateNSView(_ row: Row, context: Context) {
        row.change = change
        let selected = NSColor(color)
        if row.well.color != selected { row.well.color = selected }
    }

    static func dismantleNSView(_ row: Row, coordinator: ()) { row.closePicker() }
}
