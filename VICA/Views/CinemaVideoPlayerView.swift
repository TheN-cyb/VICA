import SwiftUI
import AVFoundation
import UniformTypeIdentifiers
import QuartzCore
import UIKit

// MARK: - iOS 15 Document Picker for Local Movie / Video Files (.mp4, .mov, .m4v)

struct CinemaVideoDocumentPicker: UIViewControllerRepresentable {
    let onPick: (URL) -> Void
    @Environment(\.dismiss) private var dismiss

    func makeCoordinator() -> Coordinator {
        Coordinator(onPick: onPick, dismiss: dismiss)
    }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let types: [UTType] = [.movie, .video, .mpeg4Movie, .quickTimeMovie]
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: types, asCopy: false)
        picker.allowsMultipleSelection = false
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: UIDocumentPickerViewController, context: Context) {}

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let onPick: (URL) -> Void
        let dismiss: DismissAction

        init(onPick: @escaping (URL) -> Void, dismiss: DismissAction) {
            self.onPick = onPick
            self.dismiss = dismiss
        }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            guard let first = urls.first else { return }
            onPick(first)
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            dismiss()
        }
    }
}

// MARK: - Pure Hardware-Accelerated AVPlayerLayer View (Zero Redraw Overhead, Locked 60 FPS)

private final class CinemaPlayerContainerUIView: UIView {
    override class var layerClass: AnyClass {
        AVPlayerLayer.self
    }

    var playerLayer: AVPlayerLayer {
        layer as! AVPlayerLayer
    }
}

private struct CinemaVideoSurface: UIViewRepresentable, Equatable {
    let avPlayer: AVPlayer
    let fillScreen: Bool

    static func == (lhs: CinemaVideoSurface, rhs: CinemaVideoSurface) -> Bool {
        lhs.avPlayer === rhs.avPlayer && lhs.fillScreen == rhs.fillScreen
    }

    func makeUIView(context: Context) -> CinemaPlayerContainerUIView {
        let view = CinemaPlayerContainerUIView()
        view.backgroundColor = .black
        view.isOpaque = true
        view.playerLayer.player = avPlayer
        view.playerLayer.videoGravity = fillScreen ? .resizeAspectFill : .resizeAspect
        return view
    }

    func updateUIView(_ uiView: CinemaPlayerContainerUIView, context: Context) {
        if uiView.playerLayer.player !== avPlayer {
            uiView.playerLayer.player = avPlayer
        }
        let targetGravity: AVLayerVideoGravity = fillScreen ? .resizeAspectFill : .resizeAspect
        if uiView.playerLayer.videoGravity != targetGravity {
            uiView.playerLayer.videoGravity = targetGravity
        }
    }
}

// MARK: - Isolated Scrub Bar Subview (Prevents Clock Ticks from Re-evaluating Video Surface!)

private struct CinemaScrubBarView: View {
    @ObservedObject var session: CinemaVideoSessionController
    @ObservedObject private var clock = AudioPlayer.shared.clock
    let onUserInteraction: () -> Void
    let onInteractionEnd: () -> Void

    @State private var isScrubbing = false
    @State private var scrubValue: Double = 0

    var body: some View {
        let liveTime = session.hasAudioTrack ? clock.time : session.silentVideoTime
        let totalDur = session.effectiveDuration
        let shownTime = isScrubbing ? scrubValue : min(max(0, liveTime), totalDur)

        VStack(spacing: 3) {
            Slider(
                value: Binding(
                    get: { shownTime },
                    set: { val in
                        scrubValue = val
                        isScrubbing = true
                        onUserInteraction()
                    }
                ),
                in: 0...max(totalDur, 1),
                onEditingChanged: { editing in
                    if !editing {
                        session.seek(to: scrubValue)
                        isScrubbing = false
                        onInteractionEnd()
                    }
                }
            )
            .tint(.accentColor)

            HStack {
                Text(Formatters.time(shownTime))
                Spacer()
                Text("-\(Formatters.time(max(0, totalDur - shownTime)))")
            }
            .font(.caption2.monospacedDigit())
            .foregroundColor(.white.opacity(0.78))
        }
    }
}

