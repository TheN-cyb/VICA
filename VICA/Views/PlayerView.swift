import SwiftUI
import AVKit
import MediaPlayer

struct PlayerView: View {
    @EnvironmentObject var player: AudioPlayer
    @EnvironmentObject var library: LibraryStore
    @EnvironmentObject var ui: UIState
    @ObservedObject private var clock = AudioPlayer.shared.clock
    @Environment(\.dismiss) private var dismiss

    @State private var isSeeking = false
    @State private var seekValue: Double = 0
    @State private var showQueue = false
    @State private var showEQ = false
    @State private var showLyrics = false
    @State private var showSleep = false
    @State private var showEffects = false
    @State private var bgColor = Color(red: 0.14, green: 0.08, blue: 0.24)

    var body: some View {
        GeometryReader { geo in
            let compact = geo.size.height < 690
            let artSize = min(geo.size.width - 56, compact ? geo.size.height * 0.33 : 304)

            ZStack {
                LinearGradient(colors: [bgColor.opacity(0.95), Color.black.opacity(0.96)],
                               startPoint: .top, endPoint: .bottom)
                    .ignoresSafeArea()

                if let song = player.currentSong {
                    VStack(spacing: compact ? 9 : 14) {
                        // Top bar + output device badge
                        HStack {
                            Button { dismiss() } label: {
                                Image(systemName: "chevron.down")
                                    .font(.title3.weight(.semibold))
                                    .foregroundColor(.white.opacity(0.85))
                                    .frame(width: 40, height: 34)
                            }
                            Spacer()
                            VStack(spacing: 3) {
                                HStack(spacing: 5) {
                                    Image(systemName: player.outputRouteIcon)
                                        .font(.caption2)
                                    Text(player.outputRouteName)
                                        .font(.caption2.weight(.semibold))
                                        .lineLimit(1)
                                }
                                .foregroundColor(player.isHeadphonesConnected ? .accentColor : .white.opacity(0.7))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 3)
                                .background(Capsule().fill(Color.white.opacity(0.10)))

                                Text(song.album)
                                    .font(.caption.weight(.medium))
                                    .foregroundColor(.white.opacity(0.85))
                                    .lineLimit(1)
                            }
                            Spacer()
                            Menu {
                                Button {
                                    ui.requestVideoPicker()
                                } label: {
                                    Label("Film / Video Aç (Sinema Modu)", systemImage: "film.fill")
                                }
                                Divider()
                                SongMenuItems(song: song)
                            } label: {
                                Image(systemName: "ellipsis.circle.fill")
                                    .font(.title3)
                                    .foregroundColor(.white.opacity(0.85))
                                    .frame(width: 40, height: 34)
                            }
                        }
                        .padding(.top, 6)

                        Spacer(minLength: 2)

                        // Artwork
                        ArtworkView(fileName: song.artworkFile, size: max(156, artSize), cornerRadius: 18, seed: song.title)
                            .scaleEffect(player.isPlaying ? 1.0 : 0.92)
                            .shadow(color: .black.opacity(0.5), radius: 20, y: 10)
                            .animation(.spring(response: 0.45, dampingFraction: 0.72), value: player.isPlaying)

                        // One-Tap Listening Modes + Active DSP Engine Badges
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                ForEach(ListeningProfile.allCases) { profile in
                                    let isSelected = player.activeListeningProfile == profile
                                    Button {
                                        player.applyListeningProfile(profile)
                                    } label: {
                                        Label(profile.shortLabel, systemImage: profile.icon)
                                            .font(.caption2.weight(.bold))
                                            .foregroundColor(.white)
                                            .padding(.horizontal, 10)
                                            .padding(.vertical, 5)
                                            .background(
                                                Capsule().fill(
                                                    isSelected
                                                        ? Color.accentColor.opacity(0.92)
                                                        : Color.white.opacity(0.13)
                                                )
                                            )
                                    }
                                    .buttonStyle(.plain)
                                }

                                Button {
                                    ui.requestVideoPicker()
                                } label: {
                                    Label("Film Aç", systemImage: "play.tv.fill")
                                        .font(.caption2.weight(.bold))
                                        .foregroundColor(.white)
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 5)
                                        .background(Capsule().fill(Color.orange.opacity(0.82)))
                                }
                                .buttonStyle(.plain)

                                if player.monoAudioEnabled {
                                    effectChip("Mono", icon: "speaker.fill") { showEffects = true }
                                }
                                if player.crossfadeSeconds >= 1 {
                                    effectChip(player.isCrossfading ? "Geçiş…" : "Crossfade \(Int(player.crossfadeSeconds))sn",
                                               icon: "arrow.left.arrow.right") { showEffects = true }
                                }
                                if player.normalizationEnabled {
                                    effectChip("Norm • \(player.normalizationLevel.shortLabel)", icon: "speaker.wave.3.fill") {
                                        showEffects = true
                                    }
                                }
                                if player.eqEnabled || player.bassBoost > 0.5 || player.clarityBoost > 0.5 || player.outputProfile != .flat {
                                    effectChip(eqBadgeTitle, icon: "slider.vertical.3") { showEQ = true }
                                }
                                if player.loopA != nil {
                                    effectChip(player.loopB != nil ? "A-B" : "A…", icon: "repeat") { showEffects = true }
                                }
                            }
                            .padding(.horizontal, 2)
                        }

                        Spacer(minLength: 2)

                        // Title + Favorite
                        HStack(alignment: .center, spacing: 12) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(song.title)
                                    .font(compact ? .headline : .title3.bold())
                                    .foregroundColor(.white)
                                    .lineLimit(1)
                                Text(song.artist)
                                    .font(.subheadline)
                                    .foregroundColor(.white.opacity(0.72))
                                    .lineLimit(1)
                            }
                            Spacer()
                            Button { library.toggleFavorite(song.id) } label: {
                                Image(systemName: song.isFavorite ? "heart.fill" : "heart")
                                    .font(.title2)
                                    .foregroundColor(song.isFavorite ? .accentColor : .white.opacity(0.8))
                            }
                        }

                        // Progress bar
                        VStack(spacing: 4) {
                            let displayTime = isSeeking ? seekValue : clock.time
                            Slider(value: Binding(get: { displayTime }, set: { newVal in
                                seekValue = newVal
                                isSeeking = true
                            }), in: 0...max(player.duration, 1)) { editing in
                                if !editing {
                                    player.seek(to: seekValue)
                                    isSeeking = false
                                }
                            }
                            .tint(.white)

                            HStack {
                                Text(Formatters.time(displayTime))
                                Spacer()
                                if player.rate != 1.0 {
                                    Text(String(format: "%.2gx", player.rate))
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 1)
                                        .background(Capsule().fill(Color.white.opacity(0.18)))
                                }
                                Spacer()
                                Text("-\(Formatters.time(max(0, player.duration - displayTime)))")
                            }
                            .font(.caption2.monospacedDigit())
                            .foregroundColor(.white.opacity(0.65))
                        }

                        // Transport controls
                        HStack(spacing: 0) {
                            Button { player.toggleShuffle() } label: {
                                Image(systemName: "shuffle")
                                    .font(.body.weight(.semibold))
                                    .foregroundColor(player.shuffleEnabled ? .accentColor : .white.opacity(0.6))
                                    .frame(width: 42, height: 42)
                            }
                            Spacer()
                            Button { player.previous() } label: {
                                Image(systemName: "backward.fill")
                                    .font(compact ? .title2 : .title)
                                    .foregroundColor(.white)
                                    .frame(width: 48, height: 48)
                            }
                            Spacer()
                            Button { player.togglePlayPause() } label: {
                                Image(systemName: player.isPlaying ? "pause.circle.fill" : "play.circle.fill")
                                    .font(.system(size: compact ? 58 : 66))
                                    .foregroundColor(.white)
                            }
                            Spacer()
                            Button { player.next() } label: {
                                Image(systemName: "forward.fill")
                                    .font(compact ? .title2 : .title)
                                    .foregroundColor(.white)
                                    .frame(width: 48, height: 48)
                            }
                            Spacer()
                            Button { player.cycleRepeat() } label: {
                                Image(systemName: player.repeatMode.icon)
                                    .font(.body.weight(.semibold))
                                    .foregroundColor(player.repeatMode == .off ? .white.opacity(0.6) : .accentColor)
                                    .frame(width: 42, height: 42)
                            }
                        }

                        // Volume slider
                        VolumeSlider()
                            .frame(height: 24)
                            .padding(.horizontal, 4)

                        // Bottom tools
                        HStack {
                            PlayerToolButton(icon: "quote.bubble", active: false) { showLyrics = true }
                            Spacer()
                            PlayerToolButton(icon: "slider.vertical.3",
                                             active: player.eqEnabled || player.bassBoost > 0.5 || player.clarityBoost > 0.5 || player.outputProfile != .flat) {
                                showEQ = true
                            }
                            Spacer()
                            PlayerToolButton(icon: "waveform.circle", active: player.hasActiveEffects) { showEffects = true }
                            Spacer()
                            PlayerToolButton(icon: "film", active: player.cinemaModeEnabled) { ui.requestVideoPicker() }
                            Spacer()
                            PlayerToolButton(icon: "moon.zzz", active: player.sleepTimerEnd != nil || player.sleepAtEndOfTrack) { showSleep = true }
                            Spacer()
                            AirPlayButton().frame(width: 34, height: 34)
                            Spacer()
                            PlayerToolButton(icon: "list.bullet", active: false) { showQueue = true }
                        }
                        .padding(.bottom, compact ? 4 : 8)
                    }
                    .padding(.horizontal, 22)
                    .onAppear { updateColor(for: song) }
                    .onChange(of: song.id) { _ in updateColor(for: song) }
                }
            }
        }
        .preferredColorScheme(.dark)
        .modifier(GlobalSheets(enabled: true))
        .sheet(isPresented: $showQueue) { QueueSheetView().environmentObject(player).themed() }
        .sheet(isPresented: $showEQ) { EqualizerView().environmentObject(player).themed() }
        .sheet(isPresented: $showLyrics) {
            if let song = player.currentSong {
                LyricsView(song: song).environmentObject(player).themed()
            }
        }
        .sheet(isPresented: $showSleep) { SleepTimerSheet().environmentObject(player).themed() }
        .sheet(isPresented: $showEffects) {
            SoundEffectsSheet()
                .environmentObject(player)
                .environmentObject(ui)
                .themed()
        }
    }

    private var eqBadgeTitle: String {
        if player.eqEnabled {
            return "EQ • \(player.eqPreset)"
        }
        if player.outputProfile != .flat {
            return player.outputProfile.shortLabel
        }
        return "Bas/Netlik"
    }

    private func effectChip(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .font(.caption2.weight(.bold))
                .foregroundColor(.white)
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(Capsule().fill(Color.white.opacity(0.20)))
        }
        .buttonStyle(.plain)
    }

    private func updateColor(for song: Song) {
        if let image = ArtworkCache.shared.image(for: song.artworkFile),
           let avg = image.averageColor {
            withAnimation(.easeInOut(duration: 0.45)) {
                bgColor = Color(avg)
            }
        } else {
            withAnimation(.easeInOut(duration: 0.45)) {
                bgColor = Color(red: 0.16, green: 0.08, blue: 0.28)
            }
        }
    }
}

