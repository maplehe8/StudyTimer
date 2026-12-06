import Foundation

@main
struct Checks {
    static func main() throws {
        let start = Date(timeIntervalSinceReferenceDate: 0)
        var session = Session()
        precondition(session.phase == .focus && session.round == 1)
        precondition(session.remaining(at: start) == 1500)
        session.toggle(at: start)
        session.toggle(at: start.addingTimeInterval(73.25))
        precondition(session.remaining(at: start.addingTimeInterval(9000)) == 1426.75)
        session.toggle(at: start.addingTimeInterval(9000))
        let persisted = try JSONDecoder().decode(Session.self, from: JSONEncoder().encode(session))
        precondition(persisted == session && persisted.isValid)
        precondition(!session.finishIfDue(at: start.addingTimeInterval(10426)))
        precondition(session.finishIfDue(at: start.addingTimeInterval(10426.75)))
        precondition(!session.finishIfDue(at: start.addingTimeInterval(300000)))
        precondition(session.phase == .shortBreak && session.remaining(at: start) == 300)
        session.advance()
        for round in 2...4 {
            precondition(session.round == round && session.phase == .focus)
            session.toggle(at: start)
            precondition(session.finishIfDue(at: start.addingTimeInterval(2000)))
            if round == 4 {
                precondition(session.isPlanning && session.planner?.recovery == .longBreak)
                session.takeRecovery(at: start)
                precondition(session.remaining(at: start) == 900)
                precondition(session.finishIfDue(at: start.addingTimeInterval(900)) && session.isPlanning)
            } else {
                precondition(session.phase == .shortBreak && session.remaining(at: start) == 300)
                session.advance()
            }
        }
        precondition(session.round == 1 && session.phase == .focus)
        session = Session()
        session.select(.longBreak)
        precondition(session.round == 4)
        session.toggle(at: start)
        session.reset()
        precondition(session.deadline == nil && session.remaining(at: start) == 900)
        print("PASS focus, pause/resume, persistence, late wake, single completion, break lengths, four-session cycle, reset")
    }
}
