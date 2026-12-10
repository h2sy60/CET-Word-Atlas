import SwiftUI

struct PracticeView: View {
    @EnvironmentObject private var store: Store
    @EnvironmentObject private var speech: SpeechService

    private enum Mode: String, CaseIterable {
        case choice = "看义选词"
        case spelling = "拼写"
        case listening = "听音选词"
    }

    @State private var mode: Mode = .choice
    @State private var question: Word?
    @State private var options: [Word] = []
    @State private var pickedID: String?
    @State private var spellingInput = ""
    @State private var spellingChecked: Bool?
    @State private var sessionCorrect = 0
    @State private var sessionTotal = 0

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    Picker("练习方式", selection: $mode) {
                        ForEach(Mode.allCases, id: \.self) { item in
                            Text(item.rawValue).tag(item)
                        }
                    }
                    .pickerStyle(.segmented)
                    .padding(6)
                    .glassCard(cornerRadius: 18)
                    .onChange(of: mode) { _, _ in nextQuestion() }

                    if let question {
                        questionCard(question)
                    } else {
                        Text("词库为空，无法练习").foregroundStyle(.secondary)
                    }

                    Text("本轮 \(sessionCorrect)/\(sessionTotal) · 今日 \(store.todayLog().practiceCorrect)/\(store.todayLog().practiceTotal)")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .padding(20)
            }
            .appBackground()
            .navigationTitle("练习")
            .toolbarBackground(.hidden, for: .navigationBar)
            .onAppear {
                if question == nil { nextQuestion() }
            }
        }
    }

    /// Prefer words already met; fall back to the start of the book.
    private var pool: [Word] {
        let bookWords = store.bookWords(store.book)
        let learned = bookWords.filter { store.card(for: $0) != nil }
        return learned.count >= 8 ? learned : Array(bookWords.prefix(200))
    }

    private func nextQuestion() {
        let candidates = pool
        guard candidates.count >= 4 else {
            question = candidates.first
            options = candidates
            return
        }
        let target = candidates.randomElement()!
        var distractors: [Word] = []
        var seen: Set<String> = [target.id]
        while distractors.count < 3 {
            let candidate = candidates.randomElement()!
            if seen.insert(candidate.id).inserted {
                distractors.append(candidate)
            }
        }
        question = target
        options = (distractors + [target]).shuffled()
        pickedID = nil
        spellingInput = ""
        spellingChecked = nil
        if mode == .listening {
            speech.play(word: target, accent: store.settings.accent)
        }
    }

    @ViewBuilder
    private func questionCard(_ word: Word) -> some View {
        VStack(spacing: 16) {
            switch mode {
            case .choice:
                Text(word.primaryZH)
                    .font(.title2.bold())
                    .multilineTextAlignment(.center)
                if !word.primaryPOS.isEmpty {
                    Text(word.primaryPOS).italic().foregroundStyle(.teal)
                }
                optionButtons(word)
            case .listening:
                Button {
                    speech.play(word: word, accent: store.settings.accent)
                } label: {
                    Label("再听一遍", systemImage: "speaker.wave.3.fill")
                        .font(.headline)
                        .padding(.vertical, 6)
                }
                .buttonStyle(.glassProminent)
                optionButtons(word)
            case .spelling:
                Text(word.primaryZH)
                    .font(.title2.bold())
                    .multilineTextAlignment(.center)
                if !word.uk.isEmpty {
                    Text(word.uk).foregroundStyle(.secondary)
                }
                TextField("输入英文单词", text: $spellingInput)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .multilineTextAlignment(.center)
                    .font(.title3)
                    .padding(12)
                    .glassCard(cornerRadius: 16)
                    .disabled(spellingChecked != nil)
                if let spellingChecked {
                    feedback(correct: spellingChecked, word: word)
                } else {
                    Button("检查") { checkSpelling(word) }
                        .buttonStyle(.glassProminent)
                        .disabled(spellingInput.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }

            if pickedID != nil || spellingChecked != nil {
                Button("下一题") { nextQuestion() }
                    .buttonStyle(.glassProminent)
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity)
        .glassCard()
    }

    private func optionButtons(_ word: Word) -> some View {
        VStack(spacing: 10) {
            ForEach(options) { option in
                Button {
                    pick(option, answer: word)
                } label: {
                    HStack {
                        Text(option.headword).font(.headline)
                        Spacer()
                        if let pickedID {
                            if option.id == word.id {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundStyle(.green)
                            } else if option.id == pickedID {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundStyle(.red)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                }
                .buttonStyle(.glass)
                .disabled(pickedID != nil)
            }
            if let pickedID {
                feedback(correct: pickedID == word.id, word: word)
            }
        }
    }

    private func feedback(correct: Bool, word: Word) -> some View {
        VStack(spacing: 4) {
            Text(correct ? "答对了" : "正确答案：\(word.headword)")
                .font(.headline)
                .foregroundStyle(correct ? .green : .red)
            Text(word.allZH)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
    }

    private func pick(_ option: Word, answer: Word) {
        guard pickedID == nil else { return }
        pickedID = option.id
        let correct = option.id == answer.id
        sessionTotal += 1
        if correct { sessionCorrect += 1 }
        store.recordPractice(correct: correct)
    }

    private func checkSpelling(_ word: Word) {
        let answer = spellingInput
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        let correct = answer == word.headword.lowercased()
        spellingChecked = correct
        sessionTotal += 1
        if correct { sessionCorrect += 1 }
        store.recordPractice(correct: correct)
    }
}
