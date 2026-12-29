import AVFAudio
import Foundation
import Synchronization

/// Plays through the call's existing audio route. Unlike a reply-completion cue, this must
/// never switch the audio session to ambient or take the microphone away from the call.
nonisolated enum VoiceConnectedChime {
    // Confined to AudioWork.queue; retain the player only until both notes finish.
    nonisolated(unsafe) private static var player: AVAudioPlayer?
    nonisolated(unsafe) private static var releaseDelegate: ChimeReleaseDelegate?

    // A disconnect can arrive before the audio queue starts the ready cue.
    private static let generation = Mutex<Int>(0)

    @MainActor private static var canPlay: Bool {
        let session = AudioSessionCoordinator.shared
        #if DEBUG
        if session.simulatedOwners.contains(.conversation) { return false }
        #endif
        return session.owner == .conversation && session.borrower == nil
    }

    @MainActor static func stop() {
        generation.withLock { $0 &+= 1 }
        AudioWork.later { release() }
    }

    private static func release() {
        player?.delegate = nil
        player?.stop()
        player = nil
        releaseDelegate = nil
    }

    /// Hold only the existing call route for the short downward sweep; never reactivate it after release.
    @MainActor static func playEnd() async {
        guard canPlay else { return }
        let duration = await AudioWork.perform { () -> TimeInterval in
            guard AudioSessionCoordinator.isConversationHeld, let data = endData(),
                  let made = try? AVAudioPlayer(data: data), AudioSessionCoordinator.isConversationHeld else { return 0 }
            release()
            player = made
            return made.play() ? made.duration : 0
        }
        if duration > 0 { try? await Task.sleep(for: .seconds(duration)) }
        await AudioWork.perform { release() }
    }

    private static func endData() -> Data? {
        let rate = CompletionCueSynth.sampleRate
        let samples = (0..<Int(rate * 0.19)).map { i -> Float in
            let t = Double(i) / rate
            let sweep = min(t, 0.16)
            let k = log(335.0 / 610.0) / 0.16
            let cycles = 610 * expm1(k * sweep) / k + 335 * (t - sweep)
            let gain = t < 0.009 ? 0.13 * t / 0.009 : 0.13 * pow(0.0001 / 0.13, (t - 0.009) / 0.171)
            return Float(gain * sin(2 * .pi * cycles))
        }
        return CompletionCueSynth.wavData(samples: samples)
    }

    @MainActor static func play() {
        guard canPlay else { return }
        let request = generation.withLock { $0 }
        AudioWork.later {
            // Never reactivate an audio session if the conversation already ended before this chime ran.
            guard AudioSessionCoordinator.isConversationHeld,
                  let url = Bundle.main.url(forResource: "voice-connected", withExtension: "wav") else { return }
            guard let made = try? AVAudioPlayer(contentsOf: url),
                  generation.withLock({ $0 == request }), AudioSessionCoordinator.isConversationHeld else { return }
            release()
            let delegate = ChimeReleaseDelegate { finishedID in
                AudioWork.later {
                    if let current = player, ObjectIdentifier(current) == finishedID {
                        current.delegate = nil
                        player = nil
                        releaseDelegate = nil
                    }
                }
            }
            made.delegate = delegate
            releaseDelegate = delegate
            player = made
            if !made.play() { release() }
        }
    }
}

private nonisolated final class ChimeReleaseDelegate: NSObject, AVAudioPlayerDelegate, @unchecked Sendable {
    private let onDone: (ObjectIdentifier) -> Void
    init(_ onDone: @escaping (ObjectIdentifier) -> Void) { self.onDone = onDone }
    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) { onDone(ObjectIdentifier(player)) }
    func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: (any Error)?) { onDone(ObjectIdentifier(player)) }
}
