import SwiftUI
import UniformTypeIdentifiers

enum LibraryCategory: String, CaseIterable, Identifiable {
    case songs = "Şarkılar"
    case albums = "Albümler"
    case artists = "Sanatçılar"
    case playlists = "Çalma Listeleri"
    case folders = "Klasörler"
    case favorites = "Favoriler"
    case recentlyAdded = "Son Eklenenler"
    case recentlyPlayed = "Son Çalınanlar"
    case mostPlayed = "En Çok Çalınanlar"
    case youtube = "İndirilenler"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .songs: return "music.note"
        case .albums: return "square.stack.fill"
        case .artists: return "music.mic"
        case .playlists: return "music.note.list"
        case .folders: return "folder.fill"
        case .favorites: return "heart.fill"
        case .recentlyAdded: return "clock.badge.checkmark"
        case .recentlyPlayed: return "clock.arrow.circlepath"
        case .mostPlayed: return "flame.fill"
        case .youtube: return "arrow.down.circle.fill"
        }
    }

    var color: Color {
        switch self {
        case .songs: return .pink
        case .albums: return .purple
        case .artists: return .blue
        case .playlists: return .orange
        case .folders: return .indigo
        case .favorites: return .red
        case .recentlyAdded: return .green
        case .recentlyPlayed: return .teal
        case .mostPlayed: return .yellow
        case .youtube: return .red
        }
    }
}

/// Single-pass O(N) counter so scrolling `LibraryView` never repeatedly sorts/filters arrays.
private struct FastLibraryCounts {
    let songs: Int
    let albums: Int
    let artists: Int
    let playlists: Int
    let folders: Int
    let favorites: Int
    let downloads: Int

    init(songsList: [Song], playlistsCount: Int) {
        songs = songsList.count
        playlists = playlistsCount
        var albumSet = Set<String>()
        var artistSet = Set<String>()
        var folderSet = Set<String>()
        var favs = 0
        var dl = 0
        for s in songsList {
            albumSet.insert(s.album)
            artistSet.insert(s.artist)
            folderSet.insert(s.folderName)
            if s.isFavorite { favs += 1 }
            if s.source == .youtube || s.source == .directURL { dl += 1 }
        }
        albums = albumSet.count
        artists = artistSet.count
        folders = folderSet.count
        favorites = favs
        downloads = dl
    }

    func label(for category: LibraryCategory) -> String {
        switch category {
        case .songs: return "\(songs)"
        case .albums: return "\(albums)"
        case .artists: return "\(artists)"
        case .playlists: return "\(playlists)"
        case .folders: return "\(folders)"
        case .favorites: return "\(favorites)"
        case .youtube: return "\(downloads)"
        default: return ""
        }
    }
}

struct LibraryView: View {
    @EnvironmentObject var library: LibraryStore
    @EnvironmentObject var player: AudioPlayer
    @EnvironmentObject var ui: UIState

    @State private var showImporter = false
    @State private var showHelp = false
    @State private var showRecap = false

    private var importTypes: [UTType] {
        var types: [UTType] = [.audio, .mp3, .mpeg4Audio, .wav, .aiff, .folder]
        if let flac = UTType(filenameExtension: "flac") {
            types.append(flac)
        }
        return types
    }

    private var timeGreeting: String {
        let h = Calendar.current.component(.hour, from: Date())
        switch h {
        case 5..<12: return "Günaydın"
        case 12..<18: return "İyi günler"
        case 18..<23: return "İyi akşamlar"
        default: return "İyi geceler"
        }
    }

