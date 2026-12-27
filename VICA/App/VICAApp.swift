import SwiftUI
import UIKit

/// Locks the music app to Portrait everywhere except when CinemaVideoPlayerView enables Landscape.
final class AppOrientationDelegate: NSObject, UIApplicationDelegate {
    static var orientationMask: UIInterfaceOrientationMask = .portrait

    func application(_ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        AppOrientationDelegate.orientationMask
    }
}

@main
struct VICAApp: App {
    @UIApplicationDelegateAdaptor(AppOrientationDelegate.self) private var appDelegate
    @StateObject private var library = LibraryStore.shared
    @StateObject private var player = AudioPlayer.shared
    @StateObject private var downloads = DownloadManager.shared
    @StateObject private var ui = UIState()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(library)
                .environmentObject(player)
                .environmentObject(downloads)
                .environmentObject(ui)
                .themed()
                .onOpenURL { url in
                    if url.isFileURL {
                        let ext = url.pathExtension.lowercased()
                        if ext == "mov" || ext == "m4v" {
                            ui.openCinemaVideo(url)
                        } else {
                            library.importOpenedURL(url)
                        }
                    } else if let id = YouTubeBrowserModel.extractVideoID(from: url.absoluteString) {
                        downloads.download(videoID: id, pageTitle: nil)
                        ui.selectedTab = .downloads
                    } else if let direct = YouTubeBrowserModel.extractDirectAudioURL(from: url.absoluteString) {
                        downloads.downloadDirectAudio(url: direct)
                        ui.selectedTab = .downloads
                    }
                }
                .onAppear {
                    FileLocations.cleanTempDirectory()
                    library.scanDocuments()
                }
        }
        .onChange(of: scenePhase) { phase in
            switch phase {
            case .active:
                library.scanDocuments()
            case .background:
                player.savePlaybackState()
                YouTubeBrowserModel.pauseMediaIfLoaded()
            default:
                break
            }
        }
    }
}

final class UIState: ObservableObject {
    @Published var selectedTab: Tab = .library
    @Published var showPlayer = false
    @Published var songToEdit: Song?
    @Published var playlistTarget: PlaylistTarget?
    @Published var songsToDelete: [Song] = []
    @Published var showDeleteConfirm = false
    @Published var shareURL: ShareItem?
    @Published var showVideoPicker = false
    @Published var activeCinemaVideo: CinemaVideoItem?

    enum Tab: Hashable {
        case library, search, youtube, downloads, settings
    }

    struct PlaylistTarget: Identifiable {
        let id = UUID()
        let songs: [Song]
    }

    struct ShareItem: Identifiable {
        let id = UUID()
        let url: URL
    }

    struct CinemaVideoItem: Identifiable, Equatable {
        let id = UUID()
        let url: URL
    }

    func addToPlaylist(_ songs: [Song]) {
        playlistTarget = PlaylistTarget(songs: songs)
    }

    func confirmDelete(_ songs: [Song]) {
        songsToDelete = songs
        showDeleteConfirm = true
    }

    func share(_ song: Song) {
        shareURL = ShareItem(url: song.fileURL)
    }

    func requestVideoPicker() {
        if showPlayer {
            showPlayer = false
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                self.showVideoPicker = true
            }
        } else {
            showVideoPicker = true
        }
    }

    func openCinemaVideo(_ url: URL) {
        if showPlayer {
            showPlayer = false
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                self.activeCinemaVideo = CinemaVideoItem(url: url)
            }
        } else {
            activeCinemaVideo = CinemaVideoItem(url: url)
        }
    }
}

// MARK: - Theme

enum AppTheme {
    static let colors: [(name: String, color: Color)] = [
        ("Pembe", Color(red: 0.96, green: 0.27, blue: 0.53)),
        ("Mor", Color(red: 0.55, green: 0.36, blue: 0.96)),
        ("Mavi", Color(red: 0.20, green: 0.55, blue: 1.0)),
        ("Turkuaz", Color(red: 0.10, green: 0.78, blue: 0.76)),
        ("Yeşil", Color(red: 0.20, green: 0.80, blue: 0.40)),
        ("Turuncu", Color(red: 1.0, green: 0.58, blue: 0.15)),
        ("Kırmızı", Color(red: 0.95, green: 0.23, blue: 0.23)),
        ("Altın", Color(red: 0.92, green: 0.75, blue: 0.25))
    ]

    static func color(_ index: Int) -> Color {
        colors.indices.contains(index) ? colors[index].color : colors[0].color
    }
}

struct ThemedModifier: ViewModifier {
    @AppStorage("accentIndex") private var accentIndex = 0
    @AppStorage("appearance") private var appearance = 1

    func body(content: Content) -> some View {
        content
            .accentColor(AppTheme.color(accentIndex))
            .tint(AppTheme.color(accentIndex))
            .preferredColorScheme(appearance == 1 ? .dark : (appearance == 2 ? .light : nil))
    }
}

extension View {
    func themed() -> some View {
        modifier(ThemedModifier())
    }
}
