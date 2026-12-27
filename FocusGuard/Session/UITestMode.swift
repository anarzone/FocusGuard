import Foundation
import SwiftData

/// The copy of the app the UI tests launch (`-FocusGuardUITesting`). The real
/// FocusGuard may be running beside it with the same bundle id, so this copy
/// keeps to itself: an in-memory store with a little sample activity, and no
/// tracking, browser bridge, update checks, notifications, widgets or weekly
/// coach. It opens straight into the window.
enum UITestMode {
    static let argument = "-FocusGuardUITesting"
    /// A `var` so the unit tests can build an in-memory `AppState` too
    /// (`FlowAppStateTests`, on CI only).
    static var isOn = ProcessInfo.processInfo.arguments.contains(argument)

    /// In any test, unit tests too: they run inside the app, and reading the
    /// real Keychain there puts a password question on the user's screen.
    static let staysOutOfKeychain = isOn || NSClassFromString("XCTestCase") != nil

    /// In any test: no scripts to other apps and none opened. One test saved
    /// an Apple Music playlist, and that opened the real Music to ask for its
    /// cover, with a question from macOS in the middle of the screen.
    static let leavesOtherAppsAlone = staysOutOfKeychain

    /// Opens the menu's panel instead of the window (`-FocusGuardUITestMenu YES`).
    static var opensMenu: Bool { UserDefaults.standard.bool(forKey: "FocusGuardUITestMenu") }

    /// Works where nobody sees it (`-FocusGuardUITestQuiet YES`): no Dock icon,
    /// never in front, its windows behind the desktop picture. For taking
    /// pictures of it while someone uses this Mac.
    static let isQuiet = isOn && UserDefaults.standard.bool(forKey: "FocusGuardUITestQuiet")

    /// Settings this copy keeps apart from the real app's, which shares its
    /// bundle id. Cleared when it starts.
    static let suiteName = "com.anar.focusguard.uitesting"

    /// Where to keep things the sample data would otherwise leave in the real app.
    static var defaults: UserDefaults {
        isOn ? UserDefaults(suiteName: suiteName) ?? .standard : .standard
    }

    /// Smart categories in a test copy: `-FocusGuardUITestSmart YES` gives them
    /// something to show and a model that never answers; `none` a Mac without one.
    static var smart: String? { UserDefaults.standard.string(forKey: "FocusGuardUITestSmart") }
    static var smartModel: (any OnDeviceModel)? { smart == "none" ? nil : SilentModel() }

    private struct SilentModel: OnDeviceModel {
        func respond(instructions: String, prompt: String, shape: AnswerShape) async throws -> String { throw OnDeviceAIError.unreadableAnswer }
    }

    /// `-FocusGuardUITestTest running|result|same|few|kept`: a fair test under
    /// way, one whose result waits (it worked, no difference, too few days),
    /// and a change kept on after one.
    private static func seedTest(_ kind: String, now: Date, calendar: Calendar) {
        let change = kind == "same" ? AnalyzerChange.holdInWait(tool: "Claude Code", site: "x.com", seconds: 120)
            : .dailyLimit(target: "x.com", isSite: true, name: "x.com", minutes: 15)
        let fix = AnalyzerFix(cause: .habit, change: change, measure: .longestStretch)
        var state = AnalyzerState(), today = calendar.startOfDay(for: now)
        if kind != "running" { today = calendar.startOfDay(1, from: today) }
        let first = kind == "running" ? calendar.startOfDay(-4, from: now) : calendar.startOfDay(-11, from: now)
        var slots = AnalyzerExperiment.schedule(after: first, seed: 7, weekendsCount: true, calendar: calendar)
        for index in slots.indices where slots[index].day < today {
            slots[index].state = kind == "few" && index > 2 ? .skipped : .counted
            guard slots[index].state == .counted else { continue }
            let wobble = Double(index * 7 % 5) * 6
            slots[index].value = kind == "same" ? (slots[index].arm == .on ? 48 : 43) + wobble : slots[index].arm == .on ? 62 - Double(index) : 41 + Double(index)
        }
        let experiment = AnalyzerExperiment(fix: fix, plan: fix.change.plan, seed: 7, startedAt: first, slots: slots)
        switch kind {
        case "running": state.experiment = experiment
        case "kept":    state.kept = [AnalyzerKept(fix: fix, plan: fix.change.plan, undo: .nothing, day: first)]
        default:        state.finished = AnalyzerFinished(experiment: experiment, outcome: experiment.outcome)
        }
        if let data = try? JSONEncoder().encode(state) { defaults.set(data, forKey: FocusAnalyzer.stateKey) }
    }

