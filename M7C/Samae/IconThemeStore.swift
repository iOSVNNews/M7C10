// SPDX-License-Identifier: GPL-3.0-only
//
//  IconThemeStore.swift
//  Custom app icons via WebClips (`ApplicationBundleIdentifier`) + automatic
//  in-place swap in SpringBoard's `IconState.plist` so the original app icon
//  moves to the App Library automatically on NeoSpring respring.
//

import Foundation
import UIKit
import Darwin

enum IconThemeError: LocalizedError {
    case invalidInput(String)
    case io(String)

    var errorDescription: String? {
        switch self {
        case .invalidInput(let s): return s
        case .io(let s): return L("Read/write failed: ") + s
        }
    }
}

struct HomeScreenApp: Identifiable, Hashable {
    let bundleID: String
    let displayName: String

    var id: String { bundleID }
}

struct ThemedIconRecord: Identifiable, Codable, Equatable {
    let id: UUID
    let bundleID: String
    let webclipID: String
    let title: String
    let hideOriginal: Bool
    let createdAt: Date
    // Older records only saved the requested mode, not what each layout contained.
    var replacedLayouts: [String]? = nil
}

final class IconThemeStore {
    static let shared = IconThemeStore()

    private let fm = FileManager.default
    private let libraryRoot = "/private/var/mobile/Library"
    private let webClipsDir = "/private/var/mobile/Library/WebClips"
    private let iconStatePath = "/private/var/mobile/Library/SpringBoard/IconState.plist"
    private let desiredIconStatePath = "/private/var/mobile/Library/SpringBoard/DesiredIconState.plist"

    private var baseDir: URL {
        fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Samae/IconTheme", isDirectory: true)
    }

    private var backupsDir: URL {
        baseDir.appendingPathComponent("Backups", isDirectory: true)
    }

    private var thumbnailsDir: URL {
        baseDir.appendingPathComponent("Thumbnails", isDirectory: true)
    }

    private var recordsURL: URL {
        baseDir.appendingPathComponent("records.json")
    }

    private var iconStateBackupURL: URL {
        backupsDir.appendingPathComponent("IconState.plist")
    }

    private var desiredIconStateBackupURL: URL {
        backupsDir.appendingPathComponent("DesiredIconState.plist")
    }

    var hasLayoutBackup: Bool {
        fm.fileExists(atPath: iconStateBackupURL.path)
    }

    // MARK: - Records & Thumbnails

    func loadRecords() -> [ThemedIconRecord] {
        (try? readRecords()) ?? []
    }

    /// A failed read must never turn into an empty list during a mutation.
    fileprivate func readRecords() throws -> [ThemedIconRecord] {
        guard let data = try StoredFile.readIfPresent(recordsURL) else {
            return []
        }
        let list = try JSONDecoder().decode([ThemedIconRecord].self, from: data)
        guard list.allSatisfy({ !$0.webclipID.isEmpty && !$0.webclipID.contains("/") }) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return list.sorted { $0.createdAt > $1.createdAt }
    }

    private func saveRecords(_ records: [ThemedIconRecord]) throws {
        try fm.createDirectory(at: baseDir, withIntermediateDirectories: true)
        let data = try JSONEncoder().encode(records)
        try data.write(to: recordsURL, options: .atomic)
    }

    func thumbnailData(for record: ThemedIconRecord) -> Data? {
        let url = thumbnailsDir.appendingPathComponent("\(record.webclipID).png")
        return try? Data(contentsOf: url)
    }

    private func saveThumbnail(_ pngData: Data, webclipID: String) {
        try? fm.createDirectory(at: thumbnailsDir, withIntermediateDirectories: true)
        let url = thumbnailsDir.appendingPathComponent("\(webclipID).png")
        try? pngData.write(to: url, options: .atomic)
    }

    private func removeThumbnail(webclipID: String) {
        let url = thumbnailsDir.appendingPathComponent("\(webclipID).png")
        try? fm.removeItem(at: url)
    }

    // MARK: - Scan Home Screen Apps from IconState.plist

    func scanHomeScreenApps() throws -> [HomeScreenApp] {
        try Hotd0g.grant(libraryRoot)
        guard let data = fm.contents(atPath: iconStatePath),
              let obj = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil),
              let dict = obj as? [String: Any] else {
            throw IconThemeError.io("IconState.plist could not be read")
        }
        var found: [String] = []
        var seen = Set<String>()

        func collect(_ value: Any?) {
            if let str = value as? String {
                // Skip WebClip 32-hex IDs; keep standard reverse-DNS bundle IDs.
                if str.contains("."), seen.insert(str).inserted {
                    found.append(str)
                }
            } else if let arr = value as? [Any] {
                for item in arr { collect(item) }
            } else if let d = value as? [String: Any] {
                if let sub = d["iconLists"] { collect(sub) }
            }
        }

