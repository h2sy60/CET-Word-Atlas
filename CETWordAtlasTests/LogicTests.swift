import XCTest

// Pure-logic tests: Models/FSRS/Algorithms are compiled directly into
// this bundle, so no host app, no Media assets, no word-list JSON.

private func makeWord(
    _ id: String, _ headword: String, pos: String = "n.",
    zh: String, fam: [String] = [], freq: Int = 100
) -> Word {
    Word(id: id, w: headword, senses: [[pos, zh, ""]], fam: fam, freq: freq)
}

final class LearnSessionEngineTests: XCTestCase {
    func testWorkingPoolIsCappedAtFive() {
        let engine = LearnSessionEngine(
            bookId: 4, wordIds: (0..<20).map { "w\($0)" })
        XCTAssertEqual(engine.snapshot.activePool.count, 5)
        XCTAssertEqual(engine.snapshot.pendingWordIds.count, 15)
        XCTAssertNotNil(engine.snapshot.currentWordId)
    }

    func testFastChoiceSkipsSentenceHint() {
        var engine = LearnSessionEngine(bookId: 4, wordIds: ["a"])
        let outcome = engine.submitAnswer(isCorrect: true, elapsed: 1.0)
        XCTAssertEqual(outcome?.nextStage, .bareWord)
        XCTAssertEqual(outcome?.skippedSentenceHint, true)
        XCTAssertEqual(outcome?.willGraduate, false)
    }

    func testSlowChoiceGoesThroughSentenceHint() {
        var engine = LearnSessionEngine(bookId: 4, wordIds: ["a"])
        let outcome = engine.submitAnswer(isCorrect: true, elapsed: 10)
        XCTAssertEqual(outcome?.nextStage, .sentenceHint)
        XCTAssertEqual(outcome?.skippedSentenceHint, false)
    }

    func testThreeMissesForceGraduateAsAgain() {
        var engine = LearnSessionEngine(bookId: 4, wordIds: ["a"])
        for _ in 0..<2 {
            let outcome = engine.submitAnswer(isCorrect: false, elapsed: 1)
            XCTAssertEqual(outcome?.willGraduate, false)
            XCTAssertEqual(outcome?.nextStage, .choice)
            XCTAssertNil(engine.confirmDetailAndAdvance())
        }
        let outcome = engine.submitAnswer(isCorrect: false, elapsed: 1)
        XCTAssertEqual(outcome?.willGraduate, true)
        XCTAssertEqual(outcome?.ratingRaw, Grade.again.rawValue)
        XCTAssertEqual(outcome?.addToWrongBook, true)
        let event = engine.confirmDetailAndAdvance()
        XCTAssertEqual(event?.rating, .again)
        XCTAssertEqual(event?.addToWrongBook, true)
        XCTAssertTrue(engine.isFinished)
        XCTAssertEqual(engine.snapshot.wrongWordIds, ["a"])
    }

    func testWrongAnswerLocksFullFlow() {
        var engine = LearnSessionEngine(bookId: 4, wordIds: ["a"])
        _ = engine.submitAnswer(isCorrect: false, elapsed: 1)
        _ = engine.confirmDetailAndAdvance()
        // Even a fast correct choice now goes through the hint gate.
        let outcome = engine.submitAnswer(isCorrect: true, elapsed: 0.5)
        XCTAssertEqual(outcome?.nextStage, .sentenceHint)
    }

    func testSynthesizedRatings() {
        XCTAssertEqual(LearnSessionEngine.synthesize(
            wrongCount: 0, skippedHint: true, fastBare: true), .easy)
        XCTAssertEqual(LearnSessionEngine.synthesize(
            wrongCount: 0, skippedHint: false, fastBare: true), .good)
        XCTAssertEqual(LearnSessionEngine.synthesize(
            wrongCount: 1, skippedHint: true, fastBare: true), .hard)
        XCTAssertEqual(LearnSessionEngine.synthesize(
            wrongCount: 2, skippedHint: true, fastBare: true), .again)
    }

    func testSnapshotRoundTripAndRestore() throws {
        var engine = LearnSessionEngine(
            bookId: 4, wordIds: (0..<8).map { "w\($0)" })
        _ = engine.submitAnswer(isCorrect: true, elapsed: 1)
        _ = engine.confirmDetailAndAdvance()
        let data = try JSONEncoder().encode(engine.snapshot)
        let decoded = try JSONDecoder().decode(
            LearnSessionSnapshot.self, from: data)
        let restored = LearnSessionEngine(
            restoring: decoded, currentBookId: 4,
            validWordIds: Set((0..<8).map { "w\($0)" }))
        XCTAssertNotNil(restored)
        XCTAssertEqual(restored?.snapshot.totalWordIds.count, 8)
        // Wrong book or expired session must not restore.
        XCTAssertNil(LearnSessionEngine(
            restoring: decoded, currentBookId: 6,
            validWordIds: Set((0..<8).map { "w\($0)" })))
        var expired = decoded
        expired.lastActiveAt = Date().addingTimeInterval(-49 * 3600)
        XCTAssertNil(LearnSessionEngine(
            restoring: expired, currentBookId: 4,
            validWordIds: Set((0..<8).map { "w\($0)" })))
    }
}

