import Foundation

// MARK: - Learn session engine (working pool + cooldown + synthesized grade)

enum LearnStage: Int, Codable, Sendable {
    case choice = 0
    case sentenceHint = 1
    case bareWord = 2
}

struct WordProgress: Codable, Sendable, Equatable {
    let wordId: String
    var stage: LearnStage = .choice
    var cooldown: Int = 0
    var wrongCount: Int = 0
    var lockedFullFlow: Bool = false
    var skippedSentenceHint: Bool = false
}

struct PendingOutcome: Codable, Sendable, Equatable {
    let wordId: String
    let isCorrect: Bool
    let nextStage: LearnStage?
    let willGraduate: Bool
    let ratingRaw: Int?
    let addToWrongBook: Bool
    let skippedSentenceHint: Bool
}

struct GraduatedEvent: Sendable, Equatable {
    let wordId: String
    let rating: Grade
    let addToWrongBook: Bool
    let isMastered: Bool
}

struct LearnSessionSnapshot: Codable, Sendable {
    static let currentSchemaVersion = 2
    var schemaVersion: Int = currentSchemaVersion
    let bookId: Int
    let createdAt: Date
    var lastActiveAt: Date
    var totalWordIds: [String]
    var pendingWordIds: [String]
    var activePool: [WordProgress]
    var completedWordIds: [String]
    var masteredWordIds: [String]
    var wrongWordIds: [String]
    var currentWordId: String?
    var lastPresentedWordId: String?
    var pendingOutcome: PendingOutcome?
    /// Words finished in the current group (group-end recap/spelling).
    var groupWordIds: [String] = []
    /// True when exit happened on the group-end recap card, so restore
    /// returns to that card instead of mixing groups.
    var awaitingGroupReview: Bool = false
}

struct LearnSessionEngine: Sendable {
    static let workingPoolSize = 5
    static let fastChoiceThreshold: TimeInterval = 2.5
    static let maxWrongBeforeForceGraduate = 3
    static let maxIdleExpiration: TimeInterval = 48 * 3600

    private(set) var snapshot: LearnSessionSnapshot

    init(bookId: Int, wordIds: [String], now: Date = Date()) {
        var snap = LearnSessionSnapshot(
            bookId: bookId, createdAt: now, lastActiveAt: now,
            totalWordIds: wordIds, pendingWordIds: wordIds, activePool: [],
            completedWordIds: [], masteredWordIds: [], wrongWordIds: [],
            currentWordId: nil, lastPresentedWordId: nil, pendingOutcome: nil)
        Self.refill(&snap)
        snap.currentWordId = Self.pickNext(from: snap)
        snapshot = snap
    }

    init?(restoring saved: LearnSessionSnapshot, currentBookId: Int,
          validWordIds: Set<String>, now: Date = Date()) {
        guard saved.schemaVersion == LearnSessionSnapshot.currentSchemaVersion,
              saved.bookId == currentBookId,
              now.timeIntervalSince(saved.lastActiveAt) <= Self.maxIdleExpiration
        else { return nil }
        var snap = saved
        snap.totalWordIds.removeAll { !validWordIds.contains($0) }
        snap.pendingWordIds.removeAll { !validWordIds.contains($0) }
        snap.activePool.removeAll { !validWordIds.contains($0.wordId) }
        snap.completedWordIds.removeAll { !validWordIds.contains($0) }
        snap.groupWordIds.removeAll { !validWordIds.contains($0) }
        snap.pendingOutcome = nil
        Self.refill(&snap)
        guard !snap.activePool.isEmpty || snap.awaitingGroupReview else { return nil }
        if snap.currentWordId == nil
            || !snap.activePool.contains(where: { $0.wordId == snap.currentWordId }) {
            snap.currentWordId = Self.pickNext(from: snap)
        }
        snapshot = snap
    }

