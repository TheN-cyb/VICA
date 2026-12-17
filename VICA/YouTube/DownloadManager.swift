import Foundation
import AVFoundation
import Network
import UIKit
import YouTubeKit

enum DownloadState: Equatable {
    case waiting
    case fetching
    case downloading
    case converting
    case finished
    case failed(String)

    var isActive: Bool {
        switch self {
        case .waiting, .fetching, .downloading, .converting: return true
        default: return false
        }
    }

    var label: String {
        switch self {
        case .waiting: return "Bekliyor"
        case .fetching: return "Bilgiler alınıyor…"
        case .downloading: return "İndiriliyor"
        case .converting: return "Ses ayrıştırılıyor…"
        case .finished: return "Tamamlandı"
        case .failed(let msg): return "Hata: \(msg)"
        }
    }
}

struct DownloadItem: Identifiable, Equatable {
    let id: UUID
    let videoID: String?
    let directURL: URL?
    var title: String
    var artist: String
    var progress: Double = 0
    var state: DownloadState = .waiting
    var songID: UUID?

    var thumbnailURL: URL? {
        guard let videoID = videoID else { return nil }
        return URL(string: "https://i.ytimg.com/vi/\(videoID)/mqdefault.jpg")
    }
}

private struct OEmbedInfo: Decodable {
    let title: String?
    let author_name: String?
}

enum DownloadError: LocalizedError {
    case noStream
    case http(Int)
    case conversion
    case cancelled
    case wifiRequired

    var errorDescription: String? {
        switch self {
        case .noStream: return "Uygun ses akışı bulunamadı"
        case .http(let code): return "Sunucu hatası (\(code))"
        case .conversion: return "Ses dönüştürülemedi"
        case .cancelled: return "İptal edildi"
        case .wifiRequired: return "Sadece Wi-Fi indirme ayarı açık"
        }
    }
}

final class DownloadManager: ObservableObject {
    static let shared = DownloadManager()

    @Published private(set) var items: [DownloadItem] = []
    @Published private(set) var isOnWiFi: Bool = true

    @Published var autoPlaylistID: UUID? {
        didSet { UserDefaults.standard.set(autoPlaylistID?.uuidString, forKey: "autoPlaylistID") }
    }
    @Published var quality: AudioDownloadQuality {
        didSet { UserDefaults.standard.set(quality.rawValue, forKey: "downloadQuality") }
    }
    @Published var wifiOnly: Bool {
        didSet { UserDefaults.standard.set(wifiOnly, forKey: "wifiOnlyDownloads") }
    }
    @Published var autoDownloadFromBrowser: Bool {
        didSet { UserDefaults.standard.set(autoDownloadFromBrowser, forKey: "autoDownloadFromBrowser") }
    }

    private var tasks: [UUID: Task<Void, Never>] = [:]
    private let pathMonitor = NWPathMonitor()
    private let monitorQueue = DispatchQueue(label: "com.enes.vica.network", qos: .utility)
    private var backgroundTaskID: UIBackgroundTaskIdentifier = .invalid

    var activeCount: Int { items.filter { $0.state.isActive }.count }

    private init() {
        let d = UserDefaults.standard
        if let s = d.string(forKey: "autoPlaylistID") {
            autoPlaylistID = UUID(uuidString: s)
        }
        quality = AudioDownloadQuality(rawValue: d.string(forKey: "downloadQuality") ?? "") ?? .medium
        wifiOnly = d.bool(forKey: "wifiOnlyDownloads")
        autoDownloadFromBrowser = d.bool(forKey: "autoDownloadFromBrowser")

        pathMonitor.pathUpdateHandler = { [weak self] path in
            let wifi = path.usesInterfaceType(.wifi) || (path.status == .satisfied && !path.isExpensive)
            DispatchQueue.main.async {
                self?.isOnWiFi = wifi
            }
        }
        pathMonitor.start(queue: monitorQueue)
    }

