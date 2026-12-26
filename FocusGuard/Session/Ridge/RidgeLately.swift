import Foundation

/// The last days as Apps & Sites shows them: the picture of each, and when
/// every app and site was in front.
struct RidgeLately: Equatable, Sendable {
    /// Oldest first, today last.
    let dates: [Date]
    let days: [Date: RidgeDay]
    /// When today started, for turning seconds into a time of day.
    let start: Date
    /// By app or site, then by day, in seconds from that day's start.
    let spans: [String: [Date: [RidgeTrace.Span]]]

    var today: Date? { dates.last }

    /// The three hours that hold most of an app's time, as seconds from the
    /// day's start. Nil when it's spread out, or too little to say.
    func mostly(_ key: String) -> ClosedRange<TimeInterval>? {
        let days = spans[key] ?? [:], hour: TimeInterval = 3600
        guard days.count >= Self.mostlyDays else { return nil }
        var hours = [TimeInterval](repeating: 0, count: 26)
        for span in days.values.joined() {
            var at = span.start
            while at < span.end {
                let index = min(hours.count - 1, max(0, Int(at / hour))), next = min(span.end, Double(index + 1) * hour)
                guard next > at else { break }
                hours[index] += next - at
                at = next
            }
        }
        let all = hours.reduce(0, +)
        guard all >= Self.mostlySeconds else { return nil }
        let sums = (0...(hours.count - Self.mostlyHours)).map { from in hours[from..<from + Self.mostlyHours].reduce(0, +) }
        guard let most = sums.max(), most >= all * Self.mostlyShare, let from = sums.firstIndex(of: most) else { return nil }
        return Double(from) * hour...Double(from + Self.mostlyHours) * hour
    }

    static let count = 7
    static let mostlyHours = 3
    static let mostlyDays = 3
    static let mostlyShare = 0.6
    static let mostlySeconds: TimeInterval = 15 * 60
}
