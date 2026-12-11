//
//  MobileGestaltLayout.swift
//  M7C10
//
//  Runtime MobileGestalt CacheData slot resolver & CacheExtra value codec
//  (adapted from EnsWilde MGCacheLayout.swift & ManualCacheExtraEditor.swift).
//  GPL-3.0-or-later.
//

import Foundation
import CoreFoundation

enum MGWellKnownKey {
    static let greenTea = "iyfxmLogGVIaH7aEgqwcIA"
    static let notGreenTea = "4snMZS8LJkSctKypt2m+xA"
    static let wapi = "hiHut/WR+B9Lx/vd0WyeNg"

    static let dynamicIsland = "YlEtTtHlNesRBMal1CqRaA"
    static let aod = "2OOJf1VhaM7NxfRok3HbWQ"
    static let aoTime = "j8/Omm6s1lsmTDFsXjsBfA"
    static let aodVibrancy = "ykpu7qyhqFweVMKtxNylWA"
    static let liquidGlassLowPower = "SAGvsp6O6kAQ4fEfDJpC4Q"
    static let chargeLimit = "37NVydb//GP/GrhuTN+exg"
    static let bootChime = "QHxt+hGLaBPbQJbXiUJX3w"
    static let tapToWake = "yZf3GTRMGTuwSV/lD7Cagw"
    static let stageManager = "qeaj75wk3HF4DwQ8qbIi7g"
    static let appleIntelligence = "A62OafQ85EJAiiqKn4agtg"
    static let photosCleanUp = "XNCjqOupLM/S8fNyxRNQTA"
    static let handwritingSynthesis = "YgYIIViDt1kgzyIsIV61vA"
    static let audioMix = "aVL5GE3tx0LSCI/ErfrJGA"
    static let responsiveShutter = "gQDt76Te0SPw7N8oTLrBFw"
    static let hypertensionNotifications = "4fh9efw4o1yaFqkXNCXoeA"
    static let shutterRelaxation = "P4ZJVy/zYuLy4ejRKP+0DA"
    static let shutterKeyboardMutePreserve = "bGUN8lS6sYzy3xhePubp8A"
    static let shutterLegacyMutePreserve = "Bim3FC83Te8QX1kfSpqYKQ"
    static let legacyBatteryInfo = "Rq0MF/w+gXM66Ii4fkWOzg"
    static let legacyDynamicEndOfCharge = "nfR1IphTGCaoFNu3NrCtWQ"
    static let usBloodOxygen = "E4vGMChwcVRKD8hMVxnRvg"

    // CacheExtra keys
    static let artworkDeviceSubType = "oPeik/9e8lQWMszEjbPzng"
    static let productType = "h9jDsbgj7xIVeIQ8S3/X3Q"
    static let regionCode = "h63QSdBCiT/z0WU6rdQv6Q"
    static let regionInfo = "zHeENZu+wbg7PUprwNwBWg"
    static let regionSysconfig = "yK+xavymRGZ3xWc1tb8XDg"
    static let regModelNumber = "97JDvERpVwO+GHtthIh7hA"
    static let modelNameOuter1 = "Z/dqyWS6OZTRy10UcmUAhw"
    static let modelNameOuter2 = "bbtR9jQx50Fv5Af/affNtA"

    static let optionalCacheDataKeys: Set<String> = [
        dynamicIsland, aod, aoTime, aodVibrancy, liquidGlassLowPower,
        chargeLimit, bootChime, tapToWake, stageManager,
        appleIntelligence, photosCleanUp, handwritingSynthesis,
        audioMix, responsiveShutter, hypertensionNotifications,
        shutterRelaxation, shutterKeyboardMutePreserve, shutterLegacyMutePreserve,
        legacyBatteryInfo, legacyDynamicEndOfCharge, usBloodOxygen
    ]
}

enum MGCacheLayoutError: LocalizedError, Equatable {
    case libraryUnavailable(String)
    case malformedImage(String)
    case uuidNotFound
    case ambiguousUUID(Int)
    case descriptorTableNotFound
    case sparseDescriptorTable(Int, Int)
    case invalidTargetDescriptor(String)
    case plistMismatch(String)
    case slotInvalid(String)

