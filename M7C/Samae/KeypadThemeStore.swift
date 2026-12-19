// SPDX-License-Identifier: GPL-3.0-only
// Changes only existing TelephonyUI digit artwork. This does not change a passcode,
// authentication or system key sizing.
import Foundation
import ImageIO
import UniformTypeIdentifiers
import CryptoKit
import Darwin

struct KeypadThemeNode {
    enum Kind: Equatable { case directory, regularFile, symbolicLink, other }
    struct Identity: Equatable {
        let device: dev_t
        let inode: ino_t
        let type: mode_t

        init(_ metadata: stat) {
            device = metadata.st_dev
            inode = metadata.st_ino
            type = metadata.st_mode & mode_t(S_IFMT)
        }
    }
    let kind: Kind
    let size: Int
    let detail: String?
    let identity: Identity?

    init(kind: Kind, size: Int, detail: String? = nil, identity: Identity? = nil) {
        self.kind = kind
        self.size = size
        self.detail = detail
        self.identity = identity
    }

    var diagnosticDescription: String { detail ?? String(describing: kind) }
}

/// The store validates every path independently of this adapter. Tests use an
/// in-memory adapter; the iOS adapter never creates a system file.
protocol KeypadThemeIO {
    func prepareAccess() throws
    func node(at path: String) throws -> KeypadThemeNode?
    func children(of directory: String, limit: Int) throws -> [String]
    func read(_ path: String, limit: Int) throws -> Data
    func writeExisting(_ path: String, data: Data) throws
}

enum KeypadThemeError: LocalizedError {
    case unavailable(String), invalidImages, limits, changed(String)
    case noBackup, backup(String), verify(String)
    case transaction(path: String, cause: String, rollbackFailures: [String])

    var errorDescription: String? {
        switch self {
        case .unavailable(let detail):
            return "Native keypad artwork is unavailable." + "\n" + detail
        case .invalidImages:
            return "Choose a complete set of ten valid PNG key images."
        case .limits:
            return "Keypad image or file-count limits were exceeded."
        case .changed(let path):
            return "The keypad files changed. Check again before applying." + "\n" + path
        case .noBackup:
            return "No saved keypad artwork backup is available."
        case .backup(let detail):
            return "Could not save or validate the saved keypad artwork backup." + "\n" + detail
        case .verify(let path):
            return "Could not verify the written keypad artwork." + "\n" + path
        case .transaction(let path, let cause, let failures):
            let recovery = failures.isEmpty
                ? "Previous data was verified for all files attempted."
                : "Rollback failed for these files. Use Restore original passcode theme." + "\n" + failures.joined(separator: "\n")
            return "Keypad operation failed." + "\n" + path + "\n" + cause + "\n" + recovery
        }
    }
}

final class KeypadThemeStore {
    struct Snapshot {
        let directories: [String]
        let targetCount: Int
        let setCount: Int
        let hasBackup: Bool
        let issues: [String]
        var canApply: Bool { targetCount > 0 && setCount > 0 && issues.isEmpty }
    }

    struct Report {
        /// Number of target files whose final bytes were verified, including files
        /// that already contained the requested artwork.
        let fileCount: Int
        let directories: [String]
        let skippedPaths: [String]

        init(fileCount: Int, directories: [String], skippedPaths: [String] = []) {
            self.fileCount = fileCount
            self.directories = directories
            self.skippedPaths = skippedPaths
        }
    }

    static let cacheDirectories = [8, 9, 10].map {
        "/private/var/mobile/Library/Caches/TelephonyUI-\($0)"
    }
    fileprivate static let maxFileBytes = 2 * 1_048_576
    private static let maxTotalBytes = 32 * 1_048_576
    private static let maxManifestBytes = 48 * 1_048_576
    private static let maxTargets = 240
    private static let maxEntriesPerDirectory = 512
    private static let pngSignature = Data([137, 80, 78, 71, 13, 10, 26, 10])
    // Match only known localized digit cache names and the known light/dark,
    // regular/bold variants. Do not guess names for unrecognized cache formats.
    private static let namePattern = try! NSRegularExpression(
        pattern: "^([A-Za-z]{2,8}(?:[-_][A-Za-z]{2,8})*)-([0-9])-[^/\\\\]*--(white|black)(-bold)?\\.png$"
    )

