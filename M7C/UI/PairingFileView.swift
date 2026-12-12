// M7C10: create and manage the device's remote pairing file.
// GPL-3.0-or-later.

import BackgroundTasks
import Foundation
import Network
import SwiftUI
import UIKit

@MainActor
final class M7CPairingController: NSObject, ObservableObject, NetServiceDelegate {
    static let shared = M7CPairingController()
    private static let taskIdentifier = "vn.iosvn.m7c10.pairing"

    enum Phase: Equatable {
        case idle
        case requestingLocalNetwork
        case starting
        case waiting
        case showingPIN(String)
        case paired(String)
        case cancelling
        case failed(String)
    }

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var hasPairingFile = M7CPairingStore.hasPairingFile

    private let localNetwork = M7CPairingLocalNetworkAuthorization()
    private var netService: NetService?
    private var session: OpaquePointer?
    private var continuedTask: BGContinuedProcessingTask?
    private var taskRegistered = false
    private var pairingStarted = false
    private var continuedTaskFinished = false
    private var userCancelled = false
    private var cancellationError: String?
    private var transportError: String?

    private override init() {
        super.init()
    }

    func registerBackgroundTask() {
        guard #available(iOS 26.0, *), !taskRegistered else { return }
        taskRegistered = true
        let registered = BGTaskScheduler.shared.register(
            forTaskWithIdentifier: Self.taskIdentifier,
            using: DispatchQueue.main
        ) { [weak self] task in
            guard let task = task as? BGContinuedProcessingTask else {
                task.setTaskCompleted(success: false)
                return
            }
            Task { @MainActor [weak self] in
                self?.run(task: task)
            }
        }
        if !registered {
            m7c_log("pairing: could not register the continued-processing task")
        }
    }

    var isPairing: Bool {
        pairingStarted || phase == .requestingLocalNetwork || phase == .starting || phase == .waiting
            || isShowingPIN || phase == .cancelling
    }

    private var isShowingPIN: Bool {
        if case .showingPIN = phase { return true }
        return false
    }

    func start() {
        guard !isPairing else { return }
        guard #available(iOS 27.0, *) else {
            phase = .failed(AppLanguage.current.text("m7c.pairing.ios27_required"))
            return
        }
        phase = .requestingLocalNetwork
        userCancelled = false
        cancellationError = nil
        transportError = nil

