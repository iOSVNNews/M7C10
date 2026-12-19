// SPDX-License-Identifier: GPL-3.0-only
//
//  AppIconView.swift
//  App icons by bundle ID, looked up from the public App Store API and cached
//  on disk. Apps not on the store (sideloaded) fall back to a letter avatar.
//

import SwiftUI
import UIKit

enum IconStore {
    private static let missKey = "samaeIconMisses"
    private static let retryAfter: TimeInterval = 3 * 24 * 3600

    static let directory: URL = {
        let url = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("AppIcons", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }()

    private static func file(_ id: String) -> URL {
        directory.appendingPathComponent(id.replacingOccurrences(of: "/", with: "_") + ".png")
    }

    static func cached(_ id: String) -> UIImage? {
        UIImage(contentsOfFile: file(id).path)
    }

    static func recentlyMissed(_ id: String) -> Bool {
        guard let misses = UserDefaults.standard.dictionary(forKey: missKey) as? [String: Double],
              let when = misses[id] else { return false }
        return Date().timeIntervalSince1970 - when < retryAfter
    }

    static func markMissed(_ id: String) {
        var misses = UserDefaults.standard.dictionary(forKey: missKey) as? [String: Double] ?? [:]
        misses[id] = Date().timeIntervalSince1970
        UserDefaults.standard.set(misses, forKey: missKey)
    }

    private struct Lookup: Decodable {
        struct Item: Decodable {
            let bundleId: String?
            let artworkUrl512: String?
            let artworkUrl100: String?
            let artworkUrl60: String?
        }
        let results: [Item]
    }

    private static var storefronts: [String] {
        var list: [String] = []
        if let region = Locale.current.region?.identifier.lowercased() { list.append(region) }
        if !list.contains("us") { list.append("us") }
        return list
    }

    /// Looks the bundle ID up in the App Store and downloads a 180 px icon.
    static func fetch(_ id: String) async -> UIImage? {
        let session = URLSession.shared
        for country in storefronts {
            var components = URLComponents(string: "https://itunes.apple.com/lookup")!
            components.queryItems = [
                URLQueryItem(name: "bundleId", value: id),
                URLQueryItem(name: "country", value: country),
                URLQueryItem(name: "entity", value: "software"),
            ]
            guard let url = components.url,
                  let (data, _) = try? await session.data(from: url),
                  let item = (try? JSONDecoder().decode(Lookup.self, from: data))?.results
                    .first(where: { $0.bundleId == nil || $0.bundleId?.caseInsensitiveCompare(id) == .orderedSame }),
                  var artwork = item.artworkUrl512 ?? item.artworkUrl100 ?? item.artworkUrl60
            else { continue }
            if let range = artwork.range(of: #"\d+x\d+bb\.(jpg|png)$"#, options: .regularExpression) {
                artwork.replaceSubrange(range, with: "180x180bb.png")
            }
            guard let imageURL = URL(string: artwork),
                  let (imageData, _) = try? await session.data(from: imageURL),
                  let image = UIImage(data: imageData) else { continue }
            if let png = image.pngData() { try? png.write(to: file(id), options: .atomic) }
            return image
        }
        return nil
    }
}

/// Square app icon for a bundle ID, with a colored letter avatar while/if the
/// store lookup has no match.
struct AppIconView: View {
    let bundleID: String
    let name: String
    var size: CGFloat = 36

    @State private var image: UIImage?

    private var letter: String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return String(trimmed.first ?? bundleID.first ?? "?").uppercased()
    }

    private var tint: Color {
        let palette: [Color] = [.blue, .teal, .indigo, .purple, .pink, .orange, .green, .cyan]
        var hash = 5381
        for b in bundleID.utf8 { hash = (hash &* 33) ^ Int(b) }
        return palette[abs(hash) % palette.count]
    }

    private var corner: CGFloat { size * 0.225 }

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                RoundedRectangle(cornerRadius: corner, style: .continuous)
                    .fill(tint.gradient)
                    .overlay(
                        Text(letter)
                            .font(.system(size: size * 0.46, weight: .semibold, design: .rounded))
                            .foregroundStyle(.white)
                    )
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: corner, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
        )
        .task(id: bundleID) {
            image = nil
            if let hit = IconStore.cached(bundleID) { image = hit; return }
            guard bundleID.contains("."), !IconStore.recentlyMissed(bundleID) else { return }
            if let fetched = await IconStore.fetch(bundleID) { image = fetched }
            else { IconStore.markMissed(bundleID) }
        }
    }
}
