import AVFoundation
import Foundation

/// Pronunciation: upstream word-atlas recordings when available,
/// AVSpeechSynthesizer as the offline/no-recording fallback.
@MainActor
final class SpeechService: ObservableObject {
    static let shared = SpeechService()
    private var player: AVPlayer?
    private let synthesizer = AVSpeechSynthesizer()

    /// Stop any one-shot pronunciation (used before 随身听 starts).
    func stop() {
        player?.pause()
        synthesizer.stopSpeaking(at: .immediate)
    }

    func play(word: Word, accent: Accent) {
        // One-shot pronunciation pauses 随身听 instead of overlapping it.
        ListeningPlayer.shared.pause()
        if let url = word.audioURL(accent: accent) {
            playRemote(url)
        } else {
            speak(word.headword, accent: accent)
        }
    }

    func playExample(word: Word, accent: Accent) {
        ListeningPlayer.shared.pause()
        if let url = word.exampleAudioURL {
            playRemote(url)
        } else if let first = word.examples.first?.first {
            speak(first, accent: accent)
        }
    }

    func speak(_ text: String, accent: Accent) {
        ListeningPlayer.shared.pause()
        player?.pause()
        synthesizer.stopSpeaking(at: .immediate)
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = AVSpeechSynthesisVoice(language: accent.speechLanguage)
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate * 0.92
        synthesizer.speak(utterance)
    }

    private func playRemote(_ url: URL) {
        synthesizer.stopSpeaking(at: .immediate)
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
        try? AVAudioSession.sharedInstance().setActive(true)
        let item = AVPlayerItem(url: url)
        if let player {
            player.replaceCurrentItem(with: item)
            player.play()
        } else {
            let newPlayer = AVPlayer(playerItem: item)
            player = newPlayer
            newPlayer.play()
        }
    }
}