        Task {
            let authorized = await localNetwork.request()
            guard !userCancelled else { return }
            guard authorized else {
                phase = .failed(AppLanguage.current.text("m7c.pairing.local_network_denied"))
                return
            }
            submitContinuedTask()
        }
    }

    func cancel() {
        userCancelled = true
        localNetwork.cancel()
        if #available(iOS 26.0, *) {
            BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Self.taskIdentifier)
        }
        if let session {
            m7c_pairing_session_cancel(session)
            phase = .cancelling
            return
        }
        stopAdvertising()
        if let continuedTask { finish(task: continuedTask, success: false) }
        if !pairingStarted { continuedTask = nil }
        phase = cancellationError.map(Phase.failed) ?? .idle
    }

    func deletePairingFile() {
        do {
            try M7CPairingStore.deletePairingFile()
            hasPairingFile = false
            if case .paired = phase { phase = .idle }
        } catch {
            phase = .failed(error.localizedDescription)
        }
    }

    private func submitContinuedTask() {
        guard #available(iOS 26.0, *) else {
            phase = .failed(AppLanguage.current.text("m7c.pairing.ios27_required"))
            return
        }
        let request = BGContinuedProcessingTaskRequest(
            identifier: Self.taskIdentifier,
            title: "M7C10 Pairing",
            subtitle: "Waiting for Developer Mode confirmation"
        )
        // Pairing must begin while the app is foregrounded so its task can
        // continue when Settings opens. A queued request could start later,
        // after the foreground fallback had already started a second session.
        request.strategy = .fail
        phase = .starting
        do {
            try BGTaskScheduler.shared.submit(request)
        } catch {
            m7c_log("pairing: continued-processing task unavailable: \(error.localizedDescription)")
            phase = .failed(AppLanguage.current.text("m7c.pairing.background_failed"))
        }
    }

    private func run(task: BGContinuedProcessingTask?) {
        guard !userCancelled else {
            task?.setTaskCompleted(success: false)
            return
        }
        guard !pairingStarted else {
            task?.setTaskCompleted(success: false)
            return
        }
        pairingStarted = true
        continuedTask = task
        continuedTaskFinished = false
        task?.progress.totalUnitCount = 100
        task?.progress.completedUnitCount = 5
        task?.expirationHandler = { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.cancellationError = AppLanguage.current.text("m7c.pairing.background_expired")
                self.cancel()
            }
        }

        do {
            let temporaryURL = try M7CPairingStore.temporaryURL()
            try? FileManager.default.removeItem(at: temporaryURL)
            guard let session = m7c_pairing_session_new() else {
                throw M7CPairingError.couldNotStart
            }
            self.session = session
            guard !userCancelled else {
                self.session = nil
                m7c_pairing_session_free(session)
                pairingStarted = false
                let cancellationError = self.cancellationError
                self.cancellationError = nil
                self.phase = cancellationError.map(Phase.failed) ?? .idle
                finish(task: task, success: false)
                return
            }
            let sessionBits = UInt(bitPattern: session)
            let contextBits = UInt(bitPattern: Unmanaged.passUnretained(self).toOpaque())
            let outputPath = temporaryURL.path
            DispatchQueue.global(qos: .userInitiated).async {
                guard let session = OpaquePointer(bitPattern: sessionBits) else { return }
                let context = UnsafeMutableRawPointer(bitPattern: contextBits)
                var result = M7CPairingResult()
                let code = outputPath.withCString { path in
                    m7c_pairing_session_run(session, path, m7cPairingReady, m7cPairingPIN, context, &result)
                }
                let error = result.error.map { String(cString: $0) }
                    ?? (code == 0 ? nil : AppLanguage.current.text("m7c.pairing.unknown_error"))
                let name = result.device_name.map { String(cString: $0) } ?? ""
                m7c_pairing_result_free(&result)

                DispatchQueue.main.async {
                    self.session = nil
                    self.stopAdvertising()
                    self.pairingStarted = false
                    if self.userCancelled {
                        let cancellationError = self.cancellationError
                        self.cancellationError = nil
                        self.phase = cancellationError.map(Phase.failed) ?? .idle
                        self.finish(task: task, success: false)
                        m7c_pairing_session_free(session)
                        return
                    }
                    if code == 0 {
                        do {
                            try M7CPairingStore.installPairingFile(from: temporaryURL)
                            self.hasPairingFile = true
                            self.phase = .paired(name.isEmpty ? "M7C10" : name)
                            task?.progress.completedUnitCount = 100
                            self.finish(task: task, success: true)
                        } catch {
                            try? FileManager.default.removeItem(at: temporaryURL)
                            self.phase = .failed(error.localizedDescription)
                            self.finish(task: task, success: false)
                        }
                    } else {
                        try? FileManager.default.removeItem(at: temporaryURL)
                        self.phase = .failed(self.transportError ?? error ?? AppLanguage.current.text("m7c.pairing.unknown_error"))
                        self.transportError = nil
                        self.finish(task: task, success: false)
                    }
                    m7c_pairing_session_free(session)
                }
            }
        } catch {
            pairingStarted = false
            phase = .failed(error.localizedDescription)
            finish(task: task, success: false)
        }
    }

    private func finish(task: BGContinuedProcessingTask?, success: Bool) {
        guard let task else { return }
        guard !continuedTaskFinished else { return }
        continuedTaskFinished = true
        task.expirationHandler = nil
        task.setTaskCompleted(success: success)
        if continuedTask === task { continuedTask = nil }
    }

    fileprivate func publish(serviceID: String, port: UInt16, txt: [String: Data]) {
        guard pairingStarted, !userCancelled else { return }
        stopAdvertising()
        transportError = nil
        let service = NetService(
            domain: "",
            type: "_remotepairing-pairable-host._tcp.",
            name: serviceID,
            port: Int32(port)
        )
        service.delegate = self
        service.setTXTRecord(NetService.data(fromTXTRecord: txt))
        netService = service
        service.publish()
    }

    nonisolated func netServiceDidPublish(_ sender: NetService) {
        Task { @MainActor [weak self] in
            guard let self, self.pairingStarted else { return }
            self.phase = .waiting
            if #available(iOS 26.0, *) {
                self.continuedTask?.progress.completedUnitCount = 20
                self.continuedTask?.updateTitle(
                    "M7C10 Pairing",
                    subtitle: "Open Developer Mode and pair with M7C10"
                )
            }
        }
    }

    nonisolated func netService(_ sender: NetService, didNotPublish errorDict: [String: NSNumber]) {
        let code = errorDict[NetService.errorCode]?.intValue ?? 0
        Task { @MainActor [weak self] in
            guard let self, self.pairingStarted else { return }
            self.transportError = AppLanguage.current.text("m7c.pairing.publish_failed") + " (\(code))"
            if let session = self.session { m7c_pairing_session_cancel(session) }
            self.phase = .failed(self.transportError ?? AppLanguage.current.text("m7c.pairing.publish_failed"))
        }
    }

    fileprivate func show(pin: String) {
        phase = .showingPIN(pin)
        if #available(iOS 26.0, *) {
            continuedTask?.progress.completedUnitCount = 50
            continuedTask?.updateTitle("M7C10 Pairing", subtitle: "Enter code \(pin) on this iPhone")
        }
    }

    private func stopAdvertising() {
        netService?.stop()
        netService?.delegate = nil
        netService = nil
    }

}

