import Foundation

/// A single cache file inside the whitelisted CarPlayWallpaper container.
struct WallpaperTarget: Identifiable, Hashable, Codable {
    enum Appearance: String, Codable { case dark, light, unknown }

    let path: String
    let fileName: String
    let appearance: Appearance
    let byteCount: Int
    var contentDigest: String? = nil

    var id: String { path }

    /// The whitelist uses only this bounded filename token, never a group.
    static func appearanceToken(in fileName: String) -> NSTextCheckingResult? {
        guard let regex = try? NSRegularExpression(pattern: #"-(Dark|Light)(?=(?:-\d+)?\.cpbitmap$)"#) else { return nil }
        let matches = regex.matches(in: fileName, range: NSRange(fileName.startIndex..., in: fileName))
        return matches.count == 1 ? matches[0] : nil
    }
}

/// Errors are deliberately descriptive: the UI shows them verbatim rather
/// than silently falling back to an unsafe path.
enum CCError: LocalizedError {
    case unsupportedOS(String)
    case appGroupUnavailable(String)
    case outsideWhitelist(String)
    case cacheNotFound
    case noCacheFiles
    case accessFailed(Int64)
    case templateUnreadable(String)
    case unrecognizedTemplate(Int)
    case renderFailed
    case backupFailed
    case verificationFailed
    case nothingSelected
    case fileLockFailed(String, String)
    case fileLocked(String)

    var errorDescription: String? {
        switch self {
        case .unsupportedOS(let v):
            return LF("Unsupported iOS version: %@.", v)
        case .appGroupUnavailable(let g):
            return LF("App Group unavailable (%@).", g)
        case .outsideWhitelist(let p):
            return LF("Refused path outside CarPlayWallpaper: %@", p)
        case .cacheNotFound:        return L("WALLPAPER_CACHE_NOT_FOUND")
        case .noCacheFiles:         return L("BROWSER_WALLPAPER_CACHE_EMPTY")
        case .accessFailed(let c):  return LF("Container access failed (code %lld).", c)
        case .templateUnreadable(let p): return LF("Cannot read cache template: %@", p)
        case .unrecognizedTemplate(let n):
            return LF("Unrecognised CPBitmap template (%d bytes).", n)
        case .renderFailed:         return L("Could not render the image into the template geometry.")
        case .backupFailed:         return L("Backup failed; refusing to overwrite the original.")
        case .verificationFailed:   return L("Post-write size check failed; rolled back.")
        case .nothingSelected:      return L("CACHE_EDIT_NOTHING_PENDING")
        case .fileLockFailed(let n, let r): return LF("CACHE_LOCK_FAILED", n, r)
        case .fileLocked(let n):     return LF("CACHE_LOCKED_BLOCKED", n)
        }
    }
}
