// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import ImageIO
import UniformTypeIdentifiers

struct LockScreenDesign: Codable, Equatable {
    // Legacy saved records may contain additional fields. Codable ignores them;
    // new records contain only the complete set of passcode key images.
    var digits: [Data] = []
}

enum DesignError: LocalizedError {
    case theme, size, image, saved, name
    var errorDescription: String? {
        switch self {
        case .theme: return "Choose a ZIP or .passthm with one image per digit, 0–9."
        case .size: return "This theme is too large. Use up to 16 MB and 256 entries."
        case .image: return "Could not decode or encode a passcode key image."
        case .saved: return "A saved passcode theme must contain ten valid key images."
        case .name: return "Enter a name for this passcode theme."
        }
    }
}

enum ThemeImages {
    private static let mb = 1_048_576

    static func image(_ bytes: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(bytes as CFData, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    static func encoded(_ image: CGImage) throws -> Data {
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, UTType.png.identifier as CFString, 1, nil)
        else { throw DesignError.image }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw DesignError.image }
        return output as Data
    }

    // A new image also drops file metadata and normalizes orientation.
    static func thumbnail(_ bytes: Data) throws -> Data {
        guard !bytes.isEmpty, bytes.count <= 4 * mb,
              let source = CGImageSourceCreateWithData(bytes as CFData, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let w = props[kCGImagePropertyPixelWidth] as? Int,
              let h = props[kCGImagePropertyPixelHeight] as? Int,
              w > 0, h > 0, w <= 32_768, h <= 32_768,
              w * h <= 16 * 1_000_000 else { throw DesignError.theme }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 384
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        else { throw DesignError.theme }
        return try encoded(image)
    }

    static func validateStoredDigits(_ digits: [Data]) throws {
        guard digits.count == 10, digits.reduce(0, { $0 + $1.count }) <= 16 * mb else { throw DesignError.saved }
        for bytes in digits {
            guard !bytes.isEmpty, bytes.count <= 2 * mb,
                  let source = CGImageSourceCreateWithData(bytes as CFData, nil),
                  let type = CGImageSourceGetType(source), type as String == UTType.png.identifier,
                  CGImageSourceGetCount(source) == 1,
                  let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                  let width = props[kCGImagePropertyPixelWidth] as? Int,
                  let height = props[kCGImagePropertyPixelHeight] as? Int,
                  (1...384).contains(width), (1...384).contains(height),
                  CGImageSourceCreateImageAtIndex(source, 0, nil) != nil else { throw DesignError.saved }
        }
    }

    static func read(_ url: URL, limit: Int) throws -> Data {
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        guard let result = try file.read(upToCount: limit + 1), result.count <= limit else {
            throw DesignError.size
        }
        return result
    }

    static func importDigits(from url: URL) throws -> [Data] {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        return try digits(in: readArchive(from: url))
    }

    // The caller holds the provider's security scope while staging these bytes.
    // Decoding can then continue independently of the document picker and URL.
    static func readArchive(from url: URL) throws -> Data {
        guard ["passthm", "zip"].contains(url.pathExtension.lowercased()) else { throw DesignError.theme }
        var coordinationError: NSError?
        var result: Result<Data, Error>?
        NSFileCoordinator(filePresenter: nil).coordinate(readingItemAt: url, options: .withoutChanges,
                                                        error: &coordinationError) { readableURL in
            result = Result {
                guard try readableURL.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true
                else { throw DesignError.theme }
                return try read(readableURL, limit: 16 * mb)
            }
        }
        if let coordinationError { throw coordinationError }
        guard let result else { throw DesignError.theme }
        return try result.get()
    }

    // Never extract archive paths. Only decode a complete, unambiguous digit set.
    static func digits(in bytes: Data) throws -> [Data] {
        guard bytes.count <= 16 * mb else { throw DesignError.size }
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("passthm-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempRoot) }

        let archiveFile = tempRoot.appendingPathComponent("theme.zip")
        try bytes.write(to: archiveFile, options: .atomic)
        let extracted: ZIPArchiveExtractionResult
        do {
            extracted = try ZIPArchiveExtractor.extract(archiveURL: archiveFile, into: tempRoot, fileManager: fm)
        } catch {
            throw DesignError.theme
        }
        guard extracted.fileCount <= 256 else { throw DesignError.size }

        var images: [Int: Data] = [:]
        var remaining = 24 * mb
        guard let en = fm.enumerator(at: extracted.destinationURL, includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey], options: [.skipsHiddenFiles]) else {
            throw DesignError.theme
        }
        var seenEntries = 0
        for case let file as URL in en {
            seenEntries += 1
            guard seenEntries <= 256 else { throw DesignError.size }
            let vals = try? file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
            if vals?.isSymbolicLink == true { throw DesignError.theme }
            guard vals?.isRegularFile == true else { continue }
            if file.path.contains("/__MACOSX/") { continue }
            guard ["png", "jpg", "jpeg"].contains(file.pathExtension.lowercased()) else { continue }
            let stem = file.deletingPathExtension().lastPathComponent
            guard let digit = digitIndex(stem) else { continue }
            guard images[digit] == nil else { throw DesignError.theme }
            let size = vals?.fileSize ?? 0
            guard size > 0, size <= min(remaining, 4 * mb) else { throw DesignError.size }
            let data = try Data(contentsOf: file)
            remaining -= data.count
            images[digit] = try thumbnail(data)
        }
        guard images.count == 10 else { throw DesignError.theme }
        return (0...9).compactMap { images[$0] }
    }

    static func digitIndex(_ stem: String) -> Int? {
        // Accept 0.png, 0@2x.png, and a localized prefix such as en-0-…
        let parts = stem.split(separator: "-", omittingEmptySubsequences: false)
        let token = parts.count > 1 ? parts[1] : parts[0]
        let name = token.split(separator: "@", omittingEmptySubsequences: false).first ?? ""
        guard name.utf8.count == 1, let value = Int(name), (0...9).contains(value) else { return nil }
        return value
    }
}

struct LockScreenLibrary {
    struct Item: Codable, Identifiable {
        let id: UUID
        let name: String
    }

