//
//  CallRecordingSilenceService.swift
//  M7C10
//
//  Silences iOS Call Recording announcement chimes by backing up original
//  tones from /var/mobile/Library/CallServices/Greetings/default and deploying
//  bundled silent placeholders via AirLift.
//
//  GPL-3.0-or-later.
//

import CryptoKit
import Foundation

enum CallRecordingAudioStatus: Equatable, Sendable {
    case unknown
    case stock
    case silenced
    case partial(silenced: Int, total: Int)
}

struct CallRecordingBackupManifest: Codable, Equatable {
    struct Entry: Codable, Equatable {
        let filename: String
        let originalSHA256: String
        let originalBytes: Int
    }

    let createdAt: Date
    let entries: [Entry]
}

final class CallRecordingSilenceService {
    static let targetDirectory = "/var/mobile/Library/CallServices/Greetings/default"

    struct AudioMapping: Equatable {
        let targetFilename: String
        let bundledResourceName: String
    }

    static let mappings: [AudioMapping] = [
        AudioMapping(targetFilename: "StartDisclosureWithTone.m4a", bundledResourceName: "AirBeepStartSilence.m4a"),
        AudioMapping(targetFilename: "StartDisclosure.caf", bundledResourceName: "AirBeepStartSilence.caf"),
        AudioMapping(targetFilename: "StopDisclosure.caf", bundledResourceName: "AirBeepStopSilence.caf"),
    ]

    private let fileManager: FileManager
    private let transport: AirliftTransportManager
    private let client: AirliftClientProtocol
    private let backupRootURL: URL
    private let resourcesDirectoryProvider: () -> URL?

    init(
        fileManager: FileManager = .default,
        transport: AirliftTransportManager = .shared,
        client: AirliftClientProtocol = BridgeAirliftClient.shared,
        backupRootURL: URL? = nil,
        resourcesDirectoryProvider: (() -> URL?)? = nil
    ) {
        self.fileManager = fileManager
        self.transport = transport
        self.client = client
        self.backupRootURL = backupRootURL ?? AirliftTransportManager.airliftSupportURL
            .appendingPathComponent("CallRecordingBackup", isDirectory: true)
        self.resourcesDirectoryProvider = resourcesDirectoryProvider ?? { AirliftTransportManager.bundledResourcesURL }
    }

    var manifestURL: URL {
        backupRootURL.appendingPathComponent("manifest.json")
    }

    var hasBackup: Bool {
        guard let manifest = loadManifest(), manifest.entries.count == Self.mappings.count else {
            return false
        }
        return manifest.entries.allSatisfy {
            fileManager.fileExists(atPath: backupRootURL.appendingPathComponent($0.filename).path)
        }
    }

    func loadManifest() -> CallRecordingBackupManifest? {
        guard let data = try? Data(contentsOf: manifestURL) else { return nil }
        return try? JSONDecoder().decode(CallRecordingBackupManifest.self, from: data)
    }

    func bundledSilenceData() throws -> [String: Data] {
        guard let dir = resourcesDirectoryProvider() else {
            throw AirliftServiceError.missingBundledResource("AirLiftResources directory")
        }
        var result: [String: Data] = [:]
        for item in Self.mappings {
            let fileURL = dir.appendingPathComponent(item.bundledResourceName)
            guard fileManager.fileExists(atPath: fileURL.path),
                  let data = try? Data(contentsOf: fileURL),
                  !data.isEmpty else {
                throw AirliftServiceError.missingBundledResource(item.bundledResourceName)
            }
            result[item.targetFilename] = data
        }
        return result
    }

    func inspectStatus(log: ((String) -> Void)? = nil) throws -> CallRecordingAudioStatus {
        let session = try transport.prepareSession(client: client)
        let silent = try bundledSilenceData()
        var silencedCount = 0

        for item in Self.mappings {
            let remotePath = "\(Self.targetDirectory)/\(item.targetFilename)"
            let remoteData = try client.readFile(pairingPath: session.pairingFileURL.path, iosPath: remotePath, log: log)
            if remoteData == silent[item.targetFilename] {
                silencedCount += 1
            }
        }

        if silencedCount == 0 {
            return .stock
        }
        if silencedCount == Self.mappings.count {
            return .silenced
        }
        return .partial(silenced: silencedCount, total: Self.mappings.count)
    }

