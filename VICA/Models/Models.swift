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

/// One-tap professional listening modes available from PlayerView, SoundEffectsSheet, and CinemaVideoPlayerView.
enum ListeningProfile: String, CaseIterable, Identifiable, Codable {
    case musicHiFi = "Müzik (Hi-Fi)"
    case deep8D = "Derin 8D"
    case cinema = "Sinema / Film"
    case nightCinema = "Gece Sineması"
    case gamingFPS = "Oyun (FPS)"
    case podcastVoice = "Podcast / Söz"

    var id: String { rawValue }

    var shortLabel: String {
        switch self {
        case .musicHiFi: return "Hi-Fi"
        case .deep8D: return "Derin 8D"
        case .cinema: return "Sinema"
        case .nightCinema: return "Gece"
        case .gamingFPS: return "Oyun FPS"
        case .podcastVoice: return "Podcast"
        }
    }

    var icon: String {
        switch self {
        case .musicHiFi: return "hifispeaker.fill"
        case .deep8D: return "headphones"
        case .cinema: return "film.fill"
        case .nightCinema: return "moon.stars.fill"
        case .gamingFPS: return "gamecontroller.fill"
        case .podcastVoice: return "mic.fill"
        }
    }

    var subtitle: String {
        switch self {
        case .musicHiFi:
            return "Saf stereo, renklendirmesiz temiz Hi-Fi müzik sahnesi"
        case .deep8D:
            return "360° HRTFHQ + sabit geniş salon yankısı + 88 Hz merkez alt-bas çapası"
        case .cinema:
            return "Sahneye duyarlı dinamik salon derinliği + Diyalog Netliği + LFE Bas"
        case .nightCinema:
            return "Sinema Modu + Gece DRC (fısıltıları yükseltir, ani patlamaları yumuşatır)"
        case .gamingFPS:
            return "Sıfır yankı, 2–6 kHz ayak sesi/detay netliği ve keskin stereo yön ayrımı"
        case .podcastVoice:
            return "Öne çıkarılmış vokal netliği + aktif ses düzeyi normalleştirme"
        }
    }
}

enum EightDSpeed: String, CaseIterable, Identifiable, Codable {
    case slow = "Yavaş"
    case normal = "Normal"
    case fast = "Hızlı"

    var id: String { rawValue }

    /// Radians per second for full 360° rotation
    var angularSpeed: Double {
        switch self {
        case .slow: return 0.52     // ~12.1s full cycle
        case .normal: return 0.88   // ~7.1s full cycle
        case .fast: return 1.42     // ~4.4s full cycle
        }
    }
}

enum EightDDistance: String, CaseIterable, Identifiable, Codable {
    case near = "Yakın (Stüdyo)"
    case medium = "Orta (Konser)"
    case far = "Uzak (Katedral)"

    var id: String { rawValue }

    var shortLabel: String {
        switch self {
        case .near: return "Stüdyo"
        case .medium: return "Konser"
        case .far: return "Katedral"
        }
    }

    /// 3D radius (meters) inside AVAudioEnvironmentNode
    var orbitRadius: Float {
        switch self {
        case .near: return 1.25
        case .medium: return 1.95
        case .far: return 2.75
        }
    }

    /// Base stationary hall wet return level before depth/rear modulation
    var baseWetGain: Float {
        switch self {
        case .near: return 0.22
        case .medium: return 0.35
        case .far: return 0.48
        }
    }

    /// Dynamic extra wet boost when sound passes behind the head (cos(phase) < 0)
    var rearWetBoostFactor: Float {
        switch self {
        case .near: return 0.26
        case .medium: return 0.36
        case .far: return 0.45
        }
    }

    /// Makeup factor for distance attenuation in HRTFHQ
    var binauralMakeupGain: Float {
        switch self {
        case .near: return 1.48
        case .medium: return 1.66
        case .far: return 1.84
        }
    }
}

enum EightDOrbit: String, CaseIterable, Identifiable, Codable {
    case horizontal360 = "Yatay 360°"
    case figureEight = "Sekiz Çizme (∞)"
    case risingSpiral = "Yükselen 3D Spiral"

    var id: String { rawValue }

    var shortLabel: String {
        switch self {
        case .horizontal360: return "360°"
        case .figureEight: return "Sonsuz ∞"
        case .risingSpiral: return "3D Spiral"
        }
    }

    var icon: String {
        switch self {
        case .horizontal360: return "arrow.triangle.2.circlepath"
        case .figureEight: return "infinity"
        case .risingSpiral: return "tornado"
        }
    }

    var subtitle: String {
        switch self {
        case .horizontal360: return "Başın etrafında dengeli dairesel salon dönüşü"
        case .figureEight: return "Ön ve arka omuzlar arasında sonsuzluk (∞) yörüngesi"
        case .risingSpiral: return "Dönerken baş hizasının altına ve üstüne yükselen 3D sarmal"
        }
    }
}

enum NormalizationLevel: String, CaseIterable, Identifiable, Codable {
    case quiet = "Sessiz"
    case normal = "Normal"
    case loud = "Yüksek"

    var id: String { rawValue }

    /// Target RMS loudness in dBFS
    var targetDb: Float {
        switch self {
        case .quiet: return -19.0
        case .normal: return -14.0
        case .loud: return -11.0
        }
    }

