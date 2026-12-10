import Foundation
import SwiftUI

@MainActor
final class Store: ObservableObject {
    @Published private(set) var words: [Word] = []
    @Published private(set) var loadError: String?
    @Published private(set) var progress = ProgressData()

    private let wordsByID: [String: Word]
    private let wordsByHeadword: [String: Word]

    init() {
        var loaded: [Word] = []
        var error: String?
        if let url = Bundle.main.url(forResource: "cet-words", withExtension: "json") {
            do {
                let data = try Data(contentsOf: url)
                loaded = try JSONDecoder().decode([Word].self, from: data)
            } catch let decodeError {
                error = "词库加载失败：\(decodeError.localizedDescription)"
            }
        } else {
            error = "词库文件缺失"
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

    func word(headword: String) -> Word? {
        wordsByHeadword[headword.lowercased()]
    }

    /// Deterministic word of the day (with illustration when possible).
    func dailyWord(book: Book, now: Date = Date()) -> Word? {
        let pool = bookWords(book).filter { $0.media != nil }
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

    func learnedCount(book: Book) -> Int {
        bookWords(book).reduce(0) { $0 + (progress.cards[$1.id] != nil ? 1 : 0) }
    }

    func masteredCount(book: Book) -> Int {
        bookWords(book).reduce(0) {
            $0 + ((progress.cards[$1.id]?.isMastered ?? false) ? 1 : 0)
        }
    }

    func dueWords(book: Book, now: Date = Date()) -> [Word] {
        bookWords(book)
            .filter { word in
                guard let card = progress.cards[word.id] else { return false }
                return card.due <= now
            }
            .sorted { (progress.cards[$0.id]?.due ?? .distantPast)
                < (progress.cards[$1.id]?.due ?? .distantPast) }
    }

    func newWords(book: Book, limit: Int) -> [Word] {
        guard limit > 0 else { return [] }
        let ordered = settings.freqFirst
            ? bookWords(book).sorted { $0.freq > $1.freq }
            : bookWords(book)
        var result: [Word] = []
        for word in ordered where progress.cards[word.id] == nil {
            result.append(word)
            if result.count >= limit { break }
        }
        return result
    }

    /// Words still untouched in this book, for quota display.
    func remainingNewCount(book: Book) -> Int {
        bookWords(book).reduce(0) { $0 + (progress.cards[$1.id] == nil ? 1 : 0) }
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

    func grade(word: Word, grade: Grade, now: Date = Date()) {
        let existing = progress.cards[word.id]
        progress.cards[word.id] = FSRS.review(
            card: existing, grade: grade, now: now, retention: settings.retention)
        var log = todayLog(now: now)
        if existing == nil {
            log.newCount += 1
        } else {
            log.reviewCount += 1
        }
        progress.daily[Self.dayKey(now)] = log
        save()
    }

    func recordPractice(correct: Bool, now: Date = Date()) {
        var log = todayLog(now: now)
        log.practiceTotal += 1
        if correct { log.practiceCorrect += 1 }
        progress.daily[Self.dayKey(now)] = log
        save()
    }

    /// Word groups for 随身听 / 快速刷词.
    func words(for source: WordSource) -> [Word] {
        switch source {
        case .today: return todayQueue(book: book)
        case .due: return dueWords(book: book)
        case .favorites: return favoriteWords
        case .learned:
            return bookWords(book).filter { progress.cards[$0.id] != nil }
        }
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
        progress = ProgressData()
        progress.settings = settings
        progress.favorites = favorites
        progress.notes = notes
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

    private static func loadProgress() -> ProgressData {
        guard let data = try? Data(contentsOf: progressURL) else { return ProgressData() }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode(ProgressData.self, from: data)) ?? ProgressData()
    }

    private func save() {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(progress) else { return }
        try? data.write(to: Self.progressURL, options: .atomic)
    }
}