    /// Two sorted on their own, one guess worth asking about and two that hardly matter.
    private static func seedSmart(_ context: ModelContext, now: Date) {
        var store = SmartCategoryStore()
        func add(_ key: String, _ name: String, site: Bool = false, _ c: Classification, _ sure: Int, _ reason: String, _ status: SmartRecord.Status) {
            store.records[key] = SmartRecord(key: key, name: name, bundleId: site ? "com.google.Chrome" : key, host: site ? key : nil, suggested: c, sure: sure,
                                             reason: reason, hours: nil, status: status, decidedAt: now.addingTimeInterval(-3600))
            if status == .applied {
                context.insert(AppRule(pattern: key, matchKind: site ? .host : .bundleId, classification: c, priority: SmartCategories.rulePriority))
            }
        }
        add("com.example.Terminal", "Terminal", .focus, 96, "Open next to Xcode while you code", .applied)
        add("com.example.Figma", "Figma", .focus, 93, "A design tool, used in your sessions", .applied)
        add("com.example.Slack", "Slack", .distraction, 60, "Short looks between stretches of work", .needsYou)
        add("com.example.Linear", "Linear", .focus, 70, "Tickets, mostly in the morning", .needsYou)
        add("news.example", "news.example", site: true, .distraction, 80, "Read in the evening", .needsYou)
        store.save(to: defaults)
    }

    /// A week of mornings and today's last few hours, with a session each
    /// day, so every page has something to show. `-FocusGuardUITestSeed`
    /// asks for another state: `empty`, `big` (years of data, long names) or
    /// `limits` (three daily limits).
    static func seed(_ context: ModelContext, now: Date = .now, calendar: Calendar = .current) {
        defaults.removePersistentDomain(forName: suiteName)
        if smart == "YES" { seedSmart(context, now: now) }
        if let test = UserDefaults.standard.string(forKey: "FocusGuardUITestTest") { seedTest(test, now: now, calendar: calendar) }
        switch UserDefaults.standard.string(forKey: "FocusGuardUITestSeed") {
        case "empty": return
        case "big": return seedBig(context, now: now, calendar: calendar)
        case "week": return seedWeek(context, now: now, calendar: calendar)
        case "analyzer": return MainActor.assumeIsolated { seedAnalyzer(context, now: now, calendar: calendar) }
        case "month": return MainActor.assumeIsolated { seedMonth(context, days: 27, now: now, calendar: calendar) }
        case "days": return MainActor.assumeIsolated { seedMonth(context, days: 2, now: now, calendar: calendar) }
        case "cards":
            // One kind paused, one resting, for Settings' cards you let pass.
            var learning = IslandLearning()
            learning.entries[IslandKind.autoStart.rawValue] = .init(streak: 0, lastShown: now.addingTimeInterval(-86_400),
                                                                     pausedUntil: calendar.date(byAdding: .day, value: 12, to: calendar.startOfDay(for: now)),
                                                                     onProbation: true, pauses: 1)
            learning.entries[IslandKind.push.rawValue] = .init(streak: 5, lastShown: now.addingTimeInterval(-86_400))
            learning.save(defaults)
        case "limits":
            for (index, site) in ["first.example", "second.example", "third.example"].enumerated() {
                context.insert(DailyLimit(target: site, isSite: true, name: site, minutes: 30,
                                          createdAt: now.addingTimeInterval(TimeInterval(index - 10))))
            }
        default: break
        }
        let today = calendar.startOfDay(for: now)
        for back in 1...7 {
            guard let day = calendar.date(byAdding: .day, value: -back, to: today),
                  let nine = calendar.date(byAdding: .hour, value: 9, to: day) else { continue }
            addSession(context, start: nine, focus: 50 * 60, drift: 5 * 60)
        }
        // Today: a finished session ending an hour ago, whatever the time.
        addSession(context, start: now.addingTimeInterval(-2 * 3600), focus: 45 * 60, drift: 6 * 60)
        try? context.save()
    }

