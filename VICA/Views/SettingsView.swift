import SwiftUI

struct SettingsView: View {
    @EnvironmentObject var library: LibraryStore
    @EnvironmentObject var player: AudioPlayer
    @EnvironmentObject var downloads: DownloadManager
    @EnvironmentObject var ui: UIState

    @AppStorage("accentIndex") private var accentIndex = 0
    @AppStorage("appearance") private var appearance = 1
    @AppStorage("hapticsEnabled") private var hapticsEnabled = true
    @AppStorage("ytMusicDefault") private var ytMusicDefault = false
    @AppStorage("ytDataSaver") private var ytDataSaver = true

    @State private var showEQ = false
    @State private var showEffects = false
    @State private var showRecap = false
    @State private var showResetConfirm = false
    @State private var musicSize: Int64 = 0
    @State private var cacheSize: Int64 = 0

    var body: some View {
        NavigationView {
            Form {
                // MARK: - Görünüm
                Section(header: Text("Görünüm")) {
                    Picker("Tema", selection: $appearance) {
                        Text("Sistem").tag(0)
                        Text("Koyu").tag(1)
                        Text("Açık").tag(2)
                    }
                    .pickerStyle(.segmented)

                    VStack(alignment: .leading, spacing: 10) {
                        Text("Vurgu Rengi")
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 12) {
                                ForEach(0..<AppTheme.colors.count, id: \.self) { i in
                                    Button {
                                        accentIndex = i
                                        Haptics.light()
                                    } label: {
                                        ZStack {
                                            Circle()
                                                .fill(AppTheme.colors[i].color)
                                                .frame(width: 34, height: 34)
                                            if accentIndex == i {
                                                Image(systemName: "checkmark")
                                                    .font(.caption.bold())
                                                    .foregroundColor(.white)
                                            }
                                        }
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(.vertical, 2)
                        }
                    }
                }

                // MARK: - Oynatma (Spotify Düzeni)
                Section(
                    header: Text("Oynatma"),
                    footer: Text(playbackSectionFooter)
                ) {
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

                    Toggle("Aralıksız Çalma (Gapless)", isOn: $player.gaplessPlaybackEnabled)
                    Toggle("Otomatik Çalma (Autoplay)", isOn: $player.autoplayEnabled)
                    Toggle("Yumuşak Başlat / Duraklat (Anti-Pop)", isOn: $player.smoothTransitionsEnabled)
                    Toggle("Mono Ses (Sol + Sağ Birleştir)", isOn: $player.monoAudioEnabled)

                    if player.monoAudioEnabled && (player.eightDEnabled || abs(player.stereoBalance) > 0.01) {
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundColor(.orange)
                                .font(.footnote)
                            Text("Mono Ses açıkken 8D dönüş ve Sol/Sağ kulaklık dengesi otomatik olarak askıya alınır.")
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                        .padding(.vertical, 2)
                    }

                    Toggle("Kulaklık çıkınca otomatik duraklat", isOn: $player.pauseOnHeadphoneDisconnect)
                    Toggle("Uyku zamanlayıcısında yumuşak kısma", isOn: $player.sleepFadeOut)
                    Toggle("Titreşim Geri Bildirimi", isOn: $hapticsEnabled)
                }

                // MARK: - Ses Kalitesi, Sinema ve Normalleştirme
                Section(
                    header: Text("Ses Kalitesi, Sinema ve Normalleştirme"),
                    footer: Text(normalizationSectionFooter)
                ) {
                    HStack {
                        Label("Aktif Çıkış", systemImage: player.outputRouteIcon)
                        Spacer()
                        Text(player.outputRouteName)
                            .foregroundColor(player.isHeadphonesConnected ? .accentColor : .secondary)
                            .lineLimit(1)
                    }

                    Picker(
                        "Dinleme Modu",
                        selection: Binding(
                            get: { player.activeListeningProfile },
                            set: { player.applyListeningProfile($0) }
                        )
                    ) {
                        ForEach(ListeningProfile.allCases) { mode in
                            Label(mode.rawValue, systemImage: mode.icon).tag(mode)
                        }
                    }

                    Picker("Çıkış Profili", selection: $player.outputProfile) {
                        ForEach(AudioOutputProfile.allCases) { profile in
                            Text(profile.rawValue).tag(profile)
                        }
                    }

                    if player.outputProfile != player.recommendedOutputProfile {
                        Button {
                            player.applyRecommendedOutputProfile()
                        } label: {
                            Label("Bağlı Cihaz İçin Önerileni Seç (\(player.recommendedOutputProfile.shortLabel))",
                                  systemImage: "sparkles")
                                .font(.footnote)
                        }
                    }

                    Toggle("Ses Düzeyi Normalleştirme", isOn: $player.normalizationEnabled)

                    if player.normalizationEnabled {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text("Ses Seviyesi")
                                Spacer()
                                if player.currentSong != nil && !player.isPlayingExternalVideo {
                                    Text(String(format: "Aktif denge: %+.1f dB", player.currentTrackGainDb))
                                        .font(.caption2.monospacedDigit())
                                        .foregroundColor(.secondary)
                                }
                            }
                            Picker("Ses Seviyesi", selection: $player.normalizationLevel) {
                                ForEach(NormalizationLevel.allCases) { level in
                                    Text(level.rawValue).tag(level)
                                }
                            }
                            .pickerStyle(.segmented)
                        }
                        .padding(.vertical, 2)
                    }

                    SmoothLabeledSliderRow(
                        title: "Alt-Bas Güçlendirme",
                        value: player.bassBoost,
                        range: 0...100,
                        snapStep: 1,
                        accentValue: player.bassBoost > 0,
                        formatValue: { "%\(Int($0))" },
                        onLiveChange: { player.setLiveBassBoost($0) },
                        onCommit: { player.bassBoost = $0 }
                    )

                    SmoothLabeledSliderRow(
                        title: "Netlik ve Tiz Parlaklığı",
                        value: player.clarityBoost,
                        range: 0...100,
                        snapStep: 1,
                        accentValue: player.clarityBoost > 0,
                        formatValue: { "%\(Int($0))" },
                        onLiveChange: { player.setLiveClarityBoost($0) },
                        onCommit: { player.clarityBoost = $0 }
                    )

                    Button { showEQ = true } label: {
                        HStack {
                            Label("10 Bant Ekolayzer", systemImage: "slider.vertical.3")
                            Spacer()
                            Text(eqSummaryText)
                                .foregroundColor(.secondary)
                                .lineLimit(1)
                        }
                    }

                    Button { showEffects = true } label: {
                        HStack {
                            Label("Sinema, 8D Binaural ve Reverb Stüdyosu", systemImage: "film.fill")
                            Spacer()
                            Text(spatialSummaryText)
                                .foregroundColor(.secondary)
                                .lineLimit(1)
                        }
                    }

                    Button { ui.requestVideoPicker() } label: {
                        Label("Film / Video Aç (Sinema Modu)", systemImage: "play.tv.fill")
                    }
                }

                // MARK: - İndirme Kalitesi ve Veri Tasarrufu
                Section(
                    header: Text("İndirme Kalitesi ve Veri Tasarrufu"),
                    footer: Text("Veri Tasarrufu kalitesi ve YouTube otomatik oynatma engelleme, mobil veride çok daha az internet harcamanı sağlar.")
                ) {
                    Picker("İndirme Ses Kalitesi", selection: $downloads.quality) {
                        ForEach(AudioDownloadQuality.allCases) { q in
                            Text(q.rawValue).tag(q)
                        }
                    }
                    Toggle("Sadece Wi-Fi'de indir", isOn: $downloads.wifiOnly)
                    Toggle("YouTube Veri Tasarrufu (Oto oynatma kapalı)", isOn: $ytDataSaver)
                }

                // MARK: - YouTube ve Otomasyon
                Section(header: Text("YouTube ve Otomasyon")) {
                    Toggle("Varsayılan olarak YouTube Music aç", isOn: $ytMusicDefault)
                    Toggle("Video açınca otomatik indir (Oto İndir)", isOn: $downloads.autoDownloadFromBrowser)
                    Picker("İndirilenleri otomatik ekle", selection: $downloads.autoPlaylistID) {
                        Text("Kapalı").tag(UUID?.none)
                        ForEach(library.playlists) { p in
                            Text(p.name).tag(Optional(p.id))
                        }
                    }
                    if library.playlists.isEmpty {
                        Button {
                            let created = library.ensurePlaylist(named: "YouTube Müziklerim")
                            downloads.autoPlaylistID = created.id
                            library.showToast("\"YouTube Müziklerim\" oluşturuldu")
                        } label: {
                            Label("\"YouTube Müziklerim\" Listesi Oluştur", systemImage: "plus.circle")
                        }
                    }
                }

                // MARK: - İstatistikler ve Depolama
                Section(header: Text("Ses Özeti, İstatistikler ve Depolama")) {
                    Button {
                        showRecap = true
                    } label: {
                        HStack {
                            Label("Aylık & Yıllık Ses Özeti (VICA Wrapped)", systemImage: "chart.bar.fill")
                                .font(.body.weight(.semibold))
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.semibold))
                                .foregroundColor(.secondary)
                        }
                    }

                    LabeledRow(label: "Toplam Şarkı", value: "\(library.songs.count)")
                    LabeledRow(label: "Toplam Dinleme", value: "\(library.totalPlayCount)")
                    if let top = library.topArtistName {
                        LabeledRow(label: "En Çok Dinlenen", value: top)
                    }
                    LabeledRow(label: "Toplam Süre", value: Formatters.longDuration(library.totalDuration))
                    LabeledRow(label: "Müzik Dosyaları", value: Formatters.bytes(musicSize))
                    LabeledRow(label: "Kapak, Söz ve RMS Önbelleği", value: Formatters.bytes(cacheSize))

                    Button {
                        library.scanDocuments(silent: false)
                        refreshSizes()
                    } label: {
                        Label("VICA Klasörünü Yeniden Tara", systemImage: "arrow.clockwise")
                    }

                    Button {
                        LyricsService.clearCache()
                        ArtworkCache.shared.clearMemory()
                        LoudnessAnalyzer.shared.clearCache()
                        FileLocations.cleanTempDirectory()
                        refreshSizes()
                        library.showToast("Önbellek temizlendi")
                    } label: {
                        Label("Önbelleği ve Geçici Dosyaları Temizle", systemImage: "trash")
                    }

                    Button(role: .destructive) {
                        showResetConfirm = true
                    } label: {
                        Label("Dinleme İstatistiklerini Sıfırla", systemImage: "chart.bar.xaxis")
                    }
                }