private struct PlayerToolButton: View {
    let icon: String
    let active: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.body.weight(.semibold))
                .foregroundColor(active ? .accentColor : .white.opacity(0.75))
                .frame(width: 32, height: 34)
        }
    }
}

struct VolumeSlider: UIViewRepresentable {
    func makeUIView(context: Context) -> MPVolumeView {
        let view = MPVolumeView(frame: .zero)
        view.showsRouteButton = false
        view.tintColor = .white
        return view
    }
    func updateUIView(_ uiView: MPVolumeView, context: Context) {}
}

struct AirPlayButton: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let view = AVRoutePickerView()
        view.tintColor = UIColor.white.withAlphaComponent(0.75)
        view.activeTintColor = UIColor.systemPink
        return view
    }
    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {}
}

// MARK: - Queue Sheet

struct QueueSheetView: View {
    @EnvironmentObject var player: AudioPlayer
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationView {
            List {
                if let current = player.currentSong {
                    Section(header: Text("Şimdi Çalıyor")) {
                        HStack(spacing: 12) {
                            ArtworkView(fileName: current.artworkFile, size: 46, cornerRadius: 6, seed: current.title)
                            VStack(alignment: .leading) {
                                Text(current.title).font(.body.weight(.semibold)).foregroundColor(.accentColor).lineLimit(1)
                                Text(current.artist).font(.caption).foregroundColor(.secondary).lineLimit(1)
                            }
                            Spacer()
                            NowPlayingBars(animating: player.isPlaying)
                        }
                    }
                }

                Section(header: HStack {
                    Text("Sıradakiler (\(player.upNext.count))")
                    Spacer()
                    if !player.upNext.isEmpty {
                        Button("Temizle") { player.clearUpNext() }
                            .font(.caption)
                    }
                }, footer: Text(player.autoplayEnabled
                                ? "Otomatik çalma açık: sıra bittiğinde kütüphanendeki benzer şarkılarla kesintisiz devam eder."
                                : "Otomatik çalma kapalı.")) {
                    if player.upNext.isEmpty {
                        Text("Sırada başka şarkı yok.")
                            .foregroundColor(.secondary)
                    } else {
                        ForEach(Array(player.upNext.enumerated()), id: \.element.id) { index, song in
                            Button { player.jumpToUpNext(offset: index) } label: {
                                HStack(spacing: 12) {
                                    ArtworkView(fileName: song.artworkFile, size: 42, cornerRadius: 6, seed: song.title)
                                    VStack(alignment: .leading) {
                                        Text(song.title).foregroundColor(.primary).lineLimit(1)
                                        Text(song.artist).font(.caption).foregroundColor(.secondary).lineLimit(1)
                                    }
                                    Spacer()
                                    Text(Formatters.time(song.duration))
                                        .font(.caption.monospacedDigit())
                                        .foregroundColor(.secondary)
                                }
                            }
                        }
                        .onDelete { player.removeFromUpNext(at: $0) }
                        .onMove { player.moveUpNext(from: $0, to: $1) }
                    }
                }
            }
            .navigationTitle("Çalma Sırası")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) { EditButton() }
                ToolbarItem(placement: .confirmationAction) { Button("Bitti") { dismiss() } }
            }
        }
    }
}