final class FSRSTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_700_000_000)

    func testInitialStabilityAndInterval() {
        let good = FSRS.review(card: nil, grade: .good, now: now, retention: 0.9)
        XCTAssertEqual(good.stability, 2.3065, accuracy: 0.0001)
        // At 90% retention the interval equals stability (rounded).
        XCTAssertEqual(good.due.timeIntervalSince(now), 2 * 86400, accuracy: 1)
        let easy = FSRS.review(card: nil, grade: .easy, now: now, retention: 0.9)
        XCTAssertEqual(easy.stability, 8.2956, accuracy: 0.0001)
        XCTAssertEqual(easy.due.timeIntervalSince(now), 8 * 86400, accuracy: 1)
    }

    func testAgainIsTenMinuteStep() {
        XCTAssertEqual(
            FSRS.previewInterval(card: nil, grade: .again, now: now, retention: 0.9),
            600, accuracy: 0.001)
    }

    func testSuccessfulReviewGrowsStability() {
        let card = CardState(
            stability: 10, difficulty: 5, due: now,
            lastReview: now.addingTimeInterval(-10 * 86400),
            reps: 3, lapses: 0, firstSeen: now.addingTimeInterval(-30 * 86400))
        let next = FSRS.review(card: card, grade: .good, now: now, retention: 0.9)
        XCTAssertGreaterThan(next.stability, 10)
        XCTAssertEqual(next.reps, 4)
        XCTAssertEqual(next.lapses, 0)
        XCTAssertGreaterThan(next.due, now)
    }

    func testLapseShrinksStability() {
        let card = CardState(
            stability: 10, difficulty: 5, due: now,
            lastReview: now.addingTimeInterval(-10 * 86400),
            reps: 3, lapses: 0, firstSeen: now.addingTimeInterval(-30 * 86400))
        let next = FSRS.review(card: card, grade: .again, now: now, retention: 0.9)
        XCTAssertLessThan(next.stability, 10)
        XCTAssertEqual(next.lapses, 1)
        XCTAssertEqual(next.due.timeIntervalSince(now), 600, accuracy: 1)
    }

    func testRetrievabilityAtStabilityIsNinetyPercent() {
        XCTAssertEqual(
            FSRSOptimizer.retrievability(elapsedDays: 10, stability: 10),
            0.9, accuracy: 0.001)
        XCTAssertEqual(
            FSRSOptimizer.retrievability(elapsedDays: 0, stability: 10),
            1.0, accuracy: 0.001)
    }

    func testExamCapLimitsInterval() {
        let exam = now.addingTimeInterval(30 * 86400)
        let days = FSRSOptimizer.balancedIntervalDays(
            rawIntervalDays: 100, now: now, examDate: exam,
            scheduledCountByDay: [:])
        XCTAssertLessThanOrEqual(days, 22)
        XCTAssertGreaterThanOrEqual(days, 7)
    }

    func testReviewQueueDefersSameFamily() {
        let cards = [
            DueReviewCard(wordId: "a", dueDate: now, lastReviewDate: now,
                          stability: 5, familyKey: "root"),
            DueReviewCard(wordId: "b", dueDate: now.addingTimeInterval(60),
                          lastReviewDate: now, stability: 5, familyKey: "root"),
            DueReviewCard(wordId: "c", dueDate: now.addingTimeInterval(120),
                          lastReviewDate: now, stability: 5, familyKey: "other"),
        ]
        let queue = FSRSOptimizer.buildReviewQueue(
            dueCards: cards, normalDailyQuota: 20, now: now)
        XCTAssertEqual(queue.map(\.wordId), ["a", "c", "b"])
    }
}

final class DistractorTests: XCTestCase {
    func testOptionsExcludeFamilyAndSynonymsAndDedupe() {
        let target = makeWord("1", "apple", zh: "苹果", fam: ["apples (n.)"])
        let words = [
            target,
            makeWord("2", "apples", zh: "多个苹果"),
            makeWord("3", "fruit", zh: "苹果；水果"),
            makeWord("4", "banana", zh: "香蕉"),
            makeWord("5", "orange", zh: "橙子"),
            makeWord("6", "grape", zh: "葡萄"),
            makeWord("7", "table", zh: "桌子"),
            makeWord("8", "apply", pos: "v.", zh: "申请"),
        ]
        let index = DistractorIndex(words: words)
        for _ in 0..<20 {
            let options = index.options(for: target)
            let meanings = options.map(\.meaning)
            XCTAssertEqual(options.count, 4)
            XCTAssertEqual(Set(meanings).count, meanings.count)
            XCTAssertTrue(meanings.contains("苹果"))
            XCTAssertFalse(meanings.contains("多个苹果"))
            XCTAssertFalse(meanings.contains("苹果；水果"))
        }
    }

    func testUnionFindIsTransitive() {
        let words = [
            makeWord("1", "act", pos: "v.", zh: "行动", fam: ["action (n.)"]),
            makeWord("2", "action", zh: "行动", fam: ["active (adj.)"]),
            makeWord("3", "active", pos: "adj.", zh: "积极的"),
            makeWord("4", "banana", zh: "香蕉"),
        ]
        let families = WordFamilyUnionFind(words: words)
        XCTAssertTrue(families.isFamily("act", "active"))
        XCTAssertFalse(families.isFamily("act", "banana"))
        XCTAssertEqual(families.root(forHeadword: "banana"), "banana")
    }

    func testDailyWordBlocklist() {
        XCTAssertTrue(DailyWordBlocklist.headwords.contains("orphan"))
        XCTAssertFalse(DailyWordBlocklist.headwords.contains("apple"))
    }
}
