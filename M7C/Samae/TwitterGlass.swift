// SPDX-License-Identifier: GPL-3.0-only
//
//  TwitterGlass.swift
//  Enables the X (Twitter) Liquid Glass redesign by editing the app's local
//  TFSFeatureSwitches override archive and its persisted gate — data-layer
//  only, no injection or re-signing. File access goes through Samae's Hotd0g
//  stack (token fast path, carrier, siriactionsd grant).
//

import Foundation
import Darwin

enum TwitterGlassError: LocalizedError {
    case failed(String)
    var errorDescription: String? { if case .failed(let m) = self { return m }; return nil }
}

/// NSKeyedArchiver surgery for X's `TFSFeatureSwitches` config: reads the
/// override values and rewrites them with the glass flag set.
private final class TwitterArchive {
    typealias TypeFn = @convention(c) () -> UInt
    typealias ValueFn = @convention(c) (UnsafeRawPointer) -> UInt32
    typealias CreateFn = @convention(c) (UnsafeRawPointer?, UInt32) -> UnsafeRawPointer?

    let uidType: TypeFn
    let uidValue: ValueFn
    let uidCreate: CreateFn
    let archive: NSMutableDictionary
    let objects: NSMutableArray
    let root: NSMutableDictionary
    var overrideValues: NSMutableDictionary?
    let originalCount: Int
    private(set) var parsedAccount: String = ""

    static let mainKey = "ios_liquid_glass_redesign_enabled"
    static let secondKey = "dummy_test1"
    static let secondEncoded = "N2QyNUhJZlh1NmNoaGQyRUx6R0VsS0c4ckNucGowaHBfaWZfeW91X2FyZV9yZWFkaW5nX3RoaXNfeW91X2hhdmVfdG9vX211Y2hfZnJlZV90aW1lX2dldF9hX2pvYl9hbmRfZm9sbG93X21ubWl0eXVzaGtpbl9vbl94XyU+W1t8LiVgPi99OjxfO15dI0AtPiYjPiwpeyMoJF4j"

    init(data: Data) throws {
        guard !data.isEmpty, data.count <= 32 * 1024 * 1024,
              let handle = dlopen(nil, RTLD_LAZY),
              let type = dlsym(handle, "_CFKeyedArchiverUIDGetTypeID"),
              let value = dlsym(handle, "_CFKeyedArchiverUIDGetValue"),
              let create = dlsym(handle, "_CFKeyedArchiverUIDCreate") else {
            throw TwitterGlassError.failed("System archiver API unavailable")
        }
        uidType = unsafeBitCast(type, to: TypeFn.self)
        uidValue = unsafeBitCast(value, to: ValueFn.self)
        uidCreate = unsafeBitCast(create, to: CreateFn.self)
        guard let doc = try PropertyListSerialization.propertyList(
            from: data, options: [.mutableContainersAndLeaves], format: nil) as? NSMutableDictionary,
              doc["$archiver"] as? String == "NSKeyedArchiver",
              let table = doc["$objects"] as? NSMutableArray,
              let top = doc["$top"] as? NSDictionary,
              let rootRef = top["root"],
              table.count > 0, table.count <= 500000 else {
            throw TwitterGlassError.failed("Unsupported X archive format")
        }
        archive = doc
        objects = table
        originalCount = table.count
        guard CFGetTypeID(rootRef as CFTypeRef) == uidType() else {
            throw TwitterGlassError.failed("X root reference is not a UID")
        }
        let rootIndex = Int(uidValue(Unmanaged.passUnretained(rootRef as AnyObject).toOpaque()))
        guard rootIndex >= 0, rootIndex < table.count,
              let rootDictionary = table[rootIndex] as? NSMutableDictionary else {
            throw TwitterGlassError.failed("X root object structure incompatible")
        }
        root = rootDictionary
        guard ["TFSFeatureSwitches", "TFSFeatureSwitchesPersistable"].contains(
            try Self.archiveClassName(of: root, objects: table, value: uidValue, type: uidType)
        ) else {
            throw TwitterGlassError.failed("X archive root class incompatible")
        }
        guard let accountRef = root["accountID"],
              let accountID = try Self.resolve(accountRef, objects: table, value: uidValue, type: uidType) as? String,
              !accountID.isEmpty else {
            throw TwitterGlassError.failed("X archive account missing")
        }
        parsedAccount = accountID
        guard let configRef = root["config"],
              let config = try Self.resolve(configRef, objects: table, value: uidValue, type: uidType) as? NSDictionary,
              try Self.archiveClassName(of: config, objects: table, value: uidValue, type: uidType) == "TFSFeatureSwitchesConfig",
              let values = config["values"] else {
            throw TwitterGlassError.failed("X main config structure incompatible")
        }
        _ = try Self.dictionary(values, objects: table, value: uidValue, type: uidType)
        if let overrideRef = root["overrideConfig"],
           let override = try Self.resolve(overrideRef, objects: table, value: uidValue, type: uidType) as? NSDictionary,
           try Self.archiveClassName(of: override, objects: table, value: uidValue, type: uidType) == "TFSFeatureSwitchesConfig",
           let values = override["values"] {
            overrideValues = try Self.dictionary(values, objects: table, value: uidValue, type: uidType)
        } else if let ref = root["overrideConfig"],
                  (try Self.resolve(ref, objects: table, value: uidValue, type: uidType) as? String) != "$null" {
            if let override = try Self.resolve(ref, objects: table, value: uidValue, type: uidType) as? NSDictionary,
               try Self.archiveClassName(of: override, objects: table, value: uidValue, type: uidType) == "TFSFeatureSwitchesConfig",
               let values = override["values"] {
                overrideValues = try Self.dictionary(values, objects: table, value: uidValue, type: uidType)
            } else {
                throw TwitterGlassError.failed("X override config structure incompatible")
            }
        }
    }

