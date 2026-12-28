import SwiftUI
import UIKit

// MARK: - Recap Data Computation

struct RecapRankedSong: Identifiable {
    let id: UUID
    let title: String
    let artist: String
    let artworkFile: String?
    let song: Song?
    let playCount: Int
    let minutes: Int
    let ratio: Double
}

struct RecapRankedArtist: Identifiable {
    var id: String { name }
    let name: String
    let artworkFile: String?
    let playCount: Int
    let minutes: Int
    let ratio: Double
}

struct RecapRankedAlbum: Identifiable {
    var id: String { title + "|" + artist }
    let title: String
    let artist: String
    let artworkFile: String?
    let minutes: Int
}

struct RecapActivityBin: Identifiable {
    let id: Int
    let label: String
    let minutes: Double
    let normalized: Double
}

struct RecapSnapshot {
    let periodTitle: String
    let periodSubtitle: String
    let totalMinutes: Int
    let totalPlays: Int
    let uniqueSongs: Int
    let uniqueArtists: Int
    let activeDays: Int
    let listenerPersonaTitle: String
    let listenerPersonaDesc: String
    let listenerPersonaIcon: String
    let topSongs: [RecapRankedSong]
    let topArtists: [RecapRankedArtist]
    let topAlbums: [RecapRankedAlbum]
    let activityBins: [RecapActivityBin]
    let playableTopSongs: [Song]
}

