import Foundation

/// One vocabulary entry from the bundled cet-words.json.
/// Short JSON keys keep the bundled file small; see scripts/build_data.py.
struct Word: Identifiable, Hashable, Codable, Sendable {
    let id: String
    let w: String
    /// 4 = CET-4 word, 6 = CET-6 addition (the CET-6 book contains both).
    let lv: Int
    let uk: String
    let us: String
    /// Senses as [pos, zh, en] triples.
    let senses: [[String]]
    /// Examples as [en, zh] pairs.
    let examples: [[String]]
    let col: [String]
    let fam: [String]
    let tip: String
    let cefr: String
    let cat: String
    let freq: Int
    /// 1 = in the 考研 book / 考研 core book, else absent.
    let ky: Int?
    let kyc: Int?
    /// word-atlas media id, when this word has illustration/audio upstream.
    let media: String?

    enum CodingKeys: String, CodingKey {
        case id, w, lv, uk, us, col, fam, tip, cefr, cat, freq, ky, kyc, media
        case senses = "s"
        case examples = "ex"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        w = try c.decode(String.self, forKey: .w)
        lv = try c.decode(Int.self, forKey: .lv)
        uk = try c.decodeIfPresent(String.self, forKey: .uk) ?? ""
        us = try c.decodeIfPresent(String.self, forKey: .us) ?? ""
        senses = try c.decodeIfPresent([[String]].self, forKey: .senses) ?? []
        examples = try c.decodeIfPresent([[String]].self, forKey: .examples) ?? []
        col = try c.decodeIfPresent([String].self, forKey: .col) ?? []
        fam = try c.decodeIfPresent([String].self, forKey: .fam) ?? []
        tip = try c.decodeIfPresent(String.self, forKey: .tip) ?? ""
        cefr = try c.decodeIfPresent(String.self, forKey: .cefr) ?? ""
        cat = try c.decodeIfPresent(String.self, forKey: .cat) ?? ""
        freq = try c.decodeIfPresent(Int.self, forKey: .freq) ?? 0
        ky = try c.decodeIfPresent(Int.self, forKey: .ky)
        kyc = try c.decodeIfPresent(Int.self, forKey: .kyc)
        media = try c.decodeIfPresent(String.self, forKey: .media)
    }

    /// Memberwise init for unit tests / previews (JSON uses Decodable).
    init(id: String, w: String, lv: Int = 4, uk: String = "", us: String = "",
         senses: [[String]] = [], examples: [[String]] = [],
         col: [String] = [], fam: [String] = [], tip: String = "",
         cefr: String = "", cat: String = "", freq: Int = 0,
         ky: Int? = nil, kyc: Int? = nil, media: String? = nil) {
        self.id = id; self.w = w; self.lv = lv; self.uk = uk; self.us = us
        self.senses = senses; self.examples = examples; self.col = col
        self.fam = fam; self.tip = tip; self.cefr = cefr; self.cat = cat
        self.freq = freq; self.ky = ky; self.kyc = kyc; self.media = media
    }

    var headword: String { w }
    var isCET6Addition: Bool { lv == 6 }
    var primaryPOS: String { senses.first?.first ?? "" }
    var primaryZH: String {
        guard let first = senses.first, first.count > 1 else { return "" }
        return first[1]
    }
    var allZH: String { senses.compactMap { $0.count > 1 ? $0[1] : nil }.joined(separator: "；") }

    /// Exam-frequency tier from the bundled frequency field.
    var freqTier: String? {
        if freq >= 500 { return "高频" }
        if freq >= 100 { return "常用" }
        return nil
    }

    /// All media (illustration, UK/US and example audio) is bundled in
    /// Media/ at build time (scripts/fetch_media.py). No online media.
    private func bundledURL(_ subdir: String, _ ext: String) -> URL? {
        guard let media else { return nil }
        return Bundle.main.url(
            forResource: media, withExtension: ext,
            subdirectory: "Media/\(subdir)")
    }