// MARK: - Smooth Local-State Sliders (60 FPS on iOS 15 without global redraws)

struct SmoothEQBandRow: View {
    let label: String
    let value: Float
    let disabled: Bool
    let onLiveChange: (Float) -> Void
    let onCommit: (Float) -> Void

    @State private var localValue: Float
    @State private var isDragging = false

    init(label: String, value: Float, disabled: Bool, onLiveChange: @escaping (Float) -> Void, onCommit: @escaping (Float) -> Void) {
        self.label = label
        self.value = value
        self.disabled = disabled
        self.onLiveChange = onLiveChange
        self.onCommit = onCommit
        _localValue = State(initialValue: value)
    }

    private func snapped(_ v: Float) -> Float {
        (v * 2).rounded() / 2
    }

    var body: some View {
        HStack(spacing: 12) {
            Text(label)
                .font(.caption.monospacedDigit().weight(.semibold))
                .frame(width: 36, alignment: .leading)
            Slider(
                value: Binding(
                    get: { localValue },
                    set: { newVal in
                        localValue = newVal
                        onLiveChange(snapped(newVal))
                    }
                ),
                in: -12...12,
                onEditingChanged: { editing in
                    isDragging = editing
                    if !editing {
                        let finalVal = snapped(localValue)
                        localValue = finalVal
                        onCommit(finalVal)
                    }
                }
            )
            .disabled(disabled)
            Text(String(format: "%+.0f", snapped(localValue)))
                .font(.caption.monospacedDigit())
                .foregroundColor(.secondary)
                .frame(width: 30, alignment: .trailing)
        }
        .onChange(of: value) { newVal in
            if !isDragging { localValue = newVal }
        }
        .onDisappear {
            if isDragging {
                isDragging = false
                onCommit(snapped(localValue))
            }
        }
    }
}

struct SmoothLabeledSliderRow: View {
    let title: String
    let value: Float
    let range: ClosedRange<Float>
    let snapStep: Float
    let disabled: Bool
    let accentValue: Bool
    let formatValue: (Float) -> String
    let onLiveChange: (Float) -> Void
    let onCommit: (Float) -> Void

    @State private var localValue: Float
    @State private var isDragging = false

