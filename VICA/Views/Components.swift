import SwiftUI

struct ArtworkView: View {
    let fileName: String?
    var size: CGFloat? = nil
    var cornerRadius: CGFloat = 8
    var seed: String = ""

    var body: some View {
        Color.clear
            .aspectRatio(1, contentMode: .fit)
            .frame(width: size, height: size)
            .overlay(artwork)
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    }

    @ViewBuilder
    private var artwork: some View {
        Group {
            if let image = ArtworkCache.shared.image(for: fileName) {
                Image(uiImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            } else {
                ZStack {
                    LinearGradient(colors: placeholderColors, startPoint: .topLeading, endPoint: .bottomTrailing)
                    Image(systemName: "music.note")
                        .resizable()
                        .scaledToFit()
                        .foregroundColor(.white.opacity(0.85))
                        .padding((size ?? 120) * 0.28)
                }
            }
        }
    }

    private var placeholderColors: [Color] {
        let palettes: [[Color]] = [
            [Color(red: 0.49, green: 0.23, blue: 0.93), Color(red: 0.96, green: 0.27, blue: 0.53)],
            [Color(red: 0.13, green: 0.55, blue: 0.95), Color(red: 0.36, green: 0.85, blue: 0.80)],
            [Color(red: 0.98, green: 0.55, blue: 0.20), Color(red: 0.93, green: 0.25, blue: 0.36)],
            [Color(red: 0.20, green: 0.75, blue: 0.45), Color(red: 0.10, green: 0.45, blue: 0.70)],
            [Color(red: 0.35, green: 0.30, blue: 0.45), Color(red: 0.60, green: 0.45, blue: 0.75)]
        ]
        let hash = seed.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0x7fffffff }
        return palettes[hash % palettes.count]
    }
}

struct NowPlayingBars: View {
    let animating: Bool
    @State private var phase = false

    var body: some View {
        HStack(alignment: .bottom, spacing: 2) {
            ForEach(0..<3, id: \.self) { i in
                RoundedRectangle(cornerRadius: 1)
                    .fill(Color.accentColor)
                    .frame(width: 3, height: barHeight(i))
                    .animation(barAnimation(i), value: phase)
            }
        }
        .frame(width: 14, height: 14, alignment: .bottom)
        .onAppear { phase = true }
    }

    private static let high: [CGFloat] = [12, 6, 10]
    private static let low: [CGFloat] = [5, 11, 7]
    private static let speeds: [Double] = [0.45, 0.35, 0.5]

    private func barHeight(_ i: Int) -> CGFloat {
        (phase && animating) ? NowPlayingBars.high[i] : NowPlayingBars.low[i]
    }

    private func barAnimation(_ i: Int) -> Animation {
        animating ? Animation.easeInOut(duration: NowPlayingBars.speeds[i]).repeatForever(autoreverses: true) : Animation.default
    }
}

struct SongRow: View {
    let song: Song
    var showArtwork = true
    var index: Int? = nil
    var playlistContext: UUID? = nil
    @EnvironmentObject var player: AudioPlayer

    var body: some View {
        let isCurrent = player.currentSong?.id == song.id
        HStack(spacing: 12) {
            if let index = index {
                Text("\(index)")
                    .font(.subheadline.monospacedDigit())
                    .foregroundColor(.secondary)
                    .frame(width: 24)
            }
            if showArtwork {
                ZStack {
                    ArtworkView(fileName: song.artworkFile, size: 48, cornerRadius: 6, seed: song.title)
                    if isCurrent {
                        RoundedRectangle(cornerRadius: 6).fill(Color.black.opacity(0.45)).frame(width: 48, height: 48)
                        NowPlayingBars(animating: player.isPlaying)
                    }
                }
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(song.title)
                    .font(.body.weight(isCurrent ? .semibold : .regular))
                    .foregroundColor(isCurrent ? .accentColor : .primary)
                    .lineLimit(1)
                HStack(spacing: 4) {
                    if song.source == .youtube {
                        Image(systemName: "play.rectangle.fill")
                            .font(.caption2)
                            .foregroundColor(.red)
                    } else if song.source == .directURL {
                        Image(systemName: "link")
                            .font(.caption2)
                            .foregroundColor(.blue)
                    }
                    Text("\(song.artist) • \(Formatters.time(song.duration))")
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 4)
            if song.isFavorite {
                Image(systemName: "heart.fill")
                    .font(.caption)
                    .foregroundColor(.accentColor)
            }
            Menu {
                SongMenuItems(song: song, playlistContext: playlistContext)
            } label: {
                Image(systemName: "ellipsis")
                    .font(.body.weight(.semibold))
                    .foregroundColor(.secondary)
                    .frame(width: 32, height: 40)
                    .contentShape(Rectangle())
            }
        }
        .contentShape(Rectangle())
    }
}

struct SongMenuItems: View {
    let song: Song
    var playlistContext: UUID? = nil
    @EnvironmentObject var player: AudioPlayer
    @EnvironmentObject var library: LibraryStore
    @EnvironmentObject var ui: UIState

