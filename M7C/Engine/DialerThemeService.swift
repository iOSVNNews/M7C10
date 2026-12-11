import CryptoKit
import Foundation
import ImageIO
import UniformTypeIdentifiers

struct DialerThemePackage: Codable, Equatable, Identifiable {
    let id: UUID
    let name: String
    let imageFiles: [String: String]

    var packageURL: URL {
        DialerThemeLibrary.packagesURL.appendingPathComponent(id.uuidString, isDirectory: true)
    }

    var previewURL: URL? {
        imageFiles["0"].map { packageURL.appendingPathComponent($0) }
    }
}

enum DialerCacheTarget: String, CaseIterable, Identifiable {
    case telephony8 = "TelephonyUI-8"
    case telephony9 = "TelephonyUI-9"
    case telephony10 = "TelephonyUI-10"
    case all = "All versions"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .telephony8, .telephony9, .telephony10: return rawValue
        case .all: return "All versions (8, 9, 10)"
        }
    }

    var folders: [String] {
        switch self {
        case .telephony8: return ["TelephonyUI-8"]
        case .telephony9: return ["TelephonyUI-9"]
        case .telephony10: return ["TelephonyUI-10"]
        case .all: return ["TelephonyUI-8", "TelephonyUI-9", "TelephonyUI-10"]
        }
    }
}

enum DialerThemeError: Error, Equatable {
    case unsupportedFormat
    case invalidArchive
    case missingDigits
    case missingSystemAssets
    case accessUnavailable
    case targetUnavailable(String)
    case unsafeTarget
    case backupTooLarge
    case backupFailed
    case applyFailed
    case restoreFailed
    case restoreConflict
}

enum DialerThemeLibrary {
    private static let packageFolderName = "DialerThemes"
    private static let receiptName = "dialer-install.json"
    private static let supportedImageExtensions: Set<String> = ["png", "jpg", "jpeg"]
    private static let maximumBackupBytes: Int64 = 128 * 1_024 * 1_024
    private static let maximumOriginalFileBytes: Int64 = 16 * 1_024 * 1_024

    private struct OriginalFile: Codable {
        let version: String
        let filename: String
        let existed: Bool
        let backupFilename: String?
        let originalSHA256: Data?
        let appliedSHA256: Data
    }

    private struct InstallReceipt: Codable {
        let id: UUID
        let files: [OriginalFile]
    }

    private struct ImageCandidate {
        let digit: String
        let url: URL
        let priority: Int
    }

    static var packagesURL: URL {
        applicationSupportURL.appendingPathComponent("Packages", isDirectory: true)
    }

