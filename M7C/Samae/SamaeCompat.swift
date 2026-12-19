// SPDX-License-Identifier: GPL-3.0-only
//
//  SamaeCompat.swift
//  M7C10 compatibility layer for ported Samae and CarCanvas modules.
//

import SwiftUI
import UIKit
import CryptoKit
import Darwin

// MARK: - Localization (bridges to M7C3105.strings for en / vi / zh-Hans)

@inline(__always)
func L(_ key: String) -> String {
    m7c_localized(key)
}

@inline(__always)
func LF(_ key: String, _ args: CVarArg...) -> String {
    String(format: m7c_localized(key), arguments: args)
}

// MARK: - Brand & Logging

enum Brand {
    static let name = "M7C10"
    static var version: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.1.0"
    }
    static var build: String {
        Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
    }
}

final class SamaeLog {
    static let shared = SamaeLog()
    private init() {}

    func append(_ line: String) {
        m7c_log(line)
    }
}

final class LineCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var lines: [String] = []
    private let tag: String

    init(tag: String = "samae") { self.tag = tag }

    func add(_ line: String) {
        lock.lock(); lines.append(line); lock.unlock()
        SamaeLog.shared.append("[\(tag)] \(line)")
    }

    var snapshot: [String] {
        lock.lock(); defer { lock.unlock() }
        return lines
    }
}

// MARK: - Theme & Visual Helpers

enum AppThemeStore {
    static let key = "M7C.Samae.ThemeID"
}

private struct ThemedCard: ViewModifier {
    func body(content: Content) -> some View {
        content
    }
}

extension View {
    func themedCard() -> some View {
        modifier(ThemedCard())
    }

    func themedScreenBackground(_ themeID: String) -> some View {
        self
    }

    @ViewBuilder
    func samaeGlassSurface(cornerRadius: CGFloat, tint: Color = .clear) -> some View {
        if #available(iOS 26.0, *) {
            self.background(tint, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                .glassEffect(.regular, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        } else {
            self.background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        }
    }
}

struct BusyOverlay: View {
    let title: String
    let log: [String]

    var body: some View {
        ZStack {
            Color.black.opacity(0.35).ignoresSafeArea()
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    ProgressView()
                    Text(title).font(.subheadline.weight(.medium))
                }
                if !log.isEmpty {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 3) {
                            ForEach(Array(log.enumerated()), id: \.offset) { _, line in
                                Text(line).font(.caption2.monospaced()).foregroundStyle(.secondary)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(maxHeight: 150)
                }
            }
            .padding(18)
            .frame(maxWidth: 300, alignment: .leading)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .padding(.horizontal, 16)
        }
    }
}

// MARK: - AppModel & Respring

@MainActor
final class AppModel: ObservableObject {
    @Published var isRespringing = false

    func respring() {
        guard !isRespringing else { return }
        SamaeLog.shared.append("[springboard] respring requested")
        isRespringing = true
    }
}

struct NeoSpringOverlay: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            VStack(spacing: 14) {
                ProgressView()
                    .tint(.white)
                    .scaleEffect(1.3)
                Text(L("Refreshing SpringBoard…"))
                    .foregroundStyle(.white)
                    .font(.headline)
                Button(L("Cancel"), role: .cancel) {
                    dismiss()
                }
                .foregroundStyle(.white.opacity(0.7))
                .padding(.top, 12)
            }
        }
        .onAppear {
            RespringHelper.respringBestAvailable()
        }
    }
}

// MARK: - Hotd0g Bridge (backed by M7CAccess / WQAccess)

enum Hotd0gError: LocalizedError {
    case xpc(String)
    case access(String)
    case io(String)

    var errorDescription: String? {
        switch self {
        case .xpc(let s): return L("Could not reach the helper service: ") + s
        case .access(let s): return L("Could not obtain access: ") + s
        case .io(let s): return L("Read/write failed: ") + s
        }
    }
}

enum Hotd0g {
    private static let lock = NSRecursiveLock()

    static var isUnsandboxed: Bool { false }
    static var hasBroadToken: Bool { true }
    static var carrierHasFpid: Bool { true }
    static var hasCarrier: Bool { true }

