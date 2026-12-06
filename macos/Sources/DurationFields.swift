import AppKit
import SwiftUI

struct DurationFields: NSViewRepresentable {
    let phases: [Phase]
    let duration: (Phase) -> Int
    let change: (Phase, Int, Bool) -> Void

    func makeNSView(context: Context) -> Rows { Rows(phases: phases) }
    func updateNSView(_ rows: Rows, context: Context) {
        rows.onEdit = { phase, text in
            if let seconds = TimerSettings.parse(text) { change(phase, seconds, false) }
        }
        rows.onCommit = { phase, text in
            if let seconds = TimerSettings.parse(text) { change(phase, seconds, true) }
        }
        rows.display(Dictionary(uniqueKeysWithValues: phases.map { ($0, TimerSettings.display(duration($0))) }))
    }

    final class Rows: NSStackView {
        var onEdit: ((Phase, String) -> Void)?
        var onCommit: ((Phase, String) -> Void)?
        private var fields: [Field] = []
        private let phases: [Phase]

        init(phases: [Phase] = Phase.allCases) {
            self.phases = phases
            super.init(frame: .zero)
            orientation = .vertical
            alignment = .leading
            spacing = 3
            for phase in phases {
                let title = NSTextField(labelWithString: phase.title)
                title.font = .systemFont(ofSize: 12)
                title.setContentCompressionResistancePriority(.required, for: .horizontal)
                let field = Field()
                field.cell = DurationCell(textCell: "")
                field.isEditable = true
                field.isSelectable = true
                field.isBezeled = true
                field.bezelStyle = .roundedBezel
                field.drawsBackground = true
                field.controlSize = .small
                field.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
                field.alignment = .right
                field.setAccessibilityLabel("\(phase.title) duration")
                let i = fields.count
                field.onEdit = { [weak self] text in self?.onEdit?(phase, text) }
                field.onCommit = { [weak self] text in self?.onCommit?(phase, text) }
                field.onComplete = { [weak self] in
                    guard let self else { return }
                    self.fields[i].commitEntry()
                    if i + 1 < self.fields.count {
                        self.fields[i + 1].beginAtFirstDigit()
                    } else {
                        self.window?.makeFirstResponder(nil)
                    }
                }
                fields.append(field)
                let row = NSStackView(views: [title, NSView(), field])
                row.spacing = 2
                addArrangedSubview(row)
                NSLayoutConstraint.activate([
                    row.widthAnchor.constraint(equalTo: widthAnchor),
                    row.heightAnchor.constraint(equalToConstant: 24),
                    field.widthAnchor.constraint(equalToConstant: 60)
                ])
            }
        }
        required init?(coder: NSCoder) { nil }

        func display(_ values: [Phase: String]) {
            for (i, phase) in phases.enumerated() {
                let field = fields[i]
                guard field.currentEditor() == nil, let text = values[phase] else { continue }
                let value = TimerSettings.parse(text).map(TimerSettings.display) ?? text
                if field.stringValue != value { field.stringValue = value }
            }
        }
    }

    final class Field: NSTextField {
        var onEdit: ((String) -> Void)?
        var onComplete: (() -> Void)?
        var onCommit: ((String) -> Void)?
        private var pendingText: String?

        func edited(_ text: String) {
            pendingText = text
            onEdit?(text)
        }
        func commitEntry() {
            guard let text = pendingText else { return }
            pendingText = nil
            onCommit?(text)
        }
        override func textDidEndEditing(_ notification: Notification) {
            commitEntry()
            super.textDidEndEditing(notification)
        }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        func beginAtFirstDigit() {
            scrollToVisible(bounds)
            selectText(nil)
            (currentEditor() as? DigitEditor)?.prepare(first: true)
        }
        override func mouseDown(with event: NSEvent) {
            let entering = currentEditor() == nil
            super.mouseDown(with: event)
            (currentEditor() as? DigitEditor)?.prepare(first: entering)
        }
        override func becomeFirstResponder() -> Bool {
            let result = super.becomeFirstResponder()
            if result { (currentEditor() as? DigitEditor)?.prepare(first: true) }
            return result
        }
        override func performKeyEquivalent(with event: NSEvent) -> Bool {
            if let editor = currentEditor() as? DigitEditor,
               event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command {
                switch event.charactersIgnoringModifiers {
                case "a": editor.selectAll(nil)
                case "v": editor.paste(nil)
                case "c": editor.copy(nil)
                case "x": editor.cut(nil)
                default: return super.performKeyEquivalent(with: event)
                }
                return true
            }
            return super.performKeyEquivalent(with: event)
        }
    }

    final class DurationCell: NSTextFieldCell {
        private var digits: DigitEditor?
        override func fieldEditor(for controlView: NSView) -> NSTextView? {
            guard let field = controlView as? Field else { return nil }
            if digits == nil {
                let editor = DigitEditor()
                editor.isFieldEditor = true
                editor.isRichText = false
                editor.isAutomaticTextCompletionEnabled = false
                digits = editor
            }
            digits?.field = field
            return digits
        }
    }