enum RecapEngine {
    static func build(period: RecapPeriod, events: [ListeningEvent], songs: [Song], referenceDate: Date = Date()) -> RecapSnapshot {
        let cal = Calendar.current
        let songMap = Dictionary(uniqueKeysWithValues: songs.map { ($0.id, $0) })
        let year = cal.component(.year, from: referenceDate)
        let month = cal.component(.month, from: referenceDate)

        let monthFormatter = DateFormatter()
        monthFormatter.locale = Locale(identifier: "tr_TR")
        monthFormatter.dateFormat = "LLLL yyyy"
        let monthLabel = monthFormatter.string(from: referenceDate).capitalized

        let filtered = events.filter { ev in
            let y = cal.component(.year, from: ev.timestamp)
            if period == .yearly {
                return y == year
            } else {
                let m = cal.component(.month, from: ev.timestamp)
                return y == year && m == month
            }
        }

        var totalSeconds: Double = 0
        var totalPlays: Int = 0
        var songStats: [UUID: (title: String, artist: String, plays: Int, sec: Double)] = [:]
        var artistStats: [String: (plays: Int, sec: Double)] = [:]
        var albumStats: [String: (title: String, artist: String, sec: Double)] = [:]
        var daySet = Set<String>()
        var hourBuckets = [Double](repeating: 0, count: 24)

        let dayKeyFmt = DateFormatter()
        dayKeyFmt.dateFormat = "yyyy-MM-dd"

        for ev in filtered {
            let contributedSec = ev.seconds > 0
                ? ev.seconds
                : (ev.isPlayTrigger ? min(max(songMap[ev.songID]?.duration ?? 180, 60), 240) * 0.35 : 0)
            totalSeconds += contributedSec
            if ev.isPlayTrigger { totalPlays += 1 }

            daySet.insert(dayKeyFmt.string(from: ev.timestamp))
            let hr = min(max(cal.component(.hour, from: ev.timestamp), 0), 23)
            hourBuckets[hr] += max(contributedSec, 30)

            let liveSong = songMap[ev.songID]
            let title = liveSong?.title ?? ev.title
            let artist = liveSong?.artist ?? ev.artist
            let album = liveSong?.album ?? ev.album

            var sEntry = songStats[ev.songID] ?? (title, artist, 0, 0)
            if ev.isPlayTrigger { sEntry.plays += 1 }
            sEntry.sec += contributedSec
            songStats[ev.songID] = sEntry

            if !artist.isEmpty {
                var aEntry = artistStats[artist] ?? (0, 0)
                if ev.isPlayTrigger { aEntry.plays += 1 }
                aEntry.sec += contributedSec
                artistStats[artist] = aEntry
            }

            if !album.isEmpty && album != "Bilinmeyen Albüm" {
                let key = album + "|" + artist
                var alEntry = albumStats[key] ?? (album, artist, 0)
                alEntry.sec += contributedSec
                albumStats[key] = alEntry
            }
        }

        // Top Songs
        let sortedSongs = songStats.sorted {
            if abs($0.value.sec - $1.value.sec) > 20 { return $0.value.sec > $1.value.sec }
            return $0.value.plays > $1.value.plays
        }
        let maxSongSec = max(sortedSongs.first?.value.sec ?? 1, 1)
        let topSongs: [RecapRankedSong] = sortedSongs.prefix(5).map { id, val in
            let s = songMap[id]
            return RecapRankedSong(
                id: id,
                title: val.title,
                artist: val.artist,
                artworkFile: s?.artworkFile,
                song: s,
                playCount: max(val.plays, 1),
                minutes: max(1, Int((val.sec / 60.0).rounded())),
                ratio: min(1.0, max(0.12, val.sec / maxSongSec))
            )
        }

        let playableTop = sortedSongs.prefix(25).compactMap { songMap[$0.key] }

        // Top Artists
        let sortedArtists = artistStats.sorted {
            if abs($0.value.sec - $1.value.sec) > 20 { return $0.value.sec > $1.value.sec }
            return $0.value.plays > $1.value.plays
        }
        let maxArtistSec = max(sortedArtists.first?.value.sec ?? 1, 1)
        let topArtists: [RecapRankedArtist] = sortedArtists.prefix(5).map { name, val in
            let art = songs.first(where: { $0.artist == name && $0.artworkFile != nil })?.artworkFile
            return RecapRankedArtist(
                name: name,
                artworkFile: art,
                playCount: max(val.plays, 1),
                minutes: max(1, Int((val.sec / 60.0).rounded())),
                ratio: min(1.0, max(0.14, val.sec / maxArtistSec))
            )
        }

        // Top Albums
        let topAlbums: [RecapRankedAlbum] = albumStats.values
            .sorted { $0.sec > $1.sec }
            .prefix(3)
            .map { val in
                let art = songs.first(where: { $0.album == val.title && $0.artworkFile != nil })?.artworkFile
                return RecapRankedAlbum(
                    title: val.title,
                    artist: val.artist,
                    artworkFile: art,
                    minutes: max(1, Int((val.sec / 60.0).rounded()))
                )
            }

        // Time-of-day Persona
        let nightEnergy = hourBuckets[22] + hourBuckets[23] + hourBuckets[0] + hourBuckets[1] + hourBuckets[2] + hourBuckets[3] + hourBuckets[4]
        let morningEnergy = hourBuckets[5] + hourBuckets[6] + hourBuckets[7] + hourBuckets[8] + hourBuckets[9] + hourBuckets[10] + hourBuckets[11]
        let afternoonEnergy = hourBuckets[12] + hourBuckets[13] + hourBuckets[14] + hourBuckets[15] + hourBuckets[16] + hourBuckets[17]
        let eveningEnergy = hourBuckets[18] + hourBuckets[19] + hourBuckets[20] + hourBuckets[21]

        let persona: (String, String, String)
        let peak = max(nightEnergy, morningEnergy, afternoonEnergy, eveningEnergy)
        if peak <= 0 {
            persona = ("Müzik Kaşifi", "Dinledikçe kişisel ses karakterin burada şekillenecek.", "sparkles")
        } else if peak == nightEnergy {
            persona = ("Gece Frekansı", "En derin dinlemelerini gece saatlerinde yapıyorsun.", "moon.stars.fill")
        } else if peak == morningEnergy {
            persona = ("Sabah Enerjisi", "Güne yüksek ritim ve müzikle başlamayı seviyorsun.", "sun.max.fill")
        } else if peak == eveningEnergy {
            persona = ("Akşam Sahnesi", "Günün yorgunluğunu akşam müzik seanslarıyla atıyorsun.", "sunset.fill")
        } else {
            persona = ("Gün Boyu Ritim", "Odaklanırken ve hareket halindeyken müzik hep yanında.", "headphones")
        }

        // Activity Histogram Bins (12 months for Yearly, 4 weeks / time blocks for Monthly)
        var bins: [RecapActivityBin] = []
        if period == .yearly {
            let shortMonths = ["Oca", "Şub", "Mar", "Nis", "May", "Haz", "Tem", "Ağu", "Eyl", "Eki", "Kas", "Ara"]
            var mSec = [Double](repeating: 0, count: 12)
            for ev in filtered {
                let idx = min(max(cal.component(.month, from: ev.timestamp) - 1, 0), 11)
                let cSec = ev.seconds > 0 ? ev.seconds : (ev.isPlayTrigger ? 60 : 0)
                mSec[idx] += cSec / 60.0
            }
            let maxM = max(mSec.max() ?? 1, 1)
            for i in 0..<12 {
                bins.append(RecapActivityBin(id: i, label: shortMonths[i], minutes: mSec[i], normalized: max(0.08, mSec[i] / maxM)))
            }
        } else {
            let slotNames = ["Gece", "Sabah", "Öğle", "İkindi", "Akşam", "Gece Y."]
            let slotVals = [
                (hourBuckets[0] + hourBuckets[1] + hourBuckets[2] + hourBuckets[3]) / 60.0,
                (hourBuckets[6] + hourBuckets[7] + hourBuckets[8] + hourBuckets[9] + hourBuckets[10]) / 60.0,
                (hourBuckets[11] + hourBuckets[12] + hourBuckets[13] + hourBuckets[14]) / 60.0,
                (hourBuckets[15] + hourBuckets[16] + hourBuckets[17]) / 60.0,
                (hourBuckets[18] + hourBuckets[19] + hourBuckets[20] + hourBuckets[21]) / 60.0,
                (hourBuckets[22] + hourBuckets[23] + hourBuckets[4] + hourBuckets[5]) / 60.0
            ]
            let maxS = max(slotVals.max() ?? 1, 1)
            for i in 0..<slotNames.count {
                bins.append(RecapActivityBin(id: i, label: slotNames[i], minutes: slotVals[i], normalized: max(0.08, slotVals[i] / maxS)))
            }
        }

        return RecapSnapshot(
            periodTitle: period == .monthly ? monthLabel : "\(year) Yıllık Özet",
            periodSubtitle: period == .monthly ? "VICA AYLIK SES KAPSÜLÜ" : "VICA WRAPPED • YILLIK ÖZET",
            totalMinutes: Int((totalSeconds / 60.0).rounded()),
            totalPlays: max(totalPlays, topSongs.reduce(0) { $0 + $1.playCount }),
            uniqueSongs: songStats.count,
            uniqueArtists: artistStats.count,
            activeDays: daySet.count,
            listenerPersonaTitle: persona.0,
            listenerPersonaDesc: persona.1,
            listenerPersonaIcon: persona.2,
            topSongs: topSongs,
            topArtists: topArtists,
            topAlbums: topAlbums,
            activityBins: bins,
            playableTopSongs: playableTop
        )
    }
}

