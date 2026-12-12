//
//  AppleWalletService.swift
//  M7C10
//
//  Manages custom Apple Wallet card artwork/pass.json overrides and deploys
//  them to /var/mobile/Library/Passes/Cards via AirLift.
//
//  GPL-3.0-or-later.
//

import Foundation

struct AppleWalletCard: Identifiable, Codable, Equatable {
    var id: String
    var name: String
    var enabled: Bool = true
    var frontFaceImageData: Data?
    var placeHolderImageData: Data?
    var previewImageData: Data?
    var backgroundImageData: Data?
    var useRetina: Bool = true
    var passJSONData: Data?

    var hasAnyImage: Bool {
        frontFaceImageData != nil
            || placeHolderImageData != nil
            || previewImageData != nil
            || backgroundImageData != nil
    }

    var primaryAccountSuffix: String? {
        guard let data = passJSONData,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        return json["primaryAccountSuffix"] as? String
    }

    mutating func setPrimaryAccountSuffix(_ suffix: String) {
        let baseData = passJSONData ?? Data("{}".utf8)
        var json = (try? JSONSerialization.jsonObject(with: baseData) as? [String: Any]) ?? [:]
        if suffix.isEmpty {
            json.removeValue(forKey: "primaryAccountSuffix")
        } else {
            json["primaryAccountSuffix"] = suffix
        }
        if let updated = try? JSONSerialization.data(withJSONObject: json, options: [.prettyPrinted, .sortedKeys]) {
            passJSONData = updated
        }
    }

    static func defaultCard() -> AppleWalletCard {
        AppleWalletCard(
            id: "DEFAULT_CARD_ID",
            name: "Default Card",
            enabled: true
        )
    }
}

final class AppleWalletStore {
    static let shared = AppleWalletStore()

    private let fileManager: FileManager
    let storageURL: URL

    init(
        fileManager: FileManager = .default,
        storageURL: URL? = nil
    ) {
        self.fileManager = fileManager
        self.storageURL = storageURL ?? AirliftTransportManager.airliftSupportURL
            .appendingPathComponent("AppleWallet/cards.json")
    }

    func loadCards() -> [AppleWalletCard] {
        guard let data = try? Data(contentsOf: storageURL),
              let decoded = try? JSONDecoder().decode([AppleWalletCard].self, from: data) else {
            return []
        }
        return decoded
    }

    func saveCards(_ cards: [AppleWalletCard]) throws {
        try fileManager.createDirectory(at: storageURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoded = try JSONEncoder().encode(cards)
        try encoded.write(to: storageURL, options: .atomic)
    }

    @discardableResult
    func upsertCard(_ card: AppleWalletCard) throws -> [AppleWalletCard] {
        var cards = loadCards()
        let cleanedID = card.id.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanedID.isEmpty else {
            throw AirliftServiceError.validationFailed(AppLanguage.current.text("m7c.airlift.err.card_id_required"))
        }
        var updated = card
        updated.id = cleanedID
        if let index = cards.firstIndex(where: { $0.id == cleanedID }) {
            cards[index] = updated
        } else {
            cards.append(updated)
        }
        try saveCards(cards)
        return cards
    }

    @discardableResult
    func deleteCard(id: String) throws -> [AppleWalletCard] {
        var cards = loadCards()
        cards.removeAll { $0.id == id }
        try saveCards(cards)
        return cards
    }

    func importCardArchive(from archiveURL: URL, cardID: String, cardName: String) throws -> AppleWalletCard {
        let trimmedID = cardID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedID.isEmpty, AppleWalletService.isValidCardIdentifier(trimmedID) else {
            throw AirliftServiceError.unsafePath(cardID)
        }
        let accessed = archiveURL.startAccessingSecurityScopedResource()
        defer {
            if accessed { archiveURL.stopAccessingSecurityScopedResource() }
        }

        let staging = fileManager.temporaryDirectory.appendingPathComponent("WalletImport_\(UUID().uuidString)", isDirectory: true)
        try fileManager.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: staging) }

