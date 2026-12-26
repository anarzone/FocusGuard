import AppKit
import Foundation
import SwiftData

/// What Apps & Sites shows: Used, the rules, or the sorting flow.
enum AppsMode: Hashable {
    case used, rules, sort
}

/// How far back "Used" looks.
enum AppsRange: String, CaseIterable, Identifiable {
    case today = "Today"
    case week = "Last 7 days"
    case month = "Last 30 days"

    var id: String { rawValue }

    func start(now: Date, calendar: Calendar = .current) -> Date {
        let today = calendar.startOfDay(for: now)
        switch self {
        case .today: return today
        case .week:  return calendar.date(byAdding: .day, value: -6, to: today) ?? today
        case .month: return calendar.date(byAdding: .day, value: -29, to: today) ?? today
        }
    }

    /// The range's name in the menu. The rawValue stays as the id.
    var title: String {
        switch self {
        case .today: return String(localized: "Today")
        case .week:  return String(localized: "Last 7 days")
        case .month: return String(localized: "Last 30 days")
        }
    }

    /// "3h 20m in the last 7 days", "3h 20m today".
    func spent(_ time: String) -> String {
        switch self {
        case .today: return String(localized: "\(time) today", comment: "Time used, like: 3h 20m today")
        case .week:  return String(localized: "\(time) in the last 7 days", comment: "Time used, like: 3h 20m in the last 7 days")
        case .month: return String(localized: "\(time) in the last 30 days", comment: "Time used, like: 3h 20m in the last 30 days")
        }
    }

    /// "Nothing tracked in the last 7 days yet."
    var nothingTracked: String {
        switch self {
        case .today: return String(localized: "Nothing tracked today yet.")
        case .week:  return String(localized: "Nothing tracked in the last 7 days yet.")
        case .month: return String(localized: "Nothing tracked in the last 30 days yet.")
        }
    }
}

/// Where an app's or site's category comes from.
enum RuleSource: Equatable {
    /// No rule: it counts as neutral.
    case none
    /// One of FocusGuard's own rules.
    case builtIn
    /// Smart categories (Pro) sorted it on their own.
    case smart
    /// One the user made, here or by changing a category.
    case user

    init(_ rule: AppRule?) {
        guard let rule else { self = .none; return }
        if rule.priority >= 200 {
            self = .user
        } else {
            self = rule.priority == SmartCategories.rulePriority ? .smart : .builtIn
        }
    }

    /// "Made by" in the rules list.
    var maker: String {
        switch self {
        case .none, .builtIn: return String(localized: "Built-in", comment: "Who made a rule, in the Made by column")
        case .smart:          return String(localized: "Smart", comment: "Who made a rule, in the Made by column: smart categories")
        case .user:           return String(localized: "You", comment: "Who made a rule, in the Made by column")
        }
    }
}

/// A guess about a category, each as its own sentence: a category's name
/// can't be spliced in, since German nouns keep their capitals and
/// Azerbaijani adds suffixes.
enum AppsCategoryWords {
    /// "Looks like focus."
    static func looksLike(_ c: Classification) -> String {
        switch c {
        case .focus:       return String(localized: "Looks like focus.")
        case .neutral:     return String(localized: "Looks like neutral.")
        case .distraction: return String(localized: "Looks like distracting.")
        }
    }

    /// "Looks like focus · the reason", for the why line.
    static func looksLike(_ c: Classification, reason: String) -> String {
        switch c {
        case .focus:       return String(localized: "Looks like focus · \(reason)", comment: "After the dot: smart categories' reason for the guess")
        case .neutral:     return String(localized: "Looks like neutral · \(reason)", comment: "After the dot: smart categories' reason for the guess")
        case .distraction: return String(localized: "Looks like distracting · \(reason)", comment: "After the dot: smart categories' reason for the guess")
        }
    }

    /// "Sorted as focus for you."
    static func sortedForYou(_ c: Classification) -> String {
        switch c {
        case .focus:       return String(localized: "Sorted as focus for you.")
        case .neutral:     return String(localized: "Sorted as neutral for you.")
        case .distraction: return String(localized: "Sorted as distracting for you.")
        }
    }

    /// "FocusGuard guessed focus."
    static func guessed(_ c: Classification) -> String {
        switch c {
        case .focus:       return String(localized: "FocusGuard guessed focus.")
        case .neutral:     return String(localized: "FocusGuard guessed neutral.")
        case .distraction: return String(localized: "FocusGuard guessed distracting.")
        }
    }

    /// "Make it Focus", the button that takes a guess.
    static func makeIt(_ c: Classification) -> String {
        switch c {
        case .focus:       return String(localized: "Make it Focus")
        case .neutral:     return String(localized: "Make it Neutral")
        case .distraction: return String(localized: "Make it Distracting")
        }
    }
}