    /// A working week with goals, projects and a stretch without a goal: what
    /// Your week is for. It runs up to now, so the week always looks full,
    /// in the current week and the one before.
    private static func seedWeek(_ context: ModelContext, now: Date, calendar: Calendar) {
        struct Item {
            let day: Int, hour: Double, minutes: Double
            let goal: String?
            let project: String?
            var verdict: GoalVerdict?
            var app = "Xcode"
            var site: String?
        }
        let items = [
            Item(day: 0, hour: 9, minutes: 90, goal: "Onboarding flow", project: "Onboarding", verdict: .partly, app: "Figma"),
            Item(day: 0, hour: 11, minutes: 30, goal: "Ship the pricing page", project: "Pricing", verdict: .partly),
            Item(day: 0, hour: 13, minutes: 60, goal: nil, project: nil, app: "Safari", site: "github.com"),
            Item(day: 0, hour: 14.5, minutes: 60, goal: nil, project: nil, app: "Notes"),
            Item(day: 1, hour: 9, minutes: 60, goal: "Onboarding flow", project: "Onboarding", verdict: .partly, app: "Figma"),
            Item(day: 1, hour: 10.5, minutes: 160, goal: "Fix the login redirect (ENG-142)", project: "Login", verdict: .done),
            Item(day: 1, hour: 14, minutes: 210, goal: nil, project: nil, app: "Notes"),
            Item(day: 2, hour: 9, minutes: 75, goal: "Onboarding flow", project: "Onboarding", verdict: .partly, app: "Figma"),
            Item(day: 2, hour: 11, minutes: 80, goal: "Ship the pricing page", project: "Pricing", verdict: .done),
            Item(day: 2, hour: 13.5, minutes: 135, goal: nil, project: nil, app: "Notes"),
            Item(day: 3, hour: 9, minutes: 90, goal: "Onboarding flow", project: "Onboarding", verdict: .partly, app: "Figma"),
            Item(day: 3, hour: 11, minutes: 65, goal: nil, project: nil, app: "Safari", site: "github.com"),
            Item(day: 3, hour: 13, minutes: 85, goal: nil, project: nil, app: "Notes"),
            Item(day: 4, hour: 9, minutes: 55, goal: "Onboarding flow", project: "Onboarding", verdict: nil, app: "Figma"),
            Item(day: 4, hour: 10.5, minutes: 105, goal: nil, project: nil, app: "Notes"),
        ]
        // Monday, whichever day the calendar's week starts on.
        let thisWeek = ReportPeriod.week.interval(offset: 0, now: now, calendar: calendar)
        var week = thisWeek.start
        while calendar.component(.weekday, from: week) != 2, week < thisWeek.end {
            week = calendar.date(byAdding: .day, value: 1, to: week) ?? thisWeek.end
        }
        for weekBack in 0...1 {
            guard let monday = calendar.date(byAdding: .day, value: -7 * weekBack, to: week) else { continue }
            for item in items {
                guard let day = calendar.date(byAdding: .day, value: item.day, to: monday) else { continue }
                let start = day.addingTimeInterval(item.hour * 3600)
                // A little less last week, to compare against.
                let focus = item.minutes * 60 * (weekBack == 0 ? 1 : 0.86)
                let end = start.addingTimeInterval(focus)
                guard end <= now else { continue }
                let session = Session(startedAt: start, status: .completed)
                session.endedAt = end
                session.goal = item.goal
                session.goalVerdict = item.verdict
                session.project = item.project
                context.insert(session)
                let work = ActivityEvent(startedAt: start, endedAt: end, bundleIdentifier: "com.example.\(item.app)", appName: item.app,
                                         url: item.site.map { "https://\($0)/acme/login" }, session: session)
                work.classification = .focus
                context.insert(work)
            }
        }
        try? context.save()
        WeekProjectStore().save(WeekProjectSettings(clients: ["Onboarding": "Acme", "Login": "Acme", "Pricing": "Acme"]))
    }