    func item(for videoID: String) -> DownloadItem? {
        items.first(where: { $0.videoID == videoID })
    }

    func isDownloading(_ videoID: String) -> Bool {
        items.contains(where: { $0.videoID == videoID && $0.state.isActive })
    }

    /// Accepts single or multi-line text containing YouTube links and/or direct audio file links.
    @discardableResult
    func enqueueFromText(_ text: String) -> Int {
        let parsed = YouTubeBrowserModel.extractBatchInputs(from: text)
        var started = 0
        for id in parsed.videoIDs {
            if !isDownloading(id) {
                download(videoID: id, pageTitle: nil, silentToast: parsed.videoIDs.count + parsed.directURLs.count > 1)
                started += 1
            }
        }
        for url in parsed.directURLs {
            downloadDirectAudio(url: url, silentToast: parsed.videoIDs.count + parsed.directURLs.count > 1)
            started += 1
        }
        if started > 1 {
            LibraryStore.shared.showToast("\(started) indirme sıraya alındı")
        }
        return started
    }

    func download(videoID: String, pageTitle: String?, silentToast: Bool = false) {
        if wifiOnly && !isOnWiFi {
            LibraryStore.shared.showToast("Sadece Wi-Fi ayarı açık (hücresel engellendi)")
            Haptics.error()
            return
        }
        guard !isDownloading(videoID) else {
            if !silentToast { LibraryStore.shared.showToast("Bu şarkı zaten indiriliyor") }
            return
        }
        items.removeAll { $0.videoID == videoID && !$0.state.isActive }
        let item = DownloadItem(id: UUID(), videoID: videoID, directURL: nil, title: pageTitle ?? "YouTube videosu", artist: "")
        items.insert(item, at: 0)
        let id = item.id
        beginBackgroundProtection()
        if !silentToast {
            Haptics.medium()
            LibraryStore.shared.showToast("İndirme başladı (\(quality.shortLabel))")
        }
        let chosenQuality = quality
        tasks[id] = Task { [weak self] in
            await self?.runYouTube(id: id, videoID: videoID, pageTitle: pageTitle, quality: chosenQuality)
        }
    }

    func downloadDirectAudio(url: URL, silentToast: Bool = false) {
        if wifiOnly && !isOnWiFi {
            LibraryStore.shared.showToast("Sadece Wi-Fi ayarı açık (hücresel engellendi)")
            Haptics.error()
            return
        }
        let cleanTitle = url.deletingPathExtension().lastPathComponent.removingPercentEncoding ?? "Ses Dosyası"
        let item = DownloadItem(id: UUID(), videoID: nil, directURL: url, title: cleanTitle, artist: url.host ?? "Web")
        items.insert(item, at: 0)
        let id = item.id
        beginBackgroundProtection()
        if !silentToast {
            Haptics.medium()
            LibraryStore.shared.showToast("Ses dosyası indiriliyor")
        }
        tasks[id] = Task { [weak self] in
            await self?.runDirectAudio(id: id, url: url)
        }
    }

    func cancel(_ id: UUID) {
        tasks[id]?.cancel()
        tasks[id] = nil
        update(id) { $0.state = .failed("İptal edildi") }
        endBackgroundProtectionIfIdle()
    }

    func retry(_ item: DownloadItem) {
        if let videoID = item.videoID {
            download(videoID: videoID, pageTitle: item.title)
        } else if let directURL = item.directURL {
            remove(item.id)
            downloadDirectAudio(url: directURL)
        }
    }

    func remove(_ id: UUID) {
        tasks[id]?.cancel()
        tasks[id] = nil
        items.removeAll { $0.id == id }
        endBackgroundProtectionIfIdle()
    }

    func clearFinished() {
        items.removeAll { !$0.state.isActive }
    }

    private func update(_ id: UUID, _ change: @escaping (inout DownloadItem) -> Void) {
        DispatchQueue.main.async {
            if let i = self.items.firstIndex(where: { $0.id == id }) {
                change(&self.items[i])
            }
        }
    }

