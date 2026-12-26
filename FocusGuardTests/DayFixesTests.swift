import XCTest
@testable import FocusGuard

/// Which change My day offers to test for a finding, and when it doesn't.
final class DayFixesTests: XCTestCase {
    private func at(_ day: Int, _ hour: Double) -> Date { Date(timeIntervalSinceReferenceDate: Double(day) * 86_400 + hour * 3600) }

    private func wait(_ tool: String, _ site: String?, late: Double?, day: Int = 0, hour: Double = 10, project: String? = nil) -> WaitRecord {
        var record = WaitRecord(start: at(day, hour), tool: tool, seconds: 300, drift: 200)
        record.project = project
        record.to = site
        record.late = late.map { $0 * 60 }
        return record
    }

    /// Days on which Chat leads to x.com, with `minutes` spent there.
    private func known(minutes: Double) -> RidgeKnown {
        let days = (0..<28).map { back -> RidgeDay in
            var pieces: [RidgeInput.Piece] = [], cursor: TimeInterval = 0
            func add(_ minutes: Double, _ kind: RidgeInput.Kind, _ key: String) {
                pieces.append(.init(start: cursor, end: cursor + minutes * 60, kind: kind, key: key))
                cursor += minutes * 60
            }
            for _ in 0..<4 {
                add(40, .work, "app.Editor")
                add(3, .work, "app.Terminal")
                add(2, .neutral, "app.Chat")
                add(minutes / 4, .distraction, "x.com")
            }
            return .read(RidgeInput(day: at(back, 0), pieces: pieces))
        }
        return .make(days, leftAlone: [], mayAsk: false)
    }

    private func fix(_ kind: RidgeFinding.Kind, known: RidgeKnown = RidgeKnown(), waits: [WaitRecord] = [], limited: Set<String> = [],
                     state: AnalyzerState = AnalyzerState(), mayHold: (String, String) -> Bool = { _, _ in true }) -> AnalyzerChange? {
        DayFixes.fix(for: kind, known: known, waits: waits, limited: limited, state: state, mayHold: mayHold, name: { $0 }, isSite: { $0.contains(".com") })?.change
    }

    func testWhereItLeadsGetsALimit() {
        let known = known(minutes: 40)
        XCTAssertEqual(known.leadsOff.found?.to, "x.com", "The sample must have the habit")
        XCTAssertEqual(fix(.leadsOff, known: known), .dailyLimit(target: "x.com", isSite: true, name: "x.com", minutes: 25))
        XCTAssertNil(fix(.leadsOff, known: known, limited: ["x.com"]), "It has a limit already")
        XCTAssertNil(fix(.leadsOff, known: self.known(minutes: 12)), "Too little a day for one")
    }

    func testAnswersThatSatGetAHold() {
        let often = [wait("Codex", "x.com", late: 5), wait("Codex", "x.com", late: 4), wait("Codex", "x.com", late: 6), wait("Codex", "news.com", late: 30)]
        XCTAssertEqual(fix(.sat, waits: often), .holdInWait(tool: "Codex", site: "x.com", seconds: 120), "Thirty minutes once is no habit")
        XCTAssertNil(fix(.sat, waits: Array(often.prefix(2))))
        XCTAssertNil(fix(.sat, waits: (0..<4).map { _ in wait("Codex", "x.com", late: nil) }), "Its answer never sat")
        XCTAssertNil(fix(.sat, waits: (0..<4).map { _ in wait("Codex", "Mail", late: 5) }), "An app's tab can't count down")
    }

    /// What made no difference isn't offered again, whatever its minutes; nor what's on already.
    func testWhatWasTestedIsntOfferedAgain() {
        let often = (0..<4).map { _ in wait("Codex", "x.com", late: 5) }
        var state = AnalyzerState()
        state.withoutDifference = [.holdInWait(tool: "Codex", site: "x.com", seconds: 300)]
        XCTAssertNil(fix(.sat, waits: often, state: state))
        state.withoutDifference = [.holdInWait(tool: "Codex", site: "news.com", seconds: 120)]
        XCTAssertNotNil(fix(.sat, waits: often, state: state))
        let hold = AnalyzerFix(cause: .habit, change: .holdInWait(tool: "Codex", site: "x.com", seconds: 120), measure: .longestStretch)
        state.kept = [AnalyzerKept(fix: hold, plan: "", undo: .nothing, day: at(0, 0))]
        XCTAssertNil(fix(.sat, waits: often, state: state))
    }

    /// The worst one is out: the next worst is offered, not nothing.
    func testWhatsRuledOutMakesWayForTheNext() {
        let waits = (0..<4).map { _ in wait("Codex", "x.com", late: 9) } + (0..<3).map { _ in wait("Aider", "news.com", late: 4) }
        XCTAssertEqual(fix(.sat, waits: waits), .holdInWait(tool: "Codex", site: "x.com", seconds: 120))
        var state = AnalyzerState()
        state.withoutDifference = [.holdInWait(tool: "Codex", site: "x.com", seconds: 120)]
        XCTAssertEqual(fix(.sat, waits: waits, state: state), .holdInWait(tool: "Aider", site: "news.com", seconds: 120))
        // Sorted as work since, or said to be fine: it would never be held.
        XCTAssertEqual(fix(.sat, waits: waits, mayHold: { _, site in site != "x.com" }), .holdInWait(tool: "Aider", site: "news.com", seconds: 120))
        XCTAssertNil(fix(.sat, waits: waits, mayHold: { _, _ in false }))
    }

    func testWhereNothingFitsNothingIsOffered() {
        for kind in [RidgeFinding.Kind.question, .bestHours, .longest] { XCTAssertNil(fix(kind, known: known(minutes: 40))) }
    }

    /// A state saved before changes were remembered still opens.
    func testAnOlderStateStillReads() throws {
        var state = AnalyzerState()
        state.tested = [.habit]
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(state)) as? [String: Any])
        json["withoutDifference"] = nil
        let read = try JSONDecoder().decode(AnalyzerState.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertEqual(read, state)
    }

    /// By project they add up to the one number the finding and the week use.
    func testWaitsByProjectAddUp() {
        let waits = [wait("Codex", "x.com", late: 5, project: "Shop"), wait("Claude Code", "x.com", late: 7, hour: 12, project: "Shop"),
                     wait("Aider", nil, late: 3, hour: 13), wait("Codex", "x.com", late: nil, project: "Blog"), wait("Codex", "x.com", late: 9, day: 1, project: "Blog")]
        let span = DateInterval(start: at(0, 4), duration: 86_400)
        let shares = RidgeReader.satByProject(waits, in: span)
        XCTAssertEqual(shares.map(\.key), ["Shop", "Aider"], "A tool that named no project goes by its own name")
        XCTAssertEqual(shares.reduce(0) { $0 + $1.seconds }, RidgeReader.sat(waits, in: span))
    }
}
