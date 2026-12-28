import SwiftUI
import AVKit
import MediaPlayer

// MARK: - Isolated Progress Scrubber (Prevents 4 Hz Clock Ticks from Re-rendering PlayerView!)

private struct PlayerProgressScrubberView: View {
    let duration: Double
    let rate: Float
    let loopA: Double?
    let loopB: Double?
    let onSeek: (Double) -> Void

    @ObservedObject private var clock = AudioPlayer.shared.clock
    @State private var isSeeking = false
    @State private var seekValue: Double = 0

    var body: some View {
        let safeDur = max(duration, 1)
        let displayTime = min(max(0, isSeeking ? seekValue : clock.time), safeDur)

        VStack(spacing: 3) {
            Slider(
                value: Binding(
                    get: { displayTime },
                    set: { newVal in
                        seekValue = newVal
                        isSeeking = true
                    }
                ),
                in: 0...safeDur,
                onEditingChanged: { editing in
                    if !editing {
                        onSeek(seekValue)
                        isSeeking = false
                    }
                }
            )
            .tint(.white)

            HStack {
                Text(Formatters.time(displayTime))
                Spacer()
                if let a = loopA {
                    Text(loopB.map { "A-B \(Formatters.time(a))–\(Formatters.time($0))" } ?? "A: \(Formatters.time(a))")
                        .foregroundColor(.accentColor)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 1.5)
                        .background(Capsule().fill(Color.white.opacity(0.14)))
                } else if rate != 1.0 {
                    Text(String(format: "%.2gx", rate))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 1.5)
                        .background(Capsule().fill(Color.white.opacity(0.16)))
                }
                Spacer()
                Text("-\(Formatters.time(max(0, safeDur - displayTime)))")
            }
            .font(.caption2.monospacedDigit().weight(.medium))
            .foregroundColor(.white.opacity(0.68))
        }
    }
}

// MARK: - Full-Screen Editorial PlayerView (Zero Lag, Always-Visible Bottom Studio Dock)

struct PlayerView: View {
    @EnvironmentObject var player: AudioPlayer
    @EnvironmentObject var library: LibraryStore
    @EnvironmentObject var ui: UIState
    @Environment(\.dismiss) private var dismiss

    @State private var showQueue = false
    @State private var showEQ = false
    @State private var showLyrics = false
    @State private var showSleep = false
    @State private var showEffects = false
    @State private var showRecap = false
    @State private var showHeartBurst = false
    @State private var dragDismissOffset: CGFloat = 0
    @State private var bgColor = Color(red: 0.14, green: 0.08, blue: 0.24)

