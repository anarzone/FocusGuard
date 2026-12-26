import Foundation

extension AppState {
    /// Called once from `init`, outside the UI tests' copy.
    func wirePush() {
        PushCoordinator.retireOlderCards(.standard)
        push.readDay = { [weak self] in await self?.readDay(now: $0) }
        push.readBefore = { [weak self] in await self?.longDrifts(before: $0) }
        push.currentMoment = { [weak self] in self?.pushMoment() }
        push.length = { [weak self] in self?.pushLength($0, now: $1) }
        push.withdraw = { [weak self] in self?.island?.remove(key: "push") }
        push.present = { [weak self] line, drift, minutes, fill in
            guard let self else { return .notAllowed }
            return outcome(of: notificationPresenter.presentPush(line, minutes: minutes, withMusic: startsWithMusic, place: drift.place,
                                                                 driftMinutes: drift.minutes, fill: fill))
        }
    }

    private func outcome(of delivery: NotificationPresenter.Delivery) -> PushCoordinator.Outcome {
        switch delivery {
        case .onIsland: return .waiting
        case .held:     return .tooSoon
        case .dropped:  return .notAllowed
        // macOS shows it by itself, if it may.
        case .sent:     return notificationPresenter.macOSAllows() ? .shown : .notAllowed
        }
    }

    /// The length the menu would open on. Nil when there's no room before the next meeting.
    private func pushLength(_ known: RidgeKnown, now: Date) -> Int? {
        let meeting = integrations.nextMeeting.flatMap { $0.isShown(at: now) ? $0.start : nil }
        let suggested = known.suggestion(untilCall: meeting?.timeIntervalSince(now))
        guard suggested.reason != .afterCall else { return nil }
        return DayPanelWords.opening(suggested: suggested, usual: notificationPresenter.usualMinutes, call: meeting, now: now)
    }

    /// The twelve weeks before `first`, two at a time, by the push's own rules.
    /// Breaks and sessions of back then can't be told apart here: a few who
    /// went back to work on time are in it, so it's rather too hard to beat than too easy.
    private func longDrifts(before first: Date, now: Date = .now) async -> PushTally? {
        let runs = WaitLog.shared.runs, report = await readDay(now: now), calendar = Calendar.current
        let since = max(0, calendar.dateComponents([.day], from: calendar.startOfDay(for: first), to: calendar.startOfDay(for: now)).day ?? 0)
        var tally = PushTally()
        for back in stride(from: since, to: since + 6 * StatsStore.ridgeStep, by: StatsStore.ridgeStep) {
            for (day, drifts) in await stats.ridgeDrifts(back: back, now: now, runs: runs) where StreakCalculator.counts(day) {
                tally.add(drifts, goal: FocusGoal.seconds(on: day), until: report.window?.upperBound)
            }
        }
        return tally
    }

    func wireEvening() {
        evening.readDay = { [weak self] in await self?.readDay(now: $0) }
        evening.readStreak = { [weak self] in
            guard let self else { return 0 }
            return await StreakCalculator.ownDays(stats, now: $0) ?? 0
        }
        evening.lastPush = { [weak self] in self?.push.memory.records.last?.at }
        evening.withdraw = { [weak self] in self?.island?.remove(key: "dailySummary") }
        evening.present = { [weak self] wrapUp, until in
            guard let self else { return .notAllowed }
            return outcome(of: notificationPresenter.presentEveningWrapUp(wrapUp, until: until))
        }
        push.eveningDue = { HabitSettings.isOn(HabitSettings.eveningWrapUp) && !EarlierWindow.isOn() ? EveningCoordinator.due($0) : nil }
    }

    /// A session now would start the user's playlist.
    private var startsWithMusic: Bool {
        guard FeatureFlags.music, let playlist = music.selected else { return false }
        return music.player(for: playlist.service).isInstalled
    }

    /// What's going on right now. Read at each of the tracker's looks.
    func pushMoment(now: Date = .now) -> PushCoordinator.Moment {
        let isThere = !tracker.isAway && !tracker.isSuspended && !tracker.isFrontmostSelf, front = isThere ? tracker.currentSnapshot : nil
        var moment = PushCoordinator.Moment(now: now, isAtWork: front?.classification == .focus,
                                            isElsewhere: sessionManager.currentSession != nil || breakManager.isOnBreak || habits.currentCall != nil,
                                            toolWorks: waits.isToolWorking)
        guard let front, front.classification == .distraction else { return moment }
        // Never a private window's name, where the browser says that it's one.
        moment.place = front.isPrivateWindow ? "" : BlockRequest.displayHost(front.url) ?? front.appName
        moment.isPresent = IdleMonitor.secondsSinceInput() < PushRules.present || IdleMonitor.displayKeptAwake()
        return moment
    }
}