    var completedCount: Int { snapshot.completedWordIds.count }
    var totalCount: Int { snapshot.totalWordIds.count }
    var isFinished: Bool {
        snapshot.activePool.isEmpty && snapshot.pendingWordIds.isEmpty
    }
    var visualProgress: Double {
        let total = max(1, snapshot.totalWordIds.count * 3)
        let active = snapshot.activePool.reduce(0) { $0 + $1.stage.rawValue }
        return min(1, Double(snapshot.completedWordIds.count * 3 + active) / Double(total))
    }
    var currentProgress: WordProgress? {
        guard let id = snapshot.currentWordId else { return nil }
        return snapshot.activePool.first { $0.wordId == id }
    }
    var unfinishedIds: [String] {
        snapshot.pendingWordIds + snapshot.activePool.map(\.wordId)
    }

    mutating func setGroupState(ids: [String], awaiting: Bool) {
        snapshot.groupWordIds = ids
        snapshot.awaitingGroupReview = awaiting
        snapshot.lastActiveAt = Date()
    }

    @discardableResult
    mutating func submitAnswer(isCorrect: Bool, elapsed: TimeInterval,
                               now: Date = Date()) -> PendingOutcome? {
        guard snapshot.pendingOutcome == nil, let word = currentProgress else { return nil }
        snapshot.lastActiveAt = now
        let outcome: PendingOutcome
        if isCorrect {
            switch word.stage {
            case .choice:
                let skip = !word.lockedFullFlow && elapsed <= Self.fastChoiceThreshold
                outcome = PendingOutcome(
                    wordId: word.wordId, isCorrect: true,
                    nextStage: skip ? .bareWord : .sentenceHint,
                    willGraduate: false, ratingRaw: nil,
                    addToWrongBook: false, skippedSentenceHint: skip)
            case .sentenceHint:
                outcome = PendingOutcome(
                    wordId: word.wordId, isCorrect: true, nextStage: .bareWord,
                    willGraduate: false, ratingRaw: nil,
                    addToWrongBook: false,
                    skippedSentenceHint: word.skippedSentenceHint)
            case .bareWord:
                let rating = Self.synthesize(
                    wrongCount: word.wrongCount,
                    skippedHint: word.skippedSentenceHint,
                    fastBare: elapsed <= Self.fastChoiceThreshold)
                outcome = PendingOutcome(
                    wordId: word.wordId, isCorrect: true, nextStage: nil,
                    willGraduate: true, ratingRaw: rating.rawValue,
                    addToWrongBook: rating == .again,
                    skippedSentenceHint: word.skippedSentenceHint)
            }
        } else {
            let force = word.wrongCount + 1 >= Self.maxWrongBeforeForceGraduate
            outcome = PendingOutcome(
                wordId: word.wordId, isCorrect: false,
                nextStage: force ? nil : .choice, willGraduate: force,
                ratingRaw: force ? Grade.again.rawValue : nil,
                addToWrongBook: force, skippedSentenceHint: false)
        }
        snapshot.pendingOutcome = outcome
        return outcome
    }

    @discardableResult
    mutating func confirmDetailAndAdvance(now: Date = Date()) -> GraduatedEvent? {
        guard let outcome = snapshot.pendingOutcome,
              let idx = snapshot.activePool.firstIndex(where: { $0.wordId == outcome.wordId })
        else { return nil }
        snapshot.lastActiveAt = now
        snapshot.lastPresentedWordId = outcome.wordId
        snapshot.pendingOutcome = nil
        var event: GraduatedEvent?
        if outcome.willGraduate {
            snapshot.activePool.remove(at: idx)
            if !snapshot.completedWordIds.contains(outcome.wordId) {
                snapshot.completedWordIds.append(outcome.wordId)
            }
            if !outcome.isCorrect, !snapshot.wrongWordIds.contains(outcome.wordId) {
                snapshot.wrongWordIds.append(outcome.wordId)
            }
            if let raw = outcome.ratingRaw, let rating = Grade(rawValue: raw) {
                event = GraduatedEvent(
                    wordId: outcome.wordId, rating: rating,
                    addToWrongBook: outcome.addToWrongBook, isMastered: false)
            }
        } else if let next = outcome.nextStage {
            snapshot.activePool[idx].stage = next
            snapshot.activePool[idx].skippedSentenceHint = outcome.skippedSentenceHint
            if outcome.isCorrect {
                snapshot.activePool[idx].cooldown = 3
            } else {
                snapshot.activePool[idx].wrongCount += 1
                snapshot.activePool[idx].lockedFullFlow = true
                snapshot.activePool[idx].cooldown = 3
                if !snapshot.wrongWordIds.contains(outcome.wordId) {
                    snapshot.wrongWordIds.append(outcome.wordId)
                }
            }
        }
        decrementCooldowns(except: outcome.wordId)
        Self.refill(&snapshot)
        snapshot.currentWordId = Self.pickNext(from: snapshot)
        return event
    }

