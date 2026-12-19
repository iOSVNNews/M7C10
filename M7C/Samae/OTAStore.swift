// SPDX-License-Identifier: GPL-3.0-only
//
//  OTAStore.swift
//  Blocks or restores iOS over-the-air software updates.
//
//  Two layers, applied together:
//    1) Preference plists (always available through Hotd0g):
//         /var/mobile/Library/Preferences/com.apple.softwareupdateservicesd.plist
//         /var/mobile/Library/Preferences/com.apple.MobileSoftwareUpdate.plist
//       The SUQueryCustomerBuilds key is set to NO when blocking and removed
//       when restoring. iOS checks this before contacting the catalog.
//    2) MobileGestalt internal flags (only on iOS 26.0 – 27.3 beta 1):
//         LBJfwOEzExRxzlAnSuI7eg, EqrsVvjcYDdxHBiQmGhAWw, Oji6HRoPi7rH7HPdWVakuw
//       These mark the device as "internal", which makes iOS query internal
//       Apple catalogs that don't ship signed OTAs — the strongest block
//       Samae can do without a kexploit.
//
//  Based on the public-domain disable logic in rooootdev/lara (ota.m).
//

import Foundation

enum OTAStore {
    static let suQueryCustomerBuilds = "SUQueryCustomerBuilds"
    static let otaPrefs: [PlistDomain] = [.softwareUpdateServices, .mobileSoftwareUpdate]
    static let mgInternalKeys: [String] = [
        MobileGestalt.intStorage,
        MobileGestalt.intInstall,
        MobileGestalt.internalSettings,
    ]

    /// True when BOTH preference plists currently have SUQueryCustomerBuilds=NO.
    static var isPrefsBlocked: Bool {
        otaPrefs.allSatisfy {
            (PlistStore.shared.value(forKey: suQueryCustomerBuilds, domain: $0) as? NSNumber)?.boolValue == false
        }
    }

    /// True when all three MobileGestalt internal flags are set in CacheExtra.
    static var isGestaltBlocked: Bool {
        let extra = MobileGestaltStore.cacheExtra()
        return mgInternalKeys.allSatisfy { (extra[$0] as? NSNumber)?.intValue == 1 }
    }

    /// Apply the OTA block. Writes the two prefs plists, and when
    /// `useGestalt` is true also sets the three MobileGestalt internal flags.
    /// Returns (prefsWritten, gestaltWritten). Throws on fatal IO failure.
    static func block(useGestalt: Bool, log: @escaping (String) -> Void) throws -> (Bool, Bool) {
        var prefsOK = true
        for domain in otaPrefs {
            do {
                let reverted = try PlistStore.shared.write(
                    domain, changes: [suQueryCustomerBuilds: NSNumber(value: false)], log: log)
                if reverted { prefsOK = false }
            } catch { prefsOK = false; log("prefs \(domain.rawValue): \(error)") }
        }
        var mgOK = false
        if useGestalt && MGCompat.isSupported {
            let set: [String: Any] = Dictionary(uniqueKeysWithValues: mgInternalKeys.map { ($0, NSNumber(value: 1)) })
            mgOK = try MobileGestaltStore.apply(set: set, remove: [], log: log)
        }
        return (prefsOK, mgOK)
    }

    /// Clear the OTA block. Removes SUQueryCustomerBuilds from both prefs, and
    /// when `useGestalt` is true removes the three MobileGestalt internal flags.
    static func unblock(useGestalt: Bool, log: @escaping (String) -> Void) throws -> (Bool, Bool) {
        var prefsOK = true
        for domain in otaPrefs {
            do {
                let reverted = try PlistStore.shared.write(
                    domain, changes: [suQueryCustomerBuilds: nil as Any?], log: log)
                if reverted { prefsOK = false }
            } catch { prefsOK = false; log("prefs \(domain.rawValue): \(error)") }
        }
        var mgOK = false
        if useGestalt && MGCompat.isSupported {
            mgOK = try MobileGestaltStore.apply(set: [:], remove: Set(mgInternalKeys), log: log)
        }
        return (prefsOK, mgOK)
    }
}
