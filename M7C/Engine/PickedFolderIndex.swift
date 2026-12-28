// SPDX-License-Identifier: GPL-3.0-or-later
// Metadata only. The caller owns the Files picker grant for this folder.
import Foundation

struct PickedFolderIndex: Sendable {
    struct Entry: Identifiable, Sendable {
        let url: URL
        let path: String
        let bytes: Int64?
        let modified: Date?

        var id: URL { url }
        var name: String { url.lastPathComponent }

        func matches(_ query: String) -> Bool {
            query.isEmpty || path.localizedStandardContains(query)
        }
    }

    enum Order: String, CaseIterable {
        case name = "folder.by_name"
        case recent = "folder.by_date"
        case largest = "folder.by_size"
    }

    private(set) var files: [Entry] = []
    private(set) var limited = false
    private(set) var incomplete = false

    func ordered(_ order: Order) -> [Entry] {
        files.sorted { a, b in
            switch order {
            case .largest where a.bytes != b.bytes:
                return (a.bytes ?? -1) > (b.bytes ?? -1)
            case .recent where a.modified != b.modified:
                return (a.modified ?? .distantPast) > (b.modified ?? .distantPast)
            default:
                let comparison = a.name.localizedStandardCompare(b.name)
                if comparison == .orderedSame { return a.path < b.path }
                return comparison == .orderedAscending
            }
        }
    }

    static func read(_ root: URL, limit: Int = 10_000) throws -> PickedFolderIndex {
        try Task.checkCancellation()
        guard root.isFileURL else { throw CocoaError(.fileReadUnsupportedScheme) }
        let folder = try root.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard folder.isDirectory == true, folder.isSymbolicLink != true else {
            throw CocoaError(.fileReadNoPermission)
        }
        let keys: Set<URLResourceKey> = [
            .isRegularFileKey, .isSymbolicLinkKey, .isDirectoryKey,
            .isPackageKey, .fileSizeKey, .contentModificationDateKey
        ]
        var skipped = false
        guard let iterator = FileManager.default.enumerator(
            at: root, includingPropertiesForKeys: Array(keys),
            options: [.skipsHiddenFiles, .skipsPackageDescendants],
            errorHandler: { _, _ in
                skipped = true
                return !Task.isCancelled
            }
        ) else { throw CocoaError(.fileReadNoPermission) }

        let base = root.standardizedFileURL.pathComponents
        var result = PickedFolderIndex()
        var visited = 0
        for case let url as URL in iterator {
            try Task.checkCancellation()
            guard visited < limit else { result.limited = true; break }
            visited += 1
            let parts = url.standardizedFileURL.pathComponents
            guard parts.count > base.count, parts.starts(with: base),
                  let info = try? url.resourceValues(forKeys: keys) else {
                iterator.skipDescendants()
                skipped = true
                continue
            }
            if info.isSymbolicLink == true || (info.isDirectory == true && info.isPackage == true) {
                iterator.skipDescendants()
                continue
            }
            guard info.isRegularFile == true else { continue }
            let path = parts.dropFirst(base.count).joined(separator: "/")
            result.files.append(Entry(url: url, path: path, bytes: info.fileSize.map { Int64($0) },
                                      modified: info.contentModificationDate))
        }
        try Task.checkCancellation()
        result.incomplete = skipped
        return result
    }

    // Recheck before preview or sharing in case the selection has changed on disk.
    static func fileURL(for entry: Entry, in root: URL) -> URL? {
        let directory = URL(fileURLWithPath: root.path, isDirectory: true)
        let candidate = directory.appendingPathComponent(entry.path).standardizedFileURL
        guard let folder = try? directory.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]),
              folder.isDirectory == true, folder.isSymbolicLink != true,
              candidate.pathComponents == entry.url.standardizedFileURL.pathComponents,
              candidate.pathComponents.starts(with: root.standardizedFileURL.pathComponents),
              candidate.resolvingSymlinksInPath().pathComponents ==
                root.resolvingSymlinksInPath().appendingPathComponent(entry.path).standardizedFileURL.pathComponents,
              let info = try? candidate.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]),
              info.isRegularFile == true, info.isSymbolicLink != true else { return nil }
        return candidate
    }
}
