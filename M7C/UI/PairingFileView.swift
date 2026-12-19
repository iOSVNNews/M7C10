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

    private var waitTask: Task<Void, Never>?
    @Published private(set) var phase: M7CPairingPhase = .idle {
        didSet {
            guard oldValue != phase else { return }
            waitTask?.cancel()
            waitTask = nil
            guard let limit = phase.waitLimit else { return }
            waitTask = Task { @MainActor [weak self] in
                do { try await Task.sleep(for: .seconds(limit.seconds)) }
                catch { return }
                guard !Task.isCancelled, let self,
                      let key = self.phase.timeoutMessage(workerStarted: self.pairingWorkerRunning) else { return }
                self.abandonPairing(message: AppLanguage.current.text(key))
            }
        }
    }
    @Published private(set) var hasPairingFile = M7CPairingStore.hasPairingFile

    private let localNetwork = M7CPairingLocalNetworkAuthorization()
    private var netService: NetService?
    private var continuedTask: BGContinuedProcessingTask?
    private var continuedFallbackTask: Task<Void, Never>?
    private var fallbackBackgroundTaskID: UIBackgroundTaskIdentifier = .invalid
    private var taskRegistered = false
    private var pairingStarted = false
    @Published private(set) var pairingWorkerRunning = false
    private var userCancelled = false
    private var activeAttemptID: UUID?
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
        pairingWorkerRunning || pairingStarted || phase == .requestingLocalNetwork || phase == .starting || phase == .waiting
            || isShowingPIN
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

    func stopWaiting() {
        guard phase.waitLimit != nil else { return }
        abandonPairing(message: AppLanguage.current.text("m7c.pairing.stopped"))
    }

    func refreshFileStatus() {
        guard !isPairing else { return }
        let saved = M7CPairingStore.hasPairingFile
        if saved != hasPairingFile {
            hasPairingFile = saved
            phase = .idle
        }
    }

    private func abandonPairing(message: String) {
        userCancelled = true
        activeAttemptID = nil
        continuedFallbackTask?.cancel()
        continuedFallbackTask = nil
        localNetwork.cancel()
        if #available(iOS 26.0, *) {
            BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Self.taskIdentifier)
        }
        stopAdvertising()
        endFallbackBackgroundTask()
        if let continuedTask { finish(task: continuedTask, success: false) }
        pairingStarted = false
        phase = .failed(message)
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
        phase = .starting
        continuedFallbackTask?.cancel()
        continuedFallbackTask = nil

        guard #available(iOS 26.0, *) else {
            startFallbackPairing()
            return
        }
        let request = BGContinuedProcessingTaskRequest(
            identifier: Self.taskIdentifier,
            title: "M7C10 Pairing",
            subtitle: AppLanguage.current.text("m7c.pairing.waiting_devmode")
        )
        // Prefer BGContinuedProcessingTask when available, but fall back
        // immediately to an in-process UIBackgroundTask if iOS defers or
        // rejects continued-processing scheduling (common without the
        // continued-processing entitlement / on sideloaded builds).
        request.strategy = .fail
        do {
            try BGTaskScheduler.shared.submit(request)
            continuedFallbackTask = Task { @MainActor [weak self] in
                do { try await Task.sleep(for: .milliseconds(350)) }
                catch { return }
                guard !Task.isCancelled, let self,
                      !self.userCancelled, self.phase == .starting, !self.pairingStarted else { return }
                m7c_log("pairing: continued-processing task did not start promptly; falling back to foreground execution")
                self.startFallbackPairing()
            }
        } catch {
            m7c_log("pairing: continued-processing task unavailable (\(error.localizedDescription)); falling back to foreground execution")
            startFallbackPairing()
        }
    }

    private func startFallbackPairing() {
        guard !userCancelled, phase == .starting, !pairingStarted else { return }
        continuedFallbackTask?.cancel()
        continuedFallbackTask = nil
        if #available(iOS 26.0, *) {
            BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Self.taskIdentifier)
        }
        beginFallbackBackgroundTask()
        run(task: nil)
    }

    private func beginFallbackBackgroundTask() {
        guard fallbackBackgroundTaskID == .invalid else { return }
        fallbackBackgroundTaskID = UIApplication.shared.beginBackgroundTask(withName: Self.taskIdentifier) { [weak self] in
            Task { @MainActor [weak self] in
                self?.endFallbackBackgroundTask()
            }
        }
    }

    private func endFallbackBackgroundTask() {
        guard fallbackBackgroundTaskID != .invalid else { return }
        let id = fallbackBackgroundTaskID
        fallbackBackgroundTaskID = .invalid
        UIApplication.shared.endBackgroundTask(id)
    }

    private func run(task: BGContinuedProcessingTask?) {
        continuedFallbackTask?.cancel()
        continuedFallbackTask = nil
        guard !userCancelled, phase == .starting else {
            task?.setTaskCompleted(success: false)
            endFallbackBackgroundTask()
            return
        }
        guard !pairingStarted else {
            task?.setTaskCompleted(success: false)
            return
        }
        if task != nil {
            endFallbackBackgroundTask()
        }
        pairingStarted = true
        continuedTask = task
        task?.progress.totalUnitCount = 100
        task?.progress.completedUnitCount = 5
        task?.expirationHandler = { [weak self, weak task] in
            Task { @MainActor [weak self, weak task] in
                guard let self, let task, self.continuedTask === task, self.pairingStarted else { return }
                self.abandonPairing(message: AppLanguage.current.text("m7c.pairing.background_expired"))
            }
        }

        do {
            let temporaryURL = try M7CPairingStore.temporaryURL()
            try? FileManager.default.removeItem(at: temporaryURL)
            let attemptID = UUID()
            activeAttemptID = attemptID
            let callbackContext = M7CPairingCallbackContext(controller: self, attemptID: attemptID)
            let contextBits = UInt(bitPattern: Unmanaged.passRetained(callbackContext).toOpaque())
            let outputPath = temporaryURL.path
            let hostAltIRK = UserDefaults.standard.string(forKey: "m7c.pairing.host_alt_irk") ?? ""
            pairingWorkerRunning = true
            DispatchQueue.global(qos: .userInitiated).async {
                let context = UnsafeMutableRawPointer(bitPattern: contextBits)
                var result = M7CAirliftPairingResult()
                let code = outputPath.withCString { path in
                    hostAltIRK.withCString { altIRK in
                        m7c_airlift_pairing_run_host(path, altIRK, m7cPairingReady, m7cPairingPIN, context, &result)
                    }
                }
                let error = result.error.map { String(cString: $0) }
                    ?? (code == 0 ? nil : AppLanguage.current.text("m7c.pairing.unknown_error"))
                let name = result.device_name.map { String(cString: $0) } ?? ""
                let altIRK = result.host_alt_irk_hex.map { String(cString: $0) }
                m7c_airlift_pairing_result_free(&result)
                if let context = UnsafeMutableRawPointer(bitPattern: contextBits) {
                    Unmanaged<M7CPairingCallbackContext>.fromOpaque(context).release()
                }

                DispatchQueue.main.async {
                    self.pairingWorkerRunning = false
                    guard self.activeAttemptID == attemptID else {
                        try? FileManager.default.removeItem(at: temporaryURL)
                        // Stop/timeout already finished this request on the main actor.
                        return
                    }
                    let task = self.continuedTask
                    self.activeAttemptID = nil
                    self.stopAdvertising()
                    self.pairingStarted = false
                    if self.userCancelled {
                        try? FileManager.default.removeItem(at: temporaryURL)
                        self.finish(task: task, success: false)
                        return
                    }
                    if code == 0 {
                        do {
                            try M7CPairingStore.installPairingFile(from: temporaryURL)
                            if let altIRK, !altIRK.isEmpty {
                                UserDefaults.standard.set(altIRK, forKey: "m7c.pairing.host_alt_irk")
                            }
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
                }
            }
        } catch {
            activeAttemptID = nil
            pairingStarted = false
            pairingWorkerRunning = false
            endFallbackBackgroundTask()
            phase = .failed(error.localizedDescription)
            finish(task: task, success: false)
        }
    }

    private func finish(task: BGContinuedProcessingTask?, success: Bool) {
        endFallbackBackgroundTask()
        guard let task, continuedTask === task else { return }
        continuedTask = nil
        task.expirationHandler = nil
        task.setTaskCompleted(success: success)
    }

    fileprivate func publish(serviceID: String, port: UInt16, txt: [String: Data], attemptID: UUID) {
        guard activeAttemptID == attemptID, pairingStarted, !userCancelled else { return }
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
            guard let self, self.netService === sender, self.pairingStarted else { return }
            guard self.phase.canShowWaiting else { return }
            self.phase = .waiting
            if #available(iOS 26.0, *) {
                self.continuedTask?.progress.completedUnitCount = 20
                self.continuedTask?.updateTitle(
                    "M7C10 Pairing",
                    subtitle: AppLanguage.current.text("m7c.pairing.open_devmode")
                )
            }
        }
    }

    nonisolated func netService(_ sender: NetService, didNotPublish errorDict: [String: NSNumber]) {
        let code = errorDict[NetService.errorCode]?.intValue ?? 0
        Task { @MainActor [weak self] in
            guard let self, self.netService === sender, self.pairingStarted else { return }
            let message = AppLanguage.current.text("m7c.pairing.publish_failed") + " (\(code))"
            self.transportError = message
            self.abandonPairing(message: message)
        }
    }

    fileprivate func show(pin: String, attemptID: UUID) {
        guard activeAttemptID == attemptID, pairingStarted, !userCancelled else { return }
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

private final class M7CPairingCallbackContext: @unchecked Sendable {
    weak var controller: M7CPairingController?
    let attemptID: UUID

    init(controller: M7CPairingController, attemptID: UUID) {
        self.controller = controller
        self.attemptID = attemptID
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
        let directory = fileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: true,
            attributes: [.protectionKey: FileProtectionType.complete, .posixPermissions: NSNumber(value: 0o700)]
        )
        return directory
    }

    static var fileURL: URL {
        AirliftTransportManager.shared.managedPairingURL
    }

    static var hasPairingFile: Bool {
        FileManager.default.fileExists(atPath: fileURL.path)
    }

    static func temporaryURL() throws -> URL {
        try directoryURL().appendingPathComponent("pairingFile.pending.plist")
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

private let m7cPairingReady: M7CAirliftPairReadyCallback = { context, serviceID, port, keys, values, count in
    guard let context, let serviceID else { return }
    let callbackContext = Unmanaged<M7CPairingCallbackContext>.fromOpaque(context).takeUnretainedValue()
    guard let controller = callbackContext.controller else { return }
    let service = String(cString: serviceID)
    let attemptID = callbackContext.attemptID
    var txt: [String: Data] = [:]
    if let keys, let values {
        for index in 0..<Int(count) {
            guard let key = keys[index], let value = values[index] else { continue }
            txt[String(cString: key)] = Data(String(cString: value).utf8)
        }
    }
    DispatchQueue.main.async {
        MainActor.assumeIsolated {
            controller.publish(serviceID: service, port: port, txt: txt, attemptID: attemptID)
        }
    }
}

private let m7cPairingPIN: M7CAirliftPairPinCallback = { context, pin in
    guard let context, let pin else { return }
    let callbackContext = Unmanaged<M7CPairingCallbackContext>.fromOpaque(context).takeUnretainedValue()
    guard let controller = callbackContext.controller else { return }
    let value = String(cString: pin)
    let attemptID = callbackContext.attemptID
    DispatchQueue.main.async {
        MainActor.assumeIsolated { controller.show(pin: value, attemptID: attemptID) }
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
                    HStack(alignment: .top, spacing: 12) {
                        if controller.phase.waitLimit != nil || controller.phase == .requestingLocalNetwork {
                            ProgressView().controlSize(.small)
                        }
                        statusText
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if case .showingPIN(let pin) = controller.phase {
                        Text(pin)
                            .font(.system(.title, design: .monospaced).weight(.bold))
                            .foregroundStyle(AppTheme.accent)
                            .privacySensitive()
                            .accessibilityLabel(language.text("m7c.pairing.pin_accessibility", pin))
                    }
                    if controller.phase.waitLimit != nil {
                        Button(language.text("m7c.pairing.stop"), role: .cancel) {
                            controller.stopWaiting()
                        }
                    } else if controller.pairingWorkerRunning {
                        Text(language.text("m7c.pairing.finishing"))
                            .font(.m7c(.footnote))
                            .foregroundStyle(.secondary)
                    } else if !controller.isPairing {
                        Button {
                            controller.start()
                        } label: {
                            Label(language.text("m7c.pairing.start"), systemImage: "qrcode.viewfinder")
                        }
                        .disabled(!isSupported)
                    }
                    if controller.hasPairingFile && !controller.isPairing {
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
                if !controller.isPairing {
                    Section(language.text("m7c.pairing.steps_title")) {
                        Text(language.text(isSupported ? "m7c.pairing.steps" : "m7c.pairing.ios27_required"))
                            .font(.m7c(.footnote))
                            .foregroundStyle(AppTheme.textMuted)
                    }
                }
                Section(language.text("m7c.pairing.security_title")) {
                    Text(language.text("m7c.pairing.security"))
                        .font(.m7c(.footnote))
                        .foregroundStyle(AppTheme.textMuted)
                }
            }
            .listStyle(.insetGrouped)
            .m7cList()
            .onAppear { controller.refreshFileStatus() }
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
