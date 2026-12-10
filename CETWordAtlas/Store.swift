import Foundation
import SwiftUI

@MainActor
final class Store: ObservableObject {
    @Published private(set) var words: [Word] = []
    @Published private(set) var loadError: String?
    @Published private(set) var progress = ProgressData()

    private let wordsByID: [String: Word]
    private var distractorCache: [Int: DistractorIndex] = [:]
    /// Lazily built once over the full word list (all books).
    private var familyUnionFind: WordFamilyUnionFind?
    private let wordsByHeadword: [String: Word]

    init() {
        var loaded: [Word] = []
        var error: String?
        for name in ["cet-words", "cet6-words", "ky-words"] {
            guard let url = Bundle.main.url(
                forResource: name, withExtension: "json") else {
                error = "词库文件缺失：\(name)"
                continue
            }
            do {
                let data = try Data(contentsOf: url)
                loaded += try JSONDecoder().decode([Word].self, from: data)
            } catch let decodeError {
                error = "词库加载失败：\(decodeError.localizedDescription)"
            }
        }
        words = loaded
        loadError = error
        wordsByID = Dictionary(uniqueKeysWithValues: loaded.map { ($0.id, $0) })
        wordsByHeadword = Dictionary(
            loaded.map { ($0.headword.lowercased(), $0) },
            uniquingKeysWith: { first, _ in first })
        progress = Self.loadProgress()
    }

    // MARK: - Settings

    var settings: Settings { progress.settings }
    var book: Book { progress.settings.book }

    func updateSettings(_ mutate: (inout Settings) -> Void) {
        mutate(&progress.settings)
        save()
    }

    // MARK: - Book slices and stats

    func bookWords(_ book: Book) -> [Word] {
        words.filter { book.contains($0) }
    }

    func word(id: String) -> Word? { wordsByID[id] }

    /// Layered distractor options (confusable + same POS/band).
    func choiceOptions(for word: Word) -> [ChoiceOption] {
        let key = book.rawValue
        if distractorCache[key] == nil {
            distractorCache[key] = DistractorIndex(words: bookWords(book))
        }
        return distractorCache[key]?.options(for: word)
            ?? [ChoiceOption(meaning: word.primaryZH, pos: word.primaryPOS)]
    }

    /// Headword options for cloze review: target + same-POS distractors,
    /// excluding same-family words (union-find root) and duplicates.
    func headwordOptions(for word: Word, count: Int = 3) -> [String] {
        if familyUnionFind == nil {
            familyUnionFind = WordFamilyUnionFind(words: words)
        }
        let root = familyUnionFind?.root(forHeadword: word.headword)
        var picked: [String] = []
        var seen: Set<String> = [word.headword.lowercased()]
        let pool = bookWords(book).filter {
            $0.primaryPOS == word.primaryPOS && !$0.headword.isEmpty
        }
        var attempts = 0
        while picked.count < count, attempts < min(pool.count * 2, 120) {
            attempts += 1
            guard let c = pool.randomElement() else { break }
            let head = c.headword.lowercased()
            guard !seen.contains(head),
                  familyUnionFind?.root(forHeadword: c.headword) != root
            else { continue }
            seen.insert(head)
            picked.append(c.headword)
        }
        return (picked + [word.headword]).shuffled()
    }

    func word(headword: String) -> Word? {
        wordsByHeadword[headword.lowercased()]
    }

    /// Deterministic word of the day (with illustration when possible).
    func dailyWord(book: Book, now: Date = Date()) -> Word? {
        let pool = bookWords(book).filter {
            $0.media != nil
                && !DailyWordBlocklist.headwords.contains($0.headword.lowercased())
        }
        guard !pool.isEmpty else { return bookWords(book).first }
        let day = Calendar.current.ordinality(of: .day, in: .year, for: now) ?? 1
        let year = Calendar.current.component(.year, from: now)
        return pool[(year * 372 + day) % pool.count]
    }

    /// Import a pasted word list into the favorites book.
    /// Returns (matched, total) counts.
    func importCustomWords(_ text: String) -> (matched: Int, total: Int) {
        let tokens = text
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
        var matched = 0
        for token in tokens {
            if let word = word(headword: token) {
                matched += 1
                if progress.favorites[word.id] == nil {
                    progress.favorites[word.id] = Date()
                }
            }
        }
        if matched > 0 { save() }
        return (matched, tokens.count)
    }