    /// Samae diagnostics: M7C10 reaches files through its own access backend.
    static func signingSummary() -> String { "M7C10 · " + m7c_access_backend_name() }

    /// Samae asks for a carrier connection; M7C10's backend needs none.
    @discardableResult static func connect() -> Bool { true }

    /// Samae probes for a carrier app first; nothing to discover in M7C10.
    static func autoDiscoverCarrier() {}

    static func grant(_ path: String) throws {
        try lock.withLock {
            let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, trimmed.hasPrefix("/") else {
                throw Hotd0gError.access("Invalid path: \(path)")
            }
            if !m7c_grant(trimmed) {
                throw Hotd0gError.access("Sandbox extension failed for \(trimmed)")
            }
        }
    }

    static func readOptional(_ path: String) throws -> Data? {
        try lock.withLock {
            let parent = (path as NSString).deletingLastPathComponent
            if !parent.isEmpty && parent.hasPrefix("/") {
                _ = m7c_grant(parent)
            }
            _ = m7c_grant(path)

            var st = stat()
            guard lstat(path, &st) == 0 else {
                let code = errno
                if code == ENOENT { return nil }
                throw Hotd0gError.io("lstat \(path): \(String(cString: strerror(code))) (errno \(code))")
            }
            guard (st.st_mode & S_IFMT) == S_IFREG else {
                throw Hotd0gError.io("Not a regular file: \(path)")
            }
            let fd = open(path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
            if fd < 0 {
                let code = errno
                if code == ENOENT { return nil }
                throw Hotd0gError.io("open \(path): \(String(cString: strerror(code))) (errno \(code))")
            }
            defer { close(fd) }

            let chunk = 65536
            var out = Data()
            var buf = [UInt8](repeating: 0, count: chunk)
            while true {
                let n = read(fd, &buf, chunk)
                if n > 0 {
                    out.append(buf, count: n)
                } else if n == 0 {
                    break
                } else {
                    let code = errno
                    if code == EINTR { continue }
                    throw Hotd0gError.io("read \(path): \(String(cString: strerror(code))) (errno \(code))")
                }
            }
            return out
        }
    }

    static func write(_ path: String, _ data: Data) throws {
        try writeImpl(path, data, create: false)
    }

    static func writeCreating(_ path: String, _ data: Data) throws {
        try writeImpl(path, data, create: true)
    }

    private static func writeImpl(_ path: String, _ data: Data, create: Bool) throws {
        try lock.withLock {
            let parent = (path as NSString).deletingLastPathComponent
            if !parent.isEmpty && parent.hasPrefix("/") {
                _ = m7c_grant(parent)
            }
            if !create {
                _ = m7c_grant(path)
            }
            let flags = create ? (O_WRONLY | O_CREAT | O_TRUNC | O_NOFOLLOW | O_CLOEXEC)
                               : (O_WRONLY | O_TRUNC | O_NOFOLLOW | O_CLOEXEC)
            let fd = open(path, flags, mode_t(0o644))
            if fd < 0 {
                let code = errno
                throw Hotd0gError.io("open(\(create ? "create" : "write")) \(path): \(String(cString: strerror(code))) (errno \(code))")
            }
            defer { close(fd) }

            try data.withUnsafeBytes { raw in
                guard let base = raw.baseAddress else { return }
                var written = 0
                while written < data.count {
                    let n = Darwin.write(fd, base.advanced(by: written), data.count - written)
                    if n > 0 {
                        written += n
                    } else if n < 0 {
                        let code = errno
                        if code == EINTR { continue }
                        throw Hotd0gError.io("write \(path): \(String(cString: strerror(code))) (errno \(code))")
                    } else {
                        throw Hotd0gError.io("short write to \(path)")
                    }
                }
            }
        }
    }

    static func remove(_ path: String) throws {
        try lock.withLock {
            let parent = (path as NSString).deletingLastPathComponent
            if !parent.isEmpty && parent.hasPrefix("/") {
                _ = m7c_grant(parent)
            }
            _ = m7c_grant(path)
            var st = stat()
            guard lstat(path, &st) == 0 else {
                let code = errno
                if code == ENOENT { return }
                throw Hotd0gError.io("remove lstat \(path): \(String(cString: strerror(code)))")
            }
            if (st.st_mode & S_IFMT) == S_IFDIR {
                if rmdir(path) != 0 {
                    try FileManager.default.removeItem(atPath: path)
                }
            } else if unlink(path) != 0 {
                let code = errno
                if code != ENOENT {
                    throw Hotd0gError.io("unlink \(path): \(String(cString: strerror(code)))")
                }
            }
        }
    }
}

// MARK: - AppCatalog Bridge (backed by WQLaunchServices)

enum AppCatalog {
    struct Entry {
        let bundleID: String
        let name: String
        let containerPath: String
        let bundlePath: String?
        var containerUUID: String? {
            guard let bundlePath, !bundlePath.isEmpty else { return nil }
            let parent = (bundlePath as NSString).deletingLastPathComponent
            let uuid = (parent as NSString).lastPathComponent
            return UUID(uuidString: uuid) != nil ? uuid : nil
        }
    }

