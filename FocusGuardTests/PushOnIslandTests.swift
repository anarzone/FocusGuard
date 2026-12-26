import XCTest
@testable import FocusGuard

/// From the drift to the card and back, through the real island and presenter:
/// only the screen, the clock and the day are made up.
@MainActor
final class PushOnIslandTests: XCTestCase {
    private final class Screen: IslandSurface {
        var up: IslandMoment?
        var shown: [IslandMoment] = []
        func attach(_ island: IslandController) {}
        func show(_ moment: IslandMoment, open: Bool, now: Date) {
            up = moment
            shown.append(moment)
        }
        func update(_ moment: IslandMoment, open: Bool, now: Date) {}
        func hide() { up = nil }
        func announce(_ text: String, urgent: Bool) {}
    }

    private var defaults: UserDefaults!
    private var suite = ""
    private var clock = Calendar.current.date(bySettingHour: 16, minute: 0, second: 0, of: Date(timeIntervalSinceReferenceDate: 820_000_000)) ?? .now
    private var screen = Screen()
    private var island: IslandController!
    private var presenter: NotificationPresenter!
    private var push: PushCoordinator!
    private var evening: EveningCoordinator!
    private var isSharing = false
    private var commands: [NotificationCommand] = []
    private var worked = 170.0

    override func setUp() async throws {
        suite = "PushOnIslandTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
        defaults.set(true, forKey: HabitSettings.eveningWrapUp)
        screen = Screen()
        commands = []
        isSharing = false
        worked = 170
        start()
    }

    override func tearDown() async throws { defaults.removePersistentDomain(forName: suite) }

    /// The app, as it's wired when it starts.
    private func start() {
        island = IslandController(surface: screen, clock: { [unowned self] in clock }, defaults: defaults, runsTimer: false)
        presenter = NotificationPresenter(defaults: defaults, send: { _ in }, register: { _ in })
        presenter.island = island
        push = PushCoordinator(defaults: defaults)
        evening = EveningCoordinator(defaults: defaults)
        island.conditions = { [unowned self] in
            var conditions = IslandConditions(now: clock, frontApp: "com.google.Chrome")
            conditions.isSharingScreen = isSharing
            return conditions
        }
        island.isAllowed = { [unowned self] in presenter.islandAllows($0) }
        island.perform = { [unowned self] in commands.append($0) }
        island.didShow = { [unowned self] in
            if $0.kind == .push { push.shown(at: clock) }
            if $0.kind == .wrapUp { evening.shown() }
        }
        island.didAnswer = { [unowned self] in if $0 == .push { push.answered(used: $1 != nil) } }
        push.log = { _, _ in }
        push.goal = { _ in 4 * 3600 }
        push.isDayOff = { _ in false }
        push.readDay = { [unowned self] _ in report() }
        push.length = { _, _ in 45 }
        push.withdraw = { [unowned self] in island.remove(key: "push") }
        push.present = { [unowned self] line, drift, minutes, fill in
            let sent = presenter.presentPush(line, minutes: minutes, withMusic: true, place: drift.place, driftMinutes: drift.minutes, fill: fill)
            return sent == .onIsland ? .waiting : sent == .held ? .tooSoon : .notAllowed
        }
        evening.goal = { _ in 4 * 3600 }
        evening.isDayOff = { _ in false }
        evening.readDay = { [unowned self] _ in report() }
        evening.withdraw = { [unowned self] in island.remove(key: "dailySummary") }
        evening.present = { [unowned self] in presenter.presentEveningWrapUp($0, until: $1) == .onIsland ? .waiting : .notAllowed }
    }

    /// Their day began at 6:00, and they usually stop at 16:45.
    private func report() -> RidgeReport {
        let from = Calendar.current.date(bySettingHour: 6, minute: 0, second: 0, of: clock) ?? clock
        func day(_ back: Int, _ minutes: Double, end: Double) -> RidgeDay {
            .read(RidgeInput(day: Calendar.current.startOfDay(for: from.addingTimeInterval(-Double(back) * 86_400)),
                             pieces: [.init(start: end * 3600 - minutes * 60, end: end * 3600, kind: .work, key: "app.Editor")]))
        }
        return RidgeReport(known: RidgeKnown(days: (1...10).reversed().map { day($0, 200, end: 10.75) }), usual: [], at: clock, start: from,
                           today: day(0, worked, end: 9), startHour: 6, window: nil)
    }

