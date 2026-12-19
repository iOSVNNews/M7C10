// SPDX-License-Identifier: GPL-3.0-only
//
//  LaunchImagesStore.swift
//  Replaces per-app launch snapshots (Library/SplashBoard/Snapshots/*) for any
//  installed app. Uses Samae's own container access: AppCatalog for the apps,
//  Hotd0g for sandbox-escaped reads and writes. No third-party bridge needed.
//

import Foundation
import UIKit
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

// MARK: - Model

struct LaunchImageApp: Identifiable, Hashable {
    let bundleID: String
    let name: String
    var id: String { bundleID }
}

struct LaunchImageSlot: Identifiable, Hashable {
    let path: String              // full absolute path to the snapshot file
    let fileName: String          // last path component for display
    let width: Int                // image size discovered by header
    let height: Int
    let bytes: Int64
    var id: String { path }
}

enum LaunchImagesError: LocalizedError {
    case noSnapshots
    case encodeFailed
    case tooLarge
    case accessDenied
    case notFound

    var errorDescription: String? {
        switch self {
        case .noSnapshots: return L("No launch images found. Open the app once, then come back here.")
        case .encodeFailed: return L("This image could not be used. Choose another image.")
        case .tooLarge: return L("The image is too large to replace this launch snapshot.")
        case .accessDenied: return L("The device container could not be reached.")
        case .notFound: return L("That launch snapshot no longer exists.")
        }
    }
}

// MARK: - Store

enum LaunchImagesStore {

    private static let appDataRoot = "/private/var/mobile/Containers/Data/Application"
    private static let snapshotsRelative = "Library/SplashBoard/Snapshots"
    private static let maxImageBytes = 24 * 1024 * 1024

