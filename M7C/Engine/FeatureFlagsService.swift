//
//  FeatureFlagsService.swift
//  M7C10
//
//  Manages /var/preferences/FeatureFlags/Global.plist presets and custom flags
//  deployed safely over AirLift with automatic backup/restore of Global.plist.
//
//  GPL-3.0-or-later.
//

import Foundation

struct FeatureFlagDefinition: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var name: String
    var titleKey: String? = nil
    var domain: String
    var keys: [String]
    var enabled: Bool
    var disableOnEnable: Bool = false
    var useNestedEnabledDict: Bool = false

    func localizedTitle(_ language: AppLanguage) -> String {
        if let titleKey, !titleKey.isEmpty {
            return language.text(titleKey)
        }
        return name
    }

    static let presets: [FeatureFlagDefinition] = [
        FeatureFlagDefinition(
            name: "Disable Liquid Glass (iOS 26)",
            titleKey: "m7c.airlift.flag.liquid_glass",
            domain: "Solarium",
            keys: ["Solarium", "SolariumEnablement", "SolariumGlass", "SolariumIcons"],
            enabled: false,
            disableOnEnable: true,
            useNestedEnabledDict: true
        ),
        FeatureFlagDefinition(
            name: "Disable Lockscreen Wallpapers / Editing",
            titleKey: "m7c.airlift.flag.lockscreen_edit",
            domain: "LockScreen",
            keys: ["PosterBoard", "DisableLockScreenEditing"],
            enabled: false,
            disableOnEnable: false,
            useNestedEnabledDict: true
        ),
        FeatureFlagDefinition(
            name: "Clock Animation (Duality)",
            titleKey: "m7c.airlift.flag.clock_anim",
            domain: "LockScreen",
            keys: ["Duality"],
            enabled: false,
            disableOnEnable: false,
            useNestedEnabledDict: true
        ),
        FeatureFlagDefinition(
            name: "Apple Intelligence UI (Greymatter)",
            titleKey: "m7c.airlift.flag.apple_ai",
            domain: "Greymatter",
            keys: ["Greymatter", "GenerativePlayground", "SiriGenerativeUI"],
            enabled: false,
            disableOnEnable: false,
            useNestedEnabledDict: true
        ),
        FeatureFlagDefinition(
            name: "Kiosk Mode (DemoShell)",
            titleKey: "m7c.airlift.flag.kiosk",
            domain: "StoreDemo",
            keys: ["DemoMode", "KioskMode"],
            enabled: false,
            disableOnEnable: false,
            useNestedEnabledDict: true
        ),
    ]
}

final class FeatureFlagsService {
    static let targetDirectory = "/var/preferences/FeatureFlags"
    static let targetFilename = "Global.plist"
    static let fullRemotePath = "/var/preferences/FeatureFlags/Global.plist"

    private let fileManager: FileManager
    private let transport: AirliftTransportManager
    private let client: AirliftClientProtocol
    private let stateURL: URL
    private let backupPlistURL: URL

    init(
        fileManager: FileManager = .default,
        transport: AirliftTransportManager = .shared,
        client: AirliftClientProtocol = BridgeAirliftClient.shared,
        storageDirectory: URL? = nil
    ) {
        let base = storageDirectory ?? AirliftTransportManager.airliftSupportURL
            .appendingPathComponent("FeatureFlags", isDirectory: true)
        self.fileManager = fileManager
        self.transport = transport
        self.client = client
        self.stateURL = base.appendingPathComponent("flags.json")
        self.backupPlistURL = base.appendingPathComponent("Global.original.plist")
    }

    var hasBackup: Bool {
        fileManager.fileExists(atPath: backupPlistURL.path)
    }

    func loadFlags() -> [FeatureFlagDefinition] {
        guard let data = try? Data(contentsOf: stateURL),
              let saved = try? JSONDecoder().decode([FeatureFlagDefinition].self, from: data),
              !saved.isEmpty else {
            return FeatureFlagDefinition.presets
        }
        return saved
    }