    var body: some View {
        Button { player.play(songs: [song]) } label: { Label("Çal", systemImage: "play.fill") }
        Button { player.startSongRadio(seed: song) } label: { Label("Şarkı Radyosu Başlat", systemImage: "dot.radiowaves.left.and.right") }
        Button { player.playNext(song) } label: { Label("Sıradaki Olarak Çal", systemImage: "text.insert") }
        Button { player.addToQueue([song]) } label: { Label("Sıraya Ekle", systemImage: "text.append") }
        Divider()
        Button { library.toggleFavorite(song.id) } label: {
            Label(song.isFavorite ? "Favorilerden Çıkar" : "Favorilere Ekle", systemImage: song.isFavorite ? "heart.slash" : "heart")
        }
        Button { ui.addToPlaylist([song]) } label: { Label("Çalma Listesine Ekle", systemImage: "text.badge.plus") }
        if let pid = playlistContext {
            Button(role: .destructive) {
                library.removeSong(song.id, fromPlaylist: pid)
            } label: {
                Label("Bu Listeden Çıkar", systemImage: "minus.circle")
            }
        }
        Button { ui.songToEdit = song } label: { Label("Bilgileri Düzenle", systemImage: "pencil") }
        Button { ui.share(song) } label: { Label("Paylaş", systemImage: "square.and.arrow.up") }
        Divider()
        Button(role: .destructive) { ui.confirmDelete([song]) } label: { Label("Cihazdan Sil", systemImage: "trash") }
    }
}

struct PlayShuffleButtons: View {
    let songs: [Song]
    @EnvironmentObject var player: AudioPlayer

    var body: some View {
        HStack(spacing: 12) {
            Button {
                if player.shuffleEnabled { player.toggleShuffle() }
                player.play(songs: songs)
            } label: {
                Label("Çal", systemImage: "play.fill")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .background(RoundedRectangle(cornerRadius: 12).fill(Color.accentColor))
                    .foregroundColor(.white)
            }
            Button {
                player.shufflePlay(songs)
            } label: {
                Label("Karıştır", systemImage: "shuffle")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .background(RoundedRectangle(cornerRadius: 12).fill(Color.accentColor.opacity(0.15)))
                    .foregroundColor(.accentColor)
            }
        }
        .buttonStyle(.plain)
        .disabled(songs.isEmpty)
        .opacity(songs.isEmpty ? 0.5 : 1)
    }
}

struct EmptyStateView: View {
    let icon: String
    let title: String
    let message: String

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 52))
                .foregroundColor(.accentColor)
            Text(title)
                .font(.title3.bold())
            Text(message)
                .font(.subheadline)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(32)
        .frame(maxWidth: .infinity)
    }
}

struct SwipeActionsModifier: ViewModifier {
    let song: Song
    @EnvironmentObject var player: AudioPlayer
    @EnvironmentObject var library: LibraryStore

    func body(content: Content) -> some View {
        content
            .swipeActions(edge: .leading, allowsFullSwipe: true) {
                Button { player.playNext(song) } label: { Label("Sıradaki", systemImage: "text.insert") }
                    .tint(.orange)
                Button { player.addToQueue([song]) } label: { Label("Sıraya", systemImage: "text.append") }
                    .tint(.blue)
            }
            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                Button { library.toggleFavorite(song.id) } label: {
                    Label("Favori", systemImage: song.isFavorite ? "heart.slash.fill" : "heart.fill")
                }
                .tint(.pink)
            }
    }
}

extension View {
    func songSwipeActions(_ song: Song) -> some View {
        modifier(SwipeActionsModifier(song: song))
    }
}