    var errorDescription: String? {
        switch self {
        case .libraryUnavailable(let detail): return detail
        case .malformedImage(let detail): return detail
        case .uuidNotFound: return "Could not locate CacheUUID in libMobileGestalt.dylib."
        case .ambiguousUUID(let count): return "Ambiguous CacheUUID candidates (\(count)) in libMobileGestalt.dylib."
        case .descriptorTableNotFound: return "Could not locate MobileGestalt descriptor table."
        case .sparseDescriptorTable(let found, let total):
            return "Sparse descriptor table (\(found)/\(total)); refusing to patch."
        case .invalidTargetDescriptor(let detail): return detail
        case .plistMismatch(let detail): return detail
        case .slotInvalid(let detail): return detail
        }
    }
}

struct MGCacheDataLayout: Equatable, Sendable {
    let uuid: String
    let slotCount: Int
    let greenTeaIndex: Int
    let notGreenTeaIndex: Int
    let wapiIndex: Int?
    let featureSlotIndices: [String: Int]

    var byteCount: Int { slotCount * 9 }

    func slotIndex(forKey key: String) -> Int? {
        if key == MGWellKnownKey.greenTea { return greenTeaIndex }
        if key == MGWellKnownKey.notGreenTea { return notGreenTeaIndex }
        if key == MGWellKnownKey.wapi { return wapiIndex }
        return featureSlotIndices[key]
    }

    func validityOffset(for slotIndex: Int) -> Int {
        slotCount * 8 + slotIndex
    }

    static func resolveFromLoadedLibrary() -> Result<MGCacheDataLayout, MGCacheLayoutError> {
        guard let image = m7c_copy_mobilegestalt_image() as? [String: Any] else {
            return .failure(.libraryUnavailable("libMobileGestalt.dylib image unavailable on this platform."))
        }
        return scan(image: image)
    }

    static func scan(image: [String: Any]) -> Result<MGCacheDataLayout, MGCacheLayoutError> {
        guard let strings = image["strings"] as? Data,
              let addressNum = image["stringAddress"] as? NSNumber,
              let constants = image["constants"] as? [Data] else {
            return .failure(.malformedImage("Missing __cstring or __const section."))
        }
        let extraUUIDs = (image["cfUUIDs"] as? [String]) ?? []
        return scan(strings: strings, stringAddress: addressNum.uint64Value, constants: constants, extraUUIDs: extraUUIDs)
    }

