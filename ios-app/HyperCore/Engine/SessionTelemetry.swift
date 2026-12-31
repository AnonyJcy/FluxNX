import Foundation

/// Poll only new frames and unfinished command buffers. Bound the work after suspension,
/// even when the host no longer retains timestamps for older frame IDs.
struct GPUFrameSampler {
    static let capacity: UInt64 = 256 // two 120 Hz ticks plus completion slack
    private var last: UInt64 = 0
    private var pending: [UInt64] = []
    private(set) var missed: UInt64 = 0
    var sampledThrough: UInt64 { pending.first.map { $0 - 1 } ?? last }

    /// Background time is unmeasured, not a series of missed GPU frames.
    mutating func resume(at frame: UInt64) {
        last = frame
        pending.removeAll()
    }

    mutating func poll(through frame: UInt64, read: (UInt64) -> Double) -> [Double] {
        if frame < last { last = 0; pending.removeAll() }
        let cutoff = frame > Self.capacity ? frame - Self.capacity : 0
        if last < cutoff { missed += cutoff - last }
        var values: [Double] = []
        var retry: [UInt64] = []
        func sample(_ id: UInt64) {
            let ms = read(id)
            if ms.isFinite && ms >= 0 { values.append(ms) } else { retry.append(id) }
        }
        for id in pending {
            if id <= cutoff { missed += 1 } else { sample(id) }
        }
        if last < frame {
            for id in (max(last, cutoff) + 1)...frame { sample(id) }
        }
        pending = retry
        last = frame
        return values
    }
}

/// GPU work completed since the previous poll, not the time between screen presents.
struct GPUInterval {
    let count: Int
    let mean: Double?
    let p95: Double?
    let p99: Double?
    let over50: Int
    let over100: Int

    init(_ samples: [Double]) {
        let sorted = samples.filter { $0.isFinite && $0 > 0 }.sorted()
        let n = sorted.count
        count = n
        mean = n == 0 ? nil : sorted.reduce(0, +) / Double(n)
        p95 = n == 0 ? nil : sorted[(n * 95 - 1) / 100]
        p99 = n == 0 ? nil : sorted[(n * 99 - 1) / 100]
        over50 = n - (sorted.firstIndex { $0 > 50 } ?? n)
        over100 = n - (sorted.firstIndex { $0 > 100 } ?? n)
    }
}

/// Downsampled per-second sample from a play session for the Style H thermal/FPS timeline chart.
struct SessionPoint: Codable, Equatable {
    var tSec: Int
    var fps: Double
    var gpuMs: Double?
    var thermalRaw: Int
    var memMB: Int
}

/// Exact reductions over every observation, independent of the bounded chart history.
struct LiveSessionStats {
    // A power of two plus the endpoint: a full grid can be halved without losing either end.
    static let chartCapacity = 1025
    private var points: [SessionPoint] = []
    private var spacing = 1
    private var observations = 0
    var retainedPointCount: Int { points.count }
    private var fpsSum = 0.0
    private var fpsCount = 0
    private var gpuSum = 0.0
    private var gpuCount = 0
    private var peakThermal = 0
    private var peakMemory = 0
    private(set) var playedSeconds = 0
    private(set) var wasPaused = false

    mutating func append(_ point: SessionPoint) {
        if let last = points.last, point.tSec - last.tSec > 5 { wasPaused = true }
        // Always keep the latest observation (also the pause baseline). If it was
        // between grid points, replace it rather than giving newer history more weight.
        if observations > 0 && (observations - 1) % spacing != 0 { points.removeLast() }
        if points.count == Self.chartCapacity {
            points = stride(from: 0, to: points.count, by: 2).map { points[$0] }
            spacing *= 2
        }
        points.append(point)
        observations += 1
        peakThermal = max(peakThermal, point.thermalRaw)
        peakMemory = max(peakMemory, point.memMB)
        if point.fps.isFinite && point.fps >= 0 {
            fpsSum += point.fps
            fpsCount += 1
        }
        if point.fps > 0 {
            playedSeconds += 1
            if let ms = point.gpuMs, ms.isFinite && ms > 0 {
                gpuSum += ms
                gpuCount += 1
            }
        }
    }

