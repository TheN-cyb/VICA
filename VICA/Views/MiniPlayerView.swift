import SwiftUI

/// Isolated 2.5pt progress bar so `MiniPlayerView` never re-renders while scrolling lists.
private struct MiniPlayerProgressLine: View {
    let duration: Double
    @ObservedObject private var clock = AudioPlayer.shared.clock

    var body: some View {
        GeometryReader { geo in
            let pct = duration > 0 ? min(max(clock.time / duration, 0), 1) : 0
            ZStack(alignment: .leading) {
                Color.primary.opacity(0.10)
                Color.accentColor
                    .frame(width: geo.size.width * CGFloat(pct))
            }
        }
        .frame(height: 2.5)
    }
}

struct MiniPlayerView: View {
    @EnvironmentObject var player: AudioPlayer
    @EnvironmentObject var library: LibraryStore
    @EnvironmentObject var ui: UIState

    var body: some View {
        if let song = player.currentSong {
            VStack(spacing: 0) {
                MiniPlayerProgressLine(duration: player.duration)

                HStack(spacing: 12) {
                    ArtworkView(fileName: song.artworkFile, size: 44, cornerRadius: 9, seed: song.title)

                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 5) {
                            Text(song.title)
                                .font(.subheadline.weight(.semibold))
                                .lineLimit(1)
                            if player.isEightDEffectivelyActive || player.cinemaModeEnabled {
                                Text(player.cinemaModeEnabled ? "SİNEMA" : "8D")
                                    .font(.system(size: 8, weight: .heavy))
                                    .foregroundColor(.accentColor)
                                    .padding(.horizontal, 4)
                                    .padding(.vertical, 1.5)
                                    .background(Capsule().fill(Color.accentColor.opacity(0.16)))
                            }
                        }
                        Text(song.artist)
                            .font(.caption)
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                    }

                    Spacer(minLength: 4)

                    Button {
                        library.toggleFavorite(song.id)
                    } label: {
                        Image(systemName: song.isFavorite ? "heart.fill" : "heart")
                            .font(.subheadline.weight(.semibold))
                            .foregroundColor(song.isFavorite ? .accentColor : .secondary)
                            .frame(width: 34, height: 40)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    Button {
                        player.togglePlayPause()
                    } label: {
                        Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                            .font(.title3)
                            .foregroundColor(.primary)
                            .frame(width: 38, height: 40)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    Button {
                        player.next()
                    } label: {
                        Image(systemName: "forward.fill")
                            .font(.subheadline.weight(.semibold))
                            .foregroundColor(.primary)
                            .frame(width: 34, height: 40)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
            }
            // Opaque elevated surface avoids continuous GPU backdrop-blur overdraw lag on iOS 15 lists
            .background(Color(UIColor.secondarySystemGroupedBackground).opacity(0.98))
            .clipShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 15, style: .continuous)
                    .stroke(Color.primary.opacity(0.10), lineWidth: 1)
            )
            .shadow(color: .black.opacity(0.24), radius: 10, y: 4)
            .contentShape(Rectangle())
            .onTapGesture {
                ui.showPlayer = true
            }
            .gesture(
                DragGesture(minimumDistance: 32)
                    .onEnded { value in
                        if value.translation.width < -50 {
                            player.next()
                        } else if value.translation.width > 50 {
                            player.previous()
                        } else if value.translation.height < -35 {
                            ui.showPlayer = true
                        }
                    }
            )
        }
    }
}