    var imageURL: URL? { bundledURL("img", "webp") }
    var thumbURL: URL? { imageURL }
    func audioURL(accent: Accent) -> URL? {
        bundledURL(accent.rawValue, "mp3")
    }
    var exampleAudioURL: URL? { bundledURL("ex", "mp3") }
}

enum Book: Int, CaseIterable, Codable, Sendable {
    case cet4Core = 40
    case cet4 = 4
    case cet6 = 6
    case kaoyanCore = 70
    case kaoyan = 7

    var title: String {
        switch self {
        case .cet4Core: return "四级核心"
        case .cet4: return "四级"
        case .cet6: return "六级"
        case .kaoyanCore: return "考研核心"
        case .kaoyan: return "考研"
        }
    }

    var subtitle: String {
        switch self {
        case .cet4Core: return "四级高频核心词，先攻这一本"
        case .cet4: return "四级大纲全部词汇"
        case .cet6: return "含四级词汇，冲六级用"
        case .kaoyanCore: return "考研真题核心词汇"
        case .kaoyan: return "考研大纲完整词汇"
        }
    }

    /// The CET-6 book includes the CET-4 words, as the exam does.
    /// Core = top 2000 CET-4 words by frequency (cutoff freq >= 44).
    func contains(_ word: Word) -> Bool {
        switch self {
        case .cet6: return word.lv == 4 || word.lv == 6
        case .cet4: return word.lv == 4
        case .cet4Core: return word.lv == 4 && word.freq >= 44
        case .kaoyan: return word.ky == 1
        case .kaoyanCore: return word.kyc == 1
        }
    }
}

enum Accent: String, CaseIterable, Codable, Sendable {
    case uk
    case us

    var title: String { self == .uk ? "英音" : "美音" }
    var speechLanguage: String { self == .uk ? "en-GB" : "en-US" }
}

/// FSRS card state for one word.
struct CardState: Codable, Sendable {
    var stability: Double
    var difficulty: Double
    var due: Date
    var lastReview: Date?
    var reps: Int
    var lapses: Int
    var firstSeen: Date

    /// Long-term memory: stability of three weeks or more.
    var isMastered: Bool { stability >= 21 && reps >= 3 }
}

struct DailyLog: Codable, Sendable {
    var newCount: Int = 0
    var reviewCount: Int = 0
    var practiceTotal: Int = 0
    var practiceCorrect: Int = 0

    var activity: Int { newCount + reviewCount + practiceTotal }
}

struct Settings: Codable, Sendable {
    var book: Book = .cet4
    /// False until the user picks a word book on first launch.
    var bookChosen: Bool = false
    var dailyNew: Int = 20
    var accent: Accent = .uk
    /// FSRS target retention, 0.80...0.97.
    var retention: Double = 0.90
    /// Words per study group before the spelling test.
    var groupSize: Int = 10
    /// Learn high-frequency words first.
    var freqFirst: Bool = false
    /// Daily review reminder.
    var reminderOn: Bool = false
    var reminderHour: Int = 20
    var reminderMinute: Int = 0
    /// Exam date as timeIntervalSince1970, 0 = unset.
    var examDate: Double = 0
    /// 听音盲测: blur spelling on review/bare-word gates.
    var blindListen: Bool = false
    /// 冲刺保留率: within 30 days of the exam, retention floor 0.94.
    var sprintRetention: Bool = false

    init() {}