    init(title: String,
         value: Float,
         range: ClosedRange<Float>,
         snapStep: Float,
         disabled: Bool = false,
         accentValue: Bool = false,
         formatValue: @escaping (Float) -> String,
         onLiveChange: @escaping (Float) -> Void,
         onCommit: @escaping (Float) -> Void) {
        self.title = title
        self.value = value
        self.range = range
        self.snapStep = snapStep
        self.disabled = disabled
        self.accentValue = accentValue
        self.formatValue = formatValue
        self.onLiveChange = onLiveChange
        self.onCommit = onCommit
        _localValue = State(initialValue: value)
    }

    private func snapped(_ v: Float) -> Float {
        guard snapStep > 0 else { return v }
        return (v / snapStep).rounded() * snapStep
    }

    var body: some View {
        VStack(spacing: 4) {
            HStack {
                Text(title)
                Spacer()
                Text(formatValue(snapped(localValue)))
                    .font(accentValue ? .subheadline.monospacedDigit().weight(.semibold) : .caption.monospacedDigit())
                    .foregroundColor(accentValue ? .accentColor : .secondary)
            }
            Slider(
                value: Binding(
                    get: { localValue },
                    set: { newVal in
                        localValue = newVal
                        onLiveChange(snapped(newVal))
                    }
                ),
                in: range,
                onEditingChanged: { editing in
                    isDragging = editing
                    if !editing {
                        let finalVal = snapped(localValue)
                        localValue = finalVal
                        onCommit(finalVal)
                    }
                }
            )
            .disabled(disabled)
        }
        .padding(.vertical, 2)
        .onChange(of: value) { newVal in
            if !isDragging { localValue = newVal }
        }
        .onDisappear {
            if isDragging {
                isDragging = false
                onCommit(snapped(localValue))
            }
        }
    }
}

struct SmoothBalanceSliderRow: View {
    let value: Float
    let disabled: Bool
    let onLiveChange: (Float) -> Void
    let onCommit: (Float) -> Void

    @State private var localValue: Float
    @State private var isDragging = false

    init(value: Float, disabled: Bool, onLiveChange: @escaping (Float) -> Void, onCommit: @escaping (Float) -> Void) {
        self.value = value
        self.disabled = disabled
        self.onLiveChange = onLiveChange
        self.onCommit = onCommit
        _localValue = State(initialValue: value)
    }

    private func snapped(_ v: Float) -> Float {
        let r = (v * 20).rounded() / 20
        return abs(r) < 0.04 ? 0 : r
    }

    var body: some View {
        HStack {
            Text("L")
                .font(.caption.bold())
                .foregroundColor(.secondary)
            Slider(
                value: Binding(
                    get: { localValue },
                    set: { newVal in
                        localValue = newVal
                        onLiveChange(snapped(newVal))
                    }
                ),
                in: -1...1,
                onEditingChanged: { editing in
                    isDragging = editing
                    if !editing {
                        let finalVal = snapped(localValue)
                        localValue = finalVal
                        onCommit(finalVal)
                    }
                }
            )
            .disabled(disabled)
            Text("R")
                .font(.caption.bold())
                .foregroundColor(.secondary)
        }
        .onChange(of: value) { newVal in
            if !isDragging { localValue = newVal }
        }
        .onDisappear {
            if isDragging {
                isDragging = false
                onCommit(snapped(localValue))
            }
        }
    }
}

// MARK: - 10-Band Equalizer, Custom Presets, Output Profile & Enhancers

struct EqualizerView: View {
    @EnvironmentObject var player: AudioPlayer
    @Environment(\.dismiss) private var dismiss

    @State private var showSavePresetSheet = false
    @State private var customPresetDraft = ""

    private let labels = ["32", "64", "125", "250", "500", "1K", "2K", "4K", "8K", "16K"]