    /// Three weeks of work with the same drifts again and again: x.com while
    /// Claude Code works, YouTube after Slack. And the waits behind them, for
    /// the Analyzer's triggers and its waits card.
    @MainActor
    private static func seedAnalyzer(_ context: ModelContext, now: Date, calendar: Calendar) {
        let today = calendar.startOfDay(for: now)
        func add(_ start: Date, _ minutes: Double, _ app: String, site: String? = nil, title: String? = nil, bundle: String? = nil,
                 session: Session? = nil, _ kind: Classification) {
            let event = ActivityEvent(startedAt: start, endedAt: start.addingTimeInterval(minutes * 60),
                                      bundleIdentifier: site == nil ? bundle ?? "com.example.\(app)" : "com.google.Chrome",
                                      appName: site == nil ? app : "Google Chrome", url: site.map { "https://\($0)/" }, session: session)
            event.windowTitle = title
            event.classification = kind
            context.insert(event)
        }
        var made = 0
        for back in 1...21 {
            guard let day = calendar.date(byAdding: .day, value: -back, to: today),
                  !calendar.isDateInWeekend(day) else { continue }
            made += 1
            let at = { (hour: Double) in day.addingTimeInterval(hour * 3600) }
            // Two days that got away: no focused stretch, hours on distractions.
            if back == 6 || back == 13 {
                add(at(9.5), 20, "Slack", .neutral)
                add(at(9.9), 150, "Chrome", site: "x.com", .distraction)
                add(at(12.5), 70, "Chrome", site: "youtube.com", .distraction)
                add(at(14), 25, "Mail", .neutral)
                continue
            }
            add(at(9), 80, "Xcode", .focus)
            add(at(10 + 20 / 60), 3, "Terminal", title: "~/Projects/curiplay — claude", .focus)
            let drift = Double(6 + made % 6)
            add(at(10 + 23 / 60), drift, "Chrome", site: "x.com", .distraction)
            WaitLog.shared.add(WaitRecord(start: at(10 + 23 / 60), tool: "Claude Code", project: "Curiplay",
                                          seconds: drift * 60, drift: drift * 60, to: "x.com"))
            add(at(10 + (23 + drift) / 60), 90, "Xcode", .focus)
            if made % 2 == 0 {
                add(at(12), 3, "Slack", .neutral)
                add(at(12 + 3 / 60), 8, "Chrome", site: "youtube.com", .distraction)
            }
            add(at(12.25), 75, "Xcode", .focus)
            for (index, hour) in [14.0, 14.5, 15.0].enumerated() {
                let tool = index == 1 ? "Codex" : "Claude Code"
                WaitLog.shared.add(WaitRecord(start: at(hour), tool: tool, project: index == 2 ? "FocusGuard" : "Curiplay",
                                              seconds: 95, drift: 0))
            }
            // A call before lunch, and the work after it a little late.
            if made % 3 != 0 {
                add(at(11.75), 15, "Zoom", bundle: "us.zoom.xos", .neutral)
                add(at(12), 8, "Notes", .neutral)
            }
            // The afternoon's session breaks around minute 30.
            let session = Session(startedAt: at(14), status: .completed)
            session.endedAt = at(15)
            context.insert(session)
            let broke = Double(25 + (made % 3) * 5)
            add(at(14), broke, "Xcode", session: session, .focus)
            add(at(14 + broke / 60), 4, "Chrome", site: "youtube.com", session: session, .distraction)
            add(at(14 + (broke + 4) / 60), 60 - broke - 4, "Xcode", session: session, .focus)
            add(at(15), 60, "Xcode", .focus)
            // Most days, the last stretch is followed by x.com.
            if made % 3 != 1 {
                add(at(16.1), Double(25 + made % 4 * 10), "Chrome", site: "x.com", .distraction)
            }
        }
        try? context.save()
        seedRuns(today: today, calendar: calendar)
        // "It's for work", said about one site on two days: the offer to sort it.
        for back in [5, 3] {
            guard let day = calendar.date(byAdding: .day, value: -back, to: today) else { continue }
            FocusAnalyzer.shared.learn { $0.saidForWork(key: "reddit.com", name: "reddit.com", isSite: true, at: day, calendar: calendar) }
        }
    }

    /// What the copy is in the middle of (`-FocusGuardUITestPhase session`,
    /// `recap`, `break`, `breakOver` or `block`), so each can be looked at
    /// without a click. `-FocusGuardUITestInto 0.6`: that share of a break is gone.
    @MainActor
    static func enterPhase(_ state: AppState, now: Date = .now) {
        switch UserDefaults.standard.string(forKey: "FocusGuardUITestPhase") {
        case "session":
            state.sessionManager.startSession(plannedDurationMinutes: 45, startedAt: now.addingTimeInterval(-14 * 60))
        case "recap":
            state.sessionManager.startSession(plannedDurationMinutes: 45, startedAt: now.addingTimeInterval(-31 * 60))
            state.sessionManager.stopSession()
        default: break
        }
    }

