import AppKit
import SwiftUI

struct SessionSelector: View {
    let phase: Phase
    var options = Phase.allCases
    let width: CGFloat
    let reduceMotion: Bool
    var keyboardNavigation = false
    let select: (Phase) -> Void

    var body: some View {
        SlidingSelector(options: options, value: phase, title: \.title, label: "Session type",
                        width: width, reduceMotion: reduceMotion, keyboardNavigation: keyboardNavigation, select: select)
    }
}

struct SlidingSelector<Option: Hashable>: View {
    let options: [Option]
    let value: Option
    let title: KeyPath<Option, String>
    let label: String
    let width: CGFloat
    let reduceMotion: Bool
    var keyboardNavigation = false
    var slideDuration: Double = 0.23
    let select: (Option) -> Void

    @GestureState private var dragX: CGFloat?

    private var selection: Binding<Option> { Binding(get: { value }, set: { select($0) }) }
    private var slide: Animation? { reduceMotion ? nil : .snappy(duration: slideDuration, extraBounce: 0) }

    var body: some View {
        let layout = Layout(width: width, labels: options.map { $0[keyPath: title] })
        let selected = options.firstIndex(of: value) ?? 0
        let position = dragX.map(layout.position(at:)) ?? CGFloat(selected)
        let thumb = layout.thumb(at: position)
        let shape = RoundedRectangle(cornerRadius: 5, style: .continuous)

        ZStack(alignment: .leading) {
            shape.fill(Color(nsColor: .labelColor).opacity(0.065))
            ForEach(1..<options.count, id: \.self) { index in
                Rectangle()
                    .fill(Color(nsColor: .separatorColor))
                    .frame(width: 1, height: 10)
                    .offset(x: layout.segments[index].minX - 0.5)
                    .opacity(min(1, max(0, abs(position - CGFloat(index) + 0.5) - 0.5)))
            }
            shape.fill(Color(nsColor: .unemphasizedSelectedContentBackgroundColor))
                .frame(width: thumb.width)
                .offset(x: thumb.minX)
            HStack(spacing: 0) {
                ForEach(options.indices, id: \.self) { index in
                    Text(options[index][keyPath: title])
                        .font(.system(size: layout.fontSize))
                        .foregroundStyle(Color(nsColor: .labelColor))
                        .lineLimit(1)
                        .frame(width: layout.segments[index].width)
                }
            }
        }
        .frame(width: width, height: Layout.trackHeight)
        .clipShape(shape)
        .frame(height: 24)
        .contentShape(Rectangle())
        .animation(slide, value: value)
        .animation(dragX == nil ? slide : nil, value: dragX != nil)
        .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .local)
            .updating($dragX) { value, x, _ in
                guard abs(value.translation.width) > 2 else { return }
                x = value.location.x
            }
            .onEnded { value in
                guard value.location.y >= -8, value.location.y <= 32 else { return }
                let index = layout.segments.firstIndex { value.location.x < $0.maxX } ?? options.count - 1
                select(options[index])
            })
        .allowsWindowActivationEvents()
        .focusable()
        .focusEffectDisabled(!keyboardNavigation)
        .onMoveCommand { direction in
            if direction == .left && selected > 0 { select(options[selected - 1]) }
            if direction == .right && selected + 1 < options.count { select(options[selected + 1]) }
        }
        .accessibilityRepresentation {
            Picker(label, selection: selection) {
                ForEach(options, id: \.self) { Text($0[keyPath: title]).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
        }
    }

    private struct Layout {
        static var trackHeight: CGFloat { 18 }
        let fontSize: CGFloat
        let segments: [CGRect]

        init(width: CGFloat, labels titles: [String]) {
            let available = max(0, width)
            func labelWidths(_ size: CGFloat) -> [CGFloat] {
                let font = NSFont.systemFont(ofSize: size)
                return titles.map { ceil(($0 as NSString).size(withAttributes: [.font: font]).width) }
            }
            let preferredSize: CGFloat = 11
            let natural = labelWidths(preferredSize).reduce(0, +)
            fontSize = min(preferredSize, max(8, preferredSize * (available - 36) / natural))
            let labels = labelWidths(fontSize)
            let total = labels.reduce(0, +)
            let scale = min(1, available / total)
            let padding = max(0, available - total) / CGFloat(labels.count)
            var leading: CGFloat = 0
            segments = labels.enumerated().map { index, label in
                let trailing = index == labels.count - 1 ? available : leading + floor(label * scale + padding)
                let rect = CGRect(x: leading, y: 0, width: trailing - leading, height: 0)
                leading = trailing
                return rect
            }
        }

        func position(at x: CGFloat) -> CGFloat {
            for index in segments.indices.dropFirst() {
                let left = segments[index - 1].midX, right = segments[index].midX
                if x <= right { return CGFloat(index - 1) + max(0, (x - left) / max(1, right - left)) }
            }
            return CGFloat(segments.count - 1)
        }

        func thumb(at position: CGFloat) -> CGRect {
            let index = Int(position), fraction = position - CGFloat(index)
            let left = segments[index], right = segments[min(index + 1, segments.count - 1)]
            return CGRect(x: left.minX + (right.minX - left.minX) * fraction, y: 0,
                          width: left.width + (right.width - left.width) * fraction, height: Self.trackHeight)
        }
    }
}
