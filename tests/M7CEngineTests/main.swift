// M7C10 engine tests: the Patch and Wallpaper code taken from 3105, run on
// the Mac against fixtures (M7CStubs.m) instead of a device.
// GPL-3.0-or-later.

import Foundation

var failures = 0

func check(_ ok: Bool, _ what: String, line: Int = #line) {
    if ok {
        print("ok   \(what)")
    } else {
        failures += 1
        print("FAIL \(what) (line \(line))")
    }
}

func thrown<T>(_ body: () throws -> T) -> Error? {
    do {
        _ = try body()
        return nil
    } catch {
        return error
    }
}

// MARK: Files picker search (local fixtures only)

do {
    let fm = FileManager.default
    let scope = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    let root = scope.appendingPathComponent("Picked", isDirectory: true)
    let nested = root.appendingPathComponent("Invoices", isDirectory: true)
    try fm.createDirectory(at: nested, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: scope) }
    check(try PickedFolderIndex.read(root).files.isEmpty, "an empty directory has no files")
    let older = nested.appendingPathComponent("May.txt")
    let newer = root.appendingPathComponent("April.txt")
    let outside = scope.appendingPathComponent("Other.txt")
    try Data("older and larger".utf8).write(to: older)
    try fm.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_700_000_000)], ofItemAtPath: older.path)
    try Data("new".utf8).write(to: newer)
    try Data().write(to: outside)
    try Data().write(to: root.appendingPathComponent(".hidden"))
    try fm.createSymbolicLink(at: root.appendingPathComponent("alias.txt"), withDestinationURL: outside)
    try fm.createSymbolicLink(at: root.appendingPathComponent("loop"), withDestinationURL: root)
    let snapshot = try PickedFolderIndex.read(root)
    check(snapshot.files.count == 2 && !snapshot.limited, "skip hidden files and links, including directory loops")
    check(snapshot.files.filter { $0.matches("invoices/MAY") }.count == 1, "search names and relative paths")
    check(snapshot.files.filter { $0.matches(".TXT") }.count == 2, "case-insensitive extensions")
    check(snapshot.ordered(.name).first?.name == "April.txt", "sort names")
    check(snapshot.ordered(.largest).first?.name == "May.txt", "sort bytes")
    check(snapshot.ordered(.recent).first?.name == "April.txt", "sort dates")
    check(try PickedFolderIndex.read(root, limit: 1).limited, "report partial results at the traversal limit")
    check(thrown { try PickedFolderIndex.read(older) } != nil, "reject a non-directory selection")
    if let item = snapshot.files.first(where: { $0.name == "May.txt" }) {
        check(PickedFolderIndex.fileURL(for: item, in: root) != nil, "resolve an existing document")
        try fm.removeItem(at: older)
        check(PickedFolderIndex.fileURL(for: item, in: root) == nil, "reject a deleted document")
        try fm.createSymbolicLink(at: older, withDestinationURL: outside)
        check(PickedFolderIndex.fileURL(for: item, in: root) == nil, "reject a replaced document")

        let moved = scope.appendingPathComponent("Moved", isDirectory: true)
        try fm.removeItem(at: older)
        try Data().write(to: older)
        try fm.moveItem(at: root, to: moved)
        try fm.createSymbolicLink(at: root, withDestinationURL: moved)
        check(PickedFolderIndex.fileURL(for: item, in: root) == nil, "reject a folder replaced with a link")
    } else {
        check(false, "nested document is available for preview tests")
    }
} catch {
    check(false, "Files picker tests threw \(error)")
}

// MARK: .3105 packages

let replacement = Data("save data v2".utf8)
let rule = PatchRule(
    bundleID: "com.example.game",
    relativePath: "Documents/save.dat",
    replacementFilename: "save.dat",
    replacementData: replacement
)
let project = PatchProject(
    name: "M7C10 test",
    author: "iOSVN",
    bundleIdentifiers: ["com.example.game"],
    rules: [rule]
)

