import SwiftUI

/// Deep-space gradient with deterministic stars, so Liquid Glass surfaces
/// have something to refract.
struct StarfieldBackground: View {
    var body: some View {
        ZStack {
            LinearGradient(
                colors: [
                    Color(red: 0.04, green: 0.05, blue: 0.16),
                    Color(red: 0.10, green: 0.08, blue: 0.30),
                    Color(red: 0.02, green: 0.12, blue: 0.22),
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            Canvas { context, size in
                var seed: UInt64 = 0x9E3779B97F4A7C15
                func next() -> Double {
                    seed ^= seed << 13
                    seed ^= seed >> 7
                    seed ^= seed << 17
                    return Double(seed % 10000) / 10000
                }
                for _ in 0..<140 {
                    let x = next() * size.width
                    let y = next() * size.height
                    let r = 0.6 + next() * 1.7
                    let alpha = 0.25 + next() * 0.65
                    let rect = CGRect(x: x, y: y, width: r, height: r)
                    context.fill(Path(ellipseIn: rect), with: .color(.white.opacity(alpha)))
                }
            }
        }
        .ignoresSafeArea()
    }
}

extension View {
    func appBackground() -> some View {
        background { StarfieldBackground() }
    }

    /// Liquid Glass card surface.
    func glassCard(cornerRadius: CGFloat = 24, tint: Color? = nil) -> some View {
        let glass: Glass = tint.map { Glass.regular.tint($0) } ?? .regular
        return glassEffect(glass, in: RoundedRectangle(cornerRadius: cornerRadius))
    }
}

struct LevelBadge: View {
    let word: Word

    var body: some View {
        Text(word.isCET6Addition ? "六级" : "四级")
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .glassEffect(
                .regular.tint(word.isCET6Addition ? .orange.opacity(0.35) : .teal.opacity(0.35)),
                in: Capsule()
            )
    }
}

struct PronunciationRow: View {
    @EnvironmentObject private var store: Store
    @EnvironmentObject private var speech: SpeechService
    let word: Word

    var body: some View {
        HStack(spacing: 10) {
            accentButton(.uk, phonetic: word.uk)
            if !word.us.isEmpty {
                accentButton(.us, phonetic: word.us)
            }
            Spacer()
        }
    }

    private func accentButton(_ accent: Accent, phonetic: String) -> some View {
        Button {
            speech.play(word: word, accent: accent)
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "speaker.wave.2.fill")
                Text(accent.title)
                if !phonetic.isEmpty {
                    Text(phonetic).foregroundStyle(.secondary)
                }
            }
            .font(.subheadline)
        }
        .buttonStyle(.glass)
        .accessibilityLabel("播放\(accent.title)发音")
    }
}

struct WordIllustration: View {
    let word: Word
    var height: CGFloat = 220

    var body: some View {
        ZStack {
            if let url = word.imageURL {
                AsyncImage(url: url) { phase in
                    switch phase {
                    case .success(let image):
                        image.resizable().scaledToFill()
                    case .failure:
                        placeholder
                    default:
                        ZStack {
                            placeholder
                            ProgressView()
                        }
                    }
                }
            } else {
                placeholder
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: height)
        .clipShape(RoundedRectangle(cornerRadius: 20))
    }

    private var placeholder: some View {
        ZStack {
            LinearGradient(
                colors: [.indigo.opacity(0.55), .teal.opacity(0.45)],
                startPoint: .topLeading, endPoint: .bottomTrailing)
            Text(String(word.headword.prefix(1)).uppercased())
                .font(.system(size: 72, weight: .bold, design: .rounded))
                .foregroundStyle(.white.opacity(0.85))
        }
    }
}

/// Full word entry: illustration, pronunciation, senses, examples,
/// collocations, word family and tip. Used by study cards and library detail.
struct WordDetailView: View {
    @EnvironmentObject private var store: Store
    @EnvironmentObject private var speech: SpeechService
    let word: Word
    var showsIllustration: Bool = true
    @State private var noteText = ""
    @State private var noteLoadedFor: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if showsIllustration {
                WordIllustration(word: word)
            }
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(word.headword)
                    .font(.system(size: 38, weight: .bold, design: .rounded))
                LevelBadge(word: word)
                if !word.cefr.isEmpty {
                    Text(word.cefr)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
            HStack(spacing: 10) {
                PronunciationRow(word: word)
                Button {
                    store.toggleFavorite(word)
                } label: {
                    Image(systemName: store.isFavorite(word)
                        ? "star.fill" : "star")
                        .foregroundStyle(.yellow)
                }
                .buttonStyle(.glass)
                .accessibilityLabel(store.isFavorite(word) ? "移出生词本" : "加入生词本")
            }

            VStack(alignment: .leading, spacing: 8) {
                ForEach(Array(word.senses.enumerated()), id: \.offset) { _, sense in
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            if let pos = sense.first, !pos.isEmpty {
                                Text(pos).italic().foregroundStyle(.teal)
                            }
                            Text(sense.count > 1 ? sense[1] : "")
                                .font(.title3.weight(.medium))
                        }
                        if sense.count > 2, !sense[2].isEmpty {
                            Text(sense[2]).font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                }
            }

            if !word.examples.isEmpty {
                Divider()
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("例句").font(.headline)
                        Spacer()
                        Button {
                            speech.playExample(word: word, accent: store.settings.accent)
                        } label: {
                            Label("朗读", systemImage: "play.circle.fill")
                                .font(.subheadline)
                        }
                        .buttonStyle(.glass)
                    }
                    ForEach(Array(word.examples.enumerated()), id: \.offset) { _, example in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(example.first ?? "")
                            if example.count > 1, !example[1].isEmpty {
                                Text(example[1])
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }

            if !word.col.isEmpty {
                chipSection(title: "搭配", items: word.col)
            }
            if !word.fam.isEmpty {
                chipSection(title: "词族", items: word.fam)
            }
            if !word.tip.isEmpty {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "lightbulb.fill").foregroundStyle(.yellow)
                    Text(word.tip).font(.subheadline)
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .glassCard(cornerRadius: 16, tint: .yellow.opacity(0.18))
            }
            VStack(alignment: .leading, spacing: 8) {
                Text("我的助记").font(.headline)
                TextField("写一句自己的记忆钩子…", text: $noteText, axis: .vertical)
                    .lineLimit(2...4)
                    .padding(12)
                    .glassCard(cornerRadius: 16)
                    .onChange(of: noteText) { _, newValue in
                        if noteLoadedFor == word.id {
                            store.setNote(newValue, for: word)
                        }
                    }
            }
            if !word.cat.isEmpty {
                Text("分类：\(word.cat)")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .task(id: word.id) { loadNote() }
    }

    private func loadNote() {
        noteText = store.note(for: word) ?? ""
        noteLoadedFor = word.id
    }

    private func chipSection(title: String, items: [String]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.headline)
            FlowLayout(spacing: 8) {
                ForEach(items, id: \.self) { item in
                    Text(item)
                        .font(.subheadline)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .glassEffect(.regular, in: Capsule())
                }
            }
        }
    }
}

/// Minimal wrapping layout for chips.
struct FlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x + size.width > maxWidth, x > 0 {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
        return CGSize(width: maxWidth == .infinity ? x : maxWidth, height: y + rowHeight)
    }

    func placeSubviews(
        in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()
    ) {
        var x = bounds.minX
        var y = bounds.minY
        var rowHeight: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x + size.width > bounds.maxX, x > bounds.minX {
                x = bounds.minX
                y += rowHeight + spacing
                rowHeight = 0
            }
            subview.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}