        _ = try SecureZIPArchive.extract(
            archiveURL: archiveURL,
            destinationURL: staging,
            limits: .wallpaper,
            fileManager: fileManager
        )

        let items = (try? fileManager.contentsOfDirectory(at: staging, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])) ?? []
        let contentRoot: URL
        if items.count == 1,
           (try? items[0].resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
            contentRoot = items[0]
        } else {
            contentRoot = staging
        }

        let resolvedName = cardName.trimmingCharacters(in: .whitespacesAndNewlines)
        var card = AppleWalletCard(
            id: trimmedID,
            name: resolvedName.isEmpty ? "Card \(trimmedID.prefix(8))" : resolvedName
        )
        var importedCount = 0

        if let data = try? Data(contentsOf: contentRoot.appendingPathComponent("FrontFace")) {
            card.frontFaceImageData = data; importedCount += 1
        }
        if let data = try? Data(contentsOf: contentRoot.appendingPathComponent("PlaceHolder")) {
            card.placeHolderImageData = data; importedCount += 1
        }
        if let data = try? Data(contentsOf: contentRoot.appendingPathComponent("Preview")) {
            card.previewImageData = data; importedCount += 1
        }
        if let data = try? Data(contentsOf: contentRoot.appendingPathComponent("cardBackgroundCombined@2x.png")) {
            card.useRetina = false
            card.backgroundImageData = data
            importedCount += 1
        }
        if let data = try? Data(contentsOf: contentRoot.appendingPathComponent("cardBackgroundCombined@3x.png")) {
            card.useRetina = true
            card.backgroundImageData = data
            importedCount += 1
        }
        if let data = try? Data(contentsOf: contentRoot.appendingPathComponent("pass.json")) {
            card.passJSONData = data
            importedCount += 1
        }

        guard importedCount > 0 else {
            throw AirliftServiceError.validationFailed(AppLanguage.current.text("m7c.airlift.err.no_wallet_assets"))
        }
        return card
    }
}

enum AppleWalletService {
    static let targetParentDirectory = "/var/mobile/Library/Passes"
    static let targetFolderName = "Cards"

    static func isValidCardIdentifier(_ id: String) -> Bool {
        let trimmed = id.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              !trimmed.contains("/"),
              !trimmed.contains("\\"),
              !trimmed.contains("..") else {
            return false
        }
        return true
    }

    static func extractCardID(fromSyslogLine line: String) -> String? {
        if let uuid = regexMatch("[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}", in: line) {
            return uuid
        }
        if let token = regexMatch("(?:Card\\s*ID|Unique\\s*ID|SecureElementPass|DPAN)[^0-9A-Fa-f]{0,24}([0-9A-Fa-f]{8,})", in: line, group: 1) {
            return token
        }
        if let dpan = regexMatch("DPAN[:\\s]*([0-9]{8,})", in: line, group: 1) {
            return dpan
        }
        return nil
    }

    private static func regexMatch(_ pattern: String, in text: String, group: Int = 0) -> String? {
        guard let re = try? NSRegularExpression(pattern: pattern, options: []) else { return nil }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        guard let match = re.firstMatch(in: text, options: [], range: range),
              let capture = Range(match.range(at: group), in: text) else {
            return nil
        }
        return String(text[capture])
    }

