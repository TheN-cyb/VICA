import AVFoundation
import AudioToolbox
import Accelerate
import MediaPlayer
import UIKit
import QuartzCore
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
/// so only leaf progress bars refresh every tick (zero parent View redraws).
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
        EQPreset(name: "Kulaklık", gains: [3, 2, 0, -1, 0, 1, 2, 3, 2, 1]),
        EQPreset(name: "Oyun (FPS)", gains: [-2, -1, 0, 1, 2, 4, 6, 5, 3, 2])
    ]
}

private struct SavedPlaybackState: Codable {
    let queueIDs: [UUID]
    let currentIndex: Int
    let time: Double
    let shuffleEnabled: Bool
}

private enum DeckID {
    case a
    case b

    var opposite: DeckID {
        self == .a ? .b : .a
    }
}

private struct DeckRuntimeState {
    var file: AVAudioFile?
    var song: Song?
    var connectedFormat: AVAudioFormat?
    var seekOffsetFrames: AVAudioFramePosition = 0
    var token: Int = 0
    var normLinearGain: Float = 1.0
    var normDb: Float = 0.0
    var fadeEnvelope: Float = 1.0
}

private struct PreparedGaplessTrack {
    let deck: DeckID
    let song: Song
    let queueIndex: Int
    let file: AVAudioFile
    let duration: Double
    let token: Int
}

/// Lock-free / zero-allocation DSP state used exclusively on the Cinema audio tap thread.
private final class CinemaSceneTapAnalyzer {
    private var lp90: Float = 0
    private var lp320: Float = 0
    private var lp3200: Float = 0

    var smoothDialogue: Float = 0.25
    var smoothAtmosphere: Float = 0.45
    var smoothLFE: Float = 0.20
    var lastDispatchMediaTime: CFTimeInterval = 0

    func reset() {
        lp90 = 0
        lp320 = 0
        lp3200 = 0
        smoothDialogue = 0.25
        smoothAtmosphere = 0.45
        smoothLFE = 0.20
        lastDispatchMediaTime = 0
    }

    func process(buffer: AVAudioPCMBuffer) -> (dialogue: Float, atmosphere: Float, lfe: Float) {
        let frames = Int(buffer.frameLength)
        let channels = Int(buffer.format.channelCount)
        guard frames > 32, channels > 0, let data = buffer.floatChannelData else {
            return (smoothDialogue, smoothAtmosphere, smoothLFE)
        }

        let leftPtr = data[0]
        let rightPtr = channels > 1 ? data[1] : data[0]

        var leftMeanSq: Float = 0
        var rightMeanSq: Float = 0
        vDSP_measqv(leftPtr, 1, &leftMeanSq, vDSP_Length(frames))
        if channels > 1 {
            vDSP_measqv(rightPtr, 1, &rightMeanSq, vDSP_Length(frames))
        } else {
            rightMeanSq = leftMeanSq
        }

        let totalMeanSq = 0.5 * (leftMeanSq + rightMeanSq)
        if !totalMeanSq.isFinite || totalMeanSq < 5.0e-6 {
            smoothDialogue += 0.08 * (0.20 - smoothDialogue)
            smoothAtmosphere += 0.08 * (0.35 - smoothAtmosphere)
            smoothLFE += 0.10 * (0.05 - smoothLFE)
            return (smoothDialogue, smoothAtmosphere, smoothLFE)
        }

        let sr = Float(max(22050.0, buffer.format.sampleRate * 0.25))
        let a90 = min(0.45, (2.0 * .pi * 90.0) / sr)
        let a320 = min(0.55, (2.0 * .pi * 320.0) / sr)
        let a3200 = min(0.85, (2.0 * .pi * 3200.0) / sr)

        var l90 = lp90
        var l320 = lp320
        var l3200 = lp3200

        var midSqSum: Float = 0
        var sideSqSum: Float = 0
        var lfeSqSum: Float = 0
        var speechSqSum: Float = 0
        var count: Int = 0

        // Stride-4 sampling keeps tap execution < 0.04 ms even on A9/A10 chips
        var i = 0
        while i < frames {
            let l = leftPtr[i]
            let r = rightPtr[i]
            let mid = 0.5 * (l + r)
            let side = 0.5 * (l - r)

            l90 += a90 * (mid - l90)
            l320 += a320 * (mid - l320)
            l3200 += a3200 * (mid - l3200)
            let speech = l3200 - l320

            midSqSum += mid * mid
            sideSqSum += side * side
            lfeSqSum += l90 * l90
            speechSqSum += speech * speech
            count += 1
            i += 4
        }

        lp90 = l90
        lp320 = l320
        lp3200 = l3200

        let invN = 1.0 / Float(max(1, count))
        let midEnergy = midSqSum * invN
        let sideEnergy = sideSqSum * invN
        let lfeEnergy = lfeSqSum * invN
        let speechEnergy = speechSqSum * invN

        let centerFocus = midEnergy / max(midEnergy + sideEnergy * 1.85, 1.0e-7)
        let speechRatio = speechEnergy / max(midEnergy, 1.0e-7)
        let lfeRatio = min(1.0, lfeEnergy / max(totalMeanSq, 1.0e-7))
        let sideWidth = min(1.0, (sideEnergy * 2.2) / max(midEnergy + sideEnergy, 1.0e-7))
        let loudnessNorm = min(1.0, max(0.0, (10.0 * log10f(max(totalMeanSq, 1.0e-8)) + 42.0) / 32.0))

        let rawDialogue = min(1.0, max(0.0, centerFocus * speechRatio * 2.05 * (1.0 - 0.55 * lfeRatio)))
        let rawLFE = min(1.0, max(0.0, sqrtf(lfeEnergy) * 3.2 + lfeRatio * 0.35))
        let rawAtmosphere = min(1.0, max(0.0, (1.0 - rawDialogue * 0.76) * (0.36 + 0.42 * sideWidth + 0.32 * loudnessNorm)))

        let dlgCoeff: Float = rawDialogue > smoothDialogue ? 0.26 : 0.11
        smoothDialogue += dlgCoeff * (rawDialogue - smoothDialogue)

        let atmCoeff: Float = rawAtmosphere > smoothAtmosphere ? 0.13 : 0.22
        smoothAtmosphere += atmCoeff * (rawAtmosphere - smoothAtmosphere)

        let lfeCoeff: Float = rawLFE > smoothLFE ? 0.30 : 0.13
        smoothLFE += lfeCoeff * (rawLFE - smoothLFE)

        return (smoothDialogue, smoothAtmosphere, smoothLFE)
    }
}

final class AudioPlayer: ObservableObject {
    static let shared = AudioPlayer()
    static let eqFrequencies: [Float] = [32, 64, 125, 250, 500, 1000, 2000, 4000, 8000, 16000]

    let clock = PlaybackClock()

    // MARK: - Playback & External Video State
    @Published private(set) var currentSong: Song?
    @Published private(set) var isPlaying = false
    @Published private(set) var duration: Double = 0
    @Published private(set) var queue: [Song] = []
    @Published private(set) var currentIndex: Int = 0
    @Published private(set) var shuffleEnabled = false
    @Published private(set) var isCrossfading = false
    @Published private(set) var isPlayingExternalVideo = false

    @Published var activeListeningProfile: ListeningProfile {
        didSet {
            UserDefaults.standard.set(activeListeningProfile.rawValue, forKey: "activeListeningProfile")
        }
    }