    func saveFlags(_ flags: [FeatureFlagDefinition]) throws {
        try fileManager.createDirectory(at: stateURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let data = try JSONEncoder().encode(flags)
        try data.write(to: stateURL, options: .atomic)
    }

    func buildGlobalPlistDictionary(
        flags: [FeatureFlagDefinition],
        existingPlist: [String: Any] = [:]
    ) -> [String: Any] {
        var plist = existingPlist

        for flag in flags {
            guard !flag.domain.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
            var domainDict = (plist[flag.domain] as? [String: Any]) ?? [:]
            let targetBool = flag.disableOnEnable ? !flag.enabled : flag.enabled

            for rawKey in flag.keys {
                let key = rawKey.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !key.isEmpty else { continue }
                if flag.enabled {
                    if flag.useNestedEnabledDict {
                        domainDict[key] = ["Enabled": targetBool]
                    } else {
                        domainDict[key] = targetBool
                    }
                } else {
                    domainDict.removeValue(forKey: key)
                }
            }

            if domainDict.isEmpty {
                plist.removeValue(forKey: flag.domain)
            } else {
                plist[flag.domain] = domainDict
            }
        }

        return plist
    }

    func serializePlist(_ dict: [String: Any]) throws -> Data {
        try PropertyListSerialization.data(fromPropertyList: dict, format: .xml, options: 0)
    }

    func apply(flags: [FeatureFlagDefinition], log: ((String) -> Void)? = nil) throws {
        let session = try transport.prepareSession(client: client)
        try saveFlags(flags)

        var existingDict: [String: Any] = [:]
        if let remoteData = try? client.readFile(pairingPath: session.pairingFileURL.path, iosPath: Self.fullRemotePath, log: log),
           !remoteData.isEmpty {
            if !hasBackup {
                try fileManager.createDirectory(at: backupPlistURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                try remoteData.write(to: backupPlistURL, options: .atomic)
                log?("[FeatureFlags] Backed up existing Global.plist (\(remoteData.count) bytes)")
            }
            if let parsed = try? PropertyListSerialization.propertyList(from: remoteData, options: [], format: nil) as? [String: Any] {
                existingDict = parsed
            }
        } else if !hasBackup {
            let emptyData = try serializePlist([:])
            try fileManager.createDirectory(at: backupPlistURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try emptyData.write(to: backupPlistURL, options: .atomic)
        }

        let merged = buildGlobalPlistDictionary(flags: flags, existingPlist: existingDict)
        let plistData = try serializePlist(merged)

        let stageDir = fileManager.temporaryDirectory.appendingPathComponent("M7C_FeatureFlags_\(UUID().uuidString)", isDirectory: true)
        try fileManager.createDirectory(at: stageDir, withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: stageDir) }

        try plistData.write(to: stageDir.appendingPathComponent(Self.targetFilename), options: .atomic)

        log?("[FeatureFlags] Writing Global.plist via \(session.transportLabel)...")
        try client.writeDir(
            pairingPath: session.pairingFileURL.path,
            sourceDir: stageDir.path,
            targetDir: Self.targetDirectory,
            log: log
        )
        m7c_log("airlift: updated /var/preferences/FeatureFlags/Global.plist")
    }

    func restoreOriginal(log: ((String) -> Void)? = nil) throws {
        guard hasBackup else {
            throw AirliftServiceError.noBackupAvailable
        }
        let backupData = try Data(contentsOf: backupPlistURL)
        let session = try transport.prepareSession(client: client)

        let stageDir = fileManager.temporaryDirectory.appendingPathComponent("M7C_FeatureFlagsRestore_\(UUID().uuidString)", isDirectory: true)
        try fileManager.createDirectory(at: stageDir, withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: stageDir) }

        try backupData.write(to: stageDir.appendingPathComponent(Self.targetFilename), options: .atomic)

        log?("[FeatureFlags] Restoring Global.plist backup via \(session.transportLabel)...")
        try client.writeDir(
            pairingPath: session.pairingFileURL.path,
            sourceDir: stageDir.path,
            targetDir: Self.targetDirectory,
            log: log
        )
        m7c_log("airlift: restored Global.plist backup")
    }
}
