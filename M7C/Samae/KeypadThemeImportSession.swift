// SPDX-License-Identifier: GPL-3.0-only
import Combine
import Foundation

/// Owns an import independently of SwiftUI's sheet value and dismissal timing.
/// Only the picker delegate starts work; dismissal never starts a file read.
@MainActor
final class KeypadThemeImportSession: ObservableObject {
    enum Phase: String {
        case idle, choosing, reading, decoding, succeeded, cancelled, failed
    }

    struct Presentation: Identifiable {
        let id: UUID
    }

    struct Output {
        let id: UUID
        let filename: String
        let title: String
        let digits: [Data]
    }

    typealias Reader = @Sendable (URL) throws -> Data
    typealias Decoder = @Sendable (Data) throws -> [Data]

    @Published var presentation: Presentation?
    @Published private(set) var phase: Phase = .idle
    @Published private(set) var filename = ""
    @Published private(set) var failureMessage = ""
    @Published private(set) var output: Output?

    private var attempt = UUID()
    private var acknowledged: UUID?
    private var dismissedWithoutSelection = false
    private var work: Task<Void, Never>?
    private let readArchive: Reader
    private let decode: Decoder
    private let log: @MainActor (String) -> Void

    init(readArchive: @escaping Reader = { try ThemeImages.readArchive(from: $0) },
         decode: @escaping Decoder = { try ThemeImages.digits(in: $0) },
         log: @escaping @MainActor (String) -> Void = { _ in }) {
        self.readArchive = readArchive
        self.decode = decode
        self.log = log
    }

    var isWorking: Bool { phase == .reading || phase == .decoding }
    var isBusy: Bool { phase == .choosing || isWorking }

    @discardableResult
    func present(diagnosticContext: String = "") -> UUID? {
        guard !isBusy else { return nil }
        attempt = UUID()
        acknowledged = nil
        dismissedWithoutSelection = false
        output = nil
        filename = ""
        failureMessage = ""
        phase = .choosing
        presentation = Presentation(id: attempt)
        log("picker presented \(diagnosticContext)")
        return attempt
    }

    /// Called directly from didPickDocumentsAt, never from a sheet callback.
    /// Acquire access before returning to UIKit and hold it until the bounded,
    /// coordinated read completes. The importer works on immutable bytes after
    /// staging; neither sheet state nor later URL availability is involved.
    /// Imports a theme file already on disk (e.g. downloaded from a repo),
    /// bypassing the document picker. No `presentation` is set, so no sheet
    /// appears; the result still arrives through `output`.
    @discardableResult
    func importDownloaded(_ url: URL, diagnosticContext: String = "") -> Task<Void, Never>? {
        guard !isBusy else { return nil }
        attempt = UUID()
        acknowledged = nil
        dismissedWithoutSelection = false
        output = nil
        filename = ""
        failureMessage = ""
        phase = .choosing
        log("direct import \(diagnosticContext)")
        return select([url], attempt: attempt)
    }

    @discardableResult
    func select(_ urls: [URL], attempt id: UUID) -> Task<Void, Never>? {
        guard id == attempt,
              phase == .choosing || (phase == .cancelled && dismissedWithoutSelection) else {
            log("ignored duplicate or stale selection")
            return nil
        }
        dismissedWithoutSelection = false
        phase = .reading
        guard urls.count == 1, let url = urls.first else {
            fail(DesignError.theme, attempt: id)
            return nil
        }
        filename = Self.displayName(url.lastPathComponent, limit: 128)
        let title = Self.displayName(url.deletingPathExtension().lastPathComponent, limit: 48)
        let name = filename
        let fileType = url.pathExtension.lowercased()
        log("selection received type=\(["passthm", "zip"].contains(fileType) ? fileType : "unsupported"); staging")

        let scoped = url.startAccessingSecurityScopedResource()
        let reader = readArchive
        let staging = Task.detached(priority: .userInitiated) {
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            return try reader(url)
        }
        presentation = nil
        let decoder = decode
        let operation = Task { [weak self] in
            defer { if self?.attempt == id { self?.work = nil } }
            do {
                let bytes = try await staging.value
                try Task.checkCancellation()
                guard let self, self.attempt == id, self.phase == .reading else { return }
                self.log("staged \(bytes.count) archive bytes; validating images")
                self.presentation = nil
                self.phase = .decoding
                let digits = try await Task.detached(priority: .userInitiated) {
                    try decoder(bytes)
                }.value
                try Task.checkCancellation()
                guard self.attempt == id, self.phase == .decoding else { return }
                guard digits.count == 10, digits.allSatisfy({ !$0.isEmpty }) else { throw DesignError.theme }
                self.phase = .succeeded
                self.log("decoded 10 keys; publishing editor result")
                self.output = Output(id: id, filename: name, title: title, digits: digits)
            } catch is CancellationError {
                self?.cancel(attempt: id)
            } catch {
                self?.fail(error, attempt: id)
            }
        }
        work = operation
        return operation
    }

    func cancel(attempt id: UUID) {
        guard id == attempt, isBusy || (phase == .cancelled && dismissedWithoutSelection) else { return }
        dismissedWithoutSelection = false
        work?.cancel()
        presentation = nil
        phase = .cancelled
        log("import cancelled")
    }

    /// Handles interactive sheet dismissal only. A delegate result can arrive
    /// either side of this notification; it remains authoritative for this ID.
    func pickerDismissed(attempt id: UUID) {
        guard id == attempt else { return }
        log("picker dismissed phase=\(phase.rawValue)")
        guard phase == .choosing else { return }
        dismissedWithoutSelection = true
        presentation = nil
        phase = .cancelled
    }

    /// Combine delivers @Published values before storage changes. Acknowledge
    /// the delivered ID itself so view re-subscription cannot reapply old keys.
    func acknowledge(_ id: UUID) -> Bool {
        guard id == attempt, phase == .succeeded, acknowledged != id else { return false }
        acknowledged = id
        log("editor accepted 10 keys")
        return true
    }

    func clearFeedback() {
        guard !isBusy else { return }
        attempt = UUID()
        acknowledged = nil
        dismissedWithoutSelection = false
        output = nil
        filename = ""
        failureMessage = ""
        phase = .idle
    }

    private func fail(_ error: Error, attempt id: UUID) {
        guard id == attempt, phase == .choosing || isWorking else { return }
        let nsError = error as NSError
        log("failed phase=\(phase.rawValue) domain=\(nsError.domain) code=\(nsError.code)")
        failureMessage = String(PasscodeThemeErrorText.message(error).prefix(1024))
        presentation = nil
        phase = .failed
    }

    private static func displayName(_ text: String, limit: Int) -> String {
        String(String.UnicodeScalarView(text.unicodeScalars.filter {
            !CharacterSet.controlCharacters.contains($0)
        }).prefix(limit))
    }
}
