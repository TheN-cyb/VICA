import AVFoundation
import MediaPlayer
import UIKit
import Combine

enum RepeatMode: Int {
    case off = 0
    case all = 1
    case one = 2

    var icon: String {
        switch self {
        case .off, .all: return "repeat"
        case .one: return "repeat.1"
        }
    }
}

/// Separate object for frequently changing playback position,
/// so only views showing progress refresh every tick.
final class PlaybackClock: ObservableObject {
    @Published var time: Double = 0
}

struct EQPreset: Identifiable, Hashable {
    var id: String { name }
    let name: String
    let gains: [Float]

    static let all: [EQPreset] = [
        EQPreset(name: "Düz", gains: [0, 0, 0, 0, 0, 0, 0, 0, 0, 0]),
        EQPreset(name: "Bas Güçlendirme", gains: [7, 6, 5, 3, 1, 0, 0, 0, 0, 0]),
        EQPreset(name: "Süper Bas", gains: [10, 9, 7, 4, 1, -1, -1, 0, 0, 0]),
        EQPreset(name: "Tiz Güçlendirme", gains: [0, 0, 0, 0, 0, 1, 3, 5, 6, 7]),
        EQPreset(name: "Vokal", gains: [-2, -2, -1, 1, 4, 5, 4, 2, 0, -1]),
        EQPreset(name: "Pop", gains: [-1, 1, 3, 4, 3, 0, -1, -1, 1, 2]),
        EQPreset(name: "Rock", gains: [5, 4, 2, -1, -2, -1, 2, 4, 5, 5]),
        EQPreset(name: "Hip-Hop", gains: [6, 5, 2, 3, -1, -1, 1, 0, 2, 3]),
        EQPreset(name: "Elektronik", gains: [5, 4, 1, 0, -2, 2, 1, 2, 5, 6]),
        EQPreset(name: "Akustik", gains: [4, 4, 3, 1, 2, 2, 3, 3, 3, 2]),
        EQPreset(name: "Klasik", gains: [4, 3, 3, 2, -1, -1, 0, 2, 3, 4]),
        EQPreset(name: "Caz", gains: [3, 2, 1, 2, -2, -2, 0, 1, 3, 4]),
        EQPreset(name: "Gece Modu", gains: [-3, -2, -1, 0, 1, 1, 0, -2, -4, -6]),
        EQPreset(name: "Kulaklık", gains: [3, 2, 0, -1, 0, 1, 2, 3, 2, 1])
    ]
}

private struct SavedPlaybackState: Codable {
    let queueIDs: [UUID]
    let currentIndex: Int
    let time: Double
    let shuffleEnabled: Bool
}

final class AudioPlayer: ObservableObject {
    static let shared = AudioPlayer()
    static let eqFrequencies: [Float] = [32, 64, 125, 250, 500, 1000, 2000, 4000, 8000, 16000]

    let clock = PlaybackClock()

    @Published private(set) var currentSong: Song?
    @Published private(set) var isPlaying = false
    @Published private(set) var duration: Double = 0
    @Published private(set) var queue: [Song] = []
    @Published private(set) var currentIndex: Int = 0
    @Published private(set) var shuffleEnabled = false
    @Published var repeatMode: RepeatMode = .off {
        didSet { UserDefaults.standard.set(repeatMode.rawValue, forKey: "repeatMode") }
    }
    @Published var rate: Float = 1.0 {
        didSet {
            timePitch.rate = rate
            updateNowPlaying()
        }
    }
    @Published var pitch: Float = 0 {
        didSet { timePitch.pitch = pitch }
    }
    @Published var eqEnabled: Bool {
        didSet {
            eq.bypass = !eqEnabled
            UserDefaults.standard.set(eqEnabled, forKey: "eqEnabled")
        }
    }
    @Published var eqGains: [Float] {
        didSet {
            applyEQ()
            UserDefaults.standard.set(eqGains.map { Double($0) }, forKey: "eqGains")
        }
    }
    @Published var eqPreset: String {
        didSet { UserDefaults.standard.set(eqPreset, forKey: "eqPreset") }
    }
    @Published var preampGain: Float {
        didSet {
            eq.globalGain = preampGain
            UserDefaults.standard.set(Double(preampGain), forKey: "preampGain")
        }
    }

    // MARK: - 8D Audio, Reverb & Stereo Balance
    @Published var eightDEnabled: Bool {
        didSet {
            UserDefaults.standard.set(eightDEnabled, forKey: "eightDEnabled")
            updateSpatialNodes()
            updateEightDTimer()
        }
    }
    @Published var eightDSpeed: EightDSpeed {
        didSet {
            UserDefaults.standard.set(eightDSpeed.rawValue, forKey: "eightDSpeed")
        }
    }
    @Published var reverbEnabled: Bool {
        didSet {
            UserDefaults.standard.set(reverbEnabled, forKey: "reverbEnabled")
            updateSpatialNodes()
        }
    }
    @Published var reverbWetDry: Float {
        didSet {
            UserDefaults.standard.set(Double(reverbWetDry), forKey: "reverbWetDry")
            updateSpatialNodes()
        }
    }
    @Published var reverbStyle: ReverbStyle {
        didSet {
            UserDefaults.standard.set(reverbStyle.rawValue, forKey: "reverbStyle")
            applyReverbPreset()
        }
    }
    @Published var stereoBalance: Float {
        didSet {
            UserDefaults.standard.set(Double(stereoBalance), forKey: "stereoBalance")
            if !eightDEnabled {
                pannerMixer.pan = stereoBalance
            }
        }
    }

