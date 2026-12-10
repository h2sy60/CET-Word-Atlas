import SwiftUI

enum StudyMode {
    case today   // due reviews, then today's new words (学习 tab)
    case learn   // new words only (home Learn button)
    case review  // due reviews only (home Review button)
}

/// Immersive study session, modeled on 不背单词's flow: a new word
/// passes three interleaved gates (choose meaning -> example hint ->
/// bare word), a miss resets it; reviews mix self-rating and
/// choose-meaning. Groups end with a spelling test.
struct StudyView: View {
    @EnvironmentObject private var store: Store
    @EnvironmentObject private var speech: SpeechService
    @Binding var mode: StudyMode
    @Environment(\.dismiss) private var dismiss

    private enum Stage {
        case front        // self-rate 认识 / 模糊 / 不认识
        case detail       // full entry + FSRS grade
        case spelling     // group spelling test
        case groupDone    // group finished: optional spelling
    }

    private enum Peek { case none, examples, family }

    @State private var queue: [Word] = []
    @State private var index = 0
    @State private var stage: Stage = .front
    @State private var peek: Peek = .none
    @State private var options: [String] = []
    @State private var pickedOption: String?
    @State private var finishedCount = 0
    @State private var requeued: [String: Int] = [:]
    @State private var started = false
    @State private var pendingGrade: Grade = .good
    @State private var learnStage: [String: Int] = [:]
    @State private var lastCorrect = true
    @State private var hintShownFor: String?
    // Dynamic gates + session persistence (expert-reviewed scheme)
    @State private var targetIds: [String] = []
    @State private var completedIds: Set<String> = []
    @State private var wrongCount: [String: Int] = [:]
    @State private var lockedFullFlow: Set<String> = []
    @State private var questionShownAt: Date?
    @State private var pausedAt: Date?
    @State private var pausedTotal: TimeInterval = 0
    @State private var lastAnswerFast = false
    @State private var detailLocked = false
    @State private var correctFeedback = 0
    @State private var wrongFeedback = 0
    @State private var blindRevealed = false
    @Environment(\.scenePhase) private var scenePhase

    // Group spelling test state
    @State private var groupWords: [Word] = []
    @State private var spellingQueue: [Word] = []
    @State private var spellingIndex = 0
    @State private var spellingInput = ""
    @State private var spellingResult: Bool?
    @State private var spellingWrong: [Word] = []
    @State private var spellingSecondPass = false

