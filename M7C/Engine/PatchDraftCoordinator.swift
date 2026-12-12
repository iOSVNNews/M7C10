import Combine
import Foundation

struct PatchDraftRequest: Identifiable {
    let id = UUID()
    let draft: PatchProjectDraft
}

enum PatchImportSource: Equatable {
    case file(URL)
    case remote(URL)
    case inlineData(Data)
    case invalid
}

enum PatchImportRoute {
    static let urlScheme = "threeoneosfive"
    static let shareCodePrefix = "3105:"
    private static let packageMagic = Data("3105PATCH\0".utf8)

    static func resolve(_ incomingURL: URL) -> PatchImportSource {
        if incomingURL.isFileURL {
            return incomingURL.pathExtension.lowercased() == "3105"
                ? .file(incomingURL)
                : .invalid
        }

        if validatedRemoteURL(incomingURL) != nil {
            return .remote(incomingURL)
        }

        guard incomingURL.scheme?.lowercased() == urlScheme,
              incomingURL.host?.lowercased() == "import",
              let components = URLComponents(url: incomingURL, resolvingAgainstBaseURL: false) else {
            return .invalid
        }
        if let rawRemoteURL = components.queryItems?.first(where: { $0.name == "url" })?.value,
           let remoteURL = URL(string: rawRemoteURL),
           validatedRemoteURL(remoteURL) != nil {
            return .remote(remoteURL)
        }
        if let rawCode = components.queryItems?.first(where: { $0.name == "code" || $0.name == "share" })?.value,
           let data = decodeShareCode(rawCode) {
            return .inlineData(data)
        }
        return .invalid
    }

    static func resolveShareInput(_ rawText: String) -> PatchImportSource {
        let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .invalid }

        if let data = decodeShareCode(trimmed) {
            return .inlineData(data)
        }
        if let url = URL(string: trimmed) {
            return resolve(url)
        }
        return .invalid
    }

    static func shareCode(for data: Data) throws -> String {
        guard data.starts(with: packageMagic) else {
            throw PatchPackageError.unsupportedFormat
        }
        guard data.count <= PatchPackageLimits.maximumShareCodeBytes else {
            throw PatchPackageError.shareCodeTooLarge
        }
        return shareCodePrefix + data.base64EncodedString()
    }

    static func decodeShareCode(_ rawText: String) -> Data? {
        var token = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty else { return nil }
        if token.lowercased().hasPrefix(shareCodePrefix) {
            token = String(token.dropFirst(shareCodePrefix.count))
        }
        token = token
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
            .components(separatedBy: .whitespacesAndNewlines)
            .joined()
        let remainder = token.count % 4
        if remainder != 0 {
            token.append(String(repeating: "=", count: 4 - remainder))
        }
        guard let data = Data(base64Encoded: token, options: [.ignoreUnknownCharacters]),
              data.starts(with: packageMagic) else {
            return nil
        }
        return data
    }

    static func validatedRemoteURL(_ url: URL) -> URL? {
        guard url.scheme?.lowercased() == "https",
              url.host != nil,
              url.user == nil,
              url.password == nil else {
            return nil
        }
        return url
    }
}

struct PatchImportRequest: Identifiable, Equatable {
    let id = UUID()
    let source: PatchImportSource
}

@MainActor
final class PatchDraftCoordinator: ObservableObject {
    @Published var request: PatchDraftRequest?
    @Published var importRequest: PatchImportRequest?

    func present(_ draft: PatchProjectDraft) {
        request = PatchDraftRequest(draft: draft)
    }

    func clear() {
        request = nil
    }

    func presentImport(_ url: URL) {
        importRequest = PatchImportRequest(source: PatchImportRoute.resolve(url))
    }

    func presentImportData(_ data: Data) {
        importRequest = PatchImportRequest(source: .inlineData(data))
    }

    func clearImport() {
        importRequest = nil
    }
}
