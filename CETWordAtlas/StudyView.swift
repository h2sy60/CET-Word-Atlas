import SwiftUI

struct StudyView: View {
    @EnvironmentObject private var store: Store
    @EnvironmentObject private var speech: SpeechService

    @State private var queue: [Word] = []
    @State private var index = 0
    @State private var revealed = false
    @State private var finishedCount = 0
    @State private var requeued: [String: Int] = [:]
    @State private var started = false

    var body: some View {
        NavigationStack {
            Group {
                if let word = currentWord {
                    sessionView(word: word)
                } else {
                    emptyView
                }
            }
            .appBackground()
            .navigationTitle("学习")
            .toolbarBackground(.hidden, for: .navigationBar)
            .onAppear {
                if !started {
                    restart()
                    started = true
                }
            }
            .onChange(of: store.book) { _, _ in restart() }
        }
    }

    private var currentWord: Word? {
        index < queue.count ? queue[index] : nil
    }

    private func restart() {
        queue = store.todayQueue(book: store.book)
        index = 0
        revealed = false
        finishedCount = 0
        requeued = [:]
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
            Button("重新检查队列") { restart() }
                .buttonStyle(.glassProminent)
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

                if revealed {
                    WordDetailView(word: word)
                        .padding(18)
                        .glassCard()
                    gradeButtons(word: word)
                } else {
                    frontCard(word: word)
                }
            }
            .padding(20)
        }
    }

    private func frontCard(word: Word) -> some View {
        VStack(spacing: 16) {
            WordIllustration(word: word, height: 240)
            Text(word.headword)
                .font(.system(size: 42, weight: .bold, design: .rounded))
            PronunciationRow(word: word)
            Text("先想一想它的意思，再点开核对")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Button {
                withAnimation(.spring(duration: 0.35)) { revealed = true }
            } label: {
                Label("显示释义", systemImage: "eye.fill")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
            }
            .buttonStyle(.glassProminent)
        }
        .padding(18)
        .glassCard()
        .onAppear {
            speech.play(word: word, accent: store.settings.accent)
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
        if grade == .again, (requeued[word.id] ?? 0) < 2 {
            // Bring forgotten cards back later in this session.
            requeued[word.id] = (requeued[word.id] ?? 0) + 1
            queue.append(word)
        }
        withAnimation(.spring(duration: 0.35)) {
            revealed = false
            index += 1
        }
    }
}
