import SwiftUI

/// Immersive study session, modeled on 不背单词's flow:
/// self-rate -> choose meaning -> recall from Chinese, in groups with a
/// spelling test after each group. Swipe the front card left/right to
/// peek at examples / word family.
struct StudyView: View {
    @EnvironmentObject private var store: Store
    @EnvironmentObject private var speech: SpeechService

    private enum Stage {
        case front        // self-rate 认识 / 模糊 / 不认识
        case choice       // choose the Chinese meaning
        case recall       // see Chinese, recall English
        case detail       // full entry + FSRS grade
        case spelling     // group spelling test
    }

    private enum Peek { case none, examples, family }

    @State private var queue: [Word] = []
    @State private var index = 0
    @State private var stage: Stage = .front
    @State private var peek: Peek = .none
    @State private var options: [String] = []
    @State private var pickedOption: String?
    @State private var recallRevealed = false
    @State private var finishedCount = 0
    @State private var requeued: [String: Int] = [:]
    @State private var started = false
    @State private var pendingGrade: Grade = .good
    @State private var learnStage: [String: Int] = [:]
    @State private var lastCorrect = true
    @State private var hintShownFor: String?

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
            Group {
                if stage == .spelling {
                    spellingView
                } else if let word = currentWord {
                    sessionView(word: word)
                } else {
                    emptyView
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background { blurredWallpaper }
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
            .onChange(of: store.book) { _, _ in restart() }
        }
    }