    var shortLabel: String {
        switch self {
        case .quiet: return "Sessiz"
        case .normal: return "Normal"
        case .loud: return "Yüksek"
        }
    }

    var subtitle: String {
        switch self {
        case .quiet:
            return "Hedef -19 dBFS • Gece ve sessiz ortamlar için yumuşak dinamik aralık"
        case .normal:
            return "Hedef -14 dBFS • Tüm şarkılarda standart dengeli ses düzeyi"
        case .loud:
            return "Hedef -11 dBFS • Gürültülü ortamlar için PeakLimiter korumalı güçlü ses"
        }
    }

    /// Maximum positive boost allowed so noisy quiet recordings aren't over-amplified
    var maxBoostDb: Float {
        switch self {
        case .quiet: return 4.5
        case .normal: return 6.5
        case .loud: return 8.5
        }
    }

    /// Extra pre-gain applied inside PeakLimiter in Loud mode
    var limiterPreGainDb: Float {
        switch self {
        case .quiet: return 0.0
        case .normal: return 0.0
        case .loud: return 1.5
        }
    }
}

enum AudioOutputProfile: String, CaseIterable, Identifiable, Codable {
    case flat = "Doğal (Düz)"
    case inEar = "Kulak İçi"
    case overEar = "Kafa Üstü"
    case phoneSpeaker = "Telefon Hoparlörü"

    var id: String { rawValue }

    var shortLabel: String {
        switch self {
        case .flat: return "Doğal"
        case .inEar: return "Kulak İçi"
        case .overEar: return "Kafa Üstü"
        case .phoneSpeaker: return "Hoparlör"
        }
    }

    var icon: String {
        switch self {
        case .flat: return "waveform"
        case .inEar: return "airpodspro"
        case .overEar: return "headphones"
        case .phoneSpeaker: return "speaker.wave.2.fill"
        }
    }

    var subtitle: String {
        switch self {
        case .flat:
            return "Ek çıkış eğrisi uygulanmaz, orijinal frekans dengesi korunur"
        case .inEar:
            return "Kulak içi rezonansı (3.4 kHz) yumuşatır, derin alt-bas ekler"
        case .overEar:
            return "Geniş sahne, temiz alt-orta gövde ve parlak tiz hava sağlar"
        case .phoneSpeaker:
            return "Küçük hoparlör patlamasını önler, vokal ve üst-bas netliğini artırır"
        }
    }

    var lowShelfGainDb: Float {
        switch self {
        case .flat: return 0.0
        case .inEar: return 1.8
        case .overEar: return 1.4
        case .phoneSpeaker: return -2.6
        }
    }

    var midFrequencyHz: Float {
        switch self {
        case .flat: return 400
        case .inEar: return 3400
        case .overEar: return 260
        case .phoneSpeaker: return 185
        }
    }

    var midGainDb: Float {
        switch self {
        case .flat: return 0.0
        case .inEar: return -1.8
        case .overEar: return -0.9
        case .phoneSpeaker: return 2.5
        }
    }

    var highShelfGainDb: Float {
        switch self {
        case .flat: return 0.0
        case .inEar: return 1.2
        case .overEar: return 2.0
        case .phoneSpeaker: return 2.2
        }
    }
}

struct CustomEQPreset: Identifiable, Codable, Hashable {
    var id: UUID = UUID()
    var name: String
    var gains: [Float]
    var preamp: Float = 0
    var createdAt: Date = Date()
}

/// Real timestamped listening session record powering VICA Monthly & Yearly Recap.
struct ListeningEvent: Identifiable, Codable, Hashable {
    var id: UUID = UUID()
    var songID: UUID
    var title: String
    var artist: String
    var album: String
    var timestamp: Date
    var seconds: Double
    var isPlayTrigger: Bool
}

enum RecapPeriod: String, CaseIterable, Identifiable {
    case monthly = "Bu Ay"
    case yearly = "Bu Yıl"

    var id: String { rawValue }
}

enum SmartMixKind: String, CaseIterable, Identifiable {
    case dailyMix = "Günlük Mix"
    case rediscover = "Yeniden Keşfet"
    case chillFlow = "Gece & Chill"
    case energyBoost = "Enerji Akışı"

    var id: String { rawValue }

    var subtitle: String {
        switch self {
        case .dailyMix: return "Favorilerin ve en çok dinlediğin sanatçılar"
        case .rediscover: return "Uzun süredir çalmadığın gizli parçalar"
        case .chillFlow: return "Yumuşak geçişli gece ve odak seçkisi"
        case .energyBoost: return "En popüler ve yüksek tempolu şarkıların"
        }
    }

    var icon: String {
        switch self {
        case .dailyMix: return "sparkles"
        case .rediscover: return "clock.arrow.circlepath"
        case .chillFlow: return "moon.stars.fill"
        case .energyBoost: return "bolt.fill"
        }
    }

    var gradientColors: [(Double, Double, Double)] {
        switch self {
        case .dailyMix: return [(0.92, 0.24, 0.52), (0.44, 0.18, 0.82)]
        case .rediscover: return [(0.12, 0.62, 0.78), (0.12, 0.28, 0.68)]
        case .chillFlow: return [(0.24, 0.20, 0.66), (0.09, 0.10, 0.26)]
        case .energyBoost: return [(0.96, 0.48, 0.14), (0.86, 0.18, 0.28)]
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