    #if os(iOS)
    static let shared = KeypadThemeStore(
        io: KeypadThemeLiveIO(),
        backupDirectory: FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("KeypadArtworkOriginals", isDirectory: true)
    )
    #endif

    private let io: KeypadThemeIO
    private let backupDirectory: URL
    private let operationLock = NSLock()
    private var backupURL: URL { backupDirectory.appendingPathComponent("Originals.plist") }
    var hasBackup: Bool { FileManager.default.fileExists(atPath: backupURL.path) }

    init(io: KeypadThemeIO, backupDirectory: URL) {
        self.io = io
        self.backupDirectory = backupDirectory
    }

    func inspect() throws -> Snapshot {
        operationLock.lock(); defer { operationLock.unlock() }
        let scan = try discover()
        return Snapshot(directories: scan.directories, targetCount: scan.targets.count,
                        setCount: scan.setCount, hasBackup: hasBackup, issues: scan.issues)
    }

    @discardableResult
    func apply(digits: [Data], log: (String) -> Void = { _ in }) throws -> Report {
        operationLock.lock(); defer { operationLock.unlock() }
        guard digits.count == 10, digits.reduce(0, { $0 + $1.count }) <= 16 * 1_048_576
        else { throw KeypadThemeError.invalidImages }
        let images = try digits.map { try Self.png($0, limit: Self.maxFileBytes) }
        let scan = try discover()
        guard !scan.targets.isEmpty, scan.issues.isEmpty else {
            throw KeypadThemeError.unavailable(scan.issues.joined(separator: "\n"))
        }
        var total = 0
        let changes = try scan.targets.map { target -> Change in
            let image = images[target.digit]
            let output = try Self.render(image, width: target.width, height: target.height)
            total += output.count
            guard total <= Self.maxTotalBytes else { throw KeypadThemeError.limits }
            return Change(path: target.path, before: target.bytes, after: output)
        }
        // No system write occurs until the complete original set is persisted,
        // synchronized, read back and validated. Never replace earlier originals.
        try preserveOriginals(scan.targets)
        return try transact(changes, log: log)
    }

    @discardableResult
    func restore(log: (String) -> Void = { _ in }) throws -> Report {
        operationLock.lock(); defer { operationLock.unlock() }
        guard let backup = try loadBackup() else { throw KeypadThemeError.noBackup }
        try io.prepareAccess()
        var total = 0
        var changes: [Change] = [], skipped: [String] = []
        for record in backup.records {
            let parent = (record.path as NSString).deletingLastPathComponent
            // iOS can evict cache files. Skip strictly absent paths without
            // recreating them; permissions, symlinks and other errors still fail.
            guard let parentNode = try io.node(at: parent) else {
                skipped.append(record.path)
                continue
            }
            guard parentNode.kind == .directory else { throw KeypadThemeError.unavailable(parent) }
            guard try io.node(at: record.path) != nil else {
                skipped.append(record.path)
                continue
            }
            // Allow restoring an existing truncated/damaged PNG. Its backup was
            // validated, and the current bytes are retained for rollback.
            let before = try currentBytes(record.path)
            total += before.count
            guard total <= Self.maxTotalBytes else { throw KeypadThemeError.limits }
            changes.append(Change(path: record.path, before: before, after: record.bytes))
        }
        guard !changes.isEmpty else {
            throw KeypadThemeError.unavailable("No backed-up native key files are currently present.")
        }
        let report = try transact(changes, log: log)
        return Report(fileCount: report.fileCount, directories: report.directories, skippedPaths: skipped)
    }

