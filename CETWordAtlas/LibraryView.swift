import SwiftUI

struct LibraryView: View {
    @EnvironmentObject private var store: Store

    private enum Filter: String, CaseIterable {
        case all = "全部"
        case cet4 = "四级"
        case cet6 = "六级"
        case kaoyan = "考研"
        case learning = "学习中"
        case mastered = "已掌握"
    }

    @State private var query = ""
    @State private var filter: Filter = .all

    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                Picker("筛选", selection: $filter) {
                    ForEach(Filter.allCases, id: \.self) { item in
                        Text(item.rawValue).tag(item)
                    }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)
                .padding(.top, 8)

                List(filteredWords) { word in
                    NavigationLink {
                        WordEntryView(word: word)
                    } label: {
                        row(word)
                    }
                    .listRowBackground(Color.clear)
                    .swipeActions(edge: .trailing) {
                        if store.isKnown(word) {
                            Button("取消标熟") { store.unmarkKnown(word) }
                                .tint(.orange)
                        } else {
                            Button("标熟") { store.markKnown(word) }
                                .tint(.teal)
                        }
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
            }
            .appBackground()
            .navigationTitle("词库")
            .toolbarBackground(.hidden, for: .navigationBar)
            .searchable(text: $query, prompt: "搜索英文或中文释义")
        }
    }

    private var filteredWords: [Word] {
        let trimmed = query.trimmingCharacters(in: .whitespaces).lowercased()
        return store.words.filter { word in
            switch filter {
            case .all:
                break
            case .cet4:
                if word.lv != 4 { return false }
            case .cet6:
                if word.lv != 6 { return false }
            case .kaoyan:
                if word.lv != 7 { return false }
            case .learning:
                guard let card = store.card(for: word), !card.isMastered else { return false }
            case .mastered:
                guard store.card(for: word)?.isMastered == true else { return false }
            }
            if trimmed.isEmpty { return true }
            return word.headword.lowercased().contains(trimmed)
                || word.allZH.contains(trimmed)
        }
    }

    private func row(_ word: Word) -> some View {
        HStack(spacing: 12) {
            if let url = word.thumbURL {
                AsyncImage(url: url) { phase in
                    if let image = phase.image {
                        image.resizable().scaledToFill()
                    } else {
                        Color.black.opacity(0.05)
                    }
                }
                .frame(width: 40, height: 40)
                .clipShape(RoundedRectangle(cornerRadius: 8))
            }
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(word.headword).font(.headline)
                    LevelBadge(word: word)
                    FreqBadge(word: word)
                    if store.isKnown(word) {
                        Text("已标熟").font(.caption2.weight(.semibold))
                            .foregroundStyle(.teal)
                    }
                }
                Text(word.primaryZH)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer()
            statusIcon(word)
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder
    private func statusIcon(_ word: Word) -> some View {
        if let card = store.card(for: word) {
            if card.isMastered {
                Image(systemName: "star.fill").foregroundStyle(.yellow)
            } else {
                Image(systemName: "circle.lefthalf.filled").foregroundStyle(.teal)
            }
        } else {
            Image(systemName: "circle").foregroundStyle(.secondary)
        }
    }
}

struct WordEntryView: View {
    @EnvironmentObject private var store: Store
    let word: Word

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                WordDetailView(word: word)
                    .padding(18)
                    .glassCard()
                if let card = store.card(for: word) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("学习状态").font(.headline)
                        Text("复习 \(card.reps) 次 · 忘记 \(card.lapses) 次")
                        Text("下次复习：\(card.due.formatted(date: .abbreviated, time: .shortened))")
                        Text(card.isMastered ? "已掌握" : "学习中")
                            .foregroundStyle(card.isMastered ? .yellow : .teal)
                    }
                    .font(.subheadline)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(18)
                    .glassCard()
                }
            }
            .padding(20)
        }
        .appBackground()
        .navigationTitle(word.headword)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
    }
}
