import AVFoundation
import SwiftUI

/// Plain dark background per HIG: content layer stays quiet, Liquid
/// Glass is reserved for navigation/controls.
struct AppBackground: View {
    var body: some View {
        LinearGradient(
            colors: [
                Color(red: 0.90, green: 0.94, blue: 0.94),
                Color(red: 0.94, green: 0.95, blue: 0.90),
            ],
            startPoint: .top, endPoint: .bottom
        )
        .ignoresSafeArea()
    }
}

extension View {
    func appBackground() -> some View {
        background { AppBackground() }
    }

    /// Solid content card (HIG: no Liquid Glass in the content layer).
    func glassCard(cornerRadius: CGFloat = 16, tint: Color? = nil) -> some View {
        background(
            RoundedRectangle(cornerRadius: cornerRadius)
                .fill(Color.white)
                .shadow(color: .black.opacity(0.05), radius: 8, y: 2)
        )
    }
}

/// Example sentence with the target word (incl. common inflections)
/// highlighted in the theme orange.
func highlightedExample(_ sentence: String, headword: String) -> AttributedString {
    var result = AttributedString(sentence)
    let base = headword.lowercased()
    guard base.count >= 3 else { return result }
    let stem = String(base.dropLast(min(2, base.count - 3)))
    for token in sentence.split(separator: " ") {
        let clean = token.lowercased().trimmingCharacters(
            in: CharacterSet.alphanumerics.inverted)
        guard clean.hasPrefix(stem) else { continue }
        if let range = result.range(of: String(token)) {
            result[range].foregroundColor = .orange
            result[range].font = .body.bold()
        }
    }
    return result
}

struct LevelBadge: View {
    let word: Word

    var body: some View {
        Text(word.lv == 7 ? "考研" : word.isCET6Addition ? "六级" : "四级")
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .foregroundStyle(.secondary)
            .background(Capsule().fill(Color.black.opacity(0.06)))
    }
}

struct FreqBadge: View {
    let word: Word