    private struct Name {
        let digit: Int
        let group: String
    }
    private struct Target {
        let path: String
        let digit: Int
        let group: String
        let bytes: Data
        let width: Int
        let height: Int
    }
    private struct Scan {
        let directories: [String]
        let targets: [Target]
        let setCount: Int
        let issues: [String]
    }
    private struct Change {
        let path: String
        let before: Data
        let after: Data
    }
    private struct Backup: Codable {
        let version: Int
        let records: [Original]
    }
    private struct Original: Codable {
        let path: String
        let bytes: Data
        let sha256: String
    }

    private static func name(_ filename: String) -> Name? {
        let text = filename as NSString
        guard text.length <= 255,
              let match = namePattern.firstMatch(in: filename, range: NSRange(location: 0, length: text.length)),
              let digit = Int(text.substring(with: match.range(at: 2))) else { return nil }
        let bold = match.range(at: 4).location == NSNotFound ? "" : "-bold"
        return Name(digit: digit, group: text.substring(with: match.range(at: 1)) + ":"
                    + text.substring(with: match.range(at: 3)) + bold)
    }

    fileprivate static func isKeyFilename(_ filename: String) -> Bool { name(filename) != nil }

    private static func allowed(_ path: String) -> Name? {
        let parent = (path as NSString).deletingLastPathComponent
        let filename = (path as NSString).lastPathComponent
        guard cacheDirectories.contains(parent), path == parent + "/" + filename else { return nil }
        return name(filename)
    }

    private func discover() throws -> Scan {
        try io.prepareAccess()
        var directories: [String] = [], targets: [Target] = [], issues: [String] = []
        var total = 0
        for directory in Self.cacheDirectories {
            do {
                guard let node = try io.node(at: directory) else { continue }
                guard node.kind == .directory else {
                    issues.append(directory + ": " + "Expected a cache directory. Filesystem details:"
                                  + "\n" + node.diagnosticDescription)
                    continue
                }
                directories.append(directory)
                let children = try io.children(of: directory, limit: Self.maxEntriesPerDirectory)
                for filename in Set(children).sorted() {
                    guard let name = Self.name(filename) else { continue }
                    let path = directory + "/" + filename
                    do {
                        let bytes = try currentBytes(path)
                        let image = try Self.png(bytes, limit: Self.maxFileBytes)
                        total += bytes.count
                        guard total <= Self.maxTotalBytes, targets.count < Self.maxTargets
                        else { throw KeypadThemeError.limits }
                        targets.append(Target(path: path, digit: name.digit, group: directory + "/" + name.group,
                                              bytes: bytes, width: image.width, height: image.height))
                    } catch {
                        issues.append(path + ": " + PasscodeThemeErrorText.message(error))
                        // Hard limits stop discovery instead of continuing to
                        // decode an unbounded collection of matching images.
                        if let issue = error as? KeypadThemeError, case .limits = issue { throw error }
                    }
                }
            } catch {
                issues.append(directory + ": " + PasscodeThemeErrorText.message(error))
                if let issue = error as? KeypadThemeError, case .limits = issue { break }
            }
        }
        let groups = Dictionary(grouping: targets, by: \.group)
        var complete = 0
        for (group, values) in groups.sorted(by: { $0.key < $1.key }) {
            // Native caches may contain spaced, compact and blank-letter aliases
            // for one digit. Each existing filename maps to the same artwork.
            if Set(values.map(\.digit)) == Set(0...9) { complete += 1 }
            else { issues.append(group + ": " + "A complete, unambiguous 0–9 key set is required.") }
        }
        // A rejected or unreadable path is not evidence that its cache is absent.
        if targets.isEmpty && issues.isEmpty {
            issues.append("No native keypad PNGs were found. Open the iPhone passcode keypad once, then check again.")
        }
        return Scan(directories: directories, targets: targets.sorted { $0.path < $1.path },
                    setCount: complete, issues: issues)
    }

