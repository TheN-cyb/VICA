import Foundation
import AVFoundation
import Combine

struct ExtractedMetadata {
    var title: String?
    var artist: String?
    var album: String?
    var duration: Double = 0
    var artwork: Data?
}

final class LibraryStore: ObservableObject {
    static let shared = LibraryStore()

    @Published private(set) var songs: [Song] = []
    @Published private(set) var playlists: [Playlist] = []
    @Published private(set) var listeningEvents: [ListeningEvent] = []
    @Published var isBusy = false
    @Published var toast: String?

    private let songsURL = FileLocations.appSupport.appendingPathComponent("library.json")
    private let playlistsURL = FileLocations.appSupport.appendingPathComponent("playlists.json")
    private let historyURL = FileLocations.appSupport.appendingPathComponent("listening_history.json")
    private var saveWorkItem: DispatchWorkItem?
    private var historySaveWorkItem: DispatchWorkItem?
    private var isScanning = false
    private var lastScanDate: Date = .distantPast

    private init() {
        load()
        bootstrapHistoryFromExistingCountsIfNeeded()
    }

    // MARK: - Persistence

    private func load() {
        let decoder = JSONDecoder()
        if let data = try? Data(contentsOf: songsURL),
           let decoded = try? decoder.decode([Song].self, from: data) {
            songs = decoded
        }
        if let data = try? Data(contentsOf: playlistsURL),
           let decoded = try? decoder.decode([Playlist].self, from: data) {
            playlists = decoded
        }
        if let data = try? Data(contentsOf: historyURL),
           let decoded = try? decoder.decode([ListeningEvent].self, from: data) {
            listeningEvents = decoded
        }
    }

