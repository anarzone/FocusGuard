import Foundation

enum PushWords {
    /// What it does, and how it's doing so far: "3 so far: you were back at
    /// work within 10 minutes after 2. Without one, 3 times in 17."
    static func settings(_ memory: PushMemory, without: PushHistory, now: Date) -> String {
        if let until = memory.restsUntil, now < until {
            return String(localized: "It didn't get you back to work more often than saying nothing, so it rests until \(until.formatted(.dateTime.day().month(.wide))).", comment: "A date")
        }
        let what = String(localized: "One card a day at most: after 10 minutes on distractions, while your goal is open. Never while a tool works, in a call or on a break.")
        guard !memory.judged.isEmpty else { return what }
        let so = String(localized: "So far you were back at work within 10 minutes \(memory.wentBack) of \(memory.judged.count) times.", comment: "Two counts")
        guard without.times >= PushRules.enoughWithout else { return what + " " + so }
        return what + " " + so + " " + String(localized: "Without a card: \(without.back) of \(without.times).", comment: "Two counts: how often they went back to work by themselves")
    }
}