    private let bentoColumns = [
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10)
    ]

    var body: some View {
        let counts = FastLibraryCounts(songsList: library.songs, playlistsCount: library.playlists.count)

        NavigationView {
            List {
                // 1. Editorial Bento Quick-Action Grid (Spotify-inspired, clean & authentic)
                Section {
                    LazyVGrid(columns: bentoColumns, spacing: 10) {
                        BentoTileButton(
                            title: "Ses Özeti",
                            subtitle: "Aylık & Yıllık",
                            icon: "chart.bar.fill",
                            colors: [Color(red: 0.48, green: 0.16, blue: 0.68), Color(red: 0.86, green: 0.20, blue: 0.48)]
                        ) {
                            Haptics.light()
                            showRecap = true
                        }

                        BentoTileButton(
                            title: "Sinema İzle",
                            subtitle: "MP4 / MOV + DSP",
                            icon: "film.fill",
                            colors: [Color(red: 0.88, green: 0.38, blue: 0.14), Color(red: 0.62, green: 0.14, blue: 0.28)]
                        ) {
                            Haptics.light()
                            ui.requestVideoPicker()
                        }

                        BentoTileButton(
                            title: "Karışık Çal",
                            subtitle: "\(counts.songs) şarkı",
                            icon: "shuffle",
                            colors: [Color(red: 0.12, green: 0.48, blue: 0.78), Color(red: 0.14, green: 0.26, blue: 0.58)]
                        ) {
                            guard !library.songs.isEmpty else {
                                library.showToast("Önce kütüphaneye müzik ekle")
                                return
                            }
                            player.shufflePlay(library.songs)
                        }

                        BentoTileButton(
                            title: "Derin 8D",
                            subtitle: player.isEightDEffectivelyActive ? "Aktif • Kapat" : "Tek Dokunuş",
                            icon: "headphones",
                            colors: player.isEightDEffectivelyActive
                                ? [Color(red: 0.14, green: 0.68, blue: 0.48), Color(red: 0.08, green: 0.42, blue: 0.36)]
                                : [Color(red: 0.20, green: 0.22, blue: 0.30), Color(red: 0.12, green: 0.13, blue: 0.18)]
                        ) {
                            if player.isEightDEffectivelyActive {
                                player.applyListeningProfile(.musicHiFi)
                            } else {
                                player.applyListeningProfile(.deep8D)
                            }
                        }
                    }
                    .listRowInsets(EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0))
                    .listRowBackground(Color.clear)
                }

                if library.songs.isEmpty {
                    Section {
                        EmptyStateView(icon: "music.note.list",
                                       title: "Kütüphanen boş",
                                       message: "Sağ üstteki + ile Dosyalar'dan müzik ekle, Film/Video açarak Sinema Modunda izle ya da YouTube sekmesinden şarkı indir.")
                        Button { showImporter = true } label: {
                            Label("Dosyalardan Müzik Ekle", systemImage: "folder.badge.plus")
                        }
                        Button { ui.selectedTab = .youtube } label: {
                            Label("YouTube'dan İndir", systemImage: "play.rectangle.fill")
                        }
                    }
                }

                // 2. Made For You — Dynamic Spotify-Style Smart Mixes
                if library.songs.count >= 3 {
                    Section(header: Text("Senin İçin Derlendi").font(.headline).foregroundColor(.primary).textCase(nil)) {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 12) {
                                ForEach(SmartMixKind.allCases) { mix in
                                    SmartMixCard(mix: mix) {
                                        let tracks = library.smartMix(mix)
                                        guard !tracks.isEmpty else { return }
                                        player.play(songs: tracks, startAt: 0)
                                        Haptics.medium()
                                        library.showToast("\(mix.rawValue) başlatıldı (\(tracks.count) şarkı)")
                                    }
                                }
                            }
                            .padding(.vertical, 4)
                        }
                        .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 6, trailing: 16))
                    }
                }

                // 3. Library Categories
                Section(header: Text("Koleksiyon").font(.headline).foregroundColor(.primary).textCase(nil)) {
                    ForEach(LibraryCategory.allCases) { category in
                        NavigationLink(destination: destination(for: category)) {
                            HStack(spacing: 14) {
                                Image(systemName: category.icon)
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundColor(.white)
                                    .frame(width: 30, height: 30)
                                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(category.color))
                                Text(category.rawValue)
                                    .font(.body.weight(.medium))
                                Spacer()
                                Text(counts.label(for: category))
                                    .foregroundColor(.secondary)
                                    .font(.subheadline.monospacedDigit())
                            }
                        }
                    }
                }

                // 4. Recently Added Shelf
                let recent = library.recentlyAdded
                if !recent.isEmpty {
                    Section(header: Text("Son Eklenenler").font(.headline).foregroundColor(.primary).textCase(nil)) {
                        ScrollView(.horizontal, showsIndicators: false) {
                            LazyHStack(spacing: 14) {
                                ForEach(Array(recent.prefix(14))) { song in
                                    Button {
                                        player.play(song: song, in: recent)
                                    } label: {
                                        VStack(alignment: .leading, spacing: 5) {
                                            ArtworkView(fileName: song.artworkFile, size: 126, cornerRadius: 12, seed: song.title)
                                                .shadow(color: .black.opacity(0.22), radius: 5, y: 3)
                                            Text(song.title)
                                                .font(.subheadline.weight(.semibold))
                                                .lineLimit(1)
                                            Text(song.artist)
                                                .font(.caption)
                                                .foregroundColor(.secondary)
                                                .lineLimit(1)
                                        }
                                        .frame(width: 126)
                                    }
                                    .buttonStyle(.plain)
                                    .contextMenu { SongMenuItems(song: song) }
                                }
                            }
                            .padding(.vertical, 6)
                        }
                        .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16))
                    }
                }

                // 5. Top Heavy Rotation
                let topSongs = library.mostPlayed
                if !topSongs.isEmpty {
                    Section(header: Text("En Çok Dinlediklerin").font(.headline).foregroundColor(.primary).textCase(nil)) {
                        ForEach(Array(topSongs.prefix(5))) { song in
                            Button { player.play(song: song, in: topSongs) } label: {
                                SongRow(song: song)
                            }
                            .buttonStyle(.plain)
                            .songSwipeActions(song)
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle(timeGreeting)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    HStack(spacing: 12) {
                        Button {
                            showRecap = true
                        } label: {
                            Image(systemName: "chart.bar.xaxis")
                                .font(.body.weight(.semibold))
                        }

                        Menu {
                            Button { showImporter = true } label: { Label("Dosyalardan Müzik Ekle", systemImage: "doc.badge.plus") }
                            Button { ui.requestVideoPicker() } label: { Label("Film / Video Aç (Sinema Modu)", systemImage: "film.fill") }
                            Button { showRecap = true } label: { Label("Aylık & Yıllık Ses Özeti", systemImage: "chart.bar.fill") }
                            Divider()
                            Button { library.scanDocuments(silent: false) } label: { Label("VICA Klasörünü Tara", systemImage: "arrow.clockwise") }
                            Button { ui.selectedTab = .youtube } label: { Label("YouTube'dan İndir", systemImage: "play.rectangle") }
                            Button { showHelp = true } label: { Label("Müzik Nasıl Eklenir?", systemImage: "questionmark.circle") }
                        } label: {
                            Image(systemName: "plus.circle.fill")
                                .font(.title3)
                        }
                    }
                }
                ToolbarItem(placement: .navigationBarLeading) {
                    if library.isBusy {
                        ProgressView()
                    }
                }
            }
            .refreshable { library.scanDocuments(silent: false) }
            .fileImporter(isPresented: $showImporter, allowedContentTypes: importTypes, allowsMultipleSelection: true) { result in
                if case .success(let urls) = result {
                    library.importFiles(urls)
                }
            }
            .sheet(isPresented: $showRecap) {
                RecapView()
                    .environmentObject(library)
                    .environmentObject(player)
                    .themed()
            }
            .alert("Müzik Nasıl Eklenir?", isPresented: $showHelp) {
                Button("Tamam", role: .cancel) {}
            } message: {
                Text("1) + → Dosyalardan Müzik Ekle ile iCloud/telefondaki MP3, M4A, WAV, FLAC dosyalarını veya klasörleri seç.\n\n2) Sinema İzle ile telefonundaki MP4/MOV filmleri sahneye duyarlı Sinema DSP ile akıcı 60 FPS izle.\n\n3) Dosyalar uygulaması → iPhone'umda → VICA klasörüne müzik at, sonra listeyi aşağı çek.\n\n4) Bilgisayardan: iTunes/Finder → Dosya Paylaşımı → VICA.\n\n5) YouTube sekmesinden şarkı açıp İndir'e bas veya Oto İndir'i aç.")
            }
        }
        .navigationViewStyle(.stack)
    }

    @ViewBuilder
    private func destination(for category: LibraryCategory) -> some View {
        switch category {
        case .songs:
            SongListView(title: "Şarkılar", allowSort: true) { $0.songs }
        case .albums:
            AlbumsView()
        case .artists:
            ArtistsView()
        case .playlists:
            PlaylistsView()
        case .folders:
            FoldersView()
        case .favorites:
            SongListView(title: "Favoriler", allowSort: true,
                         emptyMessage: "Şarkılardaki kalp simgesine dokunarak favori ekleyebilirsin.") { $0.favorites }
        case .recentlyAdded:
            SongListView(title: "Son Eklenenler") { $0.recentlyAdded }
        case .recentlyPlayed:
            SongListView(title: "Son Çalınanlar") { $0.recentlyPlayed }
        case .mostPlayed:
            SongListView(title: "En Çok Çalınanlar", showPlayCount: true) { $0.mostPlayed }
        case .youtube:
            SongListView(title: "İndirilenler", allowSort: true,
                         emptyMessage: "YouTube veya ses bağlantısı ile indirdiğin şarkılar burada görünür.") { $0.downloadedFromYouTube }
        }
    }
}

