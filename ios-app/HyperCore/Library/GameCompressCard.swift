import SwiftUI

/// Owned by the app, not by the sheet: reopening a game rejoins the same job.
@MainActor
private final class GameCompression: ObservableObject {
    static let shared = GameCompression()
    @Published private(set) var path: String?
    @Published private(set) var fraction: Double = 0
    @Published private(set) var statusText: String?
    @Published private(set) var statusOk = true
    @Published private(set) var outputPath: String?
    @Published private var cancelBox: CancelFlag?
    var running: Bool { cancelBox != nil }
    func cancel() { cancelBox?.cancel() }

    private final class CancelFlag: @unchecked Sendable {
        let ptr: UnsafeMutablePointer<Int32>
        init() {
            ptr = .allocate(capacity: 1)
            ptr.initialize(to: 0)
        }
        func cancel() { hc_atomic_store_i32(ptr, 1) }
        deinit {
            ptr.deinitialize(count: 1)
            ptr.deallocate()
        }
    }

    func start(path: String, library: LibraryStore, chain: ChainRunner, shelf: Shelf) {
        let prep = ShaderPrep.shared
        guard !running, library.keysPresent, prep.beginStorageMaintenance(chain: chain, shelf: shelf) else {
            shelf.notice = ConsoleStrings.nszCompressBusy
            return
        }
        let flag = CancelFlag()
        let job = LongJob("nsz-compress")
        self.path = path
        outputPath = nil
        cancelBox = flag
        fraction = 0
        statusText = nil
        Task { @MainActor in
            defer {
                self.cancelBox = nil
                job.end()
                prep.endStorageMaintenance()
            }
            let result = await Task.detached(priority: .userInitiated) { [self] in
                Engine.compressGame(path: path, cancel: flag.ptr) { progress in
                    Task { @MainActor in
                        guard self.cancelBox === flag else { return }
                        self.fraction = max(self.fraction, progress)
                    }
                }
            }.value
            self.statusOk = false
            switch result {
            case .success(let outcome) where outcome.skipped:
                self.statusText = outcome.reason == "nothing_compressible"
                    ? ConsoleStrings.nszCompressNothing : ConsoleStrings.nszCompressSkipped
            case .success(let outcome):
                self.outputPath = outcome.newPath
                if let reason = outcome.retained {
                    self.statusText = ConsoleStrings.nszOriginalKept(card: reason == "xci", size: byteText(outcome.compressedBytes))
                } else {
                    self.statusOk = true
                    self.statusText = ConsoleStrings.nszCompressDone(saved: byteText(outcome.freedBytes),
                        before: byteText(outcome.originalBytes), after: byteText(outcome.compressedBytes), rebound: outcome.rebound)
                }
                library.refresh()
            case .failure(.cancelled):
                self.statusText = ConsoleStrings.nszCompressCancelled
            case .failure(.failed(let message)):
                self.statusText = message
                library.refresh()
            }
        }
    }
}

struct GameCompressCard: View {
    let item: ShelfItem
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var chain: ChainRunner
    @EnvironmentObject private var shelf: Shelf
    @ObservedObject private var prep = ShaderPrep.shared
    @ObservedObject private var compression = GameCompression.shared
    @Environment(\.gameAccent) private var accent
    @State private var confirmCompress = false

    private var sourcePath: String? {
        guard let imp = item.importEntry else { return nil }
        let ext = URL(fileURLWithPath: imp.id).pathExtension.lowercased()
        guard ext == "nsp" || ext == "xci" else { return nil }
        return imp.id
    }

    private var busy: Bool {
        chain.running || chain.pausedContainer != nil || RunJournal.running || prep.current != nil || prep.busyElsewhere || prep.clearing || shelf.storageInUse
    }

    var body: some View {
        if let path = sourcePath {
            let ext = URL(fileURLWithPath: path).pathExtension.uppercased()
            let size = item.importEntry?.size ?? item.size
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Image(systemName: "archivebox.fill")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(accent)
                    Text(verbatim: ConsoleStrings.nszCompressTitle)
                        .font(Theme.display(15, .bold))
                        .foregroundStyle(Theme.text)
                    Spacer(minLength: 4)
                    Text(verbatim: ".\(ext) · \(byteText(size))")
                        .font(.system(size: 12, weight: .semibold, design: .monospaced))
                        .foregroundStyle(Theme.muted)
                }
                Text(verbatim: ConsoleStrings.nszCompressDesc)
                    .font(Theme.body(12))
                    .foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)

                if compression.running && compression.path == path {
                    let fraction = compression.fraction
                    VStack(alignment: .leading, spacing: 8) {
                        ProgressView(value: fraction)
                            .progressViewStyle(.linear)
                            .tint(accent)
                        HStack {
                            Text(verbatim: "\(ConsoleStrings.nszCompressing) \(Int((fraction * 100).rounded()))%")
                                .font(Theme.body(12, .semibold))
                                .monospacedDigit()
                                .foregroundStyle(Theme.text)
                            Spacer()
                            Button(ConsoleStrings.nszCompressCancel) {
                                compression.cancel()
                            }
                            .font(Theme.body(12, .semibold))
                            .foregroundStyle(Theme.warn)
                            .buttonStyle(.plain)
                        }
                    }
                } else if compression.path != path || compression.outputPath == nil {
                    if !library.keysPresent {
                        Text(verbatim: ConsoleStrings.nszCompressNeedKeys)
                            .font(Theme.body(12))
                            .foregroundStyle(Theme.warn)
                    } else if busy {
                        Text(verbatim: ConsoleStrings.nszCompressBusy)
                            .font(Theme.body(12))
                            .foregroundStyle(Theme.muted)
                    }
                    CapsuleButton(
                        title: ConsoleStrings.nszCompressButton,
                        symbol: "arrow.down.right.and.arrow.up.left",
                        kind: .secondary,
                        height: 42,
                        font: 14,
                        enabled: library.keysPresent && !busy
                    ) {
                        confirmCompress = true
                    }
                    .consoleTarget("gsh.compress-nsz", layer: .gameSheet, enabled: library.keysPresent && !busy, radius: 14) {
                        confirmCompress = true
                    }
                }

                if compression.path == path, let statusText = compression.statusText {
                    Text(verbatim: statusText)
                        .font(Theme.body(12, .medium))
                        .foregroundStyle(compression.statusOk ? Theme.ok : Theme.warn)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(16)
            .background(
                RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous)
                    .fill(Theme.surface)
                    .overlay(RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous).strokeBorder(Theme.line))
            )
            .alert(ConsoleStrings.nszCompressConfirm, isPresented: $confirmCompress) {
                Button(ConsoleStrings.nszCompressButton) { compression.start(path: path, library: library, chain: chain, shelf: shelf) }
                Button(ConsoleStrings.nszCompressCancel, role: .cancel) {}
            } message: {
                Text(verbatim: ext == "XCI" ? ConsoleStrings.nszCardConfirm : ConsoleStrings.nszCompressConfirmMsg)
            }
        } else if let output = compression.outputPath, item.importEntry?.id == output, let text = compression.statusText {
            Text(verbatim: text).font(Theme.body(12, .medium))
                .foregroundStyle(compression.statusOk ? Theme.ok : Theme.warn)
        }
    }
}
