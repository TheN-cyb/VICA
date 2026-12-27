import SwiftUI
import AVFoundation
import UniformTypeIdentifiers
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

// MARK: - Muted AVPlayerLayer View (60 FPS Hardware Video Decoding)

private final class CinemaPlayerContainerUIView: UIView {
    override class var layerClass: AnyClass {
        AVPlayerLayer.self
    }

    var playerLayer: AVPlayerLayer {
        layer as! AVPlayerLayer
    }
}

private struct CinemaVideoSurface: UIViewRepresentable {
    let avPlayer: AVPlayer
    let fillScreen: Bool

    func makeUIView(context: Context) -> CinemaPlayerContainerUIView {
        let view = CinemaPlayerContainerUIView()
        view.backgroundColor = .black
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

// MARK: - Dual-Engine Video + CoreAudio DSP Sync Controller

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
    private var isTornDown = false

    var movieTitle: String = "Film"

    init() {
        avPlayer.isMuted = true
        avPlayer.volume = 0.0
        avPlayer.allowsExternalPlayback = false
        avPlayer.actionAtItemEnd = .pause
    }

    func start(url: URL) {
        isTornDown = false
        securityScopedURL = url
        hasSecurityAccess = url.startAccessingSecurityScopedResource()
        movieTitle = url.deletingPathExtension().lastPathComponent

        let asset = AVURLAsset(url: url)
        let item = AVPlayerItem(asset: asset)
        avPlayer.replaceCurrentItem(with: item)
        avPlayer.isMuted = true
        avPlayer.volume = 0.0

        let rawDur = CMTimeGetSeconds(asset.duration)
        if rawDur.isFinite && rawDur > 0 {
            videoDuration = rawDur
        }

        // 1. Fast Path: Direct AVAudioFile reading on the video container (< 5 ms)
        do {
            let dur = try AudioPlayer.shared.startExternalVideoAudio(audioURL: url, title: movieTitle)
            videoDuration = max(videoDuration, dur)
            hasAudioTrack = true
            isPreparingAudio = false
            avPlayer.seek(to: .zero, toleranceBefore: .zero, toleranceAfter: .zero)
            avPlayer.playImmediately(atRate: AudioPlayer.shared.rate)
            startSyncMonitor()
            return
        } catch {
            // 2. Fallback Path: Check if asset contains an audio track, then extract temporary .m4a
            let audioTracks = asset.tracks(withMediaType: .audio)
            if audioTracks.isEmpty {
                hasAudioTrack = false
                isPreparingAudio = false
                if videoDuration <= 0 { videoDuration = max(1, CMTimeGetSeconds(asset.duration)) }
                avPlayer.play()
                startSyncMonitor()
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
        let pTimer = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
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
                        self.avPlayer.seek(to: .zero, toleranceBefore: .zero, toleranceAfter: .zero)
                        self.avPlayer.playImmediately(atRate: AudioPlayer.shared.rate)
                        self.startSyncMonitor()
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

    // MARK: - Transport & < 0.08s A/V Drift Sync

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
        avPlayer.seek(to: targetCM, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            DispatchQueue.main.async {
                self?.isVideoSeekInFlight = false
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
        let audioPlaying = AudioPlayer.shared.isPlaying
        if audioPlaying {
            let targetTime = AudioPlayer.shared.precisePlaybackTime()
            let cm = CMTime(seconds: targetTime, preferredTimescale: 600)
            avPlayer.seek(to: cm, toleranceBefore: .zero, toleranceAfter: .zero)
            avPlayer.playImmediately(atRate: AudioPlayer.shared.rate)
        } else {
            avPlayer.pause()
        }
    }

    private func startSyncMonitor() {
        syncTimer?.invalidate()
        let timer = Timer(timeInterval: 0.16, repeats: true) { [weak self] _ in
            self?.checkDriftAndSync()
        }
        RunLoop.main.add(timer, forMode: .common)
        syncTimer = timer
    }

    private func checkDriftAndSync() {
        guard !isTornDown, !isPreparingAudio else { return }
        avPlayer.isMuted = true
        avPlayer.volume = 0.0

        if !hasAudioTrack {
            let vt = CMTimeGetSeconds(avPlayer.currentTime())
            if vt.isFinite && vt >= 0 { silentVideoTime = vt }
            return
        }

        let audioPlayer = AudioPlayer.shared
        let audioPlaying = audioPlayer.isPlaying
        let videoPlaying = avPlayer.timeControlStatus == .playing

        // Keep play/pause & rate mirrored (supports Lock Screen / AirPods controls seamlessly)
        if audioPlaying && !videoPlaying {
            avPlayer.playImmediately(atRate: audioPlayer.rate)
        } else if !audioPlaying && videoPlaying {
            avPlayer.pause()
            return
        }

        guard audioPlaying else { return }
        if abs(avPlayer.rate - audioPlayer.rate) > 0.01 {
            avPlayer.rate = audioPlayer.rate
        }

        guard !isVideoSeekInFlight else { return }
        let audioTime = audioPlayer.precisePlaybackTime()
        let videoTime = CMTimeGetSeconds(avPlayer.currentTime())
        guard videoTime.isFinite, audioTime.isFinite else { return }

        // Silent frame-accurate drift correction whenever A/V diverges beyond 80 ms
        let drift = abs(videoTime - audioTime)
        if drift > 0.08 {
            isVideoSeekInFlight = true
            let cm = CMTime(seconds: audioTime, preferredTimescale: 600)
            avPlayer.seek(to: cm, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
                DispatchQueue.main.async {
                    self?.isVideoSeekInFlight = false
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

// MARK: - Full-Screen Cinema Video Player View (Portrait & Landscape + Floating DSP Studio)

struct CinemaVideoPlayerView: View {
    let videoURL: URL

    @EnvironmentObject var player: AudioPlayer
    @ObservedObject private var clock = AudioPlayer.shared.clock
    @StateObject private var session = CinemaVideoSessionController()
    @Environment(\.dismiss) private var dismiss

    @State private var showControls = true
    @State private var showCinemaDSPPanel = false
    @State private var showEQSheet = false
    @State private var fillScreen = false
    @State private var manualLandscape = false
    @State private var isScrubbing = false
    @State private var scrubValue: Double = 0
    @State private var autoHideWork: DispatchWorkItem?

    var body: some View {
        GeometryReader { geo in
            let viewportWidth = manualLandscape ? geo.size.height : geo.size.width
            let viewportHeight = manualLandscape ? geo.size.width : geo.size.height

            ZStack {
                Color.black.ignoresSafeArea()

                ZStack {
                    CinemaVideoSurface(avPlayer: session.avPlayer, fillScreen: fillScreen)
                        .ignoresSafeArea()
                        .contentShape(Rectangle())
                        .onTapGesture {
                            withAnimation(.easeInOut(duration: 0.2)) {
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

    // MARK: - Overlays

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
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.black.opacity(0.82)))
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
            Button("Kapat") {
                dismiss()
            }
            .buttonStyle(.borderedProminent)
        }
        .padding(24)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.black.opacity(0.88)))
        .padding(24)
    }

    private var controlsOverlay: some View {
        VStack(spacing: 0) {
            // Top bar
            HStack(spacing: 12) {
                Button {
                    dismiss()
                } label: {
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
                    withAnimation(.easeInOut(duration: 0.25)) {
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
                    withAnimation(.spring(response: 0.32, dampingFraction: 0.82)) {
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

            // Center Transport (-10s / Play-Pause / +10s)
            HStack(spacing: 44) {
                Button {
                    session.skip(by: -10)
                    scheduleAutoHide()
                } label: {
                    Image(systemName: "gobackward.10")
                        .font(.system(size: 30, weight: .semibold))
                        .foregroundColor(.white)
                        .padding(12)
                        .background(Circle().fill(Color.black.opacity(0.38)))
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
                        .background(Circle().fill(Color.black.opacity(0.38)))
                }
            }

            Spacer()

            // Bottom Scrub Bar + One-Tap Audio Mode Strip
            VStack(spacing: 10) {
                if !session.hasAudioTrack {
                    Text("Bu videoda ses izi bulunamadı (sessiz video)")
                        .font(.caption2)
                        .foregroundColor(.orange)
                }

                let liveTime = session.hasAudioTrack ? clock.time : session.silentVideoTime
                let shownTime = isScrubbing ? scrubValue : liveTime
                let totalDur = session.effectiveDuration

                VStack(spacing: 2) {
                    Slider(
                        value: Binding(
                            get: { min(max(0, shownTime), totalDur) },
                            set: { val in
                                scrubValue = val
                                isScrubbing = true
                                autoHideWork?.cancel()
                            }
                        ),
                        in: 0...max(totalDur, 1),
                        onEditingChanged: { editing in
                            if !editing {
                                session.seek(to: scrubValue)
                                isScrubbing = false
                                scheduleAutoHide()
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
                    .foregroundColor(.white.opacity(0.75))
                }

                // Quick One-Tap Listening Mode Pills + 10-Band EQ shortcut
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

                        Button {
                            showEQSheet = true
                        } label: {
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

    // MARK: - Floating Cinema DSP Panel (60 FPS Local-State Sliders)

    private var cinemaDSPDrawer: some View {
        VStack(spacing: 0) {
            Spacer()
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Label("Sahneye Duyarlı Sinema DSP", systemImage: "film.fill")
                        .font(.headline)
                        .foregroundColor(.white)
                    Spacer()
                    Button {
                        showEQSheet = true
                    } label: {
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
                    .fill(Color(red: 0.09, green: 0.09, blue: 0.12).opacity(0.95))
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
            if session.isCurrentlyPlaying && !isScrubbing && !showCinemaDSPPanel {
                withAnimation(.easeInOut(duration: 0.25)) {
                    showControls = false
                }
            }
        }
        autoHideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 4.0, execute: work)
    }
}