    private static func resolve(_ reference: Any, objects: NSArray, value: ValueFn, type: TypeFn) throws -> Any {
        guard CFGetTypeID(reference as CFTypeRef) == type() else {
            throw TwitterGlassError.failed("X object reference is not a UID")
        }
        let index = Int(value(Unmanaged.passUnretained(reference as AnyObject).toOpaque()))
        guard index >= 0, index < objects.count else {
            throw TwitterGlassError.failed("X object reference out of range")
        }
        return objects[index]
    }

    private func resolve(_ reference: Any) throws -> Any {
        try Self.resolve(reference, objects: objects, value: uidValue, type: uidType)
    }

    private static func archiveClassName(of object: NSDictionary, objects: NSArray, value: ValueFn, type: TypeFn) throws -> String {
        guard let ref = object["$class"],
              let cls = try resolve(ref, objects: objects, value: value, type: type) as? NSDictionary,
              let name = cls["$classname"] as? String else {
            throw TwitterGlassError.failed("X object missing archive class")
        }
        return name
    }

    private func archiveClassName(of object: NSDictionary) throws -> String {
        try Self.archiveClassName(of: object, objects: objects, value: uidValue, type: uidType)
    }

    private static func dictionary(_ reference: Any, objects: NSArray, value: ValueFn, type: TypeFn) throws -> NSMutableDictionary {
        guard let object = try resolve(reference, objects: objects, value: value, type: type) as? NSDictionary,
              ["NSDictionary", "NSMutableDictionary"].contains(try archiveClassName(of: object, objects: objects, value: value, type: type)),
              let keys = object["NS.keys"] as? NSArray,
              let values = object["NS.objects"] as? NSArray,
              keys.count == values.count else {
            throw TwitterGlassError.failed("X config dictionary structure incompatible")
        }
        let result = NSMutableDictionary()
        for i in 0..<keys.count {
            guard let key = try resolve(keys[i], objects: objects, value: value, type: type) as? String else {
                throw TwitterGlassError.failed("X config dictionary key invalid")
            }
            result[key] = values[i]
        }
        return result
    }

    private func add(_ value: Any) throws -> AnyObject {
        guard objects.count < Int(UInt32.max), let ptr = uidCreate(nil, UInt32(objects.count)) else {
            throw TwitterGlassError.failed("Failed to create archive UID")
        }
        let ref = Unmanaged<AnyObject>.fromOpaque(ptr).takeRetainedValue()
        objects.add(value)
        return ref
    }

    private func classReference(_ name: String) throws -> AnyObject {
        try add(["$classname": name, "$classes": [name, "NSObject"]])
    }

