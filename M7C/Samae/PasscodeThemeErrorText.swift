// SPDX-License-Identifier: GPL-3.0-only
import Foundation

enum PasscodeThemeErrorText {
    static let operationKey = "PasscodeThemeOperation"

    static func message(_ error: Error) -> String {
        if let error = error as? LocalizedError, let description = error.errorDescription {
            return description
        }
        let failure = error as NSError
        let summary: String
        if (failure.domain == NSCocoaErrorDomain && [NSFileReadNoPermissionError, NSFileWriteNoPermissionError].contains(failure.code))
            || (failure.domain == NSPOSIXErrorDomain && [1, 13].contains(failure.code)) {
            summary = "Permission to access the theme file was denied."
        } else if failure.domain == NSCocoaErrorDomain && failure.code == NSFileReadNoSuchFileError {
            summary = "The selected theme file could not be found."
        } else {
            summary = "Passcode theme operation failed."
        }
        var lines = [summary, "Error: \(failure.domain) (\(failure.code))."]
        if let operation = failure.userInfo[operationKey] as? String, !operation.isEmpty {
            lines.append("Operation: " + String(operation.prefix(64)))
        }
        if let path = failure.userInfo[NSFilePathErrorKey] as? String {
            lines.append("File: " + String(path.prefix(512)))
        } else if let url = failure.userInfo["NSURL"] as? URL {
            lines.append("File: " + String((url.isFileURL ? url.path : url.lastPathComponent).prefix(512)))
        }
        if let underlying = failure.userInfo[NSUnderlyingErrorKey] as? NSError {
            lines.append("Underlying error: \(underlying.domain) (\(underlying.code)).")
        }
        return lines.joined(separator: "\n")
    }
}