    // MARK: - Headphone & Audio Output
    @Published private(set) var outputRouteName: String = "iPhone Hoparlörü"
    @Published private(set) var outputRouteIcon: String = "speaker.wave.2.fill"
    @Published private(set) var isHeadphonesConnected: Bool = false
    @Published var pauseOnHeadphoneDisconnect: Bool {
        didSet { UserDefaults.standard.set(pauseOnHeadphoneDisconnect, forKey: "pauseOnHeadphoneDisconnect") }
    }

    // MARK: - A-B Loop
    @Published var loopA: Double?
    @Published var loopB: Double?

    // MARK: - Sleep Timer
    @Published private(set) var sleepTimerEnd: Date?
    @Published var sleepAtEndOfTrack = false
    @Published var sleepFadeOut: Bool {
        didSet { UserDefaults.standard.set(sleepFadeOut, forKey: "sleepFadeOut") }
    }
    @Published var errorMessage: String?

    var hasActiveEffects: Bool {
        eightDEnabled || reverbEnabled || rate != 1.0 || pitch != 0 || abs(stereoBalance) > 0.01 || loopA != nil
    }

    var currentTime: Double { clock.time }
    var upNext: [Song] {
        guard currentIndex + 1 < queue.count else { return [] }
        return Array(queue[(currentIndex + 1)...])
    }

    private let engine = AVAudioEngine()
    private let playerNode = AVAudioPlayerNode()
    private let timePitch = AVAudioUnitTimePitch()
    private let eq = AVAudioUnitEQ(numberOfBands: 10)
    private let preMixer = AVAudioMixerNode()
    private let reverb = AVAudioUnitReverb()
    private let pannerMixer = AVAudioMixerNode()

    private var audioFile: AVAudioFile?
    private var connectedFormat: AVAudioFormat?
    private var seekOffsetFrames: AVAudioFramePosition = 0
    private var scheduleToken = 0
    private var originalQueue: [Song] = []
    private var tickTimer: Timer?
    private var eightDTimer: Timer?
    private var eightDPhase: Double = 0
    private var sleepTimer: Timer?
    private var sleepFadeTimer: Timer?
    private var idleStopWorkItem: DispatchWorkItem?
    private var isInBackground = false
    private var observers: [NSObjectProtocol] = []
    private var nowPlayingArtwork: (String, MPMediaItemArtwork)?
    private let playbackStateURL = FileLocations.appSupport.appendingPathComponent("playback_state.json")

    private init() {
        let d = UserDefaults.standard
        eqEnabled = d.object(forKey: "eqEnabled") as? Bool ?? false
        let savedGains = (d.array(forKey: "eqGains") as? [Double])?.map { Float($0) }
        eqGains = (savedGains?.count == 10 ? savedGains : nil) ?? Array(repeating: 0, count: 10)
        eqPreset = d.string(forKey: "eqPreset") ?? "Düz"
        preampGain = Float(d.double(forKey: "preampGain"))
        repeatMode = RepeatMode(rawValue: d.integer(forKey: "repeatMode")) ?? .off
        eightDEnabled = d.bool(forKey: "eightDEnabled")
        eightDSpeed = EightDSpeed(rawValue: d.string(forKey: "eightDSpeed") ?? "") ?? .normal
        reverbEnabled = d.bool(forKey: "reverbEnabled")
        let savedWet = d.object(forKey: "reverbWetDry") as? Double ?? 28
        reverbWetDry = Float(savedWet)
        reverbStyle = ReverbStyle(rawValue: d.integer(forKey: "reverbStyle")) ?? .hall
        stereoBalance = Float(d.double(forKey: "stereoBalance"))
        pauseOnHeadphoneDisconnect = d.object(forKey: "pauseOnHeadphoneDisconnect") as? Bool ?? true
        sleepFadeOut = d.object(forKey: "sleepFadeOut") as? Bool ?? true

        setupEngine()
        setupSession()
        updateOutputRoute()
        setupRemoteCommands()
        setupObservers()
        restorePlaybackState()
    }

    // MARK: - Setup

    private func setupEngine() {
        engine.attach(playerNode)
        engine.attach(timePitch)
        engine.attach(eq)
        engine.attach(preMixer)
        engine.attach(reverb)
        engine.attach(pannerMixer)

        for (i, band) in eq.bands.enumerated() {
            band.filterType = .parametric
            band.frequency = AudioPlayer.eqFrequencies[i]
            band.bandwidth = 1.0
            band.gain = eqGains[i]
            band.bypass = false
        }
        eq.globalGain = preampGain
        eq.bypass = !eqEnabled
        timePitch.rate = rate
        timePitch.pitch = pitch
        applyReverbPreset()
        updateSpatialNodes()
    }