    private static var applicationSupportURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent(packageFolderName, isDirectory: true)
    }

    private static var receiptURL: URL {
        applicationSupportURL.appendingPathComponent(receiptName)
    }

    static var hasInstalledTheme: Bool {
        FileManager.default.fileExists(atPath: receiptURL.path)
    }

    static func packages(fileManager: FileManager = .default) -> [DialerThemePackage] {
        guard let folders = try? fileManager.contentsOfDirectory(
            at: packagesURL,
            includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
            options: [.skipsHiddenFiles]
        ) else { return [] }

        return folders.compactMap { folder in
            guard UUID(uuidString: folder.lastPathComponent) != nil,
                  let values = try? folder.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]),
                  values.isDirectory == true,
                  values.isSymbolicLink != true,
                  let data = try? Data(contentsOf: folder.appendingPathComponent("theme.json")),
                  let package = try? JSONDecoder().decode(DialerThemePackage.self, from: data),
                  package.id.uuidString == folder.lastPathComponent,
                  isValidPackage(package, fileManager: fileManager) else {
                return nil
            }
            return package
        }.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    static func importPackage(from sourceURL: URL, fileManager: FileManager = .default) throws -> DialerThemePackage {
        let ext = sourceURL.pathExtension.lowercased()
        guard ["zip", "passthm", "3105pass"].contains(ext) else {
            throw DialerThemeError.unsupportedFormat
        }
        let accessing = sourceURL.startAccessingSecurityScopedResource()
        defer { if accessing { sourceURL.stopAccessingSecurityScopedResource() } }

        let sourceValues = try sourceURL.resourceValues(
            forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]
        )
        guard sourceValues.isRegularFile == true,
              sourceValues.isSymbolicLink != true,
              let sourceSize = sourceValues.fileSize,
              sourceSize >= 22,
              sourceSize <= 64 * 1_024 * 1_024 else {
            throw DialerThemeError.invalidArchive
        }

        try fileManager.createDirectory(at: packagesURL, withIntermediateDirectories: true)
        let stagingURL = fileManager.temporaryDirectory
            .appendingPathComponent("m7c-dialer-import-\(UUID().uuidString)", isDirectory: true)
        defer { try? fileManager.removeItem(at: stagingURL) }

        do {
            _ = try SecureZIPArchive.extract(
                archiveURL: sourceURL,
                destinationURL: stagingURL,
                limits: .dialerTheme,
                fileManager: fileManager
            )
        } catch {
            throw DialerThemeError.invalidArchive
        }

        let candidates = try imageCandidates(in: stagingURL, fileManager: fileManager)
        var selected: [String: URL] = [:]
        for candidate in candidates.sorted(by: {
            if $0.priority != $1.priority { return $0.priority < $1.priority }
            return $0.url.path.localizedStandardCompare($1.url.path) == .orderedAscending
        }) where selected[candidate.digit] == nil {
            selected[candidate.digit] = candidate.url
        }
        guard (0...9).allSatisfy({ selected[String($0)] != nil }) else {
            throw DialerThemeError.missingDigits
        }

        let id = UUID()
        let destinationURL = packagesURL.appendingPathComponent(id.uuidString, isDirectory: true)
        let imagesURL = destinationURL.appendingPathComponent("Images", isDirectory: true)
        try fileManager.createDirectory(at: imagesURL, withIntermediateDirectories: true)
        var imageFiles: [String: String] = [:]
        do {
            for digit in 0...9 {
                guard let source = selected[String(digit)],
                      let data = encodeImage(at: source, as: .png, validateBounds: true),
                      data.count <= 16 * 1_024 * 1_024 else {
                    throw DialerThemeError.invalidArchive
                }
                let filename = "\(digit).png"
                try data.write(to: imagesURL.appendingPathComponent(filename), options: .atomic)
                imageFiles[String(digit)] = "Images/\(filename)"
            }
            let rawName = sourceURL.deletingPathExtension().lastPathComponent
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let name = String((rawName.isEmpty ? "Dialer Theme" : rawName).prefix(80))
            let package = DialerThemePackage(id: id, name: name, imageFiles: imageFiles)
            let manifest = try JSONEncoder().encode(package)
            try manifest.write(to: destinationURL.appendingPathComponent("theme.json"), options: .atomic)
            return package
        } catch {
            try? fileManager.removeItem(at: destinationURL)
            if let error = error as? DialerThemeError { throw error }
            throw DialerThemeError.invalidArchive
        }
    }

    static func probeAccess(to target: DialerCacheTarget) -> Bool {
        guard ProcessInfo.processInfo.operatingSystemVersion.majorVersion == 27 else { return false }
        return target.folders.allSatisfy { version in
            let path = cacheDirectory(for: version)
            guard m7c_grant(path) else { return false }
            guard let values = try? URL(fileURLWithPath: path, isDirectory: true)
                .resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]) else { return false }
            return values.isDirectory == true && values.isSymbolicLink != true
        }
    }

    static func apply(
        _ package: DialerThemePackage,
        to target: DialerCacheTarget,
        fileManager: FileManager = .default
    ) throws {
        guard isValidPackage(package, fileManager: fileManager) else {
            throw DialerThemeError.invalidArchive
        }

        var outputFilesByVersion: [String: [String: Data]] = [:]
        for version in target.folders {
            let directoryPath = cacheDirectory(for: version)
            guard m7c_grant(directoryPath) else {
                throw DialerThemeError.targetUnavailable(version)
            }
            try validateTargetDirectory(directoryPath, fileManager: fileManager)
            outputFilesByVersion[version] = try renderedFiles(
                for: package,
                in: URL(fileURLWithPath: directoryPath, isDirectory: true),
                fileManager: fileManager
            )
        }
        let renderedByteCount = outputFilesByVersion.values.reduce(Int64(0)) { partial, files in
            partial + files.values.reduce(Int64(0)) { $0 + Int64($1.count) }
        }
        guard renderedByteCount <= maximumBackupBytes else {
            throw DialerThemeError.backupTooLarge
        }
        if hasInstalledTheme { try restore(fileManager: fileManager) }

        let receiptID = UUID()
        let backupURL = applicationSupportURL.appendingPathComponent(
            "Backups/\(receiptID.uuidString)",
            isDirectory: true
        )
        try fileManager.createDirectory(at: backupURL, withIntermediateDirectories: true)

        var originals: [OriginalFile] = []
        var totalBackupBytes: Int64 = 0
        do {
            for version in target.folders {
                let directoryPath = cacheDirectory(for: version)
                guard m7c_grant(directoryPath) else {
                    throw DialerThemeError.targetUnavailable(version)
                }
                try validateTargetDirectory(directoryPath, fileManager: fileManager)

                guard let outputFiles = outputFilesByVersion[version] else {
                    throw DialerThemeError.applyFailed
                }
                for filename in outputFiles.keys.sorted() {
                    guard isSafeAssetFilename(filename) else { throw DialerThemeError.unsafeTarget }
                    guard let outputData = outputFiles[filename] else { throw DialerThemeError.applyFailed }
                    let targetURL = URL(fileURLWithPath: directoryPath, isDirectory: true)
                        .appendingPathComponent(filename)
                    let existed = fileManager.fileExists(atPath: targetURL.path)
                    if existed {
                        let values = try targetURL.resourceValues(
                            forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]
                        )
                        guard values.isRegularFile == true, values.isSymbolicLink != true,
                              let size = values.fileSize, size >= 0,
                              Int64(size) <= maximumOriginalFileBytes else {
                            throw DialerThemeError.unsafeTarget
                        }
                        let (next, overflow) = totalBackupBytes.addingReportingOverflow(Int64(size))
                        guard !overflow, next <= maximumBackupBytes else {
                            throw DialerThemeError.backupTooLarge
                        }
                        totalBackupBytes = next
                        let originalData = try Data(contentsOf: targetURL)
                        let backupFilename = UUID().uuidString
                        try fileManager.copyItem(
                            at: targetURL,
                            to: backupURL.appendingPathComponent(backupFilename)
                        )
                        originals.append(OriginalFile(
                            version: version,
                            filename: filename,
                            existed: true,
                            backupFilename: backupFilename,
                            originalSHA256: Data(SHA256.hash(data: originalData)),
                            appliedSHA256: Data(SHA256.hash(data: outputData))
                        ))
                    } else {
                        originals.append(OriginalFile(
                            version: version,
                            filename: filename,
                            existed: false,
                            backupFilename: nil,
                            originalSHA256: nil,
                            appliedSHA256: Data(SHA256.hash(data: outputData))
                        ))
                    }
                }
            }

            let receipt = InstallReceipt(id: receiptID, files: originals)
            try JSONEncoder().encode(receipt).write(to: receiptURL, options: .atomic)
            for version in target.folders {
                let directory = URL(fileURLWithPath: cacheDirectory(for: version), isDirectory: true)
                guard let outputFiles = outputFilesByVersion[version] else {
                    throw DialerThemeError.applyFailed
                }
                for filename in outputFiles.keys.sorted() {
                    guard let data = outputFiles[filename] else { continue }
                    try data.write(to: directory.appendingPathComponent(filename), options: .atomic)
                }
            }
        } catch {
            if !originals.isEmpty {
                let receipt = InstallReceipt(id: receiptID, files: originals)
                try? restore(receipt: receipt, backupURL: backupURL, removeReceipt: true, fileManager: fileManager)
            }
            if !fileManager.fileExists(atPath: receiptURL.path) {
                try? fileManager.removeItem(at: backupURL)
            }
            if let error = error as? DialerThemeError { throw error }
            throw DialerThemeError.applyFailed
        }

        m7c_log("dialer: applied \(package.name) to \(target.folders.joined(separator: ", "))")
    }

    static func restore(fileManager: FileManager = .default) throws {
        guard let data = try? Data(contentsOf: receiptURL),
              let receipt = try? JSONDecoder().decode(InstallReceipt.self, from: data) else {
            throw DialerThemeError.restoreFailed
        }
        let backupURL = applicationSupportURL.appendingPathComponent(
            "Backups/\(receipt.id.uuidString)",
            isDirectory: true
        )
        try restore(receipt: receipt, backupURL: backupURL, removeReceipt: true, fileManager: fileManager)
    }

    private static func restore(
        receipt: InstallReceipt,
        backupURL: URL,
        removeReceipt: Bool,
        fileManager: FileManager
    ) throws {
        do {
            for original in receipt.files.reversed() {
                guard ["TelephonyUI-8", "TelephonyUI-9", "TelephonyUI-10"].contains(original.version),
                      isSafeAssetFilename(original.filename) else {
                    throw DialerThemeError.unsafeTarget
                }
                let directoryPath = cacheDirectory(for: original.version)
                guard m7c_grant(directoryPath) else {
                    throw DialerThemeError.targetUnavailable(original.version)
                }
                try validateTargetDirectory(directoryPath, fileManager: fileManager)
                let targetURL = URL(fileURLWithPath: directoryPath, isDirectory: true)
                    .appendingPathComponent(original.filename)
                let targetExists = fileManager.fileExists(atPath: targetURL.path)
                if targetExists {
                    let targetValues = try targetURL.resourceValues(
                        forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]
                    )
                    guard targetValues.isRegularFile == true, targetValues.isSymbolicLink != true else {
                        throw DialerThemeError.unsafeTarget
                    }
                    guard let targetSize = targetValues.fileSize,
                          targetSize >= 0,
                          Int64(targetSize) <= maximumOriginalFileBytes else {
                        throw DialerThemeError.restoreConflict
                    }
                    let currentData = try Data(contentsOf: targetURL)
                    let currentDigest = Data(SHA256.hash(data: currentData))
                    if currentDigest == original.appliedSHA256 {
                        // The theme is still installed; restore its baseline.
                    } else if original.existed,
                              let originalDigest = original.originalSHA256,
                              currentDigest == originalDigest {
                        // A previous interrupted restore already returned this file.
                        continue
                    } else {
                        throw DialerThemeError.restoreConflict
                    }
                } else if !original.existed {
                    // A previous interrupted restore already removed this file.
                    continue
                } else {
                    throw DialerThemeError.restoreConflict
                }
                if original.existed {
                    guard let backupFilename = original.backupFilename,
                          UUID(uuidString: backupFilename) != nil else {
                        throw DialerThemeError.restoreFailed
                    }
                    let source = backupURL.appendingPathComponent(backupFilename)
                    let values = try source.resourceValues(
                        forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]
                    )
                    guard values.isRegularFile == true, values.isSymbolicLink != true,
                          let size = values.fileSize, size >= 0,
                          Int64(size) <= maximumOriginalFileBytes else {
                        throw DialerThemeError.restoreFailed
                    }
                    let data = try Data(contentsOf: source)
                    guard let originalDigest = original.originalSHA256,
                          Data(SHA256.hash(data: data)) == originalDigest else {
                        throw DialerThemeError.restoreFailed
                    }
                    try data.write(to: targetURL, options: .atomic)
                } else if fileManager.fileExists(atPath: targetURL.path) {
                    let values = try targetURL.resourceValues(
                        forKeys: [.isRegularFileKey, .isSymbolicLinkKey]
                    )
                    guard values.isRegularFile == true, values.isSymbolicLink != true else {
                        throw DialerThemeError.unsafeTarget
                    }
                    try fileManager.removeItem(at: targetURL)
                }
            }
            if removeReceipt {
                if fileManager.fileExists(atPath: receiptURL.path) {
                    try fileManager.removeItem(at: receiptURL)
                }
                try? fileManager.removeItem(at: backupURL)
                m7c_log("dialer: restored original keypad assets")
            }
        } catch let error as DialerThemeError {
            throw error
        } catch {
            throw DialerThemeError.restoreFailed
        }
    }

    private static func renderedFiles(
        for package: DialerThemePackage,
        in targetDirectory: URL,
        fileManager: FileManager
    ) throws -> [String: Data] {
        let files = try fileManager.contentsOfDirectory(
            at: targetDirectory,
            includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey],
            options: [.skipsHiddenFiles]
        )
        var encodedImages: [String: Data] = [:]
        var result: [String: Data] = [:]
        var coveredDigits = Set<String>()
        var totalOutputBytes: Int64 = 0

        for targetURL in files {
            let filename = targetURL.lastPathComponent
            guard let digit = telephonyDigit(in: filename) else { continue }
            let targetValues = try targetURL.resourceValues(
                forKeys: [.isRegularFileKey, .isSymbolicLinkKey]
            )
            guard targetValues.isRegularFile == true, targetValues.isSymbolicLink != true else {
                throw DialerThemeError.unsafeTarget
            }
            guard let relativePath = package.imageFiles[String(digit)],
                  isSafeRelativeImagePath(relativePath) else {
                throw DialerThemeError.invalidArchive
            }
            let encodingKey = "\(digit).\(targetURL.pathExtension.lowercased())"
            let data: Data
            if let cached = encodedImages[encodingKey] {
                data = cached
            } else {
                let imageURL = package.packageURL.appendingPathComponent(relativePath)
                let values = try imageURL.resourceValues(
                    forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]
                )
                guard values.isRegularFile == true, values.isSymbolicLink != true,
                      let size = values.fileSize, size <= 16 * 1_024 * 1_024 else {
                    throw DialerThemeError.invalidArchive
                }
                let ext = targetURL.pathExtension.lowercased()
                let utType: UTType? = (ext == "png") ? .png : ((ext == "jpg" || ext == "jpeg") ? .jpeg : nil)
                guard let utType,
                      let encoded = encodeImage(at: imageURL, as: utType, validateBounds: false),
                      encoded.count <= 16 * 1_024 * 1_024 else {
                    throw DialerThemeError.invalidArchive
                }
                data = encoded
                encodedImages[encodingKey] = encoded
            }
            result[filename] = data
            let (nextTotal, overflow) = totalOutputBytes.addingReportingOverflow(Int64(data.count))
            guard !overflow, nextTotal <= maximumBackupBytes else {
                throw DialerThemeError.backupTooLarge
            }
            totalOutputBytes = nextTotal
            coveredDigits.insert(String(digit))
            guard result.count <= 2_048 else { throw DialerThemeError.backupTooLarge }
        }

        guard (0...9).allSatisfy({ coveredDigits.contains(String($0)) }) else {
            throw DialerThemeError.missingSystemAssets
        }
        return result
    }

    private static func encodeImage(at url: URL, as type: UTType, validateBounds: Bool) -> Data? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            return nil
        }
        if validateBounds {
            guard cgImage.width > 0, cgImage.height > 0,
                  cgImage.width <= 4_096, cgImage.height <= 4_096 else {
                return nil
            }
        }
        let out = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(out, type.identifier as CFString, 1, nil) else {
            return nil
        }
        let options: [CFString: Any] = (type == .jpeg) ? [kCGImageDestinationLossyCompressionQuality: 1.0] : [:]
        CGImageDestinationAddImage(dest, cgImage, options as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return out as Data
    }

    private static func imageCandidates(
        in root: URL,
        fileManager: FileManager
    ) throws -> [ImageCandidate] {
        guard let enumerator = fileManager.enumerator(
            at: root,
            includingPropertiesForKeys: [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey],
            options: [.skipsHiddenFiles]
        ) else { throw DialerThemeError.invalidArchive }

        var candidates: [ImageCandidate] = []
        while let url = enumerator.nextObject() as? URL {
            let values = try url.resourceValues(
                forKeys: [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey]
            )
            guard values.isSymbolicLink != true else { throw DialerThemeError.invalidArchive }
            guard values.isDirectory != true,
                  values.isRegularFile == true,
                  supportedImageExtensions.contains(url.pathExtension.lowercased()),
                  let digit = firstDigit(in: url.deletingPathExtension().lastPathComponent) else {
                continue
            }
            let components = url.pathComponents.map { $0.lowercased() }
            let priority = components.contains("_small") ? 0 : (components.contains("_big") ? 2 : 1)
            candidates.append(ImageCandidate(digit: digit, url: url, priority: priority))
        }
        return candidates
    }

    private static func firstDigit(in filename: String) -> String? {
        let normalized = filename
            .replacingOccurrences(of: "--white", with: "", options: .caseInsensitive)
            .replacingOccurrences(of: "-white", with: "", options: .caseInsensitive)
            .replacingOccurrences(of: "@2x", with: "", options: .caseInsensitive)
            .replacingOccurrences(of: "@3x", with: "", options: .caseInsensitive)
        guard let scalar = normalized.unicodeScalars.first(where: { (48...57).contains($0.value) }) else {
            return nil
        }
        return String(scalar)
    }

    private static func isValidPackage(
        _ package: DialerThemePackage,
        fileManager: FileManager
    ) -> Bool {
        guard UUID(uuidString: package.id.uuidString) != nil,
              !package.name.isEmpty,
              (0...9).allSatisfy({ package.imageFiles[String($0)] != nil }) else { return false }
        return package.imageFiles.values.allSatisfy { path in
            guard isSafeRelativeImagePath(path) else { return false }
            let fileURL = package.packageURL.appendingPathComponent(path)
            guard let values = try? fileURL.resourceValues(
                forKeys: [.isRegularFileKey, .isSymbolicLinkKey]
            ) else { return false }
            return values.isRegularFile == true && values.isSymbolicLink != true
                && fileManager.fileExists(atPath: fileURL.path)
        }
    }

    private static func isSafeRelativeImagePath(_ path: String) -> Bool {
        let components = path.split(separator: "/")
        return components.count == 2
            && components[0] == "Images"
            && supportedImageExtensions.contains(URL(fileURLWithPath: path).pathExtension.lowercased())
            && !components.contains("..")
    }

    private static func isSafeAssetFilename(_ filename: String) -> Bool {
        guard filename == URL(fileURLWithPath: filename).lastPathComponent,
              !filename.contains("/"),
              supportedImageExtensions.contains(URL(fileURLWithPath: filename).pathExtension.lowercased()) else {
            return false
        }
        return telephonyDigit(in: filename) != nil
    }

    private static func telephonyDigit(in filename: String) -> Int? {
        let ext = URL(fileURLWithPath: filename).pathExtension.lowercased()
        guard supportedImageExtensions.contains(ext) else { return nil }
        let stem = URL(fileURLWithPath: filename).deletingPathExtension().lastPathComponent
        let suffix: String
        if stem.hasSuffix("--white-bold") {
            suffix = "--white-bold"
        } else if stem.hasSuffix("--white") {
            suffix = "--white"
        } else {
            return nil
        }
        let tokens = stem.dropLast(suffix.count)
            .split(separator: "-", omittingEmptySubsequences: true)
        guard tokens.count >= 2 else { return nil }
        for index in 1..<tokens.count {
            guard tokens[index].count == 1,
                  let scalar = tokens[index].unicodeScalars.first,
                  (48...57).contains(scalar.value) else { continue }
            let localeParts = tokens[..<index]
            guard let first = localeParts.first,
                  (String(first) == "other" || (2...3).contains(first.count)),
                  (String(first) == "other" || first.unicodeScalars.allSatisfy(isASCIILetter)),
                  localeParts.dropFirst().allSatisfy({
                      (2...8).contains($0.count)
                          && $0.unicodeScalars.allSatisfy(isASCIIAlphaNumeric)
                  }) else { continue }
            return Int(String(scalar))
        }
        return nil
    }

    private static func isASCIILetter(_ scalar: Unicode.Scalar) -> Bool {
        (65...90).contains(scalar.value) || (97...122).contains(scalar.value)
    }

    private static func isASCIIAlphaNumeric(_ scalar: Unicode.Scalar) -> Bool {
        isASCIILetter(scalar) || (48...57).contains(scalar.value)
    }

    private static func validateTargetDirectory(
        _ path: String,
        fileManager: FileManager
    ) throws {
        guard path.hasPrefix("/var/mobile/Library/Caches/TelephonyUI-"),
              ["TelephonyUI-8", "TelephonyUI-9", "TelephonyUI-10"].contains(URL(fileURLWithPath: path).lastPathComponent) else {
            throw DialerThemeError.unsafeTarget
        }
        let url = URL(fileURLWithPath: path, isDirectory: true)
        guard fileManager.fileExists(atPath: path) else {
            throw DialerThemeError.targetUnavailable(url.lastPathComponent)
        }
        let values = try url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard values.isDirectory == true, values.isSymbolicLink != true else {
            throw DialerThemeError.unsafeTarget
        }
    }

    private static func cacheDirectory(for version: String) -> String {
        "/var/mobile/Library/Caches/\(version)"
    }
}