    var body: some View {
        NavigationView {
            List {
                Section(header: Text("Ses İyileştiriciler ve Çıkış Profili"),
                        footer: Text(player.outputProfile.subtitle)) {
                    Picker("Çıkış Profili", selection: $player.outputProfile) {
                        ForEach(AudioOutputProfile.allCases) { profile in
                            Label(profile.rawValue, systemImage: profile.icon).tag(profile)
                        }
                    }

                    if player.outputProfile != player.recommendedOutputProfile {
                        Button {
                            player.applyRecommendedOutputProfile()
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: "sparkles")
                                Text("\(player.outputRouteName) için Önerileni Uygula (\(player.recommendedOutputProfile.shortLabel))")
                                    .font(.footnote.weight(.medium))
                            }
                        }
                    }

                    SmoothLabeledSliderRow(
                        title: "Alt-Bas Güçlendirme (Sub-Bass)",
                        value: player.bassBoost,
                        range: 0...100,
                        snapStep: 1,
                        accentValue: player.bassBoost > 0,
                        formatValue: { "%\(Int($0))" },
                        onLiveChange: { player.setLiveBassBoost($0) },
                        onCommit: { player.bassBoost = $0 }
                    )

                    SmoothLabeledSliderRow(
                        title: "Netlik ve Tiz Parlaklığı (Clarity)",
                        value: player.clarityBoost,
                        range: 0...100,
                        snapStep: 1,
                        accentValue: player.clarityBoost > 0,
                        formatValue: { "%\(Int($0))" },
                        onLiveChange: { player.setLiveClarityBoost($0) },
                        onCommit: { player.clarityBoost = $0 }
                    )
                }

                Section(header: Text("10 Bant Ekolayzer")) {
                    Toggle("Ekolayzer Aktif", isOn: $player.eqEnabled)
                    SmoothLabeledSliderRow(
                        title: "Ön Yükseltme (Preamp)",
                        value: player.preampGain,
                        range: -12...12,
                        snapStep: 0.5,
                        disabled: !player.eqEnabled,
                        formatValue: { String(format: "%+.1f dB", $0) },
                        onLiveChange: { player.setLivePreamp($0) },
                        onCommit: { player.preampGain = $0 }
                    )
                }

                Section(header: HStack {
                    Text("Hazır ve Özel Profiller")
                    Spacer()
                    Button {
                        customPresetDraft = (player.eqPreset == "Özel" || EQPreset.all.contains(where: { $0.name == player.eqPreset }))
                            ? ""
                            : player.eqPreset
                        showSavePresetSheet = true
                    } label: {
                        Label("Profili Kaydet", systemImage: "plus.circle.fill")
                            .font(.caption.weight(.semibold))
                    }
                }) {
                    if !player.customEQPresets.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Özel Profillerim (Silmek için basılı tut)")
                                .font(.caption2)
                                .foregroundColor(.secondary)
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 8) {
                                    ForEach(player.customEQPresets) { custom in
                                        HStack(spacing: 6) {
                                            Button {
                                                player.applyCustomPreset(custom)
                                            } label: {
                                                Text(custom.name)
                                                    .font(.subheadline.weight(.semibold))
                                            }
                                            .buttonStyle(.plain)

                                            Button {
                                                player.deleteCustomPreset(custom.id)
                                            } label: {
                                                Image(systemName: "xmark.circle.fill")
                                                    .font(.caption)
                                                    .opacity(0.8)
                                            }
                                            .buttonStyle(.plain)
                                        }
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 7)
                                        .background(Capsule().fill(player.eqPreset == custom.name ? Color.accentColor : Color.accentColor.opacity(0.16)))
                                        .foregroundColor(player.eqPreset == custom.name ? .white : .accentColor)
                                        .contextMenu {
                                            Button {
                                                player.applyCustomPreset(custom)
                                            } label: {
                                                Label("Uygula", systemImage: "checkmark")
                                            }
                                            Button(role: .destructive) {
                                                player.deleteCustomPreset(custom.id)
                                            } label: {
                                                Label("Özel Profili Sil", systemImage: "trash")
                                            }
                                        }
                                    }
                                }
                                .padding(.vertical, 2)
                            }
                        }
                    }

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(EQPreset.all) { preset in
                                Button {
                                    player.applyPreset(preset)
                                } label: {
                                    Text(preset.name)
                                        .font(.subheadline.weight(.medium))
                                        .padding(.horizontal, 14)
                                        .padding(.vertical, 8)
                                        .background(Capsule().fill(player.eqPreset == preset.name ? Color.accentColor : Color.secondary.opacity(0.18)))
                                        .foregroundColor(player.eqPreset == preset.name ? .white : .primary)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.vertical, 6)
                    }
                }

                Section(header: Text("Frekans Bantları (-12 dB / +12 dB)")) {
                    ForEach(0..<10, id: \.self) { i in
                        SmoothEQBandRow(
                            label: labels[i],
                            value: player.eqGains[i],
                            disabled: !player.eqEnabled,
                            onLiveChange: { player.setLiveEQBand(i, gain: $0) },
                            onCommit: { player.setGain($0, band: i) }
                        )
                    }
                }

                Section {
                    Button("Tüm EQ ve İyileştiricileri Sıfırla") {
                        player.applyPreset(EQPreset.all[0])
                        player.preampGain = 0
                        player.bassBoost = 0
                        player.clarityBoost = 0
                        player.outputProfile = .flat
                    }
                }
            }
            .navigationTitle("Ekolayzer ve Ses")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Bitti") { dismiss() } }
            }
            .sheet(isPresented: $showSavePresetSheet) {
                NameInputSheet(
                    title: "Özel EQ Profili Kaydet",
                    placeholder: "Profil adı (ör. Arabada Bas)",
                    text: $customPresetDraft
                ) { name in
                    player.saveCustomPreset(name: name)
                }
                .themed()
            }
        }
    }
}

// MARK: - Listening Modes, Scene-Aware Cinema Studio, Deep 8D, Reverb & Loop

struct SoundEffectsSheet: View {
    @EnvironmentObject var player: AudioPlayer
    @EnvironmentObject var ui: UIState
    @Environment(\.dismiss) private var dismiss

    private let gridColumns = [
        GridItem(.flexible(), spacing: 8),
        GridItem(.flexible(), spacing: 8)
    ]