    func card(for word: Word) -> CardState? { progress.cards[word.id] }

    func isKnown(_ word: Word) -> Bool { progress.known[word.id] != nil }

    func markKnown(_ word: Word) {
        progress.known[word.id] = Date()
        save()
    }

    func unmarkKnown(_ word: Word) {
        progress.known[word.id] = nil
        save()
    }

    /// Due-review load for the next 7 days (today includes overdue).
    func dueForecast() -> [Int] {
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        return (0..<7).map { offset in
            guard let day = cal.date(byAdding: .day, value: offset, to: today),
                  let next = cal.date(byAdding: .day, value: 1, to: day)
            else { return 0 }
            return bookWords(book).filter { word in
                guard progress.known[word.id] == nil,
                      let card = progress.cards[word.id] else { return false }
                return offset == 0 ? card.due < next
                    : (card.due >= day && card.due < next)
            }.count
        }
    }

    /// Suggested daily new words to finish the book before the exam,
    /// keeping a 20-day pre-exam buffer.
    func suggestedDailyNew() -> Int? {
        guard settings.examDate > 0 else { return nil }
        let days = Calendar.current.dateComponents(
            [.day], from: Calendar.current.startOfDay(for: Date()),
            to: Date(timeIntervalSince1970: settings.examDate)).day ?? 0
        let usable = days - 20
        guard usable > 0 else { return nil }
        let remaining = remainingNewCount(book: book)
        return max(1, Int(ceil(Double(remaining) / Double(usable))))
    }

    func learnedCount(book: Book) -> Int {
        bookWords(book).reduce(0) { $0 + (progress.cards[$1.id] != nil ? 1 : 0) }
    }

    func masteredCount(book: Book) -> Int {
        bookWords(book).reduce(0) {
            $0 + ((progress.cards[$1.id]?.isMastered ?? false) ? 1 : 0)
        }
    }

    func dueWords(book: Book, now: Date = Date()) -> [Word] {
        let due = bookWords(book).filter { word in
            guard progress.known[word.id] == nil,
                  let card = progress.cards[word.id] else { return false }
            return card.due <= now
        }
        // Family key = union-find root (transitive sibling burying).
        if familyUnionFind == nil {
            familyUnionFind = WordFamilyUnionFind(words: words)
        }
        let families = familyUnionFind
        let cards = due.map { word -> DueReviewCard in
            let card = progress.cards[word.id]!
            return DueReviewCard(
                wordId: word.id, dueDate: card.due,
                lastReviewDate: card.lastReview ?? card.firstSeen,
                stability: card.stability,
                familyKey: families?.root(forHeadword: word.headword))
        }
        let ordered = FSRSOptimizer.buildReviewQueue(
            dueCards: cards, normalDailyQuota: max(1, settings.dailyNew), now: now)
        return ordered.compactMap { word(id: $0.wordId) }
    }

    func newWords(book: Book, limit: Int, excluding: Set<String> = []) -> [Word] {
        guard limit > 0 else { return [] }
        let ordered = settings.freqFirst
            ? bookWords(book).sorted { $0.freq > $1.freq }
            : bookWords(book)
        var result: [Word] = []
        for word in ordered where progress.cards[word.id] == nil && progress.known[word.id] == nil && !excluding.contains(word.id) {
            result.append(word)
            if result.count >= limit { break }
        }
        return result
    }

    /// Words still untouched in this book, for quota display.
    func remainingNewCount(book: Book) -> Int {
        bookWords(book).reduce(0) { $0 + (progress.cards[$1.id] == nil && progress.known[$1.id] == nil ? 1 : 0) }
    }

    /// Today's session: due reviews first, then the remaining new-word quota.
    func todayQueue(book: Book, now: Date = Date()) -> [Word] {
        let quota = max(0, settings.dailyNew - todayLog(now: now).newCount)
        return dueWords(book: book, now: now) + newWords(book: book, limit: quota)
    }

    // MARK: - Daily log