    var body: some View {
        NavigationStack {
            ZStack {
                blurredWallpaper
                    .ignoresSafeArea()
                Group {
                if stage == .spelling {
                    spellingView
                } else if stage == .groupDone {
                    groupDoneView
                } else if let word = currentWord {
                    sessionView(word: word)
                } else {
                    emptyView
                }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay(alignment: .topLeading) {
                Button { dismiss() } label: {
                    Image(systemName: "xmark")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(.primary)
                        .padding(10)
                        .glassEffect(.regular, in: Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .padding(.leading, 16)
            }
            .navigationTitle("")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.hidden, for: .navigationBar)
            .toolbarBackground(.hidden, for: .tabBar)
            .onAppear {
                if !started {
                    restart()
                    started = true
                }
            }
            .onChange(of: store.book) { _, _ in
                Self.clearSessionFile()
                restart()
            }
            .sensoryFeedback(.impact(weight: .light), trigger: correctFeedback)
            .sensoryFeedback(.error, trigger: wrongFeedback)
            .onChange(of: index) { _, _ in blindRevealed = false }
            .onChange(of: stage) { _, newStage in
                // Anti-misclick cooldown when entering detail on a miss.
                if newStage == .detail, !lastCorrect || pendingGrade == .again {
                    detailLocked = true
                    Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(500))
                        detailLocked = false
                    }
                }
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active {
                    if let pausedAt { pausedTotal += Date().timeIntervalSince(pausedAt) }
                    pausedAt = nil
                } else if pausedAt == nil {
                    pausedAt = Date()
                }
            }
        }
    }

    /// Background = blurred home wallpaper (daily illustration),
    /// like 不背单词, not a fixed gradient.
    @ViewBuilder
    private var blurredWallpaper: some View {
        if let daily = store.dailyWord(book: store.book),
           let url = daily.imageURL {
            // GeometryReader pins the background to the screen size;
            // a bare scaledToFill image would drive the ZStack wider
            // than the screen and push content off-edge.
            GeometryReader { geo in
                AsyncImage(url: url) { phase in
                    if let image = phase.image {
                        image.resizable().scaledToFill()
                    } else {
                        AppBackground()
                    }
                }
                .frame(width: geo.size.width, height: geo.size.height)
                .clipped()
            }
            .scaleEffect(1.25)
            .blur(radius: 55)
            .saturation(1.15)
            .overlay(Color.white.opacity(0.18))
            .ignoresSafeArea()
        } else {
            AppBackground()
        }
    }

    private var currentWord: Word? {
        index < queue.count ? queue[index] : nil
    }

    /// Beyond today's quota: pull the next group of new words.
    private func extraStudy() {
        queue = store.newWords(
            book: store.book, limit: max(1, store.settings.groupSize))
        finishedCount = 0
        resetSessionState()
        targetIds = queue.map(\.id)
        saveSession()
    }

    private func restart() {
        // Learn sessions survive exit / cross-day (48h); review queues
        // are always rebuilt from FSRS due words.
        if mode == .learn, restoreSession() { return }
        switch mode {
        case .today:
            queue = store.todayQueue(book: store.book)
        case .learn:
            let quota = max(0, store.settings.dailyNew
                - store.todayLog().newCount)
            queue = store.newWords(book: store.book, limit: quota)
        case .review:
            queue = store.dueWords(book: store.book)
        }
        finishedCount = 0
        resetSessionState()
        targetIds = Array(Set(queue.map(\.id)))
        if mode == .learn { saveSession() }
    }

    private func resetSessionState() {
        index = 0
        stage = .front
        peek = .none
        options = []
        pickedOption = nil
        lastCorrect = true
        learnStage = [:]
        hintShownFor = nil
        requeued = [:]
        groupWords = []
        completedIds = []
        wrongCount = [:]
        lockedFullFlow = []
        questionShownAt = nil
        pausedAt = nil
        pausedTotal = 0
        lastAnswerFast = false
    }

    /// 斩词: mark known, drop from queue/target, never review again.
    private func markKnownCurrent(_ word: Word) {
        store.markKnown(word)
        targetIds.removeAll { $0 == word.id }
        completedIds.remove(word.id)
        learnStage[word.id] = nil
        groupWords.removeAll { $0.id == word.id }
        var kept: [Word] = []
        for (i, w) in queue.enumerated() where i < index || w.id != word.id {
            kept.append(w)
        }
        queue = kept
        options = []
        pickedOption = nil
        stage = .front
        saveSession()
    }

    /// Bar moves per gate passed; the label counts words only.
    private var gateProgress: Double {
        guard !targetIds.isEmpty else { return 0 }
        let gates = completedIds.count * 3 + learnStage.values.reduce(0, +)
        return min(1, Double(gates) / Double(targetIds.count * 3))
    }

    // MARK: - Session persistence (active_session.json)

    private struct SavedSession: Codable {
        var schemaVersion = 1
        var bookId: Int
        var createdAt: Date
        var lastActiveAt: Date
        var targetWordIds: [String]
        var queueWordIds: [String]
        var stageByWordId: [String: Int]
        var completedWordIds: [String]
        var wrongCountByWordId: [String: Int]
        var lockedFullFlowWordIds: [String]
        var groupWordIds: [String]
    }

    private static var sessionURL: URL? {
        FileManager.default.urls(
            for: .applicationSupportDirectory, in: .userDomainMask
        ).first?.appendingPathComponent("active_session.json")
    }

    private static func clearSessionFile() {
        if let url = sessionURL { try? FileManager.default.removeItem(at: url) }
    }

    private func saveSession() {
        guard mode == .learn, let url = Self.sessionURL else { return }
        let remaining = index < queue.count ? Array(queue[index...]) : []
        if remaining.isEmpty || completedIds.count >= targetIds.count {
            Self.clearSessionFile()
            return
        }
        let saved = SavedSession(
            bookId: store.book.rawValue, createdAt: Date(),
            lastActiveAt: Date(), targetWordIds: targetIds,
            queueWordIds: remaining.map(\.id), stageByWordId: learnStage,
            completedWordIds: Array(completedIds),
            wrongCountByWordId: wrongCount,
            lockedFullFlowWordIds: Array(lockedFullFlow),
            groupWordIds: groupWords.map(\.id))
        if let data = try? JSONEncoder().encode(saved) {
            try? FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(),
                withIntermediateDirectories: true)
            try? data.write(to: url, options: .atomic)
        }
    }