    var body: some View {
        NavigationView {
            Form {
                // MARK: - 1. Tek Dokunuşlu Profesyonel Dinleme Modları
                Section(
                    header: Text("Hızlı Dinleme Modları"),
                    footer: Text(player.activeListeningProfile.subtitle)
                ) {
                    LazyVGrid(columns: gridColumns, spacing: 8) {
                        ForEach(ListeningProfile.allCases) { mode in
                            let active = player.activeListeningProfile == mode
                            Button {
                                player.applyListeningProfile(mode)
                            } label: {
                                HStack(spacing: 8) {
                                    Image(systemName: mode.icon)
                                        .font(.subheadline.weight(.semibold))
                                    Text(mode.rawValue)
                                        .font(.caption.weight(.semibold))
                                        .lineLimit(1)
                                    Spacer(minLength: 0)
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 10)
                                .background(
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .fill(active ? Color.accentColor : Color.secondary.opacity(0.14))
                                )
                                .foregroundColor(active ? .white : .primary)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.vertical, 4)
                }

                if player.monoAudioEnabled {
                    Section {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 8) {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .foregroundColor(.orange)
                                Text("Mono Ses Aktif")
                                    .font(.subheadline.weight(.semibold))
                            }
                            Text("L ve R kanalları tek kulaklık için birleştirildiğinden 8D Binaural dönüş ve Sol/Sağ denge geçici olarak devre dışıdır.")
                                .font(.caption)
                                .foregroundColor(.secondary)
                            Button("Mono Sesi Kapat (Stereo'ya Dön)") {
                                player.monoAudioEnabled = false
                                Haptics.light()
                            }
                            .font(.caption.weight(.semibold))
                        }
                        .padding(.vertical, 4)
                    }
                }

                // MARK: - 2. Sahneye Duyarlı Sinema / Film Modu
                Section(
                    header: Text("Sinema / Film Modu (Sahneye Duyarlı DSP)"),
                    footer: Text("Diyalog anlarında yankıyı otomatik kısarak konuşmaları netleştirir; aksiyon ve müzik yükselişlerinde 2.2 kHz koyu sinema salonu derinliğini ve LFE alt-bası dinamik açar.")
                ) {
                    Toggle(isOn: $player.cinemaModeEnabled) {
                        Label("Sinema Modu", systemImage: "film.fill")
                    }

                    Toggle(isOn: $player.nightCinemaEnabled) {
                        Label("Gece Sineması (Night DRC)", systemImage: "moon.stars.fill")
                    }

                    Button {
                        dismiss()
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                            ui.requestVideoPicker()
                        }
                    } label: {
                        Label("Film / Video Aç (Sinema Modu)", systemImage: "play.tv.fill")
                    }

                    if player.cinemaModeEnabled {
                        SmoothLabeledSliderRow(
                            title: "Derinlik ve Atmosfer",
                            value: player.cinemaDepth,
                            range: 0...100,
                            snapStep: 1,
                            accentValue: true,
                            formatValue: { "%\(Int($0))" },
                            onLiveChange: { player.setLiveCinemaDepth($0) },
                            onCommit: { player.cinemaDepth = $0 }
                        )

                        SmoothLabeledSliderRow(
                            title: "Diyalog Netliği",
                            value: player.cinemaDialogueClarity,
                            range: 0...100,
                            snapStep: 1,
                            accentValue: true,
                            formatValue: { "%\(Int($0))" },
                            onLiveChange: { player.setLiveCinemaDialogueClarity($0) },
                            onCommit: { player.cinemaDialogueClarity = $0 }
                        )

                        SmoothLabeledSliderRow(
                            title: "Sinema LFE Bas",
                            value: player.cinemaLFELevel,
                            range: 0...100,
                            snapStep: 1,
                            accentValue: true,
                            formatValue: { "%\(Int($0))" },
                            onLiveChange: { player.setLiveCinemaLFELevel($0) },
                            onCommit: { player.cinemaLFELevel = $0 }
                        )
                    }
                }

                // MARK: - 3. Gerçek Derin 8D / 3D Binaural Ses
                Section(
                    header: Text("Gerçek Derin 8D / 3D Binaural Ses"),
                    footer: Text(eightDFooterText)
                ) {
                    Toggle(isOn: $player.eightDEnabled) {
                        Label("8D Ses Modu", systemImage: "headphones")
                    }
                    .disabled(player.monoAudioEnabled)

                    if player.eightDEnabled {
                        Picker("Dönüş Hızı", selection: $player.eightDSpeed) {
                            ForEach(EightDSpeed.allCases) { speed in
                                Text(speed.rawValue).tag(speed)
                            }
                        }
                        .pickerStyle(.segmented)
                        .disabled(player.monoAudioEnabled)

                        SmoothLabeledSliderRow(
                            title: "Derinlik ve Oda Genişliği",
                            value: player.eightDDepth,
                            range: 0...100,
                            snapStep: 1,
                            disabled: player.monoAudioEnabled,
                            accentValue: true,
                            formatValue: { "%\(Int($0))" },
                            onLiveChange: { player.setLiveEightDDepth($0) },
                            onCommit: { player.eightDDepth = $0 }
                        )

                        Picker("Mesafe (Sahne)", selection: $player.eightDDistance) {
                            ForEach(EightDDistance.allCases) { dist in
                                Text(dist.rawValue).tag(dist)
                            }
                        }
                        .disabled(player.monoAudioEnabled)

                        Picker("Yörünge Modu", selection: $player.eightDOrbit) {
                            ForEach(EightDOrbit.allCases) { orbit in
                                Label(orbit.rawValue, systemImage: orbit.icon).tag(orbit)
                            }
                        }
                        .disabled(player.monoAudioEnabled)
                    }
                }

                // MARK: - 4. Sabit Oda Yankısı / Reverb
                Section(
                    header: Text("Sabit Oda Yankısı / Reverb"),
                    footer: Text(reverbFooterText)
                ) {
                    Toggle(isOn: $player.reverbEnabled) {
                        Label("Özel Reverb Aktif", systemImage: "waveform")
                    }
                    Picker("Ortam", selection: $player.reverbStyle) {
                        ForEach(ReverbStyle.allCases) { style in
                            Text(style.name).tag(style)
                        }
                    }
                    .disabled(!player.reverbEnabled)

                    SmoothLabeledSliderRow(
                        title: "Yankı Yoğunluğu",
                        value: player.reverbWetDry,
                        range: 0...80,
                        snapStep: 1,
                        disabled: !player.reverbEnabled,
                        formatValue: { "%\(Int($0))" },
                        onLiveChange: { player.setLiveReverbWetDry($0) },
                        onCommit: { player.reverbWetDry = $0 }
                    )
                }

                // MARK: - 5. Hız ve Ton
                Section(header: Text("Hız ve Ton (Slowed+Reverb / Nightcore)")) {
                    SmoothLabeledSliderRow(
                        title: "Çalma Hızı",
                        value: player.rate,
                        range: 0.5...2.0,
                        snapStep: 0.05,
                        accentValue: true,
                        formatValue: { String(format: "%.2fx", $0) },
                        onLiveChange: { player.setLiveRate($0) },
                        onCommit: { player.rate = $0 }
                    )

                    SmoothLabeledSliderRow(
                        title: "Ton Kaydırma",
                        value: player.pitch,
                        range: -600...600,
                        snapStep: 50,
                        accentValue: true,
                        formatValue: { String(format: "%+.1f yarım ton", $0 / 100) },
                        onLiveChange: { player.setLivePitch($0) },
                        onCommit: { player.pitch = $0 }
                    )

                    HStack(spacing: 8) {
                        Button("Slowed+Reverb") { player.applySlowedReverb() }
                            .buttonStyle(.bordered)
                        Button("Nightcore") { player.applyNightcore() }
                            .buttonStyle(.bordered)
                        Button("Normal") {
                            player.rate = 1.0
                            player.pitch = 0
                            player.reverbEnabled = false
                        }
                        .buttonStyle(.bordered)
                    }
                    .font(.caption)
                }

                // MARK: - 6. Geçiş ve Ses Düzeyi
                Section(header: Text("Geçiş ve Ses Düzeyi (Hızlı Erişim)")) {
                    SmoothLabeledSliderRow(
                        title: "Crossfade (Çapraz Geçiş)",
                        value: player.crossfadeSeconds,
                        range: 0...12,
                        snapStep: 1,
                        accentValue: player.crossfadeSeconds >= 1,
                        formatValue: { $0 < 1 ? "Kapalı" : "\(Int($0)) sn" },
                        onLiveChange: { player.setLiveCrossfade($0) },
                        onCommit: { player.crossfadeSeconds = $0 }
                    )

                    Toggle("Ses Normalleştirme", isOn: $player.normalizationEnabled)
                    if player.normalizationEnabled {
                        Picker("Ses Seviyesi", selection: $player.normalizationLevel) {
                            ForEach(NormalizationLevel.allCases) { lvl in
                                Text(lvl.rawValue).tag(lvl)
                            }
                        }
                        .pickerStyle(.segmented)
                    }
                }

                // MARK: - 7. Kulaklık Sol / Sağ Denge & A-B Tekrar
                Section(
                    header: Text("Kulaklık Sol / Sağ Denge"),
                    footer: Text(balanceFooterText)
                ) {
                    SmoothBalanceSliderRow(
                        value: player.stereoBalance,
                        disabled: player.isEightDEffectivelyActive || player.monoAudioEnabled,
                        onLiveChange: { player.setLiveStereoBalance($0) },
                        onCommit: { player.stereoBalance = $0 }
                    )
                    if abs(player.stereoBalance) > 0.01 {
                        Button("Ortala") { player.stereoBalance = 0 }
                    }
                }

                Section(header: Text("A-B Bölüm Tekrarı")) {
                    HStack(spacing: 10) {
                        Button {
                            player.setLoopPointA()
                        } label: {
                            Text(player.loopA.map { "A: \(Formatters.time($0))" } ?? "A Noktası")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)

                        Button {
                            player.setLoopPointB()
                        } label: {
                            Text(player.loopB.map { "B: \(Formatters.time($0))" } ?? "B Noktası")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .disabled(player.loopA == nil)

                        if player.loopA != nil {
                            Button(role: .destructive) {
                                player.clearLoop()
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                            }
                            .buttonStyle(.borderless)
                        }
                    }
                }

                Section {
                    Button("Tüm Ses Efektlerini Sıfırla", role: .destructive) {
                        player.resetEffects()
                    }
                }
            }
            .navigationTitle("Sinema, 8D ve Efektler")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Bitti") { dismiss() } }
            }
        }
    }

    private var reverbFooterText: String {
        if player.cinemaModeEnabled {
            return "Sinema Modu açıkken 2.2 kHz koyu salon yankısı sahneye göre otomatik yönetilir."
        }
        if player.isEightDEffectivelyActive && !player.reverbEnabled {
            return "8D açıkken sabit geniş salon yankısı (\(player.eightDDistance.shortLabel)) sahneyi panner'dan bağımsız sarar."
        }
        return "Şarkıya sabit akustik salon derinliği ekler."
    }

    private var eightDFooterText: String {
        if player.eightDEnabled {
            let prefix = player.isHeadphonesConnected
                ? "HRTFHQ 3D + Alt-Bas Çapası (<88 Hz merkezde) aktif."
                : "En gerçekçi binaural derinlik için kulaklık takmanı öneririz."
            return "\(prefix) \(player.eightDOrbit.subtitle)."
        }
        return player.isHeadphonesConnected
            ? "Kulaklık bağlı — kafa arkası filtreleme, merkez alt-bas çapası ve sabit salon derinliğiyle gerçek 3D sahne oluşturur."
            : "En iyi 8D binaural deneyimi için kulaklık takmanı öneririz."
    }

    private var balanceFooterText: String {
        if player.monoAudioEnabled {
            return "Mono Ses açıkken sağ ve sol kulaklığa eşit birleşik sinyal gönderilir."
        }
        if player.isEightDEffectivelyActive {
            return "8D açıkken ses sahnesi 3 boyutlu yörüngede otomatik hareket eder."
        }
        return "Kulaklığın bir tarafı daha az ses veriyorsa buradan dengeleyebilirsin."
    }
}

