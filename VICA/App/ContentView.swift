import SwiftUI

struct ContentView: View {
    @EnvironmentObject var library: LibraryStore
    @EnvironmentObject var player: AudioPlayer
    @EnvironmentObject var downloads: DownloadManager
    @EnvironmentObject var ui: UIState

    var body: some View {
        TabView(selection: $ui.selectedTab) {
            LibraryView()
                .withMiniPlayer()
                .tabItem { Label("Kütüphane", systemImage: "music.note.house.fill") }
                .tag(UIState.Tab.library)

            SearchView()
                .withMiniPlayer()
                .tabItem { Label("Ara", systemImage: "magnifyingglass") }
                .tag(UIState.Tab.search)

            YouTubeView()
                .tabItem { Label("YouTube", systemImage: "play.rectangle.fill") }
                .tag(UIState.Tab.youtube)

            DownloadsView()
                .withMiniPlayer()
                .tabItem { Label("İndirilenler", systemImage: "arrow.down.circle.fill") }
                .badge(downloads.activeCount)
                .tag(UIState.Tab.downloads)

            SettingsView()
                .withMiniPlayer()
                .tabItem { Label("Ayarlar", systemImage: "gearshape.fill") }
                .tag(UIState.Tab.settings)
        }
        .overlay(alignment: .top) { ToastView() }
        .fullScreenCover(isPresented: $ui.showPlayer) {
            PlayerView()
                .environmentObject(library)
                .environmentObject(player)
                .environmentObject(downloads)
                .environmentObject(ui)
                .themed()
        }
        .sheet(isPresented: $ui.showVideoPicker) {
            CinemaVideoDocumentPicker { pickedURL in
                ui.showVideoPicker = false
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                    ui.activeCinemaVideo = UIState.CinemaVideoItem(url: pickedURL)
                }
            }
        }
        .fullScreenCover(item: $ui.activeCinemaVideo) { item in
            CinemaVideoPlayerView(videoURL: item.url)
                .environmentObject(player)
                .environmentObject(library)
                .environmentObject(ui)
                .themed()
        }
        .modifier(GlobalSheets(enabled: !ui.showPlayer && ui.activeCinemaVideo == nil))
        .alert("Hata", isPresented: Binding(get: { player.errorMessage != nil }, set: { if !$0 { player.errorMessage = nil } })) {
            Button("Tamam", role: .cancel) { player.errorMessage = nil }
        } message: {
            Text(player.errorMessage ?? "")
        }
        .onChange(of: player.isPlaying) { playing in
            if playing { YouTubeBrowserModel.pauseMediaIfLoaded() }
        }
        .onChange(of: ui.selectedTab) { tab in
            if tab != .youtube {
                YouTubeBrowserModel.pauseMediaIfLoaded()
            }
        }
    }
}

// MARK: - Mini player inset

struct MiniPlayerInset: ViewModifier {
    @EnvironmentObject var player: AudioPlayer

    func body(content: Content) -> some View {
        content.safeAreaInset(edge: .bottom, spacing: 0) {
            if player.currentSong != nil && !player.isPlayingExternalVideo {
                MiniPlayerView()
                    .padding(.horizontal, 8)
                    .padding(.bottom, 4)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
    }
}

extension View {
    func withMiniPlayer() -> some View {
        modifier(MiniPlayerInset())
    }
}

// MARK: - Toast

struct ToastView: View {
    @EnvironmentObject var library: LibraryStore
    @State private var hideWork: DispatchWorkItem?

    var body: some View {
        Group {
            if let message = library.toast {
                Text(message)
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(Capsule().fill(Color.black.opacity(0.86)))
                    .overlay(Capsule().stroke(Color.white.opacity(0.15)))
                    .shadow(radius: 8)
                    .padding(.top, 8)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .onTapGesture { library.toast = nil }
            }
        }
        .animation(.spring(), value: library.toast)
        .onChange(of: library.toast) { value in
            hideWork?.cancel()
            guard value != nil else { return }
            let work = DispatchWorkItem { library.toast = nil }
            hideWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.4, execute: work)
        }
    }
}

// MARK: - Sheets shared by the whole app

struct GlobalSheets: ViewModifier {
    let enabled: Bool
    @EnvironmentObject var library: LibraryStore
    @EnvironmentObject var player: AudioPlayer
    @EnvironmentObject var ui: UIState

    func body(content: Content) -> some View {
        content
            .sheet(item: Binding(get: { enabled ? ui.songToEdit : nil }, set: { ui.songToEdit = $0 })) { song in
                EditSongView(song: song)
                    .environmentObject(library)
                    .themed()
            }
            .sheet(item: Binding(get: { enabled ? ui.playlistTarget : nil }, set: { ui.playlistTarget = $0 })) { target in
                PlaylistPickerView(songs: target.songs)
                    .environmentObject(library)
                    .themed()
            }
            .sheet(item: Binding(get: { enabled ? ui.shareURL : nil }, set: { ui.shareURL = $0 })) { item in
                ShareSheet(items: [item.url])
            }
            .confirmationDialog(ui.songsToDelete.count > 1 ? "\(ui.songsToDelete.count) şarkı silinsin mi?" : "Şarkı silinsin mi?",
                                isPresented: Binding(get: { enabled && ui.showDeleteConfirm }, set: { ui.showDeleteConfirm = $0 }),
                                titleVisibility: .visible) {
                Button("Cihazdan Sil", role: .destructive) {
                    library.delete(Set(ui.songsToDelete.map { $0.id }))
                    ui.songsToDelete = []
                }
                Button("Vazgeç", role: .cancel) { ui.songsToDelete = [] }
            } message: {
                Text("Dosya cihazdan kalıcı olarak silinecek.")
            }
    }
}

extension UIState.PlaylistTarget: Equatable {
    static func == (lhs: UIState.PlaylistTarget, rhs: UIState.PlaylistTarget) -> Bool { lhs.id == rhs.id }
}

struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
