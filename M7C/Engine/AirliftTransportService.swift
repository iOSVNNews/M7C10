//
//  AirliftTransportService.swift
//  M7C10
//
//  Pluggable AirLift pairing + tunnel/host transport abstraction.
//  Allows Codex's LocalVPN-free StikDebug pairing mechanism to register itself
//  cleanly while supporting imported pairingFile.plist + tunnel/host fallback.
//
//  GPL-3.0-or-later.
//

import Darwin
import Foundation

protocol AirliftClientProtocol: Sendable {
    func setTargetHost(_ host: String) -> Bool
    func setTargetHosts(_ hosts: [String]) -> Bool
    func clearTargetHosts()
    func readFile(pairingPath: String, iosPath: String, log: ((String) -> Void)?) throws -> Data
    func writeDir(pairingPath: String, sourceDir: String, targetDir: String, log: ((String) -> Void)?) throws
    func injectFolder(pairingPath: String, folderPath: String, targetParentDir: String, destName: String, log: ((String) -> Void)?) throws
    func respring(pairingPath: String, log: ((String) -> Void)?) throws
    func startSyslogStream(pairingPath: String, onLine: @escaping (String) -> Void) throws
    func stopSyslogStream()
}

final class BridgeAirliftClient: AirliftClientProtocol, @unchecked Sendable {
    static let shared = BridgeAirliftClient()

    func setTargetHost(_ host: String) -> Bool {
        m7c_airlift_set_target_host(host)
    }

    func setTargetHosts(_ hosts: [String]) -> Bool {
        m7c_airlift_set_target_hosts(hosts)
    }

    func clearTargetHosts() {
        m7c_airlift_clear_target_hosts()
    }

    func readFile(pairingPath: String, iosPath: String, log: ((String) -> Void)?) throws -> Data {
        var nsError: NSError?
        guard let data = m7c_airlift_read_file(pairingPath, iosPath, log, &nsError) else {
            throw nsError ?? AirliftServiceError.ffiFailed("AirLift read_file failed")
        }
        return data
    }

    func writeDir(pairingPath: String, sourceDir: String, targetDir: String, log: ((String) -> Void)?) throws {
        var nsError: NSError?
        let ok = m7c_airlift_write_dir(pairingPath, sourceDir, targetDir, log, &nsError)
        if !ok {
            throw nsError ?? AirliftServiceError.ffiFailed("AirLift write_dir failed")
        }
    }

    func injectFolder(
        pairingPath: String,
        folderPath: String,
        targetParentDir: String,
        destName: String,
        log: ((String) -> Void)?
    ) throws {
        var nsError: NSError?
        let ok = m7c_airlift_inject_folder(pairingPath, folderPath, targetParentDir, destName, log, &nsError)
        if !ok {
            throw nsError ?? AirliftServiceError.ffiFailed("AirLift inject_folder failed")
        }
    }

    func respring(pairingPath: String, log: ((String) -> Void)?) throws {
        var nsError: NSError?
        let ok = m7c_airlift_respring(pairingPath, log, &nsError)
        if !ok {
            throw nsError ?? AirliftServiceError.ffiFailed("AirLift respring failed")
        }
    }

    func startSyslogStream(pairingPath: String, onLine: @escaping (String) -> Void) throws {
        var nsError: NSError?
        let ok = m7c_airlift_start_syslog_stream(pairingPath, onLine, &nsError)
        if !ok {
            throw nsError ?? AirliftServiceError.ffiFailed("AirLift syslog stream failed")
        }
    }

    func stopSyslogStream() {
        m7c_airlift_stop_syslog_stream()
    }
}

enum AirliftServiceError: LocalizedError, Equatable {
    case missingPairingFile
    case invalidPairingFile(String)
    case missingBundledResource(String)
    case unsafePath(String)
    case noBackupAvailable
    case validationFailed(String)
    case ffiFailed(String)

