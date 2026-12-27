import Foundation
import UIKit
import CoreImage

enum FileLocations {
    static let audioExtensions: Set<String> = ["mp3", "m4a", "aac", "wav", "aiff", "aif", "caf", "flac", "alac", "mp4", "m4b"]
    static let videoExtensions: Set<String> = ["mp4", "mov", "m4v"]

    static var documents: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }

    static var appSupport: URL {
        let url = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("VICA", isDirectory: true)
        ensure(url)
        return url
    }

    static var music: URL { folder(documents, "Müzikler") }
    static var youtube: URL { folder(documents, "YouTube") }
    static var artwork: URL { folder(appSupport, "Artwork") }
    static var lyrics: URL { folder(appSupport, "Lyrics") }
    static var temp: URL { folder(FileManager.default.temporaryDirectory, "VICA") }

    static func folder(_ base: URL, _ name: String) -> URL {
        let url = base.appendingPathComponent(name, isDirectory: true)
        ensure(url)
        return url
    }

    static func ensure(_ url: URL) {
        if !FileManager.default.fileExists(atPath: url.path) {
            try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        }
    }

    static func sanitize(_ name: String) -> String {
        let invalid = CharacterSet(charactersIn: "/\\?%*|\"<>:\n\r\t")
        let cleaned = name.components(separatedBy: invalid).joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let limited = String(cleaned.prefix(120))
        return limited.isEmpty ? "Şarkı" : limited
    }

    static func uniqueURL(in dir: URL, baseName: String, ext: String) -> URL {
        let base = sanitize(baseName)
        var url = dir.appendingPathComponent(base).appendingPathExtension(ext)
        var i = 2
        while FileManager.default.fileExists(atPath: url.path) {
            url = dir.appendingPathComponent("\(base) (\(i))").appendingPathExtension(ext)
            i += 1
        }
        return url
    }

    static func relativePath(for url: URL) -> String {
        let docs = documents.resolvingSymlinksInPath().standardizedFileURL.path
        let path = url.resolvingSymlinksInPath().standardizedFileURL.path
        if path.hasPrefix(docs + "/") {
            return String(path.dropFirst(docs.count + 1))
        }
        return url.lastPathComponent
    }

    static func isAudio(_ url: URL) -> Bool {
        audioExtensions.contains(url.pathExtension.lowercased())
    }

    static func isVideo(_ url: URL) -> Bool {
        videoExtensions.contains(url.pathExtension.lowercased())
    }

    static func directorySize(_ url: URL) -> Int64 {
        guard let e = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.fileSizeKey]) else { return 0 }
        var total: Int64 = 0
        for case let file as URL in e {
            let size = (try? file.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
            total += Int64(size)
        }
        return total
    }

    static func cleanTempDirectory() {
        let dir = temp
        if let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) {
            for f in files { try? FileManager.default.removeItem(at: f) }
        }
    }
}

final class ArtworkCache {
    static let shared = ArtworkCache()
    private let cache = NSCache<NSString, UIImage>()
    private var memoryObserver: NSObjectProtocol?

    private init() {
        // Keep RAM usage low on older devices (e.g. iPhone 6s/7 with 2 GB RAM)
        cache.countLimit = 40
        cache.totalCostLimit = 18 * 1024 * 1024
        memoryObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.cache.removeAllObjects()
        }
    }

    func image(for fileName: String?) -> UIImage? {
        guard let fileName = fileName, !fileName.isEmpty else { return nil }
        if let cached = cache.object(forKey: fileName as NSString) { return cached }
        let url = FileLocations.artwork.appendingPathComponent(fileName)
        guard let image = UIImage(contentsOfFile: url.path) else { return nil }
        let cost = Int(image.size.width * image.size.height * 4)
        cache.setObject(image, forKey: fileName as NSString, cost: cost)
        return image
    }

    /// Saves image data as a resized JPEG and returns the file name.
    func save(_ data: Data) -> String? {
        guard let image = UIImage(data: data) else { return nil }
        let resized = image.resized(maxSide: 600)
        guard let jpeg = resized.jpegData(compressionQuality: 0.82) else { return nil }
        let name = UUID().uuidString + ".jpg"
        let url = FileLocations.artwork.appendingPathComponent(name)
        do {
            try jpeg.write(to: url)
            let cost = Int(resized.size.width * resized.size.height * 4)
            cache.setObject(resized, forKey: name as NSString, cost: cost)
            return name
        } catch {
            return nil
        }
    }

    func remove(_ fileName: String?) {
        guard let fileName = fileName else { return }
        cache.removeObject(forKey: fileName as NSString)
        try? FileManager.default.removeItem(at: FileLocations.artwork.appendingPathComponent(fileName))
    }

    func clearMemory() {
        cache.removeAllObjects()
    }
}

extension UIImage {
    /// Shared CIContext avoids repeatedly allocating GPU/Metal buffers on every track change.
    private static let sharedCIContext = CIContext(options: [.workingColorSpace: NSNull()])

    func resized(maxSide: CGFloat) -> UIImage {
        let longest = max(size.width, size.height)
        guard longest > maxSide, longest > 0 else { return self }
        let scale = maxSide / longest
        let newSize = CGSize(width: size.width * scale, height: size.height * scale)
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        return UIGraphicsImageRenderer(size: newSize, format: format).image { _ in
            draw(in: CGRect(origin: .zero, size: newSize))
        }
    }

    /// Average color, used for the dynamic player background.
    var averageColor: UIColor? {
        guard let input = CIImage(image: self) else { return nil }
        let extent = CIVector(x: input.extent.origin.x, y: input.extent.origin.y, z: input.extent.size.width, w: input.extent.size.height)
        guard let filter = CIFilter(name: "CIAreaAverage", parameters: [kCIInputImageKey: input, kCIInputExtentKey: extent]),
              let output = filter.outputImage else { return nil }
        var bitmap = [UInt8](repeating: 0, count: 4)
        UIImage.sharedCIContext.render(output, toBitmap: &bitmap, rowBytes: 4, bounds: CGRect(x: 0, y: 0, width: 1, height: 1), format: .RGBA8, colorSpace: nil)
        return UIColor(red: CGFloat(bitmap[0]) / 255, green: CGFloat(bitmap[1]) / 255, blue: CGFloat(bitmap[2]) / 255, alpha: 1)
    }
}