    var body: some View {
        GeometryReader { geo in
            let h = geo.size.height
            let veryCompact = h < 630      // iPhone SE 1st gen (568pt)
            let compact = h < 730          // iPhone 6s/7/8/SE2/SE3 (667pt)
            let artSize = min(
                geo.size.width - (compact ? 72 : 48),
                veryCompact ? h * 0.26 : (compact ? h * 0.31 : min(325, h * 0.36))
            )

            ZStack {
                // Editorial multi-stop ambient canvas (GPU-light, zero real-time blur lag)
                LinearGradient(
                    stops: [
                        .init(color: bgColor.opacity(0.92), location: 0.0),
                        .init(color: bgColor.opacity(0.42), location: 0.46),
                        .init(color: Color(red: 0.05, green: 0.05, blue: 0.07), location: 1.0)
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottom
                )
                .ignoresSafeArea()

                if let song = player.currentSong {
                    VStack(spacing: veryCompact ? 6 : (compact ? 9 : 13)) {
                        // 1. Grab Handle + Header Bar (Swipe down here to close)
                        VStack(spacing: 4) {
                            Capsule()
                                .fill(Color.white.opacity(0.28))
                                .frame(width: 38, height: 4.5)
                                .padding(.top, 6)

                            HStack {
                                Button {
                                    dismiss()
                                } label: {
                                    Image(systemName: "chevron.down")
                                        .font(.body.weight(.bold))
                                        .foregroundColor(.white.opacity(0.9))
                                        .frame(width: 42, height: 38)
                                        .background(Circle().fill(Color.white.opacity(0.10)))
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)

                                Spacer()

                                VStack(spacing: 2) {
                                    HStack(spacing: 5) {
                                        Image(systemName: player.outputRouteIcon)
                                            .font(.caption2)
                                        Text(player.outputRouteName)
                                            .font(.caption2.weight(.semibold))
                                            .lineLimit(1)
                                    }
                                    .foregroundColor(player.isHeadphonesConnected ? .accentColor : .white.opacity(0.78))
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 3)
                                    .background(Capsule().fill(Color.white.opacity(0.10)))

                                    Text(song.album)
                                        .font(.caption2.weight(.medium))
                                        .foregroundColor(.white.opacity(0.68))
                                        .lineLimit(1)
                                }

                                Spacer()

                                Menu {
                                    Button {
                                        player.startSongRadio(seed: song)
                                    } label: {
                                        Label("Şarkı Radyosu Başlat", systemImage: "dot.radiowaves.left.and.right")
                                    }
                                    Button {
                                        ui.requestVideoPicker()
                                    } label: {
                                        Label("Film / Video Aç (Sinema Modu)", systemImage: "film.fill")
                                    }
                                    Button {
                                        showRecap = true
                                    } label: {
                                        Label("Aylık & Yıllık Ses Özeti", systemImage: "chart.bar.fill")
                                    }
                                    Divider()
                                    SongMenuItems(song: song)
                                } label: {
                                    Image(systemName: "ellipsis")
                                        .font(.body.weight(.bold))
                                        .foregroundColor(.white.opacity(0.9))
                                        .frame(width: 42, height: 38)
                                        .background(Circle().fill(Color.white.opacity(0.10)))
                                        .contentShape(Rectangle())
                                }
                            }
                        }
                        .contentShape(Rectangle())
                        .gesture(
                            DragGesture(minimumDistance: 18)
                                .onChanged { val in
                                    if val.translation.height > 0 {
                                        dragDismissOffset = val.translation.height * 0.45
                                    }
                                }
                                .onEnded { val in
                                    if val.translation.height > 75 {
                                        dismiss()
                                    } else {
                                        withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                                            dragDismissOffset = 0
                                        }
                                    }
                                }
                        )

                        Spacer(minLength: 0)

                        // 2. Interactive Album Artwork (Swipe Left/Right = Next/Prev, Double-Tap = Like!)
                        ZStack {
                            ArtworkView(fileName: song.artworkFile, size: max(136, artSize), cornerRadius: 20, seed: song.title)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                                        .stroke(Color.white.opacity(0.14), lineWidth: 1)
                                )
                                .scaleEffect(player.isPlaying ? 1.0 : 0.93)
                                .shadow(color: .black.opacity(0.52), radius: 22, y: 12)
                                .animation(.spring(response: 0.42, dampingFraction: 0.76), value: player.isPlaying)

                            if showHeartBurst {
                                Image(systemName: "heart.fill")
                                    .font(.system(size: 64))
                                    .foregroundColor(.accentColor)
                                    .shadow(color: .black.opacity(0.45), radius: 10)
                                    .transition(.scale.combined(with: .opacity))
                            }
                        }
                        .onTapGesture(count: 2) {
                            if !song.isFavorite {
                                library.toggleFavorite(song.id)
                            }
                            Haptics.success()
                            withAnimation(.spring(response: 0.28, dampingFraction: 0.65)) {
                                showHeartBurst = true
                            }
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.65) {
                                withAnimation(.easeOut(duration: 0.22)) {
                                    showHeartBurst = false
                                }
                            }
                        }
                        .gesture(
                            DragGesture(minimumDistance: 36)
                                .onEnded { value in
                                    if abs(value.translation.width) > abs(value.translation.height) {
                                        if value.translation.width < -48 {
                                            Haptics.light()
                                            player.next()
                                        } else if value.translation.width > 48 {
                                            Haptics.light()
                                            player.previous()
                                        }
                                    } else if value.translation.height > 90 {
                                        dismiss()
                                    }
                                }
                        )

                        Spacer(minLength: 0)

                        // 3. One-Tap Listening Mode Strip
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 7) {
                                ForEach(ListeningProfile.allCases) { profile in
                                    let isSelected = player.activeListeningProfile == profile
                                    Button {
                                        player.applyListeningProfile(profile)
                                    } label: {
                                        HStack(spacing: 5) {
                                            Image(systemName: profile.icon)
                                                .font(.caption2.weight(.bold))
                                            Text(profile.shortLabel)
                                                .font(.caption2.weight(.bold))
                                        }
                                        .foregroundColor(.white)
                                        .padding(.horizontal, 11)
                                        .padding(.vertical, 6)
                                        .background(
                                            Capsule().fill(
                                                isSelected
                                                    ? Color.accentColor
                                                    : Color.white.opacity(0.11)
                                            )
                                        )
                                        .overlay(
                                            Capsule().stroke(Color.white.opacity(isSelected ? 0.28 : 0.08), lineWidth: 0.8)
                                        )
                                    }
                                    .buttonStyle(.plain)
                                }

                                Button {
                                    ui.requestVideoPicker()
                                } label: {
                                    HStack(spacing: 4) {
                                        Image(systemName: "film.fill")
                                            .font(.caption2.weight(.bold))
                                        Text("Film Aç")
                                            .font(.caption2.weight(.bold))
                                    }
                                    .foregroundColor(.white)
                                    .padding(.horizontal, 11)
                                    .padding(.vertical, 6)
                                    .background(Capsule().fill(Color.orange.opacity(0.85)))
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(.horizontal, 2)
                        }

                        // 4. Song Title, Artist, Radio & Favorite
                        HStack(alignment: .center, spacing: 10) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(song.title)
                                    .font(compact ? .headline : .title3.bold())
                                    .foregroundColor(.white)
                                    .lineLimit(1)
                                HStack(spacing: 6) {
                                    Text(song.artist)
                                        .font(.subheadline.weight(.medium))
                                        .foregroundColor(.white.opacity(0.72))
                                        .lineLimit(1)
                                    if player.crossfadeSeconds >= 1 {
                                        Text("• \(Int(player.crossfadeSeconds))sn Geçiş")
                                            .font(.caption2.weight(.semibold))
                                            .foregroundColor(.accentColor)
                                    }
                                }
                            }
                            Spacer()

                            Button {
                                player.startSongRadio(seed: song)
                            } label: {
                                Image(systemName: "dot.radiowaves.left.and.right")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundColor(.white.opacity(0.82))
                                    .frame(width: 36, height: 36)
                                    .background(Circle().fill(Color.white.opacity(0.10)))
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)

                            Button {
                                library.toggleFavorite(song.id)
                            } label: {
                                Image(systemName: song.isFavorite ? "heart.fill" : "heart")
                                    .font(.title3.weight(.semibold))
                                    .foregroundColor(song.isFavorite ? .accentColor : .white.opacity(0.85))
                                    .frame(width: 38, height: 36)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }

                        // 5. Isolated 60 FPS Scrub Bar
                        PlayerProgressScrubberView(
                            duration: player.duration,
                            rate: player.rate,
                            loopA: player.loopA,
                            loopB: player.loopB,
                            onSeek: { player.seek(to: $0) }
                        )

                        // 6. Primary Transport Row
                        HStack(spacing: 0) {
                            Button { player.toggleShuffle() } label: {
                                Image(systemName: "shuffle")
                                    .font(.body.weight(.semibold))
                                    .foregroundColor(player.shuffleEnabled ? .accentColor : .white.opacity(0.65))
                                    .frame(width: 44, height: 44)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)

                            Spacer()

                            Button { player.previous() } label: {
                                Image(systemName: "backward.fill")
                                    .font(compact ? .title2 : .title)
                                    .foregroundColor(.white)
                                    .frame(width: 52, height: 48)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)

                            Spacer()

                            Button { player.togglePlayPause() } label: {
                                Image(systemName: player.isPlaying ? "pause.circle.fill" : "play.circle.fill")
                                    .font(.system(size: veryCompact ? 52 : (compact ? 58 : 66)))
                                    .foregroundColor(.white)
                                    .shadow(color: Color.accentColor.opacity(0.28), radius: 12, y: 4)
                            }
                            .buttonStyle(.plain)

                            Spacer()

                            Button { player.next() } label: {
                                Image(systemName: "forward.fill")
                                    .font(compact ? .title2 : .title)
                                    .foregroundColor(.white)
                                    .frame(width: 52, height: 48)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)

                            Spacer()

                            Button { player.cycleRepeat() } label: {
                                Image(systemName: player.repeatMode.icon)
                                    .font(.body.weight(.semibold))
                                    .foregroundColor(player.repeatMode == .off ? .white.opacity(0.65) : .accentColor)
                                    .frame(width: 44, height: 44)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }

                        // 7. Up Next Peek Pill (On standard/large screens) + Hardware Volume
                        if !veryCompact, let nextSong = player.nextSongPreview, nextSong.id != song.id {
                            Button {
                                showQueue = true
                            } label: {
                                HStack(spacing: 8) {
                                    Text("SIRADA")
                                        .font(.system(size: 9, weight: .heavy))
                                        .foregroundColor(.accentColor)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(Capsule().fill(Color.accentColor.opacity(0.18)))
                                    Text("\(nextSong.title) • \(nextSong.artist)")
                                        .font(.caption2.weight(.medium))
                                        .foregroundColor(.white.opacity(0.82))
                                        .lineLimit(1)
                                    Spacer()
                                    Image(systemName: "chevron.up")
                                        .font(.caption2.weight(.bold))
                                        .foregroundColor(.white.opacity(0.5))
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 7)
                                .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Color.white.opacity(0.08)))
                            }
                            .buttonStyle(.plain)
                        }