/// One app or site in "Used".
struct AppsItem: Identifiable, Equatable {
    let row: UsageRow
    let source: RuleSource
    /// The rule that decides it, if any, by kind; for the why line.
    let ruleKind: RuleMatchKind?
    /// What smart categories said: sorted on their own, or a guess that
    /// waits for the user.
    var suggestion: SmartRecord?
    /// youtube.com while each video is judged on its own.
    var perVideo = false
    /// What that rule is about: for docs.google.com it may be google.com.
    var rulePattern: String?

    var id: String { row.id }
    var name: String { row.name }
    var isSite: Bool { row.isSite }
    /// What a daily limit or rule targets: the host, or the bundle id.
    var target: String { row.host ?? row.bundleId }

    /// "Site" or "App".
    var kindName: String {
        isSite ? String(localized: "Site", comment: "A website, as opposed to an app")
            : String(localized: "App", comment: "An application, as opposed to a website")
    }

    /// "Site · built-in rule", "App · you sorted it", or smart categories'
    /// reason.
    var why: String {
        let kind = kindName
        if perVideo { return String(localized: "\(kind) · smart categories decide each video", comment: "The first part is App or Site") }
        switch source {
        case .none:
            if let suggestion { return AppsCategoryWords.looksLike(suggestion.suggested, reason: suggestion.reason) }
            return String(localized: "\(kind) · no rule yet", comment: "The first part is App or Site")
        case .builtIn: return String(localized: "\(kind) · built-in rule", comment: "The first part is App or Site")
        case .smart:   return suggestion?.reason ?? String(localized: "\(kind) · sorted by smart categories", comment: "The first part is App or Site")
        case .user:    return ruleKind == .titleRegex
            ? String(localized: "\(kind) · your window-title rule", comment: "The first part is App or Site")
            : String(localized: "\(kind) · you sorted it", comment: "The first part is App or Site")
        }
    }

    /// The why line comes from smart categories (it gets a sparkle).
    var isSmart: Bool { perVideo || source == .smart || (source == .none && suggestion != nil) }
}

@MainActor
enum AppsModelBuilder {
    /// Apps and sites used since `start`, most time first, with where each
    /// one's category comes from.
    /// `smart` adds smart categories' reasons and guesses.
    static func items(context: ModelContext, classifier: Classifier, from start: Date, to end: Date,
                      smart: SmartCategories? = nil) -> [AppsItem] {
        items(rows: MenuInsightsBuilder.usageRows(context: context, from: start, to: end, limit: usageLimit),
              classifier: classifier, smart: smart)
    }

    /// How many apps and sites the page lists.
    static let usageLimit = 300

    /// The rows read from the store (`StatsStore.usageRows`, off the main
    /// thread), each with the rule behind its category.
    static func items(rows: [UsageRow], classifier: Classifier, smart: SmartCategories? = nil) -> [AppsItem] {
        rows.map { row in
            let rule = classifier.matchingRule(bundleId: row.host == nil ? row.bundleId : "",
                                               windowTitle: nil,
                                               url: row.host.map { "https://\($0)" })
            return AppsItem(row: row, source: RuleSource(rule), ruleKind: rule?.matchKind,
                            suggestion: smart?.suggestion(for: row.id),
                            perVideo: smart?.isPerVideoOn == true && row.host.map { Classifier.host($0, matches: YouTubeVideos.host) } == true,
                            rulePattern: rule?.pattern)
        }
    }

    /// How many items each category has.
    static func counts(_ items: [AppsItem]) -> [Classification: Int] {
        Dictionary(grouping: items, by: \.row.classification).mapValues(\.count)
    }

    /// Items left to sort: the ones nobody has decided on yet, most used
    /// first, then what smart categories sorted, then the built-in guesses.
    static func toSort(_ items: [AppsItem]) -> [AppsItem] {
        items.filter { $0.source == .none } + items.filter { $0.source == .smart } + items.filter { $0.source == .builtIn }
    }
}

// MARK: - Rules

/// A rule as the Rules list shows it.
struct RuleItem: Identifiable, Equatable {
    let id: UUID
    let kind: RuleMatchKind
    /// As the rule has it: a bundle id, a host, an address or a title's words.
    let pattern: String
    /// The app's name, the host, the address prefix, or what the title contains.
    let title: String
    let note: String
    let classification: Classification
    let source: RuleSource
    let limitMinutes: Int?

    /// "App", "Site", "Part of a site", "Window title".
    var matchLabel: String { kind == .titleRegex ? String(localized: "Window title") : kind.label }
}