// MARK: - Editorial Bento & Smart Mix Cards

private struct BentoTileButton: View {
    let title: String
    let subtitle: String
    let icon: String
    let colors: [Color]
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .font(.system(size: 16, weight: .bold))
                    .foregroundColor(.white)
                    .frame(width: 34, height: 34)
                    .background(Circle().fill(Color.white.opacity(0.18)))

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.subheadline.weight(.bold))
                        .foregroundColor(.white)
                        .lineLimit(1)
                    Text(subtitle)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundColor(.white.opacity(0.78))
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 11)
            .background(
                RoundedRectangle(cornerRadius: 15, style: .continuous)
                    .fill(LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing))
                    .overlay(
                        RoundedRectangle(cornerRadius: 15, style: .continuous)
                            .stroke(Color.white.opacity(0.14), lineWidth: 0.8)
                    )
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

private struct SmartMixCard: View {
    let mix: SmartMixKind
    let action: () -> Void

    var body: some View {
        let c1 = mix.gradientColors[0]
        let c2 = mix.gradientColors[1]

        Button(action: action) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Image(systemName: mix.icon)
                        .font(.subheadline.weight(.bold))
                        .foregroundColor(.white)
                        .frame(width: 30, height: 30)
                        .background(Circle().fill(Color.white.opacity(0.18)))
                    Spacer()
                    Image(systemName: "play.circle.fill")
                        .font(.title3)
                        .foregroundColor(.white.opacity(0.92))
                }

