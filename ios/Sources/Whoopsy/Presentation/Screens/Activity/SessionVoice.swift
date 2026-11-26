import Foundation
import SwiftUI
#if canImport(AVFoundation)
import AVFoundation
#endif

/// Spoken guidance for the two guided receptive sessions, so a reader can keep their eyes closed.
///
/// **The phone is the wrong place to look during these sessions.** The pacer asks for attention on the
/// breath and the cool-down asks for attention on the body, and both screens were only readable with
/// the eyes open — which is exactly the attention they are trying to quiet. The cues here say the one
/// thing the drawing says at the instant it changes: inhale or exhale for the pacer, a muscle group and
/// its instruction for the scan, then the rest.
///
/// **It is the system's own synthesizer and no recording.** `AVSpeechSynthesizer` speaks on the phone
/// with no network and no bundled audio file, so this is one new dependency on a framework the app
/// already imports for the metronome's tone rather than a second audio pipeline. The voice is the
/// platform's, which is also why there is no rate per device and no language picker: the utterance rate
/// is one constant and the language is the device's own.
///
/// **It asks the system for its best installed voice rather than its default one.** Apple ships three
/// quality tiers — compact, enhanced and premium — and a plain `AVSpeechSynthesisVoice(language:)`
/// answers with the compact voice, which is the robotic one. The reader downloads the better tiers
/// themselves in *Settings → Accessibility → Spoken Content → Voices*; nothing an app can do installs
/// them, and asking for one that is not installed simply falls back. So this type ranks whatever the
/// device actually has and speaks with the highest: premium if the reader has fetched it, then enhanced,
/// then the compact voice every phone carries. **That is the whole of the "more natural" option on
/// this platform** — there is no neural-voice API an app can call, and the system voices are the only
/// ones `AVSpeechSynthesizer` can drive. A Personal Voice the reader has recorded is selected the same
/// way if they have set it as their preferred voice.
///
/// **It obeys the silent switch.** The session category is `.ambient`, the metronome's own, so a phone
/// on silent stays silent and any music already playing keeps playing. That is the same rule
/// `PulseSounder` records, and the toggle below is the reader's answer for the case where they want the
/// voice while their phone is on silent.
///
/// **The phrases are constants rather than literals in a view**, on this feature's standing rule: the
/// runner has no renderer and no ears, so a string written into a `body` is a string nothing can
/// assert. The mapping from a session's phase to a phrase is the view's — the phase itself is already
/// computed there — while the words themselves are asserted here.
@MainActor
public final class SessionVoice: NSObject {

    /// The base cue phrases. They are short on purpose: a phrase that runs past the phase it describes
    /// talks over the next one, and the pacer's phases are five seconds for half of every cycle.
    public nonisolated static let inhaleCue = "Breathe in"
    public nonisolated static let exhaleCue = "Breathe out, and hum"
    public nonisolated static let tenseSuffix = "tense"
    public nonisolated static let releaseCue = "Let go"
    public nonisolated static let restCue = "Let go. Rest now"
    public nonisolated static let finishCue = "Session complete"

    /// A breath cue **with the length it is to be held for**: *"Breathe in for 5 seconds"*.
    ///
    /// **The phase length belongs in the instruction, not only on the screen.** The pacer's rhythm is
    /// six breaths a minute and its patterns split that differently — 5 in / 5 out, or 4 in / 6 out —
    /// so "breathe in" alone does not say how long, and a reader with their eyes closed has nothing to
    /// pace themselves against. The number comes from the chosen pattern rather than from a constant.
    ///
    /// **Numerals rather than words**, because the utterance reads `5` as "five" and a numeral is one
    /// value to keep in step with the pattern; a spelled-out number would be a second table mapping
    /// 4, 5 and 6 to words.
    public nonisolated static func breathCue(inhaling: Bool, seconds: Int) -> String {
        "\(inhaling ? inhaleCue : exhaleCue) for \(seconds) seconds"
    }

    /// A body-scan cue with its two lengths: the group's instruction, then how long to hold it.
    public nonisolated static func scanTenseCue(
        group: String, instruction: String, seconds: Int
    ) -> String {
        "\(group). \(tenseSuffix) for \(seconds) seconds. \(instruction)."
    }

    /// The release half's cue with its length.
    public nonisolated static func scanReleaseCue(seconds: Int) -> String {
        "\(releaseCue) for \(seconds) seconds."
    }

    /// The `@AppStorage` key both sessions read and the toggle writes. One key, because the two
    /// sessions are one preference: a reader who muted the pacer has muted the voice.
    public nonisolated static let enabledKey = "org.whoopsy.sessionVoiceEnabled"

    /// **Slower than the platform's default**, because the cue is an instruction to follow with the
    /// body rather than a sentence to take in at reading speed. At 0.48 the breath cue ran faster than
    /// the reader could follow it and the phase had already begun while it was still being spoken.
    public nonisolated static let speechRate: Float = 0.40

    /// The best voice this device has installed for `language`, which is the one the reader hears.
    ///
    /// **Ranked by quality, not by identifier.** `AVSpeechSynthesisVoice.speechVoices()` lists every
    /// installed voice in several languages and every tier; the default initialiser hands back the
    /// compact one because it is always present and always small. The reader who has downloaded an
    /// enhanced or premium voice has said what they want to sound like, so the highest tier present
    /// wins — and the compact voice is the fallback rather than the choice.
    nonisolated static func bestVoice(for language: String) -> AVSpeechSynthesisVoice? {
        #if canImport(AVFoundation)
        let prefix = String(language.prefix(2)).lowercased()
        let installed = AVSpeechSynthesisVoice.speechVoices().filter {
            $0.language.lowercased().hasPrefix(prefix)
        }
        let best = installed.max { left, right in
            qualityRank(left.quality) < qualityRank(right.quality)
        }
        return best ?? AVSpeechSynthesisVoice(language: language)
        #else
        return nil
        #endif
    }