do {
    let encoded = try PatchPackageCodec.encodeNew(
        project: project,
        password: "m7c10-test",
        kdfIterations: PatchPackageLimits.minimumKDFIterations
    )
    let decoded = try PatchPackageCodec.decode(encoded.data, password: "m7c10-test")
    check(decoded.project.name == "M7C10 test", "a package keeps its name")
    check(decoded.project.rules.first?.relativePath == "Documents/save.dat", "a package keeps its target path")
    check(decoded.project.rules.first?.replacementData == replacement, "a package keeps the replacement bytes")
    check(thrown { try PatchPackageCodec.decode(encoded.data, password: "wrong") } != nil,
          "a wrong password is refused")
    check(thrown { try PatchPackageCodec.decode(encoded.data, password: nil) } != nil,
          "a protected package needs its password")
    let cut = Data(encoded.data.prefix(encoded.data.count / 2))
    check(thrown { try PatchPackageCodec.decode(cut, password: "m7c10-test") } != nil,
          "a cut-off package is refused, not crashed on")
    check(thrown { try PatchPackageCodec.decode(Data("not a package".utf8), password: nil) } != nil,
          "random bytes are refused")
} catch {
    check(false, "encoding a valid project threw \(error)")
}

// MARK: Paths a patch may write to

check(thrown { try PatchPathValidator.canonicalRelativePath("../../etc/passwd") } != nil,
      "a path that climbs out of the container is refused")
check(thrown { try PatchPathValidator.canonicalRelativePath("/var/mobile/x") } != nil,
      "an absolute path is refused")
check((try? PatchPathValidator.canonicalRelativePath("Documents/save.dat")) == "Documents/save.dat",
      "a plain relative path is kept")
check(thrown { try PatchPathValidator.canonicalBundleIdentifier(UUID().uuidString) } != nil,
      "a container UUID is not a bundle id")

// MARK: The only way in: ContainerStore -> M7CAccess

check(ContainerStore.resolveAppContainerPath(bundleID: "com.example.game")
        == "/private/var/mobile/Containers/Data/Application/6F1C2D3E-4A5B-4C6D-8E7F-901A2B3C4D5E",
      "an installed app's container is found and opened")
check(ContainerStore.resolveAppContainerPath(bundleID: "com.example.denied") == nil,
      "a container worse_query refuses is not handed out")
check(ContainerStore.resolveAppContainerPath(bundleID: "com.not.installed") == nil,
      "an app that isn't installed has no container")
check(ContainerStore.resolveAppContainerPath(bundleID: "../evil") == nil,
      "a malformed bundle id is refused before any lookup")

// MARK: ZIP packages (.tendies are ZIPs)

func crc32(_ data: Data) -> UInt32 {
    var crc: UInt32 = 0xFFFF_FFFF
    for byte in data {
        crc ^= UInt32(byte)
        for _ in 0..<8 {
            crc = (crc & 1) != 0 ? (crc >> 1) ^ 0xEDB8_8320 : crc >> 1
        }
    }
    return ~crc
}

func le16(_ value: UInt16) -> Data { withUnsafeBytes(of: value.littleEndian) { Data($0) } }
func le32(_ value: UInt32) -> Data { withUnsafeBytes(of: value.littleEndian) { Data($0) } }

func joined(_ parts: Data...) -> Data {
    var out = Data()
    for part in parts { out.append(part) }
    return out
}

/// A ZIP of stored (uncompressed) entries.
func storedZip(_ entries: [(String, Data)]) -> Data {
    var archive = Data()
    var central = Data()
    for (name, body) in entries {
        let nameData = Data(name.utf8)
        let crc = crc32(body)
        let size = UInt32(body.count)
        let nameLength = UInt16(nameData.count)
        let offset = UInt32(archive.count)
        archive.append(joined(le32(0x0403_4B50), le16(20), le16(0), le16(0), le16(0), le16(0)))
        archive.append(joined(le32(crc), le32(size), le32(size), le16(nameLength), le16(0)))
        archive.append(nameData)
        archive.append(body)
        central.append(joined(le32(0x0201_4B50), le16(20), le16(20), le16(0), le16(0), le16(0), le16(0)))
        central.append(joined(le32(crc), le32(size), le32(size), le16(nameLength), le16(0)))
        central.append(joined(le16(0), le16(0), le16(0), le32(0), le32(offset)))
        central.append(nameData)
    }
    let centralOffset = UInt32(archive.count)
    let count = UInt16(entries.count)
    archive.append(central)
    archive.append(joined(le32(0x0605_4B50), le16(0), le16(0), le16(count), le16(count)))
    archive.append(joined(le32(UInt32(central.count)), le32(centralOffset), le16(0)))
    return archive
}

let scratch = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
    .appendingPathComponent("m7c-engine-\(UUID().uuidString)", isDirectory: true)
try? FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)

