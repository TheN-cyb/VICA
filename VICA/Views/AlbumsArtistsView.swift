import SwiftUI

// MARK: - Albums

struct AlbumsView: View {
    @EnvironmentObject var library: LibraryStore
    @State private var query = ""

    private let columns = [GridItem(.flexible(), spacing: 16), GridItem(.flexible(), spacing: 16)]

    var body: some View {
        let albums = library.albums.filter {
            query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) || $0.artist.localizedCaseInsensitiveContains(query)
        }
        ScrollView {
            if albums.isEmpty {
                EmptyStateView(icon: "square.stack", title: "Albüm yok", message: "Şarkı ekledikçe albümler burada görünür.")
            }
            LazyVGrid(columns: columns, spacing: 18) {
                ForEach(albums) { album in
                    NavigationLink(destination: AlbumDetailView(albumName: album.name)) {
                        VStack(alignment: .leading, spacing: 4) {
                            ArtworkView(fileName: album.artworkFile, cornerRadius: 12, seed: album.name)
                                .shadow(color: .black.opacity(0.25), radius: 5, y: 3)
                            Text(album.name).font(.subheadline.weight(.semibold)).lineLimit(1)
                            Text(album.artist).font(.caption).foregroundColor(.secondary).lineLimit(1)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(16)
        }
        .searchable(text: $query, prompt: "Albüm ara")
        .navigationTitle("Albümler")
    }
}

struct AlbumDetailView: View {
    let albumName: String
    @EnvironmentObject var library: LibraryStore
    @EnvironmentObject var player: AudioPlayer

    var body: some View {
        let songs = library.songs.filter { $0.album == albumName }
            .sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
        let artwork = songs.first(where: { $0.artworkFile != nil })?.artworkFile
        List {
            Section {
                VStack(spacing: 10) {
                    ArtworkView(fileName: artwork, size: 220, cornerRadius: 16, seed: albumName)
                        .shadow(color: .black.opacity(0.35), radius: 12, y: 6)
                    Text(albumName).font(.title2.bold()).multilineTextAlignment(.center)
                    Text(songs.first?.artist ?? "").font(.headline).foregroundColor(.accentColor)
                    Text("\(songs.count) şarkı • \(Formatters.longDuration(songs.reduce(0) { $0 + $1.duration }))")
                        .font(.caption).foregroundColor(.secondary)
                    PlayShuffleButtons(songs: songs).padding(.top, 6)
                }
                .frame(maxWidth: .infinity)
                .listRowBackground(Color.clear)
            }
            Section {
                ForEach(Array(songs.enumerated()), id: \.element.id) { i, song in
                    Button { player.play(song: song, in: songs) } label: {
                        SongRow(song: song, showArtwork: false, index: i + 1)
                    }
                    .buttonStyle(.plain)
                    .contextMenu { SongMenuItems(song: song) }
                    .songSwipeActions(song)
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - Artists

struct ArtistsView: View {
    @EnvironmentObject var library: LibraryStore
    @State private var query = ""

    var body: some View {
        let artists = library.artists.filter { query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) }
        List {
            if artists.isEmpty {
                EmptyStateView(icon: "music.mic", title: "Sanatçı yok", message: "Şarkı ekledikçe sanatçılar burada görünür.")
                    .listRowBackground(Color.clear)
            }
            ForEach(artists) { artist in
                NavigationLink(destination: ArtistDetailView(artistName: artist.name)) {
                    HStack(spacing: 12) {
                        ArtworkView(fileName: artist.artworkFile, size: 52, cornerRadius: 26, seed: artist.name)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(artist.name).font(.body.weight(.medium)).lineLimit(1)
                            Text("\(artist.songs.count) şarkı • \(artist.albumCount) albüm")
                                .font(.caption).foregroundColor(.secondary)
                        }
                    }
                }
            }
        }
        .listStyle(.plain)
        .searchable(text: $query, prompt: "Sanatçı ara")
        .navigationTitle("Sanatçılar")
    }
}

struct ArtistDetailView: View {
    let artistName: String
    @EnvironmentObject var library: LibraryStore
    @EnvironmentObject var player: AudioPlayer

    var body: some View {
        let songs = library.songs.filter { $0.artist == artistName }
            .sorted { $0.playCount > $1.playCount }
        let albums = library.albums.filter { album in album.songs.contains(where: { $0.artist == artistName }) }
        let artwork = songs.first(where: { $0.artworkFile != nil })?.artworkFile
        List {
            Section {
                VStack(spacing: 10) {
                    ArtworkView(fileName: artwork, size: 160, cornerRadius: 80, seed: artistName)
                        .shadow(color: .black.opacity(0.35), radius: 12, y: 6)
                    Text(artistName).font(.title.bold()).multilineTextAlignment(.center)
                    Text("\(songs.count) şarkı").font(.caption).foregroundColor(.secondary)
                    PlayShuffleButtons(songs: songs).padding(.top, 6)
                }
                .frame(maxWidth: .infinity)
                .listRowBackground(Color.clear)
            }
            if albums.count > 1 {
                Section(header: Text("Albümler")) {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 12) {
                            ForEach(albums) { album in
                                NavigationLink(destination: AlbumDetailView(albumName: album.name)) {
                                    VStack(alignment: .leading, spacing: 4) {
                                        ArtworkView(fileName: album.artworkFile, size: 110, cornerRadius: 10, seed: album.name)
                                        Text(album.name).font(.caption.weight(.medium)).lineLimit(1)
                                    }
                                    .frame(width: 110)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
            }
            Section(header: Text("Şarkılar")) {
                ForEach(songs) { song in
                    Button { player.play(song: song, in: songs) } label: { SongRow(song: song) }
                        .buttonStyle(.plain)
                        .contextMenu { SongMenuItems(song: song) }
                        .songSwipeActions(song)
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationBarTitleDisplayMode(.inline)
    }
}