    /// The phases with a screen of their own, once the window is there: they
    /// come up over it and take the keys.
    @MainActor
    static func enterMoment(_ state: AppState, now: Date = .now) {
        let phase = UserDefaults.standard.string(forKey: "FocusGuardUITestPhase")
        switch phase {
        case "break", "breakOver":
            let isOver = phase == "breakOver", into = isOver ? 1 : min(0.99, max(0, UserDefaults.standard.double(forKey: "FocusGuardUITestInto")))
            state.sessionManager.startSession(plannedDurationMinutes: 45, startedAt: now.addingTimeInterval(-45 * 60))
            state.sessionManager.stopSession()
            state.startBreak(durationMinutes: 5, startedAt: now.addingTimeInterval(-300 * into))
            if isOver { state.breakManager.checkExpiration(now: now) }
        case "block": enterBlock(state, now: now)
        default: break
        }
    }

    /// Off to x.com in the middle of a session, with the block screen up.
    /// `-FocusGuardUITestBlock 27/45`: minutes at work and planned (`27/0`: no
    /// end, `10+12/45`: with x.com for 4 minutes in between).
    /// `-FocusGuardUITestPreset gentle|standard|strict`, `-FocusGuardUITestBack
    /// YES`: goes back to work by itself after 3 seconds, `-FocusGuardUITestAsk
    /// YES`: asks whether to end the session.
    @MainActor
    private static func enterBlock(_ state: AppState, now: Date) {
        let asked = UserDefaults.standard, parts = (asked.string(forKey: "FocusGuardUITestBlock") ?? "27/45").split(separator: "/")
        let stretches = (parts.first ?? "27").split(separator: "+").compactMap { Double($0) }, planned = parts.last.flatMap { Int($0) } ?? 45
        let preset = DriftResponse(rawValue: asked.string(forKey: "FocusGuardUITestPreset") ?? "") ?? .standard, context = state.container.mainContext
        // By now they've been away 1:42, or as long as the preset lets it go.
        let left = now.addingTimeInterval(-TimeInterval(max(102, preset.values.block + 12))), start = left.addingTimeInterval(-60 * (stretches.reduce(0, +) + 4 * Double(stretches.count - 1)))
        state.sessionManager.startSession(plannedDurationMinutes: planned > 0 ? planned : nil, startedAt: start)
        state.sessionManager.currentSession?.label = asked.string(forKey: "FocusGuardUITestName") ?? "Storefront"
        var at = start
        for (index, minutes) in stretches.enumerated() {
            for (length, name, kind) in [(minutes, "Xcode", Classification.focus), (index < stretches.count - 1 ? 4 : 0, "Safari", .distraction)] where length > 0 {
                let event = ActivityEvent(startedAt: at, endedAt: at.addingTimeInterval(length * 60), bundleIdentifier: "com.example.\(name)", appName: name,
                                          session: state.sessionManager.currentSession)
                event.classification = kind
                context.insert(event)
                at = event.endedAt
            }
        }
        let engine = state.escalationEngine, overlay = state.blockOverlay
        (engine.silenceThreshold, engine.notifyThreshold, engine.blockThreshold) = (TimeInterval(preset.values.silence), TimeInterval(preset.values.notify), TimeInterval(preset.values.block))
        engine.strictMode = preset.values.strict
        engine.wander = .stepIn
        overlay.backToAppProvider = { "Xcode" }
        overlay.tabPausedProvider = { asked.object(forKey: "FocusGuardUITestTab") as? String != "NO" }
        // Nothing here reaches another app.
        (overlay.onBackToWork, overlay.onAllowForSession, overlay.onPresent, overlay.onLetThrough, overlay.onEndSession) = ({}, {}, nil, {}, {})
        func look(at time: Date) {
            engine.observe(snapshot: ActivitySnapshot(bundleIdentifier: "com.google.Chrome", appName: "Google Chrome", windowTitle: nil,
                                                      url: asked.string(forKey: "FocusGuardUITestSite") ?? "https://x.com/home", classification: .distraction, observedAt: time), isInSession: true)
        }
        look(at: left)
        look(at: now)
        overlay.rehearse(asks: asked.bool(forKey: "FocusGuardUITestAsk"), goesBackAfter: asked.bool(forKey: "FocusGuardUITestBack") ? .seconds(3) : nil)
    }