// MARK: - Editorial Spotify-Wrapped / Replay Recap View (iOS 15.0+, 60 FPS)

struct RecapView: View {
    @EnvironmentObject var library: LibraryStore
    @EnvironmentObject var player: AudioPlayer
    @Environment(\.dismiss) private var dismiss

    @State private var period: RecapPeriod = .monthly
    @State private var shareImageItem: ShareImageWrapper?

    private struct ShareImageWrapper: Identifiable {
        let id = UUID()
        let url: URL
    }

    var body: some View {
        let snap = RecapEngine.build(period: period, events: library.listeningEvents, songs: library.songs)

        NavigationView {
            ScrollView(showsIndicators: false) {
                VStack(spacing: 18) {
                    // Period Selector
                    Picker("Dönem", selection: $period) {
                        ForEach(RecapPeriod.allCases) { p in
                            Text(p.rawValue).tag(p)
                        }
                    }
                    .pickerStyle(.segmented)
                    .padding(.top, 4)

                    // Hero Summary Card
                    heroCard(snap)

                    // Action Buttons (Play Top Mix & Save as Playlist & Share Card)
                    if !snap.playableTopSongs.isEmpty {
                        HStack(spacing: 10) {
                            Button {
                                player.play(songs: snap.playableTopSongs, startAt: 0)
                                Haptics.medium()
                                dismiss()
                            } label: {
                                Label("Özetini Çal", systemImage: "play.fill")
                                    .font(.subheadline.weight(.bold))
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 12)
                                    .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.accentColor))
                                    .foregroundColor(.white)
                            }
                            .buttonStyle(.plain)

                            Button {
                                let name = "VICA \(snap.periodTitle)"
                                let pl = library.ensurePlaylist(named: name)
                                library.add(snap.playableTopSongs.map { $0.id }, to: pl.id, silent: true)
                                Haptics.success()
                                library.showToast("\"\(name)\" listelere kaydedildi")
                            } label: {
                                Label("Listeye Kaydet", systemImage: "plus.square.on.square")
                                    .font(.subheadline.weight(.semibold))
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 12)
                                    .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.white.opacity(0.09)))
                                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Color.white.opacity(0.12), lineWidth: 1))
                                    .foregroundColor(.primary)
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    // Listener Persona Card
                    personaCard(snap)

                    // Rhythm & Monthly/Hourly Activity Bar Chart
                    if snap.totalMinutes > 0 {
                        activityChartCard(snap)
                    }

                    // Top Songs Card
                    if !snap.topSongs.isEmpty {
                        topSongsCard(snap)
                    }

                    // Top Artists Card
                    if !snap.topArtists.isEmpty {
                        topArtistsCard(snap)
                    }

                    // Top Albums Card
                    if !snap.topAlbums.isEmpty {
                        topAlbumsCard(snap)
                    }

                    if snap.topSongs.isEmpty {
                        EmptyStateView(
                            icon: "waveform.path.ecg",
                            title: "Henüz bu dönemde dinleme yok",
                            message: "Müzik dinledikçe aylık ve yıllık ses kapsülün otomatik olarak burada oluşur."
                        )
                        .padding(.vertical, 20)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 28)
            }
            .background(Color(UIColor.systemGroupedBackground).ignoresSafeArea())
            .navigationTitle("Ses Özeti")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    if snap.totalMinutes > 0 {
                        Button {
                            exportShareCard(snap)
                        } label: {
                            Image(systemName: "square.and.arrow.up")
                        }
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Kapat") { dismiss() }
                }
            }
            .sheet(item: $shareImageItem) { item in
                ShareSheet(items: [item.url])
            }
        }
    }

    // MARK: - Cards

    private func heroCard(_ snap: RecapSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                Text(snap.periodSubtitle)
                    .font(.caption2.weight(.heavy))
                    .tracking(1.4)
                    .foregroundColor(.white.opacity(0.75))
                Spacer()
                Text(snap.periodTitle)
                    .font(.caption.weight(.semibold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(Color.white.opacity(0.16)))
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("\(snap.totalMinutes)")
                        .font(.system(size: 52, weight: .heavy, design: .rounded))
                        .foregroundColor(.white)
                    Text("dakika")
                        .font(.title3.weight(.semibold))
                        .foregroundColor(.white.opacity(0.82))
                }
                if snap.totalMinutes >= 60 {
                    Text("Yaklaşık \(String(format: "%.1f", Double(snap.totalMinutes) / 60.0)) saat kesintisiz müzik keyfi")
                        .font(.caption)
                        .foregroundColor(.white.opacity(0.72))
                } else {
                    Text("Kişisel dinleme istatistiklerin gerçek zamanlı güncellenir")
                        .font(.caption)
                        .foregroundColor(.white.opacity(0.72))
                }
            }

            HStack(spacing: 10) {
                statPill(value: "\(snap.totalPlays)", label: "Çalma")
                statPill(value: "\(snap.uniqueSongs)", label: "Farklı Şarkı")
                statPill(value: "\(snap.uniqueArtists)", label: "Sanatçı")
                statPill(value: "\(max(snap.activeDays, snap.totalMinutes > 0 ? 1 : 0))", label: "Aktif Gün")
            }
        }
        .padding(20)
        .background(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: period == .monthly
                            ? [Color(red: 0.14, green: 0.11, blue: 0.34), Color(red: 0.56, green: 0.15, blue: 0.42)]
                            : [Color(red: 0.10, green: 0.22, blue: 0.38), Color(red: 0.14, green: 0.54, blue: 0.48)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .stroke(Color.white.opacity(0.16), lineWidth: 1)
                )
        )
        .shadow(color: .black.opacity(0.22), radius: 12, y: 6)
    }

    private func statPill(value: String, label: String) -> some View {
        VStack(spacing: 2) {
            Text(value)
                .font(.headline.monospacedDigit())
                .foregroundColor(.white)
            Text(label)
                .font(.system(size: 10, weight: .medium))
                .foregroundColor(.white.opacity(0.72))
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 9)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.black.opacity(0.24)))
    }

    private func personaCard(_ snap: RecapSnapshot) -> some View {
        HStack(spacing: 14) {
            Image(systemName: snap.listenerPersonaIcon)
                .font(.title2.weight(.bold))
                .foregroundColor(.accentColor)
                .frame(width: 46, height: 46)
                .background(Circle().fill(Color.accentColor.opacity(0.15)))

            VStack(alignment: .leading, spacing: 3) {
                Text("Dinleme Karakterin • \(snap.listenerPersonaTitle)")
                    .font(.subheadline.weight(.bold))
                Text(snap.listenerPersonaDesc)
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color(UIColor.secondarySystemGroupedBackground))
        )
    }

    private func activityChartCard(_ snap: RecapSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(period == .yearly ? "Aylara Göre Dinleme Dağılımı" : "Günün Saatlerine Göre Ritmin")
                .font(.subheadline.weight(.bold))

            HStack(alignment: .bottom, spacing: period == .yearly ? 6 : 12) {
                ForEach(snap.activityBins) { bin in
                    VStack(spacing: 6) {
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: [Color.accentColor, Color.accentColor.opacity(0.45)],
                                    startPoint: .top,
                                    endPoint: .bottom
                                )
                            )
                            .frame(height: max(8, CGFloat(bin.normalized) * 86))

                        Text(bin.label)
                            .font(.system(size: 10, weight: .medium))
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .frame(height: 112, alignment: .bottom)
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color(UIColor.secondarySystemGroupedBackground))
        )
    }

    private func topSongsCard(_ snap: RecapSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("En Çok Dinlediğin Şarkılar")
                    .font(.subheadline.weight(.bold))
                Spacer()
                Text("Top \(snap.topSongs.count)")
                    .font(.caption.weight(.semibold))
                    .foregroundColor(.accentColor)
            }

            ForEach(Array(snap.topSongs.enumerated()), id: \.element.id) { idx, item in
                Button {
                    if let s = item.song {
                        player.play(song: s, in: snap.playableTopSongs)
                        Haptics.light()
                    }
                } label: {
                    HStack(spacing: 12) {
                        Text("\(idx + 1)")
                            .font(.subheadline.monospacedDigit().weight(.heavy))
                            .foregroundColor(idx == 0 ? .accentColor : .secondary)
                            .frame(width: 20)

                        ArtworkView(fileName: item.artworkFile, size: 46, cornerRadius: 8, seed: item.title)

                        VStack(alignment: .leading, spacing: 3) {
                            Text(item.title)
                                .font(.subheadline.weight(.semibold))
                                .foregroundColor(.primary)
                                .lineLimit(1)
                            Text(item.artist)
                                .font(.caption)
                                .foregroundColor(.secondary)
                                .lineLimit(1)
                        }
                        Spacer()
                        VStack(alignment: .trailing, spacing: 2) {
                            Text("\(item.playCount) kez")
                                .font(.caption.monospacedDigit().weight(.bold))
                                .foregroundColor(.primary)
                            Text("\(item.minutes) dk")
                                .font(.caption2.monospacedDigit())
                                .foregroundColor(.secondary)
                        }
                    }
                }
                .buttonStyle(.plain)
            }
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color(UIColor.secondarySystemGroupedBackground))
        )
    }

    private func topArtistsCard(_ snap: RecapSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Zirvedeki Sanatçıların")
                .font(.subheadline.weight(.bold))

            ForEach(Array(snap.topArtists.enumerated()), id: \.element.id) { idx, artist in
                VStack(spacing: 6) {
                    HStack(spacing: 12) {
                        Text("\(idx + 1)")
                            .font(.subheadline.monospacedDigit().weight(.heavy))
                            .foregroundColor(idx == 0 ? .accentColor : .secondary)
                            .frame(width: 20)

                        ArtworkView(fileName: artist.artworkFile, size: 40, cornerRadius: 20, seed: artist.name)

                        Text(artist.name)
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)

                        Spacer()
                        Text("\(artist.minutes) dk • \(artist.playCount)×")
                            .font(.caption.monospacedDigit())
                            .foregroundColor(.secondary)
                    }

                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color.secondary.opacity(0.14))
                            Capsule()
                                .fill(Color.accentColor.opacity(idx == 0 ? 0.95 : 0.65))
                                .frame(width: max(18, geo.size.width * CGFloat(artist.ratio)))
                        }
                    }
                    .frame(height: 5)
                    .padding(.leading, 32)
                }
            }
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color(UIColor.secondarySystemGroupedBackground))
        )
    }

    private func topAlbumsCard(_ snap: RecapSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Öne Çıkan Albümler")
                .font(.subheadline.weight(.bold))

            ForEach(snap.topAlbums) { album in
                HStack(spacing: 12) {
                    ArtworkView(fileName: album.artworkFile, size: 44, cornerRadius: 8, seed: album.title)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(album.title)
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                        Text(album.artist)
                            .font(.caption)
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                    }
                    Spacer()
                    Text("\(album.minutes) dk")
                        .font(.caption.monospacedDigit().weight(.semibold))
                        .foregroundColor(.secondary)
                }
            }
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color(UIColor.secondarySystemGroupedBackground))
        )
    }

    // MARK: - Story-Ready PNG Recap Share Card Generator (UIGraphicsImageRenderer, iOS 15+)

    private func exportShareCard(_ snap: RecapSnapshot) {
        let size = CGSize(width: 1080, height: 1920)
        let renderer = UIGraphicsImageRenderer(size: size)
        let img = renderer.image { ctx in
            let cg = ctx.cgContext
            let colors = [
                UIColor(red: 0.08, green: 0.06, blue: 0.20, alpha: 1).cgColor,
                UIColor(red: 0.42, green: 0.11, blue: 0.34, alpha: 1).cgColor,
                UIColor(red: 0.05, green: 0.05, blue: 0.09, alpha: 1).cgColor
            ] as CFArray
            if let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0.0, 0.52, 1.0]) {
                cg.drawLinearGradient(grad, start: .zero, end: CGPoint(x: size.width, y: size.height), options: [])
            }

            let headerAttrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 34, weight: .heavy),
                .foregroundColor: UIColor.white.withAlphaComponent(0.75)
            ]
            NSString(string: snap.periodSubtitle).draw(at: CGPoint(x: 84, y: 120), withAttributes: headerAttrs)

            let titleAttrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 68, weight: .bold),
                .foregroundColor: UIColor.white
            ]
            NSString(string: snap.periodTitle).draw(at: CGPoint(x: 84, y: 175), withAttributes: titleAttrs)

            let minAttrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 150, weight: .heavy),
                .foregroundColor: UIColor.systemPink
            ]
            NSString(string: "\(snap.totalMinutes) dk").draw(at: CGPoint(x: 84, y: 300), withAttributes: minAttrs)

            let subAttrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 38, weight: .semibold),
                .foregroundColor: UIColor.white.withAlphaComponent(0.85)
            ]
            NSString(string: "\(snap.totalPlays) dinleme • \(snap.uniqueSongs) şarkı • \(snap.listenerPersonaTitle)")
                .draw(at: CGPoint(x: 84, y: 485), withAttributes: subAttrs)

            let secTitleAttrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 40, weight: .bold),
                .foregroundColor: UIColor.white.withAlphaComponent(0.9)
            ]
            NSString(string: "EN ÇOK DİNLENEN ŞARKILAR").draw(at: CGPoint(x: 84, y: 630), withAttributes: secTitleAttrs)

            var yPos: CGFloat = 710
            for (i, s) in snap.topSongs.prefix(5).enumerated() {
                let line = "\(i + 1). \(s.title) — \(s.artist) (\(s.minutes) dk)"
                let itemAttrs: [NSAttributedString.Key: Any] = [
                    .font: UIFont.systemFont(ofSize: 36, weight: i == 0 ? .bold : .medium),
                    .foregroundColor: UIColor.white
                ]
                NSString(string: line).draw(in: CGRect(x: 84, y: yPos, width: 912, height: 54), withAttributes: itemAttrs)
                yPos += 78
            }

            yPos += 60
            NSString(string: "ZİRVEDEKİ SANATÇILAR").draw(at: CGPoint(x: 84, y: yPos), withAttributes: secTitleAttrs)
            yPos += 80
            for (i, a) in snap.topArtists.prefix(5).enumerated() {
                let line = "\(i + 1). \(a.name) (\(a.minutes) dk)"
                let itemAttrs: [NSAttributedString.Key: Any] = [
                    .font: UIFont.systemFont(ofSize: 36, weight: i == 0 ? .bold : .medium),
                    .foregroundColor: UIColor.white.withAlphaComponent(0.92)
                ]
                NSString(string: line).draw(in: CGRect(x: 84, y: yPos, width: 912, height: 54), withAttributes: itemAttrs)
                yPos += 74
            }

            let footerAttrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 32, weight: .bold),
                .foregroundColor: UIColor.white.withAlphaComponent(0.55)
            ]
            NSString(string: "VICA • iOS Ses Stüdyosu").draw(at: CGPoint(x: 84, y: 1790), withAttributes: footerAttrs)
        }

        if let png = img.pngData() {
            let url = FileLocations.temp.appendingPathComponent("VICA_Ozet.png")
            try? png.write(to: url, options: .atomic)
            shareImageItem = ShareImageWrapper(url: url)
        }
    }
}