@MainActor
private final class M7CPairingLocalNetworkAuthorization {
    private var browser: NWBrowser?
    private var listener: NWListener?
    private var continuation: CheckedContinuation<Bool, Never>?
    private let probeType = "_m7c10probe._tcp"

    func request(timeout: TimeInterval = 35) async -> Bool {
        await withCheckedContinuation { continuation in
            self.continuation = continuation
            let parameters = NWParameters.tcp
            parameters.includePeerToPeer = true
            let listener = try? NWListener(using: parameters)
            listener?.service = NWListener.Service(name: "M7C10Probe", type: probeType)
            listener?.newConnectionHandler = { $0.cancel() }
            listener?.stateUpdateHandler = { [weak self] state in
                if case .failed = state {
                    Task { @MainActor [weak self] in self?.finish(false) }
                }
            }
            self.listener = listener

            let browser = NWBrowser(for: .bonjour(type: probeType, domain: nil), using: parameters)
            browser.stateUpdateHandler = { [weak self] state in
                if case .failed = state {
                    Task { @MainActor [weak self] in self?.finish(false) }
                }
            }
            browser.browseResultsChangedHandler = { [weak self] results, _ in
                guard !results.isEmpty else { return }
                Task { @MainActor [weak self] in self?.finish(true) }
            }
            self.browser = browser
            listener?.start(queue: .main)
            browser.start(queue: .main)
            DispatchQueue.main.asyncAfter(deadline: .now() + timeout) { [weak self] in
                MainActor.assumeIsolated { self?.finish(false) }
            }
        }
    }

    func cancel() {
        finish(false)
    }

    private func finish(_ authorized: Bool) {
        guard let continuation else { return }
        self.continuation = nil
        continuation.resume(returning: authorized)
        browser?.cancel()
        browser = nil
        listener?.cancel()
        listener = nil
    }
}

private enum M7CPairingStore {
    private static func directoryURL() throws -> URL {
        guard let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            throw M7CPairingError.storageUnavailable
        }
        let directory = support.appendingPathComponent("M7C10/Pairing", isDirectory: true)
        try FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: true,
            attributes: [.protectionKey: FileProtectionType.complete, .posixPermissions: NSNumber(value: 0o700)]
        )
        return directory
    }

    static var fileURL: URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return support.appendingPathComponent("M7C10/Pairing/rp_pairing_file.plist")
    }

    static var hasPairingFile: Bool {
        FileManager.default.fileExists(atPath: fileURL.path)
    }

    static func temporaryURL() throws -> URL {
        try directoryURL().appendingPathComponent("rp_pairing_file.pending.plist")
    }

    static func installPairingFile(from temporaryURL: URL) throws {
        let destination = fileURL
        let data = try Data(contentsOf: temporaryURL)
        try data.write(to: destination, options: [.atomic, .completeFileProtection])
        try FileManager.default.setAttributes(
            [.posixPermissions: NSNumber(value: 0o600)],
            ofItemAtPath: destination.path
        )
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var protectedDestination = destination
        try? protectedDestination.setResourceValues(values)
        try? FileManager.default.removeItem(at: temporaryURL)
    }

    static func deletePairingFile() throws {
        if hasPairingFile { try FileManager.default.removeItem(at: fileURL) }
    }
}

private enum M7CPairingError: LocalizedError {
    case couldNotStart
    case storageUnavailable

    var errorDescription: String? {
        switch self {
        case .couldNotStart: return AppLanguage.current.text("m7c.pairing.unknown_error")
        case .storageUnavailable: return AppLanguage.current.text("m7c.pairing.storage_unavailable")
        }
    }
}

