import AVFoundation
import Foundation
import TradingClockCore

/// Plays the bundled chimes and pre-rendered speech. Falls back to the system voice
/// when a speech file is missing so a phrase is never silently dropped.
@MainActor
final class SoundPlayer {
    private var players: [String: AVAudioPlayer] = [:]
    private let synthesizer = AVSpeechSynthesizer()
    private let settings: AppSettings

    init(settings: AppSettings) {
        self.settings = settings
        for kind in EventKind.allCases {
            preload(Self.chime(kind))
            preload("Speech/\(kind.key)")
        }
        preload("Sounds/candle_tick")
    }

    /// The bell for an event. The overnight open has no recording of its own yet and
    /// borrows the pre-market bell (one mid note), the other extended-hours open; its
    /// phrase falls back to the system voice.
    static func chime(_ kind: EventKind) -> String {
        kind == .overnightOpen ? "Sounds/\(EventKind.preMarketOpen.key)" : "Sounds/\(kind.key)"
    }

    func announce(_ kind: EventKind) {
        guard !settings.muted else { return }
        let chime = settings.chimes(kind)
        if chime { play(Self.chime(kind)) }
        if settings.speaks(kind) {
            // Let the chime ring before the voice comes in.
            let delay: TimeInterval = chime ? 0.55 : 0
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in self?.speak(kind) }
        }
    }

    func candleTick() {
        guard !settings.muted else { return }
        play("Sounds/candle_tick")
    }

    /// Before the open and the closes: the candle tick twice, so it isn't taken for a candle close.
    func headsUp() {
        guard !settings.muted else { return }
        play("Sounds/candle_tick")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.22) { [weak self] in self?.play("Sounds/candle_tick") }
    }

    /// One of the user's alerts: the pre-market bell (one mid note) and/or the label in
    /// the system voice. No bundled recording exists for a label the user typed.
    func alert(_ a: CustomAlert) {
        guard !settings.muted else { return }
        if a.chime { play("Sounds/\(EventKind.preMarketOpen.key)") }
        if a.speak {
            let delay: TimeInterval = a.chime ? 0.55 : 0
            let text = a.title
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in self?.say(text) }
        }
    }

    /// For the Play button beside an alert in Settings.
    func preview(_ a: CustomAlert) {
        play("Sounds/\(EventKind.preMarketOpen.key)")
        let text = a.title
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.55) { [weak self] in self?.say(text) }
    }

    private func say(_ text: String) {
        let u = AVSpeechUtterance(string: text)
        u.rate = 0.45
        u.volume = Float(settings.volume)
        synthesizer.speak(u)
    }

    /// For the Test Sounds menu: chime and phrase regardless of per-event settings.
    func preview(_ kind: EventKind) {
        play(Self.chime(kind))
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.55) { [weak self] in self?.speak(kind) }
    }

    private func speak(_ kind: EventKind) {
        if let p = players["Speech/\(kind.key)"] {
            p.volume = Float(settings.volume)
            p.currentTime = 0
            p.play()
        } else {
            let u = AVSpeechUtterance(string: kind.phrase)
            u.rate = 0.45
            u.volume = Float(settings.volume)
            synthesizer.speak(u)
        }
    }

    private func play(_ name: String) {
        guard let p = players[name] else { return }
        p.volume = Float(settings.volume)
        p.currentTime = 0
        p.play()
    }

    private func preload(_ name: String) {
        guard let url = Bundle.main.url(forResource: name, withExtension: "wav"),
              let p = try? AVAudioPlayer(contentsOf: url) else { return }
        p.prepareToPlay()
        players[name] = p
    }
}
