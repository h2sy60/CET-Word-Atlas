import AVFoundation
import MediaPlayer
import Observation
import SwiftUI

/// Delegate proxy: AVFoundation callbacks arrive off the main actor.
private final class ListenDelegate: NSObject, AVAudioPlayerDelegate,
    AVSpeechSynthesizerDelegate
{
    var onFinish: (@Sendable () -> Void)?

    func audioPlayerDidFinishPlaying(
        _ player: AVAudioPlayer, successfully flag: Bool
    ) { onFinish?() }

    func speechSynthesizer(
        _ synthesizer: AVSpeechSynthesizer,
        didFinish utterance: AVSpeechUtterance
    ) { onFinish?() }
}

enum ListenMode: String, CaseIterable {
    case basic = "基础"
    case advanced = "进阶"
    case fast = "速刷"
    case dictation = "听写"

    var hint: String {
        switch self {
        case .basic: return "发音 → 中文释义"
        case .advanced: return "发音 → 中文释义 → 例句"
        case .fast: return "只播发音，快速过词"
        case .dictation: return "发音 → 停顿默写 → 中文释义"
        }
    }
}

/// 随身听 global player: a singleton hung on the app root, so leaving
/// the 随身听 page keeps playback (and lock-screen controls) alive.
/// The page is only a UI binding over this shared state.
@MainActor
@Observable
final class ListeningPlayer {
    static let shared = ListeningPlayer()

    private(set) var queue: [Word] = []
    private(set) var index = 0
    private(set) var isPlaying = false
    private(set) var isFinished = false
    /// Source the current queue was loaded from; re-entering the page
    /// with the same source must not restart playback.
    private(set) var source: WordSource?
    var repeatAll = false
    var mode: ListenMode = .advanced

    private enum Step { case pronunciation, meaning, example }
    private var step: Step = .pronunciation
    private var accent: Accent = .uk
    private var generation = 0
    private var audioPlayer: AVAudioPlayer?
    private let synthesizer = AVSpeechSynthesizer()
    private let delegate = ListenDelegate()

    var current: Word? {
        queue.indices.contains(index) ? queue[index] : nil
    }

    private init() {
        synthesizer.delegate = delegate
        delegate.onFinish = { [weak self] in
            Task { @MainActor in self?.stepFinished() }
        }
        let center = MPRemoteCommandCenter.shared()
        center.playCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.play() }
            return .success
        }
        center.pauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.pause() }
            return .success
        }
        center.togglePlayPauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.toggle() }
            return .success
        }
        center.nextTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.next() }
            return .success
        }
        center.previousTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.previous() }
            return .success
        }
    }

    func load(queue: [Word], accent: Accent, source: WordSource) {
        stopOutputs()
        self.queue = queue
        self.source = source
        self.accent = accent
        index = 0
        step = .pronunciation
        isPlaying = false
        isFinished = queue.isEmpty
        updateNowPlaying()
    }

    func toggle() { isPlaying ? pause() : play() }

    func play() {
        guard current != nil else { return }
        // Never overlap the one-shot pronunciation player.
        SpeechService.shared.stop()
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
        try? AVAudioSession.sharedInstance().setActive(true)
        if isFinished {
            index = 0
            step = .pronunciation
            isFinished = false
        }
        isPlaying = true
        if let audioPlayer, !audioPlayer.isPlaying, step == .pronunciation {
            audioPlayer.play()
        } else if synthesizer.isPaused {
            synthesizer.continueSpeaking()
        } else if !synthesizer.isSpeaking {
            startStep()
        }
        updateNowPlaying()
    }

    func pause() {
        isPlaying = false
        audioPlayer?.pause()
        if synthesizer.isSpeaking {
            synthesizer.pauseSpeaking(at: .immediate)
        }
        updateNowPlaying()
    }

    func next() { jump(to: index + 1) }
    func previous() { jump(to: index - 1) }

    func stop() {
        stopOutputs()
        isPlaying = false
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    }

    private func jump(to target: Int) {
        guard !queue.isEmpty else { return }
        let wasPlaying = isPlaying
        stopOutputs()
        index = min(max(target, 0), queue.count - 1)
        step = .pronunciation
        isFinished = false
        if wasPlaying {
            isPlaying = true
            startStep()
        }
        updateNowPlaying()
    }

    private func stopOutputs() {
        generation += 1
        audioPlayer?.stop()
        audioPlayer = nil
        synthesizer.stopSpeaking(at: .immediate)
    }

    private func startStep() {
        guard let word = current else { return }
        switch step {
        case .pronunciation:
            if let url = word.audioURL(accent: accent), url.isFileURL,
               let player = try? AVAudioPlayer(contentsOf: url) {
                player.delegate = delegate
                audioPlayer = player
                player.play()
            } else {
                speak(word.headword, language: accent.speechLanguage)
            }
        case .meaning:
            speak(word.primaryZH, language: "zh-CN")
        case .example:
            if let example = word.examples.first?.first, !example.isEmpty {
                speak(example, language: accent.speechLanguage)
            } else {
                stepFinished()
            }
        }
        updateNowPlaying()
    }

    private func speak(_ text: String, language: String) {
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = AVSpeechSynthesisVoice(language: language)
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate * 0.92
        synthesizer.speak(utterance)
    }

    private func stepFinished() {
        guard isPlaying else { return }
        switch step {
        case .pronunciation:
            switch mode {
            case .fast:
                step = .example
                stepFinished()
                return
            case .dictation:
                step = .meaning
                let gen = generation
                Task { @MainActor in
                    try? await Task.sleep(for: .seconds(3))
                    if gen == generation, isPlaying, step == .meaning {
                        startStep()
                    }
                }
                return
            case .basic, .advanced:
                step = .meaning
            }
        case .meaning:
            if mode == .advanced {
                step = .example
            } else {
                step = .example
                stepFinished()
                return
            }
        case .example:
            step = .pronunciation
            if index + 1 < queue.count {
                index += 1
            } else if repeatAll {
                index = 0
            } else {
                isPlaying = false
                isFinished = true
                updateNowPlaying()
                return
            }
        }
        startStep()
    }

    private func updateNowPlaying() {
        guard let word = current else { return }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = [
            MPMediaItemPropertyTitle: word.headword,
            MPMediaItemPropertyArtist: word.primaryZH,
            MPMediaItemPropertyAlbumTitle: "上岸计划 · 随身听",
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1.0 : 0.0,
        ]
    }
}

