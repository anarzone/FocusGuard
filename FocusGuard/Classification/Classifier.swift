import Foundation
import SwiftData

/// Resolves an `(bundleId, windowTitle, url)` tuple into a `Classification`
/// using the user-editable rule store.
///
/// Caching: rule fetches are cheap (single-table, low cardinality) but doing
/// them on every 1 Hz tick is wasteful. We snapshot rules into memory and
/// refresh after `cacheTTL` seconds, or eagerly when the rules editor calls
/// `invalidate()`.
@MainActor
@Observable
final class Classifier {
    private let context: ModelContext
    private var rules: [AppRule] = []
    /// Title patterns compiled once per refresh; invalid ones map to nil.
    private var compiledTitlePatterns: [String: Regex<AnyRegexOutput>?] = [:]
    private var lastFetch: Date?
    private let cacheTTL: TimeInterval = 30

    /// True while Strict locks the blocked list (until the session ends):
    /// nothing blocked can be unblocked then. Set by AppState.
    @ObservationIgnored var isBlockListLocked: () -> Bool = { false }

    /// Pro "YouTube video by video": a page's own verdict, which wins over
    /// the site's rules. Set by SmartCategories; nil means the rules decide.
    @ObservationIgnored var pageVerdict: (_ url: String) -> Classification? = { _ in nil }

    init(context: ModelContext) {
        self.context = context
        refresh()
    }

    func invalidate() {
        lastFetch = nil
        // Rules changed (and setOverride back-fills past events): totals the
        // stats store kept for past days are out of date.
        NotificationCenter.default.post(name: .activityTotalsChanged, object: nil)
    }

    /// Persist a user override for a given bundle ID or host. Replaces any
    /// existing rule with the same pattern + match-kind so toggling between
    /// classifications doesn't accumulate dead rows. Higher priority (300)
    /// than the default 200 to ensure user overrides win cleanly. Returns
    /// false when Strict's lock refuses to unblock it.
    ///
    /// A part-of-a-site override (`urlPrefix`, "host/path") gets 310, so it
    /// wins over its whole site's.
    @discardableResult
    func setOverride(bundleId: String? = nil, host: String? = nil, urlPrefix: String? = nil,
                     classification: Classification, past: [ActivityEvent]? = nil) -> Bool {
        let pattern: String
        let kind: RuleMatchKind
        if let bundleId, !bundleId.isEmpty {
            pattern = bundleId
            kind = .bundleId
        } else if let host, !host.isEmpty {
            pattern = host
            kind = .host
        } else if let urlPrefix, !urlPrefix.isEmpty {
            pattern = urlPrefix.lowercased()
            kind = .urlPrefix
        } else {
            return false
        }
        if classification != .distraction, isBlockListLocked(), isBlocked(pattern, kind) { return false }
        let priority = kind == .urlPrefix ? 310 : 300

        let kindRaw = kind.rawValue
        let descriptor = FetchDescriptor<AppRule>(
            predicate: #Predicate { $0.pattern == pattern && $0.matchKindRaw == kindRaw }
        )
        let existing = (try? context.fetch(descriptor)) ?? []
        for rule in existing {
            rule.classification = classification
            rule.priority = priority
        }
        if existing.isEmpty {
            context.insert(AppRule(
                pattern: pattern,
                matchKind: kind,
                classification: classification,
                priority: priority
            ))
        }

        // Back-fill: reclassify past ActivityEvent rows so the change is
        // visible in current reports immediately, not just for future events.
        let raw = classification.rawValue
        switch kind {
        case .bundleId:
            for e in past ?? activity(of: pattern, .bundleId) { e.classificationRaw = raw }
        case .host:
            // Host match is "url contains host" — predicate runs over all
            // events with a non-nil URL and we filter in Swift. Cheap enough
            // since reclassification is a rare action.
            for e in past ?? activity(of: pattern, .host) {
                // A video judged on its own keeps its verdict.
                e.classificationRaw = e.url.flatMap(pageVerdict)?.rawValue ?? raw
            }
        case .urlPrefix:
            for e in past ?? activity(of: pattern, .urlPrefix) { e.classificationRaw = raw }
        case .titleRegex:
            break
        }

        try? context.save()
        invalidate()
        return true
    }

    // MARK: - Sorting that can be taken back

