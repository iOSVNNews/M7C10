//
//  SystemTweaksService.swift
//  M7C10
//
//  MobileGestalt + ConfigurationProfiles tweaks on top of M7CAccess
//  (supports both worse_query and MobileHouseArrest backends).
//  Adapted from EnsWilde (MobileGestaltApplyTask, ConfigTweaksApplyTask).
//  GPL-3.0-or-later.
//

import CryptoKit
import Darwin
import Foundation

struct MGCacheExtraEntry: Identifiable, Equatable {
    var id: String { key }
    let key: String
    var kind: MGValueKind
    var text: String
}

struct MGDeviceSnapshot {
    let plist: NSMutableDictionary
    let layout: MGCacheDataLayout?
    let hasOriginalBackup: Bool
    let byteCount: Int

    var cacheUUID: String { plist["CacheUUID"] as? String ?? "" }
    var cacheExtra: [String: Any] { (plist["CacheExtra"] as? [String: Any]) ?? [:] }
    var cacheData: Data? { plist["CacheData"] as? Data }
}

struct MGDeviceSubtypePreset: Identifiable, Hashable {
    let id: Int
    let title: String
    let value: Int?

    static let presets: [MGDeviceSubtypePreset] = [
        MGDeviceSubtypePreset(id: 0, title: "Default (No Override)", value: nil),
        MGDeviceSubtypePreset(id: 2436, title: "2436 · iPhone X / XS / 11 Pro / 12–13 mini", value: 2436),
        MGDeviceSubtypePreset(id: 2532, title: "2532 · iPhone 12 / 13 / 14 / 16e", value: 2532),
        MGDeviceSubtypePreset(id: 2556, title: "2556 · iPhone 14 Pro / 15 / 16 (Dynamic Island)", value: 2556),
        MGDeviceSubtypePreset(id: 2622, title: "2622 · iPhone 16 Pro / 17 / 17 Pro", value: 2622),
        MGDeviceSubtypePreset(id: 2796, title: "2796 · iPhone 14 PM / 15 Plus / 15 PM / 16 Plus", value: 2796),
        MGDeviceSubtypePreset(id: 2868, title: "2868 · iPhone 16 PM / 17 PM", value: 2868),
        MGDeviceSubtypePreset(id: 2736, title: "2736 · iPhone Air", value: 2736),
    ]
}

struct MGFeatureToggleDescriptor: Identifiable {
    let id: String
    let key: String
    let titleKey: String
    let invertValue: Bool

    init(key: String, titleKey: String, invertValue: Bool = false) {
        self.id = key
        self.key = key
        self.titleKey = titleKey
        self.invertValue = invertValue
    }

    static let curatedToggles: [MGFeatureToggleDescriptor] = [
        MGFeatureToggleDescriptor(key: MGWellKnownKey.dynamicIsland, titleKey: "tweaks.mg.feature.dynamic_island"),
        MGFeatureToggleDescriptor(key: MGWellKnownKey.appleIntelligence, titleKey: "tweaks.mg.feature.apple_intelligence"),
        MGFeatureToggleDescriptor(key: MGWellKnownKey.aod, titleKey: "tweaks.mg.feature.aod"),
        MGFeatureToggleDescriptor(key: MGWellKnownKey.liquidGlassLowPower, titleKey: "tweaks.mg.feature.liquid_glass_low_power"),
        MGFeatureToggleDescriptor(key: MGWellKnownKey.chargeLimit, titleKey: "tweaks.mg.feature.charge_limit"),
        MGFeatureToggleDescriptor(key: MGWellKnownKey.bootChime, titleKey: "tweaks.mg.feature.boot_chime"),
        MGFeatureToggleDescriptor(key: MGWellKnownKey.stageManager, titleKey: "tweaks.mg.feature.stage_manager"),
        MGFeatureToggleDescriptor(key: MGWellKnownKey.tapToWake, titleKey: "tweaks.mg.feature.tap_to_wake"),
        MGFeatureToggleDescriptor(key: MGWellKnownKey.audioMix, titleKey: "tweaks.mg.feature.audio_mix"),
        MGFeatureToggleDescriptor(key: MGWellKnownKey.responsiveShutter, titleKey: "tweaks.mg.feature.responsive_shutter"),
        MGFeatureToggleDescriptor(key: MGWellKnownKey.hypertensionNotifications, titleKey: "tweaks.mg.feature.hypertension"),
        MGFeatureToggleDescriptor(key: MGWellKnownKey.legacyBatteryInfo, titleKey: "tweaks.mg.feature.legacy_battery"),
        MGFeatureToggleDescriptor(key: MGWellKnownKey.usBloodOxygen, titleKey: "tweaks.mg.feature.us_blood_oxygen", invertValue: true),
        MGFeatureToggleDescriptor(key: MGWellKnownKey.shutterRelaxation, titleKey: "tweaks.mg.feature.shutter_mute"),
    ]
}

