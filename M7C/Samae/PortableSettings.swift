// SPDX-License-Identifier: GPL-3.0-only
// Only editable settings travel between devices. No file paths, app identifiers,
// system backups, or applied-state markers are accepted from the document.
import Foundation

struct StatusPreset: Codable, Identifiable, Equatable {
    let name: String
    let config: StatusBarConfig

    var id: String { name.lowercased() }
}

extension StatusBarConfig {
    /// The menu and the importer share the same set of visible switches.
    static let items: [(String, WritableKeyPath<StatusBarConfig, Bool>)] = [
        ("Carrier name", \.carrierOn), ("Second SIM name", \.secondaryCarrierOn),
        ("Clock text", \.timeOn), ("Battery percentage", \.batteryOn),
        ("Cellular bars", \.gsmOn), ("Second SIM bars", \.secondaryGsmOn),
        ("Wi-Fi bars", \.wifiOn), ("Hide VPN", \.hideVPN),
        ("Hide Location", \.hideLocation), ("Hide Rotation Lock", \.hideRotationLock),
        ("Hide Alarm", \.hideAlarm), ("Hide Silent Bell", \.hideRingerSilence),
        ("Hide Focus", \.hideQuietMode),
    ]

    func validated(archive: Bool) throws -> StatusBarConfig {
        guard (0...100).contains(battery), (0...4).contains(gsmBars),
              (0...4).contains(secondaryGsmBars), (0...3).contains(wifiBars),
              [carrier, secondaryCarrier, time, breadcrumb].allSatisfy({
                  $0.utf8.count <= 1024 && !$0.contains("\0")
              }) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        var value = self
        // Never enable a setting that cannot be reviewed on the destination device.
        value.breadcrumbOn = false
        if !archive {
            value.hideVPN = false
            value.hideLocation = false
            value.hideRotationLock = false
            value.hideAlarm = false
            value.hideRingerSilence = false
            value.hideQuietMode = false
        }
        return value
    }
}

struct PortableSettings: Codable {
    let version: Int
    let status: StatusBarConfig
    let presets: [StatusPreset]
    let preferences: [String: Bool]

    static let byteLimit = 2 * 1024 * 1024

    /// Reject the whole document before changing the user's drafts.
    static func decode(_ data: Data, archive: Bool, allowed: Set<String>) throws -> Self {
        guard data.count <= byteLimit else {
            throw CocoaError(.fileReadTooLarge)
        }
        let settings = try JSONDecoder().decode(Self.self, from: data)
        guard settings.version == 1 else {
            throw CocoaError(.fileReadUnknown)
        }
        return Self(
            version: 1, status: try settings.status.validated(archive: archive),
            presets: try validated(settings.presets, archive: archive),
            preferences: settings.preferences.filter { allowed.contains($0.key) }
        )
    }

    static func validated(_ presets: [StatusPreset], archive: Bool) throws -> [StatusPreset] {
        var names = Set<String>()
        return try presets.map { preset in
            let name = preset.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty, name.count <= 48, names.insert(name.lowercased()).inserted else {
                throw CocoaError(.fileReadCorruptFile)
            }
            return StatusPreset(name: name, config: try preset.config.validated(archive: archive))
        }
    }
}
