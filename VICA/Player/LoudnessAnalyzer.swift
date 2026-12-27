import Foundation
import AVFoundation
import Accelerate

/// Fast, persistent multi-point RMS loudness analyzer (< 10 ms per uncached track)
/// used for Spotify-style track volume normalization (-19 / -14 / -11 dBFS).
final class LoudnessAnalyzer {
    static let shared = LoudnessAnalyzer()

    private let cacheURL = FileLocations.appSupport.appendingPathComponent("loudness_cache.json")
    private let lock = NSLock()
    private let analysisQueue = DispatchQueue(label: "com.enes.vica.loudness", qos: .userInitiated)
    private let ioQueue = DispatchQueue(label: "com.enes.vica.loudness.io", qos: .utility)

    /// Maps `song.id.uuidString` -> gated RMS loudness in dBFS (e.g. `-12.4`).
    private var rmsCache: [String: Float] = [:]
    private var inFlight: Set<String> = []
    private var pendingCallbacks: [String: [(Float) -> Void]] = [:]
    private var saveWorkItem: DispatchWorkItem?

    private init() {
        loadCache()
    }

    // MARK: - Public Lookup & Calculation

    func cachedRmsDb(for songID: UUID) -> Float? {
        let key = songID.uuidString
        lock.lock()
        defer { lock.unlock() }
        return rmsCache[key]
    }

    /// Computes clamped dB adjustment (`targetDb - measuredRmsDb`) for a given normalization profile.
    func gainDb(forMeasuredRms measuredRmsDb: Float, level: NormalizationLevel) -> Float {
        let rawDelta = level.targetDb - measuredRmsDb
        return min(max(rawDelta, -11.0), level.maxBoostDb)
    }

    /// Computes linear amplitude multiplier (`10^(dB / 20)`) for `AVAudioMixerNode.outputVolume`.
    func linearGain(forMeasuredRms measuredRmsDb: Float, level: NormalizationLevel) -> Float {
        let db = gainDb(forMeasuredRms: measuredRmsDb, level: level)
        return powf(10.0, db / 20.0)
    }

    func cachedGainDb(for songID: UUID, level: NormalizationLevel) -> Float? {
        guard let rms = cachedRmsDb(for: songID) else { return nil }
        return gainDb(forMeasuredRms: rms, level: level)
    }

    /// Analyzes the song's gated RMS loudness across 5 distributed short windows if not already cached.
    /// Always invokes `completion` on `DispatchQueue.main` with the measured RMS (dBFS).
    func analyze(song: Song, completion: @escaping (Float) -> Void) {
        let key = song.id.uuidString
        let fileURL = song.fileURL

        lock.lock()
        if let cached = rmsCache[key] {
            lock.unlock()
            if Thread.isMainThread {
                completion(cached)
            } else {
                DispatchQueue.main.async { completion(cached) }
            }
            return
        }
        pendingCallbacks[key, default: []].append(completion)
        if inFlight.contains(key) {
            lock.unlock()
            return
        }
        inFlight.insert(key)
        lock.unlock()

        analysisQueue.async { [weak self] in
            guard let self = self else { return }
            let measured = Self.measureGatedRmsDb(url: fileURL)

            self.lock.lock()
            if let valid = measured {
                self.rmsCache[key] = valid
            }
            self.inFlight.remove(key)
            let callbacks = self.pendingCallbacks.removeValue(forKey: key) ?? []
            self.lock.unlock()

            if measured != nil {
                self.scheduleSave()
            }

            let resolvedRms = measured ?? -14.0
            DispatchQueue.main.async {
                for cb in callbacks {
                    cb(resolvedRms)
                }
            }
        }
    }

    func removeEntries(for ids: Set<UUID>) {
        guard !ids.isEmpty else { return }
        var removed = false
        lock.lock()
        for id in ids {
            if rmsCache.removeValue(forKey: id.uuidString) != nil {
                removed = true
            }
        }
        lock.unlock()
        if removed {
            scheduleSave()
        }
    }

