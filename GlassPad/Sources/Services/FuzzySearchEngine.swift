import Foundation

/// Parsed search power-filter tokens (`run:`, `cat:`, `arch:arm`/`intel`/`universal`, `hidden:`, `web:`).
struct ParsedSearchQuery: Equatable, Sendable {
    var freeText: String
    var onlyRunning: Bool = false
    var onlyHidden: Bool = false
    var onlyWebApps: Bool = false
    var categoryFilter: String?
    var architectureFilter: AppArchitecture?

    var includeHidden: Bool {
        get { onlyHidden }
        set { onlyHidden = newValue }
    }

    static func parse(_ rawQuery: String) -> ParsedSearchQuery {
        var parsed = ParsedSearchQuery(freeText: "")
        var freeTokens: [String] = []

        for rawToken in rawQuery.split(whereSeparator: { $0.isWhitespace }) {
            let token = String(rawToken)
            let lower = token.lowercased()

            if lower == "run:" || lower == "running:" {
                parsed.onlyRunning = true
            } else if lower == "hidden:" {
                parsed.onlyHidden = true
            } else if lower == "web:" || lower == "webapp:" {
                parsed.onlyWebApps = true
            } else if lower.hasPrefix("cat:") {
                let val = String(lower.dropFirst("cat:".count))
                if !val.isEmpty {
                    parsed.categoryFilter = val
                }
            } else if lower.hasPrefix("arch:") {
                let val = String(lower.dropFirst("arch:".count))
                switch val {
                case "arm", "arm64", "silicon", "apple":
                    parsed.architectureFilter = .appleSilicon
                case "intel", "x86", "x86_64", "rosetta":
                    parsed.architectureFilter = .intel
                case "universal", "uni":
                    parsed.architectureFilter = .universal
                default:
                    break
                }
            } else {
                freeTokens.append(token)
            }
        }

        parsed.freeText = freeTokens.joined(separator: " ")
        return parsed
    }

    var hasActivePowerFilters: Bool {
        onlyRunning || onlyHidden || onlyWebApps || categoryFilter != nil || architectureFilter != nil
    }
}

/// Typo-tolerant fuzzy search engine matching app names, aliases, acronyms, power filters, pinned items, and System Settings.
struct FuzzySearchEngine: Sendable {
    enum SearchResultItem: Identifiable, Equatable, Sendable {
        case app(appID: String, folderBreadcrumb: String?, score: Double)
        case pinned(PinnedItem, score: Double)
        case settingsPane(SystemSettingsPane, score: Double)
        case quickCommand(QuickSystemCommand, score: Double)

        var id: String {
            switch self {
            case .app(let appID, _, _): return "app:\(appID)"
            case .pinned(let item, _): return "pinned:\(item.id.uuidString)"
            case .settingsPane(let pane, _): return "settings:\(pane.id)"
            case .quickCommand(let cmd, _): return "cmd:\(cmd.rawValue)"
            }
        }

        var score: Double {
            switch self {
            case .app(_, _, let s), .pinned(_, let s), .settingsPane(_, let s), .quickCommand(_, let s):
                return s
            }
        }
    }

    struct SearchMatch: Equatable, Sendable {
        let appID: String
        let score: Double
    }

    func rank(
        apps: [AppItem],
        query: String,
        usageStats: [String: AppUsageRecord],
        customCategoryNamesByAppID: [String: [String]] = [:],
        customizationsByAppID: [String: AppCustomization] = [:]
    ) -> [SearchMatch] {
        let normalizedQuery = normalize(query)
        guard !normalizedQuery.isEmpty else {
            return apps.map { SearchMatch(appID: $0.id, score: usageBoost(for: usageStats[$0.id])) }
        }

        var matches: [SearchMatch] = []
        for app in apps {
            let customNames = customCategoryNamesByAppID[app.id] ?? []
            let customization = customizationsByAppID[app.id]
            if let baseScore = matchScore(
                for: app,
                customization: customization,
                customCategories: customNames,
                query: normalizedQuery
            ) {
                let totalScore = baseScore + usageBoost(for: usageStats[app.id])
                matches.append(SearchMatch(appID: app.id, score: totalScore))
            }
        }

        matches.sort { lhs, rhs in
            if abs(lhs.score - rhs.score) > 0.001 {
                return lhs.score > rhs.score
            }
            return lhs.appID < rhs.appID
        }
        return matches
    }