    /// How things were before an app or site was sorted.
    struct SortUndo {
        fileprivate let pattern: String
        fileprivate let kind: RuleMatchKind
        /// Its rules as they were, built-in ones too: sorting rewrites those in
        /// place. Empty: there was none.
        /// With its age: of two that match, the newer one wins.
        fileprivate let rules: [(classification: Classification, priority: Int, createdAt: Date)]
        /// Its past activity that counted as something else.
        fileprivate let events: [PersistentIdentifier: Int]
        /// What all the rest of it counted as already. Nil: `events` has it all.
        fileprivate let rest: Int?
        fileprivate let at: Date
    }

    /// Sorts an app or a site as `setOverride` does and hands back the way it
    /// was. Nil when Strict's lock refuses.
    func sort(_ key: String, isSite: Bool, as classification: Classification, now: Date = .now) -> SortUndo? {
        sort(key, isSite ? .host : .bundleId, as: classification, now: now)
    }

    /// The same for any rule. One about window titles counts from now on: past
    /// activity isn't gone through for it.
    func sort(_ key: String, _ kind: RuleMatchKind, as classification: Classification, now: Date = .now) -> SortUndo? {
        let raw = classification.rawValue
        // Read once, for `setOverride` too: a site's takes going through every visit.
        let past = activity(of: key, kind)
        var before: [PersistentIdentifier: Int] = [:]
        for event in past where event.classificationRaw != raw {
            before[event.persistentModelID] = event.classificationRaw
        }
        let undo = SortUndo(pattern: key, kind: kind, rules: rules(for: key, kind).map { ($0.classification, $0.priority, $0.createdAt) },
                            events: before, rest: raw, at: now)
        guard kind != .titleRegex else {
            guard !holdsTitle(key) || classification == .distraction else { return nil }
            let own = rules(for: key, kind)
            for rule in own { rule.classification = classification }
            if own.isEmpty { context.insert(AppRule(pattern: key, matchKind: kind, classification: classification, priority: 300)) }
            try? context.save()
            invalidate()
            return undo
        }
        return setOverride(bundleId: kind == .bundleId ? key : nil, host: kind == .host ? key : nil, urlPrefix: kind == .urlPrefix ? key : nil,
                           classification: classification, past: past) ? undo : nil
    }

    /// Strict keeps a blocking rule about window titles until the session ends.
    private func holdsTitle(_ pattern: String) -> Bool {
        isBlockListLocked() && rules(for: pattern, .titleRegex).contains { $0.classification == .distraction }
    }

    /// Forgets what the user said about an app or a site: FocusGuard's own rule
    /// for it is back, or none, and past activity counts by that. Hands back
    /// the way it was. Nil when Strict's lock refuses.
    ///
    /// Not `clearCategory`: sorting rewrites a built-in rule in place, and
    /// deleting it would leave a site FocusGuard knows without a rule.
    func forget(_ key: String, isSite: Bool, now: Date = .now) -> SortUndo? {
        forget(key, isSite ? .host : .bundleId, now: now)
    }

    /// The same for any rule.
    func forget(_ key: String, _ kind: RuleMatchKind, now: Date = .now) -> SortUndo? {
        let own = DefaultRules.seeds.first { $0.pattern == key && $0.kind == kind }
        if own?.classification != .distraction, isBlockListLocked(), isBlocked(key, kind) || holdsTitle(key) { return nil }
        let past = activity(of: key, kind), rules = rules(for: key, kind)
        let undo = SortUndo(pattern: key, kind: kind, rules: rules.map { ($0.classification, $0.priority, $0.createdAt) },
                            events: Dictionary(uniqueKeysWithValues: past.compactMap { event in event.classificationRaw.map { (event.persistentModelID, $0) } }), rest: nil, at: now)
        for (index, rule) in rules.enumerated() {
            if index == 0, let own {
                rule.classification = own.classification
                rule.priority = DefaultRules.priority
            } else {
                context.delete(rule)
            }
        }
        try? context.save()
        lastFetch = nil
        for event in past { event.classification = classify(bundleId: event.bundleIdentifier, windowTitle: event.windowTitle, url: event.url) }
        try? context.save()
        invalidate()
        return undo
    }