struct ConfigTweaksState: Equatable {
    var footnoteText: String
    var isSupervised: Bool
    var organizationName: String
}

enum SystemTweaksError: LocalizedError {
    case accessDenied(String)
    case missingFile(String)
    case invalidPlist(String)
    case backupMissing
    case backupCorrupt
    case writeFailed(String)

    var errorDescription: String? {
        switch self {
        case .accessDenied(let path):
            return "\(AppLanguage.current.text("tweaks.err.access_denied")) \(path)"
        case .missingFile(let path):
            return "\(AppLanguage.current.text("tweaks.err.missing_file")) \(path)"
        case .invalidPlist(let reason):
            return reason
        case .backupMissing:
            return AppLanguage.current.text("tweaks.err.backup_missing")
        case .backupCorrupt:
            return AppLanguage.current.text("tweaks.err.backup_corrupt")
        case .writeFailed(let reason):
            return reason
        }
    }
}

struct SystemTweaksEnvironment {
    let gestaltPlistURL: URL
    let configurationDirectoryURL: URL
    let backupDirectoryURL: URL
    let grantAccess: (String) -> Bool
    let layoutResolver: () -> Result<MGCacheDataLayout, MGCacheLayoutError>

    static var live: SystemTweaksEnvironment {
        let appSupport = (try? FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )) ?? FileManager.default.temporaryDirectory
        return SystemTweaksEnvironment(
            gestaltPlistURL: URL(
                fileURLWithPath: "/private/var/containers/Shared/SystemGroup/systemgroup.com.apple.mobilegestaltcache/Library/Caches/com.apple.MobileGestalt.plist"
            ),
            configurationDirectoryURL: URL(
                fileURLWithPath: "/private/var/containers/Shared/SystemGroup/systemgroup.com.apple.configurationprofiles/Library/ConfigurationProfiles",
                isDirectory: true
            ),
            backupDirectoryURL: appSupport.appendingPathComponent("M7CTweaksBackups", isDirectory: true),
            grantAccess: { path in m7c_grant(path) },
            layoutResolver: { MGCacheDataLayout.resolveFromLoadedLibrary() }
        )
    }

    var originalGestaltURL: URL { backupDirectoryURL.appendingPathComponent("OriginalGestalt.plist") }
    var originalGestaltSHAURL: URL { backupDirectoryURL.appendingPathComponent("OriginalGestalt.sha256") }
    var preApplyGestaltURL: URL { backupDirectoryURL.appendingPathComponent("PreApplyGestalt.plist") }
    var footnotePlistURL: URL { configurationDirectoryURL.appendingPathComponent("SharedDeviceConfiguration.plist") }
    var supervisionPlistURL: URL { configurationDirectoryURL.appendingPathComponent("CloudConfigurationDetails.plist") }
}

final class SystemTweaksService {
    let env: SystemTweaksEnvironment
    private let fileManager: FileManager

    init(environment: SystemTweaksEnvironment = .live, fileManager: FileManager = .default) {
        self.env = environment
        self.fileManager = fileManager
    }

    // MARK: - MobileGestalt