let goodZip = scratch.appendingPathComponent("good.zip")
try? storedZip([("Wallpaper/descriptor.txt", Data("ok".utf8))]).write(to: goodZip)
let goodOut = scratch.appendingPathComponent("good-out", isDirectory: true)
do {
    let result = try SecureZIPArchive.extract(archiveURL: goodZip, destinationURL: goodOut)
    check(result.fileCount == 1, "a plain ZIP extracts")
    let extracted = try? Data(contentsOf: goodOut.appendingPathComponent("Wallpaper/descriptor.txt"))
    check(extracted == Data("ok".utf8), "its file arrives intact")
} catch {
    check(false, "a plain ZIP threw \(error)")
}

let evilZip = scratch.appendingPathComponent("evil.zip")
try? storedZip([("../escaped.txt", Data("x".utf8))]).write(to: evilZip)
let evilOut = scratch.appendingPathComponent("evil-out", isDirectory: true)
check(thrown { try SecureZIPArchive.extract(archiveURL: evilZip, destinationURL: evilOut) } != nil,
      "a ZIP entry that climbs out is refused")
check(!FileManager.default.fileExists(atPath: scratch.appendingPathComponent("escaped.txt").path),
      "nothing was written outside the destination")

let absoluteZip = scratch.appendingPathComponent("absolute.zip")
try? storedZip([("/tmp/m7c-absolute.txt", Data("x".utf8))]).write(to: absoluteZip)
check(thrown {
    try SecureZIPArchive.extract(archiveURL: absoluteZip, destinationURL: scratch.appendingPathComponent("abs-out"))
} != nil, "an absolute ZIP entry is refused")

let junk = scratch.appendingPathComponent("junk.tendies")
try? Data("not a zip at all, just text that is long enough".utf8).write(to: junk)
check(thrown {
    try SecureZIPArchive.extract(archiveURL: junk, destinationURL: scratch.appendingPathComponent("junk-out"))
} != nil, "a damaged package is refused, not crashed on")

try? FileManager.default.removeItem(at: scratch)

// MARK: System Tweaks (MobileGestalt layout, CacheExtra codec, Config Tweaks)