    enum CodingKeys: String, CodingKey {
        case book, bookChosen, dailyNew, accent, retention, groupSize, freqFirst, reminderOn, reminderHour, reminderMinute, examDate, blindListen, sprintRetention
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        book = try c.decodeIfPresent(Book.self, forKey: .book) ?? .cet4
        bookChosen = try c.decodeIfPresent(Bool.self, forKey: .bookChosen) ?? false
        dailyNew = try c.decodeIfPresent(Int.self, forKey: .dailyNew) ?? 20
        accent = try c.decodeIfPresent(Accent.self, forKey: .accent) ?? .uk
        retention = try c.decodeIfPresent(Double.self, forKey: .retention) ?? 0.90
        groupSize = try c.decodeIfPresent(Int.self, forKey: .groupSize) ?? 10
        freqFirst = try c.decodeIfPresent(Bool.self, forKey: .freqFirst) ?? false
        reminderOn = try c.decodeIfPresent(Bool.self, forKey: .reminderOn) ?? false
        reminderHour = try c.decodeIfPresent(Int.self, forKey: .reminderHour) ?? 20
        reminderMinute = try c.decodeIfPresent(Int.self, forKey: .reminderMinute) ?? 0
        examDate = try c.decodeIfPresent(Double.self, forKey: .examDate) ?? 0
        blindListen = try c.decodeIfPresent(Bool.self, forKey: .blindListen) ?? false
        sprintRetention = try c.decodeIfPresent(Bool.self, forKey: .sprintRetention) ?? false
    }
}

struct TeamMember: Codable, Sendable, Identifiable {
    var name: String
    var lastCheckin: String = ""
    var streak: Int = 0
    var id: String { name }
}

struct TeamData: Codable, Sendable {
    var name: String = ""
    var myName: String = ""
    var members: [TeamMember] = []
}

/// One due-review outcome, for the true-retention dashboard.
struct ReviewOutcome: Codable, Sendable {
    var date: Date
    var correct: Bool
}

struct ProgressData: Codable, Sendable {
    var cards: [String: CardState] = [:]
    var daily: [String: DailyLog] = [:]
    var settings: Settings = Settings()
    /// 生词本: word id -> when it was favorited.
    var favorites: [String: Date] = [:]
    /// Personal mnemonic notes by word id.
    var notes: [String: String] = [:]
    /// 错题本: word id -> last wrong date.
    var wrong: [String: Date] = [:]
    /// 标熟/斩词: word id -> when marked known. Excluded from queues.
    var known: [String: Date] = [:]
    var team: TeamData = TeamData()
    /// Recent due-review outcomes (capped, newest last).
    var reviewHistory: [ReviewOutcome] = []
    var updatedAt: Date = Date(timeIntervalSince1970: 0)

    init() {}

    enum CodingKeys: String, CodingKey {
        case cards, daily, settings, favorites, notes, wrong, known, team, reviewHistory, updatedAt
    }

    /// Tolerate progress files written before favorites/notes existed.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        cards = try c.decodeIfPresent([String: CardState].self, forKey: .cards) ?? [:]
        daily = try c.decodeIfPresent([String: DailyLog].self, forKey: .daily) ?? [:]
        settings = try c.decodeIfPresent(Settings.self, forKey: .settings) ?? Settings()
        favorites = try c.decodeIfPresent([String: Date].self, forKey: .favorites) ?? [:]
        notes = try c.decodeIfPresent([String: String].self, forKey: .notes) ?? [:]
        wrong = try c.decodeIfPresent([String: Date].self, forKey: .wrong) ?? [:]
        known = try c.decodeIfPresent([String: Date].self, forKey: .known) ?? [:]
        team = try c.decodeIfPresent(TeamData.self, forKey: .team) ?? TeamData()
        reviewHistory = try c.decodeIfPresent(
            [ReviewOutcome].self, forKey: .reviewHistory) ?? []
        updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt)
            ?? Date(timeIntervalSince1970: 0)
    }
}

/// Words whose illustrations are too grim for the home wallpaper /
/// daily word (tombstone, funeral, death imagery). Filtered out of
/// the daily-word pool in BOTH the app and the widget — keep the
/// widget's copy of this set in sync, or the two daily words diverge.
enum DailyWordBlocklist {
    static let headwords: Set<String> = [
        "orphan", "tomb", "grave", "death", "dead", "funeral",
        "cemetery", "corpse", "kill", "murder", "suicide", "widow",
        "bury", "die", "slaughter", "massacre", "ghost", "devil",
        "hell",
    ]
}
