import Foundation

/// Shared by the two refill workers under their cursor lock. A waiting worker owns
/// no entry: skip, a second service interruption, or a pressure change can intervene.
struct BootRefillSchedule {
    enum Action: Equatable { case compile(Int), wait(TimeInterval), finish }
    private var next = 0
    private var resumeAt: TimeInterval = 0

    mutating func serviceInterrupted(at now: TimeInterval) {
        resumeAt = max(resumeAt, now + 2)
    }

    mutating func claim(total: Int, worker: Int, now: TimeInterval, thermal: Int, available: Int) -> Action {
        guard next < total else { return .finish }
        if now < resumeAt { return .wait(min(0.05, resumeAt - now)) }
        // The first worker always makes progress. Zero means no usable memory reading.
        if worker != 0 && (thermal >= 2 || (available > 0 && available < 900 * 1024 * 1024)) {
            return .wait(0.05)
        }
        defer { next += 1 }
        return .compile(next)
    }
}

/// What a « Préparer les shaders » run covers.
enum ShaderPrepScope: String, Equatable {
    case start, all
}

/// Pure, UI-independent snapshot of a game's shader preparation plan, shared by `ShaderPrep`,
/// `ShaderPrepSection`, `ShaderPrepMenuItem`, and `Shelf` so every view and play guard agrees.
struct ShaderPrepPlanState: Equatable {
    var total = 0
    var prepared = 0
    var doneCapMiB: Int? = nil
    var startTotal = 0
    var startDoneCapMiB: Int? = nil
    var seen = 0
    var nothing: String? = nil
}

/// Primary button state for a game's « Préparer les shaders » card.
enum ShaderPrepPrimaryAction: Equatable {
    case unavailable
    case complete
    case startReady
    case resume
    case prepare
}

/// Single source of truth for shader-preparation completeness, default scope, and play prompting.
enum ShaderPrepPolicy {
    static func capSatisfied(_ doneCapMiB: Int?, sourceCapMiB: Int) -> Bool {
        guard let doneCap = doneCapMiB else { return false }
        if doneCap == 0 { return true }
        return sourceCapMiB > 0 && doneCap >= sourceCapMiB
    }

    /// Whether the game's libraries are all prepared (either all libraries or up to the active MiB cap,
    /// read from `prepare.done`); a game with nothing to prepare counts as ready.
    static func isComplete(_ plan: ShaderPrepPlanState, sourceCapMiB: Int) -> Bool {
        if plan.nothing != nil || plan.total == 0 || plan.prepared >= plan.total { return true }
        return capSatisfied(plan.doneCapMiB, sourceCapMiB: sourceCapMiB)
    }

    /// Whether « Début du jeu » is prepared: a whole preparation covers it, else a run of that scope
    /// that finished (read from `prepare.start.done`, up to the active MiB cap like `isComplete`).
    static func isStartReady(_ plan: ShaderPrepPlanState, sourceCapMiB: Int) -> Bool {
        if isComplete(plan, sourceCapMiB: sourceCapMiB) {
            return plan.nothing == nil && plan.total > 0
        }
        guard plan.nothing == nil else { return false }
        return capSatisfied(plan.startDoneCapMiB, sourceCapMiB: sourceCapMiB)
    }

    /// « Début du jeu » when the plan has a `seen` group, else the whole plan. When « Début du jeu » is
    /// already prepared and the whole preparation is not, « Tout »: the sheet must not open on a disabled
    /// « Début du jeu prêt » button when there is more to do.
    static func defaultScope(_ plan: ShaderPrepPlanState?, sourceCapMiB: Int) -> ShaderPrepScope {
        guard let plan, plan.seen > 0 else { return .all }
        return isStartReady(plan, sourceCapMiB: sourceCapMiB) && !isComplete(plan, sourceCapMiB: sourceCapMiB) ? .all : .start
    }

