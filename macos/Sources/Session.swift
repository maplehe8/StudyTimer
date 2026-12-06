import Foundation

enum Phase: String, Codable, CaseIterable {
    case focus, shortBreak, longBreak
    var title: String {
        switch self {
        case .focus: "Focus"
        case .shortBreak: "Break"
        case .longBreak: "Long Break"
        }
    }
}

enum CompletionTone: String, Codable, CaseIterable {
    case basso = "Basso", blow = "Blow", bottle = "Bottle", frog = "Frog", funk = "Funk"
    case glass = "Glass", hero = "Hero", morse = "Morse", ping = "Ping", pop = "Pop"
    case purr = "Purr", sosumi = "Sosumi", submarine = "Submarine", tink = "Tink"

    var file: URL { URL(fileURLWithPath: "/System/Library/Sounds").appendingPathComponent(rawValue + ".aiff") }
    static let available = allCases.filter { FileManager.default.isReadableFile(atPath: $0.file.path) }
}

struct TimerSettings: Codable, Equatable {
    var focus = 1500
    var shortBreak = 300
    var longBreak = 900
    var sessionsPerCycle = 4
    var automaticBreaks = false
    var automaticFocus = false
    var sound = true
    var tone: CompletionTone = .glass
    var volume = 1.0
    var showAtCompletion = true
    var pauseAfterLongBreak = false
    var shortBreakEnabled = true
    var longBreakEnabled = true

    var enabledPhases: [Phase] {
        [.focus] + (shortBreakEnabled ? [.shortBreak] : []) + (longBreakEnabled ? [.longBreak] : [])
    }

    subscript(_ phase: Phase) -> Int {
        get {
            switch phase {
            case .focus: focus
            case .shortBreak: shortBreak
            case .longBreak: longBreak
            }
        }
        set {
            switch phase {
            case .focus: focus = newValue
            case .shortBreak: shortBreak = newValue
            case .longBreak: longBreak = newValue
            }
        }
    }

    var isValid: Bool {
        (0...1).contains(volume) && (1...24).contains(sessionsPerCycle)
            && Phase.allCases.allSatisfy { (1...59999).contains(self[$0]) }
    }

    static func display(_ seconds: Int) -> String {
        String(format: "%d:%02d", seconds / 60, seconds % 60)
    }

    // A whole number denotes minutes. A colon separates minutes and seconds.
    static func parse(_ text: String) -> Int? {
        let parts = text.trimmingCharacters(in: .whitespacesAndNewlines)
            .split(separator: ":", omittingEmptySubsequences: false)
        guard (1...2).contains(parts.count), parts.allSatisfy({ !$0.isEmpty && $0.allSatisfy(\.isNumber) }),
              let minutes = Int(parts[0]), minutes <= 999 else { return nil }
        var seconds = 0
        if parts.count == 2 {
            guard parts[1].count <= 2, let value = Int(parts[1]), value < 60 else { return nil }
            seconds = value
        }
        let total = minutes * 60 + seconds
        return total > 0 ? total : nil
    }
}

extension TimerSettings {
    init(from decoder: Decoder) throws {
        self.init()
        let values = try decoder.container(keyedBy: CodingKeys.self)
        focus = try values.decode(Int.self, forKey: .focus)
        shortBreak = try values.decode(Int.self, forKey: .shortBreak)
        longBreak = try values.decode(Int.self, forKey: .longBreak)
        sessionsPerCycle = try values.decode(Int.self, forKey: .sessionsPerCycle)
        automaticFocus = try values.decode(Bool.self, forKey: .automaticFocus)
        automaticBreaks = try values.decode(Bool.self, forKey: .automaticBreaks)
        sound = try values.decode(Bool.self, forKey: .sound)
        if let saved = try values.decodeIfPresent(String.self, forKey: .tone),
           let choice = CompletionTone(rawValue: saved), CompletionTone.available.contains(choice) { tone = choice }
        volume = try values.decodeIfPresent(Double.self, forKey: .volume) ?? volume
        showAtCompletion = try values.decodeIfPresent(Bool.self, forKey: .showAtCompletion) ?? showAtCompletion
        pauseAfterLongBreak = try values.decodeIfPresent(Bool.self, forKey: .pauseAfterLongBreak) ?? pauseAfterLongBreak
        shortBreakEnabled = try values.decodeIfPresent(Bool.self, forKey: .shortBreakEnabled) ?? shortBreakEnabled
        longBreakEnabled = try values.decodeIfPresent(Bool.self, forKey: .longBreakEnabled) ?? longBreakEnabled
    }
}