    /// Puts the rule and the past activity back. What was tracked since then
    /// counts by the rules as they are again. False when Strict's lock refuses:
    /// taking back "it's a distraction" would unblock it.
    @discardableResult
    func undo(_ sort: SortUndo) -> Bool {
        if isBlockListLocked(), isBlocked(sort.pattern, sort.kind) || holdsTitle(sort.pattern), sort.rules.first?.classification != .distraction { return false }
        let now = rules(for: sort.pattern, sort.kind)
        for (index, rule) in now.enumerated() {
            if index < sort.rules.count {
                rule.classification = sort.rules[index].classification
                rule.priority = sort.rules[index].priority
                rule.createdAt = sort.rules[index].createdAt
            } else {
                context.delete(rule)
            }
        }
        for rule in sort.rules.dropFirst(now.count) {
            context.insert(AppRule(pattern: sort.pattern, matchKind: sort.kind, classification: rule.classification, priority: rule.priority,
                                   createdAt: rule.createdAt))
        }
        try? context.save()
        lastFetch = nil
        for event in activity(of: sort.pattern, sort.kind) {
            // A rule about a part of it, made since, still stands.
            let rule = matchingRule(bundleId: event.bundleIdentifier, windowTitle: nil, url: event.url)
            if let rule, rule.createdAt >= sort.at, rule.pattern != sort.pattern || rule.matchKind != sort.kind {
                event.classification = event.url.flatMap(pageVerdict) ?? rule.classification
            } else if let raw = sort.events[event.persistentModelID] {
                event.classificationRaw = raw
            } else if event.startedAt >= sort.at {
                event.classification = classify(bundleId: event.bundleIdentifier, windowTitle: event.windowTitle, url: event.url)
            } else if let rest = sort.rest {
                event.classificationRaw = rest
            }
        }
        try? context.save()
        invalidate()
        return true
    }

    private func rules(for pattern: String, _ kind: RuleMatchKind) -> [AppRule] {
        let kindRaw = kind.rawValue
        let descriptor = FetchDescriptor<AppRule>(predicate: #Predicate { $0.pattern == pattern && $0.matchKindRaw == kindRaw },
                                                  sortBy: [SortDescriptor(\.createdAt)])
        return (try? context.fetch(descriptor)) ?? []
    }