    /// Whether tapping « Jouer » should warn the user that shaders are not prepared yet.
    /// Does not prompt once the full pack is complete, once « Début du jeu » is ready, or when at most
    /// 25 libraries remain.
    static func shouldPromptBeforePlay(_ plan: ShaderPrepPlanState, sourceCapMiB: Int) -> Bool {
        if isComplete(plan, sourceCapMiB: sourceCapMiB) || isStartReady(plan, sourceCapMiB: sourceCapMiB) {
            return false
        }
        return max(0, plan.total - plan.prepared) > 25
    }

    static func primaryAction(_ plan: ShaderPrepPlanState?, scope: ShaderPrepScope, sourceCapMiB: Int) -> ShaderPrepPrimaryAction {
        guard let plan, plan.nothing == nil, plan.total > 0 else { return .unavailable }
        if isComplete(plan, sourceCapMiB: sourceCapMiB) { return .complete }
        if scope == .start && isStartReady(plan, sourceCapMiB: sourceCapMiB) { return .startReady }
        if plan.prepared > 0 && plan.prepared < plan.total { return .resume }
        return .prepare
    }

    static func canStart(_ action: ShaderPrepPrimaryAction) -> Bool {
        action == .resume || action == .prepare
    }

    static func showReset(_ plan: ShaderPrepPlanState?, sourceCapMiB: Int) -> Bool {
        guard let plan else { return false }
        if plan.prepared > 0 { return true }
        return plan.nothing == nil && plan.total > 0
            && (isComplete(plan, sourceCapMiB: sourceCapMiB) || isStartReady(plan, sourceCapMiB: sourceCapMiB))
    }

    /// Whether the run iOS offers while the phone charges starts now.  Not from « chaud » on (`ProcessInfo.ThermalState.serious`), whatever « Pause quand l'iPhone chauffe »
    /// says: nobody waits for it, and another charge will do.
    static func overnightMayStart(thermalRaw: Int) -> Bool { thermalRaw < 2 }

    /// A game asked for again while it is in the queue: a queue that is stopped with nothing under way (loaded at launch) does not start by itself, so asking is asking
    /// to run it. An exported app shows no « Reprendre la file »: « Préparer » is its only way.
    static func resumesQueued(stopped: Bool, underWay: Bool) -> Bool { stopped && !underWay }

    /// A file of a picked `pso/` folder (`dm/gfx/tools/pso_offline.py`'s output): its name, its size, and for `prebuilt.tsv` its text.
    struct PsoImportEntry: Equatable {
        let name: String
        let size: Int
        let text: String?
    }

    /// Which files of a picked `pso/` folder are imported, and whether they make an offline archive the host uses (`DM_PSO_BUNDLE`,
    /// `profile.rs`: a `prebuilt.tsv` or at least one `.mtl4a`). An empty file is left out; `prebuilt.tsv` is kept only when it is the
    /// host's prebuild stamp (`pso_offline.py` `stamp`: a `chain\t<version>` row first, then `depth` and `pairs`).
    static func psoImportSelection(_ entries: [PsoImportEntry]) -> (names: [String], active: Bool) {
        let allowed: Set<String> = ["mtl4a", "keys", "tsv"]
        var names: [String] = []
        var active = false
        for e in entries {
            let ext = (e.name as NSString).pathExtension.lowercased()
            guard allowed.contains(ext), e.size > 0 else { continue }
            if e.name.lowercased() == "prebuilt.tsv" {
                guard isPrebuiltStamp(e.text ?? "") else { continue }
                active = true
            } else if ext == "mtl4a" {
                active = true
            }
            names.append(e.name)
        }
        return (names, active)
    }

    /// `prebuilt.tsv` as `pso_offline.py` writes it: its first non-comment row is `chain\t<version>`, and it has a `pairs` row.
    static func isPrebuiltStamp(_ text: String) -> Bool {
        let rows = text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.hasPrefix("#") }
        guard let first = rows.first, first.hasPrefix("chain\t"), first.count > "chain\t".count else { return false }
        return rows.contains { $0.hasPrefix("pairs\t") }
    }
}

