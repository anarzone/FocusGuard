import SwiftData
import XCTest
@testable import FocusGuard

/// The day's rules: the same results as the engine in the design, silence
/// below every floor, nothing told that chance could explain, and days that
/// start when the user's do.
@MainActor
final class RidgeTests: XCTestCase {
    typealias F = CoachFixture
    private let hour: TimeInterval = 3600

    // MARK: - The design's own sample days

    /// 24 made-up days and what the design's engine makes of them.
    private struct Sample: Decodable {
        struct Day: Decodable {
            let spans: [[Double]]
            let runs: [[Double]]
            let sessions: [[Double]]
        }
        struct Expected: Decodable {
            struct Ask: Decodable { let key: String; let ended: Int; let of: Int; let back: Double }
            struct Best: Decodable { let hour: Int; let rate: Double; let overall: Double; let past: [Int]; let chance: Double; let told: Bool }
            struct Lead: Decodable {
                let from: String, to: String, began: Int, of: Int, chance: Double, seconds: Double, past: [Int], byChance: Double, told: Bool
            }
            let stretches: Int, middle: Double, deepADay: Double, usualDay: Double, satADay: Double
            let ask: Ask, best: Best, lead: Lead
            let tries: [[Int]], perDay: [[Double]], story: [[String]]
        }
        let apps: [String]
        let days: [Day]
        let expect: Expected
    }

    private func sample() throws -> (days: [RidgeDay], expect: Sample.Expected, inputs: [RidgeInput]) {
        let url = try XCTUnwrap(Bundle(for: RidgeTests.self).url(forResource: "ridge-sample", withExtension: "json"))
        let sample = try JSONDecoder().decode(Sample.self, from: Data(contentsOf: url))
        let inputs = sample.days.enumerated().map { index, day in
            RidgeInput(day: F.at(index, 0),
                       pieces: day.spans.map {
                           .init(start: $0[0] * 60, end: $0[1] * 60, kind: .init(rawValue: Int($0[2]))!, key: sample.apps[Int($0[3])])
                       },
                       runs: day.runs.map { .init(start: $0[0] * 60, seconds: $0[1] * 60) },
                       tries: day.sessions.map { .init(minutes: Int($0[1]), finished: $0[2] == 1) })
        }
        return (inputs.map(RidgeDay.read), sample.expect, inputs)
    }

    func testItMatchesTheDesignsEngine() throws {
        let (days, expect, _) = try sample()
        let known = RidgeKnown.make(days)
        XCTAssertEqual(days.map(\.stretches.count), expect.perDay.map { Int($0[0]) })
        for (day, wanted) in zip(days, expect.perDay) {
            XCTAssertEqual(RidgeMath.total(day.stretches) { $0.held } / 60, wanted[1], accuracy: 0.01)
            XCTAssertEqual(RidgeMath.total(day.stretches) { $0.worked } / 60, wanted[2], accuracy: 0.01)
        }
        XCTAssertEqual(days.flatMap(\.stretches).count, expect.stretches)
        XCTAssertEqual(try XCTUnwrap(known.middleStretch) / 60, expect.middle, accuracy: 0.01)
        XCTAssertEqual(Double(days.flatMap(\.stretches).filter { $0.held >= RidgeRules.deep }.count) / 24, expect.deepADay, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(known.usualDay) / 60, expect.usualDay, accuracy: 0.01)
        XCTAssertEqual(known.usualSat / 60, expect.satADay, accuracy: 0.01)

        let question = try XCTUnwrap(known.question)
        XCTAssertEqual(question.key, expect.ask.key)
        XCTAssertEqual([question.ended, question.of], [expect.ask.ended, expect.ask.of])
        XCTAssertEqual(question.back / 60, expect.ask.back, accuracy: 0.01)

        let best = try XCTUnwrap(known.bestHours.found)
        XCTAssertEqual(best.hour, expect.best.hour)
        XCTAssertEqual(best.rate, expect.best.rate, accuracy: 0.0001)
        XCTAssertEqual(best.overall, expect.best.overall, accuracy: 0.0001)
        XCTAssertEqual(known.bestHours.checks.map { $0.held ? 1 : 0 }, expect.best.past)
        XCTAssertEqual(known.bestHours.byChance, expect.best.chance, accuracy: 0.0001)
        XCTAssertEqual(known.bestHours.isTold, expect.best.told)

        let lead = try XCTUnwrap(known.leadsOff.found)
        XCTAssertEqual([lead.from, lead.to], [expect.lead.from, expect.lead.to])
        XCTAssertEqual([lead.times, lead.of], [expect.lead.began, expect.lead.of])
        XCTAssertEqual(lead.chance, expect.lead.chance, accuracy: 0.0001)
        XCTAssertEqual(lead.seconds, expect.lead.seconds, accuracy: 0.5)
        XCTAssertEqual(known.leadsOff.checks.map { $0.held ? 1 : 0 }, expect.lead.past)
        XCTAssertEqual(known.leadsOff.byChance, expect.lead.byChance, accuracy: 0.0001)
        XCTAssertEqual(known.leadsOff.isTold, expect.lead.told)
        XCTAssertEqual(known.lengths.map { [$0.minutes, $0.started, $0.finished] }, expect.tries)

        // Four days in a row: what's said each day, and not the same twice.
        var said: Set<RidgeFinding.Kind> = []
        for (day, wanted) in zip(days.suffix(4), expect.story) {
            let found = RidgeFinding.all(on: day, known: known, saidLately: said)
            XCTAssertEqual(found.map(\.kind.rawValue), wanted)
            if let first = found.first(where: { $0.kind != .question }) { said.insert(first.kind) }
        }
        XCTAssertGreaterThan(said.count, 2)
    }