    static func scan(
        strings: Data,
        stringAddress: UInt64,
        constants: [Data],
        extraUUIDs: [String] = []
    ) -> Result<MGCacheDataLayout, MGCacheLayoutError> {
        guard !strings.isEmpty,
              strings.count <= 32 * 1024 * 1024,
              stringAddress > 0,
              stringAddress <= UInt64.max - UInt64(strings.count),
              !constants.isEmpty,
              constants.count <= 8,
              constants.allSatisfy({ $0.count <= 32 * 1024 * 1024 }) else {
            return .failure(.malformedImage("Abnormal MobileGestalt section range."))
        }

        var hashByAddress: [UInt64: String] = [:]
        var discoveredUUIDs = Set<String>()

        for u in extraUUIDs where u.count == 36 {
            if let parsed = UUID(uuidString: u) {
                discoveredUUIDs.insert(parsed.uuidString.uppercased())
            }
        }

        strings.withUnsafeBytes { rawBuf in
            guard let base = rawBuf.bindMemory(to: UInt8.self).baseAddress else { return }
            let count = rawBuf.count
            var tokenStart = 0
            for idx in 0..<count where base[idx] == 0 {
                let len = idx - tokenStart
                if len == 22 {
                    var valid = true
                    for k in tokenStart..<idx {
                        let b = base[k]
                        if !((65...90).contains(b) || (97...122).contains(b) || (48...57).contains(b) || b == 43 || b == 47) {
                            valid = false
                            break
                        }
                    }
                    if valid {
                        let slice = UnsafeBufferPointer(start: base.advanced(by: tokenStart), count: 22)
                        hashByAddress[stringAddress + UInt64(tokenStart)] = String(decoding: slice, as: UTF8.self)
                    }
                } else if len == 36 {
                    let slice = UnsafeBufferPointer(start: base.advanced(by: tokenStart), count: 36)
                    if let text = String(bytes: slice, encoding: .utf8),
                       let parsed = UUID(uuidString: text) {
                        discoveredUUIDs.insert(parsed.uuidString.uppercased())
                    }
                }
                tokenStart = idx + 1
            }
        }

        guard !discoveredUUIDs.isEmpty else { return .failure(.uuidNotFound) }
        guard discoveredUUIDs.count == 1, let resolvedUUID = discoveredUUIDs.first else {
            return .failure(.ambiguousUUID(discoveredUUIDs.count))
        }

        var positiveIndices = Set<Int>()
        var targetIndices: [String: Set<Int>] = [:]
        var targetAlignments: [String: Set<String>] = [:]
        let requiredKeys: Set<String> = [MGWellKnownKey.greenTea, MGWellKnownKey.notGreenTea, MGWellKnownKey.wapi]

        for (secID, secData) in constants.enumerated() where secData.count >= 64 {
            let err: MGCacheLayoutError? = secData.withUnsafeBytes { raw in
                for off in stride(from: 0, through: secData.count - 64, by: 8) {
                    let rawPtr = readUInt64LE(raw, offset: off)
                    let canonicalPtr = rawPtr & 0x0000_7FFF_FFFF_FFFF
                    guard let key = hashByAddress[canonicalPtr] else { continue }

                    let slotIdx = Int(readInt16LE(raw, offset: off + 0x3A))
                    let queryType = readUInt32LE(raw, offset: off + 0x3C)
                    guard (-1..<16384).contains(slotIdx), (1...11).contains(queryType) else { continue }

                    if slotIdx >= 0 { positiveIndices.insert(slotIdx) }

                    if requiredKeys.contains(key) {
                        guard queryType == 11, slotIdx >= 0 else {
                            return .invalidTargetDescriptor("Key \(key) has unexpected type \(queryType) or slot \(slotIdx).")
                        }
                        targetIndices[key, default: []].insert(slotIdx)
                        targetAlignments[key, default: []].insert("\(secID):\(off % 64)")
                    } else if MGWellKnownKey.optionalCacheDataKeys.contains(key), queryType == 11, slotIdx >= 0 {
                        targetIndices[key, default: []].insert(slotIdx)
                        targetAlignments[key, default: []].insert("\(secID):\(off % 64)")
                    }
                }
                return nil
            }
            if let err { return .failure(err) }
        }

        guard let maxSlotIndex = positiveIndices.max(), maxSlotIndex >= 1 else {
            return .failure(.descriptorTableNotFound)
        }
        let slotCount = maxSlotIndex + 1
        guard positiveIndices.count > slotCount / 2 else {
            return .failure(.sparseDescriptorTable(positiveIndices.count, slotCount))
        }

        guard let gtSet = targetIndices[MGWellKnownKey.greenTea], gtSet.count == 1, let gtIdx = gtSet.first,
              let ngtSet = targetIndices[MGWellKnownKey.notGreenTea], ngtSet.count == 1, let ngtIdx = ngtSet.first,
              gtIdx != ngtIdx,
              (0..<slotCount).contains(gtIdx), (0..<slotCount).contains(ngtIdx),
              let gtAlign = targetAlignments[MGWellKnownKey.greenTea], gtAlign.count == 1,
              gtAlign == targetAlignments[MGWellKnownKey.notGreenTea] else {
            return .failure(.invalidTargetDescriptor("Failed to uniquely resolve green-tea / not-green-tea slots."))
        }

        var resolvedWapiIdx: Int?
        if let wapiSet = targetIndices[MGWellKnownKey.wapi] {
            guard wapiSet.count == 1, let wIdx = wapiSet.first,
                  (0..<slotCount).contains(wIdx),
                  wIdx != gtIdx, wIdx != ngtIdx,
                  targetAlignments[MGWellKnownKey.wapi] == gtAlign else {
                return .failure(.invalidTargetDescriptor("Failed to uniquely resolve wapi slot."))
            }
            resolvedWapiIdx = wIdx
        }

        var resolvedFeatures: [String: Int] = [:]
        var usedCore: Set<Int> = [gtIdx, ngtIdx]
        if let wIdx = resolvedWapiIdx { usedCore.insert(wIdx) }

        for key in MGWellKnownKey.optionalCacheDataKeys.sorted() {
            if let set = targetIndices[key], set.count == 1, let idx = set.first,
               (0..<slotCount).contains(idx), !usedCore.contains(idx),
               targetAlignments[key] == gtAlign {
                resolvedFeatures[key] = idx
            }
        }

        return .success(MGCacheDataLayout(
            uuid: resolvedUUID,
            slotCount: slotCount,
            greenTeaIndex: gtIdx,
            notGreenTeaIndex: ngtIdx,
            wapiIndex: resolvedWapiIdx,
            featureSlotIndices: resolvedFeatures
        ))
    }