    static func stageCards(
        _ cards: [AppleWalletCard],
        into stageURL: URL,
        resourcesDirectory: URL? = AirliftTransportManager.bundledResourcesURL,
        fileManager: FileManager = .default
    ) throws -> Int {
        let enabledCards = cards.filter(\.enabled)
        guard !enabledCards.isEmpty else {
            throw AirliftServiceError.validationFailed(AppLanguage.current.text("m7c.airlift.err.no_enabled_cards"))
        }

        try fileManager.createDirectory(at: stageURL, withIntermediateDirectories: true)

        let fallbackFront = resourcesDirectory.flatMap { try? Data(contentsOf: $0.appendingPathComponent("FrontFace")) }
        let fallbackHolder = resourcesDirectory.flatMap { try? Data(contentsOf: $0.appendingPathComponent("PlaceHolder")) }
        let fallbackPreview = resourcesDirectory.flatMap { try? Data(contentsOf: $0.appendingPathComponent("Preview")) }

        var stagedCount = 0
        for card in enabledCards {
            guard isValidCardIdentifier(card.id) else {
                throw AirliftServiceError.unsafePath(card.id)
            }
            let cardDir = stageURL.appendingPathComponent(card.id, isDirectory: true)
            try fileManager.createDirectory(at: cardDir, withIntermediateDirectories: true)

            if let front = card.frontFaceImageData ?? fallbackFront {
                try front.write(to: cardDir.appendingPathComponent("FrontFace"), options: .atomic)
            }
            if let holder = card.placeHolderImageData ?? fallbackHolder {
                try holder.write(to: cardDir.appendingPathComponent("PlaceHolder"), options: .atomic)
            }
            if let preview = card.previewImageData ?? fallbackPreview {
                try preview.write(to: cardDir.appendingPathComponent("Preview"), options: .atomic)
            }
            if let bg = card.backgroundImageData {
                let filename = card.useRetina ? "cardBackgroundCombined@3x.png" : "cardBackgroundCombined@2x.png"
                try bg.write(to: cardDir.appendingPathComponent(filename), options: .atomic)
            }
            if let passJSON = card.passJSONData {
                try passJSON.write(to: cardDir.appendingPathComponent("pass.json"), options: .atomic)
            }
            stagedCount += 1
        }
        return stagedCount
    }

    static func applyCards(
        _ cards: [AppleWalletCard],
        transport: AirliftTransportManager = .shared,
        client: AirliftClientProtocol = BridgeAirliftClient.shared,
        log: ((String) -> Void)? = nil
    ) throws {
        let session = try transport.prepareSession(client: client)
        let stageRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("M7C_WalletStage_\(UUID().uuidString)", isDirectory: true)
        let cardsDir = stageRoot.appendingPathComponent(targetFolderName, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: stageRoot) }

        let count = try stageCards(cards, into: cardsDir)
        log?("[Wallet] Staged \(count) card(s) via \(session.transportLabel)")
        try client.injectFolder(
            pairingPath: session.pairingFileURL.path,
            folderPath: cardsDir.path,
            targetParentDir: targetParentDirectory,
            destName: targetFolderName,
            log: log
        )
        m7c_log("airlift: applied \(count) Apple Wallet card(s)")
    }

    static func scanCardID(
        timeout: TimeInterval = 45,
        transport: AirliftTransportManager = .shared,
        client: AirliftClientProtocol = BridgeAirliftClient.shared
    ) async throws -> String {
        let session = try transport.prepareSession(client: client)

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let stateLock = NSLock()
                var resumed = false

                func finish(_ result: Result<String, Error>) {
                    stateLock.lock()
                    defer { stateLock.unlock() }
                    guard !resumed else { return }
                    resumed = true
                    client.stopSyslogStream()
                    continuation.resume(with: result)
                }

                DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
                    finish(.failure(AirliftServiceError.validationFailed("\(AppLanguage.current.text("m7c.airlift.err.scan_timeout")) (\(Int(timeout))s).")))
                }

                DispatchQueue.global(qos: .userInitiated).async {
                    do {
                        try client.startSyslogStream(pairingPath: session.pairingFileURL.path) { line in
                            if line.localizedCaseInsensitiveContains("passd")
                                || line.localizedCaseInsensitiveContains("Cards")
                                || line.localizedCaseInsensitiveContains("SecureElementPass") {
                                if let cardID = extractCardID(fromSyslogLine: line) {
                                    finish(.success(cardID))
                                }
                            }
                        }
                        finish(.failure(AirliftServiceError.validationFailed(AppLanguage.current.text("m7c.airlift.err.syslog_ended"))))
                    } catch {
                        finish(.failure(error))
                    }
                }
            }
        } onCancel: {
            client.stopSyslogStream()
        }
    }
}