    var errorDescription: String? {
        switch self {
        case .missingPairingFile:
            return AppLanguage.current.text("m7c.airlift.err.no_pairing")
        case .invalidPairingFile(let detail):
            return detail
        case .missingBundledResource(let name):
            return "\(AppLanguage.current.text("m7c.airlift.err.missing_asset")): \(name)"
        case .unsafePath(let path):
            return "\(AppLanguage.current.text("m7c.airlift.err.unsafe_path")): \(path)"
        case .noBackupAvailable:
            return AppLanguage.current.text("m7c.airlift.err.no_backup")
        case .validationFailed(let detail), .ffiFailed(let detail):
            return detail
        }
    }
}

struct AirliftSessionConfig: Equatable, Sendable {
    let pairingFileURL: URL
    let targetHosts: [String]
    let transportLabel: String
    let isExternalProvider: Bool

    init(
        pairingFileURL: URL,
        targetHosts: [String],
        transportLabel: String,
        isExternalProvider: Bool = false
    ) {
        self.pairingFileURL = pairingFileURL
        self.targetHosts = targetHosts
        self.transportLabel = transportLabel
        self.isExternalProvider = isExternalProvider
    }
}

struct AirliftPairingMetadata: Equatable, Sendable {
    let fileURL: URL
    let udid: String?
    let hostID: String?
    let systemBUID: String?
    let hasHostCertificate: Bool
}

struct AirliftDetectedInterface: Identifiable, Equatable, Sendable {
    let name: String
    let address: String
    let lockdownReachable: Bool
    let rsdReachable: Bool

    var id: String { "\(name):\(address)" }
    var isReachable: Bool { lockdownReachable || rsdReachable }
}

/// Pluggable pairing/tunnel provider contract.
/// Codex's StikDebug LocalVPN-free pairing module can conform to this protocol
/// and register via `AirliftTransportManager.shared.registerExternalProvider(_:)`,
/// or broadcast `Notification.Name.m7cAirliftExternalConfigDidUpdate`.
protocol AirliftTransportProviding: AnyObject, Sendable {
    var providerID: String { get }
    var displayName: String { get }
    var isReady: Bool { get }
    func resolveSessionConfig() throws -> AirliftSessionConfig
}

extension Notification.Name {
    static let m7cAirliftExternalConfigDidUpdate = Notification.Name("M7CAirliftExternalConfigDidUpdate")
}

private final class NotificationBasedExternalProvider: AirliftTransportProviding, @unchecked Sendable {
    let providerID = "codex-external-hook"
    let displayName: String
    let pairingPath: String
    let targetHosts: [String]

    init(displayName: String, pairingPath: String, targetHosts: [String]) {
        self.displayName = displayName
        self.pairingPath = pairingPath
        self.targetHosts = targetHosts
    }

    var isReady: Bool {
        FileManager.default.fileExists(atPath: pairingPath)
    }

    func resolveSessionConfig() throws -> AirliftSessionConfig {
        let url = URL(fileURLWithPath: pairingPath)
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw AirliftServiceError.missingPairingFile
        }
        return AirliftSessionConfig(
            pairingFileURL: url,
            targetHosts: targetHosts,
            transportLabel: displayName,
            isExternalProvider: true
        )
    }
}

final class AirliftTransportManager: @unchecked Sendable {
    static let shared = AirliftTransportManager()

    static let customTargetHostDefaultsKey = "m7c.airlift.customTargetHost"
    static let preferLoopbackDefaultsKey = "m7c.airlift.preferLoopback"

    private let lock = NSLock()
    private let fileManager: FileManager
    private let userDefaults: UserDefaults
    private var externalProvider: AirliftTransportProviding?
    private let client: AirliftClientProtocol
    private var notificationObserver: NSObjectProtocol?

    init(
        fileManager: FileManager = .default,
        userDefaults: UserDefaults = .standard,
        client: AirliftClientProtocol = BridgeAirliftClient.shared
    ) {
        self.fileManager = fileManager
        self.userDefaults = userDefaults
        self.client = client

        notificationObserver = NotificationCenter.default.addObserver(
            forName: .m7cAirliftExternalConfigDidUpdate,
            object: nil,
            queue: nil
        ) { [weak self] note in
            guard let self, let info = note.userInfo else { return }
            if let path = info["pairingPath"] as? String, !path.isEmpty {
                let hosts = (info["targetHosts"] as? [String]) ?? []
                let label = (info["label"] as? String) ?? "StikDebug (No-VPN)"
                self.configureExternalSession(pairingPath: path, targetHosts: hosts, label: label)
            } else if info["clear"] as? Bool == true {
                self.clearExternalProvider()
            }
        }
    }