    func loadMobileGestalt() throws -> MGDeviceSnapshot {
        let dir = env.gestaltPlistURL.deletingLastPathComponent().path
        guard env.grantAccess(dir) else {
            throw SystemTweaksError.accessDenied(dir)
        }
        _ = env.grantAccess(env.gestaltPlistURL.path)
        guard fileManager.fileExists(atPath: env.gestaltPlistURL.path) else {
            throw SystemTweaksError.missingFile(env.gestaltPlistURL.path)
        }
        let data = try Data(contentsOf: env.gestaltPlistURL)
        guard let plist = try PropertyListSerialization.propertyList(
            from: data,
            options: [.mutableContainersAndLeaves],
            format: nil
        ) as? NSMutableDictionary else {
            throw SystemTweaksError.invalidPlist("MobileGestalt plist root is not a dictionary.")
        }
        let layout = try? env.layoutResolver().get()
        return MGDeviceSnapshot(
            plist: plist,
            layout: layout,
            hasOriginalBackup: fileManager.fileExists(atPath: env.originalGestaltURL.path),
            byteCount: data.count
        )
    }

    @discardableResult
    func ensureOriginalBackup(liveData: Data) throws -> Bool {
        try fileManager.createDirectory(at: env.backupDirectoryURL, withIntermediateDirectories: true)
        if fileManager.fileExists(atPath: env.originalGestaltURL.path) {
            return false
        }
        try writeVerifiedBackup(data: liveData, to: env.originalGestaltURL, shaURL: env.originalGestaltSHAURL)
        m7c_log("tweaks: saved original MobileGestalt backup (\(liveData.count) bytes)")
        return true
    }

    func applyMobileGestalt(
        subtypeOverride: Int?,
        modelNameOverride: String?,
        unlockChinaRestrictions: Bool?,
        wapiToWifi: Bool?,
        booleanSlotUpdates: [String: Bool],
        cacheExtraUpdates: [String: Any],
        cacheExtraRemovals: Set<String>
    ) throws {
        let dir = env.gestaltPlistURL.deletingLastPathComponent().path
        guard env.grantAccess(dir), env.grantAccess(env.gestaltPlistURL.path) else {
            throw SystemTweaksError.accessDenied(env.gestaltPlistURL.path)
        }
        guard fileManager.fileExists(atPath: env.gestaltPlistURL.path) else {
            throw SystemTweaksError.missingFile(env.gestaltPlistURL.path)
        }

        let liveData = try Data(contentsOf: env.gestaltPlistURL)
        guard let liveDict = try PropertyListSerialization.propertyList(
            from: liveData,
            options: [.mutableContainersAndLeaves],
            format: nil
        ) as? NSMutableDictionary else {
            throw SystemTweaksError.invalidPlist("MobileGestalt plist root is not a dictionary.")
        }

        try ensureOriginalBackup(liveData: liveData)
        try writeVerifiedBackup(data: liveData, to: env.preApplyGestaltURL, shaURL: nil)

        var slotChanges = booleanSlotUpdates
        if let unlock = unlockChinaRestrictions {
            slotChanges[MGWellKnownKey.greenTea] = !unlock
            slotChanges[MGWellKnownKey.notGreenTea] = unlock
        }
        if let wapi = wapiToWifi {
            slotChanges[MGWellKnownKey.wapi] = !wapi
        }

        if !slotChanges.isEmpty {
            let layout = try env.layoutResolver().get()
            let patchedCacheData = try layout.applyBooleanSlots(slotChanges, to: liveDict).get()
            liveDict["CacheData"] = patchedCacheData
        }

        let liveExtra: NSMutableDictionary = (liveDict["CacheExtra"] as? NSMutableDictionary)
            ?? NSMutableDictionary(dictionary: (liveDict["CacheExtra"] as? [String: Any]) ?? [:])

        if let subtypeOverride {
            liveExtra[MGWellKnownKey.artworkDeviceSubType] = NSNumber(value: subtypeOverride)
        }
        if let modelNameOverride {
            let trimmed = modelNameOverride.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty {
                liveExtra.removeObject(forKey: MGWellKnownKey.modelNameOuter1)
                liveExtra.removeObject(forKey: MGWellKnownKey.modelNameOuter2)
            } else {
                liveExtra[MGWellKnownKey.modelNameOuter1] = trimmed
                liveExtra[MGWellKnownKey.modelNameOuter2] = trimmed
            }
        }
        for key in cacheExtraRemovals {
            liveExtra.removeObject(forKey: key)
        }
        for (key, value) in cacheExtraUpdates {
            liveExtra[key] = value
        }
        liveDict["CacheExtra"] = liveExtra

        guard PropertyListSerialization.propertyList(liveDict, isValidFor: .binary) else {
            throw SystemTweaksError.invalidPlist("Updated MobileGestalt dictionary is not a valid binary plist.")
        }
        let finalData = try PropertyListSerialization.data(fromPropertyList: liveDict, format: .binary, options: 0)
        try writeFileInPlace(url: env.gestaltPlistURL, data: finalData, createIfMissing: false)
        m7c_log("tweaks: applied MobileGestalt (\(finalData.count) bytes)")
    }

