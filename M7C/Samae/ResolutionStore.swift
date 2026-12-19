// SPDX-License-Identifier: GPL-3.0-only
//
//  ResolutionStore.swift
//  Changes the render resolution by writing canvas_width / canvas_height to
//  com.apple.iokit.IOMobileGraphicsFamily.plist. Ported from ResSet, but every
//  read/write goes through Hotd0g and the original plist is backed up first.
//

import Foundation
import UIKit

enum ResolutionError: LocalizedError {
    case outOfBounds
    case verifyFailed
    case io(String)

    var errorDescription: String? {
        switch self {
        case .outOfBounds:
            return L("Resolution is out of the safe range (320×480 to 4096×4096).")
        case .verifyFailed:
            return L("The resolution override could not be verified after writing.")
        case .io(let s):
            return L("Read/write failed: ") + s
        }
    }
}

/// A known device render resolution, loaded from Displays.json.
struct DisplayPreset: Codable, Identifiable, Hashable {
    struct Model: Codable, Hashable { let name: String; let ids: [String] }
    let width: Int
    let height: Int
    var models: [Model] = []

    var id: String { "\(width) × \(height)" }
    var ratio: Double { width == 0 ? 0 : Double(height) / Double(width) }
    var names: String { models.map(\.name).joined(separator: ", ") }

    static let catalog: [DisplayPreset] = {
        guard let url = Bundle.main.url(forResource: "Displays", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let rows = try? JSONDecoder().decode([DisplayPreset].self, from: data) else { return [] }
        return rows.sorted { $0.width < $1.width }
    }()
}

enum ResolutionStore {
    static let plistPath = "/private/var/mobile/Library/Preferences/com.apple.iokit.IOMobileGraphicsFamily.plist"
    private static let dir = "/private/var/mobile/Library/Preferences"
    /// Granting the Library root (not just Preferences) lets a plain write
    /// create the file when it does not exist — the same path PlistStore uses.
    private static let libraryRoot = "/private/var/mobile/Library"
    private static var plistURL: URL { URL(fileURLWithPath: plistPath) }

    private static let fm = FileManager.default

    private static var backupDir: URL {
        fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Samae/ResolutionBackup", isDirectory: true)
    }
    private static var backupFile: URL { backupDir.appendingPathComponent("IOMobileGraphicsFamily.plist") }
    /// Marks that the plist did not exist before the first change, so Restore
    /// deletes the file instead of writing an empty one back.
    private static var absentMarker: URL { backupDir.appendingPathComponent(".was-absent") }

    static var hasBackup: Bool {
        fm.fileExists(atPath: backupFile.path) || fm.fileExists(atPath: absentMarker.path)
    }

    /// The device's native resolution in pixels.
    @MainActor
    static var nativePreset: DisplayPreset {
        let b = (UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first?.screen.nativeBounds) ?? .zero
        let w = Int(min(b.width, b.height)), h = Int(max(b.width, b.height))
        if let known = DisplayPreset.catalog.first(where: { $0.width == w && $0.height == h }) { return known }
        return DisplayPreset(width: w, height: h, models: [])
    }

    // MARK: - Read

    private static func readDict() throws -> [String: Any] {
        try? Hotd0g.grant(libraryRoot)
        guard fm.fileExists(atPath: plistPath), let data = try? Data(contentsOf: plistURL), !data.isEmpty else { return [:] }
        guard let dict = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any]
        else { return [:] }
        return dict
    }

    static func currentOverride() -> (width: Int, height: Int)? {
        guard let dict = try? readDict(),
              let w = dict["canvas_width"] as? Int, let h = dict["canvas_height"] as? Int else { return nil }
        return (w, h)
    }

    // MARK: - Write

    static func setResolution(width: Int, height: Int, log: (String) -> Void = { _ in }) throws {
        guard width >= 320, height >= 480, width <= 4096, height <= 4096 else { throw ResolutionError.outOfBounds }
        try Hotd0g.grant(libraryRoot)
        try backupIfNeeded(log: log)

        var dict = (try? readDict()) ?? [:]
        let existed = fm.fileExists(atPath: plistPath)
        dict["canvas_width"] = width
        dict["canvas_height"] = height
        guard let data = try? PropertyListSerialization.data(fromPropertyList: dict, format: .binary, options: 0) else {
            throw ResolutionError.io("encode plist")
        }
        // A plain write creates the file when it is absent (the Library grant
        // covers the whole subtree), so Change Resolution works on a fresh device.
        do { try data.write(to: plistURL) }
        catch { throw ResolutionError.io(error.localizedDescription) }
        log(existed ? "updated resolution plist → \(width)×\(height)"
                    : "created resolution plist → \(width)×\(height)")

        guard let check = try? Data(contentsOf: plistURL), check == data else {
            throw ResolutionError.verifyFailed
        }
    }

    private static func backupIfNeeded(log: (String) -> Void) throws {
        guard !hasBackup else { return }
        try fm.createDirectory(at: backupDir, withIntermediateDirectories: true)
        if fm.fileExists(atPath: plistPath), let data = try? Data(contentsOf: plistURL), !data.isEmpty {
            try data.write(to: backupFile, options: .atomic)
            log("backed up original resolution plist")
        } else {
            try Data().write(to: absentMarker, options: .atomic)
            log("marked resolution plist as originally absent")
        }
    }

    /// Restores the original plist (or deletes the file if it did not exist before).
    static func restore(log: (String) -> Void = { _ in }) throws {
        try Hotd0g.grant(libraryRoot)
        if let data = try? Data(contentsOf: backupFile) {
            try data.write(to: plistURL)
            log("restored original resolution plist")
        } else if fm.fileExists(atPath: absentMarker.path) {
            if (try? fm.removeItem(at: plistURL)) == nil { try? Hotd0g.remove(plistPath) }
            log("removed resolution plist (was originally absent)")
        } else {
            throw ResolutionError.io(L("No resolution backup is available."))
        }
    }

    /// Deletes the resolution plist entirely so iOS falls back to the device's
    /// native resolution. Unlike `restore`, this ignores backups — the explicit
    /// "reset" action. Backups are cleared too.
    static func resetResolution(log: (String) -> Void = { _ in }) throws {
        try Hotd0g.grant(libraryRoot)
        if fm.fileExists(atPath: plistPath) {
            if (try? fm.removeItem(atPath: plistPath)) == nil { try Hotd0g.remove(plistPath) }
        }
        log("deleted resolution plist")
        if fm.fileExists(atPath: plistPath) {
            throw ResolutionError.io(L("could not delete the resolution plist"))
        }
        try? fm.removeItem(at: backupFile)
        try? fm.removeItem(at: absentMarker)
    }
}
