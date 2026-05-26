import AVFoundation
import SwiftUI

@main
struct MetrolistApp: App {
    init() {
        // Activate the audio session ASAP so the WKWebView audio later inherits
        // a "playback" session that's allowed to keep playing while backgrounded.
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .default, policy: .longFormAudio)
            try session.setActive(true)
        } catch {
            print("[MetrolistApp] audio session setup failed: \(error.localizedDescription)")
        }
        // Anchor the audio session with a silent looping player so iOS keeps the
        // WKWebView's media playback alive across foreground/background transitions.
        SilentAudioAnchor.shared.start()
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
        }
    }
}

/// Plays a silent ~1 s WAV on infinite loop to keep the AVAudioSession alive.
/// Required because WKWebView audio gets suspended in background unless the
/// process is actively producing audio through the shared session.
final class SilentAudioAnchor {
    static let shared = SilentAudioAnchor()
    private var player: AVAudioPlayer?
    private var started = false

    func start() {
        guard !started else { return }
        started = true
        do {
            let url = try makeSilentWav()
            let p = try AVAudioPlayer(contentsOf: url)
            p.numberOfLoops = -1
            p.volume = 0
            p.prepareToPlay()
            p.play()
            self.player = p
        } catch {
            print("[MetrolistApp] silent anchor failed: \(error.localizedDescription)")
        }
    }

    private func makeSilentWav() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("metrolist-silence.wav")
        if FileManager.default.fileExists(atPath: url.path) { return url }
        let sampleRate = 44_100.0
        let duration = 1.0
        let frameCount = AVAudioFrameCount(sampleRate * duration)
        guard let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount) else {
            throw NSError(domain: "Metrolist.SilentAnchor", code: -1, userInfo: nil)
        }
        buffer.frameLength = frameCount
        // PCM buffer initialized to zeros (silence).
        let file = try AVAudioFile(forWriting: url, settings: format.settings)
        try file.write(from: buffer)
        return url
    }
}