    private func currentBytes(_ path: String) throws -> Data {
        guard Self.allowed(path) != nil else { throw KeypadThemeError.unavailable(path) }
        let parent = (path as NSString).deletingLastPathComponent
        guard let parentNode = try io.node(at: parent) else {
            throw KeypadThemeError.unavailable(parent + ": " + "The path does not exist.")
        }
        guard parentNode.kind == .directory else {
            throw KeypadThemeError.unavailable("Expected a cache directory. Filesystem details:"
                                               + "\n" + parentNode.diagnosticDescription)
        }
        guard let node = try io.node(at: path) else {
            throw KeypadThemeError.unavailable(path + ": " + "The path does not exist.")
        }
        guard node.kind == .regularFile, node.size >= 0, node.size <= Self.maxFileBytes else {
            throw KeypadThemeError.unavailable("Expected a regular key image within the size limit. Filesystem details:"
                                               + "\n" + node.diagnosticDescription)
        }
        let bytes = try io.read(path, limit: Self.maxFileBytes)
        guard bytes.count <= Self.maxFileBytes else { throw KeypadThemeError.limits }
        return bytes
    }

    private func preserveOriginals(_ targets: [Target]) throws {
        var records = try loadBackup()?.records ?? []
        var existing = Dictionary(uniqueKeysWithValues: records.map { ($0.path, $0) })
        for target in targets {
            if let original = existing[target.path] {
                let image = try Self.png(original.bytes, limit: Self.maxFileBytes)
                guard image.width == target.width, image.height == target.height else {
                    throw KeypadThemeError.backup(target.path + ": " + "The native image dimensions no longer match the backup.")
                }
            } else {
                let original = Original(path: target.path, bytes: target.bytes, sha256: Self.hash(target.bytes))
                records.append(original)
                existing[target.path] = original
            }
        }
        let backup = Backup(version: 1, records: records.sorted { $0.path < $1.path })
        try validate(backup)
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        let encoded = try encoder.encode(backup)
        guard encoded.count <= Self.maxManifestBytes else { throw KeypadThemeError.limits }
        do {
            try FileManager.default.createDirectory(at: backupDirectory, withIntermediateDirectories: true)
            try encoded.write(to: backupURL, options: .atomic)
            let file = try FileHandle(forWritingTo: backupURL)
            do { try file.synchronize(); try file.close() }
            catch { try? file.close(); throw error }
            // Persist the atomic rename as well as the manifest contents. If the
            // filesystem cannot confirm this, abort before touching system PNGs.
            let fd = open(backupDirectory.path, O_RDONLY | O_DIRECTORY)
            guard fd >= 0 else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
            defer { close(fd) }
            guard fsync(fd) == 0 else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
            guard try Self.readLocal(backupURL, limit: Self.maxManifestBytes) == encoded else {
                throw KeypadThemeError.backup(backupURL.lastPathComponent)
            }
            _ = try loadBackup()
        } catch { throw KeypadThemeError.backup(PasscodeThemeErrorText.message(error)) }
    }

    private func loadBackup() throws -> Backup? {
        guard hasBackup else { return nil }
        do {
            let bytes = try Self.readLocal(backupURL, limit: Self.maxManifestBytes)
            let backup = try PropertyListDecoder().decode(Backup.self, from: bytes)
            try validate(backup)
            return backup
        } catch { throw KeypadThemeError.backup(PasscodeThemeErrorText.message(error)) }
    }