    @Published var repeatMode: RepeatMode = .off {
        didSet {
            UserDefaults.standard.set(repeatMode.rawValue, forKey: "repeatMode")
            invalidatePreparedGaplessIfMismatch()
        }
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

    // MARK: - 10-Band EQ, Custom Presets & Sound Enhancers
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
    @Published private(set) var customEQPresets: [CustomEQPreset] = []

    @Published var bassBoost: Float {
        didSet {
            UserDefaults.standard.set(Double(bassBoost), forKey: "bassBoost")
            applyEnhancerEQ()
        }
    }
    @Published var clarityBoost: Float {
        didSet {
            UserDefaults.standard.set(Double(clarityBoost), forKey: "clarityBoost")
            applyEnhancerEQ()
        }
    }
    @Published var outputProfile: AudioOutputProfile {
        didSet {
            UserDefaults.standard.set(outputProfile.rawValue, forKey: "outputProfile")
            applyEnhancerEQ()
            configureLimiterParameters()
        }
    }

    // MARK: - Scene-Aware Cinema / Movie Mode & Night Cinema DRC
    @Published var cinemaModeEnabled: Bool {
        didSet {
            UserDefaults.standard.set(cinemaModeEnabled, forKey: "cinemaModeEnabled")
            if cinemaModeEnabled && eightDEnabled {
                eightDEnabled = false
            }
            syncListeningProfileTagIfAutomatic()
            applyReverbPreset()
            configureNightDynamicsProcessor()
            configureLimiterParameters()
            updateSpatialNodes()
            updateCinemaTapState()
        }
    }
    @Published var cinemaDepth: Float {
        didSet {
            UserDefaults.standard.set(Double(cinemaDepth), forKey: "cinemaDepth")
            liveCinemaDepthValue = cinemaDepth
            updateSpatialNodes()
        }
    }
    @Published var cinemaDialogueClarity: Float {
        didSet {
            UserDefaults.standard.set(Double(cinemaDialogueClarity), forKey: "cinemaDialogueClarity")
            liveCinemaDialogueValue = cinemaDialogueClarity
            updateSpatialNodes()
        }
    }
    @Published var cinemaLFELevel: Float {
        didSet {
            UserDefaults.standard.set(Double(cinemaLFELevel), forKey: "cinemaLFELevel")
            liveCinemaLFEValue = cinemaLFELevel
            updateSpatialNodes()
        }
    }
    @Published var nightCinemaEnabled: Bool {
        didSet {
            UserDefaults.standard.set(nightCinemaEnabled, forKey: "nightCinemaEnabled")
            syncListeningProfileTagIfAutomatic()
            configureNightDynamicsProcessor()
            updateSpatialNodes()
        }
    }

    // MARK: - Deep 8D Binaural Audio, Stationary Reverb & Stereo Balance
    @Published var eightDEnabled: Bool {
        didSet {
            UserDefaults.standard.set(eightDEnabled, forKey: "eightDEnabled")
            if eightDEnabled && cinemaModeEnabled {
                cinemaModeEnabled = false
            }
            if eightDEnabled && monoAudioEnabled {
                LibraryStore.shared.showToast("Mono Ses açıkken 8D askıya alınır")
            }
            syncListeningProfileTagIfAutomatic()
            applyReverbPreset()
            configureLimiterParameters()
            updateSpatialNodes()
            updateEightDTimer()
            updateCinemaTapState()
        }
    }
    @Published var eightDSpeed: EightDSpeed {
        didSet { UserDefaults.standard.set(eightDSpeed.rawValue, forKey: "eightDSpeed") }
    }
    @Published var eightDDepth: Float {
        didSet {
            UserDefaults.standard.set(Double(eightDDepth), forKey: "eightDDepth")
            updateSpatialNodes()
        }
    }
    @Published var eightDDistance: EightDDistance {
        didSet {
            UserDefaults.standard.set(eightDDistance.rawValue, forKey: "eightDDistance")
            applyReverbPreset()
            updateSpatialNodes()
        }
    }
    @Published var eightDOrbit: EightDOrbit {
        didSet {
            UserDefaults.standard.set(eightDOrbit.rawValue, forKey: "eightDOrbit")
            updateSpatialNodes()
        }
    }

    @Published var reverbEnabled: Bool {
        didSet {
            UserDefaults.standard.set(reverbEnabled, forKey: "reverbEnabled")
            applyReverbPreset()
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
            updateSpatialNodes()
        }
    }

    // MARK: - Spotify-Grade Playback & Normalization Settings
    @Published var crossfadeSeconds: Float {
        didSet {
            let clamped = min(max(0, crossfadeSeconds), 12)
            if clamped != crossfadeSeconds { crossfadeSeconds = clamped; return }
            UserDefaults.standard.set(Double(crossfadeSeconds), forKey: "crossfadeSeconds")
            if crossfadeSeconds > 0 { discardPreparedGapless() }
            updateTickTimer()
        }
    }
    @Published var gaplessPlaybackEnabled: Bool {
        didSet {
            UserDefaults.standard.set(gaplessPlaybackEnabled, forKey: "gaplessPlaybackEnabled")
            if !gaplessPlaybackEnabled { discardPreparedGapless() }
            updateTickTimer()
        }
    }
    @Published var autoplayEnabled: Bool {
        didSet { UserDefaults.standard.set(autoplayEnabled, forKey: "autoplayEnabled") }
    }
    @Published var smoothTransitionsEnabled: Bool {
        didSet { UserDefaults.standard.set(smoothTransitionsEnabled, forKey: "smoothTransitionsEnabled") }
    }
    @Published var monoAudioEnabled: Bool {
        didSet {
            UserDefaults.standard.set(monoAudioEnabled, forKey: "monoAudioEnabled")
            applyMonoStereoRouting()
            applyReverbPreset()
            updateSpatialNodes()
            updateEightDTimer()
        }
    }
    @Published var normalizationEnabled: Bool {
        didSet {
            UserDefaults.standard.set(normalizationEnabled, forKey: "normalizationEnabled")
            configureLimiterParameters()
            refreshActiveNormalizationGains(animated: true)
        }
    }
    @Published var normalizationLevel: NormalizationLevel {
        didSet {
            UserDefaults.standard.set(normalizationLevel.rawValue, forKey: "normalizationLevel")
            configureLimiterParameters()
            refreshActiveNormalizationGains(animated: true)
        }
    }
    @Published private(set) var currentTrackGainDb: Float = 0.0

    // MARK: - Headphone & Audio Output
    @Published private(set) var outputRouteName: String = "iPhone Hoparlörü"
    @Published private(set) var outputRouteIcon: String = "speaker.wave.2.fill"
    @Published private(set) var isHeadphonesConnected: Bool = false
    @Published var pauseOnHeadphoneDisconnect: Bool {
        didSet { UserDefaults.standard.set(pauseOnHeadphoneDisconnect, forKey: "pauseOnHeadphoneDisconnect") }
    }

    // MARK: - A-B Loop & Sleep Timer
    @Published var loopA: Double?
    @Published var loopB: Double?
    @Published private(set) var sleepTimerEnd: Date?
    @Published var sleepAtEndOfTrack = false {
        didSet {
            if sleepAtEndOfTrack { discardPreparedGapless() }
        }
    }
    @Published var sleepFadeOut: Bool {
        didSet { UserDefaults.standard.set(sleepFadeOut, forKey: "sleepFadeOut") }
    }
    @Published var errorMessage: String?

    // MARK: - Computed Helpers
    var isEightDEffectivelyActive: Bool {
        eightDEnabled && !monoAudioEnabled && !cinemaModeEnabled
    }

    var hasActiveEffects: Bool {
        cinemaModeEnabled || nightCinemaEnabled || isEightDEffectivelyActive
            || reverbEnabled || rate != 1.0 || pitch != 0
            || (!monoAudioEnabled && abs(stereoBalance) > 0.01)
            || loopA != nil || monoAudioEnabled
            || bassBoost > 0.5 || clarityBoost > 0.5 || outputProfile != .flat
    }

    var recommendedOutputProfile: AudioOutputProfile {
        let lower = outputRouteName.lowercased()
        if isHeadphonesConnected {
            if lower.contains("airpods") || lower.contains("buds") || lower.contains("ear") {
                return .inEar
            }
            return .overEar
        }
        if lower.contains("hoparlör") || lower.contains("speaker") || lower.contains("iphone") {
            return .phoneSpeaker
        }
        return .flat
    }

    var currentTime: Double { clock.time }
    var upNext: [Song] {
        guard currentIndex + 1 < queue.count else { return [] }
        return Array(queue[(currentIndex + 1)...])
    }

    var nextSongPreview: Song? {
        if repeatMode == .one { return currentSong }
        if currentIndex + 1 < queue.count { return queue[currentIndex + 1] }
        if repeatMode == .all, !queue.isEmpty { return queue[0] }
        return nil
    }

    // MARK: - CoreAudio / AVAudioEngine Nodes
    private let engine = AVAudioEngine()

    // Dual-Deck Input Layer
    private let playerNodeA = AVAudioPlayerNode()
    private let playerNodeB = AVAudioPlayerNode()
    private let deckMixerA = AVAudioMixerNode()
    private let deckMixerB = AVAudioMixerNode()
    private let decksSumMixer = AVAudioMixerNode()

    // Shared Processing Layer
    private let timePitch = AVAudioUnitTimePitch()
    private let eq = AVAudioUnitEQ(numberOfBands: 10)
    private let enhancerEQ = AVAudioUnitEQ(numberOfBands: 3)
    private let nightDynamicsProcessor: AVAudioUnitEffect = {
        let desc = AudioComponentDescription(
            componentType: kAudioUnitType_Effect,
            componentSubType: kAudioUnitSubType_DynamicsProcessor,
            componentManufacturer: kAudioUnitManufacturer_Apple,
            componentFlags: 0,
            componentFlagsMask: 0
        )
        return AVAudioUnitEffect(audioComponentDescription: desc)
    }()
    private let cinemaVoicingEQ = AVAudioUnitEQ(numberOfBands: 3)
    private let dynamicsLimiter: AVAudioUnitEffect = {
        let desc = AudioComponentDescription(
            componentType: kAudioUnitType_Effect,
            componentSubType: kAudioUnitSubType_PeakLimiter,
            componentManufacturer: kAudioUnitManufacturer_Apple,
            componentFlags: 0,
            componentFlagsMask: 0
        )
        return AVAudioUnitEffect(audioComponentDescription: desc)
    }()
    private let postLimiterMixer = AVAudioMixerNode()

    // Branch 1: Direct Stereo Path
    private let directDryMixer = AVAudioMixerNode()

    // Branch 2: True Binaural 3D HRTFHQ Path (1-channel mono -> 2-channel stereo HRTF)
    private let spatialMonoMixer = AVAudioMixerNode()
    private let headShadowFilter = AVAudioUnitEQ(numberOfBands: 3)
    private let spatialSourceMixer = AVAudioMixerNode()
    private let spatialEnvironment = AVAudioEnvironmentNode()
    private let binauralOutputMixer = AVAudioMixerNode()

    // Branch 3: Centered Sub-Bass Anchor & Cinema LFE (< 88 Hz phase-protected)
    private let subBassMonoMixer = AVAudioMixerNode()
    private let subBassFilter = AVAudioUnitEQ(numberOfBands: 2)
    private let subBassAnchorMixer = AVAudioMixerNode()

    // Branch 4: Warm Damped Hall Reverb (100% wet + Warm High-Frequency Damping eliminating metallic fizz/cız)
    private let wetReverbSendMixer = AVAudioMixerNode()
    private let reverb = AVAudioUnitReverb()
    private let reverbDampingEQ = AVAudioUnitEQ(numberOfBands: 2)
    private let wetReverbMixer = AVAudioMixerNode()

    // Master Sum + Post-Sum Brickwall Safety Limiter (Prevents 8D + SubBass + Reverb DAC clipping!)
    private let masterMixer = AVAudioMixerNode()
    private let masterSafetyLimiter: AVAudioUnitEffect = {
        let desc = AudioComponentDescription(
            componentType: kAudioUnitType_Effect,
            componentSubType: kAudioUnitSubType_PeakLimiter,
            componentManufacturer: kAudioUnitManufacturer_Apple,
            componentFlags: 0,
            componentFlagsMask: 0
        )
        return AVAudioUnitEffect(audioComponentDescription: desc)
    }()
    private let outputSplitterMixer = AVAudioMixerNode()
    private let stereoOutGate = AVAudioMixerNode()
    private let monoMergeMixer = AVAudioMixerNode()

    // MARK: - Runtime State
    private var activeDeck: DeckID = .a
    private var deckA = DeckRuntimeState()
    private var deckB = DeckRuntimeState()
    private var preparedGapless: PreparedGaplessTrack?
    private var isGraphConnected = false
    private var graphSampleRate: Double = 48000

    private let cinemaAnalyzer = CinemaSceneTapAnalyzer()
    private var isCinemaTapInstalled = false
    private var isApplyingListeningProfile = false
    private var latestDialogueScore: Float = 0.25
    private var latestAtmosphereScore: Float = 0.45
    private var latestLFEScore: Float = 0.20

    private var liveEightDDepthValue: Float = 65
    private var liveReverbWetDryValue: Float = 28
    private var liveBassBoostValue: Float = 0
    private var liveClarityBoostValue: Float = 0
    private var liveCinemaDepthValue: Float = 70
    private var liveCinemaDialogueValue: Float = 65
    private var liveCinemaLFEValue: Float = 55

    // Real Listening Analytics Tracker (feeds Monthly & Yearly Recap)
    private var lastAnalyticsTimestamp: CFTimeInterval?
    private var pendingAnalyticsSeconds: Double = 0

    private var originalQueue: [Song] = []
    private var tickTimer: Timer?
    private var eightDTimer: Timer?
    private var eightDPhase: Double = 0
    private var crossfadeTimer: Timer?
    private var normRampTimer: Timer?
    private var microFadeTimer: Timer?
    private var microFadeToken: Int = 0
    private var sleepTimer: Timer?
    private var sleepFadeTimer: Timer?
    private var sleepFadeGain: Float = 1.0
    private var microFadeGain: Float = 1.0

    private var idleStopWorkItem: DispatchWorkItem?
    private var isInBackground = false
    private var observers: [NSObjectProtocol] = []
    private var nowPlayingArtwork: (String, MPMediaItemArtwork)?
    private let playbackStateURL = FileLocations.appSupport.appendingPathComponent("playback_state.json")
    private let customPresetsKey = "customEQPresetsData"

    // MARK: - Initialization

    private init() {
        let d = UserDefaults.standard
        eqEnabled = d.object(forKey: "eqEnabled") as? Bool ?? false
        let savedGains = (d.array(forKey: "eqGains") as? [Double])?.map { Float($0) }
        eqGains = (savedGains?.count == 10 ? savedGains : nil) ?? Array(repeating: 0, count: 10)
        eqPreset = d.string(forKey: "eqPreset") ?? "Düz"
        preampGain = Float(d.double(forKey: "preampGain"))

        let savedBass = Float(d.object(forKey: "bassBoost") as? Double ?? 0)
        bassBoost = min(max(0, savedBass), 100)
        liveBassBoostValue = min(max(0, savedBass), 100)

        let savedClarity = Float(d.object(forKey: "clarityBoost") as? Double ?? 0)
        clarityBoost = min(max(0, savedClarity), 100)
        liveClarityBoostValue = min(max(0, savedClarity), 100)

        outputProfile = AudioOutputProfile(rawValue: d.string(forKey: "outputProfile") ?? "") ?? .flat

        cinemaModeEnabled = d.bool(forKey: "cinemaModeEnabled")
        let savedCinDepth = Float(d.object(forKey: "cinemaDepth") as? Double ?? 70)
        cinemaDepth = min(max(0, savedCinDepth), 100)
        liveCinemaDepthValue = min(max(0, savedCinDepth), 100)

        let savedCinDlg = Float(d.object(forKey: "cinemaDialogueClarity") as? Double ?? 65)
        cinemaDialogueClarity = min(max(0, savedCinDlg), 100)
        liveCinemaDialogueValue = min(max(0, savedCinDlg), 100)

        let savedCinLFE = Float(d.object(forKey: "cinemaLFELevel") as? Double ?? 55)
        cinemaLFELevel = min(max(0, savedCinLFE), 100)
        liveCinemaLFEValue = min(max(0, savedCinLFE), 100)

        nightCinemaEnabled = d.bool(forKey: "nightCinemaEnabled")

        repeatMode = RepeatMode(rawValue: d.integer(forKey: "repeatMode")) ?? .off
        let rawEightD = d.bool(forKey: "eightDEnabled")
        eightDEnabled = d.bool(forKey: "cinemaModeEnabled") ? false : rawEightD
        eightDSpeed = EightDSpeed(rawValue: d.string(forKey: "eightDSpeed") ?? "") ?? .normal
        let savedDepth = Float(d.object(forKey: "eightDDepth") as? Double ?? 65)
        eightDDepth = min(max(0, savedDepth), 100)
        liveEightDDepthValue = min(max(0, savedDepth), 100)
        eightDDistance = EightDDistance(rawValue: d.string(forKey: "eightDDistance") ?? "") ?? .medium
        eightDOrbit = EightDOrbit(rawValue: d.string(forKey: "eightDOrbit") ?? "") ?? .horizontal360

        reverbEnabled = d.bool(forKey: "reverbEnabled")
        let savedWet = Float(d.object(forKey: "reverbWetDry") as? Double ?? 28)
        reverbWetDry = savedWet
        liveReverbWetDryValue = savedWet
        reverbStyle = ReverbStyle(rawValue: d.integer(forKey: "reverbStyle")) ?? .hall
        stereoBalance = Float(d.double(forKey: "stereoBalance"))

        let savedXfade = Float(d.object(forKey: "crossfadeSeconds") as? Double ?? 0)
        crossfadeSeconds = min(max(0, savedXfade), 12)
        gaplessPlaybackEnabled = d.object(forKey: "gaplessPlaybackEnabled") as? Bool ?? true
        autoplayEnabled = d.object(forKey: "autoplayEnabled") as? Bool ?? true
        smoothTransitionsEnabled = d.object(forKey: "smoothTransitionsEnabled") as? Bool ?? true
        monoAudioEnabled = d.object(forKey: "monoAudioEnabled") as? Bool ?? false
        normalizationEnabled = d.object(forKey: "normalizationEnabled") as? Bool ?? true
        normalizationLevel = NormalizationLevel(rawValue: d.string(forKey: "normalizationLevel") ?? "") ?? .normal

        if let savedProfile = ListeningProfile(rawValue: d.string(forKey: "activeListeningProfile") ?? "") {
            activeListeningProfile = savedProfile
        } else if d.bool(forKey: "cinemaModeEnabled") {
            activeListeningProfile = d.bool(forKey: "nightCinemaEnabled") ? .nightCinema : .cinema
        } else if rawEightD {
            activeListeningProfile = .deep8D
        } else {
            activeListeningProfile = .musicHiFi
        }

        pauseOnHeadphoneDisconnect = d.object(forKey: "pauseOnHeadphoneDisconnect") as? Bool ?? true
        sleepFadeOut = d.object(forKey: "sleepFadeOut") as? Bool ?? true

        if let data = d.data(forKey: customPresetsKey),
           let decoded = try? JSONDecoder().decode([CustomEQPreset].self, from: data) {
            customEQPresets = decoded
        }

        setupSession()
        setupEngine()
        updateOutputRoute()
        setupRemoteCommands()
        setupObservers()
        restorePlaybackState()
    }

    // MARK: - Deck & Analytics Helpers

    private func playerNode(for deck: DeckID) -> AVAudioPlayerNode {
        deck == .a ? playerNodeA : playerNodeB
    }

    private func deckMixer(for deck: DeckID) -> AVAudioMixerNode {
        deck == .a ? deckMixerA : deckMixerB
    }

    private func deckState(_ deck: DeckID) -> DeckRuntimeState {
        deck == .a ? deckA : deckB
    }

    private func mutateDeck(_ deck: DeckID, _ body: (inout DeckRuntimeState) -> Void) {
        if deck == .a { body(&deckA) } else { body(&deckB) }
    }

    private func syncDeckMixerVolume(_ deck: DeckID) {
        let state = deckState(deck)
        let normGain: Float = (normalizationEnabled && !isPlayingExternalVideo) ? state.normLinearGain : 1.0
        deckMixer(for: deck).outputVolume = max(0, min(2.6, state.fadeEnvelope * normGain))
    }

    private func applyMasterOutputVolume() {
        engine.mainMixerNode.outputVolume = max(0, min(1.0, sleepFadeGain * microFadeGain))
    }

    private func flushListeningAnalytics(resetClock: Bool) {
        let now = CACurrentMediaTime()
        if let last = lastAnalyticsTimestamp, isPlaying, !isPlayingExternalVideo {
            let delta = min(max(0, now - last), 60)
            pendingAnalyticsSeconds += delta
        }
        if pendingAnalyticsSeconds >= 3.0, let song = currentSong, !isPlayingExternalVideo {
            let toRecord = pendingAnalyticsSeconds
            pendingAnalyticsSeconds = 0
            LibraryStore.shared.recordListeningTime(song: song, seconds: toRecord)
        } else if resetClock {
            pendingAnalyticsSeconds = 0
        }
        lastAnalyticsTimestamp = (isPlaying && !resetClock) ? now : nil
    }

    // MARK: - Engine & Fixed DSP Graph Setup

    private func setupSession() {
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playback, mode: .default, options: [])
            try session.setActive(true)
        } catch {}
        UIApplication.shared.beginReceivingRemoteControlEvents()
    }

    private func setupEngine() {
        let allNodes: [AVAudioNode] = [
            playerNodeA, playerNodeB,
            deckMixerA, deckMixerB, decksSumMixer,
            timePitch, eq, enhancerEQ, nightDynamicsProcessor, cinemaVoicingEQ, dynamicsLimiter, postLimiterMixer,
            directDryMixer,
            spatialMonoMixer, headShadowFilter, spatialSourceMixer, spatialEnvironment, binauralOutputMixer,
            subBassMonoMixer, subBassFilter, subBassAnchorMixer,
            wetReverbSendMixer, reverb, reverbDampingEQ, wetReverbMixer,
            masterMixer, masterSafetyLimiter, outputSplitterMixer, stereoOutGate, monoMergeMixer
        ]
        for node in allNodes {
            engine.attach(node)
        }

        for (i, band) in eq.bands.enumerated() {
            band.filterType = .parametric
            band.frequency = AudioPlayer.eqFrequencies[i]
            band.bandwidth = 1.0
            band.gain = eqGains[i]
            band.bypass = false
        }
        eq.globalGain = preampGain
        eq.bypass = !eqEnabled

        if enhancerEQ.bands.count >= 3 {
            enhancerEQ.bands[0].filterType = .lowShelf
            enhancerEQ.bands[0].frequency = 68
            enhancerEQ.bands[0].bandwidth = 0.9
            enhancerEQ.bands[0].bypass = false

            enhancerEQ.bands[1].filterType = .parametric
            enhancerEQ.bands[1].frequency = 400
            enhancerEQ.bands[1].bandwidth = 1.15
            enhancerEQ.bands[1].bypass = false

            enhancerEQ.bands[2].filterType = .highShelf
            enhancerEQ.bands[2].frequency = 6500
            enhancerEQ.bands[2].bandwidth = 0.95
            enhancerEQ.bands[2].bypass = false
        }

        if cinemaVoicingEQ.bands.count >= 3 {
            cinemaVoicingEQ.bands[0].filterType = .lowShelf
            cinemaVoicingEQ.bands[0].frequency = 58
            cinemaVoicingEQ.bands[0].bandwidth = 0.9
            cinemaVoicingEQ.bands[0].gain = 0
            cinemaVoicingEQ.bands[0].bypass = false

            cinemaVoicingEQ.bands[1].filterType = .parametric
            cinemaVoicingEQ.bands[1].frequency = 1950
            cinemaVoicingEQ.bands[1].bandwidth = 1.2
            cinemaVoicingEQ.bands[1].gain = 0
            cinemaVoicingEQ.bands[1].bypass = false

            cinemaVoicingEQ.bands[2].filterType = .highShelf
            cinemaVoicingEQ.bands[2].frequency = 7500
            cinemaVoicingEQ.bands[2].bandwidth = 0.95
            cinemaVoicingEQ.bands[2].gain = 0
            cinemaVoicingEQ.bands[2].bypass = false
        }
        cinemaVoicingEQ.bypass = !(cinemaModeEnabled || nightCinemaEnabled)

        // Smooth Resonance-Free Head-Shadow Filter (bandwidth = 1.15 prevents any high-Q biquad hiss)
        if headShadowFilter.bands.count >= 3 {
            headShadowFilter.bands[0].filterType = .highPass
            headShadowFilter.bands[0].frequency = 88
            headShadowFilter.bands[0].bandwidth = 0.9
            headShadowFilter.bands[0].bypass = false

            headShadowFilter.bands[1].filterType = .lowPass
            headShadowFilter.bands[1].frequency = 16500
            headShadowFilter.bands[1].bandwidth = 1.15
            headShadowFilter.bands[1].bypass = false

            headShadowFilter.bands[2].filterType = .parametric
            headShadowFilter.bands[2].frequency = 115
            headShadowFilter.bands[2].bandwidth = 1.25
            headShadowFilter.bands[2].gain = 1.0
            headShadowFilter.bands[2].bypass = false
        }
        headShadowFilter.bypass = false

        // Centered Sub-Bass Anchor (< 88 Hz) — warm, clean, non-clipping
        if subBassFilter.bands.count >= 2 {
            subBassFilter.bands[0].filterType = .lowPass
            subBassFilter.bands[0].frequency = 88
            subBassFilter.bands[0].bandwidth = 0.9
            subBassFilter.bands[0].bypass = false

            subBassFilter.bands[1].filterType = .lowShelf
            subBassFilter.bands[1].frequency = 58
            subBassFilter.bands[1].bandwidth = 1.0
            subBassFilter.bands[1].gain = 1.6
            subBassFilter.bands[1].bypass = false
        }
        subBassFilter.bypass = false

        // Warm Acoustic Reverb Damping Filter: ALWAYS active on reverb return to eliminate metallic sibilant "cız/tiz"!
        if reverbDampingEQ.bands.count >= 2 {
            reverbDampingEQ.bands[0].filterType = .lowPass
            reverbDampingEQ.bands[0].frequency = 4200
            reverbDampingEQ.bands[0].bandwidth = 1.15
            reverbDampingEQ.bands[0].bypass = false

            reverbDampingEQ.bands[1].filterType = .highPass
            reverbDampingEQ.bands[1].frequency = 130
            reverbDampingEQ.bands[1].bandwidth = 0.9
            reverbDampingEQ.bands[1].bypass = false
        }
        reverbDampingEQ.bypass = false

        reverb.wetDryMix = 100
        timePitch.rate = rate
        timePitch.pitch = pitch

        setupFixedDownstreamGraph()
        applyEnhancerEQ()
        configureNightDynamicsProcessor()
        configureLimiterParameters()
        applyReverbPreset()
        applyMonoStereoRouting()
        updateSpatialNodes()
    }

    private func setupFixedDownstreamGraph() {
        let hwRate = AVAudioSession.sharedInstance().sampleRate
        let resolvedRate = (hwRate >= 44100 && hwRate <= 96000) ? hwRate : 48000.0
        graphSampleRate = resolvedRate

        guard let stereoFormat = AVAudioFormat(standardFormatWithSampleRate: resolvedRate, channels: 2),
              let monoFormat = AVAudioFormat(standardFormatWithSampleRate: resolvedRate, channels: 1) else {
            return
        }

        engine.connect(deckMixerA, to: decksSumMixer, fromBus: 0, toBus: 0, format: stereoFormat)
        engine.connect(deckMixerB, to: decksSumMixer, fromBus: 0, toBus: 1, format: stereoFormat)

        engine.connect(decksSumMixer, to: timePitch, format: stereoFormat)
        engine.connect(timePitch, to: eq, format: stereoFormat)
        engine.connect(eq, to: enhancerEQ, format: stereoFormat)
        engine.connect(enhancerEQ, to: nightDynamicsProcessor, format: stereoFormat)
        engine.connect(nightDynamicsProcessor, to: cinemaVoicingEQ, format: stereoFormat)
        engine.connect(cinemaVoicingEQ, to: dynamicsLimiter, format: stereoFormat)
        engine.connect(dynamicsLimiter, to: postLimiterMixer, format: stereoFormat)

        // Multi-Branch Fan-Out from postLimiterMixer (Single connect with 4 AVAudioConnectionPoints)
        engine.connect(
            postLimiterMixer,
            to: [
                AVAudioConnectionPoint(node: directDryMixer, bus: 0),
                AVAudioConnectionPoint(node: spatialMonoMixer, bus: 0),
                AVAudioConnectionPoint(node: subBassMonoMixer, bus: 0),
                AVAudioConnectionPoint(node: wetReverbSendMixer, bus: 0)
            ],
            fromBus: 0,
            format: stereoFormat
        )

        // Branch 1: Direct Stereo Path
        engine.connect(directDryMixer, to: masterMixer, fromBus: 0, toBus: 0, format: stereoFormat)

        // Branch 2: True Binaural 3D HRTFHQ (Strict 1-Channel Mono into spatialEnvironment, 2-Channel Stereo out)
        engine.connect(spatialMonoMixer, to: headShadowFilter, format: monoFormat)
        engine.connect(headShadowFilter, to: spatialSourceMixer, format: monoFormat)
        engine.connect(spatialSourceMixer, to: spatialEnvironment, fromBus: 0, toBus: 0, format: monoFormat)
        engine.connect(spatialEnvironment, to: binauralOutputMixer, format: stereoFormat)
        engine.connect(binauralOutputMixer, to: masterMixer, fromBus: 0, toBus: 1, format: stereoFormat)

        configureSpatialEnvironmentParameters()

        // Branch 3: Centered Sub-Bass Anchor & Cinema LFE (< 88 Hz 1-Channel Mono -> Centered Bus 2)
        engine.connect(subBassMonoMixer, to: subBassFilter, format: monoFormat)
        engine.connect(subBassFilter, to: subBassAnchorMixer, format: monoFormat)
        subBassAnchorMixer.pan = 0.0
        engine.connect(subBassAnchorMixer, to: masterMixer, fromBus: 0, toBus: 2, format: stereoFormat)

        // Branch 4: Warm Damped Stationary Hall Reverb (Panner-Independent -> Master Bus 3)
        engine.connect(wetReverbSendMixer, to: reverb, format: stereoFormat)
        engine.connect(reverb, to: reverbDampingEQ, format: stereoFormat)
        engine.connect(reverbDampingEQ, to: wetReverbMixer, format: stereoFormat)
        engine.connect(wetReverbMixer, to: masterMixer, fromBus: 0, toBus: 3, format: stereoFormat)

        // Master Sum -> Post-Sum Brickwall Safety Limiter -> Output Splitter Fan-Out (Stereo Gate | 1-Ch Mono Merger)
        engine.connect(masterMixer, to: masterSafetyLimiter, format: stereoFormat)
        engine.connect(masterSafetyLimiter, to: outputSplitterMixer, format: stereoFormat)
        engine.connect(
            outputSplitterMixer,
            to: [
                AVAudioConnectionPoint(node: stereoOutGate, bus: 0),
                AVAudioConnectionPoint(node: monoMergeMixer, bus: 0)
            ],
            fromBus: 0,
            format: stereoFormat
        )

        engine.connect(stereoOutGate, to: engine.mainMixerNode, fromBus: 0, toBus: 0, format: stereoFormat)
        engine.connect(monoMergeMixer, to: engine.mainMixerNode, fromBus: 0, toBus: 1, format: monoFormat)

        isGraphConnected = true
    }

    private func configureSpatialEnvironmentParameters() {
        spatialEnvironment.outputType = .headphones
        spatialEnvironment.listenerPosition = AVAudio3DPoint(x: 0, y: 0, z: 0)
        spatialEnvironment.distanceAttenuationParameters.distanceAttenuationModel = .inverse
        spatialEnvironment.distanceAttenuationParameters.referenceDistance = 1.0
        spatialEnvironment.distanceAttenuationParameters.maximumDistance = 20.0
        spatialEnvironment.distanceAttenuationParameters.rolloffFactor = 0.48

        spatialSourceMixer.renderingAlgorithm = .HRTFHQ
        spatialSourceMixer.sourceMode = .pointSource
        spatialSourceMixer.volume = 1.0
        let r = eightDDistance.orbitRadius
        spatialSourceMixer.position = AVAudio3DPoint(x: 0, y: 0, z: -r)
    }

    private func configureNightDynamicsProcessor() {
        let au = nightDynamicsProcessor.audioUnit
        AudioUnitSetParameter(au, AudioUnitParameterID(0), kAudioUnitScope_Global, 0, -24.0, 0)
        AudioUnitSetParameter(au, AudioUnitParameterID(1), kAudioUnitScope_Global, 0, 6.0, 0)
        AudioUnitSetParameter(au, AudioUnitParameterID(2), kAudioUnitScope_Global, 0, 1.0, 0)
        AudioUnitSetParameter(au, AudioUnitParameterID(4), kAudioUnitScope_Global, 0, 0.006, 0)
        AudioUnitSetParameter(au, AudioUnitParameterID(5), kAudioUnitScope_Global, 0, 0.28, 0)
        AudioUnitSetParameter(au, AudioUnitParameterID(6), kAudioUnitScope_Global, 0, 4.4, 0)
        nightDynamicsProcessor.bypass = !nightCinemaEnabled
    }

    private func configureLimiterParameters() {
        let preAU = dynamicsLimiter.audioUnit
        let normPre: AudioUnitParameterValue = (normalizationEnabled && !isPlayingExternalVideo) ? normalizationLevel.limiterPreGainDb : 0.0
        // Slight -1.5 dB headroom entering 3-branch 8D/Cinema sum prevents inter-branch clipping & hiss
        let spatialHeadroom: AudioUnitParameterValue = (isEightDEffectivelyActive || cinemaModeEnabled) ? -1.4 : 0.0
        AudioUnitSetParameter(preAU, kLimiterParam_AttackTime, kAudioUnitScope_Global, 0, 0.004, 0)
        AudioUnitSetParameter(preAU, kLimiterParam_DecayTime, kAudioUnitScope_Global, 0, 0.025, 0)
        AudioUnitSetParameter(preAU, kLimiterParam_PreGain, kAudioUnitScope_Global, 0, normPre + spatialHeadroom, 0)
        dynamicsLimiter.bypass = false

        // Final transparent brickwall ceiling right before hardware output -> zero "cız/tiz" DAC overload
        let postAU = masterSafetyLimiter.audioUnit
        AudioUnitSetParameter(postAU, kLimiterParam_AttackTime, kAudioUnitScope_Global, 0, 0.002, 0)
        AudioUnitSetParameter(postAU, kLimiterParam_DecayTime, kAudioUnitScope_Global, 0, 0.032, 0)
        AudioUnitSetParameter(postAU, kLimiterParam_PreGain, kAudioUnitScope_Global, 0, -0.4, 0)
        masterSafetyLimiter.bypass = false
    }

    private func connectDeckIfNeeded(_ deck: DeckID, format: AVAudioFormat) {
        if !isGraphConnected {
            setupFixedDownstreamGraph()
        }
        let state = deckState(deck)
        if let current = state.connectedFormat,
           current.sampleRate == format.sampleRate,
           current.channelCount == format.channelCount {
            return
        }

        let node = playerNode(for: deck)
        let mixer = deckMixer(for: deck)
        let savedVolume = mixer.outputVolume
        mixer.outputVolume = 0.0
        node.stop()
        node.reset()
        engine.disconnectNodeOutput(node)
        engine.connect(node, to: mixer, fromBus: 0, toBus: 0, format: format)
        mutateDeck(deck) { $0.connectedFormat = format }
        mixer.outputVolume = savedVolume
    }

    // MARK: - Throttled Real-Time Cinema Scene Analyzer Tap (<= 8 Hz main-thread dispatch, 0% idle CPU)

    private func updateCinemaTapState() {
        let shouldInstall = cinemaModeEnabled && isPlaying && isGraphConnected
        if shouldInstall {
            guard !isCinemaTapInstalled else { return }
            cinemaAnalyzer.reset()
            let analyzer = cinemaAnalyzer
            postLimiterMixer.installTap(onBus: 0, bufferSize: 4096, format: nil) { [weak self] buffer, _ in
                let metrics = analyzer.process(buffer: buffer)
                let now = CACurrentMediaTime()
                // Throttle main-thread modulation to ~8 Hz so UI scrolling & 60 FPS video stay silky smooth
                guard now - analyzer.lastDispatchMediaTime >= 0.125 else { return }
                analyzer.lastDispatchMediaTime = now
                DispatchQueue.main.async { [weak self] in
                    guard let self = self, self.cinemaModeEnabled, self.isPlaying else { return }
                    self.latestDialogueScore = metrics.dialogue
                    self.latestAtmosphereScore = metrics.atmosphere
                    self.latestLFEScore = metrics.lfe
                    self.applyCinemaSceneModulation()
                }
            }
            isCinemaTapInstalled = true
        } else {
            removeCinemaTapIfInstalled()
        }
    }

    private func removeCinemaTapIfInstalled() {
        guard isCinemaTapInstalled else { return }
        postLimiterMixer.removeTap(onBus: 0)
        isCinemaTapInstalled = false
    }

    private func applyCinemaSceneModulation() {
        guard cinemaModeEnabled else { return }

        let depthNorm = min(max(liveCinemaDepthValue / 100.0, 0.0), 1.0)
        let dialogueNorm = min(max(liveCinemaDialogueValue / 100.0, 0.0), 1.0)
        let lfeNorm = min(max(liveCinemaLFEValue / 100.0, 0.0), 1.0)

        let dlg = latestDialogueScore
        let atm = latestAtmosphereScore
        let lfe = latestLFEScore

        let baseHall = (0.12 + 0.38 * depthNorm) * (0.50 + 0.65 * atm)
        let dialogueDuck = 1.0 - min(0.75, dlg * dialogueNorm * 0.86)
        let targetWet = min(max(baseHall * dialogueDuck, 0.03), 0.52)
        wetReverbMixer.outputVolume = targetWet

        let atmospherePullback = min(0.12, targetWet * 0.20 * (1.0 - dlg * 0.7))
        directDryMixer.outputVolume = 0.94 - atmospherePullback
        directDryMixer.pan = monoAudioEnabled ? 0.0 : stereoBalance

        let nightLfeScale: Float = nightCinemaEnabled ? 0.52 : 1.0
        let subChannelGain = (0.12 + 0.42 * lfeNorm * (0.45 + 0.70 * lfe)) * nightLfeScale
        subBassAnchorMixer.outputVolume = min(max(subChannelGain, 0.0), 0.56)

        if cinemaVoicingEQ.bands.count >= 3 {
            cinemaVoicingEQ.bypass = false
            cinemaVoicingEQ.bands[0].gain = (0.8 + 3.4 * lfeNorm * (0.4 + 0.6 * lfe)) * nightLfeScale
            cinemaVoicingEQ.bands[1].gain = (0.8 + 3.4 * dialogueNorm * (0.35 + 0.65 * dlg))
            cinemaVoicingEQ.bands[2].gain = nightCinemaEnabled ? -2.6 : 0.0
        }
    }

    // MARK: - One-Tap Professional Listening Modes + Song Radio

    func applyListeningProfile(_ profile: ListeningProfile) {
        isApplyingListeningProfile = true
        defer { isApplyingListeningProfile = false }

        activeListeningProfile = profile
        switch profile {
        case .musicHiFi:
            cinemaModeEnabled = false
            nightCinemaEnabled = false
            eightDEnabled = false
            reverbEnabled = false
            bassBoost = 0
            clarityBoost = 0
            if eqPreset == "Oyun (FPS)" || eqPreset == "Vokal" {
                eqGains = EQPreset.all[0].gains
                eqPreset = "Düz"
                eqEnabled = false
            }

        case .deep8D:
            if monoAudioEnabled { monoAudioEnabled = false }
            cinemaModeEnabled = false
            nightCinemaEnabled = false
            reverbEnabled = false
            if eightDDepth < 20 { eightDDepth = 65 }
            eightDEnabled = true

        case .cinema:
            if monoAudioEnabled { monoAudioEnabled = false }
            eightDEnabled = false
            nightCinemaEnabled = false
            reverbEnabled = false
            if cinemaDepth < 20 { cinemaDepth = 70 }
            if cinemaDialogueClarity < 20 { cinemaDialogueClarity = 65 }
            if cinemaLFELevel < 15 { cinemaLFELevel = 55 }
            cinemaModeEnabled = true

        case .nightCinema:
            eightDEnabled = false
            reverbEnabled = false
            if cinemaDepth < 20 { cinemaDepth = 55 }
            cinemaDialogueClarity = max(cinemaDialogueClarity, 78)
            cinemaLFELevel = min(cinemaLFELevel, 35)
            nightCinemaEnabled = true
            cinemaModeEnabled = true

        case .gamingFPS:
            if monoAudioEnabled { monoAudioEnabled = false }
            cinemaModeEnabled = false
            nightCinemaEnabled = false
            eightDEnabled = false
            reverbEnabled = false
            if let fpsPreset = EQPreset.all.first(where: { $0.name == "Oyun (FPS)" }) {
                applyPreset(fpsPreset)
            }
            bassBoost = 10
            clarityBoost = 40

        case .podcastVoice:
            cinemaModeEnabled = false
            nightCinemaEnabled = false
            eightDEnabled = false
            reverbEnabled = false
            if let vocalPreset = EQPreset.all.first(where: { $0.name == "Vokal" }) {
                applyPreset(vocalPreset)
            }
            bassBoost = 0
            clarityBoost = 30
            normalizationEnabled = true
            normalizationLevel = .normal
        }

        configureNightDynamicsProcessor()
        configureLimiterParameters()
        applyReverbPreset()
        updateSpatialNodes()
        updateEightDTimer()
        updateCinemaTapState()
        Haptics.medium()
        LibraryStore.shared.showToast("Mod: \(profile.rawValue)")
    }

    private func syncListeningProfileTagIfAutomatic() {
        guard !isApplyingListeningProfile else { return }
        if cinemaModeEnabled {
            activeListeningProfile = nightCinemaEnabled ? .nightCinema : .cinema
        } else if eightDEnabled {
            activeListeningProfile = .deep8D
        } else if activeListeningProfile == .cinema || activeListeningProfile == .nightCinema || activeListeningProfile == .deep8D {
            activeListeningProfile = .musicHiFi
        }
    }

    /// Spotify-style "Song Radio": creates a cohesive 25-track mix seeded from the target song and plays immediately.
    func startSongRadio(seed: Song) {
        let all = LibraryStore.shared.songs
        guard !all.isEmpty else { return }
        let others = all.filter { $0.id != seed.id }
        let seedArtist = seed.artist.trimmingCharacters(in: .whitespacesAndNewlines)
        let seedAlbum = seed.album.trimmingCharacters(in: .whitespacesAndNewlines)
        let knownArtist = !seedArtist.isEmpty && seedArtist != "Bilinmeyen Sanatçı"
        let knownAlbum = !seedAlbum.isEmpty && seedAlbum != "Bilinmeyen Albüm"

        let scored = others.map { candidate -> (Song, Int) in
            var score = Int.random(in: 0...8)
            if knownArtist && candidate.artist.caseInsensitiveCompare(seedArtist) == .orderedSame { score += 45 }
            if knownAlbum && candidate.album.caseInsensitiveCompare(seedAlbum) == .orderedSame { score += 28 }
            if candidate.folderName == seed.folderName { score += 14 }
            if candidate.isFavorite { score += 16 }
            if abs(candidate.duration - seed.duration) < 55 { score += 10 }
            score += min(candidate.playCount * 2, 16)
            return (candidate, score)
        }
        .sorted { $0.1 > $1.1 }
        .prefix(24)
        .map { $0.0 }

        shuffleEnabled = false
        let radioQueue = [seed] + scored
        play(songs: radioQueue, startAt: 0)
        Haptics.success()
        LibraryStore.shared.showToast("\"\(seed.title)\" Radyosu başlatıldı (\(radioQueue.count) şarkı)")
    }

    // MARK: - Lock Screen & Remote Commands (Fixed: Previous Track ⏮ Always Visible + Reliable Wake)

    private func setupRemoteCommands() {
        let center = MPRemoteCommandCenter.shared()

        // CRITICAL iOS Lock-Screen Rule:
        // Disabling feedback/skip commands ensures iOS Lock Screen & Control Center ALWAYS shows [⏮ Previous] [▶/⏸] [⏭ Next]!
        center.likeCommand.isEnabled = false
        center.dislikeCommand.isEnabled = false
        center.bookmarkCommand.isEnabled = false
        center.skipForwardCommand.isEnabled = false
        center.skipBackwardCommand.isEnabled = false

        center.playCommand.isEnabled = true
        center.playCommand.addTarget { [weak self] _ in
            guard let self = self else { return .commandFailed }
            self.playFromRemoteOrUI()
            return self.currentSong != nil || self.isPlayingExternalVideo ? .success : .noActionableNowPlayingItem
        }
        center.pauseCommand.isEnabled = true
        center.pauseCommand.addTarget { [weak self] _ in
            self?.pause()
            return .success
        }
        center.togglePlayPauseCommand.isEnabled = true
        center.togglePlayPauseCommand.addTarget { [weak self] _ in
            guard let self = self else { return .commandFailed }
            if self.isPlaying {
                self.pause()
            } else {
                self.playFromRemoteOrUI()
            }
            return .success
        }
        center.nextTrackCommand.isEnabled = true
        center.nextTrackCommand.addTarget { [weak self] _ in
            guard let self = self else { return .commandFailed }
            if self.isPlayingExternalVideo {
                self.skip(by: 10)
            } else {
                self.next()
            }
            return .success
        }
        center.previousTrackCommand.isEnabled = true
        center.previousTrackCommand.addTarget { [weak self] _ in
            guard let self = self else { return .commandFailed }
            if self.isPlayingExternalVideo {
                self.skip(by: -10)
            } else {
                self.previous()
            }
            return .success
        }
        center.changePlaybackPositionCommand.isEnabled = true
        center.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let e = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            self?.seek(to: e.positionTime)
            return .success
        }
        center.changeShuffleModeCommand.isEnabled = true
        center.changeShuffleModeCommand.addTarget { [weak self] _ in
            self?.toggleShuffle()
            return .success
        }
        center.changeRepeatModeCommand.isEnabled = true
        center.changeRepeatModeCommand.addTarget { [weak self] _ in
            self?.cycleRepeat()
            return .success
        }
    }

    /// Background-safe Lock Screen wake & play so iOS never suspends mid-start.
    private func playFromRemoteOrUI() {
        let bgTask = UIApplication.shared.beginBackgroundTask(withName: "VICA-RemotePlay", expirationHandler: nil)
        play()
        if bgTask != .invalid {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                UIApplication.shared.endBackgroundTask(bgTask)
            }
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
            self?.handleEngineConfigurationChange()
        })
        observers.append(nc.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self = self else { return }
            self.isInBackground = true
            self.flushListeningAnalytics(resetClock: false)
            self.updateTickTimer()
            if !self.isPlayingExternalVideo {
                self.savePlaybackState()
            }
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

    private func handleEngineConfigurationChange() {
        let wasPlaying = isPlaying
        let resumeTime = wasPlaying ? computeTime() : clock.time
        removeCinemaTapIfInstalled()
        cancelMicroFade(restoreUnity: true)
        cancelCrossfade(commitToActive: true)
        discardPreparedGapless()

        isGraphConnected = false
        mutateDeck(.a) {
            $0.connectedFormat = nil
            $0.token &+= 1
        }
        mutateDeck(.b) {
            $0.connectedFormat = nil
            $0.token &+= 1
        }
        playerNodeA.stop()
        playerNodeB.stop()

        setupFixedDownstreamGraph()
        applyEnhancerEQ()
        configureNightDynamicsProcessor()
        configureLimiterParameters()
        applyReverbPreset()
        applyMonoStereoRouting()
        updateSpatialNodes()

        if let file = deckState(activeDeck).file {
            connectDeckIfNeeded(activeDeck, format: file.processingFormat)
            rescheduleActiveDeck(at: resumeTime, play: wasPlaying, applyMicroFade: false)
        }
        updateCinemaTapState()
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
            flushListeningAnalytics(resetClock: true)
            cancelMicroFade(restoreUnity: true)
            if isCrossfading {
                cancelCrossfade(commitToActive: true)
            }
            if isPlaying {
                clock.time = computeTime()
                playerNodeA.pause()
                playerNodeB.pause()
                isPlaying = false
                updateTickTimer()
                updateEightDTimer()
                updateCinemaTapState()
                updateNowPlaying()
            }
        case .ended:
            if let optRaw = info[AVAudioSessionInterruptionOptionKey] as? UInt,
               AVAudioSession.InterruptionOptions(rawValue: optRaw).contains(.shouldResume) {
                try? AVAudioSession.sharedInstance().setActive(true)
                if !isGraphConnected {
                    setupFixedDownstreamGraph()
                }
                rescheduleActiveDeck(at: clock.time, play: true, applyMicroFade: false)
            }
        @unknown default:
            break
        }
    }

    // MARK: - Warm, Fizz-Free Deep 8D Binaural, Cinema & Reverb DSP

    private func applyMonoStereoRouting() {
        stereoOutGate.outputVolume = monoAudioEnabled ? 0.0 : 1.0
        monoMergeMixer.outputVolume = monoAudioEnabled ? 1.0 : 0.0
    }

    private func applyEQ() {
        for (i, band) in eq.bands.enumerated() where i < eqGains.count {
            band.gain = eqGains[i]
        }
    }

    private func applyEnhancerEQ(liveBass: Float? = nil, liveClarity: Float? = nil) {
        let b = liveBass ?? bassBoost
        let c = liveClarity ?? clarityBoost
        liveBassBoostValue = b
        liveClarityBoostValue = c

        guard enhancerEQ.bands.count >= 3 else { return }
        let lowGain = (b / 100.0) * 7.5 + outputProfile.lowShelfGainDb
        let midGain = outputProfile.midGainDb
        let highGain = (c / 100.0) * 6.5 + outputProfile.highShelfGainDb

        enhancerEQ.bands[0].gain = min(max(lowGain, -12), 12)
        enhancerEQ.bands[1].frequency = outputProfile.midFrequencyHz
        enhancerEQ.bands[1].gain = min(max(midGain, -12), 12)
        enhancerEQ.bands[2].gain = min(max(highGain, -12), 12)

        let isFlat = abs(lowGain) < 0.05 && abs(midGain) < 0.05 && abs(highGain) < 0.05
        enhancerEQ.bypass = isFlat
    }

    private func applyReverbPreset() {
        // Warm studio damping ALWAYS enabled on reverb tail so high-frequency Schroeder ringing ("cız/tiz") never occurs!
        reverbDampingEQ.bypass = false
        if cinemaModeEnabled {
            reverb.loadFactoryPreset(.largeHall2)
            if reverbDampingEQ.bands.count >= 2 {
                reverbDampingEQ.bands[0].frequency = 2350
                reverbDampingEQ.bands[1].frequency = 120
            }
        } else if isEightDEffectivelyActive && !reverbEnabled {
            switch eightDDistance {
            case .near:
                reverb.loadFactoryPreset(.mediumHall)
                if reverbDampingEQ.bands.count >= 2 {
                    reverbDampingEQ.bands[0].frequency = 4400
                    reverbDampingEQ.bands[1].frequency = 135
                }
            case .medium:
                reverb.loadFactoryPreset(.largeHall2)
                if reverbDampingEQ.bands.count >= 2 {
                    reverbDampingEQ.bands[0].frequency = 3900
                    reverbDampingEQ.bands[1].frequency = 135
                }
            case .far:
                reverb.loadFactoryPreset(.cathedral)
                if reverbDampingEQ.bands.count >= 2 {
                    reverbDampingEQ.bands[0].frequency = 3500
                    reverbDampingEQ.bands[1].frequency = 140
                }
            }
        } else {
            if reverbDampingEQ.bands.count >= 2 {
                reverbDampingEQ.bands[0].frequency = 5200
                reverbDampingEQ.bands[1].frequency = 115
            }
            switch reverbStyle {
            case .room: reverb.loadFactoryPreset(.mediumRoom)
            case .hall: reverb.loadFactoryPreset(.largeHall2)
            case .cathedral: reverb.loadFactoryPreset(.cathedral)
            case .plate: reverb.loadFactoryPreset(.plate)
            }
        }
        reverb.wetDryMix = 100
    }

    private func updateSpatialNodes(liveDepth: Float? = nil, liveWetDry: Float? = nil) {
        let depthVal = liveDepth ?? eightDDepth
        let wetVal = liveWetDry ?? reverbWetDry
        liveEightDDepthValue = depthVal
        liveReverbWetDryValue = wetVal

        if cinemaModeEnabled {
            binauralOutputMixer.outputVolume = 0.0
            reverb.bypass = false
            subBassFilter.bypass = false
            applyCinemaSceneModulation()
            return
        }

        if nightCinemaEnabled && cinemaVoicingEQ.bands.count >= 3 {
            cinemaVoicingEQ.bypass = false
            cinemaVoicingEQ.bands[0].gain = 0
            cinemaVoicingEQ.bands[1].gain = 1.6
            cinemaVoicingEQ.bands[2].gain = -2.0
        } else {
            cinemaVoicingEQ.bypass = true
        }

        if isEightDEffectivelyActive {
            directDryMixer.outputVolume = 0.0
            directDryMixer.pan = 0.0
            reverb.bypass = false
            headShadowFilter.bypass = false
            subBassFilter.bypass = false
            applyEightDFrame(phase: eightDPhase, depthPercent: depthVal, manualWetPercent: wetVal)
        } else {
            binauralOutputMixer.outputVolume = 0.0
            subBassAnchorMixer.outputVolume = 0.0
            directDryMixer.pan = monoAudioEnabled ? 0.0 : stereoBalance

            if reverbEnabled {
                reverb.bypass = false
                let wetNorm = min(max(wetVal / 100.0, 0), 0.85)
                wetReverbMixer.outputVolume = wetNorm * 0.58
                directDryMixer.outputVolume = 1.0 - wetNorm * 0.24
            } else {
                wetReverbMixer.outputVolume = 0.0
                reverb.bypass = true
                directDryMixer.outputVolume = 1.0
            }
        }
    }

    /// Clean, headroom-calibrated 8D frame update (velvety hall depth, zero metallic fizz, zero DAC overload).
    private func applyEightDFrame(phase: Double, depthPercent: Float, manualWetPercent: Float) {
        let depthNorm = min(max(depthPercent / 100.0, 0.0), 1.0)
        let radius = eightDDistance.orbitRadius

        let x: Float
        let y: Float
        let z: Float

        switch eightDOrbit {
        case .horizontal360:
            // Slight organic elliptical breath makes front-to-back concert stage noticeably deeper
            let radialMod = radius * (1.0 + 0.12 * Float(max(0.0, -cos(phase))))
            x = radialMod * Float(sin(phase))
            y = 0.09 * radius * Float(sin(phase * 2.0))
            z = -radialMod * Float(cos(phase))
        case .figureEight:
            x = radius * Float(sin(phase))
            y = 0.22 * radius * Float(sin(phase * 2.0))
            z = -radius * 0.90 * Float(sin(phase * 2.0))
        case .risingSpiral:
            let verticalWave = Float(sin(phase * 0.5))
            let radialBreath = radius * (0.85 + 0.22 * (0.5 - 0.5 * Float(cos(phase * 0.5))))
            x = radialBreath * Float(sin(phase))
            y = 0.72 * radius * verticalWave
            z = -radialBreath * Float(cos(phase))
        }

        spatialSourceMixer.position = AVAudio3DPoint(x: x, y: y, z: z)

        let normalizedZ = min(max(z / max(radius, 0.5), -1.0), 1.0)
        let rearFactor = max(0.0, normalizedZ)
        let effectiveRear = rearFactor * (0.32 + 0.68 * depthNorm)

        // Smooth natural pinna occlusion (16.5 kHz front -> 3.6 kHz behind head, gentle Q=1.15)
        let cutoffHz = 16500.0 * powf(3600.0 / 16500.0, effectiveRear)
        if headShadowFilter.bands.count >= 3 {
            headShadowFilter.bands[1].frequency = min(max(cutoffHz, 3600), 16500)
            headShadowFilter.bands[2].gain = 0.9 + 1.4 * effectiveRear
        }

        // Calibrated non-clipping makeup gain (0.76x scaling prevents post-HRTF DAC clipping)
        let calibratedMakeup = eightDDistance.binauralMakeupGain * 0.76
        let rearDryAttenuation = 1.0 - (0.17 * effectiveRear)
        binauralOutputMixer.outputVolume = calibratedMakeup * rearDryAttenuation

        // Tight, warm centered sub-bass foundation (< 88 Hz)
        subBassAnchorMixer.outputVolume = 0.34 + 0.16 * depthNorm

        // Warm 3.5–4.4 kHz damped stationary hall reflections (zero sibilant "cız", deep rear swell)
        let userFloor: Float = reverbEnabled ? (manualWetPercent / 100.0) * 0.42 : 0.0
        let baseHall = max(userFloor, (eightDDistance.baseWetGain * 0.62) * (0.35 + 0.80 * depthNorm))
        let dynamicRearBoost = baseHall * (eightDDistance.rearWetBoostFactor * rearFactor * (0.45 + 0.55 * depthNorm))
        wetReverbMixer.outputVolume = min(max(baseHall + dynamicRearBoost, 0.04), 0.46)
    }

    // MARK: - Timers & Lock-Screen Safe Engine Sleep

    private func updateTickTimer() {
        let needsBackgroundMonitor = (!isPlayingExternalVideo && (crossfadeSeconds >= 1.0 || gaplessPlaybackEnabled))
            || (loopA != nil && loopB != nil)
            || sleepTimerEnd != nil
        let needsTick = isPlaying && (!isInBackground || needsBackgroundMonitor)

        if needsTick {
            let desiredInterval: TimeInterval = isInBackground ? 0.5 : 0.25
            if let existing = tickTimer, abs(existing.timeInterval - desiredInterval) > 0.04 {
                existing.invalidate()
                tickTimer = nil
            }
            if tickTimer == nil {
                let timer = Timer(timeInterval: desiredInterval, repeats: true) { [weak self] _ in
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
        if isPlaying && isEightDEffectivelyActive {
            if eightDTimer == nil {
                let dt = 1.0 / 24.0 // 24 Hz smooth spatial updates with minimal CPU
                let timer = Timer(timeInterval: dt, repeats: true) { [weak self] _ in
                    guard let self = self, self.isPlaying, self.isEightDEffectivelyActive else { return }
                    self.eightDPhase += dt * self.eightDSpeed.angularSpeed
                    if self.eightDPhase > .pi * 4.0 {
                        self.eightDPhase -= .pi * 4.0
                    }
                    self.applyEightDFrame(
                        phase: self.eightDPhase,
                        depthPercent: self.liveEightDDepthValue,
                        manualWetPercent: self.liveReverbWetDryValue
                    )
                }
                RunLoop.main.add(timer, forMode: .common)
                eightDTimer = timer
            }
        } else {
            eightDTimer?.invalidate()
            eightDTimer = nil
            if !isEightDEffectivelyActive {
                updateSpatialNodes()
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
        DispatchQueue.main.asyncAfter(deadline: .now() + 5.0, execute: work)
    }

    private func sleepEngineImmediately() {
        idleStopWorkItem?.cancel()
        idleStopWorkItem = nil
        removeCinemaTapIfInstalled()
        if engine.isRunning && !isPlaying {
            // CRITICAL Lock-Screen Wake Fix:
            // Increment tokens and stop playerNodes (keeping file & clock.time!) BEFORE engine.pause(),
            // so waking the engine later from the Lock Screen NEVER fires a stale segment-finished callback!
            mutateDeck(.a) { $0.token &+= 1 }
            mutateDeck(.b) { $0.token &+= 1 }
            playerNodeA.stop()
            playerNodeB.stop()
            engine.pause()
        }
    }

    private func startEngineIfNeeded() throws {
        idleStopWorkItem?.cancel()
        idleStopWorkItem = nil
        if !isGraphConnected {
            setupFixedDownstreamGraph()
        }
        if !engine.isRunning {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .default, options: [])
            try session.setActive(true, options: [])
            engine.prepare()
            try engine.start()
        }
        applyMasterOutputVolume()
    }

    // MARK: - Anti-Pop Micro-Fade (Foreground Only; Synchronous in Background for Lock-Screen Reliability)

    private func cancelMicroFade(restoreUnity: Bool) {
        microFadeTimer?.invalidate()
        microFadeTimer = nil
        microFadeToken &+= 1
        if restoreUnity {
            microFadeGain = 1.0
            applyMasterOutputVolume()
        }
    }

    private func runMicroFade(from startGain: Float, to endGain: Float, durationMs: Double, completion: (() -> Void)? = nil) {
        microFadeTimer?.invalidate()
        microFadeToken &+= 1
        let capturedToken = microFadeToken

        guard smoothTransitionsEnabled, !isInBackground, durationMs > 10 else {
            microFadeGain = endGain
            applyMasterOutputVolume()
            completion?()
            return
        }

        let steps = max(4, Int((durationMs / 16.0).rounded()))
        let interval = (durationMs / 1000.0) / Double(steps)
        var currentStep = 0
        microFadeGain = startGain
        applyMasterOutputVolume()

        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] t in
            guard let self = self, self.microFadeToken == capturedToken else {
                t.invalidate()
                return
            }
            currentStep += 1
            let progress = min(1.0, Float(currentStep) / Float(steps))
            self.microFadeGain = startGain + (endGain - startGain) * progress
            self.applyMasterOutputVolume()
            if currentStep >= steps {
                t.invalidate()
                self.microFadeTimer = nil
                completion?()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        microFadeTimer = timer
    }

    // MARK: - Loudness Normalization

    private func applyNormalization(for song: Song, on deck: DeckID, animated: Bool) {
        if let cachedRms = LoudnessAnalyzer.shared.cachedRmsDb(for: song.id) {
            let db = LoudnessAnalyzer.shared.gainDb(forMeasuredRms: cachedRms, level: normalizationLevel)
            let lin = LoudnessAnalyzer.shared.linearGain(forMeasuredRms: cachedRms, level: normalizationLevel)
            setDeckNormalization(deck: deck, linearGain: lin, gainDb: db, animated: animated)
            return
        }

        setDeckNormalization(deck: deck, linearGain: 1.0, gainDb: 0.0, animated: false)
        let targetSongID = song.id
        LoudnessAnalyzer.shared.analyze(song: song) { [weak self] measuredRms in
            guard let self = self else { return }
            guard self.deckState(deck).song?.id == targetSongID else { return }
            let db = LoudnessAnalyzer.shared.gainDb(forMeasuredRms: measuredRms, level: self.normalizationLevel)
            let lin = LoudnessAnalyzer.shared.linearGain(forMeasuredRms: measuredRms, level: self.normalizationLevel)
            self.setDeckNormalization(deck: deck, linearGain: lin, gainDb: db, animated: true)
        }
    }

    private func setDeckNormalization(deck: DeckID, linearGain: Float, gainDb: Float, animated: Bool) {
        if deck == activeDeck {
            currentTrackGainDb = (normalizationEnabled && !isPlayingExternalVideo) ? gainDb : 0.0
        }
        let oldLinear = deckState(deck).normLinearGain
        mutateDeck(deck) { $0.normDb = gainDb }

        guard animated, isPlaying, !isInBackground, deck == activeDeck, abs(linearGain - oldLinear) > 0.03 else {
            normRampTimer?.invalidate()
            normRampTimer = nil
            mutateDeck(deck) { $0.normLinearGain = linearGain }
            syncDeckMixerVolume(deck)
            return
        }

        normRampTimer?.invalidate()
        let steps = 8
        var step = 0
        let timer = Timer(timeInterval: 0.022, repeats: true) { [weak self] t in
            guard let self = self else { t.invalidate(); return }
            step += 1
            let p = min(1.0, Float(step) / Float(steps))
            let interp = oldLinear + (linearGain - oldLinear) * p
            self.mutateDeck(deck) { $0.normLinearGain = interp }
            self.syncDeckMixerVolume(deck)
            if step >= steps {
                t.invalidate()
                self.normRampTimer = nil
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        normRampTimer = timer
    }

    private func refreshActiveNormalizationGains(animated: Bool) {
        for deck in [DeckID.a, DeckID.b] {
            if let song = deckState(deck).song {
                if let rms = LoudnessAnalyzer.shared.cachedRmsDb(for: song.id) {
                    let db = LoudnessAnalyzer.shared.gainDb(forMeasuredRms: rms, level: normalizationLevel)
                    let lin = LoudnessAnalyzer.shared.linearGain(forMeasuredRms: rms, level: normalizationLevel)
                    setDeckNormalization(deck: deck, linearGain: lin, gainDb: db, animated: animated && deck == activeDeck)
                } else {
                    applyNormalization(for: song, on: deck, animated: animated)
                }
            } else {
                syncDeckMixerVolume(deck)
            }
        }
        if !normalizationEnabled || isPlayingExternalVideo {
            currentTrackGainDb = 0.0
        }
    }

    // MARK: - Scheduling, Rescheduling & Sample-Accurate Playback Clock

    func precisePlaybackTime() -> Double {
        isPlaying ? computeTime() : clock.time
    }

    private func stopDeck(_ deck: DeckID, clearFile: Bool = true) {
        mutateDeck(deck) {
            $0.token &+= 1
            $0.fadeEnvelope = 0.0
            if clearFile {
                $0.file = nil
                $0.song = nil
                $0.seekOffsetFrames = 0
            }
        }
        syncDeckMixerVolume(deck)
        playerNode(for: deck).stop()
    }

    @discardableResult
    private func scheduleDeck(_ deck: DeckID, from frame: AVAudioFramePosition) -> Int {
        guard let file = deckState(deck).file else { return deckState(deck).token }
        let start = max(0, min(frame, file.length))
        let remaining = file.length - start

        var capturedToken = 0
        mutateDeck(deck) {
            $0.seekOffsetFrames = start
            $0.token &+= 1
            capturedToken = $0.token
        }

        guard remaining > 0 else {
            DispatchQueue.main.async { [weak self] in
                guard let self = self, self.deckState(deck).token == capturedToken else { return }
                self.handleDeckFinished(deck)
            }
            return capturedToken
        }

        let node = playerNode(for: deck)
        node.scheduleSegment(
            file,
            startingFrame: start,
            frameCount: AVAudioFrameCount(remaining),
            at: nil,
            completionCallbackType: .dataPlayedBack
        ) { [weak self] _ in
            DispatchQueue.main.async {
                guard let self = self, self.deckState(deck).token == capturedToken else { return }
                self.handleDeckFinished(deck)
            }
        }
        return capturedToken
    }

    private func rescheduleActiveDeck(at time: Double, play shouldPlay: Bool, applyMicroFade: Bool) {
        guard let file = deckState(activeDeck).file else { return }
        cancelCrossfade(commitToActive: true)
        discardPreparedGapless()
        cancelMicroFade(restoreUnity: !applyMicroFade)

        connectDeckIfNeeded(activeDeck, format: file.processingFormat)
        if shouldPlay {
            do {
                try startEngineIfNeeded()
            } catch {
                errorMessage = "Ses motoru başlatılamadı"
                return
            }
        }

        let node = playerNode(for: activeDeck)
        mutateDeck(activeDeck) {
            $0.token &+= 1
            $0.fadeEnvelope = 1.0
        }
        syncDeckMixerVolume(activeDeck)
        node.stop()

        let clampedTime = min(max(0, time), max(0, duration))
        let startFrame = AVAudioFramePosition(clampedTime * file.processingFormat.sampleRate)
        scheduleDeck(activeDeck, from: startFrame)

        if shouldPlay {
            if applyMicroFade && smoothTransitionsEnabled && !isInBackground {
                microFadeGain = 0.05
                applyMasterOutputVolume()
                node.play()
                runMicroFade(from: 0.05, to: 1.0, durationMs: 110)
            } else {
                microFadeGain = 1.0
                applyMasterOutputVolume()
                node.play()
            }
            lastAnalyticsTimestamp = CACurrentMediaTime()
        } else {
            flushListeningAnalytics(resetClock: true)
        }

        isPlaying = shouldPlay
        clock.time = clampedTime
        updateTickTimer()
        updateEightDTimer()
        updateCinemaTapState()
        if !shouldPlay {
            scheduleIdleEngineSleep()
        }
        updateNowPlaying()
    }

    private func computeTime(for deck: DeckID? = nil) -> Double {
        let targetDeck = deck ?? activeDeck
        let state = deckState(targetDeck)
        guard let file = state.file else { return clock.time }
        let sampleRate = file.processingFormat.sampleRate
        guard sampleRate > 0 else { return 0 }
        let maxDur = Double(file.length) / sampleRate
        let node = playerNode(for: targetDeck)
        if engine.isRunning,
           node.isPlaying,
           let nodeTime = node.lastRenderTime,
           nodeTime.isSampleTimeValid,
           let playerTime = node.playerTime(forNodeTime: nodeTime),
           playerTime.sampleTime >= 0 {
            let t = Double(state.seekOffsetFrames + playerTime.sampleTime) / sampleRate
            if t.isFinite {
                return min(max(0, t), maxDur)
            }
        }
        return min(max(0, Double(state.seekOffsetFrames) / sampleRate), maxDur)
    }

    private func tick() {
        guard isPlaying else { return }
        let t = computeTime()
        if !isInBackground {
            clock.time = t
        }

        // Accumulate real listening seconds for Monthly/Yearly Recap every ~12s
        if !isPlayingExternalVideo, let last = lastAnalyticsTimestamp {
            let now = CACurrentMediaTime()
            if now - last >= 12.0 {
                flushListeningAnalytics(resetClock: false)
            }
        } else if !isPlayingExternalVideo {
            lastAnalyticsTimestamp = CACurrentMediaTime()
        }

        if let a = loopA, let b = loopB, b > a + 0.5 {
            if t >= b {
                rescheduleActiveDeck(at: a, play: true, applyMicroFade: smoothTransitionsEnabled)
                return
            }
        } else if !isPlayingExternalVideo && !sleepAtEndOfTrack && duration > 1.5 {
            let remaining = max(0, duration - t)

            if crossfadeSeconds >= 1.0 && !isCrossfading && duration >= 4.0 {
                let effectiveWindow = min(Double(crossfadeSeconds), max(1.0, duration * 0.45))
                if remaining <= effectiveWindow && remaining > 0.15 {
                    triggerCrossfadeTransition(remaining: remaining)
                }
            } else if crossfadeSeconds < 1.0 && gaplessPlaybackEnabled && preparedGapless == nil && remaining <= 2.3 && remaining > 0.1 {
                prepareGaplessNextTrackIfPossible()
            }
        }

        if let end = sleepTimerEnd, Date() >= end {
            cancelSleepTimer()
            pause()
        }
    }

    // MARK: - External Cinema Video Audio Bridge

    private var externalVideoTitle: String?

    @discardableResult
    func startExternalVideoAudio(audioURL: URL, title: String) throws -> Double {
        flushListeningAnalytics(resetClock: true)
        if !isPlayingExternalVideo {
            savePlaybackState()
        }

        clearLoop()
        cancelMicroFade(restoreUnity: true)
        cancelCrossfade(commitToActive: false)
        discardPreparedGapless()
        stopDeck(.a)
        stopDeck(.b)

        let file = try AVAudioFile(forReading: audioURL)
        let format = file.processingFormat
        guard format.sampleRate > 0, file.length > 0 else {
            throw NSError(domain: "VICACinema", code: -2)
        }

        isPlayingExternalVideo = true
        externalVideoTitle = title
        activeDeck = .a

        if !cinemaModeEnabled && !eightDEnabled {
            applyListeningProfile(.cinema)
        }

        connectDeckIfNeeded(activeDeck, format: format)
        let trackDuration = Double(file.length) / format.sampleRate
        mutateDeck(activeDeck) {
            $0.file = file
            $0.song = nil
            $0.normLinearGain = 1.0
            $0.normDb = 0.0
            $0.fadeEnvelope = 1.0
        }
        syncDeckMixerVolume(activeDeck)

        duration = trackDuration
        clock.time = 0
        currentTrackGainDb = 0

        try startEngineIfNeeded()
        scheduleDeck(activeDeck, from: 0)
        microFadeGain = 1.0
        applyMasterOutputVolume()
        playerNode(for: activeDeck).play()
        isPlaying = true

        updateTickTimer()
        updateEightDTimer()
        updateCinemaTapState()
        updateNowPlaying()
        return trackDuration
    }

    func stopExternalVideoAudio() {
        guard isPlayingExternalVideo else { return }
        cancelMicroFade(restoreUnity: true)
        stopDeck(.a)
        stopDeck(.b)
        isPlaying = false
        isPlayingExternalVideo = false
        externalVideoTitle = nil
        clock.time = 0
        duration = 0
        updateTickTimer()
        updateEightDTimer()
        updateCinemaTapState()
        restorePlaybackState()
        if !isPlaying {
            scheduleIdleEngineSleep()
        }
        updateNowPlaying()
    }

    // MARK: - Next Track Resolution, Autoplay, Gapless & Crossfade

    private func resolveAutomaticNextTrack() -> (song: Song, index: Int)? {
        guard !queue.isEmpty, !isPlayingExternalVideo else { return nil }

        if repeatMode == .one, let current = currentSong {
            return (current, currentIndex)
        }
        if currentIndex + 1 < queue.count {
            let nextIdx = currentIndex + 1
            return (queue[nextIdx], nextIdx)
        }
        if repeatMode == .all {
            return (queue[0], 0)
        }
        if autoplayEnabled, appendAutoplayRecommendations() {
            let nextIdx = currentIndex + 1
            if queue.indices.contains(nextIdx) {
                return (queue[nextIdx], nextIdx)
            }
        }
        return nil
    }

    @discardableResult
    private func appendAutoplayRecommendations() -> Bool {
        let allSongs = LibraryStore.shared.songs
        guard allSongs.count > 1 || (allSongs.count == 1 && allSongs.first?.id != currentSong?.id) else {
            return false
        }

        let recentWindowIDs = Set(queue.suffix(min(queue.count, 25)).map { $0.id })
        let currentID = currentSong?.id
        var pool = allSongs.filter { !recentWindowIDs.contains($0.id) && $0.id != currentID }
        if pool.isEmpty {
            pool = allSongs.filter { $0.id != currentID }
        }
        guard !pool.isEmpty else { return false }

        let curArtist = (currentSong?.artist ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let curAlbum = (currentSong?.album ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let hasKnownArtist = !curArtist.isEmpty && curArtist != "Bilinmeyen Sanatçı"
        let hasKnownAlbum = !curAlbum.isEmpty && curAlbum != "Bilinmeyen Albüm"

        let ranked = pool.sorted { lhs, rhs in
            func score(_ s: Song) -> Int {
                var pts = 0
                if hasKnownArtist && s.artist.caseInsensitiveCompare(curArtist) == .orderedSame { pts += 50 }
                if hasKnownAlbum && s.album.caseInsensitiveCompare(curAlbum) == .orderedSame { pts += 30 }
                if s.isFavorite { pts += 20 }
                pts += min(s.playCount * 2, 18)
                return pts
            }
            let sL = score(lhs)
            let sR = score(rhs)
            if sL != sR { return sL > sR }
            return lhs.addedAt > rhs.addedAt
        }

        let batch = Array(ranked.prefix(8))
        guard let first = batch.first else { return false }
        queue.append(contentsOf: batch)
        originalQueue.append(contentsOf: batch)
        LibraryStore.shared.showToast("Otomatik çalma: \(first.title)")
        return true
    }

    private func discardPreparedGapless() {
        guard let prep = preparedGapless else { return }
        preparedGapless = nil
        if prep.deck != activeDeck && !isCrossfading {
            stopDeck(prep.deck)
        }
    }

    private func invalidatePreparedGaplessIfMismatch() {
        guard let prep = preparedGapless else { return }
        if repeatMode == .one {
            if prep.song.id != currentSong?.id { discardPreparedGapless() }
            return
        }
        let expectedIndex = currentIndex + 1
        if queue.indices.contains(expectedIndex) {
            if queue[expectedIndex].id != prep.song.id { discardPreparedGapless() }
        } else if repeatMode == .all, !queue.isEmpty {
            if queue[0].id != prep.song.id { discardPreparedGapless() }
        } else {
            discardPreparedGapless()
        }
    }

    private func prepareGaplessNextTrackIfPossible() {
        guard preparedGapless == nil, !isCrossfading, !isPlayingExternalVideo, loopA == nil, !sleepAtEndOfTrack else { return }
        guard let nextTarget = resolveAutomaticNextTrack() else { return }
        let nextDeck = activeDeck.opposite

        do {
            let nextFile = try AVAudioFile(forReading: nextTarget.song.fileURL)
            let format = nextFile.processingFormat
            guard format.sampleRate > 0, nextFile.length > 0 else { return }

            stopDeck(nextDeck)
            connectDeckIfNeeded(nextDeck, format: format)
            mutateDeck(nextDeck) {
                $0.file = nextFile
                $0.song = nextTarget.song
                $0.fadeEnvelope = 0.0
            }
            applyNormalization(for: nextTarget.song, on: nextDeck, animated: false)
            syncDeckMixerVolume(nextDeck)

            let token = scheduleDeck(nextDeck, from: 0)
            playerNode(for: nextDeck).prepare(withFrameCount: 8192)
            let nextDur = Double(nextFile.length) / format.sampleRate
            preparedGapless = PreparedGaplessTrack(
                deck: nextDeck,
                song: nextTarget.song,
                queueIndex: nextTarget.index,
                file: nextFile,
                duration: nextDur,
                token: token
            )
        } catch {
            stopDeck(nextDeck)
        }
    }

    private func cancelCrossfade(commitToActive: Bool) {
        crossfadeTimer?.invalidate()
        crossfadeTimer = nil
        if isCrossfading {
            isCrossfading = false
            if commitToActive {
                let inactive = activeDeck.opposite
                stopDeck(inactive)
                mutateDeck(activeDeck) { $0.fadeEnvelope = 1.0 }
                syncDeckMixerVolume(activeDeck)
            }
        }
    }

    private func triggerCrossfadeTransition(remaining: Double) {
        guard !isCrossfading, !isPlayingExternalVideo, loopA == nil, !sleepAtEndOfTrack else { return }
        guard let nextTarget = resolveAutomaticNextTrack() else { return }

        flushListeningAnalytics(resetClock: true)
        let outgoingDeck = activeDeck
        let incomingDeck = activeDeck.opposite
        discardPreparedGapless()

        do {
            try startEngineIfNeeded()
            let nextFile = try AVAudioFile(forReading: nextTarget.song.fileURL)
            let format = nextFile.processingFormat
            guard format.sampleRate > 0, nextFile.length > 0 else { return }

            stopDeck(incomingDeck)
            connectDeckIfNeeded(incomingDeck, format: format)
            mutateDeck(incomingDeck) {
                $0.file = nextFile
                $0.song = nextTarget.song
                $0.fadeEnvelope = 0.0
            }
            applyNormalization(for: nextTarget.song, on: incomingDeck, animated: false)
            syncDeckMixerVolume(incomingDeck)

            scheduleDeck(incomingDeck, from: 0)
            playerNode(for: incomingDeck).play()

            activeDeck = incomingDeck
            isCrossfading = true
            currentSong = nextTarget.song
            currentIndex = nextTarget.index
            duration = Double(nextFile.length) / format.sampleRate
            clock.time = 0
            isPlaying = true
            lastAnalyticsTimestamp = CACurrentMediaTime()
            currentTrackGainDb = normalizationEnabled ? deckState(incomingDeck).normDb : 0.0

            LibraryStore.shared.markPlayed(nextTarget.song.id)
            updateCinemaTapState()
            updateNowPlaying()
            savePlaybackState()

            let fadeSeconds = max(0.8, min(Double(crossfadeSeconds), remaining))
            let dt = 1.0 / 30.0
            var elapsed: Double = 0

            crossfadeTimer?.invalidate()
            let timer = Timer(timeInterval: dt, repeats: true) { [weak self] t in
                guard let self = self, self.isCrossfading else {
                    t.invalidate()
                    return
                }
                elapsed += dt
                let progress = Float(min(1.0, elapsed / fadeSeconds))
                let outEnvelope = cosf(progress * (.pi * 0.5))
                let inEnvelope = sinf(progress * (.pi * 0.5))

                self.mutateDeck(outgoingDeck) { $0.fadeEnvelope = outEnvelope }
                self.mutateDeck(incomingDeck) { $0.fadeEnvelope = inEnvelope }
                self.syncDeckMixerVolume(outgoingDeck)
                self.syncDeckMixerVolume(incomingDeck)

                if progress >= 1.0 {
                    t.invalidate()
                    self.crossfadeTimer = nil
                    self.isCrossfading = false
                    self.stopDeck(outgoingDeck)
                    self.mutateDeck(incomingDeck) { $0.fadeEnvelope = 1.0 }
                    self.syncDeckMixerVolume(incomingDeck)
                }
            }
            RunLoop.main.add(timer, forMode: .common)
            crossfadeTimer = timer
        } catch {
            isCrossfading = false
            stopDeck(incomingDeck)
        }
    }

    // MARK: - Loading & Track Completion

    private func load(_ song: Song, autoplay: Bool, startTime: Double = 0, countAsPlay: Bool = true) {
        let bgTask = UIApplication.shared.beginBackgroundTask(withName: "VICA-TrackSwitch", expirationHandler: nil)
        defer {
            if bgTask != .invalid {
                UIApplication.shared.endBackgroundTask(bgTask)
            }
        }

        flushListeningAnalytics(resetClock: true)
        isPlayingExternalVideo = false
        externalVideoTitle = nil
        clearLoop()
        cancelMicroFade(restoreUnity: true)
        cancelCrossfade(commitToActive: false)
        discardPreparedGapless()

        stopDeck(.a)
        stopDeck(.b)
        activeDeck = .a

        do {
            let file = try AVAudioFile(forReading: song.fileURL)
            let format = file.processingFormat
            guard format.sampleRate > 0 else {
                throw NSError(domain: "VICAAudio", code: -1)
            }
            connectDeckIfNeeded(activeDeck, format: format)

            let trackDuration = Double(file.length) / format.sampleRate
            let clampedStart = min(max(0, startTime), max(0, trackDuration - 0.5))

            mutateDeck(activeDeck) {
                $0.file = file
                $0.song = song
                $0.fadeEnvelope = 1.0
            }

            currentSong = song
            duration = trackDuration
            clock.time = clampedStart
            applyNormalization(for: song, on: activeDeck, animated: false)
            syncDeckMixerVolume(activeDeck)

            let startFrame = AVAudioFramePosition(clampedStart * format.sampleRate)
            if autoplay {
                try startEngineIfNeeded()
                scheduleDeck(activeDeck, from: startFrame)
                if smoothTransitionsEnabled && !isInBackground {
                    microFadeGain = 0.05
                    applyMasterOutputVolume()
                    playerNode(for: activeDeck).play()
                    runMicroFade(from: 0.05, to: 1.0, durationMs: 115)
                } else {
                    microFadeGain = 1.0
                    applyMasterOutputVolume()
                    playerNode(for: activeDeck).play()
                }
                isPlaying = true
                lastAnalyticsTimestamp = CACurrentMediaTime()
            } else {
                scheduleDeck(activeDeck, from: startFrame)
                isPlaying = false
                scheduleIdleEngineSleep()
            }

            if countAsPlay {
                LibraryStore.shared.markPlayed(song.id)
            }
            updateTickTimer()
            updateEightDTimer()
            updateCinemaTapState()
            updateNowPlaying()
            savePlaybackState()
        } catch {
            stopDeck(activeDeck)
            currentSong = song
            isPlaying = false
            updateTickTimer()
            updateEightDTimer()
            updateCinemaTapState()
            errorMessage = "\"\(song.title)\" çalınamadı. Dosya bozuk veya desteklenmiyor olabilir."
            updateNowPlaying()
        }
    }

    private func handleDeckFinished(_ finishedDeck: DeckID) {
        if finishedDeck != activeDeck {
            stopDeck(finishedDeck)
            return
        }

        flushListeningAnalytics(resetClock: true)

        if isPlayingExternalVideo {
            isPlaying = false
            clock.time = duration
            updateTickTimer()
            updateEightDTimer()
            updateCinemaTapState()
            scheduleIdleEngineSleep()
            updateNowPlaying()
            return
        }

        if sleepAtEndOfTrack {
            sleepAtEndOfTrack = false
            discardPreparedGapless()
            isPlaying = false
            clock.time = duration
            updateTickTimer()
            updateEightDTimer()
            updateCinemaTapState()
            scheduleIdleEngineSleep()
            updateNowPlaying()
            return
        }

        invalidatePreparedGaplessIfMismatch()
        if let prep = preparedGapless,
           prep.deck == activeDeck.opposite,
           deckState(prep.deck).token == prep.token {
            preparedGapless = nil
            let oldDeck = activeDeck
            let newDeck = prep.deck

            do {
                try startEngineIfNeeded()
                activeDeck = newDeck
                mutateDeck(newDeck) { $0.fadeEnvelope = 1.0 }
                syncDeckMixerVolume(newDeck)
                microFadeGain = 1.0
                applyMasterOutputVolume()
                playerNode(for: newDeck).play()
                stopDeck(oldDeck)

                currentSong = prep.song
                currentIndex = prep.queueIndex
                duration = prep.duration
                clock.time = 0
                isPlaying = true
                lastAnalyticsTimestamp = CACurrentMediaTime()
                currentTrackGainDb = normalizationEnabled ? deckState(newDeck).normDb : 0.0

                LibraryStore.shared.markPlayed(prep.song.id)
                updateTickTimer()
                updateEightDTimer()
                updateCinemaTapState()
                updateNowPlaying()
                savePlaybackState()
                return
            } catch {
                stopDeck(newDeck)
            }
        }

        if let nextTarget = resolveAutomaticNextTrack() {
            currentIndex = nextTarget.index
            load(nextTarget.song, autoplay: true)
        } else {
            isPlaying = false
            clock.time = duration
            updateTickTimer()
            updateEightDTimer()
            updateCinemaTapState()
            scheduleIdleEngineSleep()
            updateNowPlaying()
        }
    }

    // MARK: - Public Transport Controls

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
        if !isPlayingExternalVideo && currentSong == nil { return }
        cancelMicroFade(restoreUnity: false)

        if !isPlayingExternalVideo && deckState(activeDeck).file == nil, let song = currentSong {
            load(song, autoplay: true, startTime: clock.time, countAsPlay: false)
            return
        }

        let engineWasPaused = !engine.isRunning
        if let file = deckState(activeDeck).file {
            connectDeckIfNeeded(activeDeck, format: file.processingFormat)
        }
        do {
            try startEngineIfNeeded()
        } catch {
            errorMessage = "Ses motoru başlatılamadı"
            return
        }

        let resumeAt = clock.time >= duration - 0.08 ? 0 : clock.time
        let node = playerNode(for: activeDeck)

        // If engine was asleep in background or playerNode is stopped/paused, always reschedule cleanly
        if engineWasPaused || !node.isPlaying || clock.time >= duration - 0.08 {
            rescheduleActiveDeck(at: resumeAt, play: true, applyMicroFade: smoothTransitionsEnabled && !isInBackground)
            return
        }

        if smoothTransitionsEnabled && !isInBackground {
            runMicroFade(from: max(0.05, microFadeGain), to: 1.0, durationMs: 110)
        } else {
            microFadeGain = 1.0
            applyMasterOutputVolume()
        }
        isPlaying = true
        lastAnalyticsTimestamp = CACurrentMediaTime()
        updateTickTimer()
        updateEightDTimer()
        updateCinemaTapState()
        updateNowPlaying()
    }

    func pause() {
        guard isPlaying else { return }
        flushListeningAnalytics(resetClock: true)
        if isCrossfading {
            cancelCrossfade(commitToActive: true)
        }
        let savedPosition = computeTime()
        clock.time = savedPosition
        mutateDeck(activeDeck) {
            if let file = $0.file {
                $0.seekOffsetFrames = AVAudioFramePosition(savedPosition * file.processingFormat.sampleRate)
            }
        }

        isPlaying = false
        updateTickTimer()
        updateEightDTimer()
        updateCinemaTapState()
        updateNowPlaying()
        if !isPlayingExternalVideo {
            savePlaybackState()
        }

        let activeNode = playerNode(for: activeDeck)
        // Synchronous pause in background avoids suspended Timer races when waking from Lock Screen!
        if smoothTransitionsEnabled && !isInBackground && engine.isRunning && activeNode.isPlaying {
            runMicroFade(from: microFadeGain, to: 0.0, durationMs: 105) { [weak self] in
                guard let self = self, !self.isPlaying else { return }
                self.playerNodeA.pause()
                self.playerNodeB.pause()
                self.microFadeGain = 1.0
                self.applyMasterOutputVolume()
                self.scheduleIdleEngineSleep()
            }
        } else {
            cancelMicroFade(restoreUnity: true)
            playerNodeA.pause()
            playerNodeB.pause()
            if isInBackground {
                sleepEngineImmediately()
            } else {
                scheduleIdleEngineSleep()
            }
        }
    }

    func togglePlayPause() {
        isPlaying ? pause() : playFromRemoteOrUI()
        Haptics.light()
    }

    func seek(to time: Double) {
        let t = min(max(0, time), max(0, duration - 0.05))
        rescheduleActiveDeck(at: t, play: isPlaying, applyMicroFade: isPlaying && smoothTransitionsEnabled && !isPlayingExternalVideo && !isInBackground)
    }

    func skip(by seconds: Double) {
        seek(to: precisePlaybackTime() + seconds)
    }

    func next() {
        guard !isPlayingExternalVideo, !queue.isEmpty else { return }
        if currentIndex + 1 < queue.count {
            currentIndex += 1
            load(queue[currentIndex], autoplay: true)
        } else if repeatMode != .off {
            currentIndex = 0
            load(queue[currentIndex], autoplay: true)
        } else if autoplayEnabled, appendAutoplayRecommendations(), currentIndex + 1 < queue.count {
            currentIndex += 1
            load(queue[currentIndex], autoplay: true)
        } else {
            currentIndex = 0
            load(queue[0], autoplay: false, countAsPlay: false)
        }
    }

    func previous() {
        guard !isPlayingExternalVideo, !queue.isEmpty else { return }
        // In foreground > 3.5s restarts current song; double-press or Lock Screen <= 3.5s jumps to previous song!
        if computeTime() > 3.5 {
            seek(to: 0)
            return
        }
        if currentIndex > 0 {
            currentIndex -= 1
        } else if !queue.isEmpty {
            currentIndex = repeatMode == .all ? (queue.count - 1) : 0
            if currentIndex == 0 && queue.count == 1 {
                seek(to: 0)
                return
            }
        }
        load(queue[currentIndex], autoplay: true)
    }

    // MARK: - A-B Loop

    func setLoopPointA() {
        let t = computeTime()
        loopA = t
        if let b = loopB, b <= t { loopB = nil }
        discardPreparedGapless()
        updateTickTimer()
        Haptics.light()
        LibraryStore.shared.showToast("A noktası: \(Formatters.time(t))")
    }

    func setLoopPointB() {
        let t = computeTime()
        if let a = loopA, t > a + 0.5 {
            loopB = t
            discardPreparedGapless()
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
        discardPreparedGapless()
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
        discardPreparedGapless()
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
        invalidatePreparedGaplessIfMismatch()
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
        invalidatePreparedGaplessIfMismatch()
    }

    func moveUpNext(from source: IndexSet, to destination: Int) {
        var upcoming = upNext
        upcoming.move(fromOffsets: source, toOffset: destination)
        queue = Array(queue[...currentIndex]) + upcoming
        invalidatePreparedGaplessIfMismatch()
    }

    func clearUpNext() {
        guard currentIndex < queue.count else { return }
        discardPreparedGapless()
        queue = Array(queue[...currentIndex])
        if let cur = currentSong { originalQueue = [cur] }
    }

    func stop() {
        flushListeningAnalytics(resetClock: true)
        cancelMicroFade(restoreUnity: true)
        cancelCrossfade(commitToActive: false)
        discardPreparedGapless()
        stopDeck(.a)
        stopDeck(.b)
        isPlayingExternalVideo = false
        externalVideoTitle = nil
        currentSong = nil
        isPlaying = false
        queue = []
        originalQueue = []
        currentIndex = 0
        clock.time = 0
        duration = 0
        currentTrackGainDb = 0
        clearLoop()
        updateTickTimer()
        updateEightDTimer()
        updateCinemaTapState()
        sleepEngineImmediately()
        updateNowPlaying()
        try? FileManager.default.removeItem(at: playbackStateURL)
    }

    // MARK: - Persistence

    func savePlaybackState() {
        guard !isPlayingExternalVideo, !queue.isEmpty, currentSong != nil else { return }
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

    // MARK: - Library Sync

    func songUpdated(_ song: Song) {
        if currentSong?.id == song.id {
            currentSong = song
            nowPlayingArtwork = nil
            updateNowPlaying()
        }
        if deckState(.a).song?.id == song.id { mutateDeck(.a) { $0.song = song } }
        if deckState(.b).song?.id == song.id { mutateDeck(.b) { $0.song = song } }
        for i in queue.indices where queue[i].id == song.id { queue[i] = song }
        for i in originalQueue.indices where originalQueue[i].id == song.id { originalQueue[i] = song }
    }

    func songsRemoved(_ ids: Set<UUID>) {
        LoudnessAnalyzer.shared.removeEntries(for: ids)
        if let prep = preparedGapless, ids.contains(prep.song.id) {
            discardPreparedGapless()
        }
        let currentRemoved = currentSong.map { ids.contains($0.id) } ?? false
        originalQueue.removeAll { ids.contains($0.id) }
        if currentRemoved && !isPlayingExternalVideo {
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
            invalidatePreparedGaplessIfMismatch()
        }
    }

    // MARK: - Sleep Timer (with smooth fade-out)

    func setSleepTimer(minutes: Int) {
        cancelSleepTimer()
        sleepAtEndOfTrack = false
        let totalSeconds = TimeInterval(minutes * 60)
        sleepTimerEnd = Date().addingTimeInterval(totalSeconds)
        updateTickTimer()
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
            self.sleepFadeGain = remaining
            self.applyMasterOutputVolume()
            if step >= steps {
                timer.invalidate()
                self.cancelSleepTimer()
                self.pause()
                self.sleepFadeGain = 1.0
                self.applyMasterOutputVolume()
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
        sleepFadeGain = 1.0
        applyMasterOutputVolume()
    }

    // MARK: - Live 60 FPS Slider Updates (Zero @Published / Disk I/O while dragging)

    func setLivePreamp(_ value: Float) {
        eq.globalGain = value
    }

    func setLiveEQBand(_ band: Int, gain: Float) {
        guard eq.bands.indices.contains(band) else { return }
        eq.bands[band].gain = gain
    }

    func setLiveBassBoost(_ value: Float) {
        applyEnhancerEQ(liveBass: value, liveClarity: nil)
    }

    func setLiveClarityBoost(_ value: Float) {
        applyEnhancerEQ(liveBass: nil, liveClarity: value)
    }

    func setLiveCinemaDepth(_ value: Float) {
        liveCinemaDepthValue = value
        if cinemaModeEnabled { applyCinemaSceneModulation() }
    }

    func setLiveCinemaDialogueClarity(_ value: Float) {
        liveCinemaDialogueValue = value
        if cinemaModeEnabled { applyCinemaSceneModulation() }
    }

    func setLiveCinemaLFELevel(_ value: Float) {
        liveCinemaLFEValue = value
        if cinemaModeEnabled { applyCinemaSceneModulation() }
    }

    func setLiveEightDDepth(_ value: Float) {
        liveEightDDepthValue = value
        if isEightDEffectivelyActive {
            applyEightDFrame(phase: eightDPhase, depthPercent: value, manualWetPercent: liveReverbWetDryValue)
        }
    }

    func setLiveReverbWetDry(_ value: Float) {
        liveReverbWetDryValue = value
        updateSpatialNodes(liveDepth: liveEightDDepthValue, liveWetDry: value)
    }

    func setLiveRate(_ value: Float) {
        timePitch.rate = value
    }

    func setLivePitch(_ value: Float) {
        timePitch.pitch = value
    }

    func setLiveStereoBalance(_ value: Float) {
        if !isEightDEffectivelyActive && !monoAudioEnabled {
            directDryMixer.pan = value
        }
    }

    func setLiveCrossfade(_ value: Float) {
        _ = value
    }

    // MARK: - Equalizer, Custom Presets & Effects Presets

    func applyPreset(_ preset: EQPreset) {
        eqPreset = preset.name
        eqGains = preset.gains
        if !eqEnabled { eqEnabled = true }
    }

    func applyCustomPreset(_ preset: CustomEQPreset) {
        guard preset.gains.count == 10 else { return }
        eqPreset = preset.name
        eqGains = preset.gains
        preampGain = preset.preamp
        if !eqEnabled { eqEnabled = true }
        Haptics.light()
    }

    func saveCustomPreset(name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if let existingIdx = customEQPresets.firstIndex(where: { $0.name.caseInsensitiveCompare(trimmed) == .orderedSame }) {
            customEQPresets[existingIdx].gains = eqGains
            customEQPresets[existingIdx].preamp = preampGain
            eqPreset = customEQPresets[existingIdx].name
        } else {
            let created = CustomEQPreset(name: trimmed, gains: eqGains, preamp: preampGain)
            customEQPresets.insert(created, at: 0)
            eqPreset = created.name
        }
        persistCustomEQPresets()
        if !eqEnabled { eqEnabled = true }
        Haptics.success()
        LibraryStore.shared.showToast("\"\(trimmed)\" EQ profili kaydedildi")
    }

    func deleteCustomPreset(_ id: UUID) {
        guard let idx = customEQPresets.firstIndex(where: { $0.id == id }) else { return }
        let removedName = customEQPresets[idx].name
        customEQPresets.remove(at: idx)
        persistCustomEQPresets()
        if eqPreset == removedName {
            eqPreset = "Özel"
        }
        Haptics.light()
        LibraryStore.shared.showToast("\"\(removedName)\" silindi")
    }

    private func persistCustomEQPresets() {
        if let data = try? JSONEncoder().encode(customEQPresets) {
            UserDefaults.standard.set(data, forKey: customPresetsKey)
        }
    }

    func applyRecommendedOutputProfile() {
        outputProfile = recommendedOutputProfile
        Haptics.light()
        LibraryStore.shared.showToast("Çıkış profili: \(outputProfile.rawValue)")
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
        cinemaModeEnabled = false
        nightCinemaEnabled = false
        cinemaDepth = 70
        cinemaDialogueClarity = 65
        cinemaLFELevel = 55
        eightDEnabled = false
        eightDDepth = 65
        eightDDistance = .medium
        eightDOrbit = .horizontal360
        reverbEnabled = false
        stereoBalance = 0
        bassBoost = 0
        clarityBoost = 0
        outputProfile = .flat
        activeListeningProfile = .musicHiFi
        clearLoop()
        Haptics.light()
    }

    // MARK: - Lock Screen & Control Center (MPNowPlayingInfoCenter)

    private func updateNowPlaying() {
        let center = MPNowPlayingInfoCenter.default()
        if isPlayingExternalVideo, let videoTitle = externalVideoTitle {
            center.nowPlayingInfo = [
                MPMediaItemPropertyTitle: videoTitle,
                MPMediaItemPropertyArtist: cinemaModeEnabled ? "VICA Sinema Modu" : "VICA Video",
                MPMediaItemPropertyPlaybackDuration: duration,
                MPNowPlayingInfoPropertyElapsedPlaybackTime: clock.time,
                MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? Double(rate) : 0.0,
                MPNowPlayingInfoPropertyDefaultPlaybackRate: 1.0
            ]
            return
        }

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
        let cmd = MPRemoteCommandCenter.shared()
        cmd.changeShuffleModeCommand.currentShuffleType = shuffleEnabled ? .items : .off
        switch repeatMode {
        case .off: cmd.changeRepeatModeCommand.currentRepeatType = .off
        case .all: cmd.changeRepeatModeCommand.currentRepeatType = .all
        case .one: cmd.changeRepeatModeCommand.currentRepeatType = .one
        }
    }
}
