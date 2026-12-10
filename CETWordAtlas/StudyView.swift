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
        case groupDone    // group summary （小结）
        case spellingChoice // ask: spell all / wrong only / skip
    }

    private enum Peek { case none, examples, family }

    @State private var queue: [Word] = []
    @State private var index = 0
    @State private var stage: Stage = .front
    @State private var peek: Peek = .none
    @State private var options: [ChoiceOption] = []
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
    @State private var engine: LearnSessionEngine?
    @State private var optionsWordId: String?
    // Cloze review state (sentence with headword blanked + word options).
    @State private var clozeSentence: String?
    @State private var clozeZH: String = ""
    @State private var clozeOptions: [String] = []
    @State private var clozePicked: String?
    @State private var lastElapsed: TimeInterval = 999
    @State private var skippedHintIds: Set<String> = []
    /// Frozen snapshot for the detail page: the fading-out detail view
    /// must never re-render with the next word (answer leak).
    @State private var detailWord: Word?
    @State private var progressHighWater: Double = 0
    @State private var sessionWrongIds: Set<String> = []
    @State private var expandedSummaryId: String?
    @State private var summaryExpandAll = false
    @State private var summaryShowPhonetic = true
    @Environment(\.scenePhase) private var scenePhase

    // Group spelling test state
    @State private var groupWords: [Word] = []
    @State private var spellingQueue: [Word] = []
    @State private var spellingIndex = 0
    @State private var spellingInput = ""
    @State private var spellingResult: Bool?
    @State private var spellingWrong: [Word] = []
    @State private var spellingSecondPass = false
    @State private var spellingHint = false
    @FocusState private var spellingFocused: Bool

    var body: some View {
        NavigationStack {
            ZStack {
                blurredWallpaper
                    .ignoresSafeArea()
                Group {
                if stage == .spelling {
                    spellingView
                } else if stage == .spellingChoice {
                    spellingChoiceView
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
                        .background(Circle().fill(.white.opacity(0.65)))
                        .glassEffect(.regular, in: Circle())
                        .contentShape(Circle())
                        .shadow(color: .black.opacity(0.15), radius: 4, y: 1)
                }
                .buttonStyle(.plain)
                .padding(.leading, 16)
            }
            .zIndex(1)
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
                ActiveSessionStore.clear()
                restart()
            }
            .animation(nil, value: stage)
            .animation(nil, value: currentWord?.id)
            .onChange(of: gateProgress) { _, value in
                progressHighWater = max(progressHighWater, value)
            }
            .onChange(of: currentWord?.id) { _, _ in blindRevealed = false }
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
        if mode == .learn, let engine {
            guard let id = engine.snapshot.currentWordId else { return nil }
            return store.word(id: id)
        }
        return index < queue.count ? queue[index] : nil
    }

    private var sessionFinished: Bool {
        mode == .learn ? (engine?.isFinished ?? true) : index >= queue.count
    }

    /// Beyond today's quota: pull the next group of new words.
    private func extraStudy() {
        mode = .learn
        freshLearn(words: store.newWords(
            book: store.book, limit: max(1, store.settings.groupSize)))
    }

    private func freshLearn(words: [Word]) {
        queue = []
        finishedCount = 0
        resetSessionState()
        engine = words.isEmpty ? nil
            : LearnSessionEngine(bookId: store.book.rawValue, wordIds: words.map(\.id))
        syncFromEngine()
        saveSession()
    }

    private func syncFromEngine() {
        guard let engine else {
            targetIds = []
            completedIds = []
            return
        }
        targetIds = engine.snapshot.totalWordIds
        completedIds = Set(engine.snapshot.completedWordIds)
        wrongCount = Dictionary(
            engine.snapshot.activePool.map { ($0.wordId, $0.wrongCount) },
            uniquingKeysWith: { a, _ in a })
        finishedCount = engine.completedCount
    }

    private func abandonLearn() {
        let excluded = Set(engine?.unfinishedIds ?? [])
        ActiveSessionStore.clear()
        let quota = max(0, store.settings.dailyNew - store.todayLog().newCount)
        freshLearn(words: store.newWords(
            book: store.book, limit: quota, excluding: excluded))
    }

    private func restart() {
        // Learn sessions survive exit / cross-day (48h); review queues
        // are always rebuilt from FSRS due words.
        if mode == .learn, restoreSession() { return }
        if mode == .learn {
            let quota = max(0, store.settings.dailyNew
                - store.todayLog().newCount)
            freshLearn(words: store.newWords(book: store.book, limit: quota))
            return
        }
        engine = nil
        switch mode {
        case .today:
            queue = store.todayQueue(book: store.book)
        case .learn:
            queue = []
        case .review:
            queue = store.dueWords(book: store.book)
        }
        finishedCount = 0
        resetSessionState()
        targetIds = Array(Set(queue.map(\.id)))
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
        optionsWordId = nil
        clozeSentence = nil
        clozeOptions = []
        clozePicked = nil
        skippedHintIds = []
        blindRevealed = false
        detailWord = nil
        progressHighWater = 0
        sessionWrongIds = []
        expandedSummaryId = nil
    }

    /// Enter detail with a frozen word snapshot, no transition.
    private func showDetail(_ word: Word) {
        detailWord = word
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) { stage = .detail }
    }

    /// 斩词: mark known, drop from queue/target, never review again.
    private func markKnownCurrent(_ word: Word) {
        store.markKnown(word)
        options = []
        pickedOption = nil
        optionsWordId = nil
        if mode == .learn, engine != nil {
            _ = engine?.markCurrentAsMastered()
            syncFromEngine()
            if engine?.isFinished == true, !summaryWords.isEmpty {
                stage = .spellingChoice
                engine?.setGroupState(ids: summaryWords.map(\.id), awaiting: true)
            } else {
                stage = .front
            }
            saveSession()
            return
        }
        targetIds.removeAll { $0 == word.id }
        completedIds.remove(word.id)
        learnStage[word.id] = nil
        groupWords.removeAll { $0.id == word.id }
        queue = queue.enumerated()
            .filter { $0.offset < index || $0.element.id != word.id }
            .map(\.element)
        stage = .front
    }

    /// Bar moves per gate passed; the label counts words only.
    private var gateProgress: Double {
        if mode == .learn, let engine { return engine.visualProgress }
        guard !targetIds.isEmpty else { return 0 }
        let gates = completedIds.count * 3 + learnStage.values.reduce(0, +)
        return min(1, Double(gates) / Double(targetIds.count * 3))
    }

    // MARK: - Session persistence (active_session.json via engine)

    private func saveSession() {
        guard mode == .learn else { return }
        guard let engine else { ActiveSessionStore.clear(); return }
        if engine.isFinished, !engine.snapshot.awaitingGroupReview {
            ActiveSessionStore.clear()
        } else {
            ActiveSessionStore.save(engine.snapshot)
        }
    }

    private func restoreSession() -> Bool {
        guard let saved = ActiveSessionStore.load() else { return false }
        // Filter known / already-graded / invalid ids; completed ids stay
        // so the word counter keeps its denominator.
        let completed = Set(saved.completedWordIds)
        let valid = Set(store.bookWords(store.book).filter { word in
            !store.isKnown(word)
                && (completed.contains(word.id) || store.card(for: word) == nil)
        }.map(\.id))
        guard let restored = LearnSessionEngine(
            restoring: saved, currentBookId: store.book.rawValue,
            validWordIds: valid)
        else { ActiveSessionStore.clear(); return false }
        resetSessionState()
        queue = []
        engine = restored
        groupWords = restored.snapshot.groupWordIds
            .compactMap { store.word(id: $0) }
            .filter { !store.isKnown($0) }
        syncFromEngine()
        sessionWrongIds = Set(restored.snapshot.wrongWordIds)
        progressHighWater = gateProgress
        stage = restored.snapshot.awaitingGroupReview && !groupWords.isEmpty
            ? .spellingChoice : .front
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

    /// Current gate for the 3-dot micro progress (new words only).
    private var currentGate: Int? {
        guard let word = currentWord, store.card(for: word) == nil else { return nil }
        if mode == .learn { return engine?.currentProgress?.stage.rawValue }
        return learnStage[word.id] ?? 0
    }

    private func sessionView(word: Word) -> some View {
        ScrollView {
            VStack(spacing: 16) {
                HStack {
                    HStack(spacing: 0) {
                        Text("\(completedIds.count)")
                            .contentTransition(.numericText())
                            .animation(.snappy, value: completedIds.count)
                        Text(" / \(targetIds.count) 词")
                    }
                    .font(.subheadline.weight(.semibold))
                    if let gate = currentGate {
                        HStack(spacing: 5) {
                            ForEach(0..<3, id: \.self) { i in
                                Circle()
                                    .fill(i <= gate ? Color.orange
                                        : Color.primary.opacity(0.18))
                                    .frame(width: 8, height: 8)
                            }
                        }
                        .padding(.leading, 8)
                    }
                    Spacer()
                    Button("标熟") { markKnownCurrent(word) }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.orange)
                    if mode == .learn {
                        Button("放弃本组") { abandonLearn() }
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }
                    Text(store.card(for: word) == nil ? "新词" : "复习")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                .padding(.leading, 44)
                ProgressView(
                    value: max(progressHighWater, gateProgress), total: 1)

                switch stage {
                case .front:
                    frontCard(word: word)
                        .id("front-\(word.id)-\(currentGate ?? -1)")
                case .detail:
                    // Frozen snapshot word: never the dynamic next word.
                    let frozen = detailWord ?? word
                    WordDetailView(word: frozen)
                        .padding(18)
                        .glassCard()
                        .id("detail-\(frozen.id)")
                    nextWrongButtons(word: frozen)
                case .spelling, .groupDone, .spellingChoice: EmptyView()
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 20)
            .padding(.bottom, 36)
        }
        // Fresh scroll position per word+stage (no inherited offset
        // pressing the detail card under the progress bar).
        .id("session-\(word.id)-\(stage == .detail ? "d" : "f")")
    }

    // MARK: - Stage 1: self-rate

    @ViewBuilder
    private func frontCard(word: Word) -> some View {
        if store.card(for: word) != nil {
            // Stable per word across launches (String.hashValue is
            // seeded per process, so it would flip question types).
            // Review mix: choose-meaning / self-rate / listen-choose /
            // cloze, evenly by id hash.
            switch word.id.unicodeScalars.reduce(0, { $0 + Int($1.value) }) % 4 {
            case 0: learnFront(word: word)
            case 1: reviewFront(word: word)
            case 2: listenChoiceFront(word: word)
            default:
                if clozeSentence(for: word) != nil {
                    clozeFront(word: word)
                } else {
                    learnFront(word: word)
                }
            }
        } else if mode == .learn, let progress = engine?.currentProgress {
            if progress.stage == .choice {
                learnFront(word: word)
            } else {
                hintFront(word: word, stage: progress.stage.rawValue)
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
            if grade == .again { sessionWrongIds.insert(word.id) }
            showDetail(word)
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
                knowButton("认识", color: .teal, correct: true, word: word)
                knowButton("不认识", color: .red, correct: false, word: word)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onAppear {
            questionShownAt = Date()
            pausedTotal = 0
            pausedAt = nil
            speech.play(word: word, accent: store.settings.accent)
        }
    }

    private func knowButton(
        _ title: String, color: Color, correct: Bool, word: Word
    ) -> some View {
        Button {
            lastCorrect = correct
            if !correct { sessionWrongIds.insert(word.id) }
            lastElapsed = elapsedNow()
            lastAnswerFast = lastElapsed <= 2.5
            submitLearnOutcome()
            showDetail(word)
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

    private func elapsedNow() -> TimeInterval {
        guard let shown = questionShownAt else { return 999 }
        return Date().timeIntervalSince(shown) - pausedTotal
    }

    private func submitLearnOutcome() {
        guard mode == .learn else { return }
        _ = engine?.submitAnswer(isCorrect: lastCorrect, elapsed: lastElapsed)
    }

    private func learnFront(word: Word) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(word.headword)
                    .font(.system(size: 48, weight: .bold))
                    .minimumScaleFactor(0.6)
                    .lineLimit(1)
                    .blur(radius: store.settings.blindListen
                        && store.card(for: word) != nil && !blindRevealed ? 14 : 0)
                    .onTapGesture { blindRevealed = true }
                FreqBadge(word: word)
            }
            PronunciationRow(word: word)
            Text("先回想词义再选择，想不起来「看答案」")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Spacer(minLength: 24)
            optionsList(word: word)
            bottomAction(word: word)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .task(id: word.id) {
            // Bound to word id: 标熟/放弃 switching the word without an
            // onAppear cycle still regenerates options.
            if optionsWordId != word.id {
                makeOptions(word: word)
                optionsWordId = word.id
                questionShownAt = Date()
                pausedTotal = 0
                pausedAt = nil
            }
        }
        .onAppear {
            speech.play(word: word, accent: store.settings.accent)
        }
    }

    /// Shared meaning-option cards (choice / listen-choice review).
    private func optionsList(word: Word) -> some View {
            VStack(spacing: 10) {
                ForEach(options, id: \.meaning) { option in
                    Button {
                        pickOption(option, word: word)
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            // Each option's OWN pos; shown only when all
                            // options have one, so labels never lie or
                            // appear inconsistently.
                            if options.allSatisfy({ !$0.pos.isEmpty }) {
                                Text(option.pos)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Text(option.meaning)
                                .font(.title3)
                                .foregroundStyle(.primary)
                                .multilineTextAlignment(.leading)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(16)
                        .background(
                            RoundedRectangle(cornerRadius: 16)
                                .fill(optionBackground(option.meaning, word: word)))
                        .contentShape(RoundedRectangle(cornerRadius: 16))
                    }
                    .buttonStyle(.plain)
                    .disabled(pickedOption != nil)
                }
            }
    }

    /// Listen-choose review: audio first, spelling hidden until answered.
    private func listenChoiceFront(word: Word) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(word.headword)
                .font(.system(size: 48, weight: .bold))
                .minimumScaleFactor(0.6)
                .lineLimit(1)
                .blur(radius: pickedOption == nil && !blindRevealed ? 14 : 0)
                .onTapGesture { blindRevealed = true }
            Button {
                speech.play(word: word, accent: store.settings.accent)
            } label: {
                Label("听发音选义（点按重播）", systemImage: "speaker.wave.3.fill")
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(Capsule().fill(.white.opacity(0.55)))
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            Spacer(minLength: 24)
            optionsList(word: word)
            bottomAction(word: word)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .task(id: word.id) {
            if optionsWordId != word.id {
                makeOptions(word: word)
                optionsWordId = word.id
                questionShownAt = Date()
                pausedTotal = 0
                pausedAt = nil
            }
        }
        .onAppear {
            speech.play(word: word, accent: store.settings.accent)
        }
    }

    /// Cloze review: example sentence with the headword blanked,
    /// choose the missing word. Same grading as other review types.
    private func clozeFront(word: Word) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("例句填空")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
            Text(clozeSentence ?? "")
                .font(.title3)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
                .background(RoundedRectangle(cornerRadius: 16)
                    .fill(.white.opacity(0.5)))
            if !clozeZH.isEmpty {
                Text(clozeZH)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 24)
            VStack(spacing: 10) {
                ForEach(clozeOptions, id: \.self) { option in
                    Button {
                        pickCloze(option, word: word)
                    } label: {
                        Text(option)
                            .font(.title3.weight(.semibold))
                            .foregroundStyle(.primary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(16)
                            .background(RoundedRectangle(cornerRadius: 16)
                                .fill(clozeBackground(option, word: word)))
                            .contentShape(RoundedRectangle(cornerRadius: 16))
                    }
                    .buttonStyle(.plain)
                    .disabled(clozePicked != nil)
                }
            }
            clozeBottomAction(word: word)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .task(id: word.id) {
            if optionsWordId != word.id {
                let cloze = clozeSentence(for: word)
                clozeSentence = cloze?.text
                clozeZH = cloze?.zh ?? ""
                clozeOptions = store.headwordOptions(for: word)
                clozePicked = nil
                optionsWordId = word.id
                questionShownAt = Date()
                pausedTotal = 0
                pausedAt = nil
            }
        }
    }

    private func clozeBackground(_ option: String, word: Word) -> Color {
        guard let clozePicked else { return .white.opacity(0.55) }
        if option == word.headword { return .green.opacity(0.45) }
        if option == clozePicked { return .red.opacity(0.35) }
        return .white.opacity(0.35)
    }

    private func clozeBottomAction(word: Word) -> some View {
        VStack(spacing: 6) {
            Button {
                if clozePicked == nil {
                    lastCorrect = false
                    sessionWrongIds.insert(word.id)
                    pendingGrade = .again
                    store.recordPractice(correct: false, word: word)
                }
                showDetail(word)
            } label: {
                Text(clozePicked == nil ? "看答案" : "继续")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.primary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
            }
            .buttonStyle(.plain)
            Capsule()
                .fill(clozePicked == nil ? Color.red : Color.teal)
                .frame(width: 28, height: 5)
        }
        .padding(.top, 8)
    }

    private func pickCloze(_ option: String, word: Word) {
        guard clozePicked == nil else { return }
        clozePicked = option
        let correct = option == word.headword
        if !correct { sessionWrongIds.insert(word.id) }
        lastCorrect = correct
        pendingGrade = correct ? .good : .again
        lastElapsed = elapsedNow()
        lastAnswerFast = lastElapsed <= 2.5
        store.recordPractice(correct: correct, word: word)
        if correct { correctFeedback += 1 } else { wrongFeedback += 1 }
        if correct {
            let pickedID = word.id
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(450))
                if currentWord?.id == pickedID, stage == .front {
                    showDetail(word)
                }
            }
        }
    }

    /// Example sentence with the headword blanked (same rule as 练习).
    private func clozeSentence(for word: Word) -> (text: String, zh: String)? {
        let pattern = "\\b" + NSRegularExpression.escapedPattern(
            for: word.headword) + "\\b"
        guard let regex = try? NSRegularExpression(
            pattern: pattern, options: [.caseInsensitive]) else { return nil }
        let examples = word.examples
            .filter { !($0.first ?? "").isEmpty }
            .sorted { ($0.first?.count ?? 0) > ($1.first?.count ?? 0) }
        for example in examples {
            let sentence = example[0]
            let range = NSRange(sentence.startIndex..., in: sentence)
            if regex.firstMatch(in: sentence, range: range) != nil {
                return (regex.stringByReplacingMatches(
                    in: sentence, range: range, withTemplate: "＿＿＿＿"),
                    example.count > 1 ? example[1] : "")
            }
        }
        return nil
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
                    sessionWrongIds.insert(word.id)
                    pendingGrade = .again
                    lastElapsed = elapsedNow()
                    submitLearnOutcome()
                }
                showDetail(word)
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
        options = store.choiceOptions(for: word)
        pickedOption = nil
    }

    private func pickOption(_ option: ChoiceOption, word: Word) {
        guard pickedOption == nil else { return }
        pickedOption = option.meaning
        let correct = option.meaning == word.primaryZH
        if !correct { sessionWrongIds.insert(word.id) }
        // New words: drives the three-gate advance/reset. Reviews:
        // drives the FSRS grade applied from the detail page.
        lastCorrect = correct
        pendingGrade = correct ? .good : .again
        // Fast = answered within 2.5s of presentation, excluding
        // time spent backgrounded.
        lastElapsed = elapsedNow()
        lastAnswerFast = lastElapsed <= 2.5
        submitLearnOutcome()
        store.recordPractice(correct: correct, word: word)
        if correct { correctFeedback += 1 } else { wrongFeedback += 1 }
        if correct {
            let pickedID = word.id
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(450))
                if currentWord?.id == pickedID, stage == .front {
                    showDetail(word)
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
            let grade = LearnSessionEngine.synthesize(
                wrongCount: wrongCount[word.id] ?? 0,
                skippedHint: skippedHintIds.contains(word.id),
                fastBare: lastAnswerFast)
            if grade == .again {
                store.recordPractice(correct: false, word: word)
            }
            completeLearnWord(word, grade: grade)
            return
        }
        if !lastCorrect {
            sessionWrongIds.insert(word.id)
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
            skippedHintIds.insert(word.id)
        } else {
            learnStage[word.id] = current + 1
        }
        lastAnswerFast = false
        optionsWordId = nil
        // Re-test after 2-3 other words, not immediately (working
        // memory) and not only at the very end.
        queue.insert(word, at: min(index + 4, queue.count))
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            index += 1
            stage = .front
        }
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
        let queueDone = mode == .learn
            ? (engine?.isFinished ?? true) : index + 1 >= queue.count
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            peek = .none
            options = []
            pickedOption = nil
            optionsWordId = nil
            clozeSentence = nil
            clozeOptions = []
            clozePicked = nil
            detailWord = nil
            if mode != .learn { index += 1 }
            if (groupFull || queueDone), !summaryWords.isEmpty {
                stage = .spellingChoice
                engine?.setGroupState(ids: summaryWords.map(\.id), awaiting: true)
            } else {
                stage = .front
            }
        }
        saveSession()
    }

    /// Learn-mode detail confirmation through the engine; FSRS is
    /// written exactly once, at graduation, with the synthesized grade.
    private func confirmLearn(reject: Bool) {
        guard engine != nil else { return }
        let event: GraduatedEvent?
        if reject {
            if engine?.snapshot.pendingOutcome == nil {
                _ = engine?.submitAnswer(isCorrect: false, elapsed: lastElapsed)
                event = engine?.confirmDetailAndAdvance()
            } else {
                event = engine?.rejectLastAsForgot()
            }
        } else {
            event = engine?.confirmDetailAndAdvance()
        }
        options = []
        pickedOption = nil
        optionsWordId = nil
        questionShownAt = nil
        if let event, let word = store.word(id: event.wordId) {
            store.grade(word: word, grade: event.rating)
            if event.addToWrongBook {
                store.recordPractice(correct: false, word: word)
            }
            if !groupWords.contains(where: { $0.id == word.id }) {
                groupWords.append(word)
            }
        }
        syncFromEngine()
        sessionWrongIds.formUnion(engine?.snapshot.wrongWordIds ?? [])
        moveAfterCompletion()
    }

    private func nextWrongButtons(word: Word) -> some View {
        HStack(spacing: 0) {
            Button {
                if mode == .learn {
                    confirmLearn(reject: false)
                } else if store.card(for: word) == nil {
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
                if mode == .learn {
                    lastCorrect = false
                    confirmLearn(reject: true)
                } else if store.card(for: word) == nil {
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
        if grade == .again { sessionWrongIds.insert(word.id) }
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

    /// Single source for the group summary: title, list rows and the
    /// spelling count all read this array (completed minus mastered).
    private var summaryWords: [Word] {
        var seen: Set<String> = []
        return groupWords.filter { word in
            !store.isKnown(word) && seen.insert(word.id).inserted
        }
    }

    private var summaryRemaining: Int {
        max(0, targetIds.count - completedIds.count)
    }

    /// 不背单词-style group summary over the blurred wallpaper:
    /// eye expands/collapses every row, abc toggles phonetics.
    private var groupDoneView: some View {
        VStack(spacing: 0) {
            ZStack {
                Text("小结")
                    .font(.title3.bold())
                HStack(spacing: 18) {
                    Spacer()
                    Button {
                        summaryShowPhonetic.toggle()
                    } label: {
                        Text("abc")
                            .font(.headline)
                            .underline(summaryShowPhonetic)
                            .foregroundStyle(.primary)
                            .padding(6)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    Button {
                        summaryExpandAll.toggle()
                    } label: {
                        Image(systemName: summaryExpandAll
                            ? "eye.fill" : "eye.slash")
                            .foregroundStyle(.primary)
                            .padding(6)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 12)
            .padding(.bottom, 10)
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(summaryWords) { word in
                        summaryRow(word)
                    }
                }
            }
            VStack(spacing: 10) {
                Text(mode == .review
                    ? "已复习 \(summaryWords.count) 词，还剩 \(summaryRemaining) 词"
                    : "已学 \(summaryWords.count) 词，还剩 \(summaryRemaining) 词")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                VStack(spacing: 6) {
                    Button {
                        groupWords = []
                        expandedSummaryId = nil
                        summaryExpandAll = false
                        engine?.setGroupState(ids: [], awaiting: false)
                        stage = .front
                        saveSession()
                    } label: {
                        Text(sessionFinished ? "完成" : "继续")
                            .font(.title3.weight(.semibold))
                            .foregroundStyle(.primary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    Capsule().fill(Color.teal).frame(width: 28, height: 5)
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 12)
            .padding(.bottom, 24)
            .background(.white.opacity(0.35))
        }
    }

    @ViewBuilder
    private func summaryRow(_ word: Word) -> some View {
        let expanded = summaryExpandAll || expandedSummaryId == word.id
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                if sessionWrongIds.contains(word.id)
                    || (engine?.snapshot.wrongWordIds.contains(word.id) ?? false) {
                    Circle().fill(.orange).frame(width: 8, height: 8)
                }
                Text(word.headword)
                    .font(.title2.weight(.semibold))
                if expanded, summaryShowPhonetic, !word.uk.isEmpty {
                    Text(word.uk.split(separator: ";").first.map(String.init) ?? word.uk)
                        .font(.body)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if !expanded {
                    Text(mode == .review ? "复习完成" : "学习完成")
                        .font(.body)
                        .foregroundStyle(.teal)
                }
            }
            if expanded {
                ForEach(Array(word.senses.enumerated()), id: \.offset) { _, sense in
                    if sense.count > 1 {
                        Text(sense[0].isEmpty ? sense[1] : "\(sense[0]) \(sense[1])")
                            .font(.body)
                            .foregroundStyle(.secondary)
                    }
                }
                HStack {
                    Button {
                        speech.play(word: word, accent: store.settings.accent)
                    } label: {
                        Image(systemName: "speaker.wave.2.fill")
                            .foregroundStyle(.teal)
                            .padding(4)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    Spacer()
                    Button {
                        store.toggleFavorite(word)
                    } label: {
                        Image(systemName: store.isFavorite(word)
                            ? "star.fill" : "star")
                            .font(.title3)
                            .foregroundStyle(.orange)
                            .padding(4)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(.vertical, 14)
        .padding(.horizontal, 20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(expanded ? Color.white.opacity(0.38) : Color.clear)
        .contentShape(Rectangle())
        .onTapGesture {
            if summaryExpandAll {
                summaryExpandAll = false
                expandedSummaryId = nil
            } else {
                expandedSummaryId = expanded ? nil : word.id
            }
        }
    }

    // MARK: - Group spelling test

    private var summaryWrongWords: [Word] {
        summaryWords.filter {
            sessionWrongIds.contains($0.id)
                || (engine?.snapshot.wrongWordIds.contains($0.id) ?? false)
        }
    }

    /// 不背单词 flow: group done -> ask spelling -> summary.
    private var spellingChoiceView: some View {
        VStack(spacing: 18) {
            HStack {
                Spacer()
                Button { stage = .groupDone } label: {
                    Image(systemName: "arrow.right")
                        .font(.headline)
                        .foregroundStyle(.primary)
                        .padding(14)
                        .background(Circle().fill(.white.opacity(0.7)))
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
            }
            Spacer()
            Image(systemName: "checkmark.seal.fill")
                .font(.system(size: 72))
                .foregroundStyle(.yellow)
            Text("本组单词辨识完成")
                .font(.title.bold())
            Text("继续拼写，加强记忆")
                .foregroundStyle(.secondary)
            HStack(spacing: 16) {
                spellingChoiceButton(
                    title: "拼全部", count: summaryWords.count) {
                    startSpelling(words: summaryWords)
                }
                spellingChoiceButton(
                    title: "拼错词", count: summaryWrongWords.count) {
                    startSpelling(words: summaryWrongWords)
                }
                .disabled(summaryWrongWords.isEmpty)
                .opacity(summaryWrongWords.isEmpty ? 0.45 : 1)
            }
            Spacer()
            Text("点右上角箭头跳过拼写，进入小结")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(24)
    }

    private func spellingChoiceButton(
        title: String, count: Int, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Text(title)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.orange)
                Text("\(count) 词")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 18)
            .background(Capsule().fill(.white.opacity(0.65)))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    private func startSpelling(words: [Word]) {
        spellingQueue = words.shuffled()
        saveSession()
        spellingIndex = 0
        spellingInput = ""
        spellingResult = nil
        spellingWrong = []
        spellingSecondPass = false
        stage = .spelling
    }

    /// 不背单词-style spelling: big teal input, meaning below,
    /// dots progress, skip / hint / submit round buttons.
    private var spellingView: some View {
        VStack(spacing: 0) {
            if spellingIndex < spellingQueue.count {
                let word = spellingQueue[spellingIndex]
                HStack(spacing: 14) {
                    Text("\(spellingIndex)/\(spellingQueue.count)")
                        .font(.headline)
                        .foregroundStyle(.secondary)
                    HStack(spacing: 5) {
                        ForEach(0..<spellingQueue.count, id: \.self) { i in
                            Circle()
                                .fill(i <= spellingIndex
                                    ? Color.secondary : Color.secondary.opacity(0.3))
                                .frame(width: i == spellingIndex ? 9 : 6,
                                       height: i == spellingIndex ? 9 : 6)
                        }
                    }
                    Spacer()
                    Button { store.toggleFavorite(word) } label: {
                        Image(systemName: store.isFavorite(word)
                            ? "star.fill" : "star")
                            .foregroundStyle(.orange)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 20)
                .padding(.top, 56)
                Spacer()
                ZStack {
                    TextField("", text: $spellingInput)
                        .focused($spellingFocused)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.done)
                        .onSubmit { submitSpelling(word) }
                        .opacity(0.01)
                        .frame(height: 60)
                    HStack(spacing: 2) {
                        if spellingInput.isEmpty {
                            Rectangle().fill(.orange)
                                .frame(width: 3, height: 52)
                        } else {
                            spellingLetters(word)
                            Rectangle().fill(.orange)
                                .frame(width: 3, height: 52)
                        }
                    }
                    .allowsHitTesting(false)
                }
                .contentShape(Rectangle())
                .onTapGesture { spellingFocused = true }
                if spellingResult == false {
                    Text(word.headword)
                        .font(.system(size: 44, weight: .semibold))
                        .foregroundStyle(.teal)
                        .padding(.top, 10)
                } else {
                    Text(word.primaryZH)
                        .font(.title3)
                        .padding(.top, 18)
                }
                Spacer()
                HStack {
                    spellingRoundButton("xmark") { skipSpelling(word) }
                    Spacer()
                    if spellingHint {
                        Text(word.uk.isEmpty ? word.headword.prefix(1) + "…" : word.uk)
                            .font(.headline)
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 22)
                            .padding(.vertical, 14)
                            .background(Capsule().fill(.white.opacity(0.65)))
                    } else {
                        spellingRoundButton("lightbulb") {
                            spellingHint = true
                            speech.play(word: word, accent: store.settings.accent)
                        }
                    }
                    Spacer()
                    spellingRoundButton(
                        spellingResult == nil ? "arrow.right" : "checkmark") {
                        submitSpelling(word)
                    }
                }
                .padding(.horizontal, 24)
                .padding(.bottom, 16)
            }
        }
        .onAppear {
            spellingFocused = true
            if spellingIndex < spellingQueue.count {
                speech.play(word: spellingQueue[spellingIndex],
                            accent: store.settings.accent)
            }
        }
        .onChange(of: spellingIndex) { _, newIndex in
            // Play the word before spelling it.
            if newIndex < spellingQueue.count {
                speech.play(word: spellingQueue[newIndex],
                            accent: store.settings.accent)
            }
        }
    }

    /// Typed letters: teal when right, amber when wrong (after check).
    private func spellingLetters(_ word: Word) -> some View {
        let typed = Array(spellingInput.lowercased())
        let target = Array(word.headword.lowercased())
        return HStack(spacing: 0) {
            ForEach(Array(typed.enumerated()), id: \.offset) { i, ch in
                Text(String(ch))
                    .font(.system(size: 52, weight: .semibold))
                    .foregroundStyle(spellingResult == false
                        && (i >= target.count || target[i] != ch)
                        ? .orange : .teal)
            }
        }
    }

    private func spellingRoundButton(
        _ icon: String, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.headline)
                .foregroundStyle(.primary)
                .padding(18)
                .background(Circle().fill(.white.opacity(0.65)))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
    }

    private func submitSpelling(_ word: Word) {
        if spellingResult != nil {
            advanceSpelling()
        } else if !spellingInput
            .trimmingCharacters(in: .whitespaces).isEmpty {
            checkSpelling(word)
            if spellingResult == true {
                advanceSpelling()
            }
        }
    }

    private func skipSpelling(_ word: Word) {
        if spellingResult == nil {
            store.recordPractice(correct: false, word: word)
            if !spellingSecondPass { spellingWrong.append(word) }
        }
        advanceSpelling()
    }

    private func checkSpelling(_ word: Word) {
        let answer = spellingInput
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        let correct = answer == word.headword.lowercased()
        spellingResult = correct
        // Play the word on both correct and wrong answers.
        speech.play(word: word, accent: store.settings.accent)
        store.recordPractice(correct: correct, word: word)
        if !correct, !spellingSecondPass {
            spellingWrong.append(word)
        }
    }

    private func advanceSpelling() {
        spellingInput = ""
        spellingResult = nil
        spellingHint = false
        spellingIndex += 1
        if spellingIndex >= spellingQueue.count {
            if !spellingSecondPass, !spellingWrong.isEmpty {
                spellingQueue = spellingWrong
                spellingWrong = []
                spellingIndex = 0
                spellingSecondPass = true
            } else {
                // Spelling done -> group summary.
                stage = .groupDone
                saveSession()
            }
        }
    }
}