    @discardableResult
    mutating func rejectLastAsForgot(now: Date = Date()) -> GraduatedEvent? {
        guard let outcome = snapshot.pendingOutcome,
              let word = snapshot.activePool.first(where: { $0.wordId == outcome.wordId })
        else { return nil }
        let force = word.wrongCount + 1 >= Self.maxWrongBeforeForceGraduate
        snapshot.pendingOutcome = PendingOutcome(
            wordId: outcome.wordId, isCorrect: false,
            nextStage: force ? nil : .choice, willGraduate: force,
            ratingRaw: force ? Grade.again.rawValue : nil,
            addToWrongBook: force, skippedSentenceHint: false)
        return confirmDetailAndAdvance(now: now)
    }

    @discardableResult
    mutating func markCurrentAsMastered(now: Date = Date()) -> GraduatedEvent? {
        guard let wordId = snapshot.currentWordId,
              let idx = snapshot.activePool.firstIndex(where: { $0.wordId == wordId })
        else { return nil }
        snapshot.lastActiveAt = now
        snapshot.pendingOutcome = nil
        snapshot.activePool.remove(at: idx)
        if !snapshot.completedWordIds.contains(wordId) {
            snapshot.completedWordIds.append(wordId)
        }
        snapshot.masteredWordIds.append(wordId)
        decrementCooldowns(except: wordId)
        Self.refill(&snapshot)
        snapshot.currentWordId = Self.pickNext(from: snapshot)
        return GraduatedEvent(wordId: wordId, rating: .easy,
                              addToWrongBook: false, isMastered: true)
    }

    static func synthesize(wrongCount: Int, skippedHint: Bool, fastBare: Bool) -> Grade {
        if wrongCount >= 2 { return .again }
        if wrongCount == 1 { return .hard }
        if skippedHint && fastBare { return .easy }
        return .good
    }

    private mutating func decrementCooldowns(except wordId: String) {
        for i in snapshot.activePool.indices where snapshot.activePool[i].wordId != wordId {
            snapshot.activePool[i].cooldown = max(0, snapshot.activePool[i].cooldown - 1)
        }
    }

    private static func refill(_ snap: inout LearnSessionSnapshot) {
        while snap.activePool.count < workingPoolSize, !snap.pendingWordIds.isEmpty {
            snap.activePool.append(WordProgress(wordId: snap.pendingWordIds.removeFirst()))
        }
    }

    private static func pickNext(from snap: LearnSessionSnapshot) -> String? {
        guard !snap.activePool.isEmpty else { return nil }
        if snap.activePool.count == 1 { return snap.activePool[0].wordId }
        let nonRepeating = snap.activePool.filter { $0.wordId != snap.lastPresentedWordId }
        let pool = nonRepeating.isEmpty ? snap.activePool : nonRepeating
        let ready = pool.filter { $0.cooldown == 0 }
        let candidates: [WordProgress]
        if !ready.isEmpty {
            candidates = ready
        } else {
            let minCooldown = pool.map(\.cooldown).min() ?? 0
            candidates = pool.filter { $0.cooldown == minCooldown }
        }
        let weights = candidates.map { item -> Int in
            let stageWeight: Int
            switch item.stage {
            case .choice: stageWeight = 1
            case .sentenceHint: stageWeight = 3
            case .bareWord: stageWeight = 8
            }
            // No wrong-word weight bonus: wrong words retest after a
            // normal cooldown instead of hogging the pool.
            return stageWeight
        }
        var roll = Int.random(in: 0..<max(1, weights.reduce(0, +)))
        for (item, weight) in zip(candidates, weights) {
            roll -= weight
            if roll < 0 { return item.wordId }
        }
        return candidates.first?.wordId
    }
}

