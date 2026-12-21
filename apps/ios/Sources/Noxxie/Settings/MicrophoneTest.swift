import AVFoundation
import Observation

/// Grava e só então reproduz, sem devolver o som do alto-falante ao microfone.
@MainActor
@Observable
final class MicrophoneTest: NSObject, AVAudioRecorderDelegate, AVAudioPlayerDelegate {
    enum Phase { case idle, recording, playing }

    private(set) var phase: Phase = .idle
    var error: String?
    private var recorder: AVAudioRecorder?
    private var player: AVAudioPlayer?
    private var recordingURL: URL?
    private var releaseAudio: (() -> Void)?
    private var playbackVolume: Float = 1

    var level: Double {
        guard let recorder, phase == .recording else { return 0 }
        recorder.updateMeters()
        let decibels = Double(recorder.averagePower(forChannel: 0))
        return min(1, max(0, (decibels + 55) / 55))
    }

    func start(preferences: VoiceAudioPreferences, configure: () throws -> Void, release: @escaping () -> Void) {
        guard phase == .idle else { return }
        error = nil
        releaseAudio = release
        let url = URL.temporaryDirectory.appending(path: "noxxie-mic-\(UUID().uuidString).caf")
        recordingURL = url
        do {
            try configure()
            let sampleRate = AVAudioSession.sharedInstance().sampleRate
            let recorder = try AVAudioRecorder(url: url, settings: [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVSampleRateKey: sampleRate,
                AVNumberOfChannelsKey: 1,
                AVLinearPCMBitDepthKey: 16,
            ])
            recorder.delegate = self
            recorder.isMeteringEnabled = true
            self.recorder = recorder
            apply(preferences)
            guard recorder.record(forDuration: 10) else {
                fail("Não foi possível testar o microfone.")
                return
            }
            phase = .recording
        } catch {
            fail("Não foi possível testar o microfone.")
        }
    }

    func apply(_ preferences: VoiceAudioPreferences) {
        playbackVolume = Float(min(1, preferences.microphone * preferences.output))
        player?.volume = playbackVolume
    }

    func playRecording() {
        guard let recorder, let url = recordingURL, phase == .recording else { return }
        recorder.delegate = nil
        recorder.stop()
        self.recorder = nil
        do {
            guard try AVAudioFile(forReading: url).length > 0 else {
                fail("A gravação está vazia. Tente novamente.")
                return
            }
            let player = try AVAudioPlayer(contentsOf: url)
            player.delegate = self
            player.volume = playbackVolume
            self.player = player
            guard player.play() else {
                fail("Não foi possível reproduzir a gravação.")
                return
            }
            phase = .playing
        } catch {
            fail("Não foi possível reproduzir a gravação.")
        }
    }

    func stop() {
        recorder?.delegate = nil
        recorder?.stop()
        recorder = nil
        player?.delegate = nil
        player?.stop()
        player = nil
        if let recordingURL { try? FileManager.default.removeItem(at: recordingURL) }
        recordingURL = nil
        releaseAudio?()
        releaseAudio = nil
        phase = .idle
    }

    private func fail(_ message: String) {
        stop()
        error = message
    }

    nonisolated func audioRecorderDidFinishRecording(_ recorder: AVAudioRecorder, successfully flag: Bool) {
        recordingFinished(at: recorder.url, successfully: flag)
    }

    nonisolated func audioRecorderEncodeErrorDidOccur(_ recorder: AVAudioRecorder, error: (any Error)?) {
        recordingFinished(at: recorder.url, successfully: false)
    }

    private nonisolated func recordingFinished(at url: URL, successfully: Bool) {
        Task { @MainActor [weak self] in
            guard let self, recorder?.url == url, phase == .recording else { return }
            if successfully { playRecording() } else { fail("Não foi possível testar o microfone.") }
        }
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        playbackFinished(at: player.url, successfully: flag)
    }

    nonisolated func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: (any Error)?) {
        playbackFinished(at: player.url, successfully: false)
    }

    private nonisolated func playbackFinished(at url: URL?, successfully: Bool) {
        Task { @MainActor [weak self] in
            guard let self, recordingURL == url, phase == .playing else { return }
            if successfully { stop() } else { fail("Não foi possível reproduzir a gravação.") }
        }
    }
}