    func searchAll(
        apps: [AppItem],
        hiddenAppIDs: Set<String> = [],
        runningBundleIDs: Set<String> = [],
        pinnedItems: [PinnedItem] = [],
        query: String,
        usageStats: [String: AppUsageRecord],
        customCategoryNamesByAppID: [String: [String]] = [:],
        customizationsByAppID: [String: AppCustomization] = [:],
        folderBreadcrumbByAppID: [String: String] = [:],
        peekHidden: Bool = false,
        includeSystemSettings: Bool,
        includeQuickCommands: Bool
    ) -> [SearchResultItem] {
        let parsed = ParsedSearchQuery.parse(query)
        let normalizedFreeText = normalize(parsed.freeText)

        guard !normalizedFreeText.isEmpty || parsed.hasActivePowerFilters else {
            return []
        }

        let showHidden = peekHidden || parsed.onlyHidden
        let filteredApps = apps.filter { app in
            if !showHidden && hiddenAppIDs.contains(app.id) {
                return false
            }
            if parsed.onlyHidden && !hiddenAppIDs.contains(app.id) {
                return false
            }
            if parsed.onlyRunning && !runningBundleIDs.contains(app.bundleIdentifier) {
                return false
            }
            if parsed.onlyWebApps && app.kind != .webApp {
                return false
            }
            if let arch = parsed.architectureFilter, app.architecture != arch {
                return false
            }
            if let catFilter = parsed.categoryFilter {
                let customCats = customCategoryNamesByAppID[app.id] ?? []
                let catMatch = normalize(app.category.displayName).contains(catFilter)
                    || customCats.contains(where: { normalize($0).contains(catFilter) })
                if !catMatch { return false }
            }
            return true
        }

        var results: [SearchResultItem] = rank(
            apps: filteredApps,
            query: parsed.freeText,
            usageStats: usageStats,
            customCategoryNamesByAppID: customCategoryNamesByAppID,
            customizationsByAppID: customizationsByAppID
        ).map { match in
            .app(appID: match.appID, folderBreadcrumb: folderBreadcrumbByAppID[match.appID], score: match.score)
        }

        if !parsed.hasActivePowerFilters && !normalizedFreeText.isEmpty {
            for item in pinnedItems {
                if let score = scoreField(rawCandidate: item.title, normalizedQuery: normalizedFreeText, weight: 0.85) {
                    results.append(.pinned(item, score: score))
                }
            }

            if includeSystemSettings {
                for pane in SystemSettingsPane.catalog {
                    if let score = scoreCatalogItem(
                        title: pane.title,
                        keywords: pane.keywords,
                        query: normalizedFreeText,
                        weight: 0.72
                    ) {
                        results.append(.settingsPane(pane, score: score))
                    }
                }
            }

            if includeQuickCommands {
                for cmd in QuickSystemCommand.allCases {
                    if let score = scoreCatalogItem(
                        title: cmd.title,
                        keywords: cmd.keywords,
                        query: normalizedFreeText,
                        weight: 0.75
                    ) {
                        results.append(.quickCommand(cmd, score: score))
                    }
                }
            }
        }

        results.sort { lhs, rhs in
            if abs(lhs.score - rhs.score) > 0.001 {
                return lhs.score > rhs.score
            }
            return lhs.id < rhs.id
        }
        return results
    }

    private func scoreCatalogItem(title: String, keywords: [String], query: String, weight: Double) -> Double? {
        var best: Double?
        if let s = scoreField(rawCandidate: title, normalizedQuery: query, weight: weight) {
            best = max(best ?? 0, s)
        }
        for kw in keywords {
            if let s = scoreField(rawCandidate: kw, normalizedQuery: query, weight: weight * 0.90) {
                best = max(best ?? 0, s)
            }
        }
        return best
    }