private let m7cPairingReady: M7CPairingReadyCallback = { context, serviceID, port, keys, values, count in
    guard let context, let serviceID else { return }
    let controller = Unmanaged<M7CPairingController>.fromOpaque(context).takeUnretainedValue()
    let service = String(cString: serviceID)
    var txt: [String: Data] = [:]
    if let keys, let values {
        for index in 0..<Int(count) {
            guard let key = keys[index], let value = values[index] else { continue }
            txt[String(cString: key)] = Data(String(cString: value).utf8)
        }
    }
    DispatchQueue.main.async {
        MainActor.assumeIsolated {
            controller.publish(serviceID: service, port: port, txt: txt)
        }
    }
}

private let m7cPairingPIN: M7CPairingPinCallback = { context, pin in
    guard let context, let pin else { return }
    let controller = Unmanaged<M7CPairingController>.fromOpaque(context).takeUnretainedValue()
    let value = String(cString: pin)
    DispatchQueue.main.async {
        MainActor.assumeIsolated { controller.show(pin: value) }
    }
}

struct PairingFileView: View {
    @Environment(\.appLanguage) private var language
    let onClose: () -> Void

    @StateObject private var controller = M7CPairingController.shared
    @State private var confirmDelete = false
    @State private var exportingPairingFile = false

    var body: some View {
        NavigationStack {
            List {
                Section(language.text("m7c.pairing.status_title")) {
                    statusText
                    if case .showingPIN(let pin) = controller.phase {
                        Text(pin)
                            .font(.system(.title, design: .monospaced).weight(.bold))
                            .foregroundStyle(AppTheme.accent)
                            .accessibilityLabel(language.text("m7c.pairing.pin_accessibility", pin))
                    }
                    if controller.isPairing {
                        Button(role: .destructive) {
                            controller.cancel()
                        } label: {
                            Label(language.text("m7c.pairing.cancel"), systemImage: "xmark.circle")
                        }
                    } else {
                        Button {
                            controller.start()
                        } label: {
                            Label(language.text("m7c.pairing.start"), systemImage: "qrcode.viewfinder")
                        }
                        .disabled(!isSupported)
                    }
                    if controller.hasPairingFile {
                        Button {
                            exportingPairingFile = true
                        } label: {
                            Label(language.text("m7c.pairing.export"), systemImage: "square.and.arrow.up")
                        }
                        Button(role: .destructive) {
                            confirmDelete = true
                        } label: {
                            Label(language.text("m7c.pairing.delete"), systemImage: "trash")
                        }
                    }
                }
                Section(language.text("m7c.pairing.steps_title")) {
                    Text(language.text("m7c.pairing.steps"))
                        .font(.m7c(.footnote))
                        .foregroundStyle(AppTheme.textMuted)
                }
                Section(language.text("m7c.pairing.security_title")) {
                    Text(language.text("m7c.pairing.security"))
                        .font(.m7c(.footnote))
                        .foregroundStyle(AppTheme.textMuted)
                }
            }
            .listStyle(.insetGrouped)
            .m7cList()
            .navigationTitle(language.text("m7c.pairing.title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button(action: onClose) {
                        Image(systemName: "xmark")
                    }
                    .accessibilityLabel(language.text("m7c.close"))
                }
            }
            .confirmationDialog(
                language.text("m7c.pairing.delete_confirm"),
                isPresented: $confirmDelete,
                titleVisibility: .visible
            ) {
                Button(language.text("m7c.pairing.delete"), role: .destructive) {
                    controller.deletePairingFile()
                }
            }
            .sheet(isPresented: $exportingPairingFile) {
                M7CPairingShareSheet(activityItems: [M7CPairingStore.fileURL])
            }
        }
    }

    private var isSupported: Bool {
        if #available(iOS 27.0, *) { return true }
        return false
    }

    @ViewBuilder
    private var statusText: some View {
        switch controller.phase {
        case .idle:
            Text(language.text(controller.hasPairingFile ? "m7c.pairing.saved" : "m7c.pairing.empty"))
        case .requestingLocalNetwork:
            Text(language.text("m7c.pairing.requesting_network"))
        case .starting:
            Text(language.text("m7c.pairing.starting"))
        case .waiting:
            Text(language.text("m7c.pairing.waiting"))
        case .showingPIN:
            Text(language.text("m7c.pairing.enter_pin"))
        case .paired(let name):
            Text(language.text("m7c.pairing.done", name))
        case .cancelling:
            Text(language.text("m7c.pairing.cancelling"))
        case .failed(let message):
            Text(message).foregroundStyle(.red)
        }
    }
}

private struct M7CPairingShareSheet: UIViewControllerRepresentable {
    let activityItems: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: activityItems, applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