    func clearCache() {
        lock.lock()
        rmsCache.removeAll()
        lock.unlock()
        saveWorkItem?.cancel()
        saveWorkItem = nil
        try? FileManager.default.removeItem(at: cacheURL)
    }

    // MARK: - Fast SIMD Multi-Point RMS Measurement

    private static func measureGatedRmsDb(url: URL) -> Float? {
        guard FileManager.default.fileExists(atPath: url.path),
              let file = try? AVAudioFile(forReading: url) else {
            return nil
        }

        let format = file.processingFormat
        let totalFrames = file.length
        let channels = Int(format.channelCount)
        guard totalFrames > 512, channels > 0 else { return nil }

        let windowFrames: AVAudioFrameCount = AVAudioFrameCount(min(AVAudioFramePosition(4096), totalFrames))
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: windowFrames) else {
            return nil
        }

        // Sample 5 representative sections (15%..85%), skipping silent intro/outro
        let anchors: [Double] = totalFrames > 32768
            ? [0.15, 0.32, 0.50, 0.68, 0.85]
            : [0.20, 0.50, 0.80]

        var windowMeanSquares: [Float] = []
        windowMeanSquares.reserveCapacity(anchors.count)

        let maxStart = max(0, totalFrames - AVAudioFramePosition(windowFrames))
        for ratio in anchors {
            let startFrame = min(maxStart, max(0, AVAudioFramePosition(Double(totalFrames) * ratio)))
            file.framePosition = startFrame
            buffer.frameLength = 0
            do {
                try file.read(into: buffer, frameCount: windowFrames)
            } catch {
                continue
            }

            let count = Int(buffer.frameLength)
            guard count > 0, let channelData = buffer.floatChannelData else { continue }

            var frameMeanSqSum: Float = 0
            for ch in 0..<channels {
                var chMeanSq: Float = 0
                vDSP_measqv(channelData[ch], 1, &chMeanSq, vDSP_Length(count))
                if chMeanSq.isFinite {
                    frameMeanSqSum += chMeanSq
                }
            }
            let avgMeanSq = frameMeanSqSum / Float(channels)
            // Absolute silence gate at ~ -58 dBFS
            if avgMeanSq > 1.58e-6 {
                windowMeanSquares.append(avgMeanSq)
            }
        }

        guard let peakWindowEnergy = windowMeanSquares.max(), peakWindowEnergy > 0 else {
            return -20.0
        }

        // Relative gate (-12 dB below loudest sampled section) so quiet breakdowns don't inflate chorus volume
        let relativeThreshold = peakWindowEnergy * 0.0631
        let gated = windowMeanSquares.filter { $0 >= relativeThreshold }
        let activeWindows = gated.isEmpty ? windowMeanSquares : gated
        let integratedMeanSq = activeWindows.reduce(0, +) / Float(activeWindows.count)

        let rmsDb = 10.0 * log10f(max(integratedMeanSq, 1.0e-9))
        guard rmsDb.isFinite else { return nil }
        return min(max(rmsDb, -42.0), -0.5)
    }

    // MARK: - Persistence

    private func loadCache() {
        guard let data = try? Data(contentsOf: cacheURL),
              let decoded = try? JSONDecoder().decode([String: Float].self, from: data) else {
            return
        }
        lock.lock()
        rmsCache = decoded
        lock.unlock()
    }

    private func scheduleSave() {
        saveWorkItem?.cancel()
        let url = cacheURL
        let work = DispatchWorkItem { [weak self] in
            guard let self = self else { return }
            self.lock.lock()
            let snapshot = self.rmsCache
            self.lock.unlock()
            if let data = try? JSONEncoder().encode(snapshot) {
                try? data.write(to: url, options: .atomic)
            }
        }
        saveWorkItem = work
        ioQueue.asyncAfter(deadline: .now() + 0.6, execute: work)
    }
}
