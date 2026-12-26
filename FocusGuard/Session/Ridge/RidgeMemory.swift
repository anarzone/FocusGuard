import Foundation

/// What the window has said and asked, kept between launches, so it doesn't
/// say the same thing every day and asks about something once.
struct RidgeMemory: Codable, Equatable {
    /// When each finding was last the one shown first.
    private(set) var said: [String: Date] = [:]
    /// What the user said to leave as it is.
    private(set) var leftAlone: Set<String> = []
    private(set) var answeredAt: Date?

    /// A finding counts as said for this many days after.
    static let saidDays = 3
    /// No other question for this long after an answer.
    static let quietDays = 7

    /// - Parameter day: the day being looked at: what was said on it doesn't
    ///   count, or the finding would change each time the window opens.
    func saidLately(on day: Date, calendar: Calendar = .current) -> Set<RidgeFinding.Kind> {
        let from = calendar.startOfDay(-Self.saidDays, from: day)
        return Set(said.filter { $0.value >= from && $0.value < day }.compactMap { RidgeFinding.Kind(rawValue: $0.key) })
    }

    func mayAsk(now: Date) -> Bool {
        answeredAt.map { now.timeIntervalSince($0) >= Double(Self.quietDays) * 86_400 } ?? true
    }

    mutating func note(_ kind: RidgeFinding.Kind, on day: Date) { said[kind.rawValue] = day }

    mutating func answered(_ key: String, leaveIt: Bool, now: Date) {
        answeredAt = now
        if leaveIt { leftAlone.insert(key) }
    }

    /// The answer was taken back: as if it hadn't been given. What was said
    /// since then stays said.
    mutating func takeBack(to before: RidgeMemory) {
        answeredAt = before.answeredAt
        leftAlone = before.leftAlone
    }

    /// Forgets that something was to be left as it is: it may be asked about again.
    mutating func forget(_ key: String) { leftAlone.remove(key) }
    mutating func leaveAlone(_ key: String) { leftAlone.insert(key) }

    // MARK: Kept

    static let key = "ridge.memory"

    static func load(_ defaults: UserDefaults = UITestMode.defaults) -> RidgeMemory {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(RidgeMemory.self, from: $0) } ?? RidgeMemory()
    }

    func save(_ defaults: UserDefaults = UITestMode.defaults) {
        if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: Self.key) }
    }
}