do {
    let uuid = "11111111-2222-4333-8444-555555555555"
    let baseAddr: UInt64 = 0x10000
    var stringsData = Data()
    func appendCString(_ text: String) -> UInt64 {
        let off = UInt64(stringsData.count)
        stringsData.append(Data(text.utf8))
        stringsData.append(0)
        return baseAddr + off
    }
    _ = appendCString(uuid)
    let gtPtr = appendCString(MGWellKnownKey.greenTea)
    let ngtPtr = appendCString(MGWellKnownKey.notGreenTea)
    let wapiPtr = appendCString(MGWellKnownKey.wapi)
    let aodPtr = appendCString(MGWellKnownKey.aod)

    var constData = Data(count: 64 * 4)
    func writeEntry(index: Int, strPtr: UInt64, slot: Int16, qtype: UInt32) {
        let base = index * 64
        constData.replaceSubrange(base..<(base + 8), with: withUnsafeBytes(of: strPtr.littleEndian) { Data($0) })
        constData.replaceSubrange((base + 0x3A)..<(base + 0x3C), with: withUnsafeBytes(of: slot.littleEndian) { Data($0) })
        constData.replaceSubrange((base + 0x3C)..<(base + 0x40), with: withUnsafeBytes(of: qtype.littleEndian) { Data($0) })
    }
    writeEntry(index: 0, strPtr: gtPtr, slot: 0, qtype: 11)
    writeEntry(index: 1, strPtr: ngtPtr, slot: 1, qtype: 11)
    writeEntry(index: 2, strPtr: wapiPtr, slot: 2, qtype: 11)
    writeEntry(index: 3, strPtr: aodPtr, slot: 3, qtype: 11)

    let layout = try MGCacheDataLayout.scan(strings: stringsData, stringAddress: baseAddr, constants: [constData]).get()
    check(layout.uuid == uuid && layout.slotCount == 4, "MGCacheDataLayout resolves UUID and slot count")

    var cacheData = Data(count: layout.byteCount)
    cacheData[0] = 1   // green-tea = true
    cacheData[8] = 0   // not-green-tea = false
    cacheData[16] = 1  // wapi = true
    cacheData[24] = 0  // aod = false
    for s in 0..<4 { cacheData[layout.validityOffset(for: s)] = 1 }

    let tweakRoot = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
        .appendingPathComponent("m7c-tweaks-\(UUID().uuidString)", isDirectory: true)
    let mgDir = tweakRoot.appendingPathComponent("mg", isDirectory: true)
    let cfgDir = tweakRoot.appendingPathComponent("cfg", isDirectory: true)
    let bkpDir = tweakRoot.appendingPathComponent("bkp", isDirectory: true)
    try FileManager.default.createDirectory(at: mgDir, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: cfgDir, withIntermediateDirectories: true)

    let mgPlistURL = mgDir.appendingPathComponent("com.apple.MobileGestalt.plist")
    let initialDict: NSDictionary = [
        "CacheUUID": uuid,
        "CacheData": cacheData,
        "CacheExtra": ["ExistingKey": "hello"]
    ]
    let initialData = try PropertyListSerialization.data(fromPropertyList: initialDict, format: .binary, options: 0)
    try initialData.write(to: mgPlistURL)

    let env = SystemTweaksEnvironment(
        gestaltPlistURL: mgPlistURL,
        configurationDirectoryURL: cfgDir,
        backupDirectoryURL: bkpDir,
        grantAccess: { _ in true },
        layoutResolver: { .success(layout) }
    )
    let svc = SystemTweaksService(environment: env)
    try svc.applyMobileGestalt(
        subtypeOverride: 2556,
        modelNameOverride: "iPhone 17 Pro",
        unlockChinaRestrictions: true,
        wapiToWifi: true,
        booleanSlotUpdates: [MGWellKnownKey.aod: true],
        cacheExtraUpdates: ["CustomBool": true],
        cacheExtraRemovals: ["ExistingKey"]
    )
    let after = try svc.loadMobileGestalt()
    check(after.hasOriginalBackup, "MobileGestalt original backup is created")
    check(after.layout?.readBooleanSlot(key: MGWellKnownKey.greenTea, in: after.cacheData ?? Data()) == false, "green-tea flipped false")
    check(after.layout?.readBooleanSlot(key: MGWellKnownKey.notGreenTea, in: after.cacheData ?? Data()) == true, "not-green-tea flipped true")
    check(after.layout?.readBooleanSlot(key: MGWellKnownKey.aod, in: after.cacheData ?? Data()) == true, "AOD slot flipped true")
    check((after.cacheExtra[MGWellKnownKey.artworkDeviceSubType] as? NSNumber)?.intValue == 2556, "subtype override written")
    check(after.cacheExtra["ExistingKey"] == nil && (after.cacheExtra["CustomBool"] as? Bool) == true, "CacheExtra updates and removals applied")

    try svc.restoreOriginalMobileGestalt()
    let restored = try svc.loadMobileGestalt()
    check(restored.cacheExtra["ExistingKey"] as? String == "hello", "original MobileGestalt backup restored with SHA-256 verification")

    try svc.applyConfigTweaks(ConfigTweaksState(footnoteText: "Owned by M7C10", isSupervised: true, organizationName: "iOSVN"))
    let cfg = try svc.loadConfigTweaks()
    check(cfg.footnoteText == "Owned by M7C10" && cfg.isSupervised && cfg.organizationName == "iOSVN", "Config Tweaks footnote & supervision round-trip")

    let parsedDate = try MGValueKind.date.parse("2026-12-11T00:00:00Z")
    check(MGValueKind.detect(parsedDate) == .date, "MGValueKind parses ISO-8601 dates")
    try? FileManager.default.removeItem(at: tweakRoot)
} catch {
    check(false, "SystemTweaks tests threw \(error)")
}

final class MockAirliftClient: AirliftClientProtocol, @unchecked Sendable {
    var setHostsCalls: [[String]] = []
    var clearedHosts = false
    var remoteFiles: [String: Data] = [:]
    var writtenDirs: [(source: String, target: String)] = []
    var injectedFolders: [(folder: String, parent: String, name: String)] = []
    var respringCount = 0

    func setTargetHost(_ host: String) -> Bool {
        setHostsCalls.append([host])
        return true
    }

    func setTargetHosts(_ hosts: [String]) -> Bool {
        setHostsCalls.append(hosts)
        return true
    }

    func clearTargetHosts() {
        clearedHosts = true
    }

    func readFile(pairingPath: String, iosPath: String, log: ((String) -> Void)?) throws -> Data {
        guard let data = remoteFiles[iosPath] else {
            throw AirliftServiceError.ffiFailed("not found: \(iosPath)")
        }
        return data
    }