@MainActor
enum RuleItemBuilder {
    static func items(rules: [AppRule], limits: [LimitStatus]) -> [RuleItem] {
        let hosts = Set(rules.filter { $0.matchKind == .host }.map { $0.pattern.lowercased() })
        return rules
            .sorted { ($0.priority, $0.createdAt) > ($1.priority, $1.createdAt) }
            .map { rule in
                let limit = limits.first { status in
                    switch rule.matchKind {
                    case .host:     return status.isSite && status.target == rule.pattern.lowercased()
                    case .bundleId: return !status.isSite && status.target == rule.pattern
                    default:        return false
                    }
                }
                return RuleItem(id: rule.id, kind: rule.matchKind, pattern: rule.pattern, title: title(rule), note: note(rule, hosts: hosts),
                                classification: rule.classification, source: RuleSource(rule),
                                limitMinutes: limit?.minutes)
            }
    }

    static func title(_ rule: AppRule) -> String {
        switch rule.matchKind {
        case .bundleId:   return appName(rule.pattern) ?? fallbackName(rule.pattern)
        case .host:       return rule.pattern
        case .urlPrefix:  return rule.pattern
        case .titleRegex: return String(localized: "contains “\(TitleRule.readable(rule.pattern))”", comment: "A window-title rule: the text it looks for")
        }
    }

    static func note(_ rule: AppRule, hosts: Set<String>) -> String {
        switch rule.matchKind {
        case .bundleId:   return rule.pattern
        case .host:       return String(localized: "and its subdomains", comment: "Note under a site rule, like: reddit.com and its subdomains")
        case .urlPrefix:
            let host = rule.pattern.split(separator: "/").first.map(String.init) ?? ""
            return hosts.contains(host) ? String(localized: "Wins over \(host)") : String(localized: "Only this part of the site")
        case .titleRegex: return String(localized: "Window titles, in any app")
        }
    }

    /// "Discord" from "com.hnc.Discord", for apps that aren't installed.
    static func fallbackName(_ bundleId: String) -> String {
        let parts = bundleId.split(separator: ".").map(String.init)
        guard var name = parts.last else { return bundleId }
        // "com.example.Thing.desktop" says less than the part before it.
        if ["desktop", "app", "mac", "macos", "client", "electron"].contains(name.lowercased()), parts.count > 1 {
            name = parts[parts.count - 2]
        }
        return name.prefix(1).uppercased() + name.dropFirst()
    }

    private static var names: [String: String?] = [:]

    /// The app's name for a bundle id, if it's installed.
    static func appName(_ bundleId: String) -> String? {
        if let cached = names[bundleId] { return cached }
        let name = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleId)
            .map { FileManager.default.displayName(atPath: $0.path).replacingOccurrences(of: ".app", with: "") }
        names[bundleId] = name
        return name
    }
}

/// Window-title rules are stored as a case-insensitive regex. The window
/// only makes "contains" rules, escaped, and reads them back as plain text.
enum TitleRule {
    static func pattern(containing text: String) -> String {
        NSRegularExpression.escapedPattern(for: text.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    /// The text a "contains" rule looks for, or the raw pattern for others.
    static func readable(_ pattern: String) -> String {
        var out = ""
        var escaped = false
        for ch in pattern {
            if escaped { out.append(ch); escaped = false; continue }
            if ch == "\\" { escaped = true; continue }
            out.append(ch)
        }
        return out
    }
}

// MARK: - Matching preview

/// "Matched 46 visits in the last 7 days, 1h 05m in total."
@MainActor
enum RuleMatchPreview {
    struct Result: Equatable {
        let visits: Int
        let seconds: TimeInterval
    }

    static func preview(kind: RuleMatchKind, pattern: String, context: ModelContext, now: Date = .now) -> Result? {
        let trimmed = pattern.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty else { return nil }
        let start = AppsRange.week.start(now: now)
        let descriptor = FetchDescriptor<ActivityEvent>(predicate: #Predicate { $0.endedAt >= start })
        let events = Persistence.fetch(context, descriptor)
        var visits = 0
        var seconds: TimeInterval = 0
        var lastMatched = false
        for event in events.sorted(by: { $0.startedAt < $1.startedAt }) {
            let matched: Bool
            switch kind {
            case .bundleId:
                matched = event.bundleIdentifier == pattern
            case .host:
                matched = event.url.flatMap { URL(string: $0)?.host?.lowercased() }
                    .map { Classifier.host($0, matches: trimmed) } ?? false
            case .urlPrefix:
                matched = event.url.map { Classifier.url($0, matchesPrefix: trimmed) } ?? false
            case .titleRegex:
                matched = event.windowTitle?.localizedCaseInsensitiveContains(pattern.trimmingCharacters(in: .whitespaces)) ?? false
            }
            if matched {
                seconds += max(0, event.duration)
                if !lastMatched { visits += 1 }
            }
            lastMatched = matched
        }
        return Result(visits: visits, seconds: seconds)
    }
}
