import Foundation

/// What the new Apps & Sites says, apart from the view so tests can pin it.
enum AppsPageWords {
    /// Over the three columns, and on the one that's picked.
    static func short(_ c: Classification) -> String {
        switch c {
        case .focus:       return String(localized: "Work", comment: "What an app or a site is to the user. Column title and short button")
        case .neutral:     return String(localized: "Neither", comment: "An app or a site that's neither work nor a distraction. Column title and short button")
        case .distraction: return String(localized: "Distraction", comment: "What an app or a site is to the user. Column title and short button")
        }
    }

    /// The answers to "Is Slack work?".
    static func answer(_ c: Classification) -> String {
        switch c {
        case .focus:       return String(localized: "It's work")
        case .neutral:     return String(localized: "It's neither", comment: "Button: this app is neither work nor a distraction")
        case .distraction: return String(localized: "It's a distraction")
        }
    }

    /// - Parameter kind: a rule about window titles counts from now on, the
    ///   others for earlier days too.
    static func sorted(_ name: String, as c: Classification, kind: RuleMatchKind = .host) -> String {
        if kind == .titleRegex {
            switch c {
            case .focus:       return String(localized: "Windows with “\(name)” in the title count as work from now on.")
            case .neutral:     return String(localized: "Windows with “\(name)” in the title count as neither from now on.")
            case .distraction: return String(localized: "Windows with “\(name)” in the title count as a distraction from now on.")
            }
        }
        switch c {
        case .focus:       return String(localized: "\(name) counts as work now, on earlier days too.", comment: "An app or a site")
        case .neutral:     return String(localized: "\(name) counts as neither now, on earlier days too.", comment: "An app or a site that's neither work nor a distraction")
        case .distraction: return String(localized: "\(name) counts as a distraction now, on earlier days too.", comment: "An app or a site")
        }
    }

    /// Who decided it.
    /// - Parameter narrower: a rule about its windows or pages decides some of its time.
    static func source(_ item: AppsItem, narrower: Bool) -> String {
        if item.perVideo { return String(localized: "Each video is judged by its title.") }
        if let whole = item.widerRule { return String(localized: "It goes by the rule for \(whole).", comment: "A site the rule is about, like google.com for docs.google.com") }
        switch item.source {
        case .user:    return String(localized: "You said so.")
        case .smart:   return String(localized: "Sorted for you.")
        case .builtIn: return String(localized: "FocusGuard's own guess. Pick another if it's wrong.")
        case .none:
            if item.row.classification == .neutral { return String(localized: "You haven't said yet, so it counts as neither.") }
            return narrower ? String(localized: "You haven't said yet. A rule about its windows or pages decides most of it.")
                : String(localized: "You haven't said yet.")
        }
    }

    /// Under its name in the list: who decided, or why.
    static func note(_ item: AppsItem) -> String {
        if item.isSmart { return item.why }
        switch item.source {
        case .none:    return String(localized: "\(item.kindName) · not sorted yet", comment: "The first part is App or Site")
        case .builtIn: return String(localized: "\(item.kindName) · FocusGuard's guess", comment: "The first part is App or Site")
        case .user:    return String(localized: "\(item.kindName) · you said so", comment: "The first part is App or Site")
        case .smart:   return item.why
        }
    }

    /// Under a rule: how much it covers.
    static func note(_ rule: RuleItem) -> String {
        switch rule.kind {
        case .bundleId: return String(localized: "App", comment: "An application, as opposed to a website")
        case .host:     return String(localized: "The whole site")
        case .urlPrefix, .titleRegex: return rule.note
        }
    }

    /// "App · 48m in the last 7 days".
    static func used(_ item: AppsItem, range: AppsRange) -> String {
        let time = item.row.seconds >= 60 ? range.spent(DayPanelWords.duration(item.row.seconds))
            : item.row.seconds > 0 ? range.spent(String(localized: "Under a minute"))
            : notUsed(range)
        return [item.kindName, time].joined(separator: " · ")
    }