    func save() {
        saveWorkItem?.cancel()
        let songsSnapshot = songs
        let playlistsSnapshot = playlists
        let songsURL = self.songsURL
        let playlistsURL = self.playlistsURL
        let item = DispatchWorkItem {
            let encoder = JSONEncoder()
            if let data = try? encoder.encode(songsSnapshot) {
                try? data.write(to: songsURL, options: .atomic)
            }
            if let data = try? encoder.encode(playlistsSnapshot) {
                try? data.write(to: playlistsURL, options: .atomic)
            }
        }
        saveWorkItem = item
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 0.4, execute: item)
    }

    func showToast(_ message: String) {
        DispatchQueue.main.async {
            self.toast = message
        }
    }

    // MARK: - Lookup

    func song(id: UUID) -> Song? {
        songs.first(where: { $0.id == id })
    }

    func songs(for playlist: Playlist) -> [Song] {
        var dict: [UUID: Song] = [:]
        for s in songs { dict[s.id] = s }
        return playlist.songIDs.compactMap { dict[$0] }
    }

    func playlist(id: UUID) -> Playlist? {
        playlists.first(where: { $0.id == id })
    }

    var favorites: [Song] { songs.filter { $0.isFavorite }.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending } }
    var recentlyAdded: [Song] { Array(songs.sorted { $0.addedAt > $1.addedAt }.prefix(50)) }
    var recentlyPlayed: [Song] {
        Array(songs.filter { $0.lastPlayed != nil }.sorted { ($0.lastPlayed ?? .distantPast) > ($1.lastPlayed ?? .distantPast) }.prefix(50))
    }
    var mostPlayed: [Song] { Array(songs.filter { $0.playCount > 0 }.sorted { $0.playCount > $1.playCount }.prefix(50)) }
    var downloadedFromYouTube: [Song] { songs.filter { $0.source == .youtube || $0.source == .directURL }.sorted { $0.addedAt > $1.addedAt } }

    var albums: [AlbumGroup] {
        let grouped = Dictionary(grouping: songs, by: { $0.album })
        return grouped.map { name, items in
            let artistCounts = Dictionary(grouping: items, by: { $0.artist }).mapValues { $0.count }
            let artist = artistCounts.max(by: { $0.value < $1.value })?.key ?? ""
            return AlbumGroup(name: name, artist: artist, songs: items.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending })
        }
        .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    var artists: [ArtistGroup] {
        Dictionary(grouping: songs, by: { $0.artist })
            .map { ArtistGroup(name: $0.key, songs: $0.value.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }) }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    var folders: [FolderGroup] {
        Dictionary(grouping: songs, by: { $0.folderName })
            .map { FolderGroup(name: $0.key, songs: $0.value.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }) }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    var totalDuration: Double { songs.reduce(0) { $0 + $1.duration } }
    var totalPlayCount: Int { songs.reduce(0) { $0 + $1.playCount } }
    var topArtistName: String? {
        let counts = Dictionary(grouping: songs, by: { $0.artist })
            .mapValues { $0.reduce(0) { $0 + $1.playCount } }
        guard let top = counts.max(by: { $0.value < $1.value }), top.value > 0 else { return nil }
        return top.key
    }

    func search(_ query: String) -> [Song] {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return [] }
        return songs.filter {
            $0.title.localizedCaseInsensitiveContains(q) ||
            $0.artist.localizedCaseInsensitiveContains(q) ||
            $0.album.localizedCaseInsensitiveContains(q)
        }
    }

    // MARK: - Metadata

    static func extractMetadata(url: URL) -> ExtractedMetadata {
        let asset = AVURLAsset(url: url)
        var meta = ExtractedMetadata()
        let seconds = CMTimeGetSeconds(asset.duration)
        if seconds.isFinite && seconds > 0 { meta.duration = seconds }
        for item in asset.commonMetadata {
            guard let key = item.commonKey else { continue }
            switch key {
            case .commonKeyTitle:
                if let v = item.stringValue, !v.isEmpty { meta.title = v }
            case .commonKeyArtist:
                if let v = item.stringValue, !v.isEmpty { meta.artist = v }
            case .commonKeyAlbumName:
                if let v = item.stringValue, !v.isEmpty { meta.album = v }
            case .commonKeyArtwork:
                if let d = item.dataValue { meta.artwork = d }
            default:
                break
            }
        }
        if meta.duration == 0, let file = try? AVAudioFile(forReading: url) {
            meta.duration = Double(file.length) / file.processingFormat.sampleRate
        }
        return meta
    }

    /// Splits "Artist - Title" style names.
    static func splitArtistTitle(_ text: String) -> (artist: String, title: String)? {
        for sep in [" - ", " – ", " — ", " | "] {
            if let range = text.range(of: sep) {
                let artist = text[..<range.lowerBound].trimmingCharacters(in: .whitespaces)
                let title = text[range.upperBound...].trimmingCharacters(in: .whitespaces)
                if !artist.isEmpty && !title.isEmpty { return (artist, title) }
            }
        }
        return nil
    }

    static func cleanYouTubeTitle(_ title: String) -> String {
        var t = title
        let patterns = [
            "\\((official|resmi)[^)]*\\)", "\\[(official|resmi)[^\\]]*\\]",
            "\\((lyrics?|lyric video|audio|video|hd|4k|klip|sözleri)[^)]*\\)",
            "\\[(lyrics?|lyric video|audio|video|hd|4k|klip|sözleri)[^\\]]*\\]"
        ]
        for p in patterns {
            t = t.replacingOccurrences(of: p, with: "", options: [.regularExpression, .caseInsensitive])
        }
        return t.replacingOccurrences(of: "  ", with: " ").trimmingCharacters(in: .whitespaces)
    }

    static func makeSong(fileURL: URL,
                         source: SongSource = .local,
                         youtubeID: String? = nil,
                         title: String? = nil,
                         artist: String? = nil,
                         album: String? = nil,
                         artworkData: Data? = nil) -> Song {
        let meta = extractMetadata(url: fileURL)
        var finalTitle = title ?? meta.title ?? fileURL.deletingPathExtension().lastPathComponent
        var finalArtist = artist ?? meta.artist ?? ""
        if finalArtist.isEmpty, let parsed = splitArtistTitle(finalTitle) {
            finalArtist = parsed.artist
            finalTitle = parsed.title
        }
        if finalArtist.isEmpty { finalArtist = "Bilinmeyen Sanatçı" }
        let artworkFile = (artworkData ?? meta.artwork).flatMap { ArtworkCache.shared.save($0) }
        let defaultAlbum: String
        switch source {
        case .youtube: defaultAlbum = "YouTube"
        case .directURL: defaultAlbum = "İndirilenler"
        case .local: defaultAlbum = "Bilinmeyen Albüm"
        }
        return Song(relativePath: FileLocations.relativePath(for: fileURL),
                    title: finalTitle,
                    artist: finalArtist,
                    album: album ?? meta.album ?? defaultAlbum,
                    duration: meta.duration,
                    artworkFile: artworkFile,
                    source: source,
                    youtubeID: youtubeID)
    }

    // MARK: - Importing

    /// Copies picked files (or folders) into the app and adds them to the library.
    func importFiles(_ urls: [URL]) {
        isBusy = true
        Task.detached(priority: .userInitiated) {
            var newSongs: [Song] = []
            for url in urls {
                let access = url.startAccessingSecurityScopedResource()
                var files: [URL] = []
                var isDir: ObjCBool = false
                if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue {
                    if let e = FileManager.default.enumerator(at: url, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
                        for case let f as URL in e where FileLocations.isAudio(f) { files.append(f) }
                    }
                } else if FileLocations.isAudio(url) {
                    files.append(url)
                }
                for file in files {
                    let dest = FileLocations.uniqueURL(in: FileLocations.music,
                                                       baseName: file.deletingPathExtension().lastPathComponent,
                                                       ext: file.pathExtension.lowercased())
                    do {
                        try FileManager.default.copyItem(at: file, to: dest)
                        newSongs.append(LibraryStore.makeSong(fileURL: dest))
                    } catch {
                        continue
                    }
                }
                if access { url.stopAccessingSecurityScopedResource() }
            }
            let added = newSongs
            await MainActor.run {
                self.songs.append(contentsOf: added)
                self.isBusy = false
                self.toast = added.isEmpty ? "Eklenecek ses dosyası bulunamadı" : "\(added.count) şarkı eklendi"
                self.save()
            }
        }
    }

    /// Handles a file opened with "Open in VICA" / share sheet.
    func importOpenedURL(_ url: URL) {
        guard FileLocations.isAudio(url) else { return }
        let docsPath = FileLocations.documents.resolvingSymlinksInPath().path
        let inDocs = url.resolvingSymlinksInPath().path.hasPrefix(docsPath)
        if inDocs && !url.path.contains("/Inbox/") {
            scanDocuments(silent: false)
            return
        }
        importFiles([url])
        if url.path.contains("/Inbox/") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
                try? FileManager.default.removeItem(at: url)
            }
        }
    }

    /// Finds audio files placed in Documents (Files app / Finder / iTunes) and cleans missing ones.
    func scanDocuments(silent: Bool = true) {
        if silent && Date().timeIntervalSince(lastScanDate) < 5 { return }
        guard !isScanning else { return }
        isScanning = true
        lastScanDate = Date()
        let known = Set(songs.map { $0.relativePath })
        let existing = songs
        Task.detached(priority: .utility) {
            let docs = FileLocations.documents
            var found: [Song] = []
            var seen = Set<String>()
            if let e = FileManager.default.enumerator(at: docs, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
                for case let f as URL in e {
                    if f.path.contains("/Inbox/") { continue }
                    guard FileLocations.isAudio(f) else { continue }
                    let rel = FileLocations.relativePath(for: f)
                    seen.insert(rel)
                    if !known.contains(rel) {
                        found.append(LibraryStore.makeSong(fileURL: f))
                    }
                }
            }
            let missing = existing.filter { !seen.contains($0.relativePath) && !FileManager.default.fileExists(atPath: $0.fileURL.path) }
            let newSongs = found
            await MainActor.run {
                self.isScanning = false
                if !newSongs.isEmpty {
                    self.songs.append(contentsOf: newSongs)
                }
                if !missing.isEmpty {
                    let ids = Set(missing.map { $0.id })
                    self.songs.removeAll { ids.contains($0.id) }
                    for i in self.playlists.indices {
                        self.playlists[i].songIDs.removeAll { ids.contains($0) }
                    }
                    AudioPlayer.shared.songsRemoved(ids)
                }
                if !newSongs.isEmpty || !missing.isEmpty { self.save() }
                if !silent {
                    self.toast = newSongs.isEmpty ? "Yeni dosya bulunamadı" : "\(newSongs.count) yeni şarkı bulundu"
                } else if !newSongs.isEmpty {
                    self.toast = "\(newSongs.count) yeni şarkı bulundu"
                }
            }
        }
    }

    /// Adds a downloaded file (already inside Documents) to the library.
    func addDownloaded(fileURL: URL,
                       source: SongSource = .youtube,
                       youtubeID: String? = nil,
                       title: String? = nil,
                       artist: String? = nil,
                       artworkData: Data? = nil) async -> Song {
        let song = LibraryStore.makeSong(fileURL: fileURL,
                                         source: source,
                                         youtubeID: youtubeID,
                                         title: title,
                                         artist: artist,
                                         album: nil,
                                         artworkData: artworkData)
        await MainActor.run {
            self.songs.append(song)
            self.save()
        }
        return song
    }

    func containsYouTube(_ videoID: String) -> Bool {
        songs.contains(where: { $0.youtubeID == videoID })
    }

    // MARK: - Editing

    func update(_ song: Song) {
        guard let i = songs.firstIndex(where: { $0.id == song.id }) else { return }
        songs[i] = song
        save()
        AudioPlayer.shared.songUpdated(song)
    }

    func toggleFavorite(_ id: UUID) {
        guard let i = songs.firstIndex(where: { $0.id == id }) else { return }
        songs[i].isFavorite.toggle()
        save()
        AudioPlayer.shared.songUpdated(songs[i])
        Haptics.light()
    }

    func isFavorite(_ id: UUID) -> Bool {
        songs.first(where: { $0.id == id })?.isFavorite ?? false
    }

    func markPlayed(_ id: UUID) {
        guard let i = songs.firstIndex(where: { $0.id == id }) else { return }
        songs[i].playCount += 1
        let now = Date()
        songs[i].lastPlayed = now
        save()

        let s = songs[i]
        let event = ListeningEvent(
            songID: s.id,
            title: s.title,
            artist: s.artist,
            album: s.album,
            timestamp: now,
            seconds: 0,
            isPlayTrigger: true
        )
        listeningEvents.append(event)
        trimAndSaveHistory()
    }

    /// Accumulates real elapsed listening seconds into the latest session event (keeps JSON compact & fast).
    func recordListeningTime(song: Song, seconds: Double) {
        guard seconds > 0.5, seconds.isFinite else { return }
        let now = Date()
        if let lastIdx = listeningEvents.indices.last,
           listeningEvents[lastIdx].songID == song.id,
           now.timeIntervalSince(listeningEvents[lastIdx].timestamp) < 900 {
            listeningEvents[lastIdx].seconds += seconds
        } else {
            let event = ListeningEvent(
                songID: song.id,
                title: song.title,
                artist: song.artist,
                album: song.album,
                timestamp: now,
                seconds: seconds,
                isPlayTrigger: false
            )
            listeningEvents.append(event)
        }
        trimAndSaveHistory()
    }

    private func bootstrapHistoryFromExistingCountsIfNeeded() {
        guard listeningEvents.isEmpty else { return }
        let playedSongs = songs.filter { $0.playCount > 0 }
        guard !playedSongs.isEmpty else { return }
        var seeded: [ListeningEvent] = []
        for s in playedSongs {
            let baseDate = s.lastPlayed ?? s.addedAt
            let count = min(s.playCount, 40)
            let estTotalSec = max(30, s.duration > 0 ? s.duration : 195) * Double(s.playCount)
            let perEventSec = estTotalSec / Double(max(1, count))
            for k in 0..<count {
                let offset = TimeInterval(-k * 3600 * 6)
                seeded.append(
                    ListeningEvent(
                        songID: s.id,
                        title: s.title,
                        artist: s.artist,
                        album: s.album,
                        timestamp: baseDate.addingTimeInterval(offset),
                        seconds: perEventSec,
                        isPlayTrigger: true
                    )
                )
            }
        }
        listeningEvents = seeded.sorted { $0.timestamp < $1.timestamp }
        trimAndSaveHistory()
    }

    private func trimAndSaveHistory() {
        if listeningEvents.count > 6000 {
            listeningEvents.removeFirst(listeningEvents.count - 6000)
        }
        historySaveWorkItem?.cancel()
        let snapshot = listeningEvents
        let url = historyURL
        let work = DispatchWorkItem {
            if let data = try? JSONEncoder().encode(snapshot) {
                try? data.write(to: url, options: .atomic)
            }
        }
        historySaveWorkItem = work
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 1.0, execute: work)
    }

    /// Generates dynamic 25-track Spotify-style Smart Mixes from the user's local library.
    func smartMix(_ kind: SmartMixKind) -> [Song] {
        guard !songs.isEmpty else { return [] }
        switch kind {
        case .dailyMix:
            let favs = songs.filter { $0.isFavorite }
            let top = songs.sorted { $0.playCount > $1.playCount }.prefix(20)
            let recent = songs.sorted { $0.addedAt > $1.addedAt }.prefix(12)
            var seen = Set<UUID>()
            var combined: [Song] = []
            for s in (favs + Array(top) + Array(recent)).shuffled() {
                if seen.insert(s.id).inserted { combined.append(s) }
                if combined.count >= 25 { break }
            }
            if combined.count < min(15, songs.count) {
                for s in songs.shuffled() where seen.insert(s.id).inserted {
                    combined.append(s)
                    if combined.count >= 25 { break }
                }
            }
            return combined

        case .rediscover:
            let cutoff = Date().addingTimeInterval(-86400 * 5)
            let neglected = songs.sorted { lhs, rhs in
                let lOld = (lhs.lastPlayed ?? .distantPast) < cutoff
                let rOld = (rhs.lastPlayed ?? .distantPast) < cutoff
                if lOld != rOld { return lOld }
                if lhs.playCount != rhs.playCount { return lhs.playCount < rhs.playCount }
                return lhs.addedAt < rhs.addedAt
            }
            return Array(neglected.prefix(25))

        case .chillFlow:
            let calm = songs.sorted { lhs, rhs in
                let lScore = (lhs.duration >= 190 ? 2 : 0) + (lhs.isFavorite ? 1 : 0)
                let rScore = (rhs.duration >= 190 ? 2 : 0) + (rhs.isFavorite ? 1 : 0)
                if lScore != rScore { return lScore > rScore }
                return lhs.duration > rhs.duration
            }
            return Array(calm.prefix(25))

        case .energyBoost:
            let energetic = songs.sorted { lhs, rhs in
                let lFast = (lhs.duration >= 120 && lhs.duration <= 235) ? 15 : 0
                let rFast = (rhs.duration >= 120 && rhs.duration <= 235) ? 15 : 0
                let lPts = lFast + min(lhs.playCount * 3, 24) + (lhs.isFavorite ? 12 : 0)
                let rPts = rFast + min(rhs.playCount * 3, 24) + (rhs.isFavorite ? 12 : 0)
                if lPts != rPts { return lPts > rPts }
                return lhs.addedAt > rhs.addedAt
            }
            return Array(energetic.prefix(25))
        }
    }

    func setArtwork(_ data: Data, for id: UUID) {
        guard let i = songs.firstIndex(where: { $0.id == id }),
              let name = ArtworkCache.shared.save(data) else { return }
        let old = songs[i].artworkFile
        songs[i].artworkFile = name
        if let old = old, !songs.contains(where: { $0.artworkFile == old }) {
            ArtworkCache.shared.remove(old)
        }
        save()
        AudioPlayer.shared.songUpdated(songs[i])
    }

    func delete(_ ids: Set<UUID>) {
        let toDelete = songs.filter { ids.contains($0.id) }
        AudioPlayer.shared.songsRemoved(ids)
        songs.removeAll { ids.contains($0.id) }
        for i in playlists.indices {
            playlists[i].songIDs.removeAll { ids.contains($0) }
        }
        for song in toDelete {
            try? FileManager.default.removeItem(at: song.fileURL)
            if let art = song.artworkFile, !songs.contains(where: { $0.artworkFile == art }) {
                ArtworkCache.shared.remove(art)
            }
            try? FileManager.default.removeItem(at: FileLocations.lyrics.appendingPathComponent(song.id.uuidString + ".json"))
        }
        save()
        toast = toDelete.count == 1 ? "Şarkı silindi" : "\(toDelete.count) şarkı silindi"
    }

    func resetPlayCounts() {
        for i in songs.indices {
            songs[i].playCount = 0
            songs[i].lastPlayed = nil
        }
        listeningEvents.removeAll()
        try? FileManager.default.removeItem(at: historyURL)
        save()
    }

    // MARK: - Playlists

    @discardableResult
    func createPlaylist(name: String, songIDs: [UUID] = []) -> Playlist {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        let playlist = Playlist(name: trimmed.isEmpty ? "Yeni Çalma Listesi" : trimmed, songIDs: songIDs)
        playlists.append(playlist)
        save()
        return playlist
    }

    @discardableResult
    func ensurePlaylist(named name: String) -> Playlist {
        if let existing = playlists.first(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) {
            return existing
        }
        return createPlaylist(name: name)
    }

    func renamePlaylist(_ id: UUID, to name: String) {
        guard let i = playlists.firstIndex(where: { $0.id == id }) else { return }
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return }
        playlists[i].name = trimmed
        save()
    }

    func deletePlaylist(_ id: UUID) {
        playlists.removeAll { $0.id == id }
        save()
    }

    func add(_ songIDs: [UUID], to playlistID: UUID, silent: Bool = false) {
        guard let i = playlists.firstIndex(where: { $0.id == playlistID }) else { return }
        var added = 0
        for id in songIDs where !playlists[i].songIDs.contains(id) {
            playlists[i].songIDs.append(id)
            added += 1
        }
        save()
        if !silent {
            toast = added > 0 ? "\"\(playlists[i].name)\" listesine eklendi" : "Zaten listede"
            Haptics.success()
        }
    }

    func removeSong(_ songID: UUID, fromPlaylist playlistID: UUID) {
        guard let i = playlists.firstIndex(where: { $0.id == playlistID }) else { return }
        playlists[i].songIDs.removeAll { $0 == songID }
        save()
        toast = "Listeden çıkarıldı"
    }

    func removeFromPlaylist(_ playlistID: UUID, at offsets: IndexSet) {
        guard let i = playlists.firstIndex(where: { $0.id == playlistID }) else { return }
        let visible = songs(for: playlists[i]).map { $0.id }
        let idsToRemove = Set(offsets.compactMap { visible.indices.contains($0) ? visible[$0] : nil })
        playlists[i].songIDs.removeAll { idsToRemove.contains($0) }
        save()
    }

    func movePlaylistSongs(_ playlistID: UUID, from source: IndexSet, to destination: Int) {
        guard let i = playlists.firstIndex(where: { $0.id == playlistID }) else { return }
        var visible = songs(for: playlists[i]).map { $0.id }
        visible.move(fromOffsets: source, toOffset: destination)
        playlists[i].songIDs = visible
        save()
    }

    func setPlaylistArtwork(_ data: Data, for playlistID: UUID) {
        guard let i = playlists.firstIndex(where: { $0.id == playlistID }),
              let name = ArtworkCache.shared.save(data) else { return }
        playlists[i].artworkFile = name
        save()
    }

    func duplicatePlaylist(_ id: UUID) {
        guard let p = playlist(id: id) else { return }
        createPlaylist(name: p.name + " (Kopya)", songIDs: p.songIDs)
    }
}