        collect(dict["buttonBar"])
        collect(dict["iconLists"])

        return found.map { id in
            HomeScreenApp(bundleID: id, displayName: Self.friendlyName(for: id))
        }
    }

    // MARK: - Apply Custom Icon

    /// UserDefaults key for the "hide themed icon labels" option.
    static let hideLabelsDefaultsKey = "Samae.icon.hideLabels"

    func apply(bundleID: String, title: String, iconPNG: Data, hideOriginal: Bool,
               hideLabel: Bool = false, log: (String) -> Void) throws -> ThemedIconRecord {
        let cleanID = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanID.isEmpty, cleanID.contains(".") else {
            throw IconThemeError.invalidInput(L("Enter a valid Bundle ID (for example com.tencent.xin)."))
        }
        guard !cleanTitle.isEmpty else {
            throw IconThemeError.invalidInput(L("Enter a display name for the icon."))
        }

        try Hotd0g.grant(libraryRoot)
        try backupIconStateIfNeeded(log)

        // Reuse existing webclip if this bundleID was already themed.
        var records = try readRecords()
        let existingIndex = records.firstIndex { $0.bundleID == cleanID }
        let webclipID = existingIndex.map { records[$0].webclipID }
            ?? UUID().uuidString.replacingOccurrences(of: "-", with: "")

        // 1. Grant /private/var/mobile/Library/WebClips directly (if it exists) before mkdir
        try ensureDirectory(webClipsDir)
        do {
            try Hotd0g.grant(webClipsDir)
            log("granted \(webClipsDir)")
        } catch {
            log("direct WebClips grant failed (\(error.localizedDescription)), using Library lease")
        }
        let clipDir = "\(webClipsDir)/\(webclipID).webclip"
        let existed = fm.fileExists(atPath: clipDir)
        let iconPath = "\(clipDir)/icon.png"
        let infoPath = "\(clipDir)/Info.plist"
        let originalIcon = try StoredFile.readIfPresent(URL(fileURLWithPath: iconPath))
        let originalInfo = try StoredFile.readIfPresent(URL(fileURLWithPath: infoPath))
        do {
            try ensureDirectory(clipDir)
        } catch {
            var st = stat()
            if stat(webClipsDir, &st) == 0 {
                log(String(format: "WebClips stat: uid=%d gid=%d mode=%o flags=0x%x",
                           st.st_uid, st.st_gid, st.st_mode & 0o7777, st.st_flags))
            }
            throw error
        }

        // Each batch item commits independently. If a later step fails, undo
        // this item's assets without removing a previously installed theme.
        var committed = false
        defer {
            if !committed {
                do {
                    if existed {
                        for (path, original) in [(iconPath, originalIcon), (infoPath, originalInfo)] {
                            if let original {
                                try writeRawFile(path, data: original)
                            } else if fm.fileExists(atPath: path) {
                                try fm.removeItem(atPath: path)
                            }
                        }
                    } else {
                        try removeWebClipDirectory(clipDir)
                    }
                } catch {
                    log("WebClip rollback failed: \(error.localizedDescription)")
                }
            }
        }

        try writeRawFile(iconPath, data: iconPNG)
        log("wrote \(webclipID).webclip/icon.png (\(iconPNG.count)B)")

        // 3. Write Info.plist the CowabungaLite way: ApplicationBundleIdentifier
        //    launches the app directly, and omitting the URL key entirely (not an
        //    empty string) is what stops iOS from opening a web link/redirect.
        //    A blank Title hides the icon label.
        let info: [String: Any] = [
            "ApplicationBundleIdentifier": cleanID,
            "IsAppClip": false,
            "FullScreen": true,
            "ContentMode": "UIWebClipContentModeRecommended",
            "Title": hideLabel ? "" : cleanTitle,
            "IconIsPrecomposed": true,
            "RemovalDisallowed": false,
        ]
        guard let infoData = try? PropertyListSerialization.data(fromPropertyList: info, format: .binary, options: 0) else {
            throw IconThemeError.io("could not encode WebClip Info.plist")
        }
        try writeRawFile(infoPath, data: infoData)
        log("wrote \(webclipID).webclip/Info.plist → \(cleanID)")

        let previous = existingIndex.map { records[$0] }
        var record = ThemedIconRecord(
            id: previous?.id ?? UUID(),
            bundleID: cleanID,
            webclipID: webclipID,
            title: cleanTitle,
            hideOriginal: hideOriginal,
            createdAt: Date()
        )
        try updateLayouts(bundle: cleanID, clip: webclipID, previous: previous, hide: hideOriginal) { replaced in
            record.replacedLayouts = replaced
            if let idx = existingIndex {
                records[idx] = record
            } else {
                records.insert(record, at: 0)
            }
            try saveRecords(records)
        }
        committed = true
        saveThumbnail(iconPNG, webclipID: webclipID)
        return record
    }

    // MARK: - Restore Single / All

    func restore(_ record: ThemedIconRecord, log: (String) -> Void) throws {
        try Hotd0g.grant(libraryRoot)
        let clipDir = "\(webClipsDir)/\(record.webclipID).webclip"
        var records = try readRecords()
        guard let current = records.first(where: { $0.id == record.id && $0.webclipID == record.webclipID }) else {
            throw CocoaError(.fileReadNoSuchFile)
        }
        try updateLayouts(bundle: current.bundleID, clip: current.webclipID,
                          previous: current, hide: nil)

        try removeWebClipDirectory(clipDir)
        log("removed \(record.webclipID).webclip")
        records.removeAll { $0.id == record.id }
        try saveRecords(records)
        removeThumbnail(webclipID: record.webclipID)
    }

    func restoreAll(log: (String) -> Void) throws {
        try Hotd0g.grant(libraryRoot)
        let records = try readRecords()
        // Validate both snapshots before deleting any clips or their recovery records.
        let primary = try Data(contentsOf: iconStateBackupURL)
        let desired = try StoredFile.readIfPresent(desiredIconStateBackupURL)
        _ = try StoredFile.dictionary(primary, at: iconStateBackupURL)
        if let desired {
            _ = try StoredFile.dictionary(desired, at: desiredIconStateBackupURL)
        }
        try writeRawFile(iconStatePath, data: primary)
        log("restored original IconState.plist")
        if let desired {
            try writeRawFile(desiredIconStatePath, data: desired)
            log("restored original DesiredIconState.plist")
        }

        for rec in records {
            try removeWebClipDirectory("\(webClipsDir)/\(rec.webclipID).webclip")
            removeThumbnail(webclipID: rec.webclipID)
        }
        log("removed \(records.count) WebClip(s)")
        try saveRecords([])
    }

    /// Writes the backed-up IconState.plist (and DesiredIconState.plist) straight
    /// back to disk, independent of the themed-icon records. Use this to recover
    /// when the normal restore leaves the Home Screen in a bad state.
    func forceRestoreIconState(log: (String) -> Void) throws {
        try Hotd0g.grant(libraryRoot)
        guard let primary = try StoredFile.readIfPresent(iconStateBackupURL) else {
            throw IconThemeError.io(L("No IconState backup to restore."))
        }
        _ = try StoredFile.dictionary(primary, at: iconStateBackupURL)
        try writeRawFile(iconStatePath, data: primary)
        log("force-restored IconState.plist")
        if let desired = try StoredFile.readIfPresent(desiredIconStateBackupURL) {
            _ = try StoredFile.dictionary(desired, at: desiredIconStateBackupURL)
            try writeRawFile(desiredIconStatePath, data: desired)
            log("force-restored DesiredIconState.plist")
        }
    }

    // MARK: - Home Screen Presets

    private var presetsDir: URL { baseDir.appendingPathComponent("Presets", isDirectory: true) }

    struct HomePreset: Identifiable, Hashable {
        let name: String
        let date: Date
        var id: String { name }
    }

    func listPresets() -> [HomePreset] {
        let dirs = (try? fm.contentsOfDirectory(
            at: presetsDir, includingPropertiesForKeys: [.contentModificationDateKey, .isDirectoryKey],
            options: [.skipsHiddenFiles])) ?? []
        return dirs.compactMap { url -> HomePreset? in
            guard (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else { return nil }
            let date = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            return HomePreset(name: url.lastPathComponent, date: date)
        }.sorted { $0.date > $1.date }
    }

    /// Snapshots the current IconState.plist + DesiredIconState.plist (and the
    /// themed-icon records) under a name, so the whole Home Screen — including
    /// whichever theme is applied — can be restored later.
    @discardableResult
    func savePreset(name: String, log: (String) -> Void = { _ in }) throws -> HomePreset {
        try Hotd0g.grant(libraryRoot)
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { throw IconThemeError.invalidInput(L("Enter a name for this Home Screen.")) }
        let safe = clean.replacingOccurrences(of: "/", with: "-")
        let dir = presetsDir.appendingPathComponent(safe, isDirectory: true)
        try? fm.removeItem(at: dir)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        var saved = 0
        for (path, file) in [(iconStatePath, "IconState.plist"), (desiredIconStatePath, "DesiredIconState.plist")] {
            if let data = fm.contents(atPath: path) {
                try data.write(to: dir.appendingPathComponent(file), options: .atomic)
                saved += 1
            }
        }
        guard saved > 0 else { throw IconThemeError.io(L("Could not read the current Home Screen state.")) }
        if let recs = try? Data(contentsOf: recordsURL) {
            try? recs.write(to: dir.appendingPathComponent("records.json"), options: .atomic)
        }
        log("saved Home Screen preset \(safe) (\(saved) layout file(s))")
        return HomePreset(name: safe, date: Date())
    }

    /// Writes a saved preset's IconState back to the device via hotd0g.
    func restorePreset(name: String, log: (String) -> Void = { _ in }) throws {
        try Hotd0g.grant(libraryRoot)
        let dir = presetsDir.appendingPathComponent(name, isDirectory: true)
        guard fm.fileExists(atPath: dir.path) else { throw IconThemeError.io(L("That Home Screen backup is missing.")) }
        var wrote = 0
        for (path, file) in [(iconStatePath, "IconState.plist"), (desiredIconStatePath, "DesiredIconState.plist")] {
            let src = dir.appendingPathComponent(file)
            guard let data = try? Data(contentsOf: src) else { continue }
            _ = try PropertyListSerialization.propertyList(from: data, options: [], format: nil)
            try writeRawFile(path, data: data)
            wrote += 1
            log("restored \(file)")
        }
        guard wrote > 0 else { throw IconThemeError.io(L("That Home Screen backup is empty.")) }
        let recSrc = dir.appendingPathComponent("records.json")
        if let recs = try? Data(contentsOf: recSrc) {
            try? fm.createDirectory(at: baseDir, withIntermediateDirectories: true)
            try? recs.write(to: recordsURL, options: .atomic)
        }
    }

    func deletePreset(name: String) {
        try? fm.removeItem(at: presetsDir.appendingPathComponent(name, isDirectory: true))
    }

    // MARK: - IconState.plist Helpers

    private func backupIconStateIfNeeded(_ log: (String) -> Void) throws {
        try fm.createDirectory(at: backupsDir, withIntermediateDirectories: true)
        for (path, data, _) in try layouts() {
            let url = path == iconStatePath ? iconStateBackupURL : desiredIconStateBackupURL
            if let saved = try StoredFile.readIfPresent(url) {
                _ = try StoredFile.dictionary(saved, at: url)
                continue
            }
            try data.write(to: url, options: .atomic)
            log("backed up \(url.lastPathComponent) (\(data.count)B)")
        }
    }

    /// Only the secondary layout may be absent. Decode both before any edits.
    private func layouts() throws -> [(String, Data, [String: Any])] {
        var result: [(String, Data, [String: Any])] = []
        for path in [iconStatePath, desiredIconStatePath] {
            let url = URL(fileURLWithPath: path)
            guard let data = try StoredFile.readIfPresent(url) else {
                if path == iconStatePath {
                    throw CocoaError(.fileReadNoSuchFile)
                }
                continue
            }
            result.append((path, data, try StoredFile.dictionary(data, at: url)))
        }
        return result
    }

    /// A nil mode removes only the managed clip, preserving later user edits.
    private func updateLayouts(
        bundle: String, clip: String, previous: ThemedIconRecord?, hide: Bool?,
        commit: ([String]) throws -> Void = { _ in }
    ) throws {
        var replaced: [String] = []
        var writes: [(path: String, original: Data, edited: Data)] = []
        for (path, original, layout) in try layouts() {
            let name = (path as NSString).lastPathComponent
            let displaced: Bool
            if let known = previous?.replacedLayouts {
                displaced = known.contains(name)
            } else if previous?.hideOriginal == true {
                // Infer legacy placement from the snapshot only if it exists.
                let url = backupsDir.appendingPathComponent(name)
                if let bytes = try StoredFile.readIfPresent(url) {
                    displaced = IconLayout.contains(bundle, in: try StoredFile.dictionary(bytes, at: url))
                } else {
                    displaced = true
                }
            } else {
                displaced = false
            }
            var edited = layout
            if IconLayout.update(&edited, bundle: bundle, clip: clip,
                                 wasReplaced: displaced, hideOriginal: hide) {
                replaced.append(name)
            }
            let bytes = try PropertyListSerialization.data(fromPropertyList: edited, format: .binary, options: 0)
            writes.append((path, original, bytes))
        }
        // Keep both layouts recoverable until the record has also been saved.
        var attempted = 0
        do {
            for write in writes {
                attempted += 1
                try writeRawFile(write.path, data: write.edited)
            }
            try commit(replaced)
        } catch {
            for write in writes.prefix(attempted).reversed() {
                try? writeRawFile(write.path, data: write.original)
            }
            throw error
        }
    }

    // MARK: - Low-level File Helpers

    private func ensureDirectory(_ path: String) throws {
        var isDir: ObjCBool = false
        if fm.fileExists(atPath: path, isDirectory: &isDir), isDir.boolValue { return }
        if mkdir(path, 0o755) != 0, errno != EEXIST {
            throw IconThemeError.io("mkdir \(path): \(String(cString: strerror(errno)))")
        }
    }

    private func writeRawFile(_ path: String, data: Data) throws {
        let fd = open(path, O_CREAT | O_WRONLY | O_TRUNC, 0o644)
        guard fd >= 0 else {
            throw IconThemeError.io("\((path as NSString).lastPathComponent): \(String(cString: strerror(errno)))")
        }
        defer { close(fd) }
        var ok = true
        data.withUnsafeBytes { raw in
            var remaining = raw.count
            var base = raw.baseAddress
            while remaining > 0 {
                let n = Darwin.write(fd, base, remaining)
                if n <= 0 { ok = false; break }
                remaining -= n
                base = base?.advanced(by: n)
            }
        }
        if !ok || fsync(fd) != 0 {
            throw IconThemeError.io("write \((path as NSString).lastPathComponent): \(String(cString: strerror(errno)))")
        }
    }

    private func removeWebClipDirectory(_ dir: String) throws {
        guard fm.fileExists(atPath: dir) else { return }
        // Make sure the sandbox lease covers both the parent and the clip itself,
        // otherwise the delete silently fails on iOS 27.
        try? Hotd0g.grant(webClipsDir)
        try? Hotd0g.grant(dir)
        do {
            try fm.removeItem(atPath: dir)
            return
        } catch CocoaError.fileNoSuchFile {
            // A prior attempt may have removed this clip before saving the records.
            return
        } catch {
            // FileManager deletes through the app sandbox, which the WebClips
            // grant does not always cover, so it fails with a permission error.
            // Empty the clip through hotd0g (deepest first), then rmdir the
            // directory with a direct syscall: the consumed sandbox extension is
            // process-wide, so rmdir()/unlink() see the access FileManager lacks.
            if let subs = try? fm.subpathsOfDirectory(atPath: dir) {
                for sub in subs.sorted(by: >) {
                    let full = dir + "/" + sub
                    var st = stat()
                    if lstat(full, &st) == 0, (st.st_mode & S_IFMT) == S_IFDIR {
                        _ = rmdir(full)
                    } else {
                        try? Hotd0g.remove(full)
                    }
                }
            }
            try? Hotd0g.grant(webClipsDir)
            if rmdir(dir) == 0 || !fm.fileExists(atPath: dir) { return }
            // Last resort through FileManager.
            try? fm.removeItem(atPath: dir)
            if fm.fileExists(atPath: dir) {
                throw IconThemeError.io(L("Couldn't remove the WebClip. Reboot the device and try the restore again."))
            }
        }
    }

    // MARK: - Friendly App Name Lookup

    /// Bundle IDs of apps installed on this device: the home-screen scan plus the
    /// LaunchServices store (CSStore). Empty-tolerant — callers skip filtering
    /// rather than block every icon when nothing is found.
    static func installedBundleIDs() -> Set<String> {
        var ids = Set<String>()

        // Primary, always-available source: the real app bundle IDs already on
        // this device, read from IconState.plist (home screens, folders, dock)
        // through the same hotd0g access the icon tool uses. This does not need
        // any private entitlement.
        if let apps = try? shared.scanHomeScreenApps() {
            for app in apps where app.bundleID.contains(".") {
                ids.insert(app.bundleID)
            }
        }

        // Union with the LaunchServices store (CSStore): adds installed apps that
        // aren't currently on a home screen. Empty when the store can't be read.
        for bid in AppCatalog.nameByBundleID().keys where bid.contains(".") { ids.insert(bid) }
        return ids
    }

    static func friendlyName(for bundleID: String) -> String {
        let known: [String: String] = [
            "com.tencent.xin": "WeChat",
            "com.tencent.mqq": "QQ",
            "com.alipay.iphoneclient": "Alipay",
            "com.ss.iphone.ugc.Aweme": "Douyin",
            "com.zhiliaoapp.musically": "TikTok",
            "com.xingin.discover": "Xiaohongshu",
            "tv.danmaku.bilianime": "Bilibili",
            "com.taobao.taobao4iphone": "Taobao",
            "com.360buy.jdmobile": "JD",
            "com.sina.weibo": "Weibo",
            "com.netease.cloudmusic": "NetEase Music",
            "com.tencent.QQMusic": "QQ Music",
            "com.autonavi.amap": "Amap",
            "com.baidu.map": "Baidu Maps",
            "ph.telegra.Telegraph": "Telegram",
            "com.atebits.Tweetie2": "X",
            "com.burbn.instagram": "Instagram",
            "com.google.ios.youtube": "YouTube",
            "com.apple.Preferences": "Settings",
            "com.apple.mobilephone": "Phone",
            "com.apple.MobileSMS": "Messages",
            "com.apple.mobilesafari": "Safari",
            "com.apple.mobileslideshow": "Photos",
            "com.apple.camera": "Camera",
            "com.apple.Music": "Music",
            "com.apple.AppStore": "App Store",
            "com.apple.Passbook": "Wallet",
            "com.apple.mobilemail": "Mail",
            "com.apple.mobilenotes": "Notes",
            "com.apple.mobilecal": "Calendar",
            "com.apple.mobiletimer": "Clock",
            "com.apple.weather": "Weather",
            "com.apple.Maps": "Maps",
            "com.apple.DocumentsApp": "Files",
            "com.apple.shortcuts": "Shortcuts",
            "com.apple.calculator": "Calculator",
            "com.apple.Health": "Health",
            "com.apple.facetime": "FaceTime",
            "com.apple.MobileAddressBook": "Contacts",
            "com.google.Tachyon": "Google Meet",
        ]
        // 0) Corrections for apps whose system/bundle name is wrong or ugly.
        let overrides: [String: String] = [
            "com.apple.MobileStore": "iTunes Store",
        ]
        if let fixed = overrides[bundleID] { return fixed }
        // 1) LaunchServices display name (LSApplicationWorkspace), when available.
        if let ls = AppCatalog.name(for: bundleID), !ls.isEmpty { return ls }
        // 2) The real name read from the app's bundle Info.plist as a fallback.
        if let real = displayNameMap()[bundleID], !real.isEmpty { return real }
        // 3) Small curated list, for the few apps whose raw bundle name is ugly.
        if let name = known[bundleID] {
            if let dot = name.range(of: " · ") { return String(name[..<dot.lowerBound]) }
            return name
        }
        // 4) Last resort: prettify the final bundle-id component.
        let last = bundleID.split(separator: ".").last.map(String.init) ?? bundleID
        return last.isEmpty ? bundleID : last.prefix(1).uppercased() + last.dropFirst()
    }

    /// bundleID → real display name, read once from every app bundle's
    /// Info.plist and cached for the session. Scans the system app folder and
    /// the user-app containers, reading each `<App>.app/Info.plist` through the
    /// same hotd0g access the icon tool already uses.
    private static var displayNameCache: [String: String]?
    static func displayNameMap() -> [String: String] {
        if let cached = displayNameCache { return cached }
        let fm = FileManager.default
        var map: [String: String] = [:]

        func scanApp(_ appDir: String) {
            let infoPath = appDir + "/Info.plist"
            try? Hotd0g.grant(appDir)
            let data: Data?
            if let viaHotd0g = (try? Hotd0g.readOptional(infoPath)) ?? nil { data = viaHotd0g }
            else { data = try? Data(contentsOf: URL(fileURLWithPath: infoPath)) }
            guard let data,
                  let info = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any],
                  let bid = info["CFBundleIdentifier"] as? String, map[bid] == nil
            else { return }
            let name = (info["CFBundleDisplayName"] as? String) ?? (info["CFBundleName"] as? String)
            if let name, !name.isEmpty { map[bid] = name }
        }

        for root in ["/Applications", "/private/var/containers/Bundle/Application"] {
            try? Hotd0g.grant(root)
            guard let entries = try? fm.contentsOfDirectory(atPath: root) else { continue }
            for entry in entries {
                let base = root + "/" + entry
                if entry.hasSuffix(".app") { scanApp(base); continue }
                // User-app container (a UUID folder): find the .app inside it.
                try? Hotd0g.grant(base)
                if let inner = try? fm.contentsOfDirectory(atPath: base) {
                    for i in inner where i.hasSuffix(".app") { scanApp(base + "/" + i) }
                }
            }
        }
        displayNameCache = map
        return map
    }

    /// A URL that relaunches the real app if the WebClip ever falls back to its
    /// URL instead of its ApplicationBundleIdentifier (some system apps do).
    /// Known app schemes keep the icon opening the app, never a web page.
    /// Bundle IDs the user excluded from theming. Clock and Calendar are
    /// excluded by default because their icons animate (seconds hand, date).
    static let clockBundleID = "com.apple.mobiletimer"
    static let calendarBundleID = "com.apple.mobilecal"

    static func isThemeSkipEnabled(_ key: String) -> Bool {
        let d = UserDefaults.standard
        return d.object(forKey: key) == nil ? true : d.bool(forKey: key)
    }

    static var themeSkippedBundleIDs: Set<String> {
        var set = Set<String>()
        if isThemeSkipEnabled("Samae.skipClockTheme") { set.insert(clockBundleID) }
        if isThemeSkipEnabled("Samae.skipCalendarTheme") { set.insert(calendarBundleID) }
        return set
    }

}