    private static var backupRoot: URL {
        let base = try? FileManager.default.url(for: .applicationSupportDirectory,
                                                in: .userDomainMask, appropriateFor: nil, create: true)
        let folder = (base ?? URL(fileURLWithPath: NSTemporaryDirectory()))
            .appendingPathComponent("Samae/LaunchImages", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    // MARK: - App discovery

    /// Every installed user app, sorted by display name.
    static func applications() -> [LaunchImageApp] {
        AppCatalog.entries()
            .filter { !$0.bundleID.isEmpty && $0.bundleID.contains(".") && !$0.bundleID.hasPrefix("com.apple.") }
            .map { LaunchImageApp(bundleID: $0.bundleID, name: $0.name.isEmpty ? $0.bundleID : $0.name) }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    // MARK: - Snapshot discovery

    /// Scans the data-container folders for the given bundle ID and returns every
    /// snapshot file found under `Library/SplashBoard/Snapshots/*`.
    static func slots(for app: LaunchImageApp) throws -> [LaunchImageSlot] {
        if let container = AppCatalog.containerPath(for: app.bundleID) {
            try? Hotd0g.grant(container)
            let snapshots = container + "/" + snapshotsRelative
            try? Hotd0g.grant(snapshots)
            return enumerateSnapshots(in: snapshots)
        }
        try? Hotd0g.grant(appDataRoot)
        let fm = FileManager.default
        guard let uuids = try? fm.contentsOfDirectory(atPath: appDataRoot) else { return [] }
        for uuid in uuids {
            let container = appDataRoot + "/" + uuid
            try? Hotd0g.grant(container)
            if containerIdentity(container) == app.bundleID {
                let snapshots = container + "/" + snapshotsRelative
                try? Hotd0g.grant(snapshots)
                return enumerateSnapshots(in: snapshots)
            }
        }
        return []
    }

    private static func enumerateSnapshots(in root: String) -> [LaunchImageSlot] {
        let fm = FileManager.default
        var out: [LaunchImageSlot] = []
        guard fm.fileExists(atPath: root) else { return out }
        let enumerator = fm.enumerator(atPath: root)
        while let rel = enumerator?.nextObject() as? String {
            let ext = (rel as NSString).pathExtension.lowercased()
            guard ["ktx", "jpg", "jpeg", "png", "heic"].contains(ext) else { continue }
            let full = root + "/" + rel
            var st = stat()
            guard lstat(full, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG else { continue }
            let (w, h) = imageDimensions(atPath: full) ?? (0, 0)
            out.append(LaunchImageSlot(path: full,
                                       fileName: (rel as NSString).lastPathComponent,
                                       width: w, height: h,
                                       bytes: Int64(st.st_size)))
        }
        return out.sorted { $0.path < $1.path }
    }

    private static func imageDimensions(atPath path: String) -> (Int, Int)? {
        guard let data = try? Hotd0g.readOptional(path), let bytes = data else { return nil }
        guard let src = CGImageSourceCreateWithData(bytes as CFData, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
              let w = props[kCGImagePropertyPixelWidth] as? Int,
              let h = props[kCGImagePropertyPixelHeight] as? Int else { return nil }
        return (w, h)
    }

    /// Reads the raw bytes of a snapshot slot for preview.
    static func previewImage(for slot: LaunchImageSlot) -> UIImage? {
        guard let data = try? Hotd0g.readOptional(slot.path), let bytes = data else { return nil }
        return UIImage(data: bytes)
    }

    // MARK: - Apply / Restore

    /// Replaces `slot` with `photo`, resized and re-encoded to the same pixel
    /// size and extension that the original file used. Keeps a one-time backup
    /// of the original under Samae's app support.
    static func apply(_ photo: UIImage, to slot: LaunchImageSlot, in app: LaunchImageApp) throws {
        guard slot.width > 0, slot.height > 0 else { throw LaunchImagesError.notFound }
        guard let encoded = encode(photo, width: slot.width, height: slot.height,
                                   extension: (slot.fileName as NSString).pathExtension.lowercased()) else {
            throw LaunchImagesError.encodeFailed
        }
        guard encoded.count <= maxImageBytes else { throw LaunchImagesError.tooLarge }
        try backupIfNeeded(slot: slot, bundleID: app.bundleID)
        try Hotd0g.write(slot.path, encoded)
    }

    /// Writes the backup bytes back to the slot, when a backup exists.
    static func restore(_ slot: LaunchImageSlot, in app: LaunchImageApp) throws {
        let url = backupURL(for: slot, bundleID: app.bundleID)
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        let data = try Data(contentsOf: url)
        try Hotd0g.write(slot.path, data)
    }

    /// True when a backup exists for this slot.
    static func hasBackup(for slot: LaunchImageSlot, in app: LaunchImageApp) -> Bool {
        FileManager.default.fileExists(atPath: backupURL(for: slot, bundleID: app.bundleID).path)
    }

    /// Removes the saved backup. Call after a successful restore if you want to
    /// stop offering restore for this slot.
    static func clearBackup(for slot: LaunchImageSlot, in app: LaunchImageApp) {
        try? FileManager.default.removeItem(at: backupURL(for: slot, bundleID: app.bundleID))
    }

    // MARK: - Backups

    private static func backupURL(for slot: LaunchImageSlot, bundleID: String) -> URL {
        let folder = backupRoot.appendingPathComponent(bundleID, isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let key = pathHash(slot.path) + "_" + slot.fileName
        return folder.appendingPathComponent(key)
    }

    private static func backupIfNeeded(slot: LaunchImageSlot, bundleID: String) throws {
        let url = backupURL(for: slot, bundleID: bundleID)
        if FileManager.default.fileExists(atPath: url.path) { return }
        guard let original = try Hotd0g.readOptional(slot.path) else { return }
        try original.write(to: url, options: .atomic)
    }

    private static func pathHash(_ s: String) -> String {
        var hash: UInt64 = 1469598103934665603
        for b in s.utf8 { hash = (hash ^ UInt64(b)) &* 1099511628211 }
        return String(hash, radix: 16)
    }

    // MARK: - Container metadata

    /// Reads the bundle ID a data container registers for itself. Same pattern
    /// Samae's CleanerStore uses (MCMMetadataIdentifier).
    private static func containerIdentity(_ path: String) -> String? {
        let meta = path + "/.com.apple.mobile_container_manager.metadata.plist"
        if let data = ((try? Hotd0g.readOptional(meta)) ?? nil),
           let d = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any],
           let bid = d["MCMMetadataIdentifier"] as? String, bid.contains(".") {
            return bid
        }
        return nil
    }

    // MARK: - Encoding

    private static func encode(_ image: UIImage, width: Int, height: Int, extension ext: String) -> Data? {
        let size = CGSize(width: width, height: height)
        let fmt = UIGraphicsImageRendererFormat.default()
        fmt.scale = 1
        fmt.opaque = false
        let renderer = UIGraphicsImageRenderer(size: size, format: fmt)
        let cg = renderer.image { ctx in
            // Aspect-fill
            guard let src = image.cgImage else { return }
            let srcW = CGFloat(src.width), srcH = CGFloat(src.height)
            let srcAspect = srcW / srcH
            let dstAspect = size.width / size.height
            var rect = CGRect(origin: .zero, size: size)
            if srcAspect > dstAspect {
                let w = size.height * srcAspect
                rect = CGRect(x: (size.width - w) / 2, y: 0, width: w, height: size.height)
            } else {
                let h = size.width / srcAspect
                rect = CGRect(x: 0, y: (size.height - h) / 2, width: size.width, height: h)
            }
            UIImage(cgImage: src).draw(in: rect)
        }

        switch ext {
        case "jpg", "jpeg":
            return cg.jpegData(compressionQuality: 0.92)
        case "heic":
            if let d = heicData(from: cg) { return d }
            // Fall back to JPEG if HEIC encoding is unavailable.
            return cg.jpegData(compressionQuality: 0.92)
        case "ktx":
            // iOS can read a PNG written in place of a .ktx snapshot; it treats
            // the file as a cached texture and re-rasterizes it. Prefer PNG.
            return cg.pngData()
        default:
            return cg.pngData()
        }
    }

    private static func heicData(from image: UIImage) -> Data? {
        guard let cg = image.cgImage else { return nil }
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, UTType.heic.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, cg, [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return data as Data
    }
}