                // MARK: - Hakkında
                Section(header: Text("Hakkında")) {
                    LabeledRow(label: "Uygulama", value: "VICA")
                    LabeledRow(label: "Sürüm", value: "1.3.0")
                    LabeledRow(label: "Ses Motoru", value: "Sinema DSP + HRTFHQ 8D + Dual-Deck")
                    LabeledRow(label: "Uyumluluk", value: "iOS 15.0+ (15.8.8 Optimize)")
                }
            }
            .navigationTitle("Ayarlar")
            .onAppear { refreshSizes() }
            .sheet(isPresented: $showEQ) {
                EqualizerView().environmentObject(player).themed()
            }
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
            .confirmationDialog("Dinleme sayıları ve son çalınanlar sıfırlansın mı?",
                                isPresented: $showResetConfirm, titleVisibility: .visible) {
                Button("Sıfırla", role: .destructive) {
                    library.resetPlayCounts()
                    library.showToast("İstatistikler sıfırlandı")
                }
                Button("İptal", role: .cancel) {}
            }
        }
        .navigationViewStyle(.stack)
    }

    private var playbackSectionFooter: String {
        if player.crossfadeSeconds >= 1 {
            return "Crossfade şarkılar arasında \(Int(player.crossfadeSeconds)) saniyelik eş-güçlü kosinüs geçişi yapar. A-B döngüsü aktifken devreye girmez."
        }
        return player.gaplessPlaybackEnabled
            ? "Aralıksız Çalma açık: sıradaki parça bitişten önce ikinci deck'e hazırlanır ve sıfır boşlukla başlar."
            : "Çalma sırası bittiğinde Otomatik Çalma benzer şarkılarla devam eder."
    }

    private var normalizationSectionFooter: String {
        if player.normalizationEnabled {
            return "\(player.normalizationLevel.subtitle)."
        }
        return "Normalleştirme tüm şarkıları aynı ses yüksekliğinde dengeler ve PeakLimiter ile patlamaları önler."
    }

    private var eqSummaryText: String {
        if player.eqEnabled {
            return player.eqPreset
        }
        if !player.customEQPresets.isEmpty {
            return "Kapalı (\(player.customEQPresets.count) özel)"
        }
        return "Kapalı"
    }

    private var spatialSummaryText: String {
        if player.cinemaModeEnabled {
            return player.nightCinemaEnabled ? "Gece Sineması" : "Sinema %\(Int(player.cinemaDepth))"
        }
        if player.isEightDEffectivelyActive {
            return "8D • \(player.eightDDistance.shortLabel) %\(Int(player.eightDDepth))"
        }
        if player.monoAudioEnabled {
            return "Mono Aktif"
        }
        if player.reverbEnabled {
            return player.reverbStyle.name
        }
        return "Kapalı"
    }

    private func refreshSizes() {
        Task.detached(priority: .utility) {
            let m = FileLocations.directorySize(FileLocations.documents)
            let loudnessFile = FileLocations.appSupport.appendingPathComponent("loudness_cache.json")
            let loudnessBytes = ((try? FileManager.default.attributesOfItem(atPath: loudnessFile.path))?[.size] as? NSNumber)?.int64Value ?? 0
            let c = FileLocations.directorySize(FileLocations.artwork)
                + FileLocations.directorySize(FileLocations.lyrics)
                + loudnessBytes
            await MainActor.run {
                musicSize = m
                cacheSize = c
            }
        }
    }
}
