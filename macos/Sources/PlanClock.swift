import AppKit
import SwiftUI

/// Three editable clock components share one bezel and keep their separators fixed.
struct PlanClock: View {
    let seconds: Int
    let width: CGFloat
    let compact: Bool
    var digitSizeLimit: CGFloat = 49
    let change: (Int) -> Void
    let submit: () -> Void

    var body: some View {
        let fontSize = min(compact ? 31 : 49, width * 0.18, digitSizeLimit)
        VStack(spacing: compact ? 1 : 4) {
            HStack(spacing: 0) {
                ForEach(["hr", "min", "sec"], id: \.self) { unit in
                    Text(unit).font(.system(size: compact ? 9 : 11, weight: .medium))
                        .foregroundStyle(.secondary).frame(maxWidth: .infinity)
                }
            }
            .padding(.horizontal, 6)
            .accessibilityHidden(true)
            Units(seconds: seconds, fontSize: fontSize, change: change, submit: submit)
                .padding(.horizontal, 6)
                .frame(height: fontSize * 1.36)
                .background(Color(nsColor: .textBackgroundColor).opacity(0.48),
                            in: RoundedRectangle(cornerRadius: compact ? 8 : 11, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: compact ? 8 : 11, style: .continuous)
                        .strokeBorder(Color(nsColor: .separatorColor), lineWidth: 0.5)
                        .allowsHitTesting(false)
                }
        }
        .frame(width: width)
    }

    private struct Units: NSViewRepresentable {
        var seconds: Int
        var fontSize: CGFloat
        let change: (Int) -> Void
        let submit: () -> Void

        func makeNSView(context: Context) -> ClockUnits { ClockUnits() }
        func updateNSView(_ view: ClockUnits, context: Context) {
            view.change = change
            view.submit = submit
            view.display(seconds, fontSize: fontSize)
        }
    }
}

private final class ClockCell: NSTextFieldCell {
    private var editor: ClockDigitEditor?
    override func fieldEditor(for controlView: NSView) -> NSTextView? {
        guard let unit = controlView as? ClockUnit else { return nil }
        if editor == nil {
            let view = ClockDigitEditor()
            view.isFieldEditor = true
            view.isRichText = false
            editor = view
        }
        editor?.unit = unit
        return editor
    }
}

private final class ClockDigitEditor: NSTextView {
    weak var unit: ClockUnit?
    override func insertText(_ input: Any, replacementRange: NSRange) {
        let chars = (input as? NSAttributedString)?.string ?? (input as? String ?? "")
        guard let unit, !chars.isEmpty, chars.allSatisfy({ "0123456789".contains($0) }) else { return }
        let range = replacementRange.location == NSNotFound ? selectedRange() : replacementRange
        guard NSMaxRange(range) <= (string as NSString).length else { return }
        let next = (string as NSString).replacingCharacters(in: range, with: chars)
        guard next.count <= 2, let value = Int(next), value <= unit.limit else { return }
        string = next
        setSelectedRange(NSRange(location: min(range.location + chars.count, next.count), length: 0))
        didChangeText()
        if next.count == 2 { unit.advance?() }
    }
    override func paste(_ sender: Any?) {
        if let text = NSPasteboard.general.string(forType: .string) { insertText(text, replacementRange: selectedRange()) }
    }
}

private final class ClockUnit: NSTextField {
    var limit = 59
    var advance: (() -> Void)?
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) {
        super.mouseDown(with: event)
        currentEditor()?.selectAll(nil)
    }
}

private final class ClockUnits: NSView, NSTextFieldDelegate {
    var change: ((Int) -> Void)?
    var submit: (() -> Void)?
    private var fields: [ClockUnit] = []
    private var colons: [NSTextField] = []
    private var values = [0, 0, 0]
    private var typeSize: CGFloat = 0

    init() {
        super.init(frame: .zero)
        for name in ["Hours", "Minutes", "Seconds"] {
            let field = ClockUnit()
            field.cell = ClockCell(textCell: "")
            field.isEditable = true
            field.isSelectable = true
            field.limit = fields.isEmpty ? 99 : 59
            let index = fields.count
            field.advance = { [weak self] in
                guard let self, index < 2 else { return }
                self.fields[index + 1].selectText(nil)
            }
            field.isBezeled = false
            field.drawsBackground = false
            field.alignment = .center
            field.focusRingType = .none
            field.lineBreakMode = .byClipping
            field.delegate = self
            field.setAccessibilityLabel(name)
            addSubview(field)
            fields.append(field)
            PanelControlRegion.views.add(field)
        }
        for _ in 0..<2 {
            let colon = NSTextField(labelWithString: ":")
            colon.alignment = .center
            colon.setAccessibilityElement(false)
            addSubview(colon)
            colons.append(colon)
        }
        fields[0].nextKeyView = fields[1]
        fields[1].nextKeyView = fields[2]
    }

    required init?(coder: NSCoder) { nil }

    func display(_ total: Int, fontSize: CGFloat) {
        values = [total / 3600, total / 60 % 60, total % 60]
        if typeSize != fontSize {
            typeSize = fontSize
            let font = NSFont.monospacedDigitSystemFont(ofSize: fontSize, weight: .light)
            for field in fields + colons { field.font = font }
            needsLayout = true
        }
        for (i, field) in fields.enumerated() where field.currentEditor() == nil {
            field.stringValue = String(format: "%02d", values[i])
        }
    }

    override func layout() {
        super.layout()
        let column = bounds.width / 3
        let height = ceil(fields[0].fittingSize.height)
        for (i, field) in fields.enumerated() {
            field.frame = NSRect(x: CGFloat(i) * column + typeSize * 0.11, y: (bounds.height - height) / 2,
                                 width: column - typeSize * 0.22, height: height)
        }
        for (i, colon) in colons.enumerated() {
            let width = ceil(typeSize * 0.34)
            colon.frame = NSRect(x: CGFloat(i + 1) * column - width / 2, y: (bounds.height - height) / 2,
                                 width: width, height: height)
        }
    }

    func controlTextDidChange(_ notification: Notification) {
        guard let field = notification.object as? ClockUnit, let i = fields.firstIndex(of: field),
              let editor = field.currentEditor() else { return }
        let value = editor.string
        guard value.count <= 2, value.allSatisfy({ "0123456789".contains($0) }),
              (Int(value) ?? 0) <= (i == 0 ? 99 : 59) else {
            editor.string = String(format: "%02d", values[i])
            editor.selectAll(nil)
            return
        }
        values[i] = Int(value) ?? 0
        change?(values[0] * 3600 + values[1] * 60 + values[2])

    }

    func controlTextDidEndEditing(_ notification: Notification) {
        guard let field = notification.object as? ClockUnit, let i = fields.firstIndex(of: field) else { return }
        field.stringValue = String(format: "%02d", values[i])
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        if selector == #selector(NSResponder.insertNewline(_:)) {
            submit?()
            return true
        }
        guard let field = control as? ClockUnit, let i = fields.firstIndex(of: field) else { return false }
        if selector == #selector(NSResponder.moveUp(_:)) || selector == #selector(NSResponder.moveDown(_:)) {
            let increment = selector == #selector(NSResponder.moveUp(_:)) ? 1 : -1
            values[i] = min(i == 0 ? 99 : 59, max(0, values[i] + increment))
            textView.string = String(format: "%02d", values[i])
            textView.selectAll(nil)
            change?(values[0] * 3600 + values[1] * 60 + values[2])
            return true
        }
        return false
    }
}