    private func validate(_ backup: Backup) throws {
        guard backup.version == 1, !backup.records.isEmpty, backup.records.count <= Self.maxTargets,
              Set(backup.records.map(\.path)).count == backup.records.count,
              backup.records.reduce(0, { $0 + $1.bytes.count }) <= Self.maxTotalBytes else {
            throw KeypadThemeError.backup("manifest")
        }
        var groups: [String: [Int]] = [:]
        for record in backup.records {
            guard let name = Self.allowed(record.path), Self.hash(record.bytes) == record.sha256 else {
                throw KeypadThemeError.backup(record.path)
            }
            _ = try Self.png(record.bytes, limit: Self.maxFileBytes)
            let group = (record.path as NSString).deletingLastPathComponent + "/" + name.group
            groups[group, default: []].append(name.digit)
        }
        guard groups.values.allSatisfy({ Set($0) == Set(0...9) }) else {
            throw KeypadThemeError.backup("incomplete key set")
        }
    }

    private func transact(_ changes: [Change], log: (String) -> Void) throws -> Report {
        // Check the entire plan before the first write and recheck each target
        // immediately before changing it. Files are not an atomic multi-file unit.
        for change in changes {
            guard try currentBytes(change.path) == change.before else { throw KeypadThemeError.changed(change.path) }
        }
        var attempted: [Change] = []
        var failingPath = ""
        do {
            for change in changes {
                failingPath = change.path
                guard try currentBytes(change.path) == change.before else { throw KeypadThemeError.changed(change.path) }
                if change.before != change.after {
                    // Record BEFORE calling write: O_TRUNC can damage the failing
                    // file even when the write method throws before returning.
                    attempted.append(change)
                    try io.writeExisting(change.path, data: change.after)
                }
                guard try currentBytes(change.path) == change.after else { throw KeypadThemeError.verify(change.path) }
                log(change.path)
            }
        } catch {
            var failures: [String] = []
            for change in attempted.reversed() {
                do {
                    if try currentBytes(change.path) != change.before {
                        try io.writeExisting(change.path, data: change.before)
                    }
                    guard try currentBytes(change.path) == change.before else { throw KeypadThemeError.verify(change.path) }
                } catch { failures.append(change.path + ": " + PasscodeThemeErrorText.message(error)) }
            }
            throw KeypadThemeError.transaction(path: failingPath, cause: PasscodeThemeErrorText.message(error),
                                              rollbackFailures: failures)
        }
        return Report(fileCount: changes.count,
                      directories: Array(Set(changes.map { ($0.path as NSString).deletingLastPathComponent })).sorted())
    }

    private static func png(_ bytes: Data, limit: Int) throws -> CGImage {
        guard bytes.count <= limit, bytes.starts(with: pngSignature),
              let source = CGImageSourceCreateWithData(bytes as CFData, nil),
              CGImageSourceGetCount(source) == 1,
              let type = CGImageSourceGetType(source), type as String == UTType.png.identifier,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0, width <= 1024, height <= 1024,
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            throw KeypadThemeError.invalidImages
        }
        return image
    }

    private static func render(_ image: CGImage, width: Int, height: Int) throws -> Data {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: width * 4, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            throw KeypadThemeError.invalidImages
        }
        context.interpolationQuality = .high
        let scale = min(CGFloat(width) / CGFloat(image.width), CGFloat(height) / CGFloat(image.height))
        let drawnWidth = CGFloat(image.width) * scale, drawnHeight = CGFloat(image.height) * scale
        context.clear(CGRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(height)))
        context.draw(image, in: CGRect(x: (CGFloat(width) - drawnWidth) / 2,
                                      y: (CGFloat(height) - drawnHeight) / 2,
                                      width: drawnWidth, height: drawnHeight))
        guard let output = context.makeImage() else { throw KeypadThemeError.invalidImages }
        let bytes = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(bytes, UTType.png.identifier as CFString, 1, nil)
        else { throw KeypadThemeError.invalidImages }
        CGImageDestinationAddImage(destination, output, nil)
        guard CGImageDestinationFinalize(destination), bytes.length <= maxFileBytes else { throw KeypadThemeError.limits }
        return bytes as Data
    }

    private static func hash(_ bytes: Data) -> String {
        SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
    }

    private static func readLocal(_ url: URL, limit: Int) throws -> Data {
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        guard attributes[.type] as? FileAttributeType == .typeRegular,
              let size = attributes[.size] as? NSNumber, size.intValue <= limit else { throw KeypadThemeError.limits }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let bytes = try handle.read(upToCount: limit + 1) ?? Data()
        guard bytes.count <= limit else { throw KeypadThemeError.limits }
        return bytes
    }
}