struct Session: Codable, Equatable {
    private(set) var phase: Phase = .focus
    private(set) var round = 1
    private(set) var savedRemaining = TimeInterval(TimerSettings().focus)
    private(set) var deadline: Date?
    private var customSettings: TimerSettings?
    var settings: TimerSettings { customSettings ?? TimerSettings() }
    private(set) var plan: FocusPlan?
    private var plannedFocusLength: Int?
    private var plannedBreaksEnabled: Bool?
    private var takesPlannedBreaks: Bool { plannedBreaksEnabled ?? plan?.usesBreaks ?? false }
    private var nextPlan: FocusPlan? {
        guard var next = plan else { return nil }
        if let plannedFocusLength {
            next.total = min(FocusPlan.maximumTime, next.blockCount * plannedFocusLength)
            next.interval = plannedFocusLength
        }
        next.usesBreaks = takesPlannedBreaks
        return next
    }
    var planner: PlanDraft?
    struct TimeEdit: Codable, Equatable {
        var seconds: Int
        let resume: Bool
    }
    private(set) var timeEdit: TimeEdit?
    private var adjustedDuration: TimeInterval?
    var isPlanning: Bool { planner != nil && planner?.step != .recovery }
    func settingsDuration(_ phase: Phase) -> Int {
        guard let plan else { return settings[phase] }
        switch phase {
        case .focus: return plannedFocusLength ?? (plan.usesBreaks ? plan.interval : plan.total)
        case .shortBreak: return plan.rest
        case .longBreak: return settings.longBreak
        }
    }

    var rounds: Int { plan?.blockCount ?? settings.sessionsPerCycle }
    var availablePhases: [Phase] {
        if planner != nil { return [] }
        if plan != nil { return takesPlannedBreaks && round < rounds ? [.focus, .shortBreak] : [.focus] }
        return settings.enabledPhases
    }

    var duration: TimeInterval {
        if let adjustedDuration { return adjustedDuration }
        guard let plan else { return TimeInterval(settings[phase]) }
        return TimeInterval(phase == .focus ? (plannedFocusLength ?? plan.focusDuration(round)) : plan.rest)
    }

    func remaining(at date: Date) -> TimeInterval {
        min(duration, max(0, deadline?.timeIntervalSince(date) ?? savedRemaining))
    }

    func progress(at date: Date) -> Double {
        (duration - remaining(at: date)) / duration
    }

    var isValid: Bool {
        guard settings.isValid, plan?.isValid != false, planner?.isRestorable != false,
              plannedFocusLength.map({ (1...59999).contains($0) }) != false,
              (1...rounds).contains(round), plan == nil || ((planner == nil || timeEdit != nil) && phase != .longBreak),
              timeEdit.map({ (0...FocusPlan.maximumTime).contains($0.seconds) && deadline == nil }) != false,
              planner?.step != .recovery || planner?.recovery == phase,
              !isPlanning || deadline == nil, duration > 0 else { return false }
        return (0...duration).contains(savedRemaining)
    }

    mutating func toggle(at date: Date) {
        guard !isPlanning && timeEdit == nil else { return }
        if deadline == nil {
            deadline = date.addingTimeInterval(savedRemaining)
        } else {
            savedRemaining = remaining(at: date)
            deadline = nil
        }
    }

    mutating func beginTimeEdit(at date: Date) {
        guard !isPlanning, timeEdit == nil else { return }
        let running = deadline != nil
        if running { toggle(at: date) }
        timeEdit = TimeEdit(seconds: min(FocusPlan.maximumTime, Int(ceil(savedRemaining))), resume: running)
    }

    mutating func editTime(_ seconds: Int) {
        timeEdit?.seconds = min(FocusPlan.maximumTime, max(0, seconds))
    }

    mutating func finishTimeEdit(save: Bool, at date: Date) {
        guard let edit = timeEdit, !isPlanning, !save || edit.seconds > 0 else { return }
        if save && edit.seconds != Int(ceil(savedRemaining)) {
            adjustedDuration = duration - savedRemaining + Double(edit.seconds)
            savedRemaining = Double(edit.seconds)
        }
        timeEdit = nil
        if edit.resume { toggle(at: date) }
    }

    mutating func planFromClock() {
        guard timeEdit != nil, planner == nil else { return }
        planner = PlanDraft(previous: nextPlan, settings: settings)
        planner?.recovery = nil
    }

    mutating func backToClockEditor() {
        guard timeEdit != nil, planner?.step == .goal else { return }
        planner = nil
    }

    mutating func reset() {
        adjustedDuration = nil
        deadline = nil
        savedRemaining = duration
    }