    func restoreOriginalMobileGestalt() throws {
        guard fileManager.fileExists(atPath: env.originalGestaltURL.path) else {
            throw SystemTweaksError.backupMissing
        }
        let backupData = try Data(contentsOf: env.originalGestaltURL)
        if fileManager.fileExists(atPath: env.originalGestaltSHAURL.path) {
            let expected = try String(contentsOf: env.originalGestaltSHAURL, encoding: .utf8)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !expected.isEmpty, sha256Hex(backupData) == expected else {
                throw SystemTweaksError.backupCorrupt
            }
        }
        let dir = env.gestaltPlistURL.deletingLastPathComponent().path
        guard env.grantAccess(dir), env.grantAccess(env.gestaltPlistURL.path) else {
            throw SystemTweaksError.accessDenied(env.gestaltPlistURL.path)
        }
        try writeFileInPlace(url: env.gestaltPlistURL, data: backupData, createIfMissing: false)
        m7c_log("tweaks: restored original MobileGestalt backup")
    }

    func resetMobileGestaltCache() throws {
        let dir = env.gestaltPlistURL.deletingLastPathComponent().path
        guard env.grantAccess(dir), env.grantAccess(env.gestaltPlistURL.path) else {
            throw SystemTweaksError.accessDenied(env.gestaltPlistURL.path)
        }
        if fileManager.fileExists(atPath: env.gestaltPlistURL.path) {
            let current = try Data(contentsOf: env.gestaltPlistURL)
            try ensureOriginalBackup(liveData: current)
            try fileManager.removeItem(at: env.gestaltPlistURL)
            m7c_log("tweaks: removed MobileGestalt cache for factory regeneration on reboot")
        }
    }

    // MARK: - Config Tweaks

    func loadConfigTweaks() throws -> ConfigTweaksState {
        let dir = env.configurationDirectoryURL.path
        guard env.grantAccess(dir) else {
            throw SystemTweaksError.accessDenied(dir)
        }
        _ = env.grantAccess(env.footnotePlistURL.path)
        _ = env.grantAccess(env.supervisionPlistURL.path)

        let footnoteDict = loadPlistDictionary(at: env.footnotePlistURL)
        let supervisionDict = loadPlistDictionary(at: env.supervisionPlistURL)
        return ConfigTweaksState(
            footnoteText: (footnoteDict["LockScreenFootnote"] as? String) ?? "",
            isSupervised: (supervisionDict["IsSupervised"] as? Bool) ?? false,
            organizationName: (supervisionDict["OrganizationName"] as? String) ?? "M7C10"
        )
    }