    private func activity(of pattern: String, _ kind: RuleMatchKind) -> [ActivityEvent] {
        if kind == .titleRegex { return [] }
        guard kind != .bundleId else {
            return (try? context.fetch(FetchDescriptor<ActivityEvent>(predicate: #Predicate { $0.bundleIdentifier == pattern }))) ?? []
        }
        let visits = Self.visits(to: pattern, in: context)
        return kind == .host ? visits : visits.filter { $0.url.map { Self.url($0, matchesPrefix: pattern) } == true }
    }

    /// Every visit to a site and its subdomains. The store looks for the
    /// address, so months of other sites aren't read for it: going through all
    /// of them took over a second, with the app waiting.
    static func visits(to pattern: String, in context: ModelContext) -> [ActivityEvent] {
        var site = pattern.lowercased().trimmingCharacters(in: .whitespaces)
        if let scheme = site.range(of: "://") { site = String(site[scheme.upperBound...]) }
        site = site.split(separator: "/").first.map(String.init) ?? site
        if site.hasPrefix("www.") { site = String(site.dropFirst(4)) }
        guard !site.isEmpty else { return [] }
        let found = Persistence.fetch(context, FetchDescriptor<ActivityEvent>(predicate: #Predicate { $0.url?.localizedStandardContains(site) == true }))
        return found.filter { event in
            guard let host = event.url.flatMap({ URL(string: $0)?.host?.lowercased() }) else { return false }
            return Self.host(host, matches: site)
        }
    }

    /// What the rules for exactly this say. Undoing an earlier change checks it:
    /// something newer, said elsewhere, isn't undone with it.
    func ruleState(_ pattern: String, _ kind: RuleMatchKind) -> [String] {
        rules(for: pattern, kind).map { "\($0.classification.rawValue)/\($0.priority)" }
    }

    /// Whether this app or site is classified as a distraction right now.
    func isBlocked(_ pattern: String, _ kind: RuleMatchKind) -> Bool {
        switch kind {
        case .bundleId:   return classify(bundleId: pattern, windowTitle: nil, url: nil) == .distraction
        case .host, .urlPrefix:
            return classify(bundleId: "", windowTitle: nil, url: "https://\(pattern)") == .distraction
        case .titleRegex: return false
        }
    }

    func classify(bundleId: String, windowTitle: String?, url: String?) -> Classification {
        if let url, let verdict = pageVerdict(url) { return verdict }
        return matchingRule(bundleId: bundleId, windowTitle: windowTitle, url: url)?.classification ?? .neutral
    }

    /// The rule that decides this activity, highest priority first; nil
    /// means the neutral default.
    func matchingRule(bundleId: String, windowTitle: String?, url: String?) -> AppRule? {
        if shouldRefresh { refresh() }

        let host = url.flatMap { URL(string: $0)?.host?.lowercased() }

        for rule in rules {
            let pattern = rule.pattern
            switch rule.matchKind {
            case .bundleId:
                if bundleId == pattern { return rule }

            case .host:
                if let host, Self.host(host, matches: pattern) {
                    return rule
                }

            case .titleRegex:
                if let title = windowTitle,
                   let regex = compiledTitlePatterns[pattern] ?? nil,
                   (try? regex.firstMatch(in: title)) != nil {
                    return rule
                }

            case .urlPrefix:
                if let url, Self.url(url, matchesPrefix: pattern) {
                    return rule
                }
            }
        }
        return nil
    }

    // MARK: - Private

    private var shouldRefresh: Bool {
        guard let last = lastFetch else { return true }
        return Date().timeIntervalSince(last) > cacheTTL
    }

    private func refresh() {
        var descriptor = FetchDescriptor<AppRule>()
        // Highest priority first; on a tie the newer rule wins, so the
        // order is the same on every launch.
        descriptor.sortBy = [SortDescriptor(\.priority, order: .reverse),
                             SortDescriptor(\.createdAt, order: .reverse)]
        rules = (try? context.fetch(descriptor)) ?? []
        compiledTitlePatterns = [:]
        for rule in rules where rule.matchKind == .titleRegex && compiledTitlePatterns[rule.pattern] == nil {
            let regex = Self.compileTitlePattern(rule.pattern)
            if regex == nil {
                Persistence.logger.error("ignoring invalid title rule: \(rule.pattern, privacy: .public)")
            }
            compiledTitlePatterns[rule.pattern] = .some(regex)
        }
        lastFetch = .now
    }

    // MARK: - Matching

    /// A site rule matches the host itself and its subdomains — `youtube.com`
    /// matches `m.youtube.com`, but not `notyoutube.com` or
    /// `youtube.com.example.net` (it used to be a plain substring check).
    nonisolated static func host(_ host: String, matches pattern: String) -> Bool {
        var p = pattern.lowercased().trimmingCharacters(in: .whitespaces)
        if let schemeEnd = p.range(of: "://") { p = String(p[schemeEnd.upperBound...]) }
        if let slash = p.firstIndex(of: "/") { p = String(p[..<slash]) }
        if p.hasPrefix("www.") { p = String(p.dropFirst(4)) }
        guard !p.isEmpty else { return false }
        let h = host.lowercased()
        return h == p || h.hasSuffix("." + p)
    }

    /// A part-of-a-site pattern ("youtube.com/shorts") matches its host the
    /// way a site rule does, then the path on whole segments: `/shorts` and
    /// `/shorts/abc`, not `/shortsale`.
    static func url(_ url: String, matchesPrefix pattern: String) -> Bool {
        var p = pattern.lowercased().trimmingCharacters(in: .whitespaces)
        if let schemeEnd = p.range(of: "://") { p = String(p[schemeEnd.upperBound...]) }
        guard let slash = p.firstIndex(of: "/") else {
            return URL(string: url)?.host.map { host($0, matches: p) } ?? false
        }
        let hostPattern = String(p[..<slash])
        var pathPattern = String(p[slash...])
        while pathPattern.count > 1, pathPattern.hasSuffix("/") { pathPattern.removeLast() }
        guard let components = URLComponents(string: url),
              let urlHost = components.host, host(urlHost, matches: hostPattern) else { return false }
        let path = components.path.lowercased()
        if pathPattern == "/" { return true }
        return path == pathPattern || path.hasPrefix(pathPattern + "/")
    }

    /// Case-insensitive title pattern, or nil when it isn't valid.
    static func compileTitlePattern(_ pattern: String) -> Regex<AnyRegexOutput>? {
        (try? Regex(pattern))?.ignoresCase()
    }
}
