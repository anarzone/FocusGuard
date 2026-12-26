import Foundation

extension AppState {
    /// Called once from `init`, outside the UI tests' copy.
    func wirePush() {
        PushCoordinator.retireOlderCards(.standard)
        push.readDay = { [weak self] in await self?.readDay(now: $0) }
        push.present = { [weak self] line, minutes, fill in
            guard let self else { return }
            let sent = notificationPresenter.presentPush(line, minutes: minutes, withMusic: startsWithMusic, place: pushPlace(), fill: fill)
            // macOS shows it by itself; the island says when it does.
            if sent == .sent { push.shown(at: .now) }
        }
    }

    /// A session now would start the user's playlist.
    private var startsWithMusic: Bool {
        guard FeatureFlags.music, let playlist = music.selected else { return false }
        return music.player(for: playlist.service).isInstalled
    }

    /// What's going on right now. Read at each of the tracker's looks.
    func pushMoment(now: Date = .now) -> PushCoordinator.Moment {
        let isThere = !tracker.isAway && !tracker.isSuspended && !tracker.isFrontmostSelf, front = isThere ? tracker.currentSnapshot : nil
        return .init(now: now, place: front?.classification == .distraction ? pushPlace() ?? "" : nil,
                     isAtWork: front?.classification == .focus,
                     isElsewhere: sessionManager.currentSession != nil || breakManager.isOnBreak || habits.currentCall != nil,
                     toolWorks: waits.isWaiting)
    }

    /// "x.com", or the app's name. Never a private window's.
    private func pushPlace() -> String? {
        guard let front = tracker.currentSnapshot, !front.isPrivateWindow else { return nil }
        return BlockRequest.displayHost(front.url) ?? front.appName
    }
}
