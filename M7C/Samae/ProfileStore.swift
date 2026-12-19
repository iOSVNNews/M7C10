// SPDX-License-Identifier: GPL-3.0-only
//
//  ProfileStore.swift
//  Reads and edits the on-device configuration-profile plists that hold the
//  "allow*" restriction switches:
//    UserSettings.plist           — the restrictedBool restriction switches
//    CloudConfigurationDetails.plist — top-level supervision/pairing flags
//
//  Both live in a protected SystemGroup container, so every read/write goes
//  through Hotd0g, and the originals are backed up before the first edit.
//

import Foundation
import CoreFoundation

enum ProfileStoreError: LocalizedError {
    case missing(String)
    case unreadable(String)
    case io(String)

    var errorDescription: String? {
        switch self {
        case .missing(let name): return String(format: L("%@ was not found on this device."), name)
        case .unreadable(let name): return String(format: L("%@ could not be read."), name)
        case .io(let s): return L("Read/write failed: ") + s
        }
    }
}

enum ProfileFile: String, CaseIterable, Identifiable {
    case userSettings = "UserSettings.plist"
    case cloudConfig = "CloudConfigurationDetails.plist"

    var id: String { rawValue }
    var needsReboot: Bool { self == .userSettings }
    var title: String {
        switch self {
        case .userSettings: return L("Restrictions (UserSettings)")
        case .cloudConfig: return L("Supervision (CloudConfigurationDetails)")
        }
    }
}

struct ProfileOption: Identifiable, Hashable {
    let key: String
    var value: Bool
    var id: String { key }
}

enum ProfileStore {
    static let directory =
        "/private/var/containers/Shared/SystemGroup/systemgroup.com.apple.configurationprofiles/Library/ConfigurationProfiles"

    static func path(_ file: ProfileFile) -> String { directory + "/" + file.rawValue }

    private static let fm = FileManager.default

    private static var backupDir: URL {
        fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Samae/ProfileBackups", isDirectory: true)
    }

    private static func backupURL(_ file: ProfileFile) -> URL {
        backupDir.appendingPathComponent(file.rawValue)
    }

    static func hasBackup(_ file: ProfileFile) -> Bool {
        fm.fileExists(atPath: backupURL(file).path)
    }

    private static func isBoolean(_ value: Any) -> Bool {
        guard let number = value as? NSNumber else { return false }
        return CFGetTypeID(number) == CFBooleanGetTypeID()
    }

    // MARK: - Reading

    private static func rawData(_ file: ProfileFile) throws -> Data {
        try? Hotd0g.grant(directory)
        guard let data = try Hotd0g.readOptional(path(file)) else {
            throw ProfileStoreError.missing(file.rawValue)
        }
        return data
    }

    /// The editable boolean switches in a file, sorted by key.
    static func options(_ file: ProfileFile) throws -> [ProfileOption] {
        let data = try rawData(file)
        guard let root = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any]
        else { throw ProfileStoreError.unreadable(file.rawValue) }