                        if !veryCompact {
                            HStack(spacing: 10) {
                                Image(systemName: "speaker.fill")
                                    .font(.caption2)
                                    .foregroundColor(.white.opacity(0.5))
                                VolumeSlider()
                                    .frame(height: 20)
                                AirPlayButton()
                                    .frame(width: 28, height: 24)
                            }
                        }

                        // 8. PINNED ALWAYS-VISIBLE BOTTOM STUDIO DOCK (Sözler, EQ, 8D/Sinema, Uyku, Sıra)
                        HStack(spacing: 6) {
                            StudioDockButton(
                                title: "Sözler",
                                icon: "quote.bubble.fill",
                                active: false
                            ) {
                                Haptics.light()
                                showLyrics = true
                            }

                            StudioDockButton(
                                title: "EQ",
                                icon: "slider.vertical.3",
                                active: player.eqEnabled || player.bassBoost > 0.5 || player.clarityBoost > 0.5 || player.outputProfile != .flat
                            ) {
                                Haptics.light()
                                showEQ = true
                            }

                            StudioDockButton(
                                title: player.cinemaModeEnabled ? "Sinema" : "8D & Ses",
                                icon: player.cinemaModeEnabled ? "film.fill" : "headphones",
                                active: player.hasActiveEffects
                            ) {
                                Haptics.light()
                                showEffects = true
                            }

                            StudioDockButton(
                                title: "Uyku",
                                icon: "moon.zzz.fill",
                                active: player.sleepTimerEnd != nil || player.sleepAtEndOfTrack
                            ) {
                                Haptics.light()
                                showSleep = true
                            }

                            StudioDockButton(
                                title: "Sıra",
                                icon: "list.bullet",
                                active: !player.upNext.isEmpty
                            ) {
                                Haptics.light()
                                showQueue = true
                            }
                        }
                        .padding(6)
                        .background(
                            RoundedRectangle(cornerRadius: 18, style: .continuous)
                                .fill(Color.white.opacity(0.09))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                                        .stroke(Color.white.opacity(0.12), lineWidth: 1)
                                )
                        )
                        .padding(.bottom, compact ? 4 : 8)
                    }
                    .padding(.horizontal, 20)
                    .offset(y: dragDismissOffset)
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
        .sheet(isPresented: $showRecap) {
            RecapView()
                .environmentObject(library)
                .environmentObject(player)
                .themed()
        }
    }

    private func updateColor(for song: Song) {
        if let image = ArtworkCache.shared.image(for: song.artworkFile),
           let avg = image.averageColor {
            withAnimation(.easeInOut(duration: 0.4)) {
                bgColor = Color(avg)
            }
        } else {
            withAnimation(.easeInOut(duration: 0.4)) {
                bgColor = Color(red: 0.16, green: 0.08, blue: 0.28)
            }
        }
    }
}