    // MARK: - One day

    private func piece(_ start: Double, _ minutes: Double, _ kind: RidgeInput.Kind, _ key: String = "xcode") -> RidgeInput.Piece {
        .init(start: start * 60, end: (start + minutes) * 60, kind: kind, key: key)
    }

    private func read(_ pieces: [RidgeInput.Piece], runs: [RidgeInput.Run] = []) -> RidgeDay {
        .read(RidgeInput(day: F.at(0, 0), pieces: pieces, runs: runs))
    }

    func testAShortLookElsewhereDoesntEndAStretchAndALongerOneDoes() {
        let day = read([piece(0, 20, .work), piece(20, 0.8, .neutral, "finder"), piece(20.8, 10, .work),
                        piece(30.8, 1.5, .neutral, "notes"), piece(32.3, 10, .work)])
        XCTAssertEqual(day.stretches.map { ($0.held / 60 * 10).rounded() / 10 }, [30.8, 10])
        XCTAssertEqual(day.stretches.first?.endedBy?.key, "notes")
        XCTAssertEqual(day.stretches.first?.endedBy?.kind, .neutral)
        XCTAssertEqual(day.stretches.first?.endedBy?.seconds ?? 0, 90, accuracy: 0.01)
        XCTAssertNil(day.stretches.last?.endedBy)
    }

    func testNothingTrackedEndsAStretchToo() {
        let day = read([piece(0, 20, .work), piece(25, 10, .work)])
        XCTAssertEqual(day.stretches.count, 2)
        XCTAssertNil(day.stretches.first?.endedBy, "Nothing on the Mac ended it")
    }

    func testTimeAwayCostsNothingWhileAToolWorksAndAllOfItAfter() throws {
        // Away for 6 minutes; the tool is done after 4 of them.
        let run = RidgeInput.Run(start: 18 * 60, seconds: 6 * 60)
        let long = read([piece(0, 20, .work), piece(20, 6, .distraction, "x.com"), piece(26, 10, .work)], runs: [run])
        XCTAssertEqual(long.stretches.count, 2, "2 minutes after its answer is over the grace")
        XCTAssertEqual(long.sat, 120, accuracy: 0.5)
        XCTAssertEqual(try XCTUnwrap(long.stretches.first?.endedBy).seconds, 120, accuracy: 0.5)

        // Back half a minute after it was done.
        let short = read([piece(0, 20, .work), piece(20, 4.5, .distraction, "x.com"), piece(24.5, 10, .work)], runs: [run])
        XCTAssertEqual(short.stretches.count, 1)
        let stretch = try XCTUnwrap(short.stretches.first)
        XCTAssertEqual(stretch.waited, 240, accuracy: 0.5)
        XCTAssertEqual(stretch.held, 30.5 * 60, accuracy: 0.5, "The wait isn't time held")
    }