struct ListenView: View {
    @EnvironmentObject private var store: Store
    @Environment(ListeningPlayer.self) private var player
    @State private var source: WordSource = .today

    init(source: WordSource = .today) {
        _source = State(initialValue: source)
    }

    var body: some View {
        @Bindable var player = player
        ScrollView {
            VStack(spacing: 18) {
                Picker("播放范围", selection: $source) {
                    ForEach(WordSource.allCases, id: \.self) { item in
                        Text(item.title).tag(item)
                    }
                }
                .pickerStyle(.segmented)
                .padding(6)
                .glassCard(cornerRadius: 18)
                .onChange(of: source) { _, _ in reload() }

                Picker("播放模式", selection: $player.mode) {
                    ForEach(ListenMode.allCases, id: \.self) { item in
                        Text(item.rawValue).tag(item)
                    }
                }
                .pickerStyle(.segmented)
                .padding(6)
                .glassCard(cornerRadius: 18)

                if let word = player.current {
                    VStack(spacing: 14) {
                        WordIllustration(word: word, height: 200)
                        Text(word.headword)
                            .font(.system(size: 36, weight: .bold, design: .rounded))
                        Text(word.allZH)
                            .font(.title3)
                            .multilineTextAlignment(.center)
                        if let example = word.examples.first?.first {
                            Text(example)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                        }
                        Text("\(player.index + 1) / \(player.queue.count)")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    .padding(20)
                    .frame(maxWidth: .infinity)
                    .glassCard()

                    HStack(spacing: 22) {
                        Button { player.previous() } label: {
                            Image(systemName: "backward.fill").font(.title2)
                        }
                        Button { player.toggle() } label: {
                            Image(systemName: player.isPlaying
                                ? "pause.circle.fill" : "play.circle.fill")
                                .font(.system(size: 64))
                        }
                        Button { player.next() } label: {
                            Image(systemName: "forward.fill").font(.title2)
                        }
                    }
                    .buttonStyle(.plain)

                    Toggle("循环播放", isOn: $player.repeatAll)
                        .padding(.horizontal, 20)
                        .padding(.vertical, 12)
                        .glassCard(cornerRadius: 18)

                    Text(player.isFinished
                        ? "这一组听完了，点播放再来一遍"
                        : "\(player.mode.rawValue)模式：\(player.mode.hint)，锁屏也能听")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } else {
                    Text("这一组还没有词，先去学习或收藏几个吧")
                        .foregroundStyle(.secondary)
                        .padding(.top, 40)
                }
            }
            .padding(20)
        }
        .appBackground()
        .navigationTitle("随身听")
        .toolbarBackground(.hidden, for: .navigationBar)
        .onAppear { if player.source != source { reload() } }
    }

    private func reload() {
        player.load(
            queue: store.words(for: source), accent: store.settings.accent,
            source: source)
    }
}
