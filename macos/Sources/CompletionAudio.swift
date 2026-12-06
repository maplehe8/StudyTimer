import AppKit
import Combine

@MainActor
final class CompletionAudio: ObservableObject {
    static let shared = CompletionAudio()
    @Published private(set) var previewing = false
    private var current: NSSound?
    private var previewEnd: Task<Void, Never>?

    func play(_ settings: TimerSettings, preview: Bool = false) {
        stopPreview()
        current?.stop()
        guard settings.sound, settings.volume > 0,
              let sound = NSSound(contentsOf: settings.tone.file, byReference: true) else { return }
        sound.volume = Float(settings.volume)
        current = sound
        guard sound.play(), preview else { return }
        previewing = true
        previewEnd = Task {
            try? await Task.sleep(for: .seconds(min(sound.duration, 3)))
            if !Task.isCancelled { stopPreview() }
        }
    }

    func setVolume(_ volume: Double) {
        current?.volume = Float(volume)
    }

    func silence() {
        stopPreview()
        current?.stop()
    }

    func stopPreview() {
        guard previewing else { return }
        previewEnd?.cancel()
        previewEnd = nil
        current?.stop()
        previewing = false
    }
}