    private func setupSession() {
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playback, mode: .default, options: [])
            try session.setActive(true)
        } catch {
            // Will retry when playback actually starts.
        }
        UIApplication.shared.beginReceivingRemoteControlEvents()
    }

    private func setupRemoteCommands() {
        let center = MPRemoteCommandCenter.shared()
        center.playCommand.isEnabled = true
        center.playCommand.addTarget { [weak self] _ in
            self?.play()
            return .success
        }
        center.pauseCommand.isEnabled = true
        center.pauseCommand.addTarget { [weak self] _ in
            self?.pause()
            return .success
        }
        center.togglePlayPauseCommand.isEnabled = true
        center.togglePlayPauseCommand.addTarget { [weak self] _ in
            self?.togglePlayPause()
            return .success
        }
        center.nextTrackCommand.isEnabled = true
        center.nextTrackCommand.addTarget { [weak self] _ in
            self?.next()
            return .success
        }
        center.previousTrackCommand.isEnabled = true
        center.previousTrackCommand.addTarget { [weak self] _ in
            self?.previous()
            return .success
        }
        center.changePlaybackPositionCommand.isEnabled = true
        center.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let e = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            self?.seek(to: e.positionTime)
            return .success
        }
        center.likeCommand.isEnabled = true
        center.likeCommand.localizedTitle = "Favorilere Ekle"
        center.likeCommand.addTarget { [weak self] _ in
            guard let song = self?.currentSong else { return .noActionableNowPlayingItem }
            LibraryStore.shared.toggleFavorite(song.id)
            return .success
        }
    }

    private func setupObservers() {
        let nc = NotificationCenter.default
        observers.append(nc.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
            self?.handleInterruption(note)
        })
        observers.append(nc.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] note in
            guard let self = self else { return }
            self.updateOutputRoute()
            guard let raw = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
                  let reason = AVAudioSession.RouteChangeReason(rawValue: raw) else { return }
            if reason == .oldDeviceUnavailable && self.pauseOnHeadphoneDisconnect {
                self.pause()
            }
        })
        observers.append(nc.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self] _ in
            guard let self = self else { return }
            let wasPlaying = self.isPlaying
            self.connectedFormat = nil
            if wasPlaying, let file = self.audioFile {
                self.connect(format: file.processingFormat)
                self.reschedule(at: self.clock.time, play: true)
            }
        })
        observers.append(nc.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self = self else { return }
            self.isInBackground = true
            self.updateTickTimer()
            self.savePlaybackState()
            if !self.isPlaying {
                self.sleepEngineImmediately()
            }
        })
        observers.append(nc.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self = self else { return }
            self.isInBackground = false
            self.updateOutputRoute()
            if self.isPlaying {
                self.clock.time = self.computeTime()
            }
            self.updateTickTimer()
        })
    }

    private func updateOutputRoute() {
        let outputs = AVAudioSession.sharedInstance().currentRoute.outputs
        guard let port = outputs.first else {
            outputRouteName = "iPhone Hoparlörü"
            outputRouteIcon = "speaker.wave.2.fill"
            isHeadphonesConnected = false
            return
        }
        switch port.portType {
        case .bluetoothA2DP, .bluetoothHFP, .bluetoothLE:
            outputRouteName = port.portName.isEmpty ? "Bluetooth Kulaklık" : port.portName
            outputRouteIcon = port.portName.lowercased().contains("airpod") ? "airpodspro" : "headphones"
            isHeadphonesConnected = true
        case .headphones:
            outputRouteName = port.portName.isEmpty ? "Kablolu Kulaklık" : port.portName
            outputRouteIcon = "headphones"
            isHeadphonesConnected = true
        case .airPlay:
            outputRouteName = port.portName.isEmpty ? "AirPlay" : port.portName
            outputRouteIcon = "airplayaudio"
            isHeadphonesConnected = false
        case .carAudio:
            outputRouteName = port.portName.isEmpty ? "Araç Sesi" : port.portName
            outputRouteIcon = "car.fill"
            isHeadphonesConnected = false
        case .usbAudio:
            outputRouteName = port.portName.isEmpty ? "USB Ses" : port.portName
            outputRouteIcon = "headphones"
            isHeadphonesConnected = true
        default:
            outputRouteName = "iPhone Hoparlörü"
            outputRouteIcon = "speaker.wave.2.fill"
            isHeadphonesConnected = false
        }
    }

    private func handleInterruption(_ note: Notification) {
        guard let info = note.userInfo,
              let raw = info[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
        switch type {
        case .began:
            if isPlaying {
                clock.time = computeTime()
                playerNode.pause()
                isPlaying = false
                updateTickTimer()
                updateEightDTimer()
                updateNowPlaying()
            }
        case .ended:
            if let optRaw = info[AVAudioSessionInterruptionOptionKey] as? UInt,
               AVAudioSession.InterruptionOptions(rawValue: optRaw).contains(.shouldResume) {
                try? AVAudioSession.sharedInstance().setActive(true)
                reschedule(at: clock.time, play: true)
            }
        @unknown default:
            break
        }
    }

    // MARK: - 8D & Spatial Audio Helpers

    private func applyReverbPreset() {
        switch reverbStyle {
        case .room: reverb.loadFactoryPreset(.mediumRoom)
        case .hall: reverb.loadFactoryPreset(.largeHall)
        case .cathedral: reverb.loadFactoryPreset(.cathedral)
        case .plate: reverb.loadFactoryPreset(.plate)
        }
    }

    private func updateSpatialNodes() {
        if eightDEnabled {
            reverb.bypass = false
            // Gentle ambient hall makes 8D sound genuinely spatial instead of raw left-right ping-pong
            reverb.wetDryMix = reverbEnabled ? max(reverbWetDry, 22) : 22
        } else {
            reverb.bypass = false
            reverb.wetDryMix = reverbEnabled ? reverbWetDry : 0
            pannerMixer.pan = stereoBalance
            pannerMixer.outputVolume = 1.0
        }
    }

    private func updateTickTimer() {
        let needsTick = isPlaying && (!isInBackground || (loopA != nil && loopB != nil))
        if needsTick {
            if tickTimer == nil {
                let timer = Timer(timeInterval: isInBackground ? 0.5 : 0.25, repeats: true) { [weak self] _ in
                    self?.tick()
                }
                RunLoop.main.add(timer, forMode: .common)
                tickTimer = timer
            }
        } else {
            tickTimer?.invalidate()
            tickTimer = nil
        }
    }

    private func updateEightDTimer() {
        if isPlaying && eightDEnabled {
            if eightDTimer == nil {
                // 20 Hz updates two floats directly on AVAudioMixerNode -> zero UI redraws, <0.5% CPU
                let timer = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in
                    guard let self = self, self.isPlaying, self.eightDEnabled else { return }
                    self.eightDPhase += 0.05 * self.eightDSpeed.angularSpeed
                    if self.eightDPhase > .pi * 2 { self.eightDPhase -= .pi * 2 }
                    self.pannerMixer.pan = Float(sin(self.eightDPhase)) * 0.92
                    // Subtle front/back distance modulation for 360° illusion
                    self.pannerMixer.outputVolume = Float(0.86 + 0.14 * cos(self.eightDPhase))
                }
                RunLoop.main.add(timer, forMode: .common)
                eightDTimer = timer
            }
        } else {
            eightDTimer?.invalidate()
            eightDTimer = nil
            if !eightDEnabled {
                pannerMixer.pan = stereoBalance
                pannerMixer.outputVolume = 1.0
            }
        }
    }

    private func scheduleIdleEngineSleep() {
        idleStopWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self = self, !self.isPlaying else { return }
            self.sleepEngineImmediately()
        }
        idleStopWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 4.0, execute: work)
    }

    private func sleepEngineImmediately() {
        idleStopWorkItem?.cancel()
        idleStopWorkItem = nil
        if engine.isRunning && !isPlaying {
            engine.pause()
        }
    }

    // MARK: - Engine helpers

    private func connect(format: AVAudioFormat) {
        if let current = connectedFormat,
           current.sampleRate == format.sampleRate,
           current.channelCount == format.channelCount {
            return
        }
        let wasRunning = engine.isRunning
        if wasRunning { engine.stop() }
        engine.disconnectNodeOutput(playerNode)
        engine.disconnectNodeOutput(timePitch)
        engine.disconnectNodeOutput(eq)
        engine.disconnectNodeOutput(preMixer)
        engine.disconnectNodeOutput(reverb)
        engine.disconnectNodeOutput(pannerMixer)

        let stereoFormat = AVAudioFormat(standardFormatWithSampleRate: format.sampleRate, channels: 2) ?? format
        engine.connect(playerNode, to: timePitch, format: format)
        engine.connect(timePitch, to: eq, format: format)
        engine.connect(eq, to: preMixer, format: format)
        engine.connect(preMixer, to: reverb, format: stereoFormat)
        engine.connect(reverb, to: pannerMixer, format: stereoFormat)
        engine.connect(pannerMixer, to: engine.mainMixerNode, format: stereoFormat)
        connectedFormat = format
        updateSpatialNodes()
    }

    private func startEngineIfNeeded() throws {
        idleStopWorkItem?.cancel()
        idleStopWorkItem = nil
        if !engine.isRunning {
            let session = AVAudioSession.sharedInstance()
            try? session.setCategory(.playback, mode: .default, options: [])
            try? session.setActive(true)
            engine.prepare()
            try engine.start()
        }
        engine.mainMixerNode.outputVolume = 1.0
    }

    private func schedule(from frame: AVAudioFramePosition) {
        guard let file = audioFile else { return }
        let start = max(0, min(frame, file.length))
        seekOffsetFrames = start
        let remaining = file.length - start
        scheduleToken += 1
        let token = scheduleToken
        guard remaining > 0 else {
            DispatchQueue.main.async { [weak self] in
                guard let self = self, token == self.scheduleToken else { return }
                self.trackDidFinish()
            }
            return
        }
        playerNode.scheduleSegment(file, startingFrame: start, frameCount: AVAudioFrameCount(remaining), at: nil, completionCallbackType: .dataPlayedBack) { [weak self] _ in
            DispatchQueue.main.async {
                guard let self = self, token == self.scheduleToken else { return }
                self.trackDidFinish()
            }
        }
    }

    private func reschedule(at time: Double, play shouldPlay: Bool) {
        guard let file = audioFile else { return }
        if connectedFormat == nil {
            connect(format: file.processingFormat)
        }
        if shouldPlay {
            do {
                try startEngineIfNeeded()
            } catch {
                errorMessage = "Ses motoru başlatılamadı"
                return
            }
        }
        scheduleToken += 1
        playerNode.stop()
        schedule(from: AVAudioFramePosition(time * file.processingFormat.sampleRate))
        if shouldPlay {
            playerNode.play()
        }
        isPlaying = shouldPlay
        clock.time = time
        updateTickTimer()
        updateEightDTimer()
        if !shouldPlay { scheduleIdleEngineSleep() }
        updateNowPlaying()
    }

    private func computeTime() -> Double {
        guard let file = audioFile else { return clock.time }
        let sampleRate = file.processingFormat.sampleRate
        guard sampleRate > 0 else { return 0 }
        if let nodeTime = playerNode.lastRenderTime,
           nodeTime.isSampleTimeValid,
           let playerTime = playerNode.playerTime(forNodeTime: nodeTime),
           playerTime.sampleTime >= 0 {
            let t = Double(seekOffsetFrames + playerTime.sampleTime) / sampleRate
            if t.isFinite {
                return min(max(0, t), duration)
            }
        }
        return min(max(0, Double(seekOffsetFrames) / sampleRate), duration)
    }

    private func tick() {
        guard isPlaying else { return }
        let t = computeTime()
        if !isInBackground {
            clock.time = t
        }
        // A-B Loop check
        if let a = loopA, let b = loopB, b > a + 0.5, t >= b {
            reschedule(at: a, play: true)
            return
        }
        if let end = sleepTimerEnd, Date() >= end {
            cancelSleepTimer()
            pause()
        }
    }

    private func applyEQ() {
        for (i, band) in eq.bands.enumerated() where i < eqGains.count {
            band.gain = eqGains[i]
        }
    }

    // MARK: - Loading

    private func load(_ song: Song, autoplay: Bool, startTime: Double = 0, countAsPlay: Bool = true) {
        let bgTask = UIApplication.shared.beginBackgroundTask(withName: "VICA-TrackSwitch", expirationHandler: nil)
        defer {
            if bgTask != .invalid {
                UIApplication.shared.endBackgroundTask(bgTask)
            }
        }

        clearLoop()
        scheduleToken += 1
        playerNode.stop()
        do {
            let file = try AVAudioFile(forReading: song.fileURL)
            let format = file.processingFormat
            connect(format: format)
            audioFile = file
            currentSong = song
            duration = Double(file.length) / format.sampleRate
            let clampedStart = min(max(0, startTime), max(0, duration - 1))
            clock.time = clampedStart
            if autoplay {
                try startEngineIfNeeded()
                schedule(from: AVAudioFramePosition(clampedStart * format.sampleRate))
                playerNode.play()
                isPlaying = true
            } else {
                schedule(from: AVAudioFramePosition(clampedStart * format.sampleRate))
                isPlaying = false
                scheduleIdleEngineSleep()
            }
            if countAsPlay {
                LibraryStore.shared.markPlayed(song.id)
            }
            updateTickTimer()
            updateEightDTimer()
            updateNowPlaying()
            savePlaybackState()
        } catch {
            audioFile = nil
            currentSong = song
            isPlaying = false
            updateTickTimer()
            updateEightDTimer()
            errorMessage = "\"\(song.title)\" çalınamadı. Dosya bozuk veya desteklenmiyor olabilir."
            updateNowPlaying()
        }
    }

    // MARK: - Public controls

    func play(songs: [Song], startAt index: Int = 0) {
        guard !songs.isEmpty else { return }
        let safeIndex = min(max(0, index), songs.count - 1)
        originalQueue = songs
        if shuffleEnabled {
            var rest = songs
            let first = rest.remove(at: safeIndex)
            queue = [first] + rest.shuffled()
            currentIndex = 0
        } else {
            queue = songs
            currentIndex = safeIndex
        }
        load(queue[currentIndex], autoplay: true)
    }

    func play(song: Song, in songs: [Song]) {
        let index = songs.firstIndex(where: { $0.id == song.id }) ?? 0
        play(songs: songs.isEmpty ? [song] : songs, startAt: index)
    }

    func shufflePlay(_ songs: [Song]) {
        guard !songs.isEmpty else { return }
        shuffleEnabled = true
        play(songs: songs, startAt: Int.random(in: 0..<songs.count))
    }

    func play() {
        guard let song = currentSong else { return }
        if audioFile == nil {
            load(song, autoplay: true, startTime: clock.time)
            return
        }
        if connectedFormat == nil, let file = audioFile {
            connect(format: file.processingFormat)
        }
        do {
            try startEngineIfNeeded()
        } catch {
            errorMessage = "Ses motoru başlatılamadı"
            return
        }
        if clock.time >= duration - 0.05 {
            reschedule(at: 0, play: true)
            return
        }
        if !playerNode.isPlaying {
            // If engine was stopped/paused for battery saving, reschedule cleanly at saved time
            reschedule(at: clock.time, play: true)
            return
        }
        isPlaying = true
        updateTickTimer()
        updateEightDTimer()
        updateNowPlaying()
    }

    func pause() {
        guard isPlaying else { return }
        clock.time = computeTime()
        playerNode.pause()
        isPlaying = false
        updateTickTimer()
        updateEightDTimer()
        scheduleIdleEngineSleep()
        updateNowPlaying()
        savePlaybackState()
    }

    func togglePlayPause() {
        isPlaying ? pause() : play()
        Haptics.light()
    }

    func seek(to time: Double) {
        let t = min(max(0, time), max(0, duration - 0.1))
        reschedule(at: t, play: isPlaying)
    }

    func skip(by seconds: Double) {
        seek(to: computeTime() + seconds)
    }

    func next() {
        guard !queue.isEmpty else { return }
        if currentIndex + 1 < queue.count {
            currentIndex += 1
            load(queue[currentIndex], autoplay: true)
        } else if repeatMode != .off {
            currentIndex = 0
            load(queue[currentIndex], autoplay: true)
        } else {
            currentIndex = 0
            load(queue[0], autoplay: false, countAsPlay: false)
        }
    }

    func previous() {
        guard !queue.isEmpty else { return }
        if computeTime() > 3 {
            seek(to: 0)
            return
        }
        if currentIndex > 0 {
            currentIndex -= 1
        } else if repeatMode == .all {
            currentIndex = queue.count - 1
        } else {
            seek(to: 0)
            return
        }
        load(queue[currentIndex], autoplay: true)
    }

    private func trackDidFinish() {
        if sleepAtEndOfTrack {
            sleepAtEndOfTrack = false
            isPlaying = false
            clock.time = duration
            updateTickTimer()
            updateEightDTimer()
            scheduleIdleEngineSleep()
            updateNowPlaying()
            return
        }
        if repeatMode == .one, let song = currentSong {
            load(song, autoplay: true)
            return
        }
        if currentIndex + 1 < queue.count {
            currentIndex += 1
            load(queue[currentIndex], autoplay: true)
        } else if repeatMode == .all, !queue.isEmpty {
            currentIndex = 0
            load(queue[0], autoplay: true)
        } else {
            isPlaying = false
            clock.time = duration
            updateTickTimer()
            updateEightDTimer()
            scheduleIdleEngineSleep()
            updateNowPlaying()
        }
    }

    // MARK: - A-B Loop

    func setLoopPointA() {
        let t = computeTime()
        loopA = t
        if let b = loopB, b <= t { loopB = nil }
        updateTickTimer()
        Haptics.light()
        LibraryStore.shared.showToast("A noktası: \(Formatters.time(t))")
    }

    func setLoopPointB() {
        let t = computeTime()
        if let a = loopA, t > a + 0.5 {
            loopB = t
            updateTickTimer()
            Haptics.success()
            LibraryStore.shared.showToast("A-B tekrar: \(Formatters.time(a)) – \(Formatters.time(t))")
        } else {
            LibraryStore.shared.showToast("B noktası A'dan sonra olmalı")
        }
    }

    func clearLoop() {
        loopA = nil
        loopB = nil
        updateTickTimer()
    }

    // MARK: - Queue & Modes

    func toggleShuffle() {
        shuffleEnabled.toggle()
        guard let current = currentSong else { return }
        if shuffleEnabled {
            var rest = queue
            if currentIndex < rest.count { rest.remove(at: currentIndex) }
            queue = [current] + rest.shuffled()
            currentIndex = 0
        } else {
            if originalQueue.isEmpty { originalQueue = queue }
            queue = originalQueue
            currentIndex = queue.firstIndex(where: { $0.id == current.id }) ?? 0
        }
        savePlaybackState()
        Haptics.light()
    }

    func cycleRepeat() {
        switch repeatMode {
        case .off: repeatMode = .all
        case .all: repeatMode = .one
        case .one: repeatMode = .off
        }
        Haptics.light()
    }

    func playNext(_ song: Song) {
        if currentSong == nil {
            play(songs: [song])
            return
        }
        queue.insert(song, at: min(currentIndex + 1, queue.count))
        if let cur = currentSong, let i = originalQueue.firstIndex(where: { $0.id == cur.id }) {
            originalQueue.insert(song, at: i + 1)
        } else {
            originalQueue.append(song)
        }
        LibraryStore.shared.showToast("Sıradaki olarak eklendi")
    }

    func addToQueue(_ songs: [Song]) {
        guard !songs.isEmpty else { return }
        if currentSong == nil {
            play(songs: songs)
            return
        }
        queue.append(contentsOf: songs)
        originalQueue.append(contentsOf: songs)
        LibraryStore.shared.showToast(songs.count == 1 ? "Sıraya eklendi" : "\(songs.count) şarkı sıraya eklendi")
    }

    func jumpToUpNext(offset: Int) {
        let index = currentIndex + 1 + offset
        guard queue.indices.contains(index) else { return }
        currentIndex = index
        load(queue[index], autoplay: true)
    }

    func removeFromUpNext(at offsets: IndexSet) {
        let indices = offsets.map { $0 + currentIndex + 1 }.filter { queue.indices.contains($0) }
        let ids = Set(indices.map { queue[$0].id })
        queue.remove(atOffsets: IndexSet(indices))
        originalQueue.removeAll { ids.contains($0.id) && $0.id != currentSong?.id }
    }

    func moveUpNext(from source: IndexSet, to destination: Int) {
        var upcoming = upNext
        upcoming.move(fromOffsets: source, toOffset: destination)
        queue = Array(queue[...currentIndex]) + upcoming
    }

    func clearUpNext() {
        guard currentIndex < queue.count else { return }
        queue = Array(queue[...currentIndex])
        if let cur = currentSong { originalQueue = [cur] }
    }

    func stop() {
        scheduleToken += 1
        playerNode.stop()
        audioFile = nil
        currentSong = nil
        isPlaying = false
        queue = []
        originalQueue = []
        currentIndex = 0
        clock.time = 0
        duration = 0
        clearLoop()
        updateTickTimer()
        updateEightDTimer()
        sleepEngineImmediately()
        updateNowPlaying()
        try? FileManager.default.removeItem(at: playbackStateURL)
    }

    // MARK: - Persistence (Resume where you left off)

    func savePlaybackState() {
        guard !queue.isEmpty, currentSong != nil else { return }
        let state = SavedPlaybackState(
            queueIDs: queue.map { $0.id },
            currentIndex: currentIndex,
            time: isPlaying ? computeTime() : clock.time,
            shuffleEnabled: shuffleEnabled
        )
        let url = playbackStateURL
        DispatchQueue.global(qos: .utility).async {
            if let data = try? JSONEncoder().encode(state) {
                try? data.write(to: url, options: .atomic)
            }
        }
    }

    private func restorePlaybackState() {
        guard let data = try? Data(contentsOf: playbackStateURL),
              let state = try? JSONDecoder().decode(SavedPlaybackState.self, from: data) else { return }
        let all = Dictionary(uniqueKeysWithValues: LibraryStore.shared.songs.map { ($0.id, $0) })
        let restored = state.queueIDs.compactMap { all[$0] }
        guard !restored.isEmpty else { return }
        queue = restored
        originalQueue = restored
        shuffleEnabled = state.shuffleEnabled
        currentIndex = min(max(0, state.currentIndex), restored.count - 1)
        load(restored[currentIndex], autoplay: false, startTime: state.time, countAsPlay: false)
    }

    // MARK: - Library sync

    func songUpdated(_ song: Song) {
        if currentSong?.id == song.id {
            currentSong = song
            nowPlayingArtwork = nil
            updateNowPlaying()
        }
        for i in queue.indices where queue[i].id == song.id { queue[i] = song }
        for i in originalQueue.indices where originalQueue[i].id == song.id { originalQueue[i] = song }
    }

    func songsRemoved(_ ids: Set<UUID>) {
        let currentRemoved = currentSong.map { ids.contains($0.id) } ?? false
        originalQueue.removeAll { ids.contains($0.id) }
        if currentRemoved {
            let wasPlaying = isPlaying
            var newQueue = queue
            var idx = currentIndex
            let beforeRemoved = queue.prefix(currentIndex).filter { ids.contains($0.id) }.count
            newQueue.removeAll { ids.contains($0.id) }
            idx -= beforeRemoved
            queue = newQueue
            if queue.isEmpty {
                stop()
            } else {
                currentIndex = min(max(0, idx), queue.count - 1)
                load(queue[currentIndex], autoplay: wasPlaying)
            }
        } else {
            let current = currentSong
            queue.removeAll { ids.contains($0.id) }
            if let current = current {
                currentIndex = queue.firstIndex(where: { $0.id == current.id }) ?? 0
            }
        }
    }

    // MARK: - Sleep timer (with smooth fade-out)

    func setSleepTimer(minutes: Int) {
        cancelSleepTimer()
        sleepAtEndOfTrack = false
        let totalSeconds = TimeInterval(minutes * 60)
        sleepTimerEnd = Date().addingTimeInterval(totalSeconds)
        let fadeDuration: TimeInterval = sleepFadeOut ? min(15, totalSeconds / 2) : 0

        if fadeDuration > 0 {
            let fadeStart = max(0, totalSeconds - fadeDuration)
            sleepTimer = Timer.scheduledTimer(withTimeInterval: fadeStart, repeats: false) { [weak self] _ in
                self?.beginSleepFade(duration: fadeDuration)
            }
        } else {
            sleepTimer = Timer.scheduledTimer(withTimeInterval: totalSeconds, repeats: false) { [weak self] _ in
                self?.cancelSleepTimer()
                self?.pause()
            }
        }
        LibraryStore.shared.showToast("Uyku zamanlayıcısı: \(minutes) dk")
    }

    private func beginSleepFade(duration: TimeInterval) {
        let steps = max(1, Int(duration * 2))
        var step = 0
        sleepFadeTimer?.invalidate()
        sleepFadeTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] timer in
            guard let self = self else { timer.invalidate(); return }
            step += 1
            let remaining = max(0, Float(steps - step) / Float(steps))
            self.engine.mainMixerNode.outputVolume = remaining
            if step >= steps {
                timer.invalidate()
                self.cancelSleepTimer()
                self.pause()
                self.engine.mainMixerNode.outputVolume = 1.0
            }
        }
    }

    func setSleepAtEndOfTrack() {
        cancelSleepTimer()
        sleepAtEndOfTrack = true
        LibraryStore.shared.showToast("Şarkı bitince duracak")
    }

    func cancelSleepTimer() {
        sleepTimer?.invalidate()
        sleepTimer = nil
        sleepFadeTimer?.invalidate()
        sleepFadeTimer = nil
        sleepTimerEnd = nil
        engine.mainMixerNode.outputVolume = 1.0
    }

    // MARK: - Live Slider Updates (Zero UI/Disk lag while dragging)

    func setLivePreamp(_ value: Float) {
        eq.globalGain = value
    }

    func setLiveEQBand(_ band: Int, gain: Float) {
        guard eq.bands.indices.contains(band) else { return }
        eq.bands[band].gain = gain
    }

    func setLiveReverbWetDry(_ value: Float) {
        reverb.bypass = false
        if eightDEnabled {
            reverb.wetDryMix = reverbEnabled ? max(value, 22) : 22
        } else {
            reverb.wetDryMix = reverbEnabled ? value : 0
        }
    }

    func setLiveRate(_ value: Float) {
        timePitch.rate = value
    }

    func setLivePitch(_ value: Float) {
        timePitch.pitch = value
    }

    func setLiveStereoBalance(_ value: Float) {
        if !eightDEnabled {
            pannerMixer.pan = value
        }
    }

    // MARK: - Equalizer & Effects Presets

    func applyPreset(_ preset: EQPreset) {
        eqPreset = preset.name
        eqGains = preset.gains
        if !eqEnabled { eqEnabled = true }
    }

    func setGain(_ value: Float, band: Int) {
        guard eqGains.indices.contains(band) else { return }
        eqGains[band] = value
        eqPreset = "Özel"
    }

    func applySlowedReverb() {
        rate = 0.85
        pitch = -150
        reverbStyle = .hall
        reverbWetDry = 38
        reverbEnabled = true
        Haptics.medium()
    }

    func applyNightcore() {
        rate = 1.25
        pitch = 300
        reverbEnabled = false
        Haptics.medium()
    }

    func resetEffects() {
        rate = 1.0
        pitch = 0
        eightDEnabled = false
        reverbEnabled = false
        stereoBalance = 0
        clearLoop()
        Haptics.light()
    }

    // MARK: - Now playing

    private func updateNowPlaying() {
        let center = MPNowPlayingInfoCenter.default()
        guard let song = currentSong else {
            center.nowPlayingInfo = nil
            return
        }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: song.title,
            MPMediaItemPropertyArtist: song.artist,
            MPMediaItemPropertyAlbumTitle: song.album,
            MPMediaItemPropertyPlaybackDuration: duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: clock.time,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? Double(rate) : 0.0,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: 1.0,
            MPNowPlayingInfoPropertyPlaybackQueueIndex: currentIndex,
            MPNowPlayingInfoPropertyPlaybackQueueCount: queue.count
        ]
        if let artFile = song.artworkFile {
            if let cached = nowPlayingArtwork, cached.0 == artFile {
                info[MPMediaItemPropertyArtwork] = cached.1
            } else if let image = ArtworkCache.shared.image(for: artFile) {
                let artwork = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
                nowPlayingArtwork = (artFile, artwork)
                info[MPMediaItemPropertyArtwork] = artwork
            }
        }
        center.nowPlayingInfo = info
        MPRemoteCommandCenter.shared().likeCommand.isActive = song.isFavorite
    }
}