    private func matchScore(
        for app: AppItem,
        customization: AppCustomization?,
        customCategories: [String],
        query: String
    ) -> Double? {
        var bestScore: Double?

        if let customName = customization?.customDisplayName?.trimmingCharacters(in: .whitespacesAndNewlines),
           !customName.isEmpty,
           let s = scoreField(rawCandidate: customName, normalizedQuery: query, weight: 1.05) {
            bestScore = max(bestScore ?? 0, s)
        }

        for candidate in [app.localizedName, app.name] where !candidate.isEmpty {
            if let s = scoreField(rawCandidate: candidate, normalizedQuery: query, weight: 1.0) {
                bestScore = max(bestScore ?? 0, s)
            }
        }

        if let aliases = customization?.aliases {
            for alias in aliases where !alias.isEmpty {
                if let s = scoreField(rawCandidate: alias, normalizedQuery: query, weight: 0.95) {
                    bestScore = max(bestScore ?? 0, s)
                }
            }
        }

        if let bundleScore = scoreField(rawCandidate: app.bundleIdentifier, normalizedQuery: query, weight: 0.65) {
            bestScore = max(bestScore ?? 0, bundleScore)
        }

        if let catScore = scoreField(rawCandidate: app.category.displayName, normalizedQuery: query, weight: 0.55) {
            bestScore = max(bestScore ?? 0, catScore)
        }

        for customCat in customCategories {
            if let cScore = scoreField(rawCandidate: customCat, normalizedQuery: query, weight: 0.60) {
                bestScore = max(bestScore ?? 0, cScore)
            }
        }

        return bestScore
    }

    private func scoreField(
        rawCandidate: String,
        normalizedQuery: String,
        weight: Double,
        allowTransliteration: Bool = true
    ) -> Double? {
        let directScore = scoreDirectField(
            rawCandidate: rawCandidate,
            normalizedQuery: normalizedQuery,
            weight: weight
        )

        guard allowTransliteration, let latin = transliteratedLatin(rawCandidate) else {
            return directScore
        }

        let spacedScore = scoreDirectField(
            rawCandidate: latin,
            normalizedQuery: normalizedQuery,
            weight: weight * 0.92
        )
        let collapsedLatin = latin.replacingOccurrences(of: " ", with: "")
        let collapsedScore = collapsedLatin != latin
            ? scoreDirectField(
                rawCandidate: collapsedLatin,
                normalizedQuery: normalizedQuery,
                weight: weight * 0.92
            )
            : nil

        return [directScore, spacedScore, collapsedScore].compactMap { $0 }.max()
    }

    private func scoreDirectField(rawCandidate: String, normalizedQuery: String, weight: Double) -> Double? {
        let candidate = normalize(rawCandidate)
        guard !candidate.isEmpty else { return nil }

        if candidate == normalizedQuery {
            return 1000.0 * weight
        }

        if candidate.hasPrefix(normalizedQuery) {
            let lengthBonus = Double(normalizedQuery.count) / Double(max(candidate.count, 1)) * 40.0
            return (850.0 + lengthBonus) * weight
        }

        let words = splitWordsPreservingCamelCase(rawCandidate)
        if words.contains(where: { $0.hasPrefix(normalizedQuery) }) {
            return 780.0 * weight
        }
        if words.count > 1 {
            let acronym = String(words.compactMap { $0.first })
            if acronym == normalizedQuery {
                return 760.0 * weight
            }
            if acronym.hasPrefix(normalizedQuery) {
                return 730.0 * weight
            }
        }

        if candidate.contains(normalizedQuery) {
            return 620.0 * weight
        }

        if let subseqScore = subsequenceScore(candidate: candidate, query: normalizedQuery) {
            return subseqScore * weight
        }

        let maxAllowedDistance: Int
        if normalizedQuery.count >= 5 {
            maxAllowedDistance = 2
        } else if normalizedQuery.count >= 3 {
            maxAllowedDistance = 1
        } else {
            return nil
        }

        var minDistance = Int.max
        let targets = [candidate] + words
        for target in targets {
            let prefixTarget = target.count > normalizedQuery.count + maxAllowedDistance
                ? String(target.prefix(normalizedQuery.count + maxAllowedDistance))
                : target
            let d1 = damerauLevenshtein(Array(normalizedQuery), Array(target))
            let d2 = damerauLevenshtein(Array(normalizedQuery), Array(prefixTarget))
            minDistance = min(minDistance, min(d1, d2))
        }

        if minDistance <= maxAllowedDistance {
            return Double(340 - minDistance * 90) * weight
        }

        return nil
    }