enum ActiveSessionStore {
    private static var fileURL: URL? {
        guard let dir = FileManager.default.urls(
            for: .applicationSupportDirectory, in: .userDomainMask).first
        else { return nil }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("active_session.json")
    }
    static func save(_ snapshot: LearnSessionSnapshot) {
        guard let url = fileURL, let data = try? JSONEncoder().encode(snapshot)
        else { return }
        try? data.write(to: url, options: .atomic)
    }
    static func load() -> LearnSessionSnapshot? {
        guard let url = fileURL, let data = try? Data(contentsOf: url)
        else { return nil }
        return try? JSONDecoder().decode(LearnSessionSnapshot.self, from: data)
    }
    static func clear() {
        if let url = fileURL { try? FileManager.default.removeItem(at: url) }
    }
}

// MARK: - Word-family union-find

/// Union-find over headwords linked by the fam (词族) data: two words
/// are family iff they share a root. Replaces the old approximations
/// (first fam member as key / fam-set intersection), which missed
/// transitive links (A-B, B-C but A not listing C).
struct WordFamilyUnionFind: Sendable {
    private var parent: [String: String] = [:]

    init(words: [Word]) {
        for word in words {
            let head = word.headword.lowercased()
            if parent[head] == nil { parent[head] = head }
            for item in word.fam {
                guard let name = item.split(separator: " ").first else { continue }
                union(head, name.lowercased())
            }
        }
    }

    private mutating func find(_ x: String) -> String {
        var root = x
        while let next = parent[root], next != root { root = next }
        var node = x
        while let next = parent[node], next != root {
            parent[node] = root
            node = next
        }
        return root
    }

    private mutating func union(_ a: String, _ b: String) {
        if parent[a] == nil { parent[a] = a }
        if parent[b] == nil { parent[b] = b }
        let ra = find(a), rb = find(b)
        if ra != rb { parent[rb] = ra }
    }

    /// Root headword for a word (itself when it has no family links).
    /// Non-mutating walk; depth is tiny after build-time unions.
    func root(forHeadword headword: String) -> String {
        var node = headword.lowercased()
        while let next = parent[node], next != node { node = next }
        return node
    }

    func isFamily(_ a: String, _ b: String) -> Bool {
        root(forHeadword: a) == root(forHeadword: b)
    }
}

// MARK: - Layered distractor generator

struct DistractorEntry: Sendable {
    let id: String
    let headword: String
    let chars: [Character]
    let primaryPOS: String
    let freqBand: Int
    /// Union-find root of this word's family.
    let familyRoot: String
    let briefMeaning: String
    let meaningTokens: Set<String>
}

/// One choice option carrying its OWN part of speech (never the
/// target word's), so option labels cannot lie.
struct ChoiceOption: Sendable, Equatable {
    let meaning: String
    let pos: String
}

struct DistractorIndex: Sendable {
    private let all: [DistractorEntry]
    private let byPOSBand: [String: [DistractorEntry]]
    private let byPOS: [String: [DistractorEntry]]
    private let byFirstChar: [Character: [DistractorEntry]]
    private let byId: [String: DistractorEntry]