    static func entries() -> [Entry] {
        let raw = m7c_installed_apps()
        return raw.compactMap { item in
            guard let bid = item["bundleID"], !bid.isEmpty else { return nil }
            let name = item["name"] ?? bid
            let container = item["containerPath"] ?? ""
            let bundle = item["bundlePath"]
            return Entry(
                bundleID: bid,
                name: name,
                containerPath: container,
                bundlePath: (bundle?.isEmpty == false) ? bundle : nil
            )
        }
    }

    static func nameByBundleID() -> [String: String] {
        var map: [String: String] = [:]
        for entry in entries() where !entry.name.isEmpty {
            map[entry.bundleID] = entry.name
        }
        return map
    }

    static func containerPath(for bundleID: String) -> String? {
        m7c_app_data_container(bundleID)
    }

    /// Display name of an installed app, or nil when it is not installed.
    static func name(for bundleID: String) -> String? {
        entries().first { $0.bundleID == bundleID }.map { $0.name }
    }
}

// MARK: - MobileGestalt & MCM Compat (for OTAStore / OTATool)

// MGCompat lives in MobileGestalt.swift (build-gated for 27.3 beta 1).

enum MCMExploit {
    static let defaultTarget = "/private/var/containers/Shared/SystemGroup/systemgroup.com.apple.mobilegestaltcache/Library/Caches"
    static let defaultRead = "com.apple.MobileGestalt.plist"

    @discardableResult
    static func acquireAutoToken() -> Bool {
        m7c_grant(defaultTarget)
    }
}

// MARK: - Video PosterBoard Installer (for VideoWallpaperStore)

enum PosterStore {
    static let collectionsExt = "com.apple.PosterCollections"
    private static let fm = FileManager.default

    static func installLocalDescriptor(at src: URL, ext: String, label: String,
                                       log: (String) -> Void) throws -> String {
        guard let containerPath = m7c_app_data_container("com.apple.PosterBoard"),
              m7c_grant(containerPath) else {
            throw Hotd0gError.access("PosterBoard container unavailable")
        }
        let container = URL(fileURLWithPath: containerPath, isDirectory: true)
        let descriptorsDir = container
            .appendingPathComponent("Library", isDirectory: true)
            .appendingPathComponent("Application Support", isDirectory: true)
            .appendingPathComponent("PRBPosterExtensionDataStore", isDirectory: true)
            .appendingPathComponent("62", isDirectory: true)
            .appendingPathComponent("Extensions", isDirectory: true)
            .appendingPathComponent(ext, isDirectory: true)
            .appendingPathComponent("descriptors", isDirectory: true)

        let name = stableName(for: src)
        let dest = descriptorsDir.appendingPathComponent(name, isDirectory: true)
        _ = m7c_grant(descriptorsDir.path)
        try? Hotd0g.remove(dest.path)
        try copyTree(from: src, to: dest)
        log("installed video wallpaper descriptor \(name) (\(label))")
        return name
    }

