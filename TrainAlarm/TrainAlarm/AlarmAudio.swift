import AVFoundation
import AudioToolbox

/// Values shared between the app and the real-time audio thread.
private final class ToneState {
    var isAudible = false
    var amplitude: Float = 0.15
    var sampleRate: Double = 48_000
    var sampleIndex = 0
}

/// Handles everything about sound and vibration:
///
/// * Keeps the app alive in the background by playing silence (personal-use trick).
/// * When the alarm rings, plays a beeping tone **only if headphones are connected**.
///   If they aren't (or disconnect mid-alarm), the tone is muted and only vibration remains,
///   so nothing ever plays out of the iPhone speaker.
final class AlarmAudio {
    /// Outputs that count as "headphones". Wired headphones are allowed too,
    /// since they also keep the sound away from other passengers.
    static let headphonePorts: Set<AVAudioSession.Port> = [
        .bluetoothA2DP, .bluetoothLE, .bluetoothHFP, .headphones,
    ]

    static var headphonesConnected: Bool {
        AVAudioSession.sharedInstance().currentRoute.outputs.contains { headphonePorts.contains($0.portType) }
    }

    static var outputName: String {
        AVAudioSession.sharedInstance().currentRoute.outputs.first?.portName ?? "Speaker"
    }

    /// System volume from 0.0 to 1.0.
    static var systemVolume: Float {
        AVAudioSession.sharedInstance().outputVolume
    }

    /// Called on the main thread whenever headphones connect or disconnect.
    var onRouteChanged: (() -> Void)?

    private(set) var isRinging = false

    private let session = AVAudioSession.sharedInstance()
    private let engine = AVAudioEngine()
    private let tone = ToneState()
    private var shouldRun = false
    private var vibrationTimer: Timer?
    private var rampTimer: Timer?
    private var observers: [NSObjectProtocol] = []

    init() {
        // Set the category up front (without activating it, so your music isn't interrupted)
        // so the "headphones connected?" check sees the same route the alarm will use.
        try? session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
        buildAudioGraph()

        let center = NotificationCenter.default
        // queue: nil -> runs immediately on whatever thread posted it, so we can mute fast.
        observers.append(center.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: nil) { [weak self] _ in
            self?.handleRouteChange()
        })
        observers.append(center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
            self?.handleInterruption(note)
        })
        observers.append(center.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self] _ in
            self?.restartEngineIfNeeded()
        })
    }

    deinit {
        observers.forEach { NotificationCenter.default.removeObserver($0) }
    }

    // MARK: - Public controls

    /// Start playing silence so iOS keeps the app running while the phone is locked.
    func startKeepAlive() throws {
        shouldRun = true
        try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
        try session.setActive(true)
        if !engine.isRunning {
            engine.prepare()
            try engine.start()
        }
    }

    /// Start the alarm: beeps in headphones (if connected) plus repeating vibration.
    func startRinging() {
        guard !isRinging else { return }
        isRinging = true
        shouldRun = true

        // Lower (duck) any music you're listening to while the alarm plays.
        try? session.setCategory(.playback, mode: .default, options: [.duckOthers])
        try? session.setActive(true)
        restartEngineIfNeeded()

        tone.sampleIndex = 0
        tone.amplitude = 0.15
        tone.isAudible = Self.headphonesConnected

        AudioServicesPlaySystemSound(kSystemSoundID_Vibrate)
        vibrationTimer?.invalidate()
        vibrationTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { _ in
            AudioServicesPlaySystemSound(kSystemSoundID_Vibrate)
        }

        // Start fairly quiet and get louder, so it's not a shock in your ears.
        rampTimer?.invalidate()
        rampTimer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
            guard let self else { return }
            self.tone.amplitude = min(0.7, self.tone.amplitude + 0.05)
        }
    }

    func stopRinging() {
        isRinging = false
        tone.isAudible = false
        vibrationTimer?.invalidate()
        vibrationTimer = nil
        rampTimer?.invalidate()
        rampTimer = nil
        try? session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
    }

    /// Stop everything and give audio back to other apps.
    func stopAll() {
        stopRinging()
        shouldRun = false
        engine.stop()
        try? session.setActive(false, options: .notifyOthersOnDeactivation)
    }

    // MARK: - Internals

    private func buildAudioGraph() {
        let hardwareRate = engine.outputNode.outputFormat(forBus: 0).sampleRate
        let rate = hardwareRate > 0 ? hardwareRate : 48_000
        tone.sampleRate = rate
        guard let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1) else { return }

        let tone = self.tone
        // This block runs on the real-time audio thread: it writes either silence or
        // a "beep-beep-beep ... pause" pattern at 880 Hz.
        let source = AVAudioSourceNode(format: format) { _, _, frameCount, audioBufferList -> OSStatus in
            let buffers = UnsafeMutableAudioBufferListPointer(audioBufferList)
            let audible = tone.isAudible
            let sampleRate = tone.sampleRate
            let amplitude = tone.amplitude

            for frame in 0..<Int(frameCount) {
                var sample: Float = 0
                if audible {
                    let t = Double(tone.sampleIndex) / sampleRate
                    let position = t.truncatingRemainder(dividingBy: 1.2)
                    let beepOn = position < 0.15
                        || (position >= 0.25 && position < 0.40)
                        || (position >= 0.50 && position < 0.65)
                    if beepOn {
                        sample = amplitude * Float(sin(2.0 * Double.pi * 880.0 * t))
                    }
                    tone.sampleIndex += 1
                }
                for buffer in buffers {
                    buffer.mData?.assumingMemoryBound(to: Float.self)[frame] = sample
                }
            }
            return noErr
        }

        engine.attach(source)
        engine.connect(source, to: engine.mainMixerNode, format: format)
    }

    private func handleRouteChange() {
        // Mute immediately if headphones are gone, before anything else.
        tone.isAudible = isRinging && Self.headphonesConnected
        DispatchQueue.main.async { [weak self] in
            self?.restartEngineIfNeeded()
            self?.onRouteChanged?()
        }
    }

    private func handleInterruption(_ note: Notification) {
        // e.g. a phone call ended: start our audio again.
        guard let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: raw),
              type == .ended else { return }
        restartEngineIfNeeded()
    }

    private func restartEngineIfNeeded() {
        guard shouldRun, !engine.isRunning else { return }
        try? session.setActive(true)
        engine.prepare()
        try? engine.start()
    }
}