    private func beginBackgroundProtection() {
        DispatchQueue.main.async {
            guard self.backgroundTaskID == .invalid else { return }
            self.backgroundTaskID = UIApplication.shared.beginBackgroundTask(withName: "VICA-Download") { [weak self] in
                guard let self = self else { return }
                if self.backgroundTaskID != .invalid {
                    UIApplication.shared.endBackgroundTask(self.backgroundTaskID)
                    self.backgroundTaskID = .invalid
                }
            }
        }
    }

    private func endBackgroundProtectionIfIdle() {
        DispatchQueue.main.async {
            guard self.activeCount == 0, self.backgroundTaskID != .invalid else { return }
            UIApplication.shared.endBackgroundTask(self.backgroundTaskID)
            self.backgroundTaskID = .invalid
        }
    }

    // MARK: - YouTube Pipeline

    private func pickAudioStream(from streams: [YouTubeKit.Stream], quality: AudioDownloadQuality) -> YouTubeKit.Stream? {
        let m4a = streams.filterAudioOnly().filter { $0.fileExtension == .m4a }
        let pool = m4a.isEmpty ? streams.filterAudioOnly().filter { $0.isNativelyPlayable } : m4a
        guard !pool.isEmpty else { return nil }
        switch quality {
        case .low:
            return pool.lowestAudioBitrateStream()
        case .high:
            return pool.highestAudioBitrateStream()
        case .medium:
            if pool.count > 2, let highest = pool.highestAudioBitrateStream() {
                let withoutHighest = pool.filter { $0.url != highest.url }
                return withoutHighest.highestAudioBitrateStream() ?? highest
            }
            return pool.highestAudioBitrateStream()
        }
    }

    private func runYouTube(id: UUID, videoID: String, pageTitle: String?, quality: AudioDownloadQuality) async {
        update(id) { $0.state = .fetching }

        let info = await fetchOEmbed(videoID)
        let rawTitle = info?.title ?? pageTitle ?? videoID
        var artist = (info?.author_name ?? "")
            .replacingOccurrences(of: " - Topic", with: "")
            .replacingOccurrences(of: "VEVO", with: "")
            .trimmingCharacters(in: .whitespaces)
        var title = LibraryStore.cleanYouTubeTitle(rawTitle)
        if let split = LibraryStore.splitArtistTitle(title) {
            artist = split.artist
            title = split.title
        }
        if artist.isEmpty { artist = "YouTube" }
        let finalTitle = title
        let finalArtist = artist
        update(id) {
            $0.title = finalTitle
            $0.artist = finalArtist
        }

        var tempFiles: [URL] = []
        do {
            let youtube = YouTube(videoID: videoID, methods: [.local, .remote])
            let streams = try await youtube.streams
            try Task.checkCancellation()

            let baseName = "\(finalArtist) - \(finalTitle)"
            let destination: URL

            if let stream = pickAudioStream(from: streams, quality: quality) {
                try await stream.waitUntilAvailable()
                update(id) { $0.state = .downloading }
                let ext = stream.fileExtension == .m4a ? "m4a" : "m4a"
                let tmp = FileLocations.temp.appendingPathComponent(UUID().uuidString + "." + ext)
                tempFiles.append(tmp)
                try await downloadChunked(url: stream.url, to: tmp) { [weak self] p in
                    self?.update(id) { $0.progress = p }
                }
                destination = FileLocations.uniqueURL(in: FileLocations.youtube, baseName: baseName, ext: ext)
                try FileManager.default.moveItem(at: tmp, to: destination)
            } else if let muxed = streams.filterVideoAndAudio().filter({ $0.fileExtension == .mp4 }).lowestResolutionStream() {
                try await muxed.waitUntilAvailable()
                update(id) { $0.state = .downloading }
                let tmp = FileLocations.temp.appendingPathComponent(UUID().uuidString + ".mp4")
                tempFiles.append(tmp)
                try await downloadChunked(url: muxed.url, to: tmp) { [weak self] p in
                    self?.update(id) { $0.progress = p }
                }
                update(id) { $0.state = .converting }
                destination = FileLocations.uniqueURL(in: FileLocations.youtube, baseName: baseName, ext: "m4a")
                try await extractAudio(from: tmp, to: destination)
            } else {
                throw DownloadError.noStream
            }

            try Task.checkCancellation()
            let artwork = await fetchThumbnail(videoID)
            let song = await LibraryStore.shared.addDownloaded(fileURL: destination,
                                                               source: .youtube,
                                                               youtubeID: videoID,
                                                               title: finalTitle,
                                                               artist: finalArtist,
                                                               artworkData: artwork)
            await finalizeDownloadedSong(id: id, song: song, displayTitle: finalTitle)
        } catch {
            await handleDownloadError(id: id, error: error)
        }
        for f in tempFiles { try? FileManager.default.removeItem(at: f) }
        DispatchQueue.main.async {
            self.tasks[id] = nil
            self.endBackgroundProtectionIfIdle()
        }
    }