    func validateSlot(_ slotIdx: Int, in cacheData: Data) -> Bool {
        guard (0..<slotCount).contains(slotIdx) else { return false }
        let valOff = slotIdx * 8
        let validOff = validityOffset(for: slotIdx)
        guard validOff < cacheData.count, valOff + 8 <= cacheData.count else { return false }
        guard cacheData[validOff] == 1, cacheData[valOff] <= 1 else { return false }
        for pad in (valOff + 1)..<(valOff + 8) where cacheData[pad] != 0 {
            return false
        }
        return true
    }

    func readBooleanSlot(key: String, in cacheData: Data) -> Bool? {
        guard let idx = slotIndex(forKey: key), validateSlot(idx, in: cacheData) else { return nil }
        return cacheData[idx * 8] != 0
    }

    func applyBooleanSlots(_ updates: [String: Bool], to dict: NSDictionary) -> Result<Data, MGCacheLayoutError> {
        guard let plistUUID = dict["CacheUUID"] as? String, !plistUUID.isEmpty else {
            return .failure(.plistMismatch("MobileGestalt plist is missing CacheUUID."))
        }
        guard plistUUID.caseInsensitiveCompare(uuid) == .orderedSame else {
            return .failure(.plistMismatch("CacheUUID (\(plistUUID)) does not match system library (\(uuid))."))
        }
        guard let cacheData = dict["CacheData"] as? Data else {
            return .failure(.plistMismatch("MobileGestalt plist is missing CacheData."))
        }
        guard cacheData.count == byteCount else {
            return .failure(.plistMismatch("CacheData size (\(cacheData.count)) does not match expected (\(byteCount))."))
        }

        var mutable = cacheData
        for (key, enabled) in updates {
            guard let slotIdx = slotIndex(forKey: key) else {
                return .failure(.invalidTargetDescriptor("Slot for key \(key) was not resolved on this OS."))
            }
            guard validateSlot(slotIdx, in: mutable) else {
                return .failure(.slotInvalid("Slot \(slotIdx) for \(key) failed validity/padding checks."))
            }
            mutable[slotIdx * 8] = enabled ? 1 : 0
        }
        return .success(mutable)
    }

    private static func readUInt64LE(_ raw: UnsafeRawBufferPointer, offset: Int) -> UInt64 {
        var v: UInt64 = 0
        withUnsafeMutableBytes(of: &v) { dst in
            dst.copyBytes(from: UnsafeRawBufferPointer(rebasing: raw[offset..<(offset + 8)]))
        }
        return UInt64(littleEndian: v)
    }

    private static func readUInt32LE(_ raw: UnsafeRawBufferPointer, offset: Int) -> UInt32 {
        var v: UInt32 = 0
        withUnsafeMutableBytes(of: &v) { dst in
            dst.copyBytes(from: UnsafeRawBufferPointer(rebasing: raw[offset..<(offset + 4)]))
        }
        return UInt32(littleEndian: v)
    }

