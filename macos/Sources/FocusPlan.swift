import Foundation

struct FocusPlan: Codable, Equatable {
    static let maximumTime = 99 * 3600 + 59 * 60 + 59
    var total: Int
    var interval: Int
    var rest: Int
    var usesBreaks: Bool

    var isValid: Bool {
        (1...Self.maximumTime).contains(total) && (1...total).contains(interval)
            && (1...Self.maximumTime).contains(rest)
    }

    var blockCount: Int { usesBreaks && interval > 0 ? (total - 1) / interval + 1 : 1 }
    var breakCount: Int { blockCount - 1 }
    var elapsed: Int { total + breakCount * rest }

    func focusDuration(_ round: Int) -> Int {
        usesBreaks ? min(interval, total - (round - 1) * interval) : total
    }

    static func time(_ seconds: Int) -> String {
        let parts = [(seconds / 3600, "h"), (seconds / 60 % 60, "m"), (seconds % 60, "s")]
        return parts.filter { $0.0 > 0 }.map { "\($0.0)\($0.1)" }.joined(separator: " ")
    }

    var focusSummary: String {
        guard blockCount > 1 else { return Self.time(total) }
        let full = total / interval
        let first = full == 1 ? Self.time(interval) : "\(full) × \(Self.time(interval))"
        return total % interval == 0 ? first : first + " + " + Self.time(total % interval)
    }
}

struct PlanDraft: Codable, Equatable {
    enum Step: String, Codable { case goal, interval, rest, review, recovery }
    var times: FocusPlan
    var step = Step.goal
    var recovery: Phase?

    init(previous: FocusPlan?, settings: TimerSettings) {
        times = previous ?? FocusPlan(total: min(FocusPlan.maximumTime, settings.focus * settings.sessionsPerCycle),
                                      interval: settings.focus, rest: settings.shortBreak, usesBreaks: settings.shortBreakEnabled)
        recovery = settings.longBreakEnabled ? .longBreak : (settings.shortBreakEnabled ? .shortBreak : nil)
    }

    var input: Int {
        get {
            switch step {
            case .goal: times.total
            case .interval: times.interval
            case .rest: times.rest
            default: 0
            }
        }
        set {
            let value = min(FocusPlan.maximumTime, max(0, newValue))
            switch step {
            case .goal: times.total = value
            case .interval: times.interval = value
            case .rest: times.rest = value
            default: break
            }
        }
    }

    var canContinue: Bool {
        switch step {
        case .goal, .rest: input > 0
        case .interval: input > 0
        case .review: times.isValid
        case .recovery: false
        }
    }

    mutating func next() {
        guard canContinue else { return }
        switch step {
        case .goal:
            times.interval = min(times.interval, times.total)
            step = .interval
        case .interval:
            times.interval = min(times.interval, times.total)
            times.usesBreaks = true
            if times.breakCount == 0 { times.rest = max(1, times.rest) }
            step = times.breakCount > 0 ? .rest : .review
        case .rest: step = .review
        default: break
        }
    }

    mutating func noBreaks() {
        guard step == .interval else { return }
        times.usesBreaks = false
        times.interval = min(times.total, max(1, times.interval))
        times.rest = max(1, times.rest)
        step = .review
    }

    mutating func back() {
        switch step {
        case .interval: step = .goal
        case .rest: step = .interval
        case .review: step = times.breakCount > 0 ? .rest : .interval
        default: break
        }
    }

    var isRestorable: Bool {
        let range = 0...FocusPlan.maximumTime
        guard [times.total, times.interval, times.rest].allSatisfy(range.contains),
              recovery != .focus else { return false }
        switch step {
        case .goal: return true
        case .interval: return times.total > 0
        case .rest: return times.total > 0 && (1...times.total).contains(times.interval)
        case .review: return times.isValid
        case .recovery: return recovery != nil
        }
    }
}