    /// `days` believable days and today up to now, for the day's picture:
    /// stretches from late morning to the evening, best at five, Slack before
    /// x.com, a page nobody sorted, tools at work on three projects, and
    /// 45-minute sessions that mostly run to the end.
    @MainActor
    private static func seedMonth(_ context: ModelContext, days: Int, now: Date, calendar: Calendar) {
        var dice = UInt64(7)
        func roll(_ range: ClosedRange<Double>) -> Double {
            dice = dice &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return range.lowerBound + Double((dice >> 33) % 1000) / 999 * (range.upperBound - range.lowerBound)
        }
        let today = calendar.startOfDay(for: now)
        for back in (0...days).reversed() {
            let day = calendar.startOfDay(-back, from: today)
            var at = day.addingTimeInterval(roll(9.8...10.8) * 3600)
            let end = min(now, day.addingTimeInterval(roll(20.5...22.5) * 3600))
            func add(_ minutes: Double, _ app: String, site: String? = nil, _ kind: Classification, session: Session? = nil) {
                let until = min(now, at.addingTimeInterval(minutes * 60))
                guard until > at else { return }
                let event = ActivityEvent(startedAt: at, endedAt: until, bundleIdentifier: site == nil ? "com.example.\(app)" : "com.google.Chrome",
                                          appName: site == nil ? app : "Google Chrome", url: site.map { "https://\($0)/" }, session: session)
                event.classification = kind
                context.insert(event)
                at = until
            }
            func run(_ minutes: Double, _ project: String) {
                guard at.addingTimeInterval(minutes * 60) <= now else { return }
                WaitLog.shared.add(RunRecord(start: at, tool: "Claude Code", project: project, seconds: minutes * 60, asked: false))
            }
            while at < end {
                let hour = at.timeIntervalSince(day) / 3600, best = hour > 16.8 && hour < 19
                let long = best ? roll(40...70) : roll(12...38)
                run(roll(4...16), roll(0...1) < 0.6 ? "Storefront" : "Client site")
                if best, roll(0...1) < 0.7 {
                    let session = Session(startedAt: at, status: .completed, plannedDurationMinutes: 45)
                    session.endedAt = min(now, at.addingTimeInterval((roll(0...1) < 0.9 ? 45 : 20) * 60))
                    if at.addingTimeInterval(45 * 60) < now { context.insert(session) }
                }
                add(long * 0.7, "Xcode", .focus)
                add(long * 0.3, roll(0...1) < 0.5 ? "Terminal" : "Figma", .focus)
                let next = roll(0...1)
                if next < (best ? 0.15 : 0.4) {
                    add(2.4, "Notion", site: "notion.so", .neutral)
                } else if next < 0.75, !best {
                    add(1.5, "Slack", .neutral)
                    let away = roll(3...11)
                    run(roll(1...4), "Newsletter")
                    add(away, "x", site: roll(0...1) < 0.7 ? "x.com" : "youtube.com", .distraction)
                    if away > 7 {
                        WaitLog.shared.add(WaitRecord(start: at.addingTimeInterval(-away * 60), tool: "Claude Code", project: "Newsletter",
                                                      seconds: away * 60, drift: away * 60, to: "x.com", late: (away - 4) * 60))
                    }
                } else {
                    at = at.addingTimeInterval(roll(6...50) * 60)
                }
            }
        }
        try? context.save()
    }

