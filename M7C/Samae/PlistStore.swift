// SPDX-License-Identifier: GPL-3.0-only
//
//  PlistStore.swift
//  Direct preference edits with per-key snapshots. Never replace the entire
//  domain with a backup: other settings may have changed in the meantime.

import Foundation

enum PlistDomain: String, CaseIterable {
    case springboard = "com.apple.springboard"
    case globalPreferences = ".GlobalPreferences"
    case camera = "com.apple.camera"
    case sharingd = "com.apple.sharingd"
    case coreAnimation = "com.apple.coreanimation"
    case pasteboard = "com.apple.Pasteboard"
    case accessibility = "com.apple.Accessibility"
    case safari = "com.apple.mobilesafari"
    case coreMotion = "com.apple.CoreMotion"
    case appStore = "com.apple.AppStore"
    case backboardd = "com.apple.backboardd"
    case wifiUI = "com.apple.wifi.ui"
    case uiKit = "com.apple.UIKit"
    case softwareUpdateServices = "com.apple.softwareupdateservicesd"
    case mobileSoftwareUpdate = "com.apple.MobileSoftwareUpdate"
    case demoSettings = "com.apple.demo-settings"

    var fileName: String { rawValue + ".plist" }
}

enum PlistStoreError: LocalizedError {
    case io(String)
    var errorDescription: String? {
        switch self {
        case .io(let s): return L("Read/write failed: ") + s
        }
    }
}

final class PlistStore {
    static let shared = PlistStore()

    let accessMethod = "hotd0g · Library/Preferences"
    private let recordKey = "Samae.prefs.written.v1"

    // MARK: - Keys Samae has written (for restore)

    private func recordedKeys(_ domain: PlistDomain) -> [String] {
        let map = UserDefaults.standard.dictionary(forKey: recordKey) as? [String: [String]] ?? [:]
        return map[domain.rawValue] ?? []
    }