/// Snapshot of a game's local temporary GPU pipeline archive (`MTLBinaryArchive`: `pipelines-*.mtlarchive` / `layer-pipelines-*.mtlarchive`; Metal 4, the default for NVN
/// games: `pso_archive/*.mtl4a`).
struct GpuArchiveStatus: Equatable {
    /// Counts advertised by archive names, key indexes or legacy headers; not unique pipelines or runtime hits.
    var archivedPipelines = 0
    var archiveBytes: Int64 = 0
    var archiveFiles = 0
    var uncountedFiles = 0
    var archiveReadFailed = false
    var staleOS = false
    var userPipelines = 0
    var userListBytes: Int64 = 0
    var userListReadFailed = false
    var hasSeedManifest = false
    var armed = false

    var canPrecompile: Bool { userPipelines > 0 || hasSeedManifest }

    mutating func recordArchive(size: Int64, pipelines: Int) {
        archiveFiles += 1
        let bytes = archiveBytes.addingReportingOverflow(size)
        if bytes.overflow { archiveReadFailed = true } else { archiveBytes = bytes.partialValue }
        let count = archivedPipelines.addingReportingOverflow(pipelines)
        if pipelines <= 0 || count.overflow { uncountedFiles += 1 } else { archivedPipelines = count.partialValue }
    }
}

/// Inspects a game's temporary GPU binary archive and manages the one-shot full pre-compile arming
/// (`DM_PSO_PREPARE_PERCENT=100`, `DM_PSO_USER_FIRST=1`, `DM_PSO_BINARY_ARCHIVE=1`) consumed on the next launch.
enum GpuArchivePrepLogic {
    static let markerFileName = "gpu_archive_precompile.flag"

    private static func hasMarker(_ gameDir: URL) -> Bool {
        let url = gameDir.appendingPathComponent(markerFileName)
        return (try? url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true
    }

    /// The Metal 4 archive's folder beside `pso_user.tsv` (`nvn_mtl.m`): `<seq>-<pipelines>.mtl4a` and `p<seq>.mtl4a`, an index beside each (`.keys`), what was prebuilt.
    static let metal4Folder = "pso_archive"

    /// How many pipelines a `.mtl4a` file holds: its name says it, else its index does (`arch_keys_write`: 8 bytes of magic, « complete », the count, both 32 bits).  0: unknown.
    static func metal4Pipelines(_ name: String, in dir: URL) -> Int {
        let stem = (name as NSString).deletingPathExtension
        if let dash = stem.lastIndex(of: "-"), let n = Int(stem[stem.index(after: dash)...]), n > 0 { return n }
        guard let h = try? FileHandle(forReadingFrom: dir.appendingPathComponent(stem + ".keys")) else { return 0 }
        defer { try? h.close() }
        guard let head = try? h.read(upToCount: 16), head.count == 16, head.prefix(7) == Data("DMPSOIX".utf8) else { return 0 }
        return head.suffix(4).reversed().reduce(0) { $0 << 8 | Int($1) }
    }

    private static func isArchivePayload(_ name: String) -> Bool {
        (name.hasPrefix("pipelines-") || name.hasPrefix("layer-pipelines-")) && name.hasSuffix(".mtlarchive")
    }

    /// Legacy hosts write either the OS string alone or that string plus a parenthesized build.
    /// Never infer incompatibility from an absent, oversized or contradictory header.
    private static func legacyHeader(_ payload: URL, currentOS: String) -> (count: Int, stale: Bool) {
        guard let file = try? FileHandle(forReadingFrom: payload.appendingPathExtension("hdr")) else { return (0, false) }
        defer { try? file.close() }
        guard let data = try? file.read(upToCount: 16 * 1024 + 1), data.count <= 16 * 1024,
              let header = String(data: data, encoding: .utf8) else { return (0, false) }
        var count = 0
        var versions: [String] = []
        for line in header.split(whereSeparator: { $0.isNewline }) {
            if line.hasPrefix("pipelines="), let n = Int(line.dropFirst(10)) { count = max(0, n) }
            if line.hasPrefix("os=") { versions.append(String(line.dropFirst(3))) }
        }
        guard !currentOS.isEmpty, versions.count == 1, let os = versions.first, !os.isEmpty else { return (count, false) }
        return (count, os != currentOS && !os.hasPrefix(currentOS + " ("))
    }

    private static func isArchiveArtifact(_ name: String) -> Bool {
        if name == "pso_tail.tsv" { return true }
        guard name.hasPrefix("pipelines-") || name.hasPrefix("layer-pipelines-") else { return false }
        return name.hasSuffix(".mtlarchive")
            || name.hasSuffix(".mtlarchive.hdr")
            || name.hasSuffix(".mtlarchive.tmp")
            || name.hasSuffix(".mtlarchive.fail")
    }

    /// Count R/C/M rows (not shaders, comments or unique keys). Keep two bytes of state across chunk boundaries.
    /// A missing list is normal; an unreadable list is not a measurement of zero.
    private static func userList(at url: URL) throws -> (rows: Int, bytes: Int64) {
        guard try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
            throw CocoaError(.fileReadUnknown)
        }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var rows = 0, bytes: Int64 = 0
        var atStart = true, expectsTab = false
        while let chunk = try handle.read(upToCount: 64 * 1024), !chunk.isEmpty {
            try Task.checkCancellation()
            bytes += Int64(chunk.count)
            for byte in chunk {
                if expectsTab && byte == 9 { rows += 1 }
                expectsTab = atStart && (byte == 82 || byte == 67 || byte == 77) // R, C, M
                atStart = byte == 10 || byte == 13
            }
        }
        return (rows, bytes)
    }