    private func restoreSession() -> Bool {
        guard let url = Self.sessionURL,
              let data = try? Data(contentsOf: url),
              let saved = try? JSONDecoder().decode(SavedSession.self, from: data)
        else { return false }
        guard saved.bookId == store.book.rawValue,
              Date().timeIntervalSince(saved.lastActiveAt) < 48 * 3600
        else { Self.clearSessionFile(); return false }
        let words = saved.queueWordIds.compactMap { store.word(id: $0) }
            .filter { store.card(for: $0) == nil }
        guard !words.isEmpty else { Self.clearSessionFile(); return false }
        resetSessionState()
        queue = words
        targetIds = saved.targetWordIds
        completedIds = Set(saved.completedWordIds)
        learnStage = saved.stageByWordId
        wrongCount = saved.wrongCountByWordId
        lockedFullFlow = Set(saved.lockedFullFlowWordIds)
        groupWords = saved.groupWordIds.compactMap { store.word(id: $0) }
        finishedCount = completedIds.count
        return true
    }

    private var emptyView: some View {
        VStack(spacing: 18) {
            Image(systemName: finishedCount > 0 ? "checkmark.seal.fill" : "moon.stars.fill")
                .font(.system(size: 56))
                .foregroundStyle(.teal)
            Text(finishedCount > 0 ? "本轮完成，共 \(finishedCount) 张卡" : "今天没有待学内容")
                .font(.title3.bold())
            Text("到期复习和今日新词都处理完了。\n可以去练习，或在「我的」里调高每日新词数。")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
            ReportShareButton()
            Button("继续学 \(store.settings.groupSize) 个新词") { extraStudy() }
                .buttonStyle(.glassProminent)
            Button("重新检查队列") { restart() }
                .buttonStyle(.glass)
        }
        .padding(28)
        .glassCard()
        .padding(20)
    }

    private func sessionView(word: Word) -> some View {
        ScrollView {
            VStack(spacing: 16) {
                HStack {
                    Text("\(completedIds.count) / \(targetIds.count) 词")
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                    Button("标熟") { markKnownCurrent(word) }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.orange)
                    if mode == .learn {
                        Button("放弃本组") {
                            Self.clearSessionFile()
                            restart()
                        }
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }
                    Text(store.card(for: word) == nil ? "新词" : "复习")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                .padding(.leading, 44)
                ProgressView(value: gateProgress, total: 1)

                switch stage {
                case .front: frontCard(word: word)
                case .detail:
                    WordDetailView(word: word)
                        .padding(18)
                        .glassCard()
                    nextWrongButtons(word: word)
                case .spelling, .groupDone: EmptyView()
                }
            }
            .padding(20)
        }
    }

    // MARK: - Stage 1: self-rate

    @ViewBuilder
    private func frontCard(word: Word) -> some View {
        if store.card(for: word) != nil {
            // Stable per word across launches (String.hashValue is
            // seeded per process, so it would flip question types).
            if word.id.unicodeScalars.reduce(0, { $0 + Int($1.value) }) % 2 == 0 {
                learnFront(word: word)
            } else {
                reviewFront(word: word)
            }
        } else if (learnStage[word.id] ?? 0) == 0 {
            learnFront(word: word)
        } else {
            hintFront(word: word, stage: learnStage[word.id] ?? 1)
        }
    }