/// Only the keypad writer uses these syscall boundaries. Tests wrap real file
/// descriptors to exercise failures without linking the access transport.
struct KeypadThemeWriteCalls {
    var open: (String, Int32) -> Int32 = { Darwin.open($0, $1) }
    var truncate: (Int32, off_t) -> Int32 = { Darwin.ftruncate($0, $1) }
    var write: (Int32, UnsafeRawPointer, Int) -> Int = { Darwin.write($0, $1, $2) }
    var synchronize: (Int32) -> Int32 = { Darwin.fsync($0) }
    var close: (Int32) -> Int32 = { Darwin.close($0) }
}

/// POSIX metadata and existing-PNG I/O shared by the live adapter and macOS tests.
/// Foundation may shorten /private/var to /var without finding a symlink at the
/// requested node. Never classify a node from a changed URL spelling.
struct KeypadThemeFilesystem {
    private let libraryRoot: String
    private let writeCalls: KeypadThemeWriteCalls

    init(libraryRoot: String = "/private/var/mobile/Library", writeCalls: KeypadThemeWriteCalls = .init()) {
        self.libraryRoot = Self.canonicalSpelling(libraryRoot)
        self.writeCalls = writeCalls
    }

    private static func canonicalSpelling(_ path: String) -> String {
        path.hasPrefix("/var/") ? "/private" + path : path
    }

    private static func isLiteralAbsolutePath(_ path: String) -> Bool {
        let parts = path.split(separator: "/", omittingEmptySubsequences: false)
        return path.hasPrefix("/") && !path.utf8.contains(0)
            && parts.dropFirst().allSatisfy { !$0.isEmpty && $0 != "." && $0 != ".." }
    }

    private static func kind(_ info: stat) -> KeypadThemeNode.Kind {
        let type = info.st_mode & mode_t(S_IFMT)
        return type == mode_t(S_IFDIR) ? .directory : type == mode_t(S_IFREG) ? .regularFile
            : type == mode_t(S_IFLNK) ? .symbolicLink : .other
    }

    private static func sameObject(_ left: stat, _ right: stat) -> Bool {
        left.st_dev == right.st_dev && left.st_ino == right.st_ino
            && (left.st_mode & mode_t(S_IFMT)) == (right.st_mode & mode_t(S_IFMT))
    }

    private static func description(_ path: String, _ info: stat) -> String {
        "\(path) [type=\(kind(info)), mode=0\(String(info.st_mode, radix: 8)), size=\(info.st_size), dev=\(info.st_dev), ino=\(info.st_ino)]"
    }

    private static func metadata(_ path: String, followingLink: Bool = false) throws -> stat? {
        var info = stat()
        let result = followingLink ? stat(path, &info) : lstat(path, &info)
        if result == 0 { return info }
        let code = errno
        if code == ENOENT { return nil }
        throw NSError(domain: NSPOSIXErrorDomain, code: Int(code), userInfo: [
            NSFilePathErrorKey: path,
            NSLocalizedDescriptionKey: "Could not inspect the filesystem path:" + "\n"
                + path + "\n" + String(cString: strerror(code)) + " (errno=\(code))"
        ])
    }