    final class DigitEditor: NSTextView {
        weak var field: Field?
        private var typedMinutes = ""
        private var initialSeconds = 0
        private var separator: Int { (string as NSString).range(of: ":").location }
        private var length: Int { (string as NSString).length }
        private var slot: Int {
            let i = min(selectedRange().location, max(0, length - 1))
            return i == separator ? i + 1 : i
        }
        private func selectSlot(_ index: Int) {
            guard length > 0 else { return }
            setSelectedRange(NSRange(location: min(max(0, index), length - 1), length: 1))
        }
        func prepare(first: Bool) {
            guard separator != NSNotFound else { return }
            let oldSlot = slot
            if let duration = TimerSettings.parse(string) {
                string = String(format: "%02d:%02d", duration / 60, duration % 60)
            }
            typedMinutes = ""
            selectSlot(first ? 0 : oldSlot)
        }
        private func publish() {
            didChangeText()
            field?.edited(string)
        }
        @discardableResult private func replaceSlot(_ index: Int, with digit: String) -> Bool {
            let r = NSRange(location: index, length: 1)
            textStorage?.replaceCharacters(in: r, with: digit)
            if separator == 3 && string.hasPrefix("0") {
                textStorage?.deleteCharacters(in: NSRange(location: 0, length: 1))
            }
            let isZero = string.allSatisfy { $0 == "0" || $0 == ":" }
            if isZero {
                textStorage?.replaceCharacters(in: NSRange(location: length - 1, length: 1), with: "1")
            }
            publish()
            return !isZero || index != length - 1
        }

        override func insertText(_ input: Any, replacementRange: NSRange) {
            let text = (input as? NSAttributedString)?.string ?? (input as? String ?? "")
            guard !text.isEmpty, separator != NSNotFound else { return }
            if text == ":" {
                if let minutes = Int(typedMinutes) {
                    let duration = max(1, minutes * 60 + initialSeconds)
                    string = String(format: "%02d:%02d", duration / 60, duration % 60)
                    publish()
                }
                typedMinutes = ""
                selectSlot(separator + 1)
                return
            }
            if text.count > 1 { insertDuration(text); return }
            guard "0123456789".contains(text) else { return }
            if selectedRange().length == length {
                string = "00:01"
                selectSlot(0)
            }
            if separator == 1 { prepare(first: true) }
            let index = slot
            if index == 0 {
                typedMinutes = text
                initialSeconds = Int(string.suffix(2)) ?? 0
            } else if !typedMinutes.isEmpty {
                typedMinutes = typedMinutes.count < 3 ? typedMinutes + text : ""
            }
            guard index != separator + 1 || Int(text)! < 6 else { return }
            let oldLength = length
            guard replaceSlot(index, with: text) else { selectSlot(index); return }
            if length < oldLength { selectSlot(0) }
            else if index == length - 1 { field?.onComplete?() }
            else { selectSlot(index + (index + 1 == separator ? 2 : 1)) }
        }

        private func insertDuration(_ source: String) {
            let clean = source.trimmingCharacters(in: .whitespacesAndNewlines)
            var time = clean
            if !time.contains(":") {
                guard (1...5).contains(time.count), time.allSatisfy({ "0123456789".contains($0) }) else { return }
                let digits = String(repeating: "0", count: max(0, 3 - time.count)) + time
                time = String(digits.dropLast(2)) + ":" + digits.suffix(2)
            }
            guard let duration = TimerSettings.parse(time) else { return }
            string = String(format: "%02d:%02d", duration / 60, duration % 60)
            publish()
            field?.onComplete?()
        }
        override func paste(_ sender: Any?) {
            if let text = NSPasteboard.general.string(forType: .string) { insertDuration(text) }
        }
        override func cut(_ sender: Any?) { copy(sender); deleteBackward(sender) }
        override func deleteBackward(_ sender: Any?) {
            typedMinutes = ""
            if selectedRange().length == length {
                string = "00:01"; publish(); selectSlot(0); return
            }
            let index = max(0, slot - (slot - 1 == separator ? 2 : 1))
            replaceSlot(index, with: "0"); selectSlot(index)
        }
        override func deleteForward(_ sender: Any?) {
            typedMinutes = ""
            if selectedRange().length == length { deleteBackward(sender); return }
            let index = slot
            replaceSlot(index, with: "0"); selectSlot(index)
        }
        override func moveRight(_ sender: Any?) {
            typedMinutes = ""
            selectSlot(slot + (slot + 1 == separator ? 2 : 1))
        }
        override func moveLeft(_ sender: Any?) {
            typedMinutes = ""
            selectSlot(slot - (slot - 1 == separator ? 2 : 1))
        }
    }
}