    /// Review front, modeled on 不背单词: word only, bottom self-rate.
    private func reviewFront(word: Word) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(word.headword)
                .font(.system(size: 48, weight: .bold))
                .minimumScaleFactor(0.6)
                .lineLimit(1)
                .blur(radius: store.settings.blindListen && !blindRevealed ? 14 : 0)
                .onTapGesture { blindRevealed = true }
            PronunciationRow(word: word)
            RoundedRectangle(cornerRadius: 8)
                .fill(.white.opacity(0.45))
                .frame(width: 220, height: 26)
            RoundedRectangle(cornerRadius: 8)
                .fill(.white.opacity(0.45))
                .frame(width: 150, height: 26)
            Spacer(minLength: 40)
            Text("瞬间想起词义，选「认识」\n思考后想起词义，选「模糊」")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity)
                .multilineTextAlignment(.center)
            HStack(spacing: 0) {
                reviewRateButton("认识", color: .teal, grade: .good, word: word)
                reviewRateButton("模糊", color: .orange, grade: .hard, word: word)
                reviewRateButton("忘记了", color: .red, grade: .again, word: word)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onAppear {
            speech.play(word: word, accent: store.settings.accent)
        }
    }

    private func reviewRateButton(
        _ title: String, color: Color, grade: Grade, word: Word
    ) -> some View {
        Button {
            pendingGrade = grade
            stage = .detail
        } label: {
            VStack(spacing: 6) {
                Text(title)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.primary)
                Capsule().fill(color).frame(width: 28, height: 5)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// Stage 2: example hint. Stage 3: bare word, last gate.
    private func hintFront(word: Word, stage: Int) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(word.headword)
                .font(.system(size: 48, weight: .bold))
                .minimumScaleFactor(0.6)
                .lineLimit(1)
                .blur(radius: store.settings.blindListen && stage >= 2 && !blindRevealed ? 14 : 0)
                .onTapGesture { blindRevealed = true }
            PronunciationRow(word: word)
            RoundedRectangle(cornerRadius: 8)
                .fill(.white.opacity(0.45))
                .frame(width: 220, height: 26)
            RoundedRectangle(cornerRadius: 8)
                .fill(.white.opacity(0.45))
                .frame(width: 150, height: 26)
            if stage == 1, hintShownFor != word.id {
                Button {
                    hintShownFor = word.id
                    speech.playExample(word: word, accent: store.settings.accent)
                } label: {
                    VStack(spacing: 6) {
                        Image(systemName: "lightbulb")
                            .font(.title3)
                            .padding(14)
                            .background(Circle().fill(.white.opacity(0.5)))
                        Text("提示一下").font(.subheadline)
                    }
                    .foregroundStyle(.primary)
                    .frame(maxWidth: .infinity)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            if stage == 1, hintShownFor == word.id,
               let ex = word.examples.first, let en = ex.first {
                Text(highlightedExample(en, headword: word.headword))
                    .font(.title3)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(16)
                    .background(RoundedRectangle(cornerRadius: 16)
                        .fill(.white.opacity(0.5)))
            }
            Spacer(minLength: 40)
            if stage >= 2 {
                Text("本词最后一关：请在无提示的情况下回想释义")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                    .multilineTextAlignment(.center)
            }
            HStack(spacing: 0) {
                knowButton("认识", color: .teal, correct: true)
                knowButton("不认识", color: .red, correct: false)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onAppear {
            speech.play(word: word, accent: store.settings.accent)
        }
    }

    private func knowButton(_ title: String, color: Color, correct: Bool) -> some View {
        Button {
            lastCorrect = correct
            stage = .detail
        } label: {
            VStack(spacing: 6) {
                Text(title)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.primary)
                Capsule().fill(color).frame(width: 28, height: 5)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func learnFront(word: Word) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(word.headword)
                    .font(.system(size: 48, weight: .bold))
                    .minimumScaleFactor(0.6)
                    .lineLimit(1)
                FreqBadge(word: word)
            }
            PronunciationRow(word: word)
            Text("先回想词义再选择，想不起来「看答案」")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Spacer(minLength: 24)
            VStack(spacing: 10) {
                ForEach(options, id: \.self) { option in
                    Button {
                        pickOption(option, word: word)
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            if !word.primaryPOS.isEmpty {
                                Text(word.primaryPOS)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Text(option)
                                .font(.title3)
                                .foregroundStyle(.primary)
                                .multilineTextAlignment(.leading)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(16)
                        .background(
                            RoundedRectangle(cornerRadius: 16)
                                .fill(optionBackground(option, word: word)))
                        .contentShape(RoundedRectangle(cornerRadius: 16))
                    }
                    .buttonStyle(.plain)
                    .disabled(pickedOption != nil)
                }
            }
            bottomAction(word: word)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onAppear {
            if options.isEmpty {
                makeOptions(word: word)
                questionShownAt = Date()
                pausedTotal = 0
                pausedAt = nil
            }
            speech.play(word: word, accent: store.settings.accent)
        }
    }

    private func optionBackground(_ option: String, word: Word) -> Color {
        guard let pickedOption else { return .white.opacity(0.55) }
        if option == word.primaryZH { return .green.opacity(0.45) }
        if option == pickedOption { return .red.opacity(0.35) }
        return .white.opacity(0.35)
    }

    private func bottomAction(word: Word) -> some View {
        VStack(spacing: 6) {
            Button {
                // Gate 1 always ends on the detail page; the word then
                // re-enters the queue for gates 2 and 3. No recall step.
                if pickedOption == nil {
                    lastCorrect = false
                    pendingGrade = .again
                }
                stage = .detail
            } label: {
                Text(pickedOption == nil ? "看答案" : "继续")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.primary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
            }
            .buttonStyle(.plain)
            Capsule()
                .fill(pickedOption == nil ? Color.red : Color.teal)
                .frame(width: 28, height: 5)
        }
        .padding(.top, 8)
    }

    // MARK: - Choose-meaning options

    private func makeOptions(word: Word) {
        // Same-POS distractors first, so the 2.5s fast-answer gate
        // cannot be gamed by part-of-speech elimination.
        var distractors: [String] = []
        var seen: Set<String> = [word.primaryZH]
        let pool = store.bookWords(store.book)
        let samePOS = word.primaryPOS.isEmpty ? [] : pool.filter {
            $0.primaryPOS == word.primaryPOS && $0.id != word.id
        }
        for source in [samePOS, pool] {
            var attempts = 0
            while distractors.count < 3, attempts < 80 {
                attempts += 1
                guard let candidate = source.randomElement() else { break }
                if seen.insert(candidate.primaryZH).inserted,
                   !candidate.primaryZH.isEmpty {
                    distractors.append(candidate.primaryZH)
                }
            }
            if distractors.count >= 3 { break }
        }
        options = (distractors + [word.primaryZH]).shuffled()
        pickedOption = nil
    }

    private func pickOption(_ option: String, word: Word) {
        guard pickedOption == nil else { return }
        pickedOption = option
        let correct = option == word.primaryZH
        // New words: drives the three-gate advance/reset. Reviews:
        // drives the FSRS grade applied from the detail page.
        lastCorrect = correct
        pendingGrade = correct ? .good : .again
        // Fast = answered within 2.5s of presentation, excluding
        // time spent backgrounded.
        if let shown = questionShownAt {
            lastAnswerFast = Date().timeIntervalSince(shown) - pausedTotal <= 2.5
        } else {
            lastAnswerFast = false
        }
        store.recordPractice(correct: correct, word: word)
        if correct { correctFeedback += 1 } else { wrongFeedback += 1 }
        if correct {
            let pickedID = word.id
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(450))
                if currentWord?.id == pickedID, stage == .front {
                    stage = .detail
                }
            }
        }
    }

    // MARK: - Grading + grouping

    /// 不背单词 learn logic: choice -> example -> bare word,
    /// interleaved; a miss resets the word to stage 0.
    private func advanceLearn(word: Word) {
        let current = learnStage[word.id] ?? 0
        options = []
        pickedOption = nil
        questionShownAt = nil
        if hintShownFor == word.id { hintShownFor = nil }
        if lastCorrect, current >= 2 {
            learnStage[word.id] = nil
            completeLearnWord(word, grade: .good)
            return
        }
        if !lastCorrect {
            wrongCount[word.id, default: 0] += 1
            lockedFullFlow.insert(word.id)
            if (wrongCount[word.id] ?? 0) >= 3 {
                // Anti-deadlock: release after 3 misses, FSRS Again
                // (resurfaces in 10 min) + 错题本.
                learnStage[word.id] = nil
                store.recordPractice(correct: false, word: word)
                completeLearnWord(word, grade: .again)
                return
            }
            learnStage[word.id] = 0
        } else if current == 0, lastAnswerFast,
                  !lockedFullFlow.contains(word.id) {
            // Fast correct choice: skip the example gate, never the
            // bare-word gate.
            learnStage[word.id] = 2
        } else {
            learnStage[word.id] = current + 1
        }
        lastAnswerFast = false
        // Re-test after 2-3 other words, not immediately (working
        // memory) and not only at the very end.
        queue.insert(word, at: min(index + 4, queue.count))
        withAnimation(.spring(duration: 0.35)) {
            index += 1
            stage = .front
        }
        saveSession()
    }

    private func completeLearnWord(_ word: Word, grade: Grade) {
        store.grade(word: word, grade: grade)
        finishedCount += 1
        completedIds.insert(word.id)
        if !groupWords.contains(where: { $0.id == word.id }) {
            groupWords.append(word)
        }
        moveAfterCompletion()
    }

    private func moveAfterCompletion() {
        let groupFull = groupWords.count >= max(1, store.settings.groupSize)
        let queueDone = index + 1 >= queue.count
        withAnimation(.spring(duration: 0.35)) {
            peek = .none
            options = []
            pickedOption = nil
            index += 1
            if (groupFull || queueDone), !groupWords.isEmpty {
                stage = .groupDone
            } else {
                stage = .front
            }
        }
        saveSession()
    }

    private func nextWrongButtons(word: Word) -> some View {
        HStack(spacing: 0) {
            Button {
                if store.card(for: word) == nil {
                    advanceLearn(word: word)
                } else {
                    apply(grade: pendingGrade, word: word)
                }
            } label: {
                VStack(spacing: 6) {
                    Text("下一词")
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(.primary)
                    Capsule().fill(Color.teal).frame(width: 28, height: 5)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
            }
            .buttonStyle(.plain)
            Button {
                if store.card(for: word) == nil {
                    lastCorrect = false
                    advanceLearn(word: word)
                } else {
                    apply(grade: .again, word: word)
                }
            } label: {
                VStack(spacing: 6) {
                    Text("记错了")
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(.primary)
                    Capsule().fill(Color.red).frame(width: 28, height: 5)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
            }
            .buttonStyle(.plain)
        }
        .disabled(detailLocked)
        .opacity(detailLocked ? 0.45 : 1)
    }

    private func apply(grade: Grade, word: Word) {
        store.grade(word: word, grade: grade)
        finishedCount += 1
        if grade != .again { completedIds.insert(word.id) }
        if !groupWords.contains(where: { $0.id == word.id }) {
            groupWords.append(word)
        }
        if grade == .again, (requeued[word.id] ?? 0) < 2 {
            requeued[word.id] = (requeued[word.id] ?? 0) + 1
            queue.append(word)
        } else if grade == .again {
            completedIds.insert(word.id)
        }
        moveAfterCompletion()
    }

    private var groupDoneView: some View {
        ScrollView {
            VStack(spacing: 14) {
                Text("本组完成 · \(completedIds.count) / \(targetIds.count) 词")
                    .font(.title3.bold())
                VStack(spacing: 0) {
                    ForEach(groupWords) { word in
                        HStack(spacing: 8) {
                            if (wrongCount[word.id] ?? 0) > 0
                                || (requeued[word.id] ?? 0) > 0 {
                                Circle().fill(.orange).frame(width: 8, height: 8)
                            }
                            Button {
                                speech.play(word: word, accent: store.settings.accent)
                            } label: {
                                HStack(spacing: 8) {
                                    Text(word.headword).font(.headline)
                                    Text(word.primaryZH)
                                        .font(.subheadline)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            Spacer()
                            Button {
                                store.toggleFavorite(word)
                            } label: {
                                Image(systemName: store.isFavorite(word)
                                    ? "star.fill" : "star")
                                    .foregroundStyle(.orange)
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.vertical, 8)
                        Divider().opacity(0.4)
                    }
                }
                .padding(.horizontal, 16)
                .glassCard()
                Button("拼写巩固（\(groupWords.count) 词）") { startSpelling() }
                    .buttonStyle(.glassProminent)
                Button(index >= queue.count ? "完成" : "跳过，继续") {
                    groupWords = []
                    stage = .front
                    saveSession()
                }
                .buttonStyle(.glass)
            }
            .padding(20)
        }
    }

    // MARK: - Group spelling test

    private func startSpelling() {
        spellingQueue = groupWords.shuffled()
        groupWords = []
        spellingIndex = 0
        spellingInput = ""
        spellingResult = nil
        spellingWrong = []
        spellingSecondPass = false
        stage = .spelling
    }

    private var spellingView: some View {
        ScrollView {
            VStack(spacing: 16) {
                if spellingIndex < spellingQueue.count {
                    let word = spellingQueue[spellingIndex]
                    Text("组后拼写 \(spellingIndex + 1) / \(spellingQueue.count)"
                        + (spellingSecondPass ? "（错词回炉）" : ""))
                        .font(.subheadline.weight(.semibold))
                    VStack(spacing: 14) {
                        Text(word.primaryZH)
                            .font(.title2.bold())
                            .multilineTextAlignment(.center)
                        if !word.uk.isEmpty {
                            Text(word.uk).foregroundStyle(.secondary)
                        }
                        Button {
                            speech.play(word: word, accent: store.settings.accent)
                        } label: {
                            Label("听发音", systemImage: "speaker.wave.3.fill")
                        }
                        .buttonStyle(.glass)
                        TextField("拼写这个单词", text: $spellingInput)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .multilineTextAlignment(.center)
                            .font(.title3)
                            .padding(12)
                            .glassCard(cornerRadius: 16)
                            .disabled(spellingResult != nil)
                        if let spellingResult {
                            Text(spellingResult
                                ? "拼对了" : "正确拼写：\(word.headword)")
                                .font(.headline)
                                .foregroundStyle(spellingResult ? .green : .red)
                            Button("下一词") { advanceSpelling() }
                                .buttonStyle(.glassProminent)
                        } else {
                            Button("检查") { checkSpelling(word) }
                                .buttonStyle(.glassProminent)
                                .disabled(spellingInput
                                    .trimmingCharacters(in: .whitespaces).isEmpty)
                        }
                    }
                    .padding(20)
                    .frame(maxWidth: .infinity)
                    .glassCard()
                }
            }
            .padding(20)
        }
    }

    private func checkSpelling(_ word: Word) {
        let answer = spellingInput
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        let correct = answer == word.headword.lowercased()
        spellingResult = correct
        store.recordPractice(correct: correct, word: word)
        if !correct, !spellingSecondPass {
            spellingWrong.append(word)
        }
    }

    private func advanceSpelling() {
        spellingInput = ""
        spellingResult = nil
        spellingIndex += 1
        if spellingIndex >= spellingQueue.count {
            if !spellingSecondPass, !spellingWrong.isEmpty {
                spellingQueue = spellingWrong
                spellingWrong = []
                spellingIndex = 0
                spellingSecondPass = true
            } else {
                stage = .front
                saveSession()
            }
        }
    }
}
