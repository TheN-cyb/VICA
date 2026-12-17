import Foundation

enum SongSource: String, Codable {
    case local
    case youtube
    case directURL
}

enum AudioDownloadQuality: String, CaseIterable, Identifiable {
    case low = "Veri Tasarrufu"
    case medium = "Dengeli"
    case high = "Yüksek Kalite"

    var id: String { rawValue }

    var subtitle: String {
        switch self {
        case .low: return "En düşük boyut (~%50 daha az internet)"
        case .medium: return "Kalite ve veri kullanımı dengeli"
        case .high: return "En yüksek mevcut ses bit hızı"
        }
    }

    var shortLabel: String {
        switch self {
        case .low: return "Tasarruf"
        case .medium: return "Dengeli"
        case .high: return "Yüksek"
        }
    }
}

enum EightDSpeed: String, CaseIterable, Identifiable {
    case slow = "Yavaş"
    case normal = "Normal"
    case fast = "Hızlı"

    var id: String { rawValue }

    /// Radians per second for full 360° rotation
    var angularSpeed: Double {
        switch self {
        case .slow: return 0.55     // ~11.4s full cycle
        case .normal: return 0.90   // ~7.0s full cycle
        case .fast: return 1.45     // ~4.3s full cycle
        }
    }
}

enum ReverbStyle: Int, CaseIterable, Identifiable {
    case room = 0
    case hall = 1
    case cathedral = 2
    case plate = 3

    var id: Int { rawValue }

    var name: String {
        switch self {
        case .room: return "Oda"
        case .hall: return "Konser Salonu"
        case .cathedral: return "Katedral"
        case .plate: return "Stüdyo"
        }
    }
}

struct Song: Identifiable, Codable, Hashable {
    var id: UUID = UUID()
    var relativePath: String
    var title: String
    var artist: String
    var album: String
    var duration: Double
    var addedAt: Date = Date()
    var playCount: Int = 0
    var lastPlayed: Date?
    var isFavorite: Bool = false
    var artworkFile: String?
    var source: SongSource = .local
    var youtubeID: String?

    var fileURL: URL {
        FileLocations.documents.appendingPathComponent(relativePath)
    }

    var folderName: String {
        let dir = (relativePath as NSString).deletingLastPathComponent
        return dir.isEmpty ? "Ana Klasör" : dir
    }

    var fileExtension: String {
        (relativePath as NSString).pathExtension.uppercased()
    }

    var fileSize: Int64 {
        let attrs = try? FileManager.default.attributesOfItem(atPath: fileURL.path)
        return (attrs?[.size] as? NSNumber)?.int64Value ?? 0
    }
}

struct Playlist: Identifiable, Codable, Hashable {
    var id: UUID = UUID()
    var name: String
    var songIDs: [UUID] = []
    var createdAt: Date = Date()
    var artworkFile: String?
}

struct AlbumGroup: Identifiable, Hashable {
    var id: String { name + "|" + artist }
    let name: String
    let artist: String
    let songs: [Song]
    var artworkFile: String? { songs.first(where: { $0.artworkFile != nil })?.artworkFile }
}

struct ArtistGroup: Identifiable, Hashable {
    var id: String { name }
    let name: String
    let songs: [Song]
    var albumCount: Int { Set(songs.map { $0.album }).count }
    var artworkFile: String? { songs.first(where: { $0.artworkFile != nil })?.artworkFile }
}

struct FolderGroup: Identifiable, Hashable {
    var id: String { name }
    let name: String
    let songs: [Song]
}

enum SongSort: String, CaseIterable, Identifiable {
    case recentlyAdded = "Son Eklenen"
    case title = "Şarkı Adı"
    case artist = "Sanatçı"
    case album = "Albüm"
    case mostPlayed = "En Çok Çalınan"
    case duration = "Süre"

    var id: String { rawValue }

    func sort(_ songs: [Song]) -> [Song] {
        switch self {
        case .recentlyAdded: return songs.sorted { $0.addedAt > $1.addedAt }
        case .title: return songs.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
        case .artist: return songs.sorted { $0.artist.localizedCaseInsensitiveCompare($1.artist) == .orderedAscending }
        case .album: return songs.sorted { $0.album.localizedCaseInsensitiveCompare($1.album) == .orderedAscending }
        case .mostPlayed: return songs.sorted { $0.playCount > $1.playCount }
        case .duration: return songs.sorted { $0.duration > $1.duration }
        }
    }
}

enum Formatters {
    static func time(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds > 0 else { return "0:00" }
        let total = Int(seconds.rounded(.down))
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        if h > 0 { return String(format: "%d:%02d:%02d", h, m, s) }
        return String(format: "%d:%02d", m, s)
    }

    static func longDuration(_ seconds: Double) -> String {
        let total = Int(seconds)
        let h = total / 3600
        let m = (total % 3600) / 60
        if h > 0 { return "\(h) sa \(m) dk" }
        return "\(m) dk"
    }

    static func bytes(_ count: Int64) -> String {
        let f = ByteCountFormatter()
        f.countStyle = .file
        return f.string(fromByteCount: count)
    }
}
