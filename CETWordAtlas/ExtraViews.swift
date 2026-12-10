import SwiftUI

/// Word groups shared by 随身听 / 快速刷词.
enum WordSource: String, CaseIterable {
    case today
    case due
    case favorites
    case learned

    var title: String {
        switch self {
        case .today: return "今日"
        case .due: return "待复习"
        case .favorites: return "生词本"
        case .learned: return "已学"
        }
    }
}

/// 快速刷词: swipe right = 认识 (good), left = 不认识 (again),
/// buttons also offer 模糊 (hard). Grades go through FSRS as usual.
struct QuickReviewView: View {
    @EnvironmentObject private var store: Store
    @EnvironmentObject private var speech: SpeechService
    @State private var source: WordSource
    @State private var queue: [Word] = []
    @State private var index = 0
    @State private var revealed = false
    @State private var drag: CGSize = .zero
    @State private var known = 0
    @State private var fuzzy = 0
    @State private var unknown = 0

    init(source: WordSource = .today) {
        _source = State(initialValue: source)
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                Picker("刷词范围", selection: $source) {
                    ForEach(WordSource.allCases, id: \.self) { item in
                        Text(item.title).tag(item)
                    }
                }
                .pickerStyle(.segmented)
                .padding(6)
                .glassCard(cornerRadius: 18)
                .onChange(of: source) { _, _ in reload() }

                if index < queue.count {
                    card(queue[index])
                    HStack(spacing: 12) {
                        gradeButton("不认识", tint: .red) { grade(.again) }
                        gradeButton("模糊", tint: .orange) { grade(.hard) }
                        gradeButton("认识", tint: .green) { grade(.good) }
                    }
                    Text("\(index + 1) / \(queue.count) · 右滑认识，左滑不认识，点卡片看释义")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } else if queue.isEmpty {
                    Text("这一组还没有词").foregroundStyle(.secondary)
                        .padding(.top, 40)
                } else {
                    VStack(spacing: 12) {
                        Image(systemName: "checkmark.seal.fill")
                            .font(.system(size: 48))
                            .foregroundStyle(.teal)
                        Text("刷完了").font(.title2.bold())
                        Text("认识 \(known) · 模糊 \(fuzzy) · 不认识 \(unknown)")
                            .foregroundStyle(.secondary)
                        Button("再刷一组") { reload() }
                            .buttonStyle(.glassProminent)
                    }
                    .padding(24)
                    .frame(maxWidth: .infinity)
                    .glassCard()
                }
            }
            .padding(20)
        }
        .appBackground()
        .navigationTitle("快速刷词")
        .toolbarBackground(.hidden, for: .navigationBar)
        .onAppear { if queue.isEmpty { reload() } }
    }

    private func card(_ word: Word) -> some View {
        VStack(spacing: 14) {
            WordIllustration(word: word, height: 180)
            HStack(spacing: 10) {
                Text(word.headword)
                    .font(.system(size: 34, weight: .bold, design: .rounded))
                LevelBadge(word: word)
                Button {
                    speech.play(word: word, accent: store.settings.accent)
                } label: {
                    Image(systemName: "speaker.wave.2.fill")
                }
                .buttonStyle(.glass)
            }
            if revealed {
                Text(word.allZH)
                    .font(.title3)
                    .multilineTextAlignment(.center)
                if let example = word.examples.first?.first {
                    Text(example)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
            } else {
                Text("点一下看释义")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity)
        .glassCard()
        .offset(x: drag.width)
        .rotationEffect(.degrees(Double(drag.width) / 18))
        .gesture(
            DragGesture()
                .onChanged { drag = $0.translation }
                .onEnded { value in
                    if value.translation.width > 90 {
                        grade(.good)
                    } else if value.translation.width < -90 {
                        grade(.again)
                    }
                    drag = .zero
                }
        )
        .onTapGesture { revealed.toggle() }
    }

    private func gradeButton(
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

    private func grade(_ grade: Grade) {
        guard index < queue.count else { return }
        store.grade(word: queue[index], grade: grade)
        switch grade {
        case .again: unknown += 1
        case .hard: fuzzy += 1
        case .good, .easy: known += 1
        }
        index += 1
        revealed = false
        drag = .zero
    }

    private func reload() {
        queue = store.words(for: source)
        index = 0
        revealed = false
        known = 0
        fuzzy = 0
        unknown = 0
    }
}

/// 生词本: favorited words with personal notes.
struct FavoritesView: View {
    @EnvironmentObject private var store: Store

    var body: some View {
        List {
            if store.favoriteWords.isEmpty {
                Text("还没有收藏的词，在词卡或词库详情里点星标加入")
                    .foregroundStyle(.secondary)
                    .listRowBackground(Color.clear)
            } else {
                Section {
                    HStack(spacing: 12) {
                        NavigationLink {
                            QuickReviewView(source: .favorites)
                        } label: {
                            Label("刷生词", systemImage: "bolt.fill")
                        }
                        NavigationLink {
                            ListenView(source: .favorites)
                        } label: {
                            Label("听生词", systemImage: "headphones")
                        }
                    }
                    .listRowBackground(Color.clear)
                }
                ForEach(store.favoriteWords) { word in
                    NavigationLink {
                        ScrollView {
                            WordDetailView(word: word)
                                .padding(20)
                        }
                        .appBackground()
                        .navigationTitle(word.headword)
                        .toolbarBackground(.hidden, for: .navigationBar)
                    } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 8) {
                                Text(word.headword).font(.headline)
                                LevelBadge(word: word)
                            }
                            Text(word.primaryZH)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                            if let note = store.note(for: word), !note.isEmpty {
                                Text(note)
                                    .font(.caption)
                                    .foregroundStyle(.yellow)
                                    .lineLimit(1)
                            }
                        }
                    }
                    .listRowBackground(Color.white.opacity(0.06))
                }
                .onDelete { offsets in
                    for offset in offsets {
                        store.toggleFavorite(store.favoriteWords[offset])
                    }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .appBackground()
        .navigationTitle("生词本（\(store.favoriteWords.count)）")
        .toolbarBackground(.hidden, for: .navigationBar)
    }
}