    private func splitWordsPreservingCamelCase(_ raw: String) -> [String] {
        var words: [String] = []
        var current = ""

        for ch in raw {
            if !ch.isLetter && !ch.isNumber {
                if !current.isEmpty {
                    words.append(normalize(current))
                    current = ""
                }
            } else if ch.isUppercase && !current.isEmpty && current.last?.isLowercase == true {
                words.append(normalize(current))
                current = String(ch)
            } else {
                current.append(ch)
            }
        }
        if !current.isEmpty {
            words.append(normalize(current))
        }
        return words.filter { !$0.isEmpty }
    }

    private func subsequenceScore(candidate: String, query: String) -> Double? {
        let cChars = Array(candidate)
        let qChars = Array(query)
        guard !qChars.isEmpty, qChars.count <= cChars.count else { return nil }

        var qIndex = 0
        var consecutive = 0
        var maxConsecutive = 0
        var firstMatchIndex: Int?
        var lastMatchIndex = 0

        for (cIndex, ch) in cChars.enumerated() where qIndex < qChars.count {
            if ch == qChars[qIndex] {
                if firstMatchIndex == nil {
                    firstMatchIndex = cIndex
                }
                if cIndex == lastMatchIndex + 1 {
                    consecutive += 1
                } else {
                    consecutive = 1
                }
                maxConsecutive = max(maxConsecutive, consecutive)
                lastMatchIndex = cIndex
                qIndex += 1
            }
        }

        guard qIndex == qChars.count, let first = firstMatchIndex else {
            return nil
        }

        let span = max(1, lastMatchIndex - first + 1)
        let compactness = Double(qChars.count) / Double(span)
        return 360.0 + compactness * 140.0 + Double(maxConsecutive) * 18.0
    }

    private func damerauLevenshtein(_ a: [Character], _ b: [Character]) -> Int {
        let m = a.count
        let n = b.count
        if m == 0 { return n }
        if n == 0 { return m }
        if abs(m - n) > 3 { return abs(m - n) }

        var prevPrev = Array(repeating: 0, count: n + 1)
        var prev = Array(0...n)
        var curr = Array(repeating: 0, count: n + 1)

        for i in 1...m {
            curr[0] = i
            for j in 1...n {
                let cost = a[i - 1] == b[j - 1] ? 0 : 1
                var best = min(
                    prev[j] + 1,
                    min(curr[j - 1] + 1, prev[j - 1] + cost)
                )
                if i > 1 && j > 1 && a[i - 1] == b[j - 2] && a[i - 2] == b[j - 1] {
                    best = min(best, prevPrev[j - 2] + cost)
                }
                curr[j] = best
            }
            swap(&prevPrev, &prev)
            swap(&prev, &curr)
        }
        return prev[n]
    }

    private func normalize(_ input: String) -> String {
        input.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func transliteratedLatin(_ input: String) -> String? {
        guard input.unicodeScalars.contains(where: { !$0.isASCII }) else {
            return nil
        }
        let transformed = input
            .applyingTransform(.toLatin, reverse: false)?
            .applyingTransform(.stripDiacritics, reverse: false)?
            .lowercased()
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard let transformed, !transformed.isEmpty, transformed != normalize(input) else {
            return nil
        }
        return transformed
    }

    private func usageBoost(for record: AppUsageRecord?) -> Double {
        guard let record else { return 0 }
        var boost = 0.0
        if record.launchCount > 0 {
            boost += min(45.0, log2(Double(record.launchCount) + 1.0) * 10.0)
        }
        if let last = record.lastLaunchedAt {
            let hoursAgo = max(0.0, Date().timeIntervalSince(last) / 3600.0)
            boost += 25.0 * exp(-hoursAgo / 72.0)
        }
        return boost
    }
}
