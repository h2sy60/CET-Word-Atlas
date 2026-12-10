import Foundation

enum Grade: Int, CaseIterable, Sendable {
    case again = 1
    case hard = 2
    case good = 3
    case easy = 4

    var title: String {
        switch self {
        case .again: return "忘记"
        case .hard: return "困难"
        case .good: return "记得"
        case .easy: return "简单"
        }
    }
}

/// Local implementation of the FSRS-5 scheduling algorithm with the
/// published default weights (the same model ts-fsrs implements in the
/// reference project). Learning/relearning steps are simplified to a
/// single 10-minute step for "again"; day intervals follow FSRS.
enum FSRS {
    /// FSRS-5 default parameters w[0...18].
    private static let w: [Double] = [
        0.40255, 1.18385, 3.173, 15.69105, 7.1949, 0.5345, 1.4604, 0.0046,
        1.54575, 0.1192, 1.01925, 1.9395, 0.11, 0.29605, 2.2698, 0.2315,
        2.9898, 0.51655, 0.6621,
    ]
    private static let decay = -0.5
    private static let factor = 19.0 / 81.0

    private static func clampDifficulty(_ d: Double) -> Double {
        min(10, max(1, d))
    }

    private static func initialStability(_ grade: Grade) -> Double {
        max(0.1, w[grade.rawValue - 1])
    }

    private static func initialDifficulty(_ grade: Grade) -> Double {
        clampDifficulty(w[4] - exp(w[5] * Double(grade.rawValue - 1)) + 1)
    }

    private static func retrievability(elapsedDays: Double, stability: Double) -> Double {
        pow(1 + factor * elapsedDays / stability, decay)
    }

    /// Days until retrievability falls to the target retention.
    private static func intervalDays(stability: Double, retention: Double) -> Double {
        let days = stability / factor * (pow(retention, 1 / decay) - 1)
        return min(3650, max(1, days.rounded()))
    }

    private static func nextDifficulty(_ d: Double, grade: Grade) -> Double {
        let delta = -w[6] * Double(grade.rawValue - 3)
        let damped = d + delta * (10 - d) / 9
        let reverted = w[7] * initialDifficulty(.easy) + (1 - w[7]) * damped
        return clampDifficulty(reverted)
    }

    private static func nextStability(
        _ card: CardState, grade: Grade, elapsedDays: Double, difficulty: Double
    ) -> Double {
        let s = card.stability
        if elapsedDays < 1 {
            // Same-day (short-term) stability update.
            let updated = s * exp(w[17] * (Double(grade.rawValue) - 3 + w[18]))
            return grade == .again ? max(0.1, min(updated, s)) : max(0.1, updated)
        }
        let r = retrievability(elapsedDays: elapsedDays, stability: s)
        if grade == .again {
            let forgotten = w[11] * pow(difficulty, -w[12])
                * (pow(s + 1, w[13]) - 1) * exp(w[14] * (1 - r))
            return max(0.1, min(forgotten, s))
        }
        let hardPenalty = grade == .hard ? w[15] : 1
        let easyBonus = grade == .easy ? w[16] : 1
        let growth = exp(w[8]) * (11 - difficulty) * pow(s, -w[9])
            * (exp(w[10] * (1 - r)) - 1) * hardPenalty * easyBonus
        return max(0.1, s * (growth + 1))
    }

    /// Interval in seconds a grade would produce, for button labels.
    static func previewInterval(
        card: CardState?, grade: Grade, now: Date, retention: Double
    ) -> TimeInterval {
        if grade == .again { return 10 * 60 }
        let stability: Double
        if let card {
            let elapsed = max(0, now.timeIntervalSince(card.lastReview ?? card.firstSeen) / 86400)
            let d = nextDifficulty(card.difficulty, grade: grade)
            stability = nextStability(card, grade: grade, elapsedDays: elapsed, difficulty: d)
        } else {
            stability = initialStability(grade)
        }
        return intervalDays(stability: stability, retention: retention) * 86400
    }

    static func review(
        card: CardState?, grade: Grade, now: Date, retention: Double
    ) -> CardState {
        let interval = previewInterval(card: card, grade: grade, now: now, retention: retention)
        if let card {
            let elapsed = max(0, now.timeIntervalSince(card.lastReview ?? card.firstSeen) / 86400)
            let d = nextDifficulty(card.difficulty, grade: grade)
            let s = nextStability(card, grade: grade, elapsedDays: elapsed, difficulty: d)
            return CardState(
                stability: s,
                difficulty: d,
                due: now.addingTimeInterval(interval),
                lastReview: now,
                reps: card.reps + 1,
                lapses: card.lapses + (grade == .again ? 1 : 0),
                firstSeen: card.firstSeen
            )
        }
        return CardState(
            stability: initialStability(grade),
            difficulty: initialDifficulty(grade),
            due: now.addingTimeInterval(interval),
            lastReview: now,
            reps: 1,
            lapses: grade == .again ? 1 : 0,
            firstSeen: now
        )
    }

    static func formatInterval(_ seconds: TimeInterval) -> String {
        let minutes = Int((seconds / 60).rounded())
        if minutes < 60 { return "\(max(1, minutes))分钟" }
        let hours = Int((seconds / 3600).rounded())
        if hours < 24 { return "\(hours)小时" }
        let days = Int((seconds / 86400).rounded())
        if days < 31 { return "\(days)天" }
        let months = Int((Double(days) / 30).rounded())
        if months < 12 { return "\(months)个月" }
        return String(format: "%.1f年", Double(days) / 365)
    }
}