    private static func stableName(for folder: URL) -> String {
        var hasher = SHA256()
        let base = folder.path
        var files: [(rel: String, url: URL)] = []
        if let en = fm.enumerator(at: folder, includingPropertiesForKeys: [.isRegularFileKey],
                                  options: [.skipsHiddenFiles, .skipsPackageDescendants]) {
            for case let f as URL in en where (try? f.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true {
                let rel = f.path.hasPrefix(base) ? String(f.path.dropFirst(base.count)) : f.lastPathComponent
                files.append((rel, f))
            }
        }
        for entry in files.sorted(by: { $0.rel < $1.rel }) {
            hasher.update(data: Data(entry.rel.utf8))
            if let data = try? Data(contentsOf: entry.url) { hasher.update(data: data) }
        }
        let h = hasher.finalize().prefix(16).map { String(format: "%02X", $0) }.joined()
        func seg(_ a: Int, _ b: Int) -> Substring {
            h[h.index(h.startIndex, offsetBy: a)..<h.index(h.startIndex, offsetBy: b)]
        }
        return "\(seg(0, 8))-\(seg(8, 12))-\(seg(12, 16))-\(seg(16, 20))-\(seg(20, 32))"
    }

    private static func copyTree(from src: URL, to dest: URL) throws {
        try ensureDirectory(dest)
        let items = try fm.contentsOfDirectory(at: src, includingPropertiesForKeys: [.isDirectoryKey], options: [])
        for item in items where item.lastPathComponent != ".DS_Store" && item.lastPathComponent != "__MACOSX" {
            let target = dest.appendingPathComponent(item.lastPathComponent)
            var isDir: ObjCBool = false
            if fm.fileExists(atPath: item.path, isDirectory: &isDir), isDir.boolValue {
                try copyTree(from: item, to: target)
            } else {
                let data = try Data(contentsOf: item)
                try Hotd0g.writeCreating(target.path, data)
            }
        }
    }

    private static func ensureDirectory(_ url: URL) throws {
        if fm.fileExists(atPath: url.path) { return }
        _ = m7c_grant(url.deletingLastPathComponent().path)
        try fm.createDirectory(at: url, withIntermediateDirectories: true)
    }
}


// MARK: - Skins (icon image helpers for the Icon Theme tools)

enum Skins {
    /// PNG of `image` drawn to fill `size` (aspect fill, centred), at scale 1.
    static func png(from image: UIImage, size: CGSize) -> Data? {
        guard image.size.width > 0, image.size.height > 0, size.width > 0, size.height > 0 else { return nil }
        let base = max(size.width / image.size.width, size.height / image.size.height)
        let w = image.size.width * base, h = image.size.height * base
        let rect = CGRect(x: (size.width - w) / 2, y: (size.height - h) / 2, width: w, height: h)
        return render(size: size) { image.draw(in: rect) }
    }

    /// Bakes orientation and caps the longest side at `maxDimension` points.
    static func normalize(_ image: UIImage, maxDimension: CGFloat) -> UIImage {
        let longest = max(image.size.width, image.size.height)
        let scale = longest > maxDimension && longest > 0 ? maxDimension / longest : 1
        let size = CGSize(width: (image.size.width * scale).rounded(), height: (image.size.height * scale).rounded())
        guard size.width > 0, size.height > 0 else { return image }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
    }

    /// PNG of what the crop viewport shows: the image aspect-fills the
    /// viewport, times `zoom`, moved by `offset` (viewport points).
    static func cropAndRender(_ image: UIImage, zoom: CGFloat, offset: CGSize,
                              viewportSize: CGSize, outputSize: CGSize) -> Data? {
        guard image.size.width > 0, image.size.height > 0,
              viewportSize.width > 0, viewportSize.height > 0 else { return nil }
        let base = max(viewportSize.width / image.size.width, viewportSize.height / image.size.height)
        let w = image.size.width * base * zoom, h = image.size.height * base * zoom
        let sx = outputSize.width / viewportSize.width, sy = outputSize.height / viewportSize.height
        let rect = CGRect(x: ((viewportSize.width - w) / 2 + offset.width) * sx,
                          y: ((viewportSize.height - h) / 2 + offset.height) * sy,
                          width: w * sx, height: h * sy)
        return render(size: outputSize) { image.draw(in: rect) }
    }

    private static func render(size: CGSize, _ draw: () -> Void) -> Data? {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        return UIGraphicsImageRenderer(size: size, format: format).pngData { _ in draw() }
    }
}
