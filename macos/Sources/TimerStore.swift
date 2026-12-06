import AppKit
import Combine

@MainActor
final class TimerStore: ObservableObject {
    @Published private(set) var session: Session
    @Published private(set) var seconds: Int
    var onChange: (() -> Void)?
    var onFinish: (() -> Void)?
    private let defaults = UserDefaults.standard
    private var timer: Timer?

    init() {
        var initial = Session()
        if let data = defaults.data(forKey: "session"),
           let saved = try? JSONDecoder().decode(Session.self, from: data),
           saved.isValid {
            initial = saved
        }
        session = initial
        seconds = Int(ceil(initial.remaining(at: Date())))
    }

    var isRunning: Bool { session.deadline != nil }
    var isFresh: Bool { !isRunning && session.savedRemaining == session.duration }
    var timeText: String {
        TimerSettings.display(seconds)
    }
    var actionTitle: String { isRunning ? "Pause" : (isFresh ? "Start" : "Resume") }

    func toggle() {
        guard !session.isPlanning else { return }
        let now = Date()
        if session.finishIfDue(at: now) {
            publish(now)
            onFinish?()
            return
        }
        session.toggle(at: now)
        publish(now)
    }

    func editPlanner(_ edit: (inout PlanDraft) -> Void) {
        guard session.isPlanning, var draft = session.planner else { return }
        edit(&draft)
        guard draft != session.planner else { return }
        session.planner = draft
        publish(Date())
    }

    func takeRecovery() {
        let now = Date()
        session.takeRecovery(at: now)
        publish(now)
    }

    func startPlan() {
        let now = Date()
        session.startPlan(at: now)
        publish(now)
    }

    func beginTimeEdit() {
        let now = Date()
        if session.finishIfDue(at: now) {
            publish(now)
            onFinish?()
            return
        }
        session.beginTimeEdit(at: now)
        publish(now)
    }

    func editTime(_ seconds: Int) { session.editTime(seconds); publish(Date()) }

    func finishTimeEdit(save: Bool) {
        let now = Date()
        session.finishTimeEdit(save: save, at: now)
        publish(now)
    }

    func planFromClock() { session.planFromClock(); publish(Date()) }
    func backToClockEditor() { session.backToClockEditor(); publish(Date()) }

    func reset() {
        session.reset()
        publish(Date())
    }

    func advance() {
        session.advance()
        publish(Date())
    }

    func select(_ phase: Phase) {
        guard session.phase != phase else { return }
        session.select(phase)
        publish(Date())
    }

    func setSettings(_ settings: TimerSettings) {
        updateSettings(settings, allowCompletion: true)
    }

    func setDuration(_ phase: Phase, seconds: Int, complete: Bool) {
        guard seconds != session.settingsDuration(phase) else { return }
        var settings = session.settings
        settings[phase] = seconds
        updateSettings(settings, allowCompletion: complete, editedDuration: phase)
    }

    private func updateSettings(_ settings: TimerSettings, allowCompletion: Bool, editedDuration: Phase? = nil) {
        guard settings != session.settings || editedDuration != nil, settings.isValid, session.timeEdit == nil else { return }
        let now = Date()
        var next = session
        let finished = next.apply(settings, at: now, editedDuration: editedDuration)
        // Replacing the leading digits can briefly put the duration below elapsed time.
        // Complete the phase only once the user finishes entering that value.
        guard !finished || allowCompletion else { return }
        session = next
        publish(now)
        if finished { onFinish?() }
    }

    func refresh() {
        let now = Date()
        if session.finishIfDue(at: now) {
            publish(now)
            onFinish?()
        } else {
            updateClock(now)
        }
    }

    private func publish(_ now: Date) {
        if let data = try? JSONEncoder().encode(session) {
            defaults.set(data, forKey: "session")
        }
        updateClock(now)
    }

    private func updateClock(_ now: Date) {
        timer?.invalidate()
        timer = nil
        let remaining = session.remaining(at: now)
        seconds = Int(ceil(remaining))
        onChange?()
        guard isRunning else { return }

        // Align updates to the deadline, including the first tick after resuming.
        let interval = max(0.02, remaining - Double(seconds - 1) + 0.005)
        let next = Timer(timeInterval: interval, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        next.tolerance = 0.04
        RunLoop.main.add(next, forMode: .common)
        timer = next
    }
}