    func node(at path: String) throws -> KeypadThemeNode? {
        let canonical = Self.canonicalSpelling(path)
        let caches = libraryRoot + "/Caches"
        let allowed = [8, 9, 10].map { caches + "/TelephonyUI-\($0)" }
        let parent = (canonical as NSString).deletingLastPathComponent
        guard Self.isLiteralAbsolutePath(libraryRoot), Self.isLiteralAbsolutePath(canonical),
              allowed.contains(canonical) || allowed.contains(parent) else {
            throw KeypadThemeError.unavailable("The path is outside the permitted keypad caches." + "\n" + path)
        }

        // Inspect only the fixed Library anchor and descendants covered by the
        // existing grant. No extra access to higher system directories is needed.
        let cache = allowed.contains(canonical) ? canonical : parent
        var components = [libraryRoot, caches, cache]
        if canonical != cache { components.append(canonical) }
        var checked: [(String, stat)] = []
        for (index, component) in components.enumerated() {
            guard let info = try Self.metadata(component) else { return nil }
            let kind = Self.kind(info)
            if kind == .symbolicLink {
                return KeypadThemeNode(kind: .symbolicLink, size: Int(info.st_size),
                    detail: "A symbolic link was rejected in the keypad path:" + "\n" + Self.description(component, info))
            }
            guard index == components.count - 1 || kind == .directory else {
                throw NSError(domain: NSPOSIXErrorDomain, code: Int(ENOTDIR), userInfo: [
                    NSFilePathErrorKey: component,
                    NSLocalizedDescriptionKey: "An intermediate keypad path is not a directory:"
                        + "\n" + Self.description(component, info)
                ])
            }
            checked.append((component, info))
        }
        guard let final = checked.last?.1,
              let followed = try Self.metadata(canonical, followingLink: true),
              Self.sameObject(final, followed) else { throw KeypadThemeError.changed(canonical) }

        // Accept the known /var spelling only if it names the same object as the
        // canonical allowlisted path. Equality does not replace component checks.
        if canonical != path {
            guard let alias = try Self.metadata(path, followingLink: true), Self.sameObject(final, alias) else {
                throw KeypadThemeError.unavailable("The path alias identifies a different filesystem object." + "\n" + path)
            }
        }
        for (component, original) in checked {
            guard let current = try Self.metadata(component), Self.sameObject(original, current) else {
                throw KeypadThemeError.changed(component)
            }
        }
        return KeypadThemeNode(kind: Self.kind(final), size: Int(final.st_size),
                               detail: Self.description(canonical, final), identity: .init(final))
    }

    private static func retryInterrupted(_ operation: () -> Int32) -> Int32 {
        var result: Int32
        repeat { result = operation() } while result < 0 && errno == EINTR
        return result
    }

    private static func writeError(_ operation: String, path: String, code: Int32) -> NSError {
        NSError(domain: NSPOSIXErrorDomain, code: Int(code), userInfo: [
            NSFilePathErrorKey: path,
            PasscodeThemeErrorText.operationKey: operation,
            NSLocalizedDescriptionKey: "\(operation): \(String(cString: strerror(code))) (errno=\(code))\n\(path)"
        ])
    }