    static func countUserPipelines(at url: URL) -> Int {
        (try? userList(at: url).rows) ?? 0
    }

    /// Reads the game's archive status from `gameDir` and optional `manifestDirs` (`pso_manifest.tsv[.gz]`).
    static func inspect(
        gameDir: URL,
        manifestDirs: [URL] = [],
        currentOS: String = ProcessInfo.processInfo.operatingSystemVersionString
    ) -> GpuArchiveStatus {
        let fm = FileManager.default
        var status = GpuArchiveStatus()
        status.armed = hasMarker(gameDir)
        let userURL = gameDir.appendingPathComponent("pso_user.tsv")
        do {
            let list = try userList(at: userURL)
            status.userPipelines = list.rows
            status.userListBytes = list.bytes
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            // A game that has not learned anything yet need not have a list.
        } catch {
            status.userListReadFailed = true
        }
        guard !Task.isCancelled else { return status }

        status.hasSeedManifest = ([gameDir] + manifestDirs).contains { dir in
            ["pso_manifest.tsv.gz", "pso_manifest.tsv"].contains { name in
                let info = try? dir.appendingPathComponent(name).resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
                return info?.isRegularFile == true && (info?.fileSize ?? 0) > 0
            }
        }

        func archives(in dir: URL, matching: (String) -> Bool) -> [(String, Int64)] {
            do {
                let entries = try fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey])
                var files: [(String, Int64)] = []
                for entry in entries where matching(entry.lastPathComponent) {
                    if Task.isCancelled { break }
                    guard let values = try? entry.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
                          values.isRegularFile == true, let size = values.fileSize, size > 0 else {
                        status.archiveReadFailed = true
                        continue
                    }
                    files.append((entry.lastPathComponent, Int64(size)))
                }
                return files
            } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
                return []
            } catch {
                status.archiveReadFailed = true
                return []
            }
        }

        for (name, size) in archives(in: gameDir, matching: isArchivePayload) {
            if Task.isCancelled { return status }
            let header = legacyHeader(gameDir.appendingPathComponent(name), currentOS: currentOS)
            if header.stale { status.staleOS = true }
            status.recordArchive(size: size, pipelines: header.count)
        }
        let metal4 = gameDir.appendingPathComponent(metal4Folder, isDirectory: true)
        for (name, size) in archives(in: metal4, matching: { $0.hasSuffix(".mtl4a") }) {
            if Task.isCancelled { return status }
            status.recordArchive(size: size, pipelines: metal4Pipelines(name, in: metal4))
        }
        return status
    }

    /// Removes all `.mtlarchive`, `.hdr`, `.tmp`, `.fail`, and `pso_tail.tsv` files in `gameDir`, and the Metal 4 archive's folder (the engine makes it again).
    /// `metal4` false leaves that one: after an iOS update the engine itself drops the files it cannot open any more.
    @discardableResult
    static func clearArchives(gameDir: URL, metal4: Bool = true) -> Int {
        let fm = FileManager.default
        let entries = (try? fm.contentsOfDirectory(atPath: gameDir.path)) ?? []
        var removed = 0
        for name in entries where isArchiveArtifact(name) {
            if (try? fm.removeItem(at: gameDir.appendingPathComponent(name))) != nil {
                removed += 1
            }
        }
        if metal4 {
            let dir = gameDir.appendingPathComponent(metal4Folder, isDirectory: true)
            let files = (try? fm.contentsOfDirectory(atPath: dir.path))?.count ?? 0
            if (try? fm.removeItem(at: dir)) != nil { removed += files }
        }
        return removed
    }

    /// Arms a one-shot full GPU archive pre-compile for the next launch of this game.
    @discardableResult
    static func armPrecompile(gameDir: URL, clearExisting: Bool = false,
                              currentOS: String = ProcessInfo.processInfo.operatingSystemVersionString) -> Bool {
        let marker = gameDir.appendingPathComponent(markerFileName)
        do {
            try FileManager.default.createDirectory(at: gameDir, withIntermediateDirectories: true)
            try "1\n".write(to: marker, atomically: true, encoding: .utf8)
        } catch {
            return false
        }
        // A stale render archive says nothing about compute, GL/VK, Metal 4 or the learned tail.
        // Recheck each file after arming; a failed marker write must leave all caches intact.
        let fm = FileManager.default
        if clearExisting, let entries = try? fm.contentsOfDirectory(atPath: gameDir.path) {
            for name in entries where isArchivePayload(name) {
                let payload = gameDir.appendingPathComponent(name)
                guard (try? payload.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true,
                      legacyHeader(payload, currentOS: currentOS).stale,
                      (try? fm.removeItem(at: payload)) != nil else { continue }
                for ext in ["hdr", "fail", "tmp"] {
                    let sidecar = payload.appendingPathExtension(ext)
                    if (try? sidecar.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true {
                        try? fm.removeItem(at: sidecar)
                    }
                }
            }
        }
        return true
    }

    /// Cancels a previously armed one-shot GPU archive pre-compile.
    static func cancelPrecompile(gameDir: URL) {
        guard hasMarker(gameDir) else { return }
        try? FileManager.default.removeItem(at: gameDir.appendingPathComponent(markerFileName))
    }

    /// The same overrides, the marker left in place: a launch that can still be refused removes it (`cancelPrecompile`) once it is sure to boot.
    static func armedPrecompile(gameDir: URL) -> [(String, String)] {
        guard hasMarker(gameDir) else { return [] }
        return [
            ("DM_PSO_PREPARE_PERCENT", "100"),
            ("DM_PSO_USER_FIRST", "1"),
            ("DM_PSO_BINARY_ARCHIVE", "1"),
            // the shader pairs too (engine 0995 leaves a long list of them for after the first picture): the player asked for all of it, and can skip it (`BootOverlay`)
            ("DM_PSO_PREBUILD_HEAD", "all"),
        ]
    }
}

/// What holds the first picture back, as the engine's log says it (`nvn_mtl.m`, the prepare step). The engine builds the first lines of the pipeline lists, writes them into the
/// archive, then the bases of the game's shader pairs when few are left (all of them, however many, before engine 0995: Breath of the Wild's 15,631 took five minutes behind a
/// panel that stood at « 2 058 / 2 058 »).
enum BootStep: Equatable {
    case lists(done: Int, total: Int)
    case pairs(done: Int, total: Int)
    /// so many pipelines being written: Metal says nothing of how far a write is
    case writing(Int)
    /// the steps are over: the game itself is starting
    case starting

    /// done / total, when the step has them.
    var count: (done: Int, total: Int)? {
        switch self {
        case .lists(let d, let t), .pairs(let d, let t): return (d, t)
        case .writing, .starting: return nil
        }
    }
    /// The player waits for it: it can be skipped (`mtl_prepare_skip`).
    var blocks: Bool { self != .starting }
}

enum BootStepLogic {
    /// Seconds of steps before the first picture after which the panel offers to skip them.
    static let skipAfter = 10

    /// Engine log line emitted when `DM_PSO_PREPARE=0` disables blocking preparation before frame 0.
    static let noPrepareLine = "DM_PSO_PREPARE=0: the pipeline prewarm runs in the background"

    /// True when the engine log states that no blocking pipeline preparation runs before frame 0.
    static func hasNoPrepare(in text: String) -> Bool {
        text.contains(noPrepareLine)
    }

    private enum Kind { case lists, listsDone, pairs, pairsStart, writing, starting }
    /// The engine's lines, each with its counts first. `head X of Y lines done` has no `pipeline prepare: <digit>`: it is only the first part of the list, on its own.
    private static let lines: [(Kind, NSRegularExpression)] = [
        (.lists, #"pipeline prepare: (\d+) of (\d+) lines"#),
        (.listsDone, #"pipeline prepare: (\d+) lines \("#),
        (.pairs, #"pipeline prepare: (\d+) of (\d+) shader pairs"#),
        (.writing, #"pipeline prepare: writing (\d+) new pipelines"#),
        // the engines before 0995 say where they are every 1,000 pairs
        (.pairs, #"pipeline prebuild: (\d+) of (\d+) pairs,"#),
        (.pairsStart, #"pipeline prebuild: (\d+) shader pairs of [^\n]*before the first frame\)"#),
        (.starting, #"pipeline prepare: (\d+) of the game's|pipeline prebuild (?:done|stopped)|pipeline prewarm tail: started|the first frame does not wait|(?:compiles still under way finish in the background)|DM_PSO_PREPARE=0: the pipeline prewarm runs in the background"#),
    ].compactMap { k, p in (try? NSRegularExpression(pattern: p)).map { (k, $0) } }

    /// The engine's last word on its steps (0995), however they ended: a player's skip, a stalled compile, a count short of its total. Its worker threads may still say a count after it.
    private static let over = "pipeline prepare: over after"

    /// The last step `text` speaks of, nil when it speaks of none.
    static func last(in text: String) -> BootStep? {
        if text.contains(over) { return .starting }
        var best: (at: Int, step: BootStep)?
        let whole = NSRange(text.startIndex..., in: text)
        for (kind, regex) in lines {
            for m in regex.matches(in: text, range: whole) where m.range.location >= (best?.at ?? 0) {
                func n(_ i: Int) -> Int { i < m.numberOfRanges ? Range(m.range(at: i), in: text).flatMap { Int(text[$0]) } ?? 0 : 0 }
                let step: BootStep
                switch kind {
                case .lists: step = .lists(done: min(n(1), n(2)), total: n(2))
                case .listsDone: step = .lists(done: n(1), total: n(1))
                case .pairs: step = .pairs(done: min(n(1), n(2)), total: n(2))
                case .pairsStart: step = .pairs(done: 0, total: n(1))
                case .writing: step = .writing(n(1))
                case .starting: step = .starting
                }
                if let c = step.count, c.total <= 0 { continue }
                best = (m.range.location, step)
            }
        }
        return best?.step
    }

    /// The step the panel shows once the log has said `new` after `old`: a count never goes back within one step, and nothing blocks again once the game is starting.
    static func next(_ old: BootStep?, _ new: BootStep) -> BootStep {
        switch (old, new) {
        case (.starting?, _): return .starting
        case (.lists(let d, let t)?, .lists(let e, let u)) where t == u: return .lists(done: max(d, e), total: t)
        case (.pairs(let d, let t)?, .pairs(let e, let u)) where t == u: return .pairs(done: max(d, e), total: t)
        default: return new
        }
    }

    /// Whether to offer the skip: the engine can (`mtl_prepare_skip`), a step holds the picture back and has done so for a while.
    static func offersSkip(step: BootStep?, seconds: Int, engineCan: Bool, asked: Bool) -> Bool {
        engineCan && !asked && step?.blocks == true && seconds >= skipAfter
    }
}
