import SwiftUI

struct PlanEditor: View {
    let draft: PlanDraft
    @ObservedObject var store: TimerStore
    let compact: Bool
    let buttonSize: CGFloat
    @EnvironmentObject private var drawer: DrawerState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var title: String {
        switch draft.step {
        case .goal: "How long do you want to study?"
        case .interval: "How often do you want a break?"
        case .rest: "How long should each break be?"
        case .review: "Your plan"
        case .recovery: ""
        }
    }

    var body: some View {
        let sideInset: CGFloat = compact ? 11 : 16
        let contentLimit: CGFloat = 302
        return VStack(spacing: compact ? 12 : 8) {
            GeometryReader { geometry in
                let width = min(contentLimit, geometry.size.width - 2 * sideInset)
                let tight = geometry.size.height < 108
                let shortLayout = geometry.size.height < 180
                VStack(spacing: tight ? 2 : (compact || shortLayout ? 5 : 14)) {
                    if !tight { heading(size: compact || shortLayout ? 16 : 21, width: width) }
                    if draft.step == .review {
                        review(tight: tight).frame(width: width)
                    } else {
                        PlanClock(seconds: draft.input, width: width, compact: compact,
                                  digitSizeLimit: tight ? 26 : (shortLayout ? 32 : 49),
                                  change: { value in store.editPlanner { $0.input = value } }, submit: next)
                        if !compact && draft.step == .interval {
                            noBreaksButton.frame(width: 104, height: 28)
                        }
                    }
                }
                .padding(.top, tight && draft.step != .review ? 12 : 0)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .overlay(alignment: .top) {
                    if tight {
                        // Keep both lines between the minimize and settings controls.
                        heading(size: draft.step == .review ? 13 : 12, width: geometry.size.width - 76)
                            .offset(y: draft.step == .review ? -22 : -18)
                    }
                }
                .id(draft.step)
                .transition(.opacity)
            }
            HStack(spacing: compact ? 5 : 8) {
                if compact && draft.step == .interval {
                    NativeTimerButton(symbol: "chevron.backward", title: nil, label: "Back", symbolSize: 10,
                                      small: true) { store.editPlanner { $0.back() } }
                        .frame(width: buttonSize, height: buttonSize)
                } else if draft.step != .goal {
                    action("Back", primary: false) { store.editPlanner { $0.back() } }
                } else if store.session.timeEdit != nil {
                    action("Back", primary: false, perform: store.backToClockEditor)
                } else if draft.recovery != nil {
                    action("Take break", primary: false) { store.takeRecovery() }
                }
                if compact && draft.step == .interval {
                    noBreaksButton.frame(width: 76, height: buttonSize)
                }
                action(draft.step == .review ? "Start" : "Next", primary: true,
                       enabled: draft.canContinue, perform: next)
            }
            .frame(maxWidth: contentLimit)
            .padding(.horizontal, sideInset)
            .padding(.bottom, 8)
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: draft.step)
    }

    private func heading(size: CGFloat, width: CGFloat) -> some View {
        Text(title)
            .font(.system(size: size, weight: .semibold))
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .frame(width: width)
            .accessibilityAddTraits(.isHeader)
    }

    private var noBreaksButton: some View {
        NativeTimerButton(symbol: nil, title: "No breaks", label: "No breaks",
                          capsule: true, small: true) { store.editPlanner { $0.noBreaks() } }
    }

    private func review(tight: Bool) -> some View {
        let times = draft.times
        return VStack(spacing: tight ? 2 : 7) {
            row("Focus", times.focusSummary)
            row("Breaks", times.breakCount == 0 ? "None" :
                    (times.breakCount == 1 ? FocusPlan.time(times.rest) : "\(times.breakCount) × \(FocusPlan.time(times.rest))"))
            if !tight { Divider() }
            row("Total", FocusPlan.time(times.elapsed))
        }
        .font(.system(size: tight ? 10 : (compact ? 12 : 13)))
        .padding(.horizontal, tight ? 4 : 10)
    }

    private func row(_ name: String, _ value: String) -> some View {
        HStack(spacing: 4) {
            Text(name).foregroundStyle(.secondary)
            Spacer(minLength: 0)
            Text(value).fontWeight(.medium).monospacedDigit().multilineTextAlignment(.trailing)
        }
        .accessibilityElement(children: .combine)
    }

    private func action(_ title: String, primary: Bool, enabled: Bool = true, perform: @escaping () -> Void) -> some View {
        NativeTimerButton(symbol: nil, title: title, label: title, capsule: true,
                          tint: primary ? drawer.progressColor : nil, enabled: enabled,
                          small: buttonSize < 33, action: perform)
            .frame(maxWidth: .infinity).frame(height: buttonSize)
    }

    private func next() {
        guard draft.canContinue else { return }
        if draft.step == .review { store.startPlan() }
        else { store.editPlanner { $0.next() } }
    }
}

struct RemainingTimeEditor: View {
    @ObservedObject var store: TimerStore
    let edit: Session.TimeEdit
    let compact: Bool
    let buttonSize: CGFloat
    @EnvironmentObject private var drawer: DrawerState

    var body: some View {
        VStack(spacing: 0) {
            GeometryReader { geometry in
                let tight = geometry.size.height < 108
                let width = min(302, geometry.size.width - (compact ? 24 : 32))
                VStack(spacing: compact ? 5 : 14) {
                    if !tight { heading }
                    PlanClock(seconds: edit.seconds, width: width, compact: compact,
                              change: store.editTime, submit: { store.finishTimeEdit(save: true) })
                    if !compact && store.session.planner == nil {
                        NativeTimerButton(symbol: nil, title: "New session", label: "New session",
                                          capsule: true, small: true, action: store.planFromClock)
                            .frame(width: 104, height: 28)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .overlay(alignment: .top) {
                    if tight { heading.offset(y: -22) }
                }
            }
            HStack(spacing: compact ? 5 : 8) {
                NativeTimerButton(symbol: nil, title: "Cancel", label: "Cancel time edit", capsule: true,
                                  small: buttonSize < 33) { store.finishTimeEdit(save: false) }
                    .frame(maxWidth: .infinity)
                if compact && store.session.planner == nil {
                    NativeTimerButton(symbol: "calendar.badge.plus", title: nil, label: "New session",
                                      symbolSize: 11, small: true, action: store.planFromClock)
                        .frame(width: buttonSize)
                }
                NativeTimerButton(symbol: nil, title: "Save", label: "Save time", capsule: true,
                                  tint: drawer.progressColor, enabled: edit.seconds > 0,
                                  small: buttonSize < 33) { store.finishTimeEdit(save: true) }
                    .frame(maxWidth: .infinity)
            }
            .frame(maxWidth: 340).frame(height: buttonSize)
            .padding(.horizontal, compact ? 9 : 18)
            .padding(.bottom, 8)
        }
    }

    private var heading: some View {
        Text("Edit time").font(.system(size: compact ? 13 : 21, weight: .semibold))
            .accessibilityAddTraits(.isHeader)
    }
}