// MARK: - Sleep Timer

struct SleepTimerSheet: View {
    @EnvironmentObject var player: AudioPlayer
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationView {
            List {
                if let end = player.sleepTimerEnd {
                    Section {
                        HStack {
                            Label("Zamanlayıcı aktif", systemImage: "moon.zzz.fill")
                                .foregroundColor(.accentColor)
                            Spacer()
                            Text(end, style: .relative)
                                .foregroundColor(.secondary)
                        }
                        Button("Zamanlayıcıyı İptal Et", role: .destructive) {
                            player.cancelSleepTimer()
                            dismiss()
                        }
                    }
                } else if player.sleepAtEndOfTrack {
                    Section {
                        Label("Bu şarkı bitince duracak", systemImage: "moon.zzz.fill")
                            .foregroundColor(.accentColor)
                        Button("İptal Et", role: .destructive) {
                            player.sleepAtEndOfTrack = false
                            dismiss()
                        }
                    }
                }

                Section {
                    Toggle("Sürede sesi yumuşakça kıs (Fade-Out)", isOn: $player.sleepFadeOut)
                }

                Section(header: Text("Süre Seç")) {
                    ForEach([5, 10, 15, 30, 45, 60, 90], id: \.self) { min in
                        Button("\(min) dakika sonra durdur") {
                            player.setSleepTimer(minutes: min)
                            dismiss()
                        }
                    }
                    Button("Bu şarkının sonunda durdur") {
                        player.setSleepAtEndOfTrack()
                        dismiss()
                    }
                }
            }
            .navigationTitle("Uyku Zamanlayıcısı")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Kapat") { dismiss() } }
            }
        }
    }
}

