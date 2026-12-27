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

struct LibraryView: View {
    @EnvironmentObject var library: LibraryStore
    @EnvironmentObject var player: AudioPlayer
    @EnvironmentObject var ui: UIState
    @State private var showImporter = false
    @State private var showHelp = false

    private var importTypes: [UTType] {
        var types: [UTType] = [.audio, .mp3, .mpeg4Audio, .wav, .aiff, .folder]
        if let flac = UTType(filenameExtension: "flac") {
            types.append(flac)
        }
        return types
    }

    var body: some View {
        NavigationView {
            List {
                if library.songs.isEmpty {
                    Section {
                        EmptyStateView(icon: "music.note.list",
                                       title: "Kütüphanen boş",
                                       message: "Sağ üstteki + ile Dosyalar'dan müzik ekle, Film/Video açarak Sinema Modunda izle ya da YouTube sekmesinden şarkı indir.")
                        Button { showImporter = true } label: {
                            Label("Dosyalardan Müzik Ekle", systemImage: "folder.badge.plus")
                        }
                        Button { ui.requestVideoPicker() } label: {
                            Label("Film / Video Aç (Sinema Modu)", systemImage: "film.fill")
                        }
                        Button { ui.selectedTab = .youtube } label: {
                            Label("YouTube'dan İndir", systemImage: "play.rectangle.fill")
                        }
                    }
                }

                // Cinema Video Player Quick Launch Card
                Section {
                    Button {
                        ui.requestVideoPicker()
                    } label: {
                        HStack(spacing: 14) {
                            Image(systemName: "film.fill")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundColor(.white)
                                .frame(width: 32, height: 32)
                                .background(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .fill(LinearGradient(colors: [.orange, .pink], startPoint: .topLeading, endPoint: .bottomTrailing))
                                )
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Film / Video Aç (Sinema Modu)")
                                    .font(.body.weight(.semibold))
                                    .foregroundColor(.primary)
                                Text("MP4 / MOV videoları sahneye duyarlı Sinema DSP & 8D ile izle")
                                    .font(.caption2)
                                    .foregroundColor(.secondary)
                                    .lineLimit(1)
                            }
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.semibold))
                                .foregroundColor(.secondary)
                        }
                        .padding(.vertical, 2)
                    }
                }

                Section {
                    ForEach(LibraryCategory.allCases) { category in
                        NavigationLink(destination: destination(for: category)) {
                            HStack(spacing: 14) {
                                Image(systemName: category.icon)
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundColor(.white)
                                    .frame(width: 30, height: 30)
                                    .background(RoundedRectangle(cornerRadius: 7).fill(category.color))
                                Text(category.rawValue)
                                Spacer()
                                Text(count(for: category))
                                    .foregroundColor(.secondary)
                                    .font(.subheadline)
                            }
                        }
                    }
                }

                if !library.recentlyAdded.isEmpty {
                    Section(header: Text("Son Eklenenler").font(.headline).foregroundColor(.primary).textCase(nil)) {
                        ScrollView(.horizontal, showsIndicators: false) {
                            LazyHStack(spacing: 14) {
                                ForEach(Array(library.recentlyAdded.prefix(15))) { song in
                                    Button {
                                        player.play(song: song, in: library.recentlyAdded)
                                    } label: {
                                        VStack(alignment: .leading, spacing: 4) {
                                            ArtworkView(fileName: song.artworkFile, size: 130, cornerRadius: 10, seed: song.title)
                                                .shadow(color: .black.opacity(0.25), radius: 4, y: 2)
                                            Text(song.title).font(.subheadline.weight(.medium)).lineLimit(1)
                                            Text(song.artist).font(.caption).foregroundColor(.secondary).lineLimit(1)
                                        }
                                        .frame(width: 130)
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

                if !library.mostPlayed.isEmpty {
                    Section(header: Text("En Sevdiklerin").font(.headline).foregroundColor(.primary).textCase(nil)) {
                        ForEach(Array(library.mostPlayed.prefix(5))) { song in
                            Button { player.play(song: song, in: library.mostPlayed) } label: {
                                SongRow(song: song)
                            }
                            .buttonStyle(.plain)
                            .songSwipeActions(song)
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("Kütüphane")
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Menu {
                        Button { showImporter = true } label: { Label("Dosyalardan Müzik Ekle", systemImage: "doc.badge.plus") }
                        Button { ui.requestVideoPicker() } label: { Label("Film / Video Aç (Sinema Modu)", systemImage: "film.fill") }
                        Button { library.scanDocuments(silent: false) } label: { Label("VICA Klasörünü Tara", systemImage: "arrow.clockwise") }
                        Button { ui.selectedTab = .youtube } label: { Label("YouTube'dan İndir", systemImage: "play.rectangle") }
                        Button { showHelp = true } label: { Label("Müzik Nasıl Eklenir?", systemImage: "questionmark.circle") }
                    } label: {
                        Image(systemName: "plus.circle.fill").font(.title3)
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
            .alert("Müzik Nasıl Eklenir?", isPresented: $showHelp) {
                Button("Tamam", role: .cancel) {}
            } message: {
                Text("1) + → Dosyalardan Müzik Ekle ile iCloud/telefondaki MP3, M4A, WAV, FLAC dosyalarını veya klasörleri seç.\n\n2) Film / Video Aç (Sinema Modu) ile telefonundaki MP4/MOV filmleri sahneye duyarlı Sinema DSP ile izle.\n\n3) Dosyalar uygulaması → iPhone'umda → VICA klasörüne müzik at, sonra listeyi aşağı çek.\n\n4) Bilgisayardan: iTunes/Finder → Dosya Paylaşımı → VICA.\n\n5) YouTube sekmesinden şarkı açıp İndir'e bas veya Oto İndir'i aç.")
            }
        }
        .navigationViewStyle(.stack)
    }

    private func count(for category: LibraryCategory) -> String {
        switch category {
        case .songs: return "\(library.songs.count)"
        case .albums: return "\(Set(library.songs.map { $0.album }).count)"
        case .artists: return "\(Set(library.songs.map { $0.artist }).count)"
        case .playlists: return "\(library.playlists.count)"
        case .folders: return "\(library.folders.count)"
        case .favorites: return "\(library.songs.filter { $0.isFavorite }.count)"
        case .youtube: return "\(library.downloadedFromYouTube.count)"
        default: return ""
        }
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