    #if canImport(AVFoundation)
    /// A voice tier as a number, so the comparison above reads as one rule rather than three branches
    /// inside a closure. `default` is the compact voice; the two above it are the downloads.
    private nonisolated static func qualityRank(_ quality: AVSpeechSynthesisVoiceQuality) -> Int {
        switch quality {
        case .premium: return 3
        case .enhanced: return 2
        default: return 1
        }
    }
    #endif

    #if canImport(AVFoundation)
    private let synthesizer = AVSpeechSynthesizer()
    private var isConfigured = false
    /// The continuations of cues being spoken, keyed by utterance — what makes `speakAndWait` return
    /// when the voice finishes rather than when it starts.
    private var pending: [ObjectIdentifier: CheckedContinuation<Void, Never>] = [:]
    #endif

    public override init() {
        super.init()
    }

    /// Speaks one cue, queued after any cue already playing.
    ///
    /// **Queued and not interrupting.** The cues are the session's own clock — cutting "breathe out" off
    /// to say "breathe in" would be the one thing the drawing never does — and they are short enough that
    /// a queue does not fall behind at six breaths a minute or at a stage every fifteen seconds.
    public func speak(_ phrase: String) {
        #if canImport(AVFoundation)
        configureIfNeeded()
        synthesizer.speak(Self.utterance(phrase))
        #endif
    }

    /// Speaks one cue and returns when the voice has finished saying it.
    ///
    /// **This is what lets a session wait for its instruction before starting the countdown.** The
    /// reader asked for the cue first and the hold after it — *"let it talk then the countdown starts"*
    /// — and there is no way to know when that is except the synthesizer's own delegate. The wait is
    /// bounded: a cue whose `didFinish` never arrives resumes after `speechTimeout`, so a missing voice
    /// cannot hang a session's clock.
    public func speakAndWait(_ phrase: String) async {
        #if canImport(AVFoundation)
        configureIfNeeded()
        let utterance = Self.utterance(phrase)
        let id = ObjectIdentifier(utterance)
        await withCheckedContinuation { continuation in
            pending[id] = continuation
            synthesizer.speak(utterance)
            // A safety net, not the normal path: the delegate resumes first in every working case.
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: UInt64(Self.speechTimeout * 1_000_000_000))
                self?.resume(id)
            }
        }
        #endif
    }

    /// How long a cue may take before the session stops waiting for it.
    public nonisolated static let speechTimeout: TimeInterval = 8

    /// Stops immediately — on the mute toggle, on a session ending, and on the view leaving.
    public func stop() {
        #if canImport(AVFoundation)
        synthesizer.stopSpeaking(at: .immediate)
        // `didCancel` normally arrives for the utterance in flight; this covers the cases it does not
        // — a suspension mid-cue is the one that matters, because nothing else would ever resume it.
        for id in pending.keys { resume(id) }
        #endif
    }

    #if canImport(AVFoundation)
    private func configureIfNeeded() {
        guard !isConfigured else { return }
        isConfigured = true
        #if os(iOS)
        let session = AVAudioSession.sharedInstance()
        // `.ambient` respects the silent switch and mixes with whatever is playing — `PulseSounder`'s
        // category, for its reason: a session that overrode the ringer would be a surprise in a screen
        // opened from a menu.
        try? session.setCategory(.ambient, mode: .spokenAudio, options: [.mixWithOthers])
        try? session.setActive(true)
        #endif
        synthesizer.delegate = self
    }

    private static func utterance(_ phrase: String) -> AVSpeechUtterance {
        let utterance = AVSpeechUtterance(string: phrase)
        utterance.rate = speechRate
        utterance.voice = bestVoice(for: Locale.current.identifier)
        return utterance
    }

    private func resume(_ id: ObjectIdentifier) {
        pending.removeValue(forKey: id)?.resume()
    }
    #endif
}

#if canImport(AVFoundation)
extension SessionVoice: AVSpeechSynthesizerDelegate {

    /// The delegate methods are `nonisolated` and hop, because the synthesizer calls them from its own
    /// thread while every stored value here is the main actor's.
    public nonisolated func speechSynthesizer(
        _ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance
    ) {
        let id = ObjectIdentifier(utterance)
        Task { @MainActor in self.resume(id) }
    }

    public nonisolated func speechSynthesizer(
        _ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance
    ) {
        let id = ObjectIdentifier(utterance)
        Task { @MainActor in self.resume(id) }
    }
}
#endif

/// The speaker control both sessions draw in their header: on by default, and one tap to mute.
///
/// **`@AppStorage` inside the component rather than two bindings in two views**, because the preference
/// is the install's and the two views already share `SessionVoice.enabledKey`. A reader who silences a
/// session once does not have to silence every session.
public struct SessionVoiceToggle: View {

    @AppStorage(SessionVoice.enabledKey) private var isEnabled = true

    public init() {}

    public var body: some View {
        Button {
            isEnabled.toggle()
        } label: {
            Image(systemName: isEnabled ? "speaker.wave.2.fill" : "speaker.slash.fill")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Theme.textMuted)
                .frame(width: 32, height: 32)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isEnabled ? "Mute voice guidance" : "Turn on voice guidance")
    }
}