    private func dictionaryReference(_ dict: NSDictionary) throws -> AnyObject {
        let keys = dict.allKeys.compactMap { $0 as? String }.sorted()
        guard keys.count == dict.count else { throw TwitterGlassError.failed("X dictionary key type unexpected") }
        let refs = try keys.map { try add($0) }
        let vals = try keys.map { key -> Any in
            guard let value = dict[key] else { throw TwitterGlassError.failed("X dictionary value missing") }
            return value
        }
        return try add(["$class": try classReference("NSDictionary"), "NS.keys": refs, "NS.objects": vals])
    }

    func mainOverrideValue() throws -> Bool? {
        guard let overrides = overrideValues, let ref = overrides[Self.mainKey] else { return nil }
        guard let object = try resolve(ref) as? NSDictionary,
              try archiveClassName(of: object) == "TFSFeatureSwitchesValue",
              let valueRef = object["value"],
              let value = try resolve(valueRef) as? NSNumber else { return nil }
        return value.boolValue
    }

    func patch(enabled: Bool) throws -> Data {
        let overrides = overrideValues ?? NSMutableDictionary()
        let mainClass = try classReference("TFSFeatureSwitchesValue")
        let mainValue = try add(NSNumber(value: enabled))
        let mainRef = try add(["$class": mainClass, "value": mainValue])
        overrides[Self.mainKey] = mainRef
        if enabled {
            guard let bytes = Data(base64Encoded: Self.secondEncoded),
                  let second = String(data: bytes, encoding: .utf8) else {
                throw TwitterGlassError.failed("X secondary constant decode failed")
            }
            let secondClass = try classReference("TFSFeatureSwitchesValue")
            let secondValue = try add(second)
            let secondRef = try add(["$class": secondClass, "value": secondValue])
            overrides[Self.secondKey] = secondRef
        }
        let overrideClass = try classReference("TFSFeatureSwitchesConfig")
        root["overrideConfig"] = try add(["$class": overrideClass, "values": try dictionaryReference(overrides)])
        guard let output = try? PropertyListSerialization.data(fromPropertyList: archive, format: .binary, options: 0) else {
            throw TwitterGlassError.failed("X archive serialization failed")
        }
        let check = try TwitterArchive(data: output)
        guard check.parsedAccount == parsedAccount, try check.mainOverrideValue() == enabled else {
            throw TwitterGlassError.failed("X archive post-write verification failed")
        }
        return output
    }
}

/// X (Twitter) Liquid Glass toggle. Locates the app container, edits the
/// override archive(s) and the persisted gate, with automatic rollback.
enum TwitterGlass {
    static let bundleID = "com.atebits.Tweetie2"

    struct Result { var available = false; var enabled = false; var detail = ""; var displayName = "X" }

    private struct Container {
        let prefsPath: String
        let prefsFormat: PropertyListSerialization.PropertyListFormat
        let prefs: NSMutableDictionary
        let archivePaths: [String]
        let currentAccount: String
    }

    // MARK: - Access helpers (via Samae's Hotd0g)

    private static func readData(_ path: String) -> Data? {
        try? Data(contentsOf: URL(fileURLWithPath: path))
    }

    private static func writeInPlace(_ data: Data, _ path: String) -> Bool {
        var fd = open(path, O_WRONLY | O_TRUNC | O_CLOEXEC)
        if fd < 0 && errno == ENOENT { fd = open(path, O_WRONLY | O_CREAT | O_TRUNC | O_CLOEXEC, 0o644) }
        guard fd >= 0 else { return false }
        defer { close(fd) }
        var ok = true
        data.withUnsafeBytes { raw in
            var remaining = raw.count; var base = raw.baseAddress
            while remaining > 0 {
                let n = Darwin.write(fd, base, remaining)
                if n <= 0 { ok = false; break }
                remaining -= n; base = base?.advanced(by: n)
            }
        }
        fsync(fd)
        return ok
    }

    private static func readPlist(_ path: String) -> (NSMutableDictionary, PropertyListSerialization.PropertyListFormat)? {
        guard let data = readData(path) else { return nil }
        var format = PropertyListSerialization.PropertyListFormat.binary
        guard let obj = try? PropertyListSerialization.propertyList(
            from: data, options: [.mutableContainersAndLeaves], format: &format) as? NSMutableDictionary else { return nil }
        return (obj, format)
    }

    private static func writePlist(_ dict: NSDictionary, _ format: PropertyListSerialization.PropertyListFormat, _ path: String) -> Bool {
        guard let data = try? PropertyListSerialization.data(fromPropertyList: dict, format: format, options: 0) else { return false }
        return writeInPlace(data, path)
    }