    /// The last week's tool runs as the tools timed them, and the waits on
    /// them, for the Analyzer's headline: Curiplay's answers sit while x.com
    /// is open, FocusGuard's mostly don't, and the tool on dotfiles doesn't
    /// say when it starts.
    @MainActor
    private static func seedRuns(today: Date, calendar: Calendar) {
        /// The hour it started, the minutes it worked, the minutes its answer
        /// sat while a distraction was open (nil: none was), and whether it
        /// stopped to ask.
        typealias Seeded = (hour: Double, worked: Double, sat: Double?, asked: Bool)
        let curiplay: [Seeded] = [
            (9.6, 4, nil, false), (10.3, 11, 6, false), (11.2, 7, 0, false), (13.4, 3, nil, true),
            (14.1, 14, 9, false), (15.3, 6, 4, true), (16.2, 9, nil, false),
        ]
        let focusGuard: [Seeded] = [(9.9, 5, nil, false), (11.6, 8, 2, false), (15.8, 12, nil, false), (16.9, 4, nil, true)]
        for back in 0...6 {
            guard let day = calendar.date(byAdding: .day, value: -back, to: today), !calendar.isDateInWeekend(day) else { continue }
            let stretch = 1 + Double(back % 3) * 0.15
            func run(_ item: Seeded, tool: String, project: String, site: String) {
                let start = day.addingTimeInterval(item.hour * 3600)
                let seconds = (item.worked * 60 * stretch).rounded()
                WaitLog.shared.add(RunRecord(start: start, tool: tool, project: project, seconds: seconds, asked: item.asked))
                guard let sat = item.sat else { return }
                // They left a minute in, and came back that long after it had finished.
                let late = (sat * 60 * stretch).rounded()
                WaitLog.shared.add(WaitRecord(start: start.addingTimeInterval(60), tool: tool, project: project,
                                              seconds: seconds - 60 + late, drift: seconds - 60 + late, to: site, exact: true,
                                              worked: seconds, ran: start, late: late > 0 ? late : nil))
            }
            for (index, item) in curiplay.prefix(4 + back % 4).enumerated() {
                run(item, tool: "Claude Code", project: "Curiplay", site: index % 3 == 2 ? "youtube.com" : "x.com")
            }
            for (index, item) in focusGuard.prefix(2 + back % 3).enumerated() {
                run(item, tool: index == 2 ? "Codex" : "Claude Code", project: "FocusGuard", site: "x.com")
            }
            if back % 2 == 1 {
                WaitLog.shared.add(WaitRecord(start: day.addingTimeInterval(17.5 * 3600), tool: "Aider", project: "dotfiles",
                                              seconds: 240, drift: back % 4 == 1 ? 180 : 0, to: back % 4 == 1 ? "youtube.com" : nil))
            }
        }
    }

    /// Three years of long days under long names: what the pages have to
    /// hold in the end.
    private static func seedBig(_ context: ModelContext, now: Date, calendar: Calendar) {
        let today = calendar.startOfDay(for: now)
        for back in 0...(3 * 365) {
            guard let day = calendar.date(byAdding: .day, value: -back, to: today),
                  let six = calendar.date(byAdding: .hour, value: 6, to: day) else { continue }
            let session = Session(startedAt: six, label: "A very long session name that goes on well past anything the row was built for",
                                  status: .completed, plannedDurationMinutes: 720)
            session.endedAt = six.addingTimeInterval(13 * 3600)
            context.insert(session)
            let work = ActivityEvent(startedAt: six, endedAt: six.addingTimeInterval(11 * 3600 + 5 * 60),
                                     bundleIdentifier: "com.example.long-named-app", appName: "An Application With A Really Very Long Name",
                                     session: session)
            work.classification = .focus
            context.insert(work)
            let away = ActivityEvent(startedAt: six.addingTimeInterval(11 * 3600 + 5 * 60), endedAt: six.addingTimeInterval(13 * 3600),
                                     bundleIdentifier: "com.apple.Safari", appName: "Safari",
                                     url: "https://a-rather-long-subdomain.an-extremely-long-domain-name-example.com/home", session: session)
            away.classification = .distraction
            context.insert(away)
        }
        context.insert(DailyLimit(target: "a-rather-long-subdomain.an-extremely-long-domain-name-example.com", isSite: true,
                                  name: "a-rather-long-subdomain.an-extremely-long-domain-name-example.com", minutes: 240))
        try? context.save()
    }

    private static func addSession(_ context: ModelContext, start: Date, focus: TimeInterval, drift: TimeInterval) {
        let session = Session(startedAt: start, status: .completed, plannedDurationMinutes: 50)
        session.endedAt = start.addingTimeInterval(focus + drift)
        context.insert(session)
        let work = ActivityEvent(startedAt: start, endedAt: start.addingTimeInterval(focus),
                                 bundleIdentifier: "com.apple.dt.Xcode", appName: "Xcode", session: session)
        work.classification = .focus
        context.insert(work)
        let away = ActivityEvent(startedAt: start.addingTimeInterval(focus), endedAt: start.addingTimeInterval(focus + drift),
                                 bundleIdentifier: "com.apple.Safari", appName: "Safari",
                                 url: "https://x.com/home", session: session)
        away.classification = .distraction
        context.insert(away)
    }
}
