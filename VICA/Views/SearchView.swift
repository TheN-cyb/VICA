import SwiftUI

struct SearchView: View {
    @EnvironmentObject var library: LibraryStore
    @EnvironmentObject var player: AudioPlayer
    @EnvironmentObject var ui: UIState
    @State private var query = ""

    var body: some View {
        NavigationView {
            List {
                if query.trimmingCharacters(in: .whitespaces).isEmpty {
                    if !library.recentlyPlayed.isEmpty {
                        Section(header: Text("Son Çalınanlar")) {
                            ForEach(Array(library.recentlyPlayed.prefix(10))) { song in
                                Button { player.play(song: song, in: library.recentlyPlayed) } label: {
                                    SongRow(song: song)
                                }
                                .buttonStyle(.plain)
                                .contextMenu { SongMenuItems(song: song) }
                                .songSwipeActions(song)
                            }
                        }
                    } else {
                        EmptyStateView(icon: "magnifyingglass",
                                       title: "Kütüphanende Ara",
                                       message: "Şarkı, sanatçı veya albüm adına göre arama yapabilirsin.")
                            .listRowBackground(Color.clear)
                    }
                } else {
                    let songs = library.search(query)
                    let albums = library.albums.filter { $0.name.localizedCaseInsensitiveContains(query) }
                    let artists = library.artists.filter { $0.name.localizedCaseInsensitiveContains(query) }

                    if songs.isEmpty && albums.isEmpty && artists.isEmpty {
                        Section {
                            EmptyStateView(icon: "magnifyingglass",
                                           title: "Sonuç yok",
                                           message: "\"\(query)\" kütüphanende bulunamadı.")
                            Button {
                                YouTubeBrowserModel.shared.search(query)
                                ui.selectedTab = .youtube
                            } label: {
                                Label("YouTube'da \"\(query)\" ara", systemImage: "play.rectangle.fill")
                                    .foregroundColor(.accentColor)
                            }
                        }
                    } else {
                        if !songs.isEmpty {
                            Section(header: Text("Şarkılar (\(songs.count))")) {
                                ForEach(songs) { song in
                                    Button { player.play(song: song, in: songs) } label: { SongRow(song: song) }
                                        .buttonStyle(.plain)
                                        .contextMenu { SongMenuItems(song: song) }
                                        .songSwipeActions(song)
                                }
                            }
                        }
                        if !artists.isEmpty {
                            Section(header: Text("Sanatçılar")) {
                                ForEach(artists) { artist in
                                    NavigationLink(destination: ArtistDetailView(artistName: artist.name)) {
                                        HStack(spacing: 12) {
                                            ArtworkView(fileName: artist.artworkFile, size: 42, cornerRadius: 21, seed: artist.name)
                                            Text(artist.name)
                                        }
                                    }
                                }
                            }
                        }
                        if !albums.isEmpty {
                            Section(header: Text("Albümler")) {
                                ForEach(albums) { album in
                                    NavigationLink(destination: AlbumDetailView(albumName: album.name)) {
                                        HStack(spacing: 12) {
                                            ArtworkView(fileName: album.artworkFile, size: 42, cornerRadius: 8, seed: album.name)
                                            VStack(alignment: .leading) {
                                                Text(album.name).lineLimit(1)
                                                Text(album.artist).font(.caption).foregroundColor(.secondary).lineLimit(1)
                                            }
                                        }
                                    }
                                }
                            }
                        }
                        Section {
                            Button {
                                YouTubeBrowserModel.shared.search(query)
                                ui.selectedTab = .youtube
                            } label: {
                                Label("YouTube'da \"\(query)\" ara", systemImage: "play.rectangle.fill")
                            }
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .searchable(text: $query, prompt: "Şarkı, sanatçı veya albüm ara")
            .navigationTitle("Ara")
        }
        .navigationViewStyle(.stack)
    }
}