    func testWithNoRunsLoggedAllTimeAwayCounts() {
        let day = read([piece(0, 20, .work), piece(20, 6, .distraction, "x.com"), piece(26, 10, .work)])
        XCTAssertEqual(day.stretches.count, 2)
        XCTAssertEqual(day.sat, 0)
        XCTAssertEqual(day.leads["xcode"]?.to, ["x.com": 1])
    }

    func testOnlyWorkOrSomethingNeutralLeadsOffAndOnlyRightBeforeIt() {
        let day = read([piece(0, 20, .work), piece(20, 5, .distraction, "x.com"), piece(25, 5, .distraction, "youtube.com"),
                        piece(30, 10, .call, "zoom"), piece(40, 5, .distraction, "x.com"),
                        piece(45, 10, .work, "notes"), piece(120, 5, .distraction, "x.com")])
        XCTAssertEqual(day.leads.keys.sorted(), ["xcode"], "Not x.com, not the call, not notes an hour before")
        XCTAssertEqual(day.distractions, 1)
    }

    /// Going from one distraction to the next said "x.com leads you off" on no evidence.
    func testOneDistractionAfterAnotherIsNeverTold() {
        let days = (0..<20).map { index in
            RidgeDay.read(RidgeInput(day: F.at(index, 0), pieces: [piece(0, 60, .work), piece(65, 5, .distraction, "x.com"),
                                                                 piece(70, 5, .distraction, "youtube.com")]))
        }
        let known = RidgeKnown.make(days)
        XCTAssertNil(known.leadsOff.found)
        XCTAssertFalse(known.leadsOff.isTold)
    }

    func testLeavingTheMacIsntBlamedOnWhatCameNext() {
        // Asleep for an hour, five seconds in the Finder, then work.
        let day = read([piece(0, 30, .work), piece(90, 0.1, .neutral, "finder"), piece(90.1, 20, .work)])
        XCTAssertEqual(day.stretches.count, 2)
        XCTAssertNil(day.stretches.first?.endedBy)
    }

    func testACallEndsAStretchAndIsNeitherWorkNorLost() {
        let day = read([piece(0, 20, .work), piece(20, 30, .call, "zoom"), piece(50, 10, .work)])
        XCTAssertEqual(day.stretches.map(\.endedBy?.kind), [.call, nil])
        XCTAssertEqual(day.tracked, 30 * 60, accuracy: 0.5)
    }

    func testWorkedByAnHourOfTheDay() {
        let day = read([piece(10, 40, .work), piece(60, 30, .work)])
        XCTAssertEqual(day.worked(until: 0), 0)
        XCTAssertEqual(day.worked(until: hour), 40 * 60, accuracy: 0.5)
        XCTAssertEqual(day.worked(until: 30 * hour), 70 * 60, accuracy: 0.5)
        XCTAssertEqual(day.worked, 70 * 60, accuracy: 0.5)
    }

    // MARK: - The picture

    func testTheMountainClimbsSlidesAndWaitsForATool() throws {
        let runs = [RidgeInput.Run(start: 24 * 60, seconds: 10 * 60, project: "store")]
        let day = read([piece(0, 25, .work), piece(25, 9, .distraction, "x.com"), piece(34, 6, .distraction, "x.com"), piece(40, 20, .work)], runs: runs)
        let heights = day.trace.heights
        XCTAssertEqual(heights.count, 90, "Half an hour after the last thing, for the slope down")
        XCTAssertEqual(heights[24], 0.5, accuracy: 0.01, "25 minutes is halfway up")
        XCTAssertEqual(heights[33], heights[24], accuracy: 0.001, "Waiting for the tool keeps the height")
        XCTAssertLessThan(heights[39], heights[33] / 2, "Staying away after its answer doesn't")
        XCTAssertGreaterThan(heights[59], heights[40])
        XCTAssertEqual(try XCTUnwrap(heights.last), 0, accuracy: 0.01)
        XCTAssertEqual(day.trace.away, [.init(start: 34 * 60, end: 40 * 60)], "Free while the tool worked")
        XCTAssertEqual(try XCTUnwrap(day.trace.tools["store"]).map { ($0 * 10).rounded() / 10 }, [0, 0, 0.6, 0.4, 0, 0, 0, 0, 0])
    }

