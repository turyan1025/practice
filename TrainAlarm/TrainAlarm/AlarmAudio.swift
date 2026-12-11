import AVFoundation
import AudioToolbox

/// The alarm sounds you can choose from.
enum AlarmSound: String, Codable, CaseIterable, Identifiable {
    case beeps
    case chime
    case rising

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .beeps: return tr("Beeps", "嗶嗶")
        case .chime: return tr("Chime", "叮咚")
        case .rising: return tr("Rising", "漸升")
        }
    }

    fileprivate var patternIndex: Int {
        switch self {
        case .beeps: return 0
        case .chime: return 1
        case .rising: return 2
        }
    }
}

/// Values shared between the app and the real-time audio thread.
private final class ToneState {
    var isAudible = false
    var amplitude: Float = 0.15
    var sampleRate: Double = 48_000
    var sampleIndex = 0
    var phase: Double = 0
    var pattern = 0
}

/// Smooth 6 ms fade in/out so beeps don't click.
private func envelope(_ position: Double, start: Double, end: Double) -> Double {
    guard position >= start, position < end else { return 0 }
    return min(1, (position - start) / 0.006, (end - position) / 0.006)
}

/// For pattern `pattern` at time `t` (seconds since the alarm started):
/// returns the pitch in Hz and the loudness from 0 to 1.
private func alarmVoice(pattern: Int, time t: Double) -> (frequency: Double, gain: Double) {
    switch pattern {
    case 1: // Chime: "ding-dong", then a pause.
        let position = t.truncatingRemainder(dividingBy: 1.8)
        if position < 0.6 {
            return (659.25, envelope(position, start: 0, end: 0.6) * exp(-4 * position))
        }
        if position < 1.4 {
            return (523.25, envelope(position, start: 0.6, end: 1.4) * exp(-4 * (position - 0.6)))
        }
        return (523.25, 0)
    case 2: // Rising: a sweep from low to high, then a short gap.
        let position = t.truncatingRemainder(dividingBy: 1.3)
        return (500 + 700 * min(position, 1), envelope(position, start: 0, end: 1.0))
    default: // Beeps: beep-beep-beep, pause.
        let position = t.truncatingRemainder(dividingBy: 1.2)
        let gain = envelope(position, start: 0, end: 0.15)
            + envelope(position, start: 0.25, end: 0.40)
            + envelope(position, start: 0.50, end: 0.65)
        return (880, gain)
    }
}