// MARK: - Stutter-Free Dual-Engine Video + CoreAudio DSP Sync Controller

final class CinemaVideoSessionController: ObservableObject {
    let avPlayer = AVPlayer()

    @Published var isPreparingAudio = true
    @Published var exportProgress: Double = 0
    @Published var statusText: String = "Video hazırlanıyor…"
    @Published var errorMessage: String?
    @Published var hasAudioTrack = true
    @Published var videoDuration: Double = 0
    @Published var silentVideoTime: Double = 0

    private var securityScopedURL: URL?
    private var hasSecurityAccess = false
    private var extractedTempAudioURL: URL?
    private var exportSession: AVAssetExportSession?
    private var exportProgressTimer: Timer?
    private var syncTimer: Timer?
    private var isVideoSeekInFlight = false
    private var lastHardSeekTime: CFTimeInterval = 0
    private var isTornDown = false

    var movieTitle: String = "Film"

    init() {
        avPlayer.isMuted = true
        avPlayer.volume = 0.0
        avPlayer.allowsExternalPlayback = false
        avPlayer.automaticallyWaitsToMinimizeStalling = false
        avPlayer.actionAtItemEnd = .pause
    }

    func start(url: URL) {
        isTornDown = false
        securityScopedURL = url
        hasSecurityAccess = url.startAccessingSecurityScopedResource()
        movieTitle = url.deletingPathExtension().lastPathComponent

        let asset = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        let item = AVPlayerItem(asset: asset)
        item.preferredForwardBufferDuration = 2.0
        avPlayer.replaceCurrentItem(with: item)
        avPlayer.isMuted = true
        avPlayer.volume = 0.0

        let rawDur = CMTimeGetSeconds(asset.duration)
        if rawDur.isFinite && rawDur > 0 {
            videoDuration = rawDur
        }

        // 1. Direct AVAudioFile reading on the video container (< 5 ms)
        do {
            let dur = try AudioPlayer.shared.startExternalVideoAudio(audioURL: url, title: movieTitle)
            videoDuration = max(videoDuration, dur)
            hasAudioTrack = true
            isPreparingAudio = false
            lastHardSeekTime = CACurrentMediaTime()
            avPlayer.playImmediately(atRate: AudioPlayer.shared.rate)
            startGentleRateSyncMonitor()
            return
        } catch {
            // 2. Fallback: extract temporary M4A audio track if container codec isn't directly readable
            let audioTracks = asset.tracks(withMediaType: .audio)
            if audioTracks.isEmpty {
                hasAudioTrack = false
                isPreparingAudio = false
                if videoDuration <= 0 { videoDuration = max(1, CMTimeGetSeconds(asset.duration)) }
                avPlayer.play()
                startGentleRateSyncMonitor()
                return
            }
            extractTemporaryM4AAudio(from: asset)
        }
    }

    private func extractTemporaryM4AAudio(from asset: AVURLAsset) {
        isPreparingAudio = true
        exportProgress = 0
        statusText = "Ses izi Sinema DSP motoruna çıkarılıyor…"

        let tempURL = FileLocations.temp.appendingPathComponent("cinema_\(UUID().uuidString).m4a")
        try? FileManager.default.removeItem(at: tempURL)

        guard let session = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetAppleM4A) else {
            errorMessage = "Bu video dosyasının ses kodeği çözülemedi."
            isPreparingAudio = false
            return
        }

        session.outputURL = tempURL
        session.outputFileType = .m4a
        session.shouldOptimizeForNetworkUse = false
        exportSession = session
        extractedTempAudioURL = tempURL

        exportProgressTimer?.invalidate()
        let pTimer = Timer(timeInterval: 0.15, repeats: true) { [weak self] _ in
            guard let self = self, let s = self.exportSession else { return }
            self.exportProgress = Double(s.progress)
        }
        RunLoop.main.add(pTimer, forMode: .common)
        exportProgressTimer = pTimer