    private func pass(_ minutes: Double, on place: String? = nil, working: Bool = false, elsewhere: Bool = false) async {
        for _ in 0..<Int(minutes * 12) {
            clock += 5
            push.observe(.init(now: clock, place: place, isAtWork: working, isElsewhere: elsewhere))
            await push.considering?.value
            island.tick()
        }
    }

    func testFromTheDriftToTheButton() async {
        await pass(10.2, on: "x.com")
        XCTAssertEqual(screen.up?.title, "1h 10m and today's goal is done.")
        XCTAssertEqual(screen.up?.buttons.map(\.title), ["45 min with your music", "Not today"])
        XCTAssertEqual(push.memory.records.count, 1)
        island.press(screen.up!.buttons[0])
        XCTAssertNil(screen.up)
        XCTAssertEqual(commands, [.startWithMusic(minutes: 45)])
        XCTAssertEqual(push.memory.records.map(\.used), [true])
        await pass(2, working: true, elsewhere: true)
        XCTAssertEqual(push.memory.records.map(\.back), [true])
        await pass(30, on: "x.com")
        XCTAssertEqual(screen.shown.count, 1, "Once a day")
        XCTAssertEqual(island.recents.today(now: clock).map(\.title), ["10 minutes on distractions"])
    }

    /// Shown in the morning, updated and restarted at noon: the day has had its card.
    func testARestartDoesntBringASecond() async {
        await pass(10.2, on: "x.com")
        island.closeCurrent()
        start()
        island.restoreWaiting()
        await pass(30, on: "x.com")
        XCTAssertEqual(screen.shown.count, 1)
    }

    func testBehindASharedScreenItLeavesNoTrace() async {
        isSharing = true
        await pass(13, on: "x.com")
        XCTAssertEqual(screen.shown, [])
        XCTAssertTrue(push.memory.records.isEmpty)
        await pass(3, working: true)
        isSharing = false
        await pass(3, working: true)
        XCTAssertEqual(screen.shown, [], "It doesn't come up over work once the screen is free")
    }

    /// Free again ten seconds before it's out of date: it still stays long enough to be read.
    func testUpAtTheLastMomentItStaysToBeRead() async {
        isSharing = true
        await pass(11.8, on: "x.com")
        isSharing = false
        await pass(0.1, on: "x.com")
        XCTAssertNotNil(screen.up)
        await pass(0.4, on: "x.com")
        XCTAssertNotNil(screen.up)
        await pass(0.5, on: "x.com")
        XCTAssertNil(screen.up)
    }

    func testBackAtWorkItGoesAway() async {
        await pass(10.2, on: "x.com")
        XCTAssertNotNil(screen.up)
        await pass(0.2, working: true)
        XCTAssertNil(screen.up)
        XCTAssertEqual(island.learning.entries, [:], "Nobody let it go by")
        await pass(1.5, working: true)
        XCTAssertEqual(push.memory.records.map(\.back), [true])
    }

    private func evenings(_ minutes: Double) async {
        for _ in 0..<Int(minutes * 12) {
            clock += 5
            evening.tick(now: clock, isFree: true)
            await evening.looking?.value
            island.tick()
        }
    }

    func testTheEveningLineComesOnceItCanBeSeen() async {
        isSharing = true
        await evenings(16)
        XCTAssertEqual(screen.shown, [])
        XCTAssertNil(defaults.string(forKey: EveningCoordinator.lastDayKey), "Not seen: the day still has it")
        isSharing = false
        worked = 250
        await evenings(15)
        XCTAssertEqual(screen.shown.map(\.title), ["4h 10m focused today"], "With the numbers of now")
        XCTAssertEqual(screen.shown.first?.kicker, "Your day")
        await evenings(60)
        XCTAssertEqual(screen.shown.count, 1)
    }

    /// Quit while it waited or was up: at most the one.
    func testTheEveningLineAfterARestart() async {
        isSharing = true
        await evenings(1)
        start()
        isSharing = false
        island.restoreWaiting()
        await evenings(30)
        XCTAssertEqual(screen.shown.count, 1)
        start()
        island.restoreWaiting()
        await evenings(30)
        XCTAssertEqual(screen.shown.count, 1)
    }
}