// MARK: - Synced & Editable Lyrics

struct LyricsView: View {
    let song: Song
    @EnvironmentObject var player: AudioPlayer
    @ObservedObject private var clock = AudioPlayer.shared.clock
    @Environment(\.dismiss) private var dismiss

    @State private var lyrics: Lyrics?
    @State private var loading = true
    @State private var showEditor = false
    @State private var draftText = ""

    var body: some View {
        NavigationView {
            Group {
                if loading {
                    VStack(spacing: 12) {
                        ProgressView()
                        Text("Şarkı sözleri aranıyor…")
                            .foregroundColor(.secondary)
                    }
                } else if let lyrics = lyrics {
                    if lyrics.instrumental {
                        EmptyStateView(icon: "pianokeys", title: "Enstrümantal", message: "Bu parça sözsüz görünüyor.")
                    } else if !lyrics.synced.isEmpty {
                        syncedScroll(lyrics.synced)
                    } else if let plain = lyrics.plain {
                        ScrollView {
                            Text(plain)
                                .font(.title3.weight(.medium))
                                .lineSpacing(8)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(24)
                        }
                    }
                } else {
                    VStack(spacing: 16) {
                        EmptyStateView(icon: "quote.bubble",
                                       title: "Şarkı sözü bulunamadı",
                                       message: "Şarkı bilgilerini düzenleyip tekrar arayabilir veya kendi şarkı sözlerini ekleyebilirsin.")
                        Button {
                            draftText = ""
                            showEditor = true
                        } label: {
                            Label("Şarkı Sözü Ekle", systemImage: "pencil")
                        }
                        .buttonStyle(.borderedProminent)
                    }
                }
            }
            .navigationTitle(song.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItemGroup(placement: .navigationBarLeading) {
                    Button { load(force: true) } label: { Image(systemName: "arrow.clockwise") }
                    Button {
                        draftText = LyricsService.editableText(from: lyrics)
                        showEditor = true
                    } label: {
                        Image(systemName: "pencil")
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Bitti") { dismiss() }
                }
            }
            .onAppear { load(force: false) }
            .sheet(isPresented: $showEditor) {
                NavigationView {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Düz metin veya [00:12.50] şeklinde zaman kodlu LRC sözleri yapıştırabilirsin.")
                            .font(.caption)
                            .foregroundColor(.secondary)
                            .padding(.horizontal)
                            .padding(.top, 8)
                        TextEditor(text: $draftText)
                            .font(.body)
                            .padding(.horizontal, 12)
                    }
                    .navigationTitle("Şarkı Sözlerini Düzenle")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("İptal") { showEditor = false }
                        }
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Kaydet") {
                                lyrics = LyricsService.saveCustom(draftText, for: song)
                                showEditor = false
                            }
                        }
                    }
                }
                .themed()
            }
        }
    }

    private func syncedScroll(_ lines: [LyricLine]) -> some View {
        let activeIdx = lines.lastIndex(where: { $0.time <= clock.time + 0.25 })
        return ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 18) {
                    ForEach(Array(lines.enumerated()), id: \.offset) { idx, line in
                        let isActive = idx == activeIdx
                        Button {
                            player.seek(to: line.time)
                        } label: {
                            Text(line.text.isEmpty ? "♪" : line.text)
                                .font(isActive ? .title2.bold() : .title3.weight(.medium))
                                .foregroundColor(isActive ? .accentColor : .secondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .buttonStyle(.plain)
                        .id(idx)
                    }
                }
                .padding(24)
            }
            .onChange(of: activeIdx) { idx in
                if let idx = idx {
                    withAnimation(.easeInOut(duration: 0.3)) {
                        proxy.scrollTo(idx, anchor: .center)
                    }
                }
            }
        }
    }

    private func load(force: Bool) {
        loading = true
        Task {
            let result = await LyricsService.fetch(for: song, forceRefresh: force)
            await MainActor.run {
                lyrics = result
                loading = false
            }
        }
    }
}