    func writeDir(pairingPath: String, sourceDir: String, targetDir: String, log: ((String) -> Void)?) throws {
        writtenDirs.append((sourceDir, targetDir))
        let srcURL = URL(fileURLWithPath: sourceDir, isDirectory: true)
        let files = try FileManager.default.contentsOfDirectory(at: srcURL, includingPropertiesForKeys: nil)
        for file in files {
            let remotePath = "\(targetDir)/\(file.lastPathComponent)"
            remoteFiles[remotePath] = try Data(contentsOf: file)
        }
    }

    func injectFolder(pairingPath: String, folderPath: String, targetParentDir: String, destName: String, log: ((String) -> Void)?) throws {
        injectedFolders.append((folderPath, targetParentDir, destName))
    }

    func respring(pairingPath: String, log: ((String) -> Void)?) throws {
        respringCount += 1
    }

    func startSyslogStream(pairingPath: String, onLine: @escaping (String) -> Void) throws {}
    func stopSyslogStream() {}
}

final class TestExternalProvider: AirliftTransportProviding, @unchecked Sendable {
    let providerID = "codex-stikdebug-test"
    let displayName = "Codex StikDebug (No-VPN)"
    let pairingURL: URL
    var isReady: Bool { FileManager.default.fileExists(atPath: pairingURL.path) }

    init(pairingURL: URL) {
        self.pairingURL = pairingURL
    }

    func resolveSessionConfig() throws -> AirliftSessionConfig {
        AirliftSessionConfig(
            pairingFileURL: pairingURL,
            targetHosts: ["127.0.0.1"],
            transportLabel: displayName,
            isExternalProvider: true
        )
    }
}

do {
    let fm = FileManager.default
    let airRoot = fm.temporaryDirectory.appendingPathComponent("m7c-airlift-tests-\(UUID().uuidString)", isDirectory: true)
    try fm.createDirectory(at: airRoot, withIntermediateDirectories: true)
    let pairingPlistURL = airRoot.appendingPathComponent("pairingFile.plist")
    let pairingPlist = try PropertyListSerialization.data(
        fromPropertyList: ["HostID": "HOST-1234", "UDID": "00008140-TEST"],
        format: .xml,
        options: 0
    )
    try pairingPlist.write(to: pairingPlistURL)

    let mockClient = MockAirliftClient()
    let transport = AirliftTransportManager(
        fileManager: fm,
        userDefaults: UserDefaults(suiteName: "m7c.airlift.tests.\(UUID().uuidString)") ?? .standard,
        client: mockClient
    )
    transport.registerExternalProvider(TestExternalProvider(pairingURL: pairingPlistURL))
    let session = try transport.prepareSession()
    check(session.isExternalProvider && session.targetHosts == ["127.0.0.1"], "Pluggable AirLift provider overrides host & pairing without LocalVPN")

    // Call Recording Silence service: backup original -> apply -> inspect -> restore
    let resDir = airRoot.appendingPathComponent("Resources", isDirectory: true)
    try fm.createDirectory(at: resDir, withIntermediateDirectories: true)
    try Data("SILENT_M4A".utf8).write(to: resDir.appendingPathComponent("AirBeepStartSilence.m4a"))
    try Data("SILENT_CAF".utf8).write(to: resDir.appendingPathComponent("AirBeepStartSilence.caf"))
    try Data("SILENT_STOP".utf8).write(to: resDir.appendingPathComponent("AirBeepStopSilence.caf"))

    for item in CallRecordingSilenceService.mappings {
        mockClient.remoteFiles["\(CallRecordingSilenceService.targetDirectory)/\(item.targetFilename)"] = Data("ORIG_\(item.targetFilename)".utf8)
    }
    let callSvc = CallRecordingSilenceService(
        fileManager: fm,
        transport: transport,
        client: mockClient,
        backupRootURL: airRoot.appendingPathComponent("CallBackup", isDirectory: true),
        resourcesDirectoryProvider: { resDir }
    )
    check(try callSvc.inspectStatus() == .stock, "CallRecordingSilenceService detects stock tones")
    try callSvc.applySilence()
    let silencedStatus = try callSvc.inspectStatus()
    check(callSvc.hasBackup && silencedStatus == .silenced, "CallRecordingSilenceService backs up & silences tones")
    try callSvc.restoreOriginals()
    check(try callSvc.inspectStatus() == .stock, "CallRecordingSilenceService restores verified original tones")

    // Feature Flags service: merge & restore Global.plist
    let existingGlobal = try PropertyListSerialization.data(
        fromPropertyList: ["Unrelated": ["KeepMe": true]],
        format: .xml,
        options: 0
    )
    mockClient.remoteFiles[FeatureFlagsService.fullRemotePath] = existingGlobal
    let flagsSvc = FeatureFlagsService(
        fileManager: fm,
        transport: transport,
        client: mockClient,
        storageDirectory: airRoot.appendingPathComponent("FlagsStore", isDirectory: true)
    )
    var flags = FeatureFlagDefinition.presets
    flags[0].enabled = true // Disable Liquid Glass (Solarium -> Enabled = false)
    try flagsSvc.apply(flags: flags)
    let appliedData = mockClient.remoteFiles[FeatureFlagsService.fullRemotePath] ?? Data()
    let appliedPlist = try PropertyListSerialization.propertyList(from: appliedData, options: [], format: nil) as? [String: Any]
    let solarium = appliedPlist?["Solarium"] as? [String: Any]
    let solariumFlag = solarium?["Solarium"] as? [String: Any]
    check((appliedPlist?["Unrelated"] as? [String: Bool])?["KeepMe"] == true, "FeatureFlags preserves unrelated domains")
    check((solariumFlag?["Enabled"] as? Bool) == false, "FeatureFlags sets Solarium Enabled=false to disable Liquid Glass")
    try flagsSvc.restoreOriginal()
    let restoredPlist = try PropertyListSerialization.propertyList(
        from: mockClient.remoteFiles[FeatureFlagsService.fullRemotePath] ?? Data(),
        options: [],
        format: nil
    ) as? [String: Any]
    check(restoredPlist?["Solarium"] == nil, "FeatureFlags restores original Global.plist")

    // Apple Wallet Card ID parsing + staging
    check(AppleWalletService.extractCardID(fromSyslogLine: "passd: updating card ABCD1234-1111-2222-3333-444455556666") == "ABCD1234-1111-2222-3333-444455556666", "Extracts Wallet UUID from syslog")
    var card = AppleWalletCard(id: "CARD-UUID-1", name: "My Card", enabled: true)
    card.setPrimaryAccountSuffix("4242")
    card.backgroundImageData = Data("PNG".utf8)
    let walletStage = airRoot.appendingPathComponent("WalletStage", isDirectory: true)
    let staged = try AppleWalletService.stageCards([card], into: walletStage, resourcesDirectory: resDir, fileManager: fm)
    check(staged == 1 && fm.fileExists(atPath: walletStage.appendingPathComponent("CARD-UUID-1/pass.json").path), "Stages Apple Wallet card folder with pass.json")

    try? fm.removeItem(at: airRoot)
} catch {
    check(false, "AirLift tests threw \(error)")
}

