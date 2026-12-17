import SwiftUI

struct MiniPlayerView: View {
    @EnvironmentObject var player: AudioPlayer
    @EnvironmentObject var ui: UIState
    @ObservedObject private var clock = AudioPlayer.shared.clock

    var body: some View {
        if let song = player.currentSong {
            VStack(spacing: 0) {
                GeometryReader { geo in
                    let pct = player.duration > 0 ? min(max(clock.time / player.duration, 0), 1) : 0
                    ZStack(alignment: .leading) {
                        Color.primary.opacity(0.1)
                        Color.accentColor.frame(width: geo.size.width * CGFloat(pct))
                    }
                }
                .frame(height: 2.5)

                HStack(spacing: 12) {
                    ArtworkView(fileName: song.artworkFile, size: 44, cornerRadius: 8, seed: song.title)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(song.title)
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                        Text(song.artist)
                            .font(.caption)
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 4)
                    Button { player.togglePlayPause() } label: {
                        Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                            .font(.title3)
                            .frame(width: 38, height: 38)
                            .contentShape(Rectangle())
                    }
                    Button { player.next() } label: {
                        Image(systemName: "forward.fill")
                            .font(.body)
                            .frame(width: 34, height: 38)
                            .contentShape(Rectangle())
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
            }
            .background(.ultraThinMaterial)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Color.primary.opacity(0.08)))
            .shadow(color: .black.opacity(0.22), radius: 10, y: 4)
            .onTapGesture {
                ui.showPlayer = true
            }
            .gesture(
                DragGesture(minimumDistance: 30)
                    .onEnded { value in
                        if value.translation.width < -50 {
                            player.next()
                        } else if value.translation.width > 50 {
                            player.previous()
                        } else if value.translation.height < -40 {
                            ui.showPlayer = true
                        }
                    }
            )
        }
    }
}