    /// Uses only access already held by this process. Never requests a child
    /// grant, creates a cache file, or replaces its inode with a temporary file.
    func writeExistingPNG(at path: String, data: Data) throws {
        guard KeypadThemeStore.isKeyFilename((path as NSString).lastPathComponent) else {
            throw KeypadThemeError.unavailable("The path is outside the permitted keypad caches." + "\n" + path)
        }
        guard data.count <= KeypadThemeStore.maxFileBytes else { throw KeypadThemeError.limits }
        guard let expected = try node(at: path) else {
            throw KeypadThemeError.unavailable(path + ": " + "The path does not exist.")
        }
        guard expected.kind == .regularFile, expected.size >= 0, expected.size <= KeypadThemeStore.maxFileBytes,
              let identity = expected.identity else {
            throw KeypadThemeError.unavailable("Expected a regular key image within the size limit. Filesystem details:"
                                               + "\n" + expected.diagnosticDescription)
        }
        let canonical = Self.canonicalSpelling(path)
        // Nonblocking is inert for a regular file, but prevents a replaced FIFO
        // from hanging before fstat can reject the unexpected object.
        let descriptor = Self.retryInterrupted {
            writeCalls.open(canonical, O_WRONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        }
        guard descriptor >= 0 else { throw Self.writeError("open", path: canonical, code: errno) }
        var needsClose = true
        defer { if needsClose { _ = writeCalls.close(descriptor) } }

        var opened = stat()
        guard Self.retryInterrupted({ fstat(descriptor, &opened) }) == 0 else {
            throw Self.writeError("fstat", path: canonical, code: errno)
        }
        guard Self.kind(opened) == .regularFile, KeypadThemeNode.Identity(opened) == identity,
              opened.st_size == off_t(expected.size) else { throw KeypadThemeError.changed(canonical) }
        // A descriptor pins the inspected inode. Recheck the path and its
        // components before the first destructive operation as well.
        guard let current = try node(at: canonical), current.kind == .regularFile,
              current.identity == identity, current.size == expected.size else {
            throw KeypadThemeError.changed(canonical)
        }
        guard Self.retryInterrupted({ writeCalls.truncate(descriptor, 0) }) == 0 else {
            throw Self.writeError("ftruncate", path: canonical, code: errno)
        }
        try data.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return }
            var offset = 0
            while offset < raw.count {
                let remaining = raw.count - offset
                let written = writeCalls.write(descriptor, base.advanced(by: offset), remaining)
                if written < 0 && errno == EINTR { continue }
                guard written > 0, written <= remaining else {
                    throw Self.writeError("write", path: canonical, code: written < 0 ? errno : EIO)
                }
                offset += written
            }
        }
        guard Self.retryInterrupted({ writeCalls.synchronize(descriptor) }) == 0 else {
            throw Self.writeError("fsync", path: canonical, code: errno)
        }
        // Do not retry close after EINTR: descriptor ownership may already have
        // ended, and another thread could reuse the number. Preserve its error.
        needsClose = false
        guard writeCalls.close(descriptor) == 0 else {
            throw Self.writeError("close", path: canonical, code: errno)
        }
    }
}

#if os(iOS)
private struct KeypadThemeLiveIO: KeypadThemeIO {
    private let filesystem = KeypadThemeFilesystem()

    func prepareAccess() throws { try Hotd0g.grant("/private/var/mobile/Library") }

    func node(at path: String) throws -> KeypadThemeNode? { try filesystem.node(at: path) }

    func children(of directory: String, limit: Int) throws -> [String] {
        var failure: Error?
        guard let enumerator = FileManager.default.enumerator(at: URL(fileURLWithPath: directory),
            includingPropertiesForKeys: nil, options: [.skipsSubdirectoryDescendants],
            errorHandler: { _, error in failure = error; return false }) else {
            throw KeypadThemeError.unavailable(directory)
        }
        var result: [String] = []
        for case let url as URL in enumerator {
            guard result.count < limit else { throw KeypadThemeError.limits }
            result.append(url.lastPathComponent)
        }
        if let failure { throw failure }
        return result
    }

    func read(_ path: String, limit: Int) throws -> Data {
        guard let node = try node(at: path) else {
            throw KeypadThemeError.unavailable(path + ": " + "The path does not exist.")
        }
        guard node.kind == .regularFile, node.size >= 0, node.size <= limit else {
            throw KeypadThemeError.unavailable("Expected a regular key image within the size limit. Filesystem details:"
                                               + "\n" + node.diagnosticDescription)
        }
        let handle = try FileHandle(forReadingFrom: URL(fileURLWithPath: path))
        defer { try? handle.close() }
        let data = try handle.read(upToCount: limit + 1) ?? Data()
        guard data.count <= limit else { throw KeypadThemeError.limits }
        return data
    }

    func writeExisting(_ path: String, data: Data) throws {
        try filesystem.writeExistingPNG(at: path, data: data)
    }
}
#endif
