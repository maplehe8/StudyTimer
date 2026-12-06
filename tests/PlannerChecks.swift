import Foundation

@main struct VerifyPlanner {
    static let date = Date(timeIntervalSinceReferenceDate: 1234)
    static func verifyRestore(_ s: Session) throws {
        precondition(s.isValid)
        let restored = try JSONDecoder().decode(Session.self, from: JSONEncoder().encode(s))
        precondition(restored.isValid && restored == s)
    }
    static func finish(_ s: inout Session) {
        if s.deadline == nil { s.toggle(at: date) }
        precondition(s.finishIfDue(at: s.deadline!))
    }
    static func main() throws {
        let legacy = Data(#"{"phase":"focus","round":4,"savedRemaining":1,"deadline":1234}"#.utf8)
        var s = try JSONDecoder().decode(Session.self, from: legacy)
        precondition(s.isValid && s.finishIfDue(at: date))
        precondition(s.isPlanning && s.deadline == nil && s.planner?.step == .goal)
        let pending = s
        s.toggle(at: date); s.advance()
        precondition(s == pending)
        s.takeRecovery(at: date)
        precondition(!s.isPlanning && s.phase == .longBreak && s.deadline != nil)
        try verifyRestore(s); finish(&s); precondition(s.isPlanning && s.planner?.recovery == nil)
        s.planner?.input = 3900; s.planner?.next()
        s.planner?.input = 1500; s.planner?.next()
        s.planner?.input = 300; s.planner?.next()
        let p = s.planner!.times
        precondition(p.focusSummary == "2 × 25m + 15m" && p.breakCount == 2 && p.elapsed == 4500)
        try verifyRestore(s)
        s.planner?.back(); precondition(s.planner?.step == .rest)
        s.planner?.next(); s.startPlan(at: date)
        let phases: [Phase] = [.focus,.shortBreak,.focus,.shortBreak,.focus]
        for (i,t) in [1500,300,1500,300,900].enumerated() {
            precondition(s.phase == phases[i] && s.duration == Double(t)); try verifyRestore(s)
            finish(&s)
        }
        precondition(s.planner?.times == p && s.isPlanning)
        s.planner?.next(); s.planner?.noBreaks()
        precondition(s.planner?.step == .review && s.planner?.times.elapsed == 3900)
        s.startPlan(at: date)
        precondition(s.rounds == 1 && s.duration == 3900)
        finish(&s); precondition(s.isPlanning)
        s.planner?.input = 0; s.planner?.next()
        precondition(s.planner?.step == .goal && s.planner?.canContinue == false); try verifyRestore(s)
        for short in [false, true] {
            for long in [false, true] {
                for auto in [false, true] {
                    var a = Session()
                    let settings = TimerSettings(focus: 2, shortBreak: 1, longBreak: 3, sessionsPerCycle: 3,
                                                 automaticBreaks: auto, automaticFocus: auto, shortBreakEnabled: short, longBreakEnabled: long)
                    _ = a.apply(settings, at: date)
                    for i in 1...3 {
                        precondition(a.phase == .focus && a.round == i)
                        finish(&a)
                        if i < 3 {
                            if short { precondition(a.phase == .shortBreak && (a.deadline != nil) == auto); finish(&a) }
                            precondition((a.deadline != nil) == auto)
                        }
                    }
                    precondition(a.isPlanning && a.deadline == nil)
                    a.planner?.input = 5; a.planner?.next(); a.planner?.input = 2
                    a.planner?.next(); a.planner?.input = 1; a.planner?.next(); a.startPlan(at: date)
                    for i in 1...3 {
                        precondition(a.round == i && a.duration == (i == 3 ? 1 : 2))
                        finish(&a)
                        if i < 3 {
                            precondition(a.phase == .shortBreak && (a.deadline != nil) == auto)
                            finish(&a); precondition((a.deadline != nil) == auto)
                        }
                    }
                    precondition(a.isPlanning && a.planner?.times.total == 5)
                }
            }
        }
        var editable = Session()
        editable.toggle(at: date)
        editable.beginTimeEdit(at: date.addingTimeInterval(30))
        precondition(editable.timeEdit?.seconds == 1470 && editable.deadline == nil)
        editable.editTime(2000)
        editable.planFromClock()
        editable.planner?.input = 0
        try verifyRestore(editable)
        editable.backToClockEditor()
        editable.finishTimeEdit(save: false, at: date)
        precondition(editable.remaining(at: date) == 1470 && editable.deadline != nil)
        editable.beginTimeEdit(at: date)
        editable.editTime(2000); editable.finishTimeEdit(save: true, at: date)
        precondition(editable.remaining(at: date) == 2000 && editable.duration == 2030 && editable.deadline != nil)
        try verifyRestore(editable)
        editable.reset()
        precondition(editable.duration == 1500 && editable.remaining(at: date) == 1500)
        editable.beginTimeEdit(at: date); editable.planFromClock()
        editable.planner?.input = 40; editable.planner?.next(); editable.planner?.input = 10; editable.planner?.next()
        editable.planner?.next(); editable.startPlan(at: date)
        editable.advance(); editable.advance()
        precondition(editable.round == 2 && editable.plan != nil)
        editable.beginTimeEdit(at: date); editable.planFromClock()
        try verifyRestore(editable)
        editable.backToClockEditor(); editable.editTime(21); editable.finishTimeEdit(save: true, at: date)
        precondition(editable.round == 2 && editable.savedRemaining == 21 && editable.deadline == nil)
        print("PASS countdown edit, preserve elapsed progress, save/cancel playback, manual plan and edit restoration")
        print("PASS legacy restore, final focus with all break and auto-start settings, optional recovery, exact and partial blocks, no breaks, elapsed preview, persistence, second cycle, and zero validation")
    }
}