    // MARK: - Direct Audio URL Pipeline

    private func runDirectAudio(id: UUID, url: URL) async {
        update(id) { $0.state = .downloading }
        let ext = url.pathExtension.lowercased().isEmpty ? "mp3" : url.pathExtension.lowercased()
        let baseName = url.deletingPathExtension().lastPathComponent.removingPercentEncoding ?? "Ses Dosyası"
        let tmp = FileLocations.temp.appendingPathComponent(UUID().uuidString + "." + ext)

        do {
            try await downloadChunked(url: url, to: tmp) { [weak self] p in
                self?.update(id) { $0.progress = p }
            }
            try Task.checkCancellation()
            let destination = FileLocations.uniqueURL(in: FileLocations.music, baseName: baseName, ext: ext)
            try FileManager.default.moveItem(at: tmp, to: destination)
            let song = await LibraryStore.shared.addDownloaded(fileURL: destination,
                                                               source: .directURL,
                                                               youtubeID: nil,
                                                               title: nil,
                                                               artist: nil,
                                                               artworkData: nil)
            await finalizeDownloadedSong(id: id, song: song, displayTitle: song.title)
        } catch {
            try? FileManager.default.removeItem(at: tmp)
            await handleDownloadError(id: id, error: error)
        }

        DispatchQueue.main.async {
            self.tasks[id] = nil
            self.endBackgroundProtectionIfIdle()
        }
    }

    private func finalizeDownloadedSong(id: UUID, song: Song, displayTitle: String) async {
        let playlistID = autoPlaylistID
        await MainActor.run {
            if let pid = playlistID, LibraryStore.shared.playlist(id: pid) != nil {
                LibraryStore.shared.add([song.id], to: pid, silent: true)
            }
            Haptics.success()
            LibraryStore.shared.toast = "İndirildi: \(displayTitle)"
        }
        update(id) {
            $0.state = .finished
            $0.progress = 1
            $0.songID = song.id
            $0.title = song.title
            $0.artist = song.artist
        }
    }

    private func handleDownloadError(id: UUID, error: Error) async {
        let message: String
        if error is CancellationError {
            message = "İptal edildi"
        } else if let e = error as? DownloadError {
            message = e.errorDescription ?? "Bilinmeyen hata"
        } else {
            message = error.localizedDescription
        }
        update(id) { $0.state = .failed(message) }
        await MainActor.run { Haptics.error() }
    }