// MARK: .3105 Share Codes & URLs

do {
    let sample = try PatchPackageCodec.encodeNew(
        project: project,
        password: nil,
        kdfIterations: PatchPackageLimits.minimumKDFIterations
    )
    let code = try PatchImportRoute.shareCode(for: sample.data)
    check(code.hasPrefix("3105:"), "Share code carries 3105: prefix")
    check(PatchImportRoute.resolveShareInput(code) == .inlineData(sample.data), "Resolves prefixed share code")
    let rawB64 = sample.data.base64EncodedString()
    check(PatchImportRoute.resolveShareInput("  \n\(rawB64)\n ") == .inlineData(sample.data), "Resolves raw base64 share code")
    let deepURL = URL(string: "threeoneosfive://import?url=https://example.com/demo.3105")!
    check(PatchImportRoute.resolve(deepURL) == .remote(URL(string: "https://example.com/demo.3105")!), "Resolves threeoneosfive://import?url=...")
    check(PatchImportRoute.resolveShareInput("https://example.com/demo.3105") == .remote(URL(string: "https://example.com/demo.3105")!), "Resolves direct HTTPS import link")
    check(PatchImportRoute.resolveShareInput("http://example.com/insecure.3105") == .invalid, "Rejects insecure HTTP import link")
    check(PatchImportRoute.resolveShareInput("not a share code") == .invalid, "Rejects invalid share code input")
    let fm = FileManager.default
    let tempPkg = fm.temporaryDirectory.appendingPathComponent("unit-import-\(UUID().uuidString).3105")
    try sample.data.write(to: tempPkg)
    defer { try? fm.removeItem(at: tempPkg) }
    let coordinatedData = try PatchProjectLibrary.readExternalPackage(at: tempPkg)
    check(coordinatedData == sample.data, "Reads external .3105 package via file coordination")
} catch {
    check(false, "Share code tests threw \(error)")
}

print("\(failures == 0 ? "PASSED" : "FAILED"): \(failures) failure(s)")
exit(failures == 0 ? 0 : 1)