@MainActor
final class IconThemeModel: ObservableObject {
    @Published var records: [ThemedIconRecord] = []
    @Published var homeApps: [HomeScreenApp] = []
    @Published var busy = false
    @Published var busyTitle = ""
    @Published var log: [String] = []
    @Published var alertMessage: String?
    @Published var offerRespring = false
    @Published var presets: [IconThemeStore.HomePreset] = []

    var hasLayoutBackup: Bool { IconThemeStore.shared.hasLayoutBackup }

    init() {
        records = IconThemeStore.shared.loadRecords()
    }

    func refreshApps() async {
        let apps: [HomeScreenApp] = await Task.detached(priority: .userInitiated) {
            (try? IconThemeStore.shared.scanHomeScreenApps()) ?? []
        }.value
        homeApps = apps
        records = IconThemeStore.shared.loadRecords()
        presets = IconThemeStore.shared.listPresets()
    }

    func refreshPresets() { presets = IconThemeStore.shared.listPresets() }

    func savePreset(name: String) async {
        guard !busy else { return }
        busy = true; busyTitle = L("Saving Home Screen…"); log = []; offerRespring = false
        let collector = LineCollector(tag: "preset")
        let result: Result<Void, Error> = await Task.detached(priority: .userInitiated) {
            do { try IconThemeStore.shared.savePreset(name: name, log: { collector.add($0) }); return .success(()) }
            catch { return .failure(error) }
        }.value
        presets = IconThemeStore.shared.listPresets()
        busy = false; log = collector.snapshot
        switch result {
        case .success: alertMessage = L("Home Screen saved.")
        case .failure(let e): alertMessage = L("Couldn\u{2019}t save: ") + e.localizedDescription
        }
    }