    private static func readInt16LE(_ raw: UnsafeRawBufferPointer, offset: Int) -> Int16 {
        var v: Int16 = 0
        withUnsafeMutableBytes(of: &v) { dst in
            dst.copyBytes(from: UnsafeRawBufferPointer(rebasing: raw[offset..<(offset + 2)]))
        }
        return Int16(littleEndian: v)
    }
}

enum MGValueKind: String, CaseIterable, Identifiable {
    case string = "String"
    case integer = "Integer"
    case real = "Real"
    case boolean = "Boolean"
    case data = "Data"
    case array = "Array"
    case dictionary = "Dictionary"
    case date = "Date"

    var id: String { rawValue }

    static func detect(_ value: Any) -> Self {
        if let number = value as? NSNumber {
            if CFGetTypeID(number) == CFBooleanGetTypeID() { return .boolean }
            return CFNumberIsFloatType(unsafeBitCast(number, to: CFNumber.self)) ? .real : .integer
        }
        if value is Date { return .date }
        if value is Data { return .data }
        if value is [String: Any] { return .dictionary }
        if value is [Any] { return .array }
        return .string
    }

    func parse(_ text: String) throws -> Any {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        switch self {
        case .string:
            return text
        case .integer:
            if let v = Int64(trimmed) { return NSNumber(value: v) }
            guard let v = UInt64(trimmed) else {
                throw NSError(domain: "M7C.MG", code: 1, userInfo: [NSLocalizedDescriptionKey: "Invalid integer value."])
            }
            return NSNumber(value: v)
        case .real:
            guard let v = Double(trimmed), v.isFinite else {
                throw NSError(domain: "M7C.MG", code: 2, userInfo: [NSLocalizedDescriptionKey: "Invalid real number."])
            }
            return NSNumber(value: v)
        case .boolean:
            switch trimmed.lowercased() {
            case "true", "1", "yes": return NSNumber(value: true)
            case "false", "0", "no": return NSNumber(value: false)
            default:
                throw NSError(domain: "M7C.MG", code: 3, userInfo: [NSLocalizedDescriptionKey: "Enter true or false."])
            }
        case .date:
            let fmt = ISO8601DateFormatter()
            fmt.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            if let d = fmt.date(from: trimmed) { return d }
            fmt.formatOptions = [.withInternetDateTime]
            guard let d = fmt.date(from: trimmed) else {
                throw NSError(domain: "M7C.MG", code: 4, userInfo: [NSLocalizedDescriptionKey: "Use ISO-8601 date (e.g. 2026-12-11T00:00:00Z)."])
            }
            return d
        case .data:
            guard let d = Data(base64Encoded: trimmed.filter { !$0.isWhitespace }) else {
                throw NSError(domain: "M7C.MG", code: 5, userInfo: [NSLocalizedDescriptionKey: "Invalid Base64 data."])
            }
            return d
        case .array, .dictionary:
            let xml = "<?xml version=\"1.0\" encoding=\"UTF-8\"?><plist version=\"1.0\">\(text)</plist>"
            guard let v = try? PropertyListSerialization.propertyList(from: Data(xml.utf8), options: [], format: nil),
                  (self == .array && v is [Any]) || (self == .dictionary && v is [String: Any]) else {
                throw NSError(domain: "M7C.MG", code: 6, userInfo: [NSLocalizedDescriptionKey: "Invalid XML plist fragment."])
            }
            return v
        }
    }

    func format(_ value: Any) -> String {
        switch self {
        case .boolean:
            return (value as? NSNumber)?.boolValue == true ? "true" : "false"
        case .date:
            let fmt = ISO8601DateFormatter()
            fmt.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            return (value as? Date).map { fmt.string(from: $0) } ?? ""
        case .data:
            return (value as? Data)?.base64EncodedString() ?? ""
        case .array, .dictionary:
            guard let data = try? PropertyListSerialization.data(fromPropertyList: value, format: .xml, options: 0),
                  let xml = String(data: data, encoding: .utf8),
                  let start = xml.range(of: "<plist version=\"1.0\">"),
                  let end = xml.range(of: "</plist>", options: .backwards) else {
                return ""
            }
            return String(xml[start.upperBound..<end.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
        default:
            return String(describing: value)
        }
    }
}