    /// Candidate data-container paths for X, each already granted. Prefers the
    /// exact LaunchServices match; falls back to a granted enumeration.
    private static func appContainers() -> [String] {
        let root = "/private/var/mobile/Containers/Data/Application"
        // One subtree grant on the parent reaches the app-data root even when
        // the deeper inode walk misses it.
        try? Hotd0g.grant("/private/var/mobile/Containers")
        guard (try? Hotd0g.grant(root)) != nil,
              let names = try? FileManager.default.contentsOfDirectory(atPath: root) else { return [] }
        var out: [String] = []
        for n in names {
            let p = root + "/" + n
            if (try? Hotd0g.grant(p)) != nil { out.append(p) }
        }
        return out
    }

    private static func twitterContainers() -> [Container] {
        var result: [Container] = []
        for container in appContainers() {
            let cfgDir = container + "/Documents/com.twitter.TFSFeatureSwitches.config"
            let prefsDir = container + "/Library/Preferences"
            let base = prefsDir + "/com.atebits.Tweetie2.plist"
            let dotOne = prefsDir + "/com.atebits.Tweetie2.1.plist"
            let fm = FileManager.default
            let prefsPath = fm.fileExists(atPath: base) ? base : (fm.fileExists(atPath: dotOne) ? dotOne : nil)
            guard let prefsPath, fm.fileExists(atPath: cfgDir), let (prefs, format) = readPlist(prefsPath) else { continue }
            let names = ((try? fm.contentsOfDirectory(atPath: cfgDir)) ?? []).sorted()
            let prefix = "app.featureswitches.4."
            let archives = names.filter { $0.hasPrefix(prefix) && $0 != prefix + "- guest -" }.map { cfgDir + "/" + $0 }
            if archives.isEmpty { continue }
            result.append(Container(prefsPath: prefsPath, prefsFormat: format, prefs: prefs,
                                    archivePaths: archives, currentAccount: prefs["currentAccountID"] as? String ?? ""))
        }
        return result
    }

    // MARK: - Public API

    static func probe() -> Result {
        Hotd0g.autoDiscoverCarrier()
        let name = AppCatalog.name(for: bundleID) ?? "X"
        let containers = twitterContainers()
        guard !containers.isEmpty else { return Result(displayName: name) }
        var allEnabled = true
        var anyValid = false
        var accountLabel = ""
        for c in containers {
            for path in c.archivePaths {
                guard let data = readData(path), let archive = try? TwitterArchive(data: data) else { continue }
                anyValid = true
                let on = (try? archive.mainOverrideValue()) ?? nil ?? false
                if !on { allEnabled = false }
                if archive.parsedAccount == c.currentAccount { accountLabel = archive.parsedAccount }
            }
            if let gate = c.prefs["T1LiquidGlassRedesignPersistedGate"] as? NSNumber, !gate.boolValue { allEnabled = false }
        }
        guard anyValid else { return Result() }
        return Result(available: true, enabled: allEnabled,
                      detail: accountLabel.isEmpty ? "" : "Account: \(accountLabel)",
                      displayName: name)
    }

    static func setEnabled(_ enabled: Bool) throws {
        let containers = twitterContainers()
        guard !containers.isEmpty else { throw TwitterGlassError.failed("X account config not found") }
        var backups: [(String, Data)] = []
        do {
            for c in containers {
                for path in c.archivePaths {
                    guard let data = readData(path), let archive = try? TwitterArchive(data: data) else { continue }
                    let patched = try archive.patch(enabled: enabled)
                    guard writeInPlace(patched, path) else {
                        throw TwitterGlassError.failed("Failed to write X config (X may be running)")
                    }
                    backups.append((path, data))
                }
                let originalPrefs = c.prefs.copy() as? NSDictionary
                c.prefs["T1LiquidGlassRedesignPersistedGate"] = NSNumber(value: enabled)
                guard writePlist(c.prefs, c.prefsFormat, c.prefsPath) else {
                    throw TwitterGlassError.failed("Failed to write X preferences")
                }
                if let originalPrefs,
                   let data = try? PropertyListSerialization.data(fromPropertyList: originalPrefs, format: c.prefsFormat, options: 0) {
                    backups.append((c.prefsPath, data))
                }
            }
        } catch {
            for (path, data) in backups { _ = writeInPlace(data, path) }
            throw error
        }
    }
}