    static func dayKey(_ date: Date) -> String {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: date)
    }

    func todayLog(now: Date = Date()) -> DailyLog {
        progress.daily[Self.dayKey(now)] ?? DailyLog()
    }

    func log(for date: Date) -> DailyLog {
        progress.daily[Self.dayKey(date)] ?? DailyLog()
    }

    /// Consecutive days with activity, counting today if already active.
    func streak(now: Date = Date()) -> Int {
        let cal = Calendar.current
        var day = cal.startOfDay(for: now)
        if log(for: day).activity == 0 {
            guard let yesterday = cal.date(byAdding: .day, value: -1, to: day) else { return 0 }
            day = yesterday
            if log(for: day).activity == 0 { return 0 }
        }
        var count = 0
        while log(for: day).activity > 0 {
            count += 1
            guard let prev = cal.date(byAdding: .day, value: -1, to: day) else { break }
            day = prev
        }
        return count
    }

    // MARK: - Mutations

    /// Sprint mode: exam within 30 days -> retention floor 0.94.
    var effectiveRetention: Double {
        guard settings.sprintRetention, settings.examDate > 0 else {
            return settings.retention
        }
        let days = Calendar.current.dateComponents(
            [.day], from: Calendar.current.startOfDay(for: Date()),
            to: Date(timeIntervalSince1970: settings.examDate)).day ?? 999
        return days <= 30 ? max(settings.retention, 0.94) : settings.retention
    }

    func grade(word: Word, grade: Grade, now: Date = Date()) {
        let existing = progress.cards[word.id]
        var card = FSRS.review(
            card: existing, grade: grade, now: now, retention: effectiveRetention)
        if grade != .again {
            // Exam-aware cap + load-balancing fuzz on the day interval.
            let rawDays = Int((card.due.timeIntervalSince(now) / 86400).rounded())
            var load: [Date: Int] = [:]
            let cal = Calendar.current
            for other in bookWords(book) where other.id != word.id {
                guard progress.known[other.id] == nil,
                      let otherCard = progress.cards[other.id] else { continue }
                load[cal.startOfDay(for: otherCard.due), default: 0] += 1
            }
            let balanced = FSRSOptimizer.balancedIntervalDays(
                rawIntervalDays: rawDays, now: now,
                examDate: settings.examDate > 0
                    ? Date(timeIntervalSince1970: settings.examDate) : nil,
                scheduledCountByDay: load)
            card.due = now.addingTimeInterval(Double(balanced) * 86400)
        }
        progress.cards[word.id] = card
        // True retention: only first attempts on due reviews from a
        // previous day; same-day 10-minute steps don't count.
        if let existing, existing.due <= now,
           (existing.lastReview ?? existing.firstSeen)
               < Calendar.current.startOfDay(for: now) {
            progress.reviewHistory.append(
                ReviewOutcome(date: now, correct: grade != .again))
            if progress.reviewHistory.count > 2000 {
                progress.reviewHistory.removeFirst(
                    progress.reviewHistory.count - 2000)
            }
        }
        var log = todayLog(now: now)
        if existing == nil {
            log.newCount += 1
        } else {
            log.reviewCount += 1
        }
        progress.daily[Self.dayKey(now)] = log
        save()
    }

    func recordPractice(correct: Bool, word: Word? = nil, now: Date = Date()) {
        var log = todayLog(now: now)
        log.practiceTotal += 1
        if correct { log.practiceCorrect += 1 }
        progress.daily[Self.dayKey(now)] = log
        if let word {
            if correct {
                progress.wrong[word.id] = nil
            } else {
                progress.wrong[word.id] = now
            }
        }
        save()
    }

    var wrongWords: [Word] {
        progress.wrong
            .sorted { $0.value > $1.value }
            .compactMap { word(id: $0.key) }
    }

    func clearWrong(_ word: Word) {
        progress.wrong[word.id] = nil
        save()
    }

    // MARK: - Team check-in (code exchange, no server)

    func saveTeam(_ team: TeamData) {
        progress.team = team
        save()
    }

    func checkInToday(now: Date = Date()) {
        var team = progress.team
        guard !team.myName.isEmpty else { return }
        let today = Self.dayKey(now)
        if let i = team.members.firstIndex(where: { $0.name == team.myName }) {
            if team.members[i].lastCheckin != today {
                let yesterday = Self.dayKey(
                    Calendar.current.date(byAdding: .day, value: -1, to: now) ?? now)
                team.members[i].streak = team.members[i].lastCheckin == yesterday
                    ? team.members[i].streak + 1 : 1
                team.members[i].lastCheckin = today
            }
        } else {
            team.members.append(TeamMember(
                name: team.myName, lastCheckin: today, streak: 1))
        }
        progress.team = team
        save()
    }

    /// Base64 JSON code teammates paste to sync my check-in status.
    func myCheckinCode() -> String {
        let me = progress.team.members.first { $0.name == progress.team.myName }
        let payload: [String: String] = [
            "team": progress.team.name,
            "name": progress.team.myName,
            "date": me?.lastCheckin ?? "",
            "streak": String(me?.streak ?? 0),
        ]
        let data = (try? JSONSerialization.data(withJSONObject: payload)) ?? Data()
        return data.base64EncodedString()
    }

    func importCheckinCode(_ code: String) -> Bool {
        let trimmed = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let data = Data(base64Encoded: trimmed),
              let obj = try? JSONSerialization.jsonObject(with: data),
              let dict = obj as? [String: String],
              let name = dict["name"], !name.isEmpty else { return false }
        var team = progress.team
        if team.name.isEmpty { team.name = dict["team"] ?? "" }
        let member = TeamMember(
            name: name,
            lastCheckin: dict["date"] ?? "",
            streak: Int(dict["streak"] ?? "0") ?? 0)
        if let i = team.members.firstIndex(where: { $0.name == name }) {
            team.members[i] = member
        } else {
            team.members.append(member)
        }
        progress.team = team
        save()
        return true
    }

    /// Word groups for 随身听 / 快速刷词.
    func words(for source: WordSource) -> [Word] {
        let pool: [Word]
        switch source {
        case .today: pool = todayQueue(book: book)
        case .due: pool = dueWords(book: book)
        case .favorites: pool = favoriteWords
        case .wrong: pool = wrongWords
        case .learned:
            pool = bookWords(book).filter { progress.cards[$0.id] != nil }
        }
        return pool.filter { progress.known[$0.id] == nil }
    }

    /// True retention over the last 30 days: (correct, total).
    func trueRetention(now: Date = Date()) -> (correct: Int, total: Int) {
        let cutoff = now.addingTimeInterval(-30 * 86400)
        let recent = progress.reviewHistory.filter { $0.date >= cutoff }
        return (recent.filter(\.correct).count, recent.count)
    }

    // MARK: - 生词本 + notes

    var favoriteWords: [Word] {
        progress.favorites
            .sorted { $0.value > $1.value }
            .compactMap { word(id: $0.key) }
    }

    func isFavorite(_ word: Word) -> Bool {
        progress.favorites[word.id] != nil
    }

    func toggleFavorite(_ word: Word) {
        if progress.favorites[word.id] != nil {
            progress.favorites[word.id] = nil
        } else {
            progress.favorites[word.id] = Date()
        }
        save()
    }

    func note(for word: Word) -> String? { progress.notes[word.id] }

    func setNote(_ note: String, for word: Word) {
        let trimmed = note.trimmingCharacters(in: .whitespacesAndNewlines)
        progress.notes[word.id] = trimmed.isEmpty ? nil : trimmed
        save()
    }

    func resetProgress() {
        let settings = progress.settings
        let favorites = progress.favorites
        let notes = progress.notes
        let team = progress.team
        progress = ProgressData()
        progress.settings = settings
        progress.favorites = favorites
        progress.notes = notes
        progress.team = team
        ActiveSessionStore.clear()
        save()
    }

    // MARK: - Export / import

    func exportData() -> Data? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try? encoder.encode(progress)
    }

    func importData(_ data: Data) throws {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        progress = try decoder.decode(ProgressData.self, from: data)
        save()
    }

    // MARK: - Persistence

    private static var progressURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("CETWordAtlas", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("progress.json")
    }

    private static func decodeProgress(_ data: Data) -> ProgressData? {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(ProgressData.self, from: data)
    }

    private static func loadProgress() -> ProgressData {
        let local = (try? Data(contentsOf: progressURL))
            .flatMap(decodeProgress)
        // iCloud key-value sync (active when the signing profile carries
        // the iCloud capability; otherwise this is a no-op).
        let cloud = NSUbiquitousKeyValueStore.default
            .data(forKey: "progress")
            .flatMap(decodeProgress)
        switch (local, cloud) {
        case let (local?, cloud?):
            return cloud.updatedAt > local.updatedAt ? cloud : local
        case let (local?, nil): return local
        case let (nil, cloud?): return cloud
        case (nil, nil): return ProgressData()
        }
    }

    private func save() {
        progress.updatedAt = Date()
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(progress) else { return }
        try? data.write(to: Self.progressURL, options: .atomic)
        let store = NSUbiquitousKeyValueStore.default
        store.set(data, forKey: "progress")
        store.synchronize()
    }
}