/// High-contrast, large-touch-target dock button that never gets intercepted by scroll/sheet gestures.
private struct StudioDockButton: View {
    let title: String
    let icon: String
    let active: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Image(systemName: icon)
                    .font(.system(size: 15, weight: .semibold))
                Text(title)
                    .font(.system(size: 10, weight: .semibold))
                    .lineLimit(1)
            }
            .foregroundColor(active ? .white : .white.opacity(0.78))
            .frame(maxWidth: .infinity)
            .frame(height: 44)
            .background(
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .fill(active ? Color.accentColor.opacity(0.88) : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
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
                            Button {
                                player.startSongRadio(seed: current)
                            } label: {
                                Label("Radyo", systemImage: "dot.radiowaves.left.and.right")
                                    .font(.caption.weight(.semibold))
                            }
                            .buttonStyle(.bordered)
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

                Section(
                    header: Text("Sinema / Film Modu (Sahneye Duyarlı DSP)"),
                    footer: Text("Diyalog anlarında yankıyı otomatik kısarak konuşmaları netleştirir; aksiyon ve müzik yükselişlerinde koyu sinema salonu derinliğini ve LFE alt-bası dinamik açar.")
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
            return "Sinema Modu açıkken koyu salon yankısı sahneye göre otomatik yönetilir."
        }
        if player.isEightDEffectivelyActive && !player.reverbEnabled {
            return "8D açıkken sıcak filtrelenmiş sabit geniş salon yankısı (\(player.eightDDistance.shortLabel)) sahneyi tiz parazit olmadan sarar."
        }
        return "Şarkıya sıcak akustik salon derinliği ekler."
    }

    private var eightDFooterText: String {
        if player.eightDEnabled {
            let prefix = player.isHeadphonesConnected
                ? "HRTFHQ 3D + Alt-Bas Çapası (<88 Hz merkezde) + sıcak salon derinliği aktif."
                : "En gerçekçi binaural derinlik için kulaklık takmanı öneririz."
            return "\(prefix) \(player.eightDOrbit.subtitle)."
        }
        return player.isHeadphonesConnected
            ? "Kulaklık bağlı — kafa arkası filtreleme, merkez alt-bas çapası ve sıcak salon derinliğiyle gerçek 3D sahne oluşturur."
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
