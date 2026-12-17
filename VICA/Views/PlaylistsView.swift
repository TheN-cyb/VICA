import SwiftUI

struct PlaylistsView: View {
    @EnvironmentObject var library: LibraryStore
    @State private var showCreateSheet = false
    @State private var newName = ""

    var body: some View {
        List {
            if library.playlists.isEmpty {
                EmptyStateView(icon: "music.note.list",
                               title: "Çalma listesi yok",
                               message: "Sağ üstteki + ile ilk çalma listeni oluştur.")
                    .listRowBackground(Color.clear)
            }
            ForEach(library.playlists) { playlist in
                let songs = library.songs(for: playlist)
                NavigationLink(destination: PlaylistDetailView(playlistID: playlist.id)) {
                    HStack(spacing: 12) {
                        PlaylistArtwork(playlist: playlist, songs: songs, size: 54)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(playlist.name).font(.body.weight(.semibold)).lineLimit(1)
                            Text("\(songs.count) şarkı • \(Formatters.longDuration(songs.reduce(0) { $0 + $1.duration }))")
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                    }
                    .padding(.vertical, 2)
                }
                .contextMenu {
                    Button { library.duplicatePlaylist(playlist.id) } label: { Label("Kopyala", systemImage: "doc.on.doc") }
                    Button(role: .destructive) { library.deletePlaylist(playlist.id) } label: { Label("Sil", systemImage: "trash") }
                }
            }
            .onDelete { offsets in
                for i in offsets {
                    if library.playlists.indices.contains(i) {
                        library.deletePlaylist(library.playlists[i].id)
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("Çalma Listeleri")
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button {
                    newName = ""
                    showCreateSheet = true
                } label: {
                    Image(systemName: "plus")
                }
            }
        }
        .sheet(isPresented: $showCreateSheet) {
            NameInputSheet(title: "Yeni Çalma Listesi", placeholder: "Liste adı", text: $newName) { name in
                library.createPlaylist(name: name)
            }
            .themed()
        }
    }
}

struct PlaylistArtwork: View {
    let playlist: Playlist
    let songs: [Song]
    let size: CGFloat

    var body: some View {
        if let art = playlist.artworkFile {
            ArtworkView(fileName: art, size: size, cornerRadius: 10, seed: playlist.name)
        } else {
            let arts = Array(Set(songs.compactMap { $0.artworkFile })).prefix(4)
            if arts.count >= 4 {
                let half = size / 2
                VStack(spacing: 0) {
                    HStack(spacing: 0) {
                        ArtworkView(fileName: arts[0], size: half, cornerRadius: 0)
                        ArtworkView(fileName: arts[1], size: half, cornerRadius: 0)
                    }
                    HStack(spacing: 0) {
                        ArtworkView(fileName: arts[2], size: half, cornerRadius: 0)
                        ArtworkView(fileName: arts[3], size: half, cornerRadius: 0)
                    }
                }
                .frame(width: size, height: size)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            } else {
                ArtworkView(fileName: arts.first, size: size, cornerRadius: 10, seed: playlist.name)
            }
        }
    }
}

struct PlaylistDetailView: View {
    let playlistID: UUID
    @EnvironmentObject var library: LibraryStore
    @EnvironmentObject var player: AudioPlayer
    @Environment(\.dismiss) private var dismiss

    @State private var showAddSongs = false
    @State private var showRename = false
    @State private var showPhotoPicker = false
    @State private var renameText = ""

    var body: some View {
        if let playlist = library.playlist(id: playlistID) {
            let songs = library.songs(for: playlist)
            List {
                Section {
                    VStack(spacing: 10) {
                        PlaylistArtwork(playlist: playlist, songs: songs, size: 200)
                            .shadow(color: .black.opacity(0.35), radius: 12, y: 6)
                        Text(playlist.name)
                            .font(.title2.bold())
                            .multilineTextAlignment(.center)
                        Text("\(songs.count) şarkı • \(Formatters.longDuration(songs.reduce(0) { $0 + $1.duration }))")
                            .font(.caption)
                            .foregroundColor(.secondary)
                        PlayShuffleButtons(songs: songs)
                            .padding(.top, 6)
                    }
                    .frame(maxWidth: .infinity)
                    .listRowBackground(Color.clear)
                }

                Section {
                    if songs.isEmpty {
                        Button { showAddSongs = true } label: {
                            Label("Şarkı Ekle", systemImage: "plus.circle.fill")
                        }
                    } else {
                        ForEach(songs) { song in
                            Button { player.play(song: song, in: songs) } label: {
                                SongRow(song: song, playlistContext: playlistID)
                            }
                            .buttonStyle(.plain)
                            .contextMenu { SongMenuItems(song: song, playlistContext: playlistID) }
                            .songSwipeActions(song)
                        }
                        .onDelete { offsets in
                            library.removeFromPlaylist(playlistID, at: offsets)
                        }
                        .onMove { source, destination in
                            library.movePlaylistSongs(playlistID, from: source, to: destination)
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItemGroup(placement: .navigationBarTrailing) {
                    EditButton()
                    Menu {
                        Button { showAddSongs = true } label: { Label("Şarkı Ekle", systemImage: "plus") }
                        Button {
                            renameText = playlist.name
                            showRename = true
                        } label: { Label("Yeniden Adlandır", systemImage: "pencil") }
                        Button { showPhotoPicker = true } label: { Label("Kapak Seç", systemImage: "photo") }
                        Button { library.duplicatePlaylist(playlistID) } label: { Label("Listeyi Kopyala", systemImage: "doc.on.doc") }
                        Divider()
                        Button(role: .destructive) {
                            library.deletePlaylist(playlistID)
                            dismiss()
                        } label: { Label("Listeyi Sil", systemImage: "trash") }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                }
            }
            .sheet(isPresented: $showAddSongs) {
                SongPickerView(existingIDs: Set(playlist.songIDs)) { picked in
                    library.add(picked, to: playlistID)
                }
                .environmentObject(library)
                .themed()
            }
            .sheet(isPresented: $showRename) {
                NameInputSheet(title: "Listeyi Adlandır", placeholder: "Liste adı", text: $renameText) { name in
                    library.renamePlaylist(playlistID, to: name)
                }
                .themed()
            }
            .sheet(isPresented: $showPhotoPicker) {
                PhotoPicker { data in
                    library.setPlaylistArtwork(data, for: playlistID)
                }
            }
        } else {
            EmptyStateView(icon: "music.note.list", title: "Liste bulunamadı", message: "Bu çalma listesi silinmiş olabilir.")
        }
    }
}

struct PlaylistPickerView: View {
    let songs: [Song]
    @EnvironmentObject var library: LibraryStore
    @Environment(\.dismiss) private var dismiss
    @State private var showCreate = false
    @State private var newName = ""

    var body: some View {
        NavigationView {
            List {
                Button {
                    newName = ""
                    showCreate = true
                } label: {
                    Label("Yeni Çalma Listesi Oluştur", systemImage: "plus.circle.fill")
                        .foregroundColor(.accentColor)
                }

                ForEach(library.playlists) { playlist in
                    let pSongs = library.songs(for: playlist)
                    Button {
                        library.add(songs.map { $0.id }, to: playlist.id)
                        dismiss()
                    } label: {
                        HStack(spacing: 12) {
                            PlaylistArtwork(playlist: playlist, songs: pSongs, size: 44)
                            VStack(alignment: .leading) {
                                Text(playlist.name).foregroundColor(.primary)
                                Text("\(pSongs.count) şarkı").font(.caption).foregroundColor(.secondary)
                            }
                        }
                    }
                }
            }
            .navigationTitle("Listeye Ekle")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Kapat") { dismiss() }
                }
            }
            .sheet(isPresented: $showCreate) {
                NameInputSheet(title: "Yeni Çalma Listesi", placeholder: "Liste adı", text: $newName) { name in
                    let created = library.createPlaylist(name: name, songIDs: songs.map { $0.id })
                    library.showToast("\"\(created.name)\" oluşturuldu")
                    dismiss()
                }
                .themed()
            }
        }
    }
}

struct SongPickerView: View {
    let existingIDs: Set<UUID>
    let onAdd: ([UUID]) -> Void
    @EnvironmentObject var library: LibraryStore
    @Environment(\.dismiss) private var dismiss
    @State private var selected = Set<UUID>()
    @State private var query = ""

    var body: some View {
        let filtered = library.songs.filter {
            !existingIDs.contains($0.id) &&
            (query.isEmpty || $0.title.localizedCaseInsensitiveContains(query) || $0.artist.localizedCaseInsensitiveContains(query))
        }
        NavigationView {
            List(filtered) { song in
                Button {
                    if selected.contains(song.id) { selected.remove(song.id) } else { selected.insert(song.id) }
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: selected.contains(song.id) ? "checkmark.circle.fill" : "circle")
                            .foregroundColor(selected.contains(song.id) ? .accentColor : .secondary)
                            .font(.title3)
                        ArtworkView(fileName: song.artworkFile, size: 42, cornerRadius: 6, seed: song.title)
                        VStack(alignment: .leading) {
                            Text(song.title).foregroundColor(.primary).lineLimit(1)
                            Text(song.artist).font(.caption).foregroundColor(.secondary).lineLimit(1)
                        }
                    }
                }
            }
            .searchable(text: $query, prompt: "Şarkı ara")
            .navigationTitle("Şarkı Ekle")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("İptal") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Ekle (\(selected.count))") {
                        onAdd(Array(selected))
                        dismiss()
                    }
                    .disabled(selected.isEmpty)
                }
            }
        }
    }
}

struct NameInputSheet: View {
    let title: String
    let placeholder: String
    @Binding var text: String
    let onSave: (String) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationView {
            Form {
                TextField(placeholder, text: $text)
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("İptal") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Kaydet") {
                        onSave(text)
                        dismiss()
                    }
                    .disabled(text.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
    }
}