    func testTodayIsDrawnUpToNowAndAnEmptyDayHasNothingToDraw() {
        var input = RidgeInput(day: F.at(0, 0), pieces: [piece(0, 25, .work)])
        input.until = 40 * 60
        XCTAssertEqual(RidgeDay.read(input).trace.heights.count, 40)
        XCTAssertEqual(read([]).trace, RidgeTrace())
        XCTAssertEqual(RidgeTrace.usual([]), [])
    }

    func testAUsualDayIsTheAverageAndAPreviewClimbsFromHere() throws {
        let long = read([piece(0, 60, .work)]).trace, none = RidgeTrace()
        XCTAssertEqual(try XCTUnwrap(RidgeTrace.usual([long, none]).dropFirst(50).first), long.heights[50] / 2, accuracy: 0.001)
        let climb = RidgeTrace.preview(from: 0.3, minutes: 45)
        XCTAssertEqual(climb.firstIndex(of: try XCTUnwrap(climb.max())), 44)
        XCTAssertGreaterThan(climb[0], 0.3)
        XCTAssertLessThan(try XCTUnwrap(climb.last), 0.02)
    }

    // MARK: - Floors and chance

    func testNothingIsSaidOnTooFewDays() throws {
        let (days, _, _) = try sample()
        let known = RidgeKnown.make(Array(days.prefix(RidgeRules.namingDays - 1)))
        XCTAssertNil(known.bestHours.found)
        XCTAssertNil(known.leadsOff.found)
        XCTAssertNil(known.question)
        XCTAssertNil(known.usual(by: 10 * hour))
        XCTAssertNil(RidgeClock.window(known.days))
        XCTAssertEqual(RidgeKnown.make([]).suggestion(), .init(minutes: 25, reason: .start))
        XCTAssertEqual(RidgeFinding.all(on: days[0], known: .make([])).filter { $0.kind != .sat }.map(\.kind), [.longest])
        // Found on 7 days, but not checked on enough of them yet to be told.
        XCTAssertFalse(RidgeKnown.make(Array(days.prefix(10))).bestHours.isTold)
    }

    func testEachDayIsJudgedWithOnlyTheDaysBeforeIt() throws {
        let (days, _, _) = try sample()
        let all = RidgeKnown.make(days).bestHours.checks
        let earlier = RidgeKnown.make(Array(days.prefix(20))).bestHours.checks
        let shared = Set(all.map(\.day)).intersection(earlier.map(\.day))
        XCTAssertGreaterThan(shared.count, 5)
        XCTAssertEqual(all.filter { shared.contains($0.day) }, earlier.filter { shared.contains($0.day) },
                       "Later days change nothing about earlier ones")
    }

    func testLuckIsTheChanceOfBeingRightThatOften() {
        func checks(_ held: Int, of count: Int, chance: Double) -> [RidgeCheck] {
            (0..<count).map { RidgeCheck(day: F.at($0, 0), held: $0 < held, chance: chance) }
        }
        XCTAssertEqual(RidgeMath.luck(checks(0, of: 5, chance: 0.5)), 1, accuracy: 0.0001)
        XCTAssertEqual(RidgeMath.luck(checks(3, of: 3, chance: 0.5)), 0.125, accuracy: 0.0001)
        XCTAssertEqual(RidgeMath.luck(checks(9, of: 14, chance: 0.5)), 0.2120, accuracy: 0.001, "9 of 14 is luck")
        XCTAssertLessThan(RidgeMath.luck(checks(11, of: 14, chance: 0.5)), RidgeRules.luck)
    }

    /// Turn every day round by its own amount and no hour is special any more.
    func testOnShuffledDaysItRarelyFindsBestHours() throws {
        let (_, _, inputs) = try sample()
        var random = Seeded(state: 11), told = 0
        let copies = 40, whole: TimeInterval = 24 * 3600
        for _ in 0..<copies {
            let days = inputs.map { input -> RidgeDay in
                let turn = Double(random.next() % 86_400)
                var input = input
                input.pieces = input.pieces.map { piece in
                    let start = (piece.start + turn).truncatingRemainder(dividingBy: whole)
                    return .init(start: start, end: min(whole, start + piece.seconds), kind: piece.kind, key: piece.key)
                }.sorted { $0.start < $1.start }
                return .read(input)
            }
            if RidgeKnown.make(days).bestHours.isTold { told += 1 }
        }
        XCTAssertLessThanOrEqual(told, copies / 10)
    }