    var body: some View {
        if let tier = word.freqTier {
            Text(tier)
                .font(.caption2.weight(.semibold))
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .foregroundStyle(.secondary)
                .background(Capsule().fill(Color.black.opacity(0.06)))
        }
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
        // No illustration: hide the block entirely instead of showing
        // a letter-gradient placeholder that clashes with real art.
        if let url = word.imageURL {
            AsyncImage(url: url) { phase in
                switch phase {
                case .success(let image):
                    image.resizable().scaledToFill()
                case .failure:
                    Color.clear
                default:
                    ZStack {
                        placeholder
                        ProgressView()
                    }
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: height)
            .clipShape(RoundedRectangle(cornerRadius: 20))
        }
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

/// Full word entry with segmented sections （释义 / 例句 / 搭配词族 / 笔记）.
/// Used by study cards and library detail.
struct WordDetailView: View {
    @EnvironmentObject private var store: Store
    @EnvironmentObject private var speech: SpeechService
    let word: Word
    var showsIllustration: Bool = true
    @State private var noteText = ""
    @State private var noteLoadedFor: String?
    @State private var section: Section = .senses
    @StateObject private var shadow = ShadowRecorder()

    private enum Section: String, CaseIterable {
        case senses = "释义"
        case examples = "例句"
        case phrases = "搭配·词族"
        case note = "笔记"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if showsIllustration {
                WordIllustration(word: word)
            }
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(word.headword)
                    .font(.system(size: 38, weight: .bold, design: .rounded))
                LevelBadge(word: word)
                FreqBadge(word: word)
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

            Picker("词条分区", selection: $section) {
                ForEach(Section.allCases, id: \.self) { item in
                    Text(item.rawValue).tag(item)
                }
            }
            .pickerStyle(.segmented)

            switch section {
            case .senses: sensesSection
            case .examples: examplesSection
            case .phrases: phrasesSection
            case .note: noteSection
            }

            if !word.cat.isEmpty {
                Text("分类：\(word.cat)")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .task(id: word.id) { loadNote() }
    }

    private var sensesSection: some View {
        VStack(alignment: .leading, spacing: 12) {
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
            if !word.tip.isEmpty {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "lightbulb.fill").foregroundStyle(.yellow)
                    Text(word.tip).font(.subheadline)
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .glassCard(cornerRadius: 16, tint: .yellow.opacity(0.18))
            }
        }
    }

    private var examplesSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            if word.examples.isEmpty {
                Text("暂无例句").foregroundStyle(.secondary)
            } else {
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
                HStack(spacing: 10) {
                    Button {
                        shadow.toggleRecording()
                    } label: {
                        Label(shadow.isRecording ? "停止录音" : "跟读录音",
                              systemImage: shadow.isRecording
                                ? "stop.circle.fill" : "mic.circle.fill")
                            .font(.subheadline)
                            .foregroundStyle(shadow.isRecording ? .red : .primary)
                    }
                    .buttonStyle(.glass)
                    if shadow.hasRecording {
                        Button {
                            shadow.playBack()
                        } label: {
                            Label("回放我的", systemImage: "play.circle")
                                .font(.subheadline)
                        }
                        .buttonStyle(.glass)
                    }
                }
                ForEach(Array(word.examples.enumerated()), id: \.offset) { _, example in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(highlightedExample(example.first ?? "", headword: word.headword))
                        if example.count > 1, !example[1].isEmpty {
                            Text(example[1])
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
    }

    private var phrasesSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            if !word.col.isEmpty {
                chipSection(title: "搭配", items: word.col)
            }
            if !word.fam.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("词族（点词跳转）").font(.headline)
                    FlowLayout(spacing: 8) {
                        ForEach(word.fam, id: \.self) { item in
                            familyChip(item)
                        }
                    }
                }
            }
            if word.col.isEmpty && word.fam.isEmpty {
                Text("暂无搭配与词族").foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private func familyChip(_ item: String) -> some View {
        let name = item.split(separator: " ").first.map(String.init) ?? item
        if let target = store.word(headword: name), target.id != word.id {
            NavigationLink {
                ScrollView {
                    WordDetailView(word: target).padding(20)
                }
                .appBackground()
                .navigationTitle(target.headword)
                .toolbarBackground(.hidden, for: .navigationBar)
            } label: {
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 4) {
                        Text(name).font(.subheadline.weight(.semibold))
                        Image(systemName: "chevron.right")
                            .font(.caption2).foregroundStyle(.teal)
                    }
                    Text("\(target.primaryPOS) \(target.primaryZH)")
                        .font(.caption).foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 12))
                .contentShape(RoundedRectangle(cornerRadius: 12))
            }
            .buttonStyle(.plain)
        } else {
            chipLabel(item, tappable: false)
        }
    }

    private func chipLabel(_ item: String, tappable: Bool) -> some View {
        HStack(spacing: 4) {
            Text(item).font(.subheadline)
            if tappable {
                Image(systemName: "chevron.right")
                    .font(.caption2)
                    .foregroundStyle(.teal)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .glassEffect(.regular, in: Capsule())
        .contentShape(Capsule())
    }

    private var noteSection: some View {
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

/// 跟读录音: record yourself and play it back against the original.
@MainActor
final class ShadowRecorder: NSObject, ObservableObject {
    @Published private(set) var isRecording = false
    @Published private(set) var hasRecording = false
    private var recorder: AVAudioRecorder?
    private var player: AVAudioPlayer?
    private let fileURL = FileManager.default.temporaryDirectory
        .appendingPathComponent("shadow-recording.m4a")

    func toggleRecording() {
        if isRecording {
            recorder?.stop()
            isRecording = false
            hasRecording = true
            return
        }
        AVAudioApplication.requestRecordPermission { [weak self] granted in
            Task { @MainActor in
                guard granted, let self else { return }
                try? AVAudioSession.sharedInstance().setCategory(
                    .playAndRecord, mode: .default)
                try? AVAudioSession.sharedInstance().setActive(true)
                let settings: [String: Any] = [
                    AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
                    AVSampleRateKey: 44100,
                    AVNumberOfChannelsKey: 1,
                ]
                self.recorder = try? AVAudioRecorder(
                    url: self.fileURL, settings: settings)
                self.recorder?.record()
                self.isRecording = self.recorder?.isRecording ?? false
            }
        }
    }

    func playBack() {
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
        try? AVAudioSession.sharedInstance().setActive(true)
        player = try? AVAudioPlayer(contentsOf: fileURL)
        player?.play()
    }
}

/// Shareable study report card （成绩单）, rendered to a PNG.
struct ReportShareButton: View {
    @EnvironmentObject private var store: Store

    var body: some View {
        if let url = renderedReportURL() {
            ShareLink(item: url) {
                Label("分享成绩单", systemImage: "square.and.arrow.up.on.square")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
            }
            .buttonStyle(.glass)
        }
    }

    @MainActor
    private func renderedReportURL() -> URL? {
        let renderer = ImageRenderer(content: reportCard)
        renderer.scale = 3
        guard let image = renderer.uiImage,
              let data = image.pngData() else { return nil }
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("shangan-report.png")
        do {
            try data.write(to: url, options: .atomic)
            return url
        } catch {
            return nil
        }
    }

    private var reportCard: some View {
        let daily = store.dailyWord(book: store.book)
        return VStack(spacing: 18) {
            Text("上岸计划")
                .font(.system(size: 40, weight: .bold, design: .rounded))
            Text(Store.dayKey(Date()))
                .foregroundStyle(.secondary)
            if let daily {
                VStack(spacing: 6) {
                    Text(daily.headword)
                        .font(.system(size: 34, weight: .bold, design: .rounded))
                        .foregroundStyle(.orange)
                    Text(daily.primaryZH)
                }
            }
            Divider()
            HStack(spacing: 28) {
                reportStat("连续学习", "\(store.streak()) 天")
                reportStat("已学", "\(store.learnedCount(book: store.book))")
                reportStat("已掌握", "\(store.masteredCount(book: store.book))")
            }
            Text("今日新词 \(store.todayLog().newCount) · 复习 \(store.todayLog().reviewCount) · 练习 \(store.todayLog().practiceCorrect)/\(store.todayLog().practiceTotal)")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .padding(36)
        .frame(width: 420)
        .background(
            LinearGradient(
                colors: [
                    Color(red: 0.90, green: 0.94, blue: 0.94),
                    Color(red: 0.96, green: 0.95, blue: 0.90),
                ],
                startPoint: .topLeading, endPoint: .bottomTrailing)
        )
        .foregroundStyle(.primary)
    }

    private func reportStat(_ title: String, _ value: String) -> some View {
        VStack(spacing: 4) {
            Text(value).font(.title2.bold())
            Text(title).font(.caption).foregroundStyle(.secondary)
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
