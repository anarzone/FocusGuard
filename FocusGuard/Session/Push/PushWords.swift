import Foundation

enum PushWords {
    /// What it does, and how it's doing so far.
    /// - Parameter quietInCalls: calls are only noticed while "Stay quiet during calls" is on.
    static func settings(_ memory: PushMemory, quietInCalls: Bool, now: Date) -> String {
        if let until = memory.restsUntil, now < until {
            let date = until.formatted(.dateTime.day().month(.wide))
            return memory.restsFor == .letGo
                ? String(localized: "You let the last \(PushRules.letGo) cards go by, so it rests until \(date).", comment: "A count, always 4, then a date")
                : String(localized: "The card didn't get you back to work more often than no card, so it rests until \(date).", comment: "A date")
        }
        let what = quietInCalls
            ? String(localized: "One card a day at most: after 10 minutes on distractions, while your goal is open. Never while a tool works, in a call or on a break.")
            : String(localized: "One card a day at most: after 10 minutes on distractions, while your goal is open. Never while a tool works or on a break.")
        guard memory.after.times > 0 else { return what }
        let so = String(localized: "So far you were back at work within 10 minutes \(memory.after.back) of \(memory.after.times) times.", comment: "Two counts")
        guard let before = memory.before, before.times >= PushRules.enoughBefore else { return what + " " + so }
        return what + " " + so + " " + String(localized: "Before there was a card: \(before.back) of \(before.times).", comment: "Two counts: how often they went back to work by themselves")
    }
}