    func restorePreset(_ preset: IconThemeStore.HomePreset) async {
        guard !busy else { return }
        busy = true; busyTitle = L("Restoring Home Screen…"); log = []; offerRespring = false
        let collector = LineCollector(tag: "preset")
        let result: Result<Void, Error> = await Task.detached(priority: .userInitiated) {
            do { try IconThemeStore.shared.restorePreset(name: preset.name, log: { collector.add($0) }); return .success(()) }
            catch { return .failure(error) }
        }.value
        await refreshApps()
        busy = false; log = collector.snapshot
        switch result {
        case .success:
            offerRespring = true
            alertMessage = L("Home Screen restored. Refresh SpringBoard to see it.")
        case .failure(let e):
            alertMessage = L("Couldn\u{2019}t restore: ") + e.localizedDescription
        }
    }

    func deletePreset(_ preset: IconThemeStore.HomePreset) {
        IconThemeStore.shared.deletePreset(name: preset.name)
        presets = IconThemeStore.shared.listPresets()
    }

    func apply(bundleID: String, title: String, iconPNG: Data, hideOriginal: Bool) async {
        let icon = IconImport(id: bundleID, title: title, png: iconPNG)
        await applyBatch([icon], hideOriginal: hideOriginal)
    }

    /// Serialize writes to the same layouts. Stop on failure and keep earlier records restorable.
    func applyBatch(_ icons: [IconImport], hideOriginal: Bool) async {
        guard !busy, !icons.isEmpty else { return }
        busy = true
        log = []
        offerRespring = false
        let collector = LineCollector(tag: "icons")

        // Only theme apps that are actually installed, so a large theme does not
        // create WebClips for apps the user does not own. If the install list is
        // unavailable, fall open and apply everything.
        let installed = await Task.detached(priority: .userInitiated) {
            IconThemeStore.installedBundleIDs()
        }.value
        var targets: [IconImport]
        var skipped = 0
        if installed.isEmpty {
            targets = icons
        } else {
            targets = icons.filter { installed.contains($0.id) }
            skipped = icons.count - targets.count
            if skipped > 0 { collector.add("skipped \(skipped) icon(s) for apps not installed") }
        }
        // Apps the user chose to leave untouched (Clock/Calendar update their
        // icons live, so a themed WebClip would freeze them).
        let excluded = IconThemeStore.themeSkippedBundleIDs
        if !excluded.isEmpty {
            let before = targets.count
            targets = targets.filter { !excluded.contains($0.id) }
            let n = before - targets.count
            if n > 0 {
                skipped += n
                collector.add("skipped \(n) excluded app icon(s)")
            }
        }
        guard !targets.isEmpty else {
            busy = false
            log = collector.snapshot
            alertMessage = L("None of the theme's icons match apps installed on this device.")
            return
        }

        var completed = 0
        for icon in targets {
            busyTitle = L("Applying custom icon…") + " \(completed + 1)/\(targets.count)"
            do {
                let hideLabel = UserDefaults.standard.bool(forKey: IconThemeStore.hideLabelsDefaultsKey)
                _ = try await Task.detached(priority: .userInitiated) {
                    try IconThemeStore.shared.apply(
                        bundleID: icon.id, title: icon.title, iconPNG: icon.png,
                        hideOriginal: hideOriginal, hideLabel: hideLabel, log: { collector.add($0) }
                    )
                }.value
                completed += 1
            } catch {
                let message = L("Failed: ") + icon.id + " · " + error.localizedDescription
                collector.add(message)
                alertMessage = "\(completed)/\(targets.count) · " + message
                break
            }
        }
        await refreshApps()
        busy = false
        log = collector.snapshot
        if completed == targets.count {
            offerRespring = true
            let note = skipped > 0 ? String(format: L("Applied %d icon(s); skipped %d not installed. "), completed, skipped) : ""
            alertMessage = note + L("Custom icon applied. Refresh SpringBoard to see it on your Home Screen.")
        }
    }

