import Foundation

/// Snapshot of which cache files carry the user-immutable flag.
///
/// A locked file cannot be overwritten by the system, so a wallpaper
/// replaced through CarCanvas stays replaced until the user unlocks it.
/// The disk side lives in `CacheLockFile`; this class only holds the
/// main-actor snapshot the UI reads.
@MainActor
final class CacheLockStore: ObservableObject {
    static let shared = CacheLockStore()

    /// Locked filenames observed at the last refresh.
    @Published var lockedFileNames: Set<String> = []

    private init() {}

    func isLocked(_ fileName: String) -> Bool {
        lockedFileNames.contains(fileName)
    }

    func setLocked(_ fileName: String, locked: Bool) {
        if locked { lockedFileNames.insert(fileName) }
        else { lockedFileNames.remove(fileName) }
    }

    func setAll(_ fileNames: Set<String>) {
        lockedFileNames = fileNames
    }
}

/// Disk side of the cache lock. These run inside a container scope on
/// whatever thread holds it, so they are deliberately not main-actor bound.
enum CacheLockFile {
    /// Reads the immutable flag of one cache file. Called inside a scope.
    static func readLocked(_ path: String) -> Bool? {
        var locked = ObjCBool(false)
        var err: NSString?
        guard m7c_file_is_locked(path, &locked, &err) else { return nil }
        return locked.boolValue
    }

    /// Sets the immutable flag of one cache file. Called inside a scope.
    /// Throws when the flag could not be applied or did not stick.
    static func apply(_ path: String, locked: Bool) throws {
        var err: NSString?
        guard m7c_set_file_locked(path, locked, &err) else {
            let detail = (err as String?) ?? "unknown"
            CCLog.error("lock change failed for \(path): \(detail)")
            throw CCError.fileLockFailed((path as NSString).lastPathComponent, detail)
        }
    }
}