                Spacer(minLength: 4)

                VStack(alignment: .leading, spacing: 3) {
                    Text(mix.rawValue)
                        .font(.subheadline.weight(.bold))
                        .foregroundColor(.white)
                        .lineLimit(1)
                    Text(mix.subtitle)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundColor(.white.opacity(0.80))
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }
            }
            .padding(13)
            .frame(width: 152, height: 118, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [
                                Color(red: c1.0, green: c1.1, blue: c1.2),
                                Color(red: c2.0, green: c2.1, blue: c2.2)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .stroke(Color.white.opacity(0.15), lineWidth: 0.8)
                    )
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Folders View

struct FoldersView: View {
    @EnvironmentObject var library: LibraryStore

    var body: some View {
        List {
            if library.folders.isEmpty {
                EmptyStateView(icon: "folder", title: "Klasör yok", message: "Dosyalar uygulamasından VICA içine müzik klasörleri ekleyebilirsin.")
                    .listRowBackground(Color.clear)
            }
            ForEach(library.folders) { folder in
                NavigationLink(destination: SongListView(title: folder.name, allowSort: true) { store in
                    store.songs.filter { $0.folderName == folder.name }
                }) {
                    HStack(spacing: 12) {
                        Image(systemName: "folder.fill")
                            .font(.title3)
                            .foregroundColor(.accentColor)
                            .frame(width: 34)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(folder.name).font(.body.weight(.medium)).lineLimit(1)
                            Text("\(folder.songs.count) şarkı • \(Formatters.longDuration(folder.songs.reduce(0) { $0 + $1.duration }))")
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("Klasörler")
    }
}

// MARK: - Generic song list

struct SongListView: View {
    let title: String
    var allowSort = false
    var showPlayCount = false
    var emptyMessage = "Burada henüz şarkı yok."
    let source: (LibraryStore) -> [Song]

    @EnvironmentObject var library: LibraryStore
    @EnvironmentObject var player: AudioPlayer
    @EnvironmentObject var ui: UIState
    @AppStorage("songSort") private var sortRaw = SongSort.recentlyAdded.rawValue
    @State private var query = ""
    @State private var editMode: EditMode = .inactive
    @State private var selection = Set<UUID>()

    init(title: String, allowSort: Bool = false, showPlayCount: Bool = false, emptyMessage: String = "Burada henüz şarkı yok.", source: @escaping (LibraryStore) -> [Song]) {
        self.title = title
        self.allowSort = allowSort
        self.showPlayCount = showPlayCount
        self.emptyMessage = emptyMessage
        self.source = source
    }

    private var sort: SongSort { SongSort(rawValue: sortRaw) ?? .recentlyAdded }

    private var songs: [Song] {
        var list = source(library)
        if allowSort { list = sort.sort(list) }
        let q = query.trimmingCharacters(in: .whitespaces)
        if !q.isEmpty {
            list = list.filter { $0.title.localizedCaseInsensitiveContains(q) || $0.artist.localizedCaseInsensitiveContains(q) || $0.album.localizedCaseInsensitiveContains(q) }
        }
        return list
    }

    var body: some View {
        let list = songs
        List(selection: $selection) {
            if list.isEmpty {
                EmptyStateView(icon: "music.note", title: "Şarkı yok", message: query.isEmpty ? emptyMessage : "Aramanla eşleşen şarkı bulunamadı.")
                    .listRowBackground(Color.clear)
            } else {
                if editMode == .inactive {
                    Section {
                        PlayShuffleButtons(songs: list)
                            .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
                            .listRowBackground(Color.clear)
                        Text("\(list.count) şarkı • \(Formatters.longDuration(list.reduce(0) { $0 + $1.duration }))")
                            .font(.caption)
                            .foregroundColor(.secondary)
                            .listRowBackground(Color.clear)
                    }
                }
                Section {
                    ForEach(list) { song in
                        Button {
                            if editMode == .inactive { player.play(song: song, in: list) }
                        } label: {
                            HStack {
                                SongRow(song: song)
                                if showPlayCount {
                                    Text("\(song.playCount)×")
                                        .font(.caption.monospacedDigit())
                                        .foregroundColor(.secondary)
                                }
                            }
                        }
                        .buttonStyle(.plain)
                        .tag(song.id)
                        .contextMenu { SongMenuItems(song: song) }
                        .songSwipeActions(song)
                    }
                }
            }
        }
        .listStyle(.plain)
        .searchable(text: $query, prompt: "Bu listede ara")
        .navigationTitle(title)
        .environment(\.editMode, $editMode)
        .toolbar {
            ToolbarItemGroup(placement: .navigationBarTrailing) {
                if allowSort && editMode == .inactive {
                    Menu {
                        Picker("Sırala", selection: $sortRaw) {
                            ForEach(SongSort.allCases) { s in
                                Text(s.rawValue).tag(s.rawValue)
                            }
                        }
                    } label: {
                        Image(systemName: "arrow.up.arrow.down.circle")
                    }
                }
                Button(editMode == .active ? "Bitti" : "Seç") {
                    withAnimation {
                        editMode = editMode == .active ? .inactive : .active
                        selection.removeAll()
                    }
                }
            }
            ToolbarItemGroup(placement: .bottomBar) {
                if editMode == .active {
                    let selected = list.filter { selection.contains($0.id) }
                    Button { player.addToQueue(selected); finishEditing() } label: { Image(systemName: "text.append") }
                        .disabled(selected.isEmpty)
                    Spacer()
                    Button { ui.addToPlaylist(selected); finishEditing() } label: { Image(systemName: "text.badge.plus") }
                        .disabled(selected.isEmpty)
                    Spacer()
                    Button { player.play(songs: selected); finishEditing() } label: { Image(systemName: "play.fill") }
                        .disabled(selected.isEmpty)
                    Spacer()
                    Button(role: .destructive) { ui.confirmDelete(selected); finishEditing() } label: { Image(systemName: "trash") }
                        .disabled(selected.isEmpty)
                }
            }
        }
    }

    private func finishEditing() {
        withAnimation {
            editMode = .inactive
            selection.removeAll()
        }
    }
}
