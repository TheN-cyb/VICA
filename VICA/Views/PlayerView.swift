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
            let artSize = min(geo.size.width - 56, compact ? geo.size.height * 0.34 : 310)

            ZStack {
                LinearGradient(colors: [bgColor.opacity(0.95), Color.black.opacity(0.96)],
                               startPoint: .top, endPoint: .bottom)
                    .ignoresSafeArea()

                if let song = player.currentSong {
                    VStack(spacing: compact ? 10 : 16) {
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
                        ArtworkView(fileName: song.artworkFile, size: max(160, artSize), cornerRadius: 18, seed: song.title)
                            .scaleEffect(player.isPlaying ? 1.0 : 0.92)
                            .shadow(color: .black.opacity(0.5), radius: 20, y: 10)
                            .animation(.spring(response: 0.45, dampingFraction: 0.72), value: player.isPlaying)

                        // Active sound effect chips
                        if player.eightDEnabled || player.reverbEnabled || player.eqEnabled || player.loopA != nil {
                            HStack(spacing: 6) {
                                if player.eightDEnabled {
                                    effectChip("8D", icon: "headphones") { showEffects = true }
                                }
                                if player.reverbEnabled {
                                    effectChip(player.reverbStyle.name, icon: "waveform") { showEffects = true }
                                }
                                if player.eqEnabled {
                                    effectChip("EQ", icon: "slider.vertical.3") { showEQ = true }
                                }
                                if player.loopA != nil {
                                    effectChip(player.loopB != nil ? "A-B" : "A…", icon: "repeat") { showEffects = true }
                                }
                            }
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
                            PlayerToolButton(icon: "slider.vertical.3", active: player.eqEnabled) { showEQ = true }
                            Spacer()
                            PlayerToolButton(icon: "waveform.circle", active: player.hasActiveEffects) { showEffects = true }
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
        .sheet(isPresented: $showEffects) { SoundEffectsSheet().environmentObject(player).themed() }
    }

    private func effectChip(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .font(.caption2.weight(.bold))
                .foregroundColor(.white)
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(Capsule().fill(Color.accentColor.opacity(0.85)))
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
                .frame(width: 34, height: 34)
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
                }) {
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

private struct SmoothEQBandRow: View {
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

private struct SmoothLabeledSliderRow: View {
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

private struct SmoothBalanceSliderRow: View {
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

// MARK: - 10-Band Equalizer

struct EqualizerView: View {
    @EnvironmentObject var player: AudioPlayer
    @Environment(\.dismiss) private var dismiss

    private let labels = ["32", "64", "125", "250", "500", "1K", "2K", "4K", "8K", "16K"]

    var body: some View {
        NavigationView {
            List {
                Section {
                    Toggle("Ekolayzer Aktif", isOn: $player.eqEnabled)
                    SmoothLabeledSliderRow(
                        title: "Ön Yükseltme",
                        value: player.preampGain,
                        range: -12...12,
                        snapStep: 0.5,
                        disabled: !player.eqEnabled,
                        formatValue: { String(format: "%+.1f dB", $0) },
                        onLiveChange: { player.setLivePreamp($0) },
                        onCommit: { player.preampGain = $0 }
                    )
                }

                Section(header: Text("Hazır Profiller")) {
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

                Section(header: Text("10 Bant (-12 dB / +12 dB)")) {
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
                    Button("Sıfırla (Düz)") {
                        player.applyPreset(EQPreset.all[0])
                        player.preampGain = 0
                    }
                }
            }
            .navigationTitle("Ekolayzer")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Bitti") { dismiss() } }
            }
        }
    }
}

// MARK: - 8D Audio, Reverb, Speed/Pitch, Balance & A-B Loop

struct SoundEffectsSheet: View {
    @EnvironmentObject var player: AudioPlayer
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationView {
            Form {
                Section(header: Text("8D Ses Efekti"),
                        footer: Text(player.isHeadphonesConnected
                                     ? "Kulaklık bağlı — 8D ses efekti başının etrafında 360° döner."
                                     : "En iyi 8D deneyimi için kulaklık takmanı öneririz.")) {
                    Toggle(isOn: $player.eightDEnabled) {
                        Label("8D Ses Modu", systemImage: "headphones")
                    }
                    if player.eightDEnabled {
                        Picker("Dönüş Hızı", selection: $player.eightDSpeed) {
                            ForEach(EightDSpeed.allCases) { speed in
                                Text(speed.rawValue).tag(speed)
                            }
                        }
                        .pickerStyle(.segmented)
                    }
                }

                Section(header: Text("Yankı / Reverb")) {
                    Toggle(isOn: $player.reverbEnabled) {
                        Label("Reverb Aktif", systemImage: "waveform")
                    }
                    Picker("Ortam", selection: $player.reverbStyle) {
                        ForEach(ReverbStyle.allCases) { style in
                            Text(style.name).tag(style)
                        }
                    }
                    .disabled(!player.reverbEnabled && !player.eightDEnabled)

                    SmoothLabeledSliderRow(
                        title: "Yoğunluk",
                        value: player.reverbWetDry,
                        range: 0...80,
                        snapStep: 1,
                        disabled: !player.reverbEnabled,
                        formatValue: { "%\(Int($0))" },
                        onLiveChange: { player.setLiveReverbWetDry($0) },
                        onCommit: { player.reverbWetDry = $0 }
                    )
                }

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

                Section(header: Text("Kulaklık Sol / Sağ Denge"),
                        footer: Text(player.eightDEnabled ? "8D açıkken denge otomatik döner." : "Kulaklığın bir tarafı daha az ses veriyorsa buradan dengeleyebilirsin.")) {
                    SmoothBalanceSliderRow(
                        value: player.stereoBalance,
                        disabled: player.eightDEnabled,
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
                    Button("Tüm Efektleri Sıfırla", role: .destructive) {
                        player.resetEffects()
                    }
                }
            }
            .navigationTitle("8D ve Ses Efektleri")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Bitti") { dismiss() } }
            }
        }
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