    func applyConfigTweaks(_ state: ConfigTweaksState) throws {
        let dir = env.configurationDirectoryURL.path
        guard env.grantAccess(dir) else {
            throw SystemTweaksError.accessDenied(dir)
        }
        if !fileManager.fileExists(atPath: dir) {
            try fileManager.createDirectory(at: env.configurationDirectoryURL, withIntermediateDirectories: true)
        }
        _ = env.grantAccess(env.footnotePlistURL.path)
        _ = env.grantAccess(env.supervisionPlistURL.path)

        let footnoteDict = loadPlistDictionary(at: env.footnotePlistURL)
        let trimmedFootnote = state.footnoteText.trimmingCharacters(in: .newlines)
        if trimmedFootnote.isEmpty {
            footnoteDict.removeObject(forKey: "LockScreenFootnote")
        } else {
            footnoteDict["LockScreenFootnote"] = trimmedFootnote
        }
        let footnoteData = try PropertyListSerialization.data(fromPropertyList: footnoteDict, format: .binary, options: 0)
        try writeFileInPlace(url: env.footnotePlistURL, data: footnoteData, createIfMissing: true)

        let supervisionDict = loadPlistDictionary(at: env.supervisionPlistURL)
        if state.isSupervised {
            let org = state.organizationName.trimmingCharacters(in: .whitespacesAndNewlines)
            supervisionDict["IsSupervised"] = true
            supervisionDict["OrganizationName"] = org.isEmpty ? "M7C10" : org
        } else {
            supervisionDict.removeObject(forKey: "IsSupervised")
            supervisionDict.removeObject(forKey: "OrganizationName")
        }
        let supervisionData = try PropertyListSerialization.data(fromPropertyList: supervisionDict, format: .binary, options: 0)
        try writeFileInPlace(url: env.supervisionPlistURL, data: supervisionData, createIfMissing: true)
        m7c_log("tweaks: applied Config Tweaks (footnote=\(!trimmedFootnote.isEmpty), supervised=\(state.isSupervised))")
    }

    // MARK: - Helpers

    private func loadPlistDictionary(at url: URL) -> NSMutableDictionary {
        guard fileManager.fileExists(atPath: url.path),
              let data = try? Data(contentsOf: url),
              let dict = try? PropertyListSerialization.propertyList(
                from: data,
                options: [.mutableContainersAndLeaves],
                format: nil
              ) as? NSMutableDictionary else {
            return NSMutableDictionary()
        }
        return dict
    }

    private func writeVerifiedBackup(data: Data, to url: URL, shaURL: URL?) throws {
        try data.write(to: url, options: .atomic)
        let digest = sha256Hex(data)
        let readback = try Data(contentsOf: url)
        guard readback == data, sha256Hex(readback) == digest else {
            throw SystemTweaksError.writeFailed("\(AppLanguage.current.text("tweaks.err.backup_verify")) \(url.lastPathComponent).")
        }
        if let shaURL {
            try Data(digest.utf8).write(to: shaURL, options: .atomic)
        }
    }

    private func sha256Hex(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private func writeFileInPlace(url: URL, data: Data, createIfMissing: Bool) throws {
        let path = url.path
        var st = stat()
        if stat(path, &st) == 0, (st.st_flags & UInt32(UF_IMMUTABLE)) != 0 {
            _ = chflags(path, st.st_flags & ~UInt32(UF_IMMUTABLE))
        }

        let flags = O_RDWR | O_CLOEXEC | (createIfMissing ? O_CREAT : 0)
        let fd = open(path, flags, 0o644)
        guard fd >= 0 else {
            throw SystemTweaksError.writeFailed("\(AppLanguage.current.text("tweaks.err.open_failed")) \(url.lastPathComponent) (errno \(errno)).")
        }
        defer { close(fd) }

        let oldSize = lseek(fd, 0, SEEK_END)
        let written = data.withUnsafeBytes { ptr -> Int in
            guard let base = ptr.baseAddress else { return -1 }
            return pwrite(fd, base, data.count, 0)
        }
        guard written == data.count else {
            throw SystemTweaksError.writeFailed("\(AppLanguage.current.text("tweaks.err.write_failed")) \(url.lastPathComponent) (\(written)/\(data.count) B, errno \(errno)).")
        }
        if oldSize > off_t(data.count) {
            guard ftruncate(fd, off_t(data.count)) == 0 else {
                throw SystemTweaksError.writeFailed("\(AppLanguage.current.text("tweaks.err.truncate_failed")) \(url.lastPathComponent) (errno \(errno)).")
            }
        }
        if fcntl(fd, F_FULLFSYNC) == -1 {
            fsync(fd)
        }
        let readback = try Data(contentsOf: url)
        guard readback == data else {
            throw SystemTweaksError.writeFailed("\(AppLanguage.current.text("tweaks.err.readback_failed")) \(url.lastPathComponent).")
        }
    }
}