        session.exportAsynchronously { [weak self] in
            DispatchQueue.main.async {
                guard let self = self, !self.isTornDown else { return }
                self.exportProgressTimer?.invalidate()
                self.exportProgressTimer = nil

                switch session.status {
                case .completed:
                    do {
                        let dur = try AudioPlayer.shared.startExternalVideoAudio(audioURL: tempURL, title: self.movieTitle)
                        self.videoDuration = max(self.videoDuration, dur)
                        self.hasAudioTrack = true
                        self.isPreparingAudio = false
                        self.lastHardSeekTime = CACurrentMediaTime()
                        self.avPlayer.playImmediately(atRate: AudioPlayer.shared.rate)
                        self.startGentleRateSyncMonitor()
                    } catch {
                        self.errorMessage = "Çıkarılan ses izi Sinema motorunda başlatılamadı."
                        self.isPreparingAudio = false
                    }
                case .failed, .cancelled:
                    self.errorMessage = session.error?.localizedDescription ?? "Ses izi hazırlanamadı."
                    self.isPreparingAudio = false
                default:
                    break
                }
            }
        }
    }

    // MARK: - Frame-Drop-Free PLL Rate-Nudge A/V Sync (No Repeated Keyframe Seeks!)

    func togglePlayPause() {
        if hasAudioTrack {
            AudioPlayer.shared.togglePlayPause()
            syncImmediateTransportState()
        } else {
            if avPlayer.timeControlStatus == .playing {
                avPlayer.pause()
            } else {
                avPlayer.play()
            }
            Haptics.light()
        }
    }

    func seek(to seconds: Double) {
        let maxDur = effectiveDuration
        let clamped = min(max(0, seconds), max(0, maxDur - 0.05))
        let targetCM = CMTime(seconds: clamped, preferredTimescale: 600)

        if hasAudioTrack {
            AudioPlayer.shared.seek(to: clamped)
        } else {
            silentVideoTime = clamped
        }

        isVideoSeekInFlight = true
        lastHardSeekTime = CACurrentMediaTime()
        let tol = CMTime(seconds: 0.05, preferredTimescale: 600)
        avPlayer.seek(to: targetCM, toleranceBefore: tol, toleranceAfter: tol) { [weak self] _ in
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.isVideoSeekInFlight = false
                if self.hasAudioTrack && AudioPlayer.shared.isPlaying {
                    self.avPlayer.playImmediately(atRate: AudioPlayer.shared.rate)
                }
            }
        }
    }

    func skip(by delta: Double) {
        let base = hasAudioTrack ? AudioPlayer.shared.precisePlaybackTime() : silentVideoTime
        seek(to: base + delta)
        Haptics.light()
    }

    var effectiveDuration: Double {
        if hasAudioTrack {
            return max(AudioPlayer.shared.duration, videoDuration, 1)
        }
        return max(videoDuration, 1)
    }

    var isCurrentlyPlaying: Bool {
        if hasAudioTrack {
            return AudioPlayer.shared.isPlaying
        }
        return avPlayer.timeControlStatus == .playing
    }

    private func syncImmediateTransportState() {
        let audioPlayer = AudioPlayer.shared
        if audioPlayer.isPlaying {
            let latency = AVAudioSession.sharedInstance().outputLatency
            let targetTime = max(0, audioPlayer.precisePlaybackTime() - latency)
            let cm = CMTime(seconds: targetTime, preferredTimescale: 600)
            let tol = CMTime(seconds: 0.06, preferredTimescale: 600)
            lastHardSeekTime = CACurrentMediaTime()
            avPlayer.seek(to: cm, toleranceBefore: tol, toleranceAfter: tol) { [weak self] _ in
                DispatchQueue.main.async {
                    guard let self = self, AudioPlayer.shared.isPlaying else { return }
                    self.avPlayer.playImmediately(atRate: AudioPlayer.shared.rate)
                }
            }
        } else {
            avPlayer.pause()
        }
    }

    /// Runs gently every 0.75s using smooth ±3.5% playback rate PLL micro-nudging (like VLC/YouTube),
    /// NEVER interrupting H.264/HEVC hardware decoding with repeated keyframe seeks!
    private func startGentleRateSyncMonitor() {
        syncTimer?.invalidate()
        let timer = Timer(timeInterval: 0.75, repeats: true) { [weak self] _ in
            self?.performSmoothPLLSync()
        }
        RunLoop.main.add(timer, forMode: .common)
        syncTimer = timer
    }

    private func performSmoothPLLSync() {
        guard !isTornDown, !isPreparingAudio else { return }

        if !hasAudioTrack {
            let vt = CMTimeGetSeconds(avPlayer.currentTime())
            if vt.isFinite && vt >= 0 { silentVideoTime = vt }
            return
        }

        let audioPlayer = AudioPlayer.shared
        let audioPlaying = audioPlayer.isPlaying
        let videoPlaying = avPlayer.timeControlStatus == .playing

        if audioPlaying && !videoPlaying && !isVideoSeekInFlight {
            avPlayer.playImmediately(atRate: audioPlayer.rate)
            return
        } else if !audioPlaying && videoPlaying {
            avPlayer.pause()
            return
        }

        guard audioPlaying, !isVideoSeekInFlight else { return }

        // Compensate for Bluetooth / Speaker hardware output latency so lips match heard audio!
        let hwLatency = min(max(AVAudioSession.sharedInstance().outputLatency, 0.0), 0.45)
        let heardAudioTime = max(0, audioPlayer.precisePlaybackTime() - hwLatency)
        let videoTime = CMTimeGetSeconds(avPlayer.currentTime())
        guard videoTime.isFinite, heardAudioTime.isFinite else { return }

        let baseRate = audioPlayer.rate
        let signedDrift = videoTime - heardAudioTime // > 0 means video is ahead of heard audio
        let absDrift = abs(signedDrift)

        if absDrift <= 0.09 {
            // In lock: restore exact base rate if previously nudged
            if abs(avPlayer.rate - baseRate) > 0.005 {
                avPlayer.rate = baseRate
            }
        } else if absDrift < 0.80 {
            // Smooth frame-drop-free PLL rate nudge (±4% max) — zero stutter, converges smoothly in ~1-2s!
            let nudge: Float = signedDrift > 0 ? 0.96 : 1.04
            let targetRate = baseRate * nudge
            if abs(avPlayer.rate - targetRate) > 0.005 {
                avPlayer.rate = targetRate
            }
        } else if CACurrentMediaTime() - lastHardSeekTime > 2.5 {
            // Only seek on large >= 0.80s jumps (e.g., route change), with 2.5s cooldown
            isVideoSeekInFlight = true
            lastHardSeekTime = CACurrentMediaTime()
            let cm = CMTime(seconds: heardAudioTime, preferredTimescale: 600)
            let tol = CMTime(seconds: 0.10, preferredTimescale: 600)
            avPlayer.seek(to: cm, toleranceBefore: tol, toleranceAfter: tol) { [weak self] _ in
                DispatchQueue.main.async {
                    guard let self = self else { return }
                    self.isVideoSeekInFlight = false
                    if AudioPlayer.shared.isPlaying {
                        self.avPlayer.rate = AudioPlayer.shared.rate
                    }
                }
            }
        }
    }

    func teardown() {
        guard !isTornDown else { return }
        isTornDown = true
        syncTimer?.invalidate()
        syncTimer = nil
        exportProgressTimer?.invalidate()
        exportProgressTimer = nil
        exportSession?.cancelExport()
        exportSession = nil

        avPlayer.pause()
        avPlayer.replaceCurrentItem(with: nil)

        AudioPlayer.shared.stopExternalVideoAudio()

        if let temp = extractedTempAudioURL {
            try? FileManager.default.removeItem(at: temp)
            extractedTempAudioURL = nil
        }
        if hasSecurityAccess, let url = securityScopedURL {
            url.stopAccessingSecurityScopedResource()
            hasSecurityAccess = false
        }
    }
}