    /// "25m today, 10m of it in sessions".
    static func today(_ item: AppsItem) -> String {
        guard item.row.seconds >= 60 else { return item.row.seconds > 0 ? AppsRange.today.spent(String(localized: "Under a minute")) : notUsed(.today) }
        let all = AppsRange.today.spent(DayPanelWords.duration(item.row.seconds)), inSession = item.row.inSession
        if inSession < 60 { return String(localized: "\(all), none of it in sessions", comment: "The first part is like: 25m today") }
        // Less than a minute of it outside.
        if item.row.outsideSession < 60 { return String(localized: "\(all), all in sessions", comment: "The first part is like: 25m today") }
        return String(localized: "\(all), \(DayPanelWords.duration(inSession)) of it in sessions", comment: "The first part is like: 25m today. Then a duration")
    }

    static func notUsed(_ range: AppsRange) -> String {
        switch range {
        case .today: return String(localized: "not used today")
        case .week:  return String(localized: "not used in the last 7 days")
        case .month: return String(localized: "not used in the last 30 days")
        }
    }

    /// What it does to the user's days: when it's used, and how often it ends a stretch.
    /// - Parameter clock: seconds from the day's start as a time of day.
    static func facts(ended: RidgeKnown.Question?, mostly: ClosedRange<TimeInterval>?, clock: (TimeInterval) -> String) -> String? {
        let when = mostly.map { String(localized: "Mostly between \(clock($0.lowerBound)) and \(clock($0.upperBound)).", comment: "Two times of day: when an app is used") }
        let ends = ended.map {
            String(localized: "\($0.ended) of your last \($0.of) stretches of work ended here. You're usually back in \(DayPanelWords.duration(max(60, $0.back))).",
                   comment: "Two counts, then a duration")
        }
        let facts = [when, ends].compactMap { $0 }
        return facts.isEmpty ? nil : facts.joined(separator: " ")
    }

    /// Beside the page's title, when nothing is looked at.
    static func total(_ items: [AppsItem], range: AppsRange) -> String {
        func sum(_ c: Classification) -> TimeInterval { RidgeMath.total(items.filter { $0.row.classification == c }) { $0.row.seconds } }
        let work = sum(.focus), away = sum(.distraction), all = RidgeMath.total(items) { $0.row.seconds }
        guard all >= 60 else { return range.nothingTracked }
        // All of it neither, as on the first day.
        guard work >= 60 || away >= 60 else { return range.spent(DayPanelWords.duration(all)) }
        let worked = String(localized: "\(DayPanelWords.duration(work)) of work", comment: "A duration")
        guard away >= 60 else { return range.spent(worked) }
        return String(localized: "\(worked), \(DayPanelWords.duration(away)) on distractions", comment: "The first part is like: 51h of work. Then a duration")
    }

    /// When every one worth asking about is sorted.
    static func rest(_ queue: AppsQueue) -> String {
        let rest = (queue.small + queue.guesses).filter { $0.row.seconds > 0 }
        guard !rest.isEmpty else {
            return queue.leftAsIs == 0 ? String(localized: "Every app and site you used is sorted.")
                : String(localized: "The rest is sorted. You left \(queue.leftAsIs) as is.", comment: "How many apps and sites the user chose not to sort")
        }
        let time = DayPanelWords.duration(max(60, RidgeMath.total(rest) { $0.row.seconds }))
        return String(localized: "\(rest.count) more took \(time) in all, too little to change your numbers.",
                      comment: "Plural on the number of apps and sites; then a duration")
    }
}

extension AppsItem {
    /// The rule that decides it, when that's about more than this: google.com
    /// for docs.google.com. Its own can be made, but that one isn't its to forget.
    var widerRule: String? {
        guard source != .none, let rulePattern, rulePattern != target, ruleKind == .host || ruleKind == .bundleId else { return nil }
        return rulePattern
    }
}