    func snapshot() -> SessionRecord? {
        guard !points.isEmpty else { return nil }
        return SessionRecord(recordedAt: Date(), avgFps: fpsCount > 0 ? fpsSum / Double(fpsCount) : 0,
                             avgGpuMs: gpuCount > 0 ? gpuSum / Double(gpuCount) : nil,
                             peakThermalRaw: peakThermal, peakMemMB: peakMemory,
                             points: SessionTelemetryStore.downsample(points), playedSec: playedSeconds)
    }
}

/// The game's frame rate between two readings of the engine's counters.  A game that draws with NVN counts its own frames (`dm_nvn_frame_count`); one that uses OpenGL or
/// Vulkan leaves that counter at 0, and the pictures put on screen are all there is (`mtl_present_count`).
struct FrameRateCounter: Equatable {
    /// Closer than this, two readings measure nothing (the one `stop` adds).
    static let minInterval: TimeInterval = 0.4

    private var lastNVN: UInt64 = 0
    private var lastPresent: UInt64 = 0
    private var lastAt: TimeInterval
    private(set) var nativeFPS: Double?
    private(set) var outputFPS: Double?
    var nativeIntervalMS: Double? {
        guard let nativeFPS, nativeFPS > 0 else { return nil }
        return 1000 / nativeFPS
    }

    init(startedAt: TimeInterval, nvnFrames: UInt64 = 0, presents: UInt64 = 0) {
        lastAt = startedAt
        lastNVN = nvnFrames
        lastPresent = presents
    }

    /// nil: nothing drawn yet, the first reading of a counter (it only sets the base), or a reading too close to the last one.  0: a second with no new picture.
    mutating func reading(nvnFrames: UInt64, presents: UInt64, at now: TimeInterval) -> Double? {
        let dt = now - lastAt
        guard dt >= Self.minInterval else {
            nativeFPS = nil
            outputFPS = nil
            return nil
        }
        // Keep two independent baselines. A game's first NVN frame must not reset the
        // presentation rate, and a present-only renderer has no measured native FPS.
        func rate(_ current: UInt64, since base: UInt64) -> Double? {
            guard base > 0, current >= base else { return nil }
            return Double(current - base) / dt
        }
        nativeFPS = rate(nvnFrames, since: lastNVN)
        outputFPS = rate(presents, since: lastPresent)
        let switched = (lastNVN > 0) != (nvnFrames > 0)
        (lastNVN, lastPresent, lastAt) = (nvnFrames, presents, now)
        guard !switched else { return nil }
        return nvnFrames > 0 ? nativeFPS : outputFPS
    }
}

/// Persisted summary & timeline of a game's most recent play session (`Documents/games/<tid>/last_session.json`).
struct SessionRecord: Codable, Equatable {
    var recordedAt: Date
    var avgFps: Double
    var avgGpuMs: Double?
    var peakThermalRaw: Int
    var peakMemMB: Int
    var points: [SessionPoint]
    /// The seconds really played (`SessionHistory.playedSeconds` of every point, counted before they are reduced to 60); nil in an earlier record.
    var playedSec: Int?

    /// The seconds played, not the wall clock: the time the app spent suspended is in the points' times, not in the game.
    var durationSec: Int {
        playedSec ?? points.last?.tSec ?? 0
    }

    /// The game ran above 30 images a second: only then does a cap of 30 change anything.
    var ranAbove30: Bool { avgFps > 31 }

    /// The session's mean frame rate, every second counted: one with no new frame (a freeze, a long loading) is a 0, not a missing sample.
    /// The meter takes no point before the game's first frame nor in the background, so the boot and the shader preparation are not in it.
    static func averageFps(_ points: [SessionPoint]) -> Double {
        let v = points.map(\.fps).filter { $0.isFinite && $0 >= 0 }
        return v.isEmpty ? 0 : v.reduce(0, +) / Double(v.count)
    }