    init(words: [Word]) {
        let families = WordFamilyUnionFind(words: words)
        let entries = words.map { word -> DistractorEntry in
            DistractorEntry(
                id: word.id, headword: word.headword.lowercased(),
                chars: Array(word.headword.lowercased()),
                primaryPOS: word.primaryPOS,
                freqBand: Self.frequencyBand(for: word.freq),
                familyRoot: families.root(forHeadword: word.headword),
                briefMeaning: word.primaryZH,
                meaningTokens: Self.meaningTokens(word.primaryZH))
        }
        all = entries
        var posBand: [String: [DistractorEntry]] = [:]
        var pos: [String: [DistractorEntry]] = [:]
        var first: [Character: [DistractorEntry]] = [:]
        for entry in entries {
            posBand["\(entry.primaryPOS)_\(entry.freqBand)", default: []].append(entry)
            pos[entry.primaryPOS, default: []].append(entry)
            if let c = entry.chars.first { first[c, default: []].append(entry) }
        }
        byPOSBand = posBand
        byPOS = pos
        byFirstChar = first
        byId = Dictionary(entries.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
    }

    static func frequencyBand(for freq: Int) -> Int {
        freq >= 500 ? 0 : freq >= 100 ? 1 : 2
    }

    static func meaningTokens(_ meaning: String) -> Set<String> {
        let separators = CharacterSet(charactersIn: "；;，,、。()（）/ ")
        return Set(meaning.components(separatedBy: separators)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { $0.count >= 2 })
    }

    /// Shuffled option meanings: 1 confusable + 2 same-POS/same-band,
    /// excluding family members and near-synonyms (double-answer guard).
    func options(for word: Word, count: Int = 3) -> [ChoiceOption] {
        guard let target = byId[word.id] else {
            return [ChoiceOption(meaning: word.primaryZH, pos: word.primaryPOS)]
        }
        var picked: [DistractorEntry] = []
        var pickedIds: Set<String> = [target.id]
        var pickedMeanings: Set<String> = [target.briefMeaning]

        func valid(_ c: DistractorEntry) -> Bool {
            guard !pickedIds.contains(c.id), !c.briefMeaning.isEmpty,
                  !pickedMeanings.contains(c.briefMeaning) else { return false }
            if c.familyRoot == target.familyRoot { return false }
            return !Self.meaningOverlap(target.meaningTokens, c.meaningTokens)
        }
        func take(_ c: DistractorEntry) {
            picked.append(c)
            pickedIds.insert(c.id)
            pickedMeanings.insert(c.briefMeaning)
        }

        if let first = target.chars.first, let sameStart = byFirstChar[first] {
            let confusables = sameStart.filter { c in
                valid(c) && (1...2).contains(
                    Self.levenshtein(target.chars, c.chars, maxLimit: 2))
            }
            if let chosen = confusables.randomElement() { take(chosen) }
        }
        let pools = [
            byPOSBand["\(target.primaryPOS)_\(target.freqBand)"] ?? [],
            byPOS[target.primaryPOS] ?? [],
            all,
        ]
        for pool in pools where picked.count < count {
            var attempts = 0
            while picked.count < count, attempts < min(pool.count * 2, 80) {
                attempts += 1
                if let c = pool.randomElement(), valid(c) { take(c) }
            }
        }
        let options = picked.map {
            ChoiceOption(meaning: $0.briefMeaning, pos: $0.primaryPOS)
        } + [ChoiceOption(meaning: target.briefMeaning, pos: target.primaryPOS)]
        return options.shuffled()
    }

    private static func meaningOverlap(_ a: Set<String>, _ b: Set<String>) -> Bool {
        if !a.isDisjoint(with: b) { return true }
        for ta in a {
            for tb in b where ta.contains(tb) || tb.contains(ta) { return true }
        }
        return false
    }

    private static func levenshtein(_ a: [Character], _ b: [Character],
                                    maxLimit: Int) -> Int {
        if abs(a.count - b.count) > maxLimit { return maxLimit + 1 }
        if a.isEmpty { return b.count }
        if b.isEmpty { return a.count }
        var prev = Array(0...b.count)
        var curr = Array(repeating: 0, count: b.count + 1)
        for (i, ca) in a.enumerated() {
            curr[0] = i + 1
            var rowMin = curr[0]
            for (j, cb) in b.enumerated() {
                let cost = ca == cb ? 0 : 1
                curr[j + 1] = min(prev[j + 1] + 1, curr[j] + 1, prev[j] + cost)
                rowMin = min(rowMin, curr[j + 1])
            }
            if rowMin > maxLimit { return maxLimit + 1 }
            swap(&prev, &curr)
        }
        return prev[b.count]
    }
}

// MARK: - FSRS scheduling optimizer (exam cap + fuzz + backlog order)

struct DueReviewCard: Sendable {
    let wordId: String
    let dueDate: Date
    let lastReviewDate: Date
    let stability: Double
    let familyKey: String?
}

enum FSRSOptimizer {
    // FSRS-6 forgetting curve (w20 = 0.1542).
    private static let decay = -0.1542
    private static var factor: Double { pow(0.9, -1 / 0.1542) - 1 }