    @discardableResult
    func backupOriginalsIfNeeded(log: ((String) -> Void)? = nil) throws -> CallRecordingBackupManifest {
        if let existing = loadManifest(), existing.entries.count == Self.mappings.count {
            let allPresent = existing.entries.allSatisfy {
                fileManager.fileExists(atPath: backupRootURL.appendingPathComponent($0.filename).path)
            }
            if allPresent {
                return existing
            }
        }

        let session = try transport.prepareSession(client: client)
        let silent = try bundledSilenceData()
        try fileManager.createDirectory(at: backupRootURL, withIntermediateDirectories: true)

        var entries: [CallRecordingBackupManifest.Entry] = []
        for item in Self.mappings {
            let remotePath = "\(Self.targetDirectory)/\(item.targetFilename)"
            let remoteData = try client.readFile(pairingPath: session.pairingFileURL.path, iosPath: remotePath, log: log)
            if remoteData == silent[item.targetFilename] {
                throw AirliftServiceError.validationFailed(
                    "\(AppLanguage.current.text("m7c.airlift.err.already_silenced")) (\(item.targetFilename))."
                )
            }
            try remoteData.write(to: backupRootURL.appendingPathComponent(item.targetFilename), options: .atomic)
            entries.append(CallRecordingBackupManifest.Entry(
                filename: item.targetFilename,
                originalSHA256: Self.sha256Hex(remoteData),
                originalBytes: remoteData.count
            ))
        }

        let manifest = CallRecordingBackupManifest(createdAt: Date(), entries: entries)
        let encoded = try JSONEncoder().encode(manifest)
        try encoded.write(to: manifestURL, options: .atomic)
        log?("[AirBeep] Backed up \(entries.count) original announcement audio files")
        return manifest
    }

    func applySilence(log: ((String) -> Void)? = nil) throws {
        let silent = try bundledSilenceData()
        let session = try transport.prepareSession(client: client)

        if !hasBackup {
            do {
                _ = try backupOriginalsIfNeeded(log: log)
            } catch AirliftServiceError.validationFailed(let message) {
                log?("[AirBeep] Note: \(message)")
            }
        }

        let stageDir = fileManager.temporaryDirectory.appendingPathComponent("M7C_AirBeep_\(UUID().uuidString)", isDirectory: true)
        try fileManager.createDirectory(at: stageDir, withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: stageDir) }

        for (filename, data) in silent {
            try data.write(to: stageDir.appendingPathComponent(filename), options: .atomic)
        }

        log?("[AirBeep] Writing silent tones via \(session.transportLabel)...")
        try client.writeDir(
            pairingPath: session.pairingFileURL.path,
            sourceDir: stageDir.path,
            targetDir: Self.targetDirectory,
            log: log
        )

        for (filename, expected) in silent {
            let verifyData = try client.readFile(
                pairingPath: session.pairingFileURL.path,
                iosPath: "\(Self.targetDirectory)/\(filename)",
                log: log
            )
            guard verifyData == expected else {
                throw AirliftServiceError.validationFailed("\(AppLanguage.current.text("m7c.airlift.err.verify_mismatch")): \(filename)")
            }
        }
        m7c_log("airlift: disabled Call Recording announcement tones")
    }

    func restoreOriginals(log: ((String) -> Void)? = nil) throws {
        guard hasBackup, let manifest = loadManifest() else {
            throw AirliftServiceError.noBackupAvailable
        }
        let session = try transport.prepareSession(client: client)

        let stageDir = fileManager.temporaryDirectory.appendingPathComponent("M7C_AirBeepRestore_\(UUID().uuidString)", isDirectory: true)
        try fileManager.createDirectory(at: stageDir, withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: stageDir) }

        var expectedByName: [String: Data] = [:]
        for entry in manifest.entries {
            let backupFile = backupRootURL.appendingPathComponent(entry.filename)
            let data = try Data(contentsOf: backupFile)
            guard Self.sha256Hex(data) == entry.originalSHA256 else {
                throw AirliftServiceError.validationFailed("\(AppLanguage.current.text("m7c.airlift.err.corrupt_backup")): \(entry.filename)")
            }
            try data.write(to: stageDir.appendingPathComponent(entry.filename), options: .atomic)
            expectedByName[entry.filename] = data
        }

        log?("[AirBeep] Restoring original audio files via \(session.transportLabel)...")
        try client.writeDir(
            pairingPath: session.pairingFileURL.path,
            sourceDir: stageDir.path,
            targetDir: Self.targetDirectory,
            log: log
        )

        for (filename, expected) in expectedByName {
            let verifyData = try client.readFile(
                pairingPath: session.pairingFileURL.path,
                iosPath: "\(Self.targetDirectory)/\(filename)",
                log: log
            )
            guard verifyData == expected else {
                throw AirliftServiceError.validationFailed("\(AppLanguage.current.text("m7c.airlift.err.restore_mismatch")): \(filename)")
            }
        }
        m7c_log("airlift: restored original Call Recording announcement tones")
    }

    private static func sha256Hex(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}