    deinit {
        if let notificationObserver {
            NotificationCenter.default.removeObserver(notificationObserver)
        }
    }

    // MARK: - Storage Locations

    static var airliftSupportURL: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return appSupport.appendingPathComponent("M7C10/AirLift", isDirectory: true)
    }

    static var bundledResourcesURL: URL? {
        let bundled = Bundle.main.bundleURL.appendingPathComponent("AirLiftResources", isDirectory: true)
        if FileManager.default.fileExists(atPath: bundled.path) {
            return bundled
        }
        return nil
    }

    static func bundledResourceURL(named filename: String) -> URL? {
        guard let dir = bundledResourcesURL else { return nil }
        let url = dir.appendingPathComponent(filename)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    var managedPairingURL: URL {
        Self.airliftSupportURL
            .appendingPathComponent("Pairing", isDirectory: true)
            .appendingPathComponent("pairingFile.plist")
    }

    var documentsPairingURL: URL {
        fileManager.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("pairingFile.plist")
    }

    // MARK: - Codex / External Pluggable Hook

    func registerExternalProvider(_ provider: AirliftTransportProviding) {
        lock.lock()
        externalProvider = provider
        lock.unlock()
        m7c_log("airlift: registered transport provider '\(provider.displayName)'")
    }

    func configureExternalSession(pairingPath: String, targetHosts: [String], label: String = "StikDebug (No-VPN)") {
        let provider = NotificationBasedExternalProvider(
            displayName: label,
            pairingPath: pairingPath,
            targetHosts: targetHosts
        )
        registerExternalProvider(provider)
    }

    func clearExternalProvider() {
        lock.lock()
        externalProvider = nil
        lock.unlock()
    }

    var activeExternalProvider: AirliftTransportProviding? {
        lock.lock()
        defer { lock.unlock() }
        return externalProvider
    }

    // MARK: - Custom / Fallback Settings

    var customTargetHost: String {
        get { (userDefaults.string(forKey: Self.customTargetHostDefaultsKey) ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
        set { userDefaults.set(newValue.trimmingCharacters(in: .whitespacesAndNewlines), forKey: Self.customTargetHostDefaultsKey) }
    }

    var preferLoopbackProbe: Bool {
        get {
            if userDefaults.object(forKey: Self.preferLoopbackDefaultsKey) == nil {
                return true
            }
            return userDefaults.bool(forKey: Self.preferLoopbackDefaultsKey)
        }
        set { userDefaults.set(newValue, forKey: Self.preferLoopbackDefaultsKey) }
    }

    // MARK: - Pairing File Management

    func activePairingFileURL() -> URL? {
        if let provider = activeExternalProvider,
           let config = try? provider.resolveSessionConfig(),
           fileManager.fileExists(atPath: config.pairingFileURL.path) {
            return config.pairingFileURL
        }
        if fileManager.fileExists(atPath: managedPairingURL.path) {
            return managedPairingURL
        }
        if fileManager.fileExists(atPath: documentsPairingURL.path) {
            return documentsPairingURL
        }
        return nil
    }

    func inspectPairingFile(at url: URL? = nil) -> AirliftPairingMetadata? {
        guard let target = url ?? activePairingFileURL(),
              let data = try? readCoordinatedData(from: target),
              let dict = Self.decodePairingDictionary(from: data) else {
            return nil
        }
        return Self.metadata(from: dict, fileURL: target)
    }

    @discardableResult
    func importPairingFile(from sourceURL: URL) throws -> AirliftPairingMetadata {
        let data: Data
        do {
            data = try readCoordinatedData(from: sourceURL)
        } catch {
            m7c_log("airlift: pairing read failed (\(sourceURL.lastPathComponent)): \(error.localizedDescription)")
            throw AirliftServiceError.invalidPairingFile(error.localizedDescription)
        }
        guard !data.isEmpty, data.count <= 2 * 1_024 * 1_024 else {
            throw AirliftServiceError.invalidPairingFile(AppLanguage.current.text("m7c.airlift.err.pairing_size"))
        }
        guard let plist = Self.decodePairingDictionary(from: data) else {
            m7c_log("airlift: invalid pairing format (\(sourceURL.lastPathComponent), \(data.count) B)")
            throw AirliftServiceError.invalidPairingFile(AppLanguage.current.text("m7c.airlift.err.pairing_plist"))
        }
        let identityKeys: Set<String> = [
            // Classic lockdown / usbmuxd pairing keys
            "HostCertificate", "HostPrivateKey", "RootCertificate", "RootPrivateKey",
            "DeviceCertificate", "HostID", "SystemBUID", "UDID", "UniqueDeviceID", "EscrowBag",
            // RemotePairing / RPPairing (StikDebug / AirLift FFI) keys
            "public_key", "private_key", "identifier", "alt_irk", "remote_unlock_host_key",
            "host_certificate", "host_private_key", "root_certificate", "host_id", "udid",
        ]
        let lowerKeys = Set(plist.keys.map { $0.lowercased() })
        let hasIdentity = identityKeys.contains { lowerKeys.contains($0.lowercased()) }
        guard hasIdentity else {
            let foundKeys = plist.keys.sorted().joined(separator: ", ")
            throw AirliftServiceError.invalidPairingFile(
                "\(AppLanguage.current.text("m7c.airlift.err.pairing_fields")) [\(foundKeys)]"
            )
        }

        let normalizedData = (try? PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)) ?? data
        let dir = managedPairingURL.deletingLastPathComponent()
        try fileManager.createDirectory(at: dir, withIntermediateDirectories: true)
        try normalizedData.write(to: managedPairingURL, options: .atomic)
        m7c_log("airlift: imported pairing (\(sourceURL.lastPathComponent), \(normalizedData.count) B, keys=\(plist.keys.sorted().joined(separator: ",")))")
        return Self.metadata(from: plist, fileURL: managedPairingURL)
    }

    private func readCoordinatedData(from url: URL) throws -> Data {
        let accessed = url.startAccessingSecurityScopedResource()
        defer {
            if accessed { url.stopAccessingSecurityScopedResource() }
        }
        if let direct = try? Data(contentsOf: url) {
            return direct
        }
        var coordinatedError: NSError?
        var readData: Data?
        var readError: Error?
        let coordinator = NSFileCoordinator()
        coordinator.coordinate(readingItemAt: url, options: .withoutChanges, error: &coordinatedError) { actualURL in
            do {
                readData = try Data(contentsOf: actualURL)
            } catch {
                readError = error
            }
        }
        if let readData {
            return readData
        }
        throw readError ?? coordinatedError ?? CocoaError(.fileReadNoPermission)
    }

    private static func metadata(from dict: [String: Any], fileURL: URL) -> AirliftPairingMetadata {
        let isRPPairing = (dict["public_key"] as? Data)?.isEmpty == false
            || (dict["private_key"] as? Data)?.isEmpty == false
            || (dict["alt_irk"] as? Data)?.isEmpty == false
        let hasCert = isRPPairing
            || (dict["HostCertificate"] as? Data)?.isEmpty == false
            || (dict["RootCertificate"] as? Data)?.isEmpty == false
            || (dict["HostCertificate"] as? String)?.isEmpty == false
            || (dict["RootCertificate"] as? String)?.isEmpty == false
        return AirliftPairingMetadata(
            fileURL: fileURL,
            udid: (dict["UDID"] as? String)
                ?? (dict["UniqueDeviceID"] as? String)
                ?? (dict["udid"] as? String),
            hostID: (dict["HostID"] as? String)
                ?? (dict["identifier"] as? String)
                ?? (dict["host_id"] as? String),
            systemBUID: (dict["SystemBUID"] as? String) ?? (dict["system_buid"] as? String),
            hasHostCertificate: hasCert
        )
    }

    private static func decodePairingDictionary(from rawData: Data) -> [String: Any]? {
        var candidates: [Data] = [rawData]
        let bom: [UInt8] = [0xEF, 0xBB, 0xBF]
        if rawData.starts(with: bom) {
            candidates.append(Data(rawData.dropFirst(3)))
        }
        if let text = String(data: rawData, encoding: .utf8) {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if let xmlStart = trimmed.range(of: "<?xml") ?? trimmed.range(of: "<!DOCTYPE") ?? trimmed.range(of: "<plist") {
                if let sub = String(trimmed[xmlStart.lowerBound...]).data(using: .utf8) {
                    candidates.append(sub)
                }
            } else if let jsonData = trimmed.data(using: .utf8), jsonData != rawData {
                candidates.append(jsonData)
            }
        }

        for candidate in candidates {
            if let plist = try? PropertyListSerialization.propertyList(from: candidate, options: [], format: nil) as? [String: Any] {
                return unwrapPairingRecord(plist)
            }
            if let json = try? JSONSerialization.jsonObject(with: candidate, options: []) as? [String: Any] {
                return normalizeJSONPairingDictionary(unwrapPairingRecord(json))
            }
        }
        return nil
    }

    private static func unwrapPairingRecord(_ dict: [String: Any]) -> [String: Any] {
        for key in ["PairRecord", "pair_record", "PairingRecord", "pairing_record", "pairing", "PairingFile", "pairing_file", "record"] {
            if let nested = dict[key] as? [String: Any] {
                return nested
            }
        }
        if dict.count == 1, let onlyNested = dict.values.first as? [String: Any] {
            return onlyNested
        }
        return dict
    }

    private static func normalizeJSONPairingDictionary(_ dict: [String: Any]) -> [String: Any] {
        var out = dict
        let dataKeys = [
            "HostCertificate", "HostPrivateKey",
            "RootCertificate", "RootPrivateKey",
            "DeviceCertificate", "EscrowBag",
            "public_key", "private_key", "alt_irk", "remote_unlock_host_key",
        ]
        for key in dataKeys {
            guard let str = dict[key] as? String else { continue }
            if let raw = Data(base64Encoded: str, options: .ignoreUnknownCharacters), !raw.isEmpty {
                out[key] = raw
            } else if let utf8 = str.data(using: .utf8), !utf8.isEmpty {
                out[key] = utf8
            }
        }
        return out
    }

    func removeManagedPairingFile() {
        try? fileManager.removeItem(at: managedPairingURL)
    }

    // MARK: - Tunnel / Host Discovery

    func resolveCandidateHosts(probeReachability: Bool = true) -> [String] {
        var seen = Set<String>()
        var candidates: [String] = []
        func appendCandidate(_ host: String) {
            let trimmed = host.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, seen.insert(trimmed).inserted else { return }
            candidates.append(trimmed)
        }

        if !customTargetHost.isEmpty {
            appendCandidate(customTargetHost)
        }

        let detected = Self.detectTunnelInterfaces(probePorts: probeReachability)
        for iface in detected.sorted(by: { lhs, rhs in
            if lhs.isReachable != rhs.isReachable { return lhs.isReachable && !rhs.isReachable }
            return lhs.name < rhs.name
        }) {
            appendCandidate(iface.address)
        }

        if preferLoopbackProbe {
            appendCandidate("127.0.0.1")
        }
        appendCandidate("10.7.0.1")
        appendCandidate("10.7.1.1")
        return candidates
    }

    func prepareSession(client overrideClient: AirliftClientProtocol? = nil) throws -> AirliftSessionConfig {
        let activeClient = overrideClient ?? self.client

        if let provider = activeExternalProvider {
            let config = try provider.resolveSessionConfig()
            guard fileManager.fileExists(atPath: config.pairingFileURL.path) else {
                throw AirliftServiceError.missingPairingFile
            }
            if config.targetHosts.isEmpty {
                activeClient.clearTargetHosts()
            } else {
                _ = activeClient.setTargetHosts(config.targetHosts)
            }
            return config
        }

        guard let pairingURL = activePairingFileURL(),
              fileManager.fileExists(atPath: pairingURL.path) else {
            throw AirliftServiceError.missingPairingFile
        }

        let hosts = resolveCandidateHosts(probeReachability: true)
        if !hosts.isEmpty {
            _ = activeClient.setTargetHosts(hosts)
        } else {
            activeClient.clearTargetHosts()
        }

        let label = !customTargetHost.isEmpty
            ? "Custom Host (\(customTargetHost))"
            : "Auto Host / Fallback (\(hosts.first ?? "default"))"

        return AirliftSessionConfig(
            pairingFileURL: pairingURL,
            targetHosts: hosts,
            transportLabel: label,
            isExternalProvider: false
        )
    }

    @discardableResult
    func respringDevice(log: ((String) -> Void)? = nil) throws -> Bool {
        let session = try prepareSession()
        log?("[AirLift] Respring via \(session.transportLabel)...")
        try client.respring(pairingPath: session.pairingFileURL.path, log: log)
        return true
    }

    // MARK: - Interface Probing (POSIX/Darwin, no LocalDevVPN hard dependency)

    static func detectTunnelInterfaces(probePorts: Bool = false) -> [AirliftDetectedInterface] {
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return [] }
        defer { freeifaddrs(first) }

        var results: [AirliftDetectedInterface] = []
        var ptr: UnsafeMutablePointer<ifaddrs>? = first
        while let current = ptr {
            defer { ptr = current.pointee.ifa_next }
            let flags = Int32(current.pointee.ifa_flags)
            guard (flags & IFF_UP) != 0,
                  let addr = current.pointee.ifa_addr else { continue }
            let family = addr.pointee.sa_family
            guard family == UInt8(AF_INET) || family == UInt8(AF_INET6) else { continue }

            let name = String(cString: current.pointee.ifa_name)
            let isTunnel = name.hasPrefix("utun")
                || name.hasPrefix("ipsec")
                || name.hasPrefix("tap")
                || name.hasPrefix("ppp")
            guard isTunnel else { continue }

            var hostBuf = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            let len = socklen_t(addr.pointee.sa_len)
            guard getnameinfo(addr, len, &hostBuf, socklen_t(hostBuf.count), nil, 0, NI_NUMERICHOST) == 0 else {
                continue
            }
            var ip = String(cString: hostBuf)
            if let pct = ip.firstIndex(of: "%") {
                ip = String(ip[..<pct])
            }
            if family == UInt8(AF_INET6), !ip.hasPrefix("fd") {
                continue
            }

            let lockdown = probePorts ? probeTCP(host: ip, port: 62078, timeoutMs: 250) : false
            let rsd = probePorts ? probeTCP(host: ip, port: 49152, timeoutMs: 250) : false
            results.append(AirliftDetectedInterface(
                name: name,
                address: ip,
                lockdownReachable: lockdown,
                rsdReachable: rsd
            ))
        }
        return results
    }

    static func probeTCP(host: String, port: UInt16, timeoutMs: Int32 = 300) -> Bool {
        var hints = addrinfo(
            ai_flags: AI_NUMERICHOST,
            ai_family: AF_UNSPEC,
            ai_socktype: SOCK_STREAM,
            ai_protocol: IPPROTO_TCP,
            ai_addrlen: 0,
            ai_canonname: nil,
            ai_addr: nil,
            ai_next: nil
        )
        var res: UnsafeMutablePointer<addrinfo>?
        let portString = String(port)
        guard getaddrinfo(host, portString, &hints, &res) == 0, let info = res else { return false }
        defer { freeaddrinfo(res) }

        let sock = Darwin.socket(info.pointee.ai_family, info.pointee.ai_socktype, info.pointee.ai_protocol)
        guard sock >= 0 else { return false }
        defer { Darwin.close(sock) }

        let flags = fcntl(sock, F_GETFL, 0)
        _ = fcntl(sock, F_SETFL, flags | O_NONBLOCK)

        let rc = Darwin.connect(sock, info.pointee.ai_addr, info.pointee.ai_addrlen)
        if rc == 0 { return true }
        if errno != EINPROGRESS { return false }

        var pfd = pollfd(fd: sock, events: Int16(POLLOUT), revents: 0)
        guard poll(&pfd, 1, timeoutMs) > 0 else { return false }

        var sockErr: Int32 = 0
        var errLen = socklen_t(MemoryLayout<Int32>.size)
        guard getsockopt(sock, SOL_SOCKET, SO_ERROR, &sockErr, &errLen) == 0 else { return false }
        return sockErr == 0
    }
}