        var options: [ProfileOption] = []
        switch file {
        case .userSettings:
            guard let restricted = root["restrictedBool"] as? [String: Any] else {
                throw ProfileStoreError.unreadable(file.rawValue)
            }
            for (key, entry) in restricted {
                guard let dict = entry as? [String: Any],
                      let value = dict["value"], isBoolean(value) else { continue }
                options.append(ProfileOption(key: key, value: (value as? Bool) ?? false))
            }
        case .cloudConfig:
            for (key, value) in root where isBoolean(value) {
                options.append(ProfileOption(key: key, value: (value as? Bool) ?? false))
            }
        }
        return options.sorted { $0.key.localizedCaseInsensitiveCompare($1.key) == .orderedAscending }
    }

    // MARK: - Writing

    /// Applies the changed switches in one read-modify-write, keeping every
    /// other key untouched. The original is backed up before the first write.
    static func apply(_ file: ProfileFile, changes: [String: Bool], log: (String) -> Void = { _ in }) throws {
        guard !changes.isEmpty else { return }
        let data = try rawData(file)
        var format = PropertyListSerialization.PropertyListFormat.binary
        guard let root = try? PropertyListSerialization.propertyList(
                from: data, options: [.mutableContainersAndLeaves], format: &format) as? NSMutableDictionary else {
            throw ProfileStoreError.unreadable(file.rawValue)
        }

        try backupIfNeeded(file, data: data, log: log)

        switch file {
        case .userSettings:
            guard let restricted = root["restrictedBool"] as? NSMutableDictionary else {
                throw ProfileStoreError.unreadable(file.rawValue)
            }
            for (key, value) in changes {
                let entry = (restricted[key] as? NSMutableDictionary) ?? NSMutableDictionary()
                entry["value"] = value
                restricted[key] = entry
                log("set \(key) = \(value)")
            }
        case .cloudConfig:
            for (key, value) in changes {
                root[key] = value
                log("set \(key) = \(value)")
            }
        }

        guard let out = try? PropertyListSerialization.data(fromPropertyList: root, format: format, options: 0) else {
            throw ProfileStoreError.io("re-encode " + file.rawValue)
        }
        try Hotd0g.write(path(file), out)
        log("wrote \(changes.count) change(s) to \(file.rawValue)")
    }

    private static func backupIfNeeded(_ file: ProfileFile, data: Data, log: (String) -> Void) throws {
        let dest = backupURL(file)
        guard !fm.fileExists(atPath: dest.path) else { return }
        try fm.createDirectory(at: backupDir, withIntermediateDirectories: true)
        try data.write(to: dest, options: .atomic)
        log("backed up \(file.rawValue)")
    }

    /// Writes the backed-up original back to the device.
    static func restore(_ file: ProfileFile, log: (String) -> Void = { _ in }) throws {
        let src = backupURL(file)
        guard let data = try? Data(contentsOf: src) else {
            throw ProfileStoreError.missing(file.rawValue + " backup")
        }
        try? Hotd0g.grant(directory)
        try Hotd0g.write(path(file), data)
        log("restored \(file.rawValue) from backup")
    }

    // MARK: - Lock Screen footnote (SharedDeviceConfiguration.plist)

    private static let sharedConfigName = "SharedDeviceConfiguration.plist"
    private static let footnoteKey = "LockScreenFootnote"
    static var sharedConfigPath: String { directory + "/" + sharedConfigName }
    private static var sharedConfigBackup: URL { backupDir.appendingPathComponent(sharedConfigName) }
    private static var sharedConfigAbsentMarker: URL {
        backupDir.appendingPathComponent(sharedConfigName + ".was-absent")
    }

    static var hasFootnoteBackup: Bool {
        fm.fileExists(atPath: sharedConfigBackup.path) || fm.fileExists(atPath: sharedConfigAbsentMarker.path)
    }

    private static func readSharedConfig() -> Data? {
        try? Hotd0g.grant(directory)
        return (try? Hotd0g.readOptional(sharedConfigPath)) ?? nil
    }

    /// The current Lock Screen footnote text, or empty when unset.
    static func lockScreenFootnote() -> String {
        guard let data = readSharedConfig(),
              let root = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any]
        else { return "" }
        return root[footnoteKey] as? String ?? ""
    }

    /// Sets (or clears, when empty) the Lock Screen footnote. The file is
    /// created when missing, and the original is backed up before the first edit.
    static func setLockScreenFootnote(_ text: String, log: (String) -> Void = { _ in }) throws {
        try Hotd0g.grant(directory)
        let existing = readSharedConfig()
        try backupSharedConfigOnce(existing)

        var format = PropertyListSerialization.PropertyListFormat.binary
        let root: NSMutableDictionary
        if let existing,
           let dict = try? PropertyListSerialization.propertyList(
               from: existing, options: [.mutableContainersAndLeaves], format: &format) as? NSMutableDictionary {
            root = dict
        } else {
            root = NSMutableDictionary()
        }
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.isEmpty { root.removeObject(forKey: footnoteKey) }
        else { root[footnoteKey] = value }

        guard let out = try? PropertyListSerialization.data(fromPropertyList: root, format: format, options: 0) else {
            throw ProfileStoreError.io("re-encode " + sharedConfigName)
        }
        try Hotd0g.writeCreating(sharedConfigPath, out)
        log("set LockScreenFootnote")
    }

    private static func backupSharedConfigOnce(_ data: Data?) throws {
        guard !hasFootnoteBackup else { return }
        try fm.createDirectory(at: backupDir, withIntermediateDirectories: true)
        if let data { try data.write(to: sharedConfigBackup, options: .atomic) }
        else { try Data().write(to: sharedConfigAbsentMarker, options: .atomic) }
    }

    /// Restores SharedDeviceConfiguration.plist from the pre-edit backup.
    static func restoreFootnote(log: (String) -> Void = { _ in }) throws {
        try? Hotd0g.grant(directory)
        if fm.fileExists(atPath: sharedConfigAbsentMarker.path) {
            try Hotd0g.remove(sharedConfigPath)
            try? fm.removeItem(at: sharedConfigAbsentMarker)
            log("restored (removed) " + sharedConfigName)
            return
        }
        guard let data = try? Data(contentsOf: sharedConfigBackup) else {
            throw ProfileStoreError.missing(sharedConfigName + " backup")
        }
        try Hotd0g.writeCreating(sharedConfigPath, data)
        try? fm.removeItem(at: sharedConfigBackup)
        log("restored " + sharedConfigName + " from backup")
    }
}
