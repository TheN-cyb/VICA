import SwiftUI

struct DownloadsView: View {
    @EnvironmentObject var downloads: DownloadManager
    @EnvironmentObject var library: LibraryStore
    @EnvironmentObject var player: AudioPlayer
    @EnvironmentObject var ui: UIState

    @State private var linkText = ""
    @State private var showBatchSheet = false
    @State private var batchText = ""

    var body: some View {
        NavigationView {
            List {
                Section(header: Text("Linkten Hızlı İndir"),
                        footer: Text("YouTube linki veya doğrudan .mp3 / .m4a / .wav / .flac dosya bağlantısı yapıştırabilirsin.")) {
                    HStack(spacing: 8) {
                        TextField("YouTube veya ses linki yapıştır…", text: $linkText)
                            .textInputAutocapitalization(.never)
                            .disableAutocorrection(true)
                        Button {
                            if let clip = UIPasteboard.general.string {
                                linkText = clip
                            }
                        } label: {
                            Image(systemName: "doc.on.clipboard")
                        }
                        .buttonStyle(.borderless)

                        Button("İndir") {
                            startLinkDownload()
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(linkText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }

                    Button {
                        batchText = UIPasteboard.general.string ?? ""
                        showBatchSheet = true
                    } label: {
                        Label("Birden Fazla Linki Toplu İndir", systemImage: "text.badge.plus")
                    }
                }

                Section(header: Text("İndirme Ayarları")) {
                    Picker("Ses Kalitesi", selection: $downloads.quality) {
                        ForEach(AudioDownloadQuality.allCases) { q in
                            Text(q.rawValue).tag(q)
                        }
                    }
                    HStack {
                        Label("Bağlantı", systemImage: downloads.isOnWiFi ? "wifi" : "antenna.radiowaves.left.and.right")
                        Spacer()
                        Text(downloads.isOnWiFi ? "Wi-Fi" : "Hücresel Veri")
                            .font(.subheadline)
                            .foregroundColor(downloads.isOnWiFi ? .green : .orange)
                    }
                }

                if downloads.items.isEmpty {
                    Section {
                        EmptyStateView(icon: "arrow.down.circle",
                                       title: "Aktif indirme yok",
                                       message: "YouTube sekmesinden video açıp \"İndir\"e basabilir, Oto İndir'i açabilir veya yukarıya link yapıştırabilirsin.")
                        Button { ui.selectedTab = .youtube } label: {
                            Label("YouTube'u Aç", systemImage: "play.rectangle.fill")
                        }
                    }
                } else {
                    Section(header: Text("İndirme Kuyruğu")) {
                        ForEach(downloads.items) { item in
                            downloadRow(item)
                        }
                        .onDelete { offsets in
                            for i in offsets where downloads.items.indices.contains(i) {
                                downloads.remove(downloads.items[i].id)
                            }
                        }
                    }
                }

                if !library.downloadedFromYouTube.isEmpty {
                    Section(header: Text("İndirilen Şarkılar (\(library.downloadedFromYouTube.count))")) {
                        ForEach(library.downloadedFromYouTube) { song in
                            Button { player.play(song: song, in: library.downloadedFromYouTube) } label: {
                                SongRow(song: song)
                            }
                            .buttonStyle(.plain)
                            .contextMenu { SongMenuItems(song: song) }
                            .songSwipeActions(song)
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("İndirilenler")
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    if downloads.items.contains(where: { !$0.state.isActive }) {
                        Button("Temizle") { downloads.clearFinished() }
                    }
                }
            }
            .sheet(isPresented: $showBatchSheet) {
                NavigationView {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Her satıra bir YouTube veya ses linki yapıştır:")
                            .font(.caption)
                            .foregroundColor(.secondary)
                            .padding(.horizontal)
                            .padding(.top, 8)
                        TextEditor(text: $batchText)
                            .textInputAutocapitalization(.never)
                            .disableAutocorrection(true)
                            .padding(.horizontal, 12)
                    }
                    .navigationTitle("Toplu İndirme")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("İptal") { showBatchSheet = false }
                        }
                        ToolbarItem(placement: .confirmationAction) {
                            Button("İndir") {
                                let count = downloads.enqueueFromText(batchText)
                                if count == 0 {
                                    library.showToast("Geçerli link bulunamadı")
                                }
                                showBatchSheet = false
                            }
                            .disabled(batchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        }
                    }
                }
                .themed()
            }
        }
        .navigationViewStyle(.stack)
    }

    @ViewBuilder
    private func downloadRow(_ item: DownloadItem) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                if let thumb = item.thumbnailURL {
                    AsyncImage(url: thumb) { phase in
                        if let image = phase.image {
                            image.resizable().aspectRatio(contentMode: .fill)
                        } else {
                            Color.secondary.opacity(0.2)
                        }
                    }
                    .frame(width: 56, height: 42)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                } else {
                    ZStack {
                        RoundedRectangle(cornerRadius: 6).fill(Color.accentColor.opacity(0.2))
                        Image(systemName: "waveform")
                            .foregroundColor(.accentColor)
                    }
                    .frame(width: 56, height: 42)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(item.title)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                    if !item.artist.isEmpty {
                        Text(item.artist)
                            .font(.caption)
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                    }
                    Text(statusText(item))
                        .font(.caption2)
                        .foregroundColor(statusColor(item.state))
                        .lineLimit(2)
                }

                Spacer(minLength: 4)

                switch item.state {
                case .waiting, .fetching, .downloading, .converting:
                    Button { downloads.cancel(item.id) } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.title3)
                            .foregroundColor(.secondary)
                    }
                    .buttonStyle(.plain)
                case .failed:
                    Button { downloads.retry(item) } label: {
                        Image(systemName: "arrow.clockwise.circle.fill")
                            .font(.title3)
                            .foregroundColor(.accentColor)
                    }
                    .buttonStyle(.plain)
                case .finished:
                    if let songID = item.songID, let song = library.song(id: songID) {
                        Button { player.play(song: song, in: library.downloadedFromYouTube) } label: {
                            Image(systemName: "play.circle.fill")
                                .font(.title2)
                                .foregroundColor(.accentColor)
                        }
                        .buttonStyle(.plain)
                    } else {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundColor(.green)
                    }
                }
            }

            if item.state == .downloading {
                ProgressView(value: item.progress)
                    .tint(.accentColor)
            } else if item.state == .fetching || item.state == .converting {
                ProgressView()
                    .progressViewStyle(.linear)
                    .tint(.accentColor)
            }
        }
        .padding(.vertical, 4)
    }

    private func statusText(_ item: DownloadItem) -> String {
        if item.state == .downloading {
            return "İndiriliyor • %\(Int(item.progress * 100))"
        }
        return item.state.label
    }

    private func statusColor(_ state: DownloadState) -> Color {
        switch state {
        case .finished: return .green
        case .failed: return .red
        default: return .secondary
        }
    }

    private func startLinkDownload() {
        let count = downloads.enqueueFromText(linkText)
        if count > 0 {
            linkText = ""
        } else {
            library.showToast("Geçerli bir YouTube veya ses linki gir")
        }
    }
}
