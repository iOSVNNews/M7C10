// SPDX-License-Identifier: GPL-3.0-only
//
//  MobileGestaltStore.swift
//  Reads and writes the MobileGestalt capability cache through the MCM class-7
//  token (MCMExploit). Keeps a persistent backup of CacheExtra on first write
//  so the user can restore the original device-capability flags at any time.
//  A full device restart (power off/on) is required for changes to take effect.
//

import Foundation

enum MobileGestaltError: LocalizedError {
    case notFound, parse, noBackup
    var errorDescription: String? {
        switch self {
        case .notFound: return L("MobileGestalt cache not found.")
        case .parse:    return L("MobileGestalt cache could not be parsed.")
        case .noBackup: return L("No MobileGestalt backup found.")
        }
    }
}

enum MobileGestaltStore {
    static let path = MCMExploit.defaultTarget + "/" + MCMExploit.defaultRead
    private static let cacheExtraKey = "CacheExtra"

    /// Backup file next to the app's own Documents. Keeps the original
    /// CacheExtra dictionary from before Samae's first write.
    private static var backupURL: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return docs.appendingPathComponent("mobilegestalt-backup.plist")
    }

    static var hasBackup: Bool { FileManager.default.fileExists(atPath: backupURL.path) }

    /// The CacheExtra snapshot captured before Samae's first write.
    static func originalCacheExtra() -> [String: Any]? {
        guard let data = try? Data(contentsOf: backupURL),
              let extra = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else {
            return nil
        }
        return extra
    }

    private static func readRoot() throws -> [String: Any] {
        _ = MCMExploit.acquireAutoToken()
        guard let data = try Hotd0g.readOptional(path) else { throw MobileGestaltError.notFound }
        guard let root = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else {
            throw MobileGestaltError.parse
        }
        return root
    }

    /// Current CacheExtra dictionary (empty if unreadable). Call off the main thread.
    static func cacheExtra() -> [String: Any] {
        ((try? readRoot())?[cacheExtraKey] as? [String: Any]) ?? [:]
    }

    private static func plistEqual(_ a: Any?, _ b: Any?) -> Bool {
        guard let a = a as? NSObject, let b = b as? NSObject else { return a == nil && b == nil }
        return a.isEqual(b)
    }

    /// Snapshot the device's CacheExtra to disk. Never overwrites an existing
    /// backup — the oldest (original) one is what Restore relies on.
    private static func captureBackupIfNeeded(log: (String) -> Void) throws {
        if hasBackup { return }
        let root = try readRoot()
        let extra = root[cacheExtraKey] as? [String: Any] ?? [:]
        let data = try PropertyListSerialization.data(fromPropertyList: extra, format: .binary, options: 0)
        try data.write(to: backupURL, options: .atomic)
        log("backup saved: \(data.count) bytes, \(extra.count) keys")
    }

    /// Writes `set` and deletes `remove` in CacheExtra, then verifies by reading
    /// back. Always captures a backup before the first write. Returns true when
    /// the change persisted on disk, false when the system rejected it
    /// (e.g. iOS 27.3 beta 2+). Throws on access/IO failure.
    static func apply(set: [String: Any], remove: Set<String>, log: (String) -> Void) throws -> Bool {
        _ = MCMExploit.acquireAutoToken()
        try captureBackupIfNeeded(log: log)
        var root = try readRoot()
        var extra = root[cacheExtraKey] as? [String: Any] ?? [:]
        for (k, v) in set { extra[k] = v }
        for k in remove { extra.removeValue(forKey: k) }
        root[cacheExtraKey] = extra
        let out = try PropertyListSerialization.data(fromPropertyList: root, format: .binary, options: 0)
        try Hotd0g.write(path, out)
        log("wrote \(out.count) bytes; +\(set.count) / -\(remove.count) keys")

        guard let back = try Hotd0g.readOptional(path),
              let rroot = try? PropertyListSerialization.propertyList(from: back, format: nil) as? [String: Any],
              let rextra = rroot[cacheExtraKey] as? [String: Any] else { return false }
        // Compare the whole document, not just the keys we touched: if the
        // system rewrites or drops unrelated fields, report it instead of
        // claiming the change stuck.
        guard (rroot as NSDictionary).isEqual(to: root) else { return false }
        for (k, v) in set where !plistEqual(rextra[k], v) { return false }
        for k in remove where rextra[k] != nil { return false }
        return true
    }

    /// Restore the CacheExtra dictionary to the backup captured before the
    /// first write. The backup file is kept so later Restore calls still work.
    static func restore(log: (String) -> Void) throws -> Bool {
        guard hasBackup else { throw MobileGestaltError.noBackup }
        _ = MCMExploit.acquireAutoToken()
        let backupData = try Data(contentsOf: backupURL)
        guard let originalExtra = try PropertyListSerialization.propertyList(from: backupData, format: nil) as? [String: Any] else {
            throw MobileGestaltError.parse
        }
        var root = try readRoot()
        root[cacheExtraKey] = originalExtra
        let out = try PropertyListSerialization.data(fromPropertyList: root, format: .binary, options: 0)
        try Hotd0g.write(path, out)
        log("restored CacheExtra: \(originalExtra.count) keys from backup")

        guard let back = try Hotd0g.readOptional(path),
              let rroot = try? PropertyListSerialization.propertyList(from: back, format: nil) as? [String: Any],
              let _ = rroot[cacheExtraKey] as? [String: Any] else { return false }
        return (rroot as NSDictionary).isEqual(to: root)
    }
}