    /// Background = blurred home wallpaper (daily illustration),
    /// like 不背单词, not a fixed gradient.
    @ViewBuilder
    private var blurredWallpaper: some View {
        if let daily = store.dailyWord(book: store.book),
           let url = daily.imageURL {
            AsyncImage(url: url) { phase in
                if let image = phase.image {
                    image.resizable().scaledToFill()
                } else {
                    AppBackground()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .scaleEffect(1.25)
            .blur(radius: 55)
            .saturation(1.15)
            .overlay(Color.white.opacity(0.18))
            .ignoresSafeArea()
            .clipped()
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
        index = 0
        stage = .front
        peek = .none
        groupWords = []
    }

    private func restart() {
        queue = store.todayQueue(book: store.book)
        index = 0
        stage = .front
        peek = .none
        finishedCount = 0
        requeued = [:]
        groupWords = []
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
                    Text("\(index + 1) / \(queue.count)")
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                    Text(store.card(for: word) == nil ? "新词" : "复习")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                ProgressView(value: Double(index), total: Double(max(1, queue.count)))

                switch stage {
                case .front: frontCard(word: word)
                case .choice: choiceCard(word: word)
                case .recall: recallCard(word: word)
                case .detail:
                    WordDetailView(word: word)
                        .padding(18)
                        .glassCard()
                    nextWrongButtons(word: word)
                case .spelling: EmptyView()
                }
            }
            .padding(20)
        }
    }

    // MARK: - Stage 1: self-rate

    @ViewBuilder
    private func frontCard(word: Word) -> some View {
        if store.card(for: word) != nil {
            if word.id.hashValue % 2 == 0 {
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
                }
                .buttonStyle(.plain)
            }
            if stage == 1, hintShownFor == word.id,
               let ex = word.examples.first, let en = ex.first {
                Text(en)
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
                    }
                    .buttonStyle(.plain)
                    .disabled(pickedOption != nil)
                }
            }
            bottomAction(word: word)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onAppear {
            if options.isEmpty { makeOptions(word: word) }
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
                if let pickedOption {
                    if pickedOption == word.primaryZH {
                        recallRevealed = false
                        stage = .recall
                    } else {
                        stage = .detail
                    }
                } else {
                    pendingGrade = pickedOption == nil ? .again : .hard
                    stage = .detail
                }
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

    @ViewBuilder
    private func peekPanel(word: Word) -> some View {
        switch peek {
        case .none:
            EmptyView()
        case .examples:
            VStack(alignment: .leading, spacing: 8) {
                Text("例句").font(.headline)
                ForEach(Array(word.examples.prefix(2).enumerated()), id: \.offset) { _, ex in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(ex.first ?? "")
                        if ex.count > 1, !ex[1].isEmpty {
                            Text(ex[1]).font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .glassCard(cornerRadius: 16)
        case .family:
            VStack(alignment: .leading, spacing: 8) {
                Text("搭配 · 词族").font(.headline)
                if word.col.isEmpty && word.fam.isEmpty {
                    Text("暂无").foregroundStyle(.secondary)
                }
                ForEach(word.col.prefix(3), id: \.self) { Text($0).font(.subheadline) }
                ForEach(word.fam.prefix(4), id: \.self) { Text($0).font(.subheadline) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .glassCard(cornerRadius: 16)
        }
    }

    private func rateButton(
        _ title: String, tint: Color, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Text(title)
                .font(.headline)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
        }
        .buttonStyle(.glass)
        .tint(tint)
    }

    // MARK: - Stage 2: choose meaning

    private func makeOptions(word: Word) {
        var distractors: [String] = []
        var seen: Set<String> = [word.primaryZH]
        let pool = store.bookWords(store.book)
        var attempts = 0
        while distractors.count < 3, attempts < 60 {
            attempts += 1
            guard let candidate = pool.randomElement() else { break }
            if seen.insert(candidate.primaryZH).inserted,
               !candidate.primaryZH.isEmpty {
                distractors.append(candidate.primaryZH)
            }
        }
        options = (distractors + [word.primaryZH]).shuffled()
        pickedOption = nil
    }

    private func choiceCard(word: Word) -> some View {
        VStack(spacing: 16) {
            Text(word.headword)
                .font(.system(size: 36, weight: .bold, design: .rounded))
            PronunciationRow(word: word)
            Text("选出它的意思").foregroundStyle(.secondary)
            VStack(spacing: 10) {
                ForEach(options, id: \.self) { option in
                    Button {
                        pickOption(option, word: word)
                    } label: {
                        HStack {
                            Text(option).font(.headline)
                            Spacer()
                            if let pickedOption {
                                if option == word.primaryZH {
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundStyle(.green)
                                } else if option == pickedOption {
                                    Image(systemName: "xmark.circle.fill")
                                        .foregroundStyle(.red)
                                }
                            }
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                    }
                    .buttonStyle(.glass)
                    .disabled(pickedOption != nil)
                }
            }
            if let pickedOption {
                Button(pickedOption == word.primaryZH ? "下一步：想英文" : "看详情") {
                    if pickedOption == word.primaryZH {
                        recallRevealed = false
                        stage = .recall
                    } else {
                        stage = .detail
                    }
                }
                .buttonStyle(.glassProminent)
            }
        }
        .padding(18)
        .glassCard()
    }

    private func pickOption(_ option: String, word: Word) {
        guard pickedOption == nil else { return }
        pickedOption = option
        store.recordPractice(correct: option == word.primaryZH, word: word)
    }

    // MARK: - Stage 3: recall from Chinese

    private func recallCard(word: Word) -> some View {
        VStack(spacing: 16) {
            Text(word.primaryZH)
                .font(.title.bold())
                .multilineTextAlignment(.center)
            if !word.primaryPOS.isEmpty {
                Text(word.primaryPOS).italic().foregroundStyle(.teal)
            }
            if recallRevealed {
                Text(word.headword)
                    .font(.system(size: 36, weight: .bold, design: .rounded))
                PronunciationRow(word: word)
                gradeButtons(word: word)
            } else {
                Text("在心里拼出这个英文单词")
                    .foregroundStyle(.secondary)
                Button {
                    withAnimation(.spring(duration: 0.35)) { recallRevealed = true }
                    speech.play(word: word, accent: store.settings.accent)
                } label: {
                    Label("显示英文", systemImage: "eye.fill")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                }
                .buttonStyle(.glassProminent)
            }
        }
        .padding(18)
        .glassCard()
    }

    // MARK: - Grading + grouping

    /// 不背单词 learn logic: choice -> example -> bare word,
    /// interleaved; a miss resets the word to stage 0.
    private func advanceLearn(word: Word) {
        let current = learnStage[word.id] ?? 0
        options = []
        pickedOption = nil
        if lastCorrect, current >= 2 {
            learnStage[word.id] = nil
            apply(grade: .good, word: word)
            return
        }
        learnStage[word.id] = lastCorrect ? current + 1 : 0
        queue.append(word)
        withAnimation(.spring(duration: 0.35)) {
            index += 1
            stage = .front
        }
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
    }

    private func gradeButtons(word: Word) -> some View {
        GlassEffectContainer(spacing: 10) {
            HStack(spacing: 10) {
                ForEach(Grade.allCases, id: \.self) { grade in
                    Button {
                        apply(grade: grade, word: word)
                    } label: {
                        VStack(spacing: 3) {
                            Text(grade.title).font(.headline)
                            Text(intervalLabel(word: word, grade: grade))
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                    }
                    .buttonStyle(.glass)
                    .tint(color(for: grade))
                }
            }
        }
    }

    private func color(for grade: Grade) -> Color {
        switch grade {
        case .again: return .red
        case .hard: return .orange
        case .good: return .teal
        case .easy: return .green
        }
    }

    private func intervalLabel(word: Word, grade: Grade) -> String {
        let seconds = FSRS.previewInterval(
            card: store.card(for: word), grade: grade,
            now: Date(), retention: store.settings.retention)
        return FSRS.formatInterval(seconds)
    }

    private func apply(grade: Grade, word: Word) {
        store.grade(word: word, grade: grade)
        finishedCount += 1
        if !groupWords.contains(where: { $0.id == word.id }) {
            groupWords.append(word)
        }
        if grade == .again, (requeued[word.id] ?? 0) < 2 {
            requeued[word.id] = (requeued[word.id] ?? 0) + 1
            queue.append(word)
        }
        let groupFull = groupWords.count >= max(1, store.settings.groupSize)
        let queueDone = index + 1 >= queue.count
        withAnimation(.spring(duration: 0.35)) {
            peek = .none
            options = []
            pickedOption = nil
            index += 1
            if groupFull || queueDone, !groupWords.isEmpty {
                startSpelling()
            } else {
                stage = .front
            }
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
            }
        }
    }
}