    private func snapshotURL(_ domain: PlistDomain) -> URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Samae/PreferenceBackups")
            .appendingPathComponent(domain.fileName)
    }

    /// An empty array records an originally absent key. A single element preserves
    /// its exact plist value, including an explicit false or an empty collection.
    private func originals(_ domain: PlistDomain) throws -> [String: [Any]] {
        let url = snapshotURL(domain)
        guard let data = try StoredFile.readIfPresent(url) else {
            return [:]
        }
        guard let values = try StoredFile.dictionary(data, at: url) as? [String: [Any]],
              !values.isEmpty, values.values.allSatisfy({ $0.count <= 1 }) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return values
    }

    private func snapshot(_ domain: PlistDomain, keys: [String], current: [String: Any]) throws {
        var saved = try originals(domain)
        let legacy = Set(recordedKeys(domain))
        for key in keys where saved[key] == nil && !legacy.contains(key) {
            saved[key] = current[key].map { [$0] } ?? []
        }
        guard !saved.isEmpty else {
            return
        }
        let url = snapshotURL(domain)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        let bytes = try PropertyListSerialization.data(fromPropertyList: saved, format: .binary, options: 0)
        try bytes.write(to: url, options: .atomic)
    }

    private func clearRecorded(_ domain: PlistDomain) {
        var map = UserDefaults.standard.dictionary(forKey: recordKey) as? [String: [String]] ?? [:]
        map.removeValue(forKey: domain.rawValue)
        UserDefaults.standard.set(map, forKey: recordKey)
    }

    // MARK: - Direct system plist I/O via hotd0g

    /// Reads the real system preference file under `/private/var/mobile/Library/Preferences/`.
    /// We must NOT use `CFPreferencesCopyAppValue` / `CFPreferencesSetAppValue` for
    /// `com.apple.springboard`, because iOS redirects sandboxed app-domain calls to
    /// the app's own container plist where SpringBoard never reads them.
    func value(forKey key: String, domain: PlistDomain) -> Any? {
        readDiskDictionary(domain)?[key]
    }

    /// Reads the entire preference dictionary once (avoids repeated hotd0g grants during load).
    func dictionary(for domain: PlistDomain) -> [String: Any] {
        readDiskDictionary(domain) ?? [:]
    }

    func allKeys(_ domain: PlistDomain) -> [String] {
        Array(dictionary(for: domain).keys).sorted()
    }

    private func readDiskDictionary(_ domain: PlistDomain) -> [String: Any]? {
        guard (try? Hotd0g.grant("/private/var/mobile/Library")) != nil else { return nil }
        let path = "/private/var/mobile/Library/Preferences/" + domain.fileName
        guard let data = FileManager.default.contents(atPath: path),
              let obj = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil),
              let parsed = obj as? [String: Any] else { return nil }
        return parsed
    }

    func hasBackup(_ domain: PlistDomain) -> Bool {
        !recordedKeys(domain).isEmpty || FileManager.default.fileExists(atPath: snapshotURL(domain).path)
    }

    // MARK: - Write

    /// UserDefaults key (Settings toggle, OFF by default). When on, writes are
    /// re-asserted several times to beat cfprefsd and the result is read back to
    /// detect a revert. When off, a single plain write is done.
    static let reassertDefaultsKey = "Samae.reassertWrites"

    /// Writes `changes` to the domain plist. Returns whether the system reverted
    /// the change shortly after — only checked when re-assert is enabled;
    /// otherwise always returns false.
    @discardableResult
    func write(_ domain: PlistDomain, changes: [String: Any?], log: (String) -> Void) throws -> Bool {
        guard !changes.isEmpty else { return false }
        for (key, value) in changes {
            SamaeLog.shared.append("[prefs] set \(key) = \(value.map { "\($0)" } ?? "<remove>") in \(domain.fileName)")
        }
        try writeFileFallback(domain, changes: changes, captureOriginals: true, log: log)
        guard UserDefaults.standard.bool(forKey: Self.reassertDefaultsKey) else { return false }
        reinforce(domain, changes: changes, log: log)
        let didRevert = systemReverted(domain, changes: changes)
        if didRevert { log("\u{26A0} \(domain.fileName): the system wrote the old values back") }
        return didRevert
    }

    /// After a short settle delay, re-reads the on-disk plist to see whether
    /// cfprefsd restored the old values over our write.
    private func systemReverted(_ domain: PlistDomain, changes: [String: Any?]) -> Bool {
        Thread.sleep(forTimeInterval: 1.0)
        let url = URL(fileURLWithPath: "/private/var/mobile/Library/Preferences/" + domain.fileName)
        guard let data = try? Data(contentsOf: url),
              let dict = try? StoredFile.dictionary(data, at: url) else { return false }
        for (key, value) in changes {
            if let value {
                if !Self.plistEqual(dict[key], value) { return true }
            } else if dict[key] != nil {
                return true
            }
        }
        return false
    }

    private static func plistEqual(_ a: Any?, _ b: Any?) -> Bool {
        guard let a = a as? NSObject else { return b == nil }
        guard let b = b as? NSObject else { return false }
        return a.isEqual(b)
    }

    /// cfprefsd keeps the domain cached in RAM and re-flushes its old copy over
    /// our direct on-disk edit within a second or two — so a single write often
    /// gets reverted before the user can force-restart (writing it "2-3 times"
    /// by hand is what makes it stick). Re-assert the same change a few times
    /// over a couple of seconds so our value is the one on disk at reboot.
    private func reinforce(_ domain: PlistDomain, changes: [String: Any?], log: (String) -> Void) {
        for round in 1...6 {
            Thread.sleep(forTimeInterval: 0.4)
            do {
                try writeFileFallback(domain, changes: changes, captureOriginals: false, log: { _ in })
            } catch {
                SamaeLog.shared.append("[prefs] reinforce round \(round) failed: \(error.localizedDescription)")
                break
            }
        }
        log("re-asserted \(changes.count) key(s) in \(domain.fileName) over several rounds to beat cfprefsd")
    }

    /// Writes the plist file directly after granting `/private/var/mobile/Library`.
    private func writeFileFallback(_ domain: PlistDomain, changes: [String: Any?],
                                   captureOriginals: Bool, log: (String) -> Void) throws {
        do {
            try Hotd0g.grant("/private/var/mobile/Library")
        } catch {
            throw PlistStoreError.io("Library grant failed: \(error.localizedDescription)")
        }
        let path = "/private/var/mobile/Library/Preferences/" + domain.fileName
        let url = URL(fileURLWithPath: path)
        let existing = try StoredFile.readIfPresent(url)
        var dict = try existing.map { try StoredFile.dictionary($0, at: url) } ?? [:]
        if captureOriginals {
            try snapshot(domain, keys: Array(changes.keys), current: dict)
        }
        for (key, value) in changes {
            if let value {
                dict[key] = value
            } else {
                dict.removeValue(forKey: key)
            }
        }
        guard let data = try? PropertyListSerialization.data(fromPropertyList: dict, format: .binary, options: 0) else {
            throw PlistStoreError.io("could not encode \(domain.fileName)")
        }
        do {
            try data.write(to: url)
        } catch {
            throw PlistStoreError.io("\(domain.fileName) is not writable: \(error.localizedDescription)")
        }
        guard try Data(contentsOf: url) == data else {
            throw PlistStoreError.io("verification failed: \(domain.fileName)")
        }
        SamaeLog.shared.append("[prefs] wrote \(changes.count) key(s) directly to \(domain.fileName) — reboot required")
        log("wrote \(changes.count) key(s) directly to \(domain.fileName) (reboot required)")
    }

    // MARK: - Restore

    /// Legacy installations recorded key names only. Preserve their removal
    /// behavior and restore exact pre-edit values for newly tracked keys.
    @discardableResult
    func restore(_ domain: PlistDomain, log: (String) -> Void) throws -> Bool {
        let saved = try originals(domain)
        var changes: [String: Any?] = [:]
        for key in recordedKeys(domain) {
            changes.updateValue(nil, forKey: key)
        }
        for (key, values) in saved {
            changes.updateValue(values.first, forKey: key)
        }
        guard !changes.isEmpty else {
            return false
        }
        try writeFileFallback(domain, changes: changes, captureOriginals: false, log: log)
        if !saved.isEmpty {
            try FileManager.default.removeItem(at: snapshotURL(domain))
        }
        clearRecorded(domain)
        return true
    }

    // MARK: - Diagnostics

    func diagnostics() -> String {
        var lines: [String] = ["access: \(accessMethod)"]
        for domain in PlistDomain.allCases {
            let saved = (try? originals(domain)) ?? [:]
            let recorded = Set(recordedKeys(domain)).union(saved.keys).sorted()
            lines.append("\(domain.rawValue): written=\(recorded.count)")
            var sample: [String] = []
            for key in recorded.prefix(6) {
                if let v = value(forKey: key, domain: domain) { sample.append("\(key)=\(v)") }
            }
            if !sample.isEmpty { lines.append("   " + sample.joined(separator: ", ")) }
        }
        return lines.joined(separator: "\n")
    }
}