    /// The GPU times of the seconds that drew something: on a frozen game the meter's rolling mean only repeats its last frames.
    private static func gpuSamples(_ points: [SessionPoint]) -> [Double] {
        points.filter { $0.fps > 0 }.compactMap(\.gpuMs).filter { $0.isFinite && $0 > 0 }
    }

    /// The GPU p95 an advice can rest on; nil when the session is too short or drew images in too few of its points.
    var gpuP95ForAdvice: Double? {
        guard durationSec >= 60 else { return nil }
        let v = Self.gpuSamples(points).sorted()
        guard v.count >= 10 else { return nil }
        return v[min(v.count - 1, Int((Double(v.count - 1) * 0.95).rounded()))]
    }

    /// The session's mean GPU time: the mean of its per-second samples that have one. (The record used to take the meter's rolling mean of
    /// its last few hundred frames at the moment of the save, so the « session » figure was the last seconds'.)
    static func averageGpuMs(_ points: [SessionPoint]) -> Double? {
        let v = gpuSamples(points)
        return v.isEmpty ? nil : v.reduce(0, +) / Double(v.count)
    }

    var thermalDisplayLabel: String {
        switch peakThermalRaw {
        case 0: return String(localized: "Nominal")
        case 1: return String(localized: "Correct")
        case 2: return String(localized: "Sérieux")
        default: return String(localized: "Critique")
        }
    }
}

enum SessionTelemetryStore {
    private static let cacheLock = NSLock()
    private static var cache: [String: SessionRecord?] = [:]

    private static func cacheKey(titleID: String, documentsDir: URL) -> String {
        "\(documentsDir.path)|\(titleID.trimmingCharacters(in: .whitespacesAndNewlines).uppercased())"
    }

    static func clearCache() {
        cacheLock.lock()
        cache.removeAll()
        cacheLock.unlock()
    }
    static func url(for titleID: String, documentsDir: URL) -> URL {
        let tid = titleID.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        return documentsDir.appendingPathComponent("games/\(tid)/last_session.json")
    }

    static func downsample(_ points: [SessionPoint], maxPoints: Int = 60) -> [SessionPoint] {
        guard maxPoints >= 2, points.count > maxPoints else { return points }
        var out: [SessionPoint] = []
        out.reserveCapacity(maxPoints)
        let step = Double(points.count - 1) / Double(maxPoints - 1)
        for i in 0..<maxPoints {
            let idx = min(points.count - 1, Int((Double(i) * step).rounded()))
            out.append(points[idx])
        }
        return out
    }

    @discardableResult
    static func save(_ record: SessionRecord, titleID: String, documentsDir: URL) -> Bool {
        let tid = titleID.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !tid.isEmpty else { return false }
        let dst = url(for: tid, documentsDir: documentsDir)
        let dir = dst.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var normalized = record
        normalized.points = downsample(record.points, maxPoints: 60)
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        guard let data = try? enc.encode(normalized) else { return false }
        let ok = (try? data.write(to: dst, options: .atomic)) != nil
        if ok {
            let key = cacheKey(titleID: tid, documentsDir: documentsDir)
            cacheLock.lock()
            cache[key] = normalized
            cacheLock.unlock()
        }
        return ok
    }

    static func load(titleID: String, documentsDir: URL) -> SessionRecord? {
        let tid = titleID.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !tid.isEmpty else { return nil }
        let key = cacheKey(titleID: tid, documentsDir: documentsDir)
        cacheLock.lock()
        if let hit = cache[key] {
            cacheLock.unlock()
            return hit
        }
        cacheLock.unlock()
        let src = url(for: tid, documentsDir: documentsDir)
        let rec: SessionRecord?
        if let data = try? Data(contentsOf: src) {
            let dec = JSONDecoder()
            dec.dateDecodingStrategy = .iso8601
            rec = try? dec.decode(SessionRecord.self, from: data)
        } else {
            rec = nil
        }
        cacheLock.lock()
        cache[key] = rec
        cacheLock.unlock()
        return rec
    }
}