    mutating func apply(_ changes: TimerSettings, at date: Date, editedDuration: Phase? = nil) -> Bool {
        guard changes.isValid, timeEdit == nil else { return false }
        let elapsed = duration - remaining(at: date)
        let running = deadline != nil
        let previous = settings
        customSettings = changes
        if plan != nil {
            // The confirmed plan owns the block count. An explicit duration edit
            // changes the current and following blocks without renumbering them.
            if previous.focus != changes.focus || editedDuration == .focus { plannedFocusLength = changes.focus }
            if previous.shortBreak != changes.shortBreak || editedDuration == .shortBreak { plan?.rest = changes.shortBreak }
            if previous.shortBreakEnabled != changes.shortBreakEnabled {
                plannedBreaksEnabled = changes.shortBreakEnabled
                if !takesPlannedBreaks && phase == .shortBreak { advance(); return false }
            }
        } else {
            round = phase == .longBreak ? changes.sessionsPerCycle : min(round, changes.sessionsPerCycle)
            if isPlanning {
                if let recovery = planner?.recovery, !changes.enabledPhases.contains(recovery) { planner?.recovery = nil }
                reset()
                return false
            }
            if !changes.enabledPhases.contains(phase) {
                if planner?.step == .recovery { returnToPlanner() }
                else { nextFocus() }
                return false
            }
        }
        if previous[phase] == changes[phase] && editedDuration != phase {
            // A sound, volume, or scheduling change leaves a running deadline intact.
            return finishIfDue(at: date)
        }
        adjustedDuration = nil
        savedRemaining = max(0, duration - elapsed)
        if savedRemaining == 0 {
            finish(at: date)
            return true
        }
        deadline = running ? date.addingTimeInterval(savedRemaining) : nil
        return false
    }

    mutating func select(_ selection: Phase) {
        guard timeEdit == nil, availablePhases.contains(selection) else { return }
        if plan != nil {
            if phase == .shortBreak && selection == .focus { round += 1 }
            phase = selection
            reset()
            return
        }
        phase = selection
        if selection == .longBreak { round = settings.sessionsPerCycle }
        if selection == .shortBreak && round == settings.sessionsPerCycle { round = 1 }
        reset()
    }

    mutating func advance() {
        guard !isPlanning && timeEdit == nil else { return }
        if planner?.step == .recovery { returnToPlanner(); return }
        if plan != nil {
            if phase == .focus && round == rounds { openPlanner(); return }
            if phase == .focus && takesPlannedBreaks {
                phase = .shortBreak
            } else {
                round += 1
                phase = .focus
            }
            reset()
            return
        }
        if phase == .focus && round == settings.sessionsPerCycle && settings.longBreakEnabled {
            select(.longBreak)
        } else if phase == .focus && settings.shortBreakEnabled {
            phase = .shortBreak
            reset()
        } else {
            nextFocus()
        }
    }

    private mutating func nextFocus() {
        round = round % settings.sessionsPerCycle + 1
        select(.focus)
    }

    private mutating func finish(at date: Date) {
        if planner?.step == .recovery { returnToPlanner(); return }
        if phase == .focus && round == rounds { openPlanner(); return }
        let stopAfterCycle = phase == .longBreak && settings.pauseAfterLongBreak
        advance()
        if !stopAfterCycle && (phase == .focus ? settings.automaticFocus : settings.automaticBreaks) {
            toggle(at: date)
        }
    }

    private mutating func openPlanner() {
        let draft = PlanDraft(previous: nextPlan, settings: settings)
        plan = nil
        plannedFocusLength = nil
        plannedBreaksEnabled = nil
        planner = draft
        phase = .focus
        round = 1
        reset()
    }

    mutating func takeRecovery(at date: Date) {
        guard planner?.step == .goal, let recovery = planner?.recovery else { return }
        planner?.step = .recovery
        phase = recovery
        reset()
        toggle(at: date)
    }

    private mutating func returnToPlanner() {
        planner?.step = .goal
        planner?.recovery = nil
        round = 1
        phase = .focus
        reset()
    }

    mutating func startPlan(at date: Date) {
        guard let draft = planner, draft.step == .review, draft.times.isValid else { return }
        plan = draft.times
        plannedFocusLength = nil
        plannedBreaksEnabled = nil
        planner = nil
        timeEdit = nil
        round = 1
        phase = .focus
        reset()
        toggle(at: date)
    }

    @discardableResult
    mutating func finishIfDue(at date: Date) -> Bool {
        guard let deadline, date >= deadline else { return false }
        finish(at: date)
        return true
    }
}