    func restore(_ record: ThemedIconRecord) async {
        guard !busy else { return }
        busy = true
        busyTitle = L("Restoring…")
        log = []
        let collector = LineCollector(tag: "icons")
        let result: Result<Void, Error> = await Task.detached(priority: .userInitiated) {
            do {
                try IconThemeStore.shared.restore(record, log: { collector.add($0) })
                return .success(())
            } catch {
                collector.add("❌ \(error.localizedDescription)")
                return .failure(error)
            }
        }.value
        busy = false
        log = collector.snapshot
        records = IconThemeStore.shared.loadRecords()
        switch result {
        case .success:
            offerRespring = true
            alertMessage = L("Original app icon restored. Refresh SpringBoard to apply.")
        case .failure(let error):
            offerRespring = false
            alertMessage = L("Failed: ") + error.localizedDescription
        }
    }

    func forceRestoreIconState() async {
        guard !busy else { return }
        busy = true
        busyTitle = L("Restoring…")
        log = []
        let collector = LineCollector(tag: "icons")
        let result: Result<Void, Error> = await Task.detached(priority: .userInitiated) {
            do { try IconThemeStore.shared.forceRestoreIconState(log: { collector.add($0) }); return .success(()) }
            catch { collector.add("❌ \(error.localizedDescription)"); return .failure(error) }
        }.value
        busy = false
        log = collector.snapshot
        records = IconThemeStore.shared.loadRecords()
        switch result {
        case .success:
            offerRespring = true
            alertMessage = L("Icon layout restored from backup. Refresh SpringBoard or reboot to apply.")
        case .failure(let error):
            offerRespring = false
            alertMessage = L("Failed: ") + error.localizedDescription
        }
    }

    func restoreAll(originalLayout: Bool) async {
        guard !busy else { return }
        busy = true
        busyTitle = L("Restoring…")
        log = []
        let collector = LineCollector(tag: "icons")
        let result: Result<Void, Error> = await Task.detached(priority: .userInitiated) {
            do {
                let store = IconThemeStore.shared
                if originalLayout {
                    try store.restoreAll(log: { collector.add($0) })
                } else {
                    for record in try store.readRecords() {
                        try store.restore(record, log: { collector.add($0) })
                    }
                }
                return .success(())
            } catch {
                collector.add("❌ \(error.localizedDescription)")
                return .failure(error)
            }
        }.value
        busy = false
        log = collector.snapshot
        records = IconThemeStore.shared.loadRecords()
        switch result {
        case .success:
            offerRespring = true
            if originalLayout {
                alertMessage = L("All custom icons removed and original layout restored. Refresh SpringBoard to apply.")
            } else {
                alertMessage = L("Custom icons removed. Refresh SpringBoard to apply.")
            }
        case .failure(let error):
            offerRespring = false
            alertMessage = L("Failed: ") + error.localizedDescription
        }
    }
}
