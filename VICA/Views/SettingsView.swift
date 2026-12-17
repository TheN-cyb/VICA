import SwiftUI

struct SettingsView: View {
    @EnvironmentObject var library: LibraryStore
    @EnvironmentObject var player: AudioPlayer
    @EnvironmentObject var downloads: DownloadManager

    @AppStorage("accentIndex") private var accentIndex = 0
    @AppStorage("appearance") private var appearance = 1
    @AppStorage("hapticsEnabled") private var hapticsEnabled = true
    @AppStorage("ytMusicDefault") private var ytMusicDefault = false
    @AppStorage("ytDataSaver") private var ytDataSaver = true

    @State private var showEQ = false
    @State private var showEffects = false
    @State private var showResetConfirm = false
    @State private var musicSize: Int64 = 0
    @State private var cacheSize: Int64 = 0

    var body: some View {
        NavigationView {
            Form {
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

                Section(header: Text("Kulaklık ve Ses")) {
                    HStack {
                        Label("Ses Çıkışı", systemImage: player.outputRouteIcon)
                        Spacer()
                        Text(player.outputRouteName)
                            .foregroundColor(player.isHeadphonesConnected ? .accentColor : .secondary)
                            .lineLimit(1)
                    }
                    Button { showEffects = true } label: {
                        HStack {
                            Label("8D Ses, Reverb ve Denge", systemImage: "headphones")
                            Spacer()
                            Text(player.eightDEnabled ? "8D Açık" : (player.reverbEnabled ? player.reverbStyle.name : "Kapalı"))
                                .foregroundColor(.secondary)
                        }
                    }
                    Button { showEQ = true } label: {
                        HStack {
                            Label("10 Bant Ekolayzer", systemImage: "slider.vertical.3")
                            Spacer()
                            Text(player.eqEnabled ? player.eqPreset : "Kapalı")
                                .foregroundColor(.secondary)
                        }
                    }
                    Toggle("Kulaklık çıkınca otomatik duraklat", isOn: $player.pauseOnHeadphoneDisconnect)
                    Toggle("Uyku zamanlayıcısında yumuşak kısma", isOn: $player.sleepFadeOut)
                    Toggle("Titreşim Geri Bildirimi", isOn: $hapticsEnabled)
                }

                Section(header: Text("İnternet ve Veri Tasarrufu"),
                        footer: Text("Veri Tasarrufu kalitesi ve YouTube otomatik oynatma engelleme, mobil veride çok daha az internet harcamanı sağlar.")) {
                    Picker("İndirme Ses Kalitesi", selection: $downloads.quality) {
                        ForEach(AudioDownloadQuality.allCases) { q in
                            Text(q.rawValue).tag(q)
                        }
                    }
                    Toggle("Sadece Wi-Fi'de indir", isOn: $downloads.wifiOnly)
                    Toggle("YouTube Veri Tasarrufu (Oto oynatma kapalı)", isOn: $ytDataSaver)
                }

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

                Section(header: Text("İstatistikler ve Depolama")) {
                    LabeledRow(label: "Toplam Şarkı", value: "\(library.songs.count)")
                    LabeledRow(label: "Toplam Dinleme", value: "\(library.totalPlayCount)")
                    if let top = library.topArtistName {
                        LabeledRow(label: "En Çok Dinlenen", value: top)
                    }
                    LabeledRow(label: "Toplam Süre", value: Formatters.longDuration(library.totalDuration))
                    LabeledRow(label: "Müzik Dosyaları", value: Formatters.bytes(musicSize))
                    LabeledRow(label: "Kapak ve Söz Önbelleği", value: Formatters.bytes(cacheSize))

                    Button {
                        library.scanDocuments(silent: false)
                        refreshSizes()
                    } label: {
                        Label("VICA Klasörünü Yeniden Tara", systemImage: "arrow.clockwise")
                    }

                    Button {
                        LyricsService.clearCache()
                        ArtworkCache.shared.clearMemory()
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

                Section(header: Text("Hakkında")) {
                    LabeledRow(label: "Uygulama", value: "VICA")
                    LabeledRow(label: "Sürüm", value: "1.1.0")
                    LabeledRow(label: "Uyumluluk", value: "iOS 15.0+ (15.8.8 Optimize)")
                }
            }
            .navigationTitle("Ayarlar")
            .onAppear { refreshSizes() }
            .sheet(isPresented: $showEQ) {
                EqualizerView().environmentObject(player).themed()
            }
            .sheet(isPresented: $showEffects) {
                SoundEffectsSheet().environmentObject(player).themed()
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

    private func refreshSizes() {
        Task.detached(priority: .utility) {
            let m = FileLocations.directorySize(FileLocations.documents)
            let c = FileLocations.directorySize(FileLocations.artwork) + FileLocations.directorySize(FileLocations.lyrics)
            await MainActor.run {
                musicSize = m
                cacheSize = c
            }
        }
    }
}