/// Handles everything about sound and vibration:
///
/// * Keeps the app alive in the background by playing silence (personal-use trick).
/// * When the alarm rings, plays the chosen sound **only if headphones are connected**.
///   If they aren't (or disconnect mid-alarm), the sound is muted and only vibration remains,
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
    private(set) var isPreviewing = false

    private let session = AVAudioSession.sharedInstance()
    private let engine = AVAudioEngine()
    private let tone = ToneState()
    private var shouldRun = false
    private var maxAmplitude: Float = 0.7
    private var vibrationTimer: Timer?
    private var vibrationStep = 0
    /// One buzz lasts about 0.4 s, so buzzes 0.5 s apart feel almost continuous.
    private static let buzzInterval: TimeInterval = 0.5
    private static let buzzesPerBurst = 3
    /// Steps in one cycle: 3 buzzes, then 1 step (0.5 s) of rest.
    private static let patternLength = 4
    private var rampTimer: Timer?
    private var routeCheckTimer: Timer?
    private var previewEnd: DispatchWorkItem?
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

    /// Start the alarm: sound in headphones (if connected) plus repeating vibration.
    /// `loudness` is 0.3...1.0 and caps how loud the sound gets.
    func startRinging(sound: AlarmSound, loudness: Double) {
        guard !isRinging else { return }
        cancelPreview()
        isRinging = true
        shouldRun = true

        // Lower (duck) any music you're listening to while the alarm plays.
        try? session.setCategory(.playback, mode: .default, options: [.duckOthers])
        try? session.setActive(true)
        restartEngineIfNeeded()

        maxAmplitude = Float(0.9 * min(max(loudness, 0.3), 1.0))
        tone.pattern = sound.patternIndex
        tone.sampleIndex = 0
        tone.phase = 0
        tone.amplitude = min(0.15, maxAmplitude)
        tone.isAudible = Self.headphonesConnected

        // A strong pattern: three buzzes back to back, a short pause, repeat.
        // (Apps can't make the iPhone's vibration motor stronger, only longer.)
        AudioServicesPlaySystemSound(kSystemSoundID_Vibrate)
        vibrationStep = 1
        vibrationTimer?.invalidate()
        vibrationTimer = Timer.scheduledTimer(withTimeInterval: Self.buzzInterval, repeats: true) { [weak self] _ in
            guard let self else { return }
            if self.vibrationStep % Self.patternLength < Self.buzzesPerBurst {
                AudioServicesPlaySystemSound(kSystemSoundID_Vibrate)
            }
            self.vibrationStep += 1
        }

        // Start fairly quiet and get louder, so it's not a shock in your ears.
        rampTimer?.invalidate()
        rampTimer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
            guard let self else { return }
            self.tone.amplitude = min(self.maxAmplitude, self.tone.amplitude + 0.05)
        }

        // Double-check the route 4 times a second, in case a route-change notice is late.
        routeCheckTimer?.invalidate()
        routeCheckTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            guard let self, self.isRinging else { return }
            let connected = Self.headphonesConnected
            if self.tone.isAudible && !connected { self.tone.isAudible = false }
            if !self.tone.isAudible && connected { self.tone.isAudible = true }
        }
    }

    func stopRinging() {
        isRinging = false
        tone.isAudible = false
        vibrationTimer?.invalidate()
        vibrationTimer = nil
        rampTimer?.invalidate()
        rampTimer = nil
        routeCheckTimer?.invalidate()
        routeCheckTimer = nil
        try? session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
    }

    /// Stop everything and give audio back to other apps.
    func stopAll() {
        stopRinging()
        cancelPreview()
        shouldRun = false
        engine.stop()
        try? session.setActive(false, options: .notifyOthersOnDeactivation)
    }

    /// Plays 3 seconds of `sound` in headphones. Returns false (and plays nothing)
    /// if no headphones are connected or the alarm is already active.
    func preview(sound: AlarmSound, loudness: Double) -> Bool {
        guard !isRinging, !shouldRun, Self.headphonesConnected else { return false }
        do {
            try startKeepAlive()
        } catch {
            return false
        }
        isPreviewing = true
        tone.pattern = sound.patternIndex
        tone.sampleIndex = 0
        tone.phase = 0
        tone.amplitude = Float(0.9 * min(max(loudness, 0.3), 1.0))
        tone.isAudible = true

        let work = DispatchWorkItem { [weak self] in
            self?.finishPreview()
        }
        previewEnd = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 3, execute: work)
        return true
    }

    // MARK: - Internals

    private func cancelPreview() {
        previewEnd?.cancel()
        previewEnd = nil
        if isPreviewing {
            isPreviewing = false
            tone.isAudible = false
        }
    }

    private func finishPreview() {
        previewEnd = nil
        guard isPreviewing else { return }
        isPreviewing = false
        tone.isAudible = false
        if !isRinging {
            shouldRun = false
            engine.stop()
            try? session.setActive(false, options: .notifyOthersOnDeactivation)
        }
    }

    private func buildAudioGraph() {
        let hardwareRate = engine.outputNode.outputFormat(forBus: 0).sampleRate
        let rate = hardwareRate > 0 ? hardwareRate : 48_000
        tone.sampleRate = rate
        guard let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1) else { return }

        let tone = self.tone
        // This block runs on the real-time audio thread: it writes silence, or the alarm sound.
        let source = AVAudioSourceNode(format: format) { _, _, frameCount, audioBufferList -> OSStatus in
            let buffers = UnsafeMutableAudioBufferListPointer(audioBufferList)
            let audible = tone.isAudible
            let sampleRate = tone.sampleRate
            let amplitude = tone.amplitude
            let pattern = tone.pattern

            for frame in 0..<Int(frameCount) {
                var sample: Float = 0
                if audible {
                    let t = Double(tone.sampleIndex) / sampleRate
                    let voice = alarmVoice(pattern: pattern, time: t)
                    tone.phase += 2.0 * Double.pi * voice.frequency / sampleRate
                    if tone.phase > 2.0 * Double.pi { tone.phase -= 2.0 * Double.pi }
                    sample = amplitude * Float(voice.gain * sin(tone.phase))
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
        let connected = Self.headphonesConnected
        if !connected && tone.isAudible {
            // Headphones gone: mute and briefly pause output right away, before anything else,
            // to keep the speaker silent. The engine restarts (silently) just after.
            tone.isAudible = false
            engine.pause()
        } else if connected && isRinging {
            tone.isAudible = true
        }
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