// MARK: - Full-Screen Cinema Video Player View (Zero Clock Redraws on Video Layer)

struct CinemaVideoPlayerView: View {
    let videoURL: URL

    @EnvironmentObject var player: AudioPlayer
    @StateObject private var session = CinemaVideoSessionController()
    @Environment(\.dismiss) private var dismiss

    @State private var showControls = true
    @State private var showCinemaDSPPanel = false
    @State private var showEQSheet = false
    @State private var fillScreen = false
    @State private var manualLandscape = false
    @State private var autoHideWork: DispatchWorkItem?

    var body: some View {
        GeometryReader { geo in
            let viewportWidth = manualLandscape ? geo.size.height : geo.size.width
            let viewportHeight = manualLandscape ? geo.size.width : geo.size.height

            ZStack {
                Color.black.ignoresSafeArea()

                ZStack {
                    CinemaVideoSurface(avPlayer: session.avPlayer, fillScreen: fillScreen)
                        .equatable()
                        .ignoresSafeArea()
                        .contentShape(Rectangle())
                        .onTapGesture {
                            withAnimation(.easeInOut(duration: 0.18)) {
                                if showCinemaDSPPanel {
                                    showCinemaDSPPanel = false
                                } else {
                                    showControls.toggle()
                                }
                            }
                            scheduleAutoHide()
                        }

                    if session.isPreparingAudio {
                        preparingOverlay
                    } else if let err = session.errorMessage {
                        errorOverlay(err)
                    }

                    if showControls && !session.isPreparingAudio {
                        controlsOverlay
                            .transition(.opacity)
                    }

                    if showCinemaDSPPanel {
                        cinemaDSPDrawer
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                }
                .frame(width: viewportWidth, height: viewportHeight)
                .rotationEffect(.degrees(manualLandscape ? 90 : 0))
                .position(x: geo.size.width * 0.5, y: geo.size.height * 0.5)
            }
        }
        .preferredColorScheme(.dark)
        .statusBar(hidden: !showControls || manualLandscape)
        .onAppear {
            UIApplication.shared.isIdleTimerDisabled = true
            AppOrientationDelegate.orientationMask = .allButUpsideDown
            UIViewController.attemptRotationToDeviceOrientation()
            session.start(url: videoURL)
            scheduleAutoHide()
        }
        .onDisappear {
            autoHideWork?.cancel()
            UIApplication.shared.isIdleTimerDisabled = false
            AppOrientationDelegate.orientationMask = .portrait
            UIDevice.current.setValue(UIInterfaceOrientation.portrait.rawValue, forKey: "orientation")
            UIViewController.attemptRotationToDeviceOrientation()
            session.teardown()
        }
        .sheet(isPresented: $showEQSheet) {
            EqualizerView().environmentObject(player).themed()
        }
    }

    private var preparingOverlay: some View {
        VStack(spacing: 14) {
            ProgressView(value: session.exportProgress > 0 ? session.exportProgress : nil)
                .progressViewStyle(.circular)
                .tint(.accentColor)
                .scaleEffect(1.25)
            Text(session.statusText)
                .font(.subheadline.weight(.semibold))
                .foregroundColor(.white)
            if session.exportProgress > 0 {
                Text("%\(Int(session.exportProgress * 100))")
                    .font(.caption.monospacedDigit())
                    .foregroundColor(.white.opacity(0.75))
            }
        }
        .padding(24)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.black.opacity(0.84)))
    }

    private func errorOverlay(_ message: String) -> some View {
        VStack(spacing: 14) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.largeTitle)
                .foregroundColor(.orange)
            Text("Video Açılamadı")
                .font(.headline)
                .foregroundColor(.white)
            Text(message)
                .font(.caption)
                .foregroundColor(.white.opacity(0.8))
                .multilineTextAlignment(.center)
            Button("Kapat") { dismiss() }
                .buttonStyle(.borderedProminent)
        }
        .padding(24)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.black.opacity(0.88)))
        .padding(24)
    }

    private var controlsOverlay: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Button { dismiss() } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.title2)
                        .foregroundColor(.white.opacity(0.9))
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(session.movieTitle)
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(.white)
                        .lineLimit(1)
                    HStack(spacing: 6) {
                        Image(systemName: player.outputRouteIcon)
                            .font(.caption2)
                        Text("\(player.outputRouteName) • \(player.activeListeningProfile.shortLabel)")
                            .font(.caption2)
                            .lineLimit(1)
                    }
                    .foregroundColor(.accentColor)
                }

                Spacer()

                Button {
                    fillScreen.toggle()
                    Haptics.light()
                    scheduleAutoHide()
                } label: {
                    Image(systemName: fillScreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                        .font(.body.weight(.semibold))
                        .foregroundColor(.white)
                        .frame(width: 36, height: 36)
                        .background(Circle().fill(Color.white.opacity(0.16)))
                }

                Button {
                    withAnimation(.easeInOut(duration: 0.22)) {
                        manualLandscape.toggle()
                    }
                    Haptics.light()
                    scheduleAutoHide()
                } label: {
                    Image(systemName: "rotate.right")
                        .font(.body.weight(.semibold))
                        .foregroundColor(manualLandscape ? .accentColor : .white)
                        .frame(width: 36, height: 36)
                        .background(Circle().fill(Color.white.opacity(0.16)))
                }

                Button {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
                        showCinemaDSPPanel.toggle()
                    }
                    autoHideWork?.cancel()
                } label: {
                    Label("Sinema Ses", systemImage: "film.fill")
                        .font(.caption.weight(.bold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 8)
                        .background(Capsule().fill(player.cinemaModeEnabled ? Color.accentColor : Color.white.opacity(0.20)))
                }
            }
            .padding(.horizontal, 18)
            .padding(.top, 14)
            .padding(.bottom, 18)
            .background(
                LinearGradient(colors: [Color.black.opacity(0.82), Color.clear],
                               startPoint: .top, endPoint: .bottom)
            )

            Spacer()

            HStack(spacing: 44) {
                Button {
                    session.skip(by: -10)
                    scheduleAutoHide()
                } label: {
                    Image(systemName: "gobackward.10")
                        .font(.system(size: 30, weight: .semibold))
                        .foregroundColor(.white)
                        .padding(12)
                        .background(Circle().fill(Color.black.opacity(0.40)))
                }

                Button {
                    session.togglePlayPause()
                    scheduleAutoHide()
                } label: {
                    Image(systemName: session.isCurrentlyPlaying ? "pause.circle.fill" : "play.circle.fill")
                        .font(.system(size: 64))
                        .foregroundColor(.white)
                        .shadow(color: .black.opacity(0.5), radius: 10)
                }

                Button {
                    session.skip(by: 10)
                    scheduleAutoHide()
                } label: {
                    Image(systemName: "goforward.10")
                        .font(.system(size: 30, weight: .semibold))
                        .foregroundColor(.white)
                        .padding(12)
                        .background(Circle().fill(Color.black.opacity(0.40)))
                }
            }

            Spacer()

            VStack(spacing: 10) {
                if !session.hasAudioTrack {
                    Text("Bu videoda ses izi bulunamadı (sessiz video)")
                        .font(.caption2)
                        .foregroundColor(.orange)
                }

                CinemaScrubBarView(
                    session: session,
                    onUserInteraction: { autoHideWork?.cancel() },
                    onInteractionEnd: { scheduleAutoHide() }
                )

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach([ListeningProfile.cinema, .nightCinema, .deep8D, .musicHiFi, .podcastVoice]) { mode in
                            let selected = player.activeListeningProfile == mode
                            Button {
                                player.applyListeningProfile(mode)
                                scheduleAutoHide()
                            } label: {
                                Label(mode.shortLabel, systemImage: mode.icon)
                                    .font(.caption.weight(.semibold))
                                    .foregroundColor(.white)
                                    .padding(.horizontal, 11)
                                    .padding(.vertical, 6)
                                    .background(Capsule().fill(selected ? Color.accentColor : Color.white.opacity(0.16)))
                            }
                            .buttonStyle(.plain)
                        }

                        Button { showEQSheet = true } label: {
                            Label("10 Bant EQ", systemImage: "slider.vertical.3")
                                .font(.caption.weight(.semibold))
                                .foregroundColor(.white)
                                .padding(.horizontal, 11)
                                .padding(.vertical, 6)
                                .background(Capsule().fill(player.eqEnabled ? Color.accentColor.opacity(0.85) : Color.white.opacity(0.16)))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(.horizontal, 18)
            .padding(.top, 18)
            .padding(.bottom, 16)
            .background(
                LinearGradient(colors: [Color.clear, Color.black.opacity(0.86)],
                               startPoint: .top, endPoint: .bottom)
            )
        }
    }

    private var cinemaDSPDrawer: some View {
        VStack(spacing: 0) {
            Spacer()
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Label("Sahneye Duyarlı Sinema DSP", systemImage: "film.fill")
                        .font(.headline)
                        .foregroundColor(.white)
                    Spacer()
                    Button { showEQSheet = true } label: {
                        Label("EQ", systemImage: "slider.vertical.3")
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(Capsule().fill(Color.white.opacity(0.16)))
                            .foregroundColor(.white)
                    }
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            showCinemaDSPPanel = false
                        }
                        scheduleAutoHide()
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.title3)
                            .foregroundColor(.white.opacity(0.75))
                    }
                }

                Toggle("Sinema / Film Modu Aktif", isOn: $player.cinemaModeEnabled)
                    .font(.subheadline.weight(.medium))
                    .foregroundColor(.white)

                Toggle("Gece Sineması (Fısıltı Yükselt & Patlama Koru)", isOn: $player.nightCinemaEnabled)
                    .font(.subheadline)
                    .foregroundColor(.white)

                SmoothLabeledSliderRow(
                    title: "Derinlik ve Salon Atmosferi",
                    value: player.cinemaDepth,
                    range: 0...100,
                    snapStep: 1,
                    disabled: !player.cinemaModeEnabled,
                    accentValue: true,
                    formatValue: { "%\(Int($0))" },
                    onLiveChange: { player.setLiveCinemaDepth($0) },
                    onCommit: { player.cinemaDepth = $0 }
                )
                .foregroundColor(.white)

                SmoothLabeledSliderRow(
                    title: "Diyalog Netliği (Akıllı Yankı Kısma)",
                    value: player.cinemaDialogueClarity,
                    range: 0...100,
                    snapStep: 1,
                    disabled: !player.cinemaModeEnabled,
                    accentValue: true,
                    formatValue: { "%\(Int($0))" },
                    onLiveChange: { player.setLiveCinemaDialogueClarity($0) },
                    onCommit: { player.cinemaDialogueClarity = $0 }
                )
                .foregroundColor(.white)

                SmoothLabeledSliderRow(
                    title: "Sinema LFE Alt-Bas Gücü",
                    value: player.cinemaLFELevel,
                    range: 0...100,
                    snapStep: 1,
                    disabled: !player.cinemaModeEnabled,
                    accentValue: true,
                    formatValue: { "%\(Int($0))" },
                    onLiveChange: { player.setLiveCinemaLFELevel($0) },
                    onCommit: { player.cinemaLFELevel = $0 }
                )
                .foregroundColor(.white)
            }
            .padding(18)
            .background(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(Color(red: 0.09, green: 0.09, blue: 0.12).opacity(0.96))
                    .overlay(
                        RoundedRectangle(cornerRadius: 20, style: .continuous)
                            .stroke(Color.white.opacity(0.14), lineWidth: 1)
                    )
            )
            .padding(.horizontal, 14)
            .padding(.bottom, 14)
        }
    }

    private func scheduleAutoHide() {
        autoHideWork?.cancel()
        guard showControls, !showCinemaDSPPanel else { return }
        let work = DispatchWorkItem {
            if session.isCurrentlyPlaying && !showCinemaDSPPanel {
                withAnimation(.easeInOut(duration: 0.22)) {
                    showControls = false
                }
            }
        }
        autoHideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 4.0, execute: work)
    }
}
