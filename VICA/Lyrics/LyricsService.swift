import Foundation

struct LyricLine: Identifiable, Codable, Hashable {
    var id: Double { time }
    let time: Double
    let text: String
}

struct Lyrics: Codable {
    var synced: [LyricLine]
    var plain: String?
    var instrumental: Bool = false

    var isEmpty: Bool { synced.isEmpty && (plain?.isEmpty ?? true) && !instrumental }
}

private struct LrclibResponse: Decodable {
    let trackName: String?
    let artistName: String?
    let duration: Double?
    let instrumental: Bool?
    let plainLyrics: String?
    let syncedLyrics: String?
}

enum LyricsService {
    static func cached(for song: Song) -> Lyrics? {
        let url = FileLocations.lyrics.appendingPathComponent(song.id.uuidString + ".json")
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(Lyrics.self, from: data)
    }

    static func store(_ lyrics: Lyrics, for song: Song) {
        let url = FileLocations.lyrics.appendingPathComponent(song.id.uuidString + ".json")
        if let data = try? JSONEncoder().encode(lyrics) {
            try? data.write(to: url, options: .atomic)
        }
    }

    static func saveCustom(_ rawText: String, for song: Song) -> Lyrics? {
        let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        let url = FileLocations.lyrics.appendingPathComponent(song.id.uuidString + ".json")
        guard !trimmed.isEmpty else {
            try? FileManager.default.removeItem(at: url)
            return nil
        }
        let synced = parseLRC(trimmed)
        let lyrics = Lyrics(synced: synced, plain: synced.isEmpty ? trimmed : nil, instrumental: false)
        store(lyrics, for: song)
        return lyrics
    }

    static func editableText(from lyrics: Lyrics?) -> String {
        guard let lyrics = lyrics else { return "" }
        if !lyrics.synced.isEmpty {
            return lyrics.synced.map { line in
                let min = Int(line.time) / 60
                let sec = line.time.truncatingRemainder(dividingBy: 60)
                return String(format: "[%02d:%05.2f] %@", min, sec, line.text)
            }.joined(separator: "\n")
        }
        return lyrics.plain ?? ""
    }

    static func clearCache() {
        let dir = FileLocations.lyrics
        if let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) {
            for f in files { try? FileManager.default.removeItem(at: f) }
        }
    }

    static func fetch(for song: Song, forceRefresh: Bool = false) async -> Lyrics? {
        if !forceRefresh, let cached = cached(for: song) { return cached }

        let artist = song.artist == "Bilinmeyen Sanatçı" ? "" : song.artist
        let title = LibraryStore.cleanYouTubeTitle(song.title)

        // 1) exact match
        if !artist.isEmpty {
            var comps = URLComponents(string: "https://lrclib.net/api/get")!
            var items = [URLQueryItem(name: "artist_name", value: artist),
                         URLQueryItem(name: "track_name", value: title)]
            if song.duration > 0 { items.append(URLQueryItem(name: "duration", value: String(Int(song.duration)))) }
            comps.queryItems = items
            if let url = comps.url, let result: LrclibResponse = await request(url), let lyrics = convert(result) {
                store(lyrics, for: song)
                return lyrics
            }
        }

        // 2) search
        var comps = URLComponents(string: "https://lrclib.net/api/search")!
        comps.queryItems = [URLQueryItem(name: "q", value: (artist + " " + title).trimmingCharacters(in: .whitespaces))]
        if let url = comps.url, let results: [LrclibResponse] = await request(url) {
            let sorted = results.sorted { a, b in
                let da = abs((a.duration ?? 0) - song.duration)
                let db = abs((b.duration ?? 0) - song.duration)
                let sa = (a.syncedLyrics?.isEmpty == false) ? 0 : 1
                let sb = (b.syncedLyrics?.isEmpty == false) ? 0 : 1
                if sa != sb { return sa < sb }
                return da < db
            }
            for r in sorted {
                if let lyrics = convert(r) {
                    store(lyrics, for: song)
                    return lyrics
                }
            }
        }
        return nil
    }

    private static func request<T: Decodable>(_ url: URL) async -> T? {
        var req = URLRequest(url: url)
        req.setValue("VICA/1.1 (iOS music player)", forHTTPHeaderField: "User-Agent")
        req.timeoutInterval = 15
        guard let result = try? await URLSession.shared.data(for: req) else { return nil }
        guard let http = result.1 as? HTTPURLResponse, http.statusCode == 200 else { return nil }
        return try? JSONDecoder().decode(T.self, from: result.0)
    }

    private static func convert(_ r: LrclibResponse) -> Lyrics? {
        let synced = parseLRC(r.syncedLyrics ?? "")
        let plain = r.plainLyrics
        let lyrics = Lyrics(synced: synced, plain: plain, instrumental: r.instrumental ?? false)
        return lyrics.isEmpty ? nil : lyrics
    }

    static func parseLRC(_ text: String) -> [LyricLine] {
        var lines: [LyricLine] = []
        let regex = try? NSRegularExpression(pattern: "\\[(\\d+):(\\d+(?:\\.\\d+)?)\\]")
        for raw in text.components(separatedBy: .newlines) {
            guard let regex = regex else { break }
            let ns = raw as NSString
            let matches = regex.matches(in: raw, range: NSRange(location: 0, length: ns.length))
            guard !matches.isEmpty else { continue }
            let lastEnd = matches.last!.range.location + matches.last!.range.length
            let content = ns.substring(from: lastEnd).trimmingCharacters(in: .whitespaces)
            for m in matches {
                let min = Double(ns.substring(with: m.range(at: 1))) ?? 0
                let sec = Double(ns.substring(with: m.range(at: 2))) ?? 0
                lines.append(LyricLine(time: min * 60 + sec, text: content))
            }
        }
        return lines.sorted { $0.time < $1.time }
    }
}