    private struct Seeded: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return state >> 16
        }
    }

    // MARK: - The question and the length

    func testTheQuestionStopsOnceAnsweredOrLeftAlone() throws {
        let (days, expect, _) = try sample()
        XCTAssertNil(RidgeKnown.make(days, mayAsk: false).question)
        XCTAssertNotEqual(RidgeKnown.make(days, leftAlone: [expect.ask.key]).question?.key, expect.ask.key)
    }

    func testTheLengthIsTheUsersOwnAndFitsBeforeACall() throws {
        let (days, _, _) = try sample()
        let known = RidgeKnown.make(days)
        XCTAssertEqual(known.suggestion(), .init(minutes: 45, reason: .habit))
        XCTAssertEqual(known.suggestion(untilCall: 50 * 60), .init(minutes: 45, reason: .habit))
        XCTAssertEqual(known.suggestion(untilCall: 30 * 60), .init(minutes: 25, reason: .beforeCall))
        XCTAssertEqual(known.suggestion(untilCall: 10 * 60), .init(minutes: 45, reason: .afterCall))
        // A short habit is offered where it fits, even just before a call.
        var short = days
        for index in short.indices { short[index].tries = [.init(minutes: 15, finished: true)] }
        XCTAssertEqual(RidgeKnown.make(short).suggestion(untilCall: 20 * 60), .init(minutes: 15, reason: .habit))
        XCTAssertEqual(RidgeKnown.make(short).suggestion(untilCall: 5 * 60), .init(minutes: 15, reason: .afterCall))
        // Started often and given up most times: not a habit to suggest.
        var given = days
        for index in given.indices { given[index].tries = [.init(minutes: 90, finished: index % 4 == 0), .init(minutes: 90, finished: false)] }
        XCTAssertEqual(RidgeKnown.make(given).suggestion(), .init(minutes: 25, reason: .start))
    }

    // MARK: - When the day starts

    func testTheDayStartsWhenNothingEverHappens() {
        var late = [TimeInterval](repeating: 0, count: 24)
        for clock in 11..<24 { late[clock] = 3000 }
        late[0] = 2000
        late[1] = 900
        XCTAssertEqual(RidgeClock.startHour(late, days: 20), 6, "The middle of 2:00 to 11:00")
        XCTAssertEqual(RidgeClock.startHour(late, days: 20, keeping: 5), 5, "Still quiet: the days don't move")
        XCTAssertEqual(RidgeClock.startHour(late, days: 20, keeping: 1), 6, "Not quiet any more")
        var office = [TimeInterval](repeating: 0, count: 24)
        for clock in 9..<18 { office[clock] = 3000 }
        XCTAssertEqual(RidgeClock.startHour(office, days: 20), 1, "The middle of 18:00 to 9:00")
        var early = [TimeInterval](repeating: 0, count: 24)
        for clock in 5..<14 { early[clock] = 3000 }
        XCTAssertEqual(RidgeClock.startHour(early, days: 20), 0, "Up at five: a day keeps its own date")
        XCTAssertEqual(RidgeClock.startHour(Array(repeating: 60, count: 24), days: 20), 0, "Never quiet: the least busy, here the first")
        XCTAssertEqual(RidgeClock.startHour(late, days: 3), RidgeRules.startHour, "Too few days to say")
        XCTAssertEqual(RidgeClock.startHour([], days: 20), RidgeRules.startHour)
    }

    func testWorkPastMidnightBelongsToTheDayItBeganOn() {
        XCTAssertEqual(RidgeClock.day(of: F.at(1, 0, 40), startHour: 5, calendar: F.calendar), F.at(0, 0))
        XCTAssertEqual(RidgeClock.day(of: F.at(1, 5), startHour: 5, calendar: F.calendar), F.at(1, 0))
        XCTAssertEqual(RidgeClock.span(of: F.at(0, 0), startHour: 5, calendar: F.calendar), DateInterval(start: F.at(0, 5), end: F.at(1, 5)))
    }

    func testTheClocksChanging() throws {
        var berlin = Calendar(identifier: .gregorian)
        berlin.timeZone = try XCTUnwrap(TimeZone(identifier: "Europe/Berlin"))
        func day(_ month: Int, _ day: Int) throws -> Date {
            try XCTUnwrap(berlin.date(from: DateComponents(year: 2026, month: month, day: day)))
        }
        // The clocks go forward at 2:00 on 29 March and back at 3:00 on 25 October: both nights end these days.
        XCTAssertEqual(RidgeClock.span(of: try day(3, 28), startHour: 5, calendar: berlin).duration, 23 * hour)
        let back = RidgeClock.span(of: try day(10, 24), startHour: 5, calendar: berlin)
        XCTAssertEqual(back.duration, 25 * hour)
        let input = RidgeInput(day: back.start, pieces: [.init(start: 24.5 * hour, end: 25 * hour, kind: .work, key: "xcode")])
        XCTAssertEqual(RidgeDay.read(input).worked, 0.5 * hour, accuracy: 0.5, "The 25th hour counts")
        // A start in the hour that's skipped still gives days that touch.
        let skipped = RidgeClock.span(of: try day(3, 28), startHour: 2, calendar: berlin)
        XCTAssertEqual(skipped.end, RidgeClock.span(of: try day(3, 29), startHour: 2, calendar: berlin).start)
    }

    func testTheWindowHoldsNearlyAllTheWork() throws {
        // Someone who works nine to five, the day starting at 4:00.
        let office = (0..<10).map { index in
            RidgeDay.read(RidgeInput(day: F.at(index, 0), pieces: [piece(5 * 60, 180, .work), piece(9 * 60, 240, .work)]))
        }
        XCTAssertEqual(RidgeClock.window(office), 5 * hour...13 * hour)
        let (days, _, _) = try sample()
        let window = try XCTUnwrap(RidgeClock.window(days))
        let after = RidgeMath.total(days) { $0.worked(until: window.upperBound) }
        let before = RidgeMath.total(days) { $0.worked(until: window.lowerBound) }
        XCTAssertGreaterThan(after - before, 0.95 * RidgeMath.total(days) { $0.worked })
    }

    // MARK: - From the app's own data

    private func session(from start: Date, minutes: Double, planned: Int?, paused: TimeInterval = 0) -> CoachSession {
        var session = CoachSession(id: UUID(), start: start, end: start.addingTimeInterval(minutes * 60), plannedMinutes: planned)
        session.paused = paused
        return session
    }

    func testASessionIsFinishedByItsRunningTime() {
        let span = DateInterval(start: F.at(0, 5), end: F.at(1, 5))
        let data = CoachData(interval: span, events: [], sessions: [
            session(from: F.at(0, 9), minutes: 45, planned: 45),
            session(from: F.at(0, 11), minutes: 50, planned: 45, paused: 20 * 60),
            session(from: F.at(0, 13), minutes: 44.2, planned: 45),
            session(from: F.at(0, 15), minutes: 60, planned: nil),
            session(from: F.at(1, 4), minutes: 100, planned: 90),
            session(from: F.at(1, 6), minutes: 45, planned: 45),
        ])
        let input = RidgeReader.input(day: F.at(0, 0), span: span, data: data, runs: [])
        XCTAssertEqual(input.tries.map(\.minutes), [45, 45, 45, 90], "Open ones and other days' stay out; one past midnight is this day's")
        XCTAssertEqual(input.tries.map(\.finished), [true, false, true, true])
    }

    func testTheReaderCutsTheDayAndKeepsNoTitles() {
        let span = DateInterval(start: F.at(0, 5), end: F.at(1, 5))
        var fixture = CoachFixture()
        fixture.loose(F.at(0, 4, 30), minutes: 60, .focus, "com.apple.dt.Xcode")
        fixture.loose(F.at(0, 6), minutes: 10, .distraction, "x.com")
        fixture.events.append(CoachEvent(start: F.at(0, 7), end: F.at(0, 7, 20), kind: .neutral, target: "us.zoom.xos", name: "Zoom",
                                         isSite: false, session: nil))
        let runs = [RunRecord(start: F.at(0, 6), tool: "Claude Code", project: "secret", seconds: 60),
                    RunRecord(start: F.at(2, 6), tool: "Claude Code", project: nil, seconds: 60)]
        let input = RidgeReader.input(day: F.at(0, 0), span: span, data: CoachData(interval: span, events: fixture.events, sessions: []), runs: runs)
        XCTAssertEqual(input.pieces.map(\.kind), [.work, .distraction, .call])
        XCTAssertEqual(input.pieces.map(\.start), [0, hour, 2 * hour])
        XCTAssertEqual(input.pieces.first?.seconds, 30 * 60)
        XCTAssertEqual(input.runs, [.init(start: hour, seconds: 60, project: "secret")], "The project is kept, for its colour")
    }

    func testAnswersSatIsTheWaitsOwnNumber() {
        let span = DateInterval(start: F.at(0, 5), end: F.at(1, 5))
        func wait(_ start: Date, late: TimeInterval?) -> WaitRecord {
            var wait = WaitRecord(start: start, tool: "Claude Code", project: nil, seconds: 600, drift: 300)
            wait.late = late
            return wait
        }
        XCTAssertEqual(RidgeReader.sat([wait(F.at(0, 9), late: 120), wait(F.at(1, 1), late: 60), wait(F.at(0, 12), late: nil),
                                        wait(F.at(1, 9), late: 500)], in: span), 180)
    }

    func testTheStoreReadsDaysOnceAndPutsLateWorkOnTheDayItBegan() async throws {
        let schema = Schema([Session.self, ActivityEvent.self, TitleOptOut.self, AppRule.self])
        let container = try ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)])
        let calendar = F.calendar
        func add(_ start: Date, _ minutes: Double, _ kind: Classification) -> ActivityEvent {
            let event = ActivityEvent(startedAt: start, endedAt: start.addingTimeInterval(minutes * 60),
                                      bundleIdentifier: "com.apple.dt.Xcode", appName: "Xcode", windowTitle: "secret.swift")
            event.classification = kind
            container.mainContext.insert(event)
            return event
        }
        // Ten days from noon, each until 0:40 the next day.
        var last: ActivityEvent?
        for day in 0..<10 {
            for clock in stride(from: 12, to: 24, by: 2) { _ = add(F.at(day, clock), 50, .focus) }
            last = add(F.at(day + 1, 0), 40, .focus)
        }
        try container.mainContext.save()
        let stats = StatsStore(container: container)
        let now = F.at(10, 20)
        let report = await stats.ridge(now: now, runs: [], waits: [], calendar: calendar)
        XCTAssertTrue((3...9).contains(report.startHour))
        XCTAssertEqual(report.known.days.count, 10)
        XCTAssertEqual(report.known.days.map(\.worked), Array(repeating: 340 * 60, count: 10), "Its 40 minutes past midnight are the day's own")
        XCTAssertEqual(report.today.worked, 0)
        XCTAssertFalse(report.logLine.contains("Xcode") || report.logLine.contains("secret"), "Counts only")
        XCTAssertTrue(report.logLine.hasPrefix("days:10 stretches:70"), report.logLine)

        // One still running when the day turned counts once it has ended.
        let late = Session(startedAt: F.at(9, 23), plannedDurationMinutes: 45)
        container.mainContext.insert(late)
        try container.mainContext.save()
        let early = StatsStore(container: container)
        let before = await early.ridge(now: F.at(10, 7), runs: [], waits: [], calendar: calendar)
        XCTAssertEqual(before.known.days.last?.tries, [])
        late.endedAt = F.at(9, 23, 45)
        try container.mainContext.save()
        let after = await early.ridge(now: F.at(10, 8), runs: [], waits: [], calendar: calendar)
        XCTAssertEqual(after.known.days.last?.tries, [.init(minutes: 45, finished: true)])

        last?.classification = .distraction
        try container.mainContext.save()
        let kept = await stats.ridge(now: now, runs: [], waits: [], calendar: calendar)
        XCTAssertEqual(kept.known, report.known, "Finished days are kept…")
        await stats.forgetPastDays()
        let again = await stats.ridge(now: now, runs: [], waits: [], calendar: calendar)
        XCTAssertEqual(try XCTUnwrap(again.known.days.last).worked, 300 * 60, "…until something in them was sorted again")
    }
}