    static func retrievability(elapsedDays: Double, stability: Double) -> Double {
        guard stability > 0 else { return 0 }
        return pow(1 + factor * max(0, elapsedDays) / stability, decay)
    }

    static func balancedIntervalDays(
        rawIntervalDays: Int, now: Date = Date(), examDate: Date?,
        scheduledCountByDay: [Date: Int], calendar: Calendar = .current
    ) -> Int {
        var maxInterval = 365
        if let examDate {
            let daysLeft = calendar.dateComponents(
                [.day], from: calendar.startOfDay(for: now),
                to: calendar.startOfDay(for: examDate)).day ?? 365
            if daysLeft > 1, daysLeft <= 45 {
                maxInterval = max(7, Int(Double(daysLeft) * 0.75))
            }
        }
        let clamped = min(max(1, rawIntervalDays), maxInterval)
        guard clamped >= 3 else { return clamped }
        let delta = max(1, Int((Double(clamped) * 0.05).rounded()))
        let low = max(2, clamped - delta)
        let high = min(maxInterval, clamped + delta)
        guard low <= high else { return clamped }
        let today = calendar.startOfDay(for: now)
        var best = clamped
        var minLoad = Int.max
        for candidate in low...high {
            guard let date = calendar.date(byAdding: .day, value: candidate, to: today)
            else { continue }
            let load = scheduledCountByDay[date, default: 0]
            if load < minLoad
                || (load == minLoad && abs(candidate - clamped) < abs(best - clamped)) {
                minLoad = load
                best = candidate
            }
        }
        return best
    }

    /// Backlog (>2x daily quota): rescue highest-R first. Normal: due
    /// order. Same-family cards are deferred to the tail either way.
    static func buildReviewQueue(
        dueCards: [DueReviewCard], normalDailyQuota: Int, now: Date = Date()
    ) -> [DueReviewCard] {
        let isBacklog = dueCards.count > max(20, normalDailyQuota * 2)
        let sorted: [DueReviewCard]
        if isBacklog {
            sorted = dueCards.sorted { lhs, rhs in
                let rl = retrievability(
                    elapsedDays: now.timeIntervalSince(lhs.lastReviewDate) / 86400,
                    stability: lhs.stability)
                let rr = retrievability(
                    elapsedDays: now.timeIntervalSince(rhs.lastReviewDate) / 86400,
                    stability: rhs.stability)
                return rl > rr
            }
        } else {
            sorted = dueCards.sorted { $0.dueDate < $1.dueDate }
        }
        var primary: [DueReviewCard] = []
        var deferred: [DueReviewCard] = []
        var seen: Set<String> = []
        for card in sorted {
            if let family = card.familyKey, !family.isEmpty {
                if seen.contains(family) {
                    deferred.append(card)
                } else {
                    seen.insert(family)
                    primary.append(card)
                }
            } else {
                primary.append(card)
            }
        }
        return primary + deferred
    }
}