    /// Downloads in ranged chunks; YouTube throttles single large requests.
    /// Correctly continues until `offset >= total` even if server returns smaller partial chunks.
    private func downloadChunked(url: URL, to destination: URL, progress: @escaping (Double) -> Void) async throws {
        FileManager.default.createFile(atPath: destination.path, contents: nil)
        let handle = try FileHandle(forWritingTo: destination)
        defer { try? handle.close() }

        let chunkSize: Int64 = 1_536 * 1024 // 1.5 MB chunks (gentle on RAM & cellular)
        var offset: Int64 = 0
        var total: Int64?

        while true {
            try Task.checkCancellation()
            var request = URLRequest(url: url)
            request.timeoutInterval = 30
            request.setValue("bytes=\(offset)-\(offset + chunkSize - 1)", forHTTPHeaderField: "Range")

            var attempt = 0
            var result: (Data, URLResponse)?
            while result == nil {
                do {
                    result = try await URLSession.shared.data(for: request)
                } catch {
                    attempt += 1
                    if attempt >= 4 || error is CancellationError { throw error }
                    try await Task.sleep(nanoseconds: UInt64(attempt) * 700_000_000)
                }
            }
            guard let fetched = result,
                  let http = fetched.1 as? HTTPURLResponse else { throw DownloadError.http(-1) }
            let data = fetched.0

            if http.statusCode == 200 {
                try handle.truncate(atOffset: 0)
                try handle.write(contentsOf: data)
                progress(1)
                return
            }
            guard http.statusCode == 206 else {
                if http.statusCode == 416 && offset > 0 { break }
                throw DownloadError.http(http.statusCode)
            }
            if total == nil,
               let contentRange = http.value(forHTTPHeaderField: "Content-Range"),
               let last = contentRange.split(separator: "/").last,
               let value = Int64(last) {
                total = value
            }
            if data.isEmpty { break }
            try handle.write(contentsOf: data)
            offset += Int64(data.count)
            if let total = total {
                progress(min(1, Double(offset) / Double(max(total, 1))))
                if offset >= total { break }
            } else if Int64(data.count) < chunkSize {
                break
            }
        }
        progress(1)
    }

    private func extractAudio(from source: URL, to destination: URL) async throws {
        let asset = AVURLAsset(url: source)
        guard let export = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetAppleM4A) else {
            throw DownloadError.conversion
        }
        export.outputURL = destination
        export.outputFileType = .m4a
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            export.exportAsynchronously {
                continuation.resume()
            }
        }
        guard export.status == .completed else { throw DownloadError.conversion }
    }

    private func fetchOEmbed(_ videoID: String) async -> OEmbedInfo? {
        guard let url = URL(string: "https://www.youtube.com/oembed?format=json&url=https://www.youtube.com/watch?v=\(videoID)") else { return nil }
        guard let result = try? await URLSession.shared.data(from: url) else { return nil }
        return try? JSONDecoder().decode(OEmbedInfo.self, from: result.0)
    }

    private func fetchThumbnail(_ videoID: String) async -> Data? {
        // Use hqdefault/sddefault in low-data mode to save cellular bandwidth
        let names = quality == .low ? ["hqdefault", "mqdefault"] : ["sddefault", "hqdefault"]
        for name in names {
            guard let url = URL(string: "https://i.ytimg.com/vi/\(videoID)/\(name).jpg"),
                  let result = try? await URLSession.shared.data(from: url),
                  let http = result.1 as? HTTPURLResponse, http.statusCode == 200,
                  let image = UIImage(data: result.0), image.size.width > 130 else { continue }
            return DownloadManager.squareCrop(image).jpegData(compressionQuality: 0.85)
        }
        return nil
    }

    static func squareCrop(_ image: UIImage) -> UIImage {
        guard let cg = image.cgImage else { return image }
        let w = CGFloat(cg.width)
        let h = CGFloat(cg.height)
        let contentHeight = min(h, w * 9 / 16)
        let side = min(contentHeight, w)
        let rect = CGRect(x: (w - side) / 2, y: (h - side) / 2, width: side, height: side).integral
        guard let cropped = cg.cropping(to: rect) else { return image }
        return UIImage(cgImage: cropped)
    }
}