    let directory: URL

    init(directory: URL = FileManager.default.urls(for: .applicationSupportDirectory,
                                                    in: .userDomainMask)[0]
        .appendingPathComponent("LockScreenThemes", isDirectory: true)) {
        self.directory = directory
    }

    private func url(_ id: UUID) -> URL {
        directory.appendingPathComponent(id.uuidString).appendingPathExtension("plist")
    }

    private struct Record: Codable {
        let item: Item
        let design: LockScreenDesign
    }

    func save(_ design: LockScreenDesign, name: String) throws -> Item {
        let item = Item(id: UUID(), name: String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(48)))
        guard !item.name.isEmpty else { throw DesignError.name }
        try ThemeImages.validateStoredDigits(design.digits)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let data = try PropertyListEncoder().encode(Record(item: item, design: design))
        guard data.count <= 32 * 1_048_576 else { throw DesignError.size }
        try data.write(to: url(item.id), options: .atomic)
        return item
    }

    func list() throws -> [Item] {
        guard FileManager.default.fileExists(atPath: directory.path) else { return [] }
        let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        return files.compactMap { file in
            guard file.pathExtension == "plist",
                  let id = UUID(uuidString: file.deletingPathExtension().lastPathComponent),
                  let bytes = try? ThemeImages.read(file, limit: 32 * 1_048_576),
                  let record = try? PropertyListDecoder().decode(Record.self, from: bytes),
                  record.item.id == id,
                  (try? ThemeImages.validateStoredDigits(record.design.digits)) != nil else { return nil }
            return record.item
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    func load(_ item: Item) throws -> LockScreenDesign {
        let bytes = try ThemeImages.read(url(item.id), limit: 32 * 1_048_576)
        let record = try PropertyListDecoder().decode(Record.self, from: bytes)
        let design = record.design
        guard record.item.id == item.id else { throw DesignError.saved }
        try ThemeImages.validateStoredDigits(design.digits)
        return design
    }

    func delete(_ item: Item) throws {
        try FileManager.default.removeItem(at: url(item.id))
    }
}
