import AppKit
import Observation

/// Plays one sound file at a time and knows which one is playing.
@MainActor @Observable final class SoundPlayer: NSObject, NSSoundDelegate {
    private(set) var playing: URL?
    /// The last sound could not be played.
    private(set) var failed: URL?
    @ObservationIgnored private var sound: NSSound?

    func play(_ url: URL) {
        stop()
        let sound = NSSound(contentsOf: url, byReference: true)
        sound?.delegate = self
        guard let sound, sound.play() else { failed = url; return }
        failed = nil
        self.sound = sound
        playing = url
    }

    /// Stops what is playing, or only `url` when it is given.
    func stop(_ url: URL? = nil) {
        guard url == nil || url == playing else { return }
        sound?.delegate = nil
        sound?.stop()
        sound = nil
        playing = nil
    }

    nonisolated func sound(_ sound: NSSound, didFinishPlaying finished: Bool) {
        let id = ObjectIdentifier(sound)
        MainActor.assumeIsolated {
            guard let current = self.sound, ObjectIdentifier(current) == id else { return }
            self.sound = nil
            playing = nil
        }
    }
}
