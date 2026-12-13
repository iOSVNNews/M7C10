//
//  AirLiftTweaksView.swift
//  M7C10
//
//  AirLift features adapted from EnsWilde:
//  - In-app pairing, optional external providers, auto-detection & file import
//  - Apple Wallet card image & pass.json customization (with live syslog scan)
//  - Disable Call Recording announcement audio (backup/apply/restore)
//  - System Feature Flags manager (/var/preferences/FeatureFlags/Global.plist)
//
//  GPL-3.0-or-later.
//

import SwiftUI
import UIKit
import UniformTypeIdentifiers

private enum AirLiftSheet: Identifiable {
    case pairingImporter
    case pairingGuide
    case pairingCreator
    case editCard(AppleWalletCard)
    case manualAddCard
    case archiveImportCard
    case addCustomFlag

    var id: String {
        switch self {
        case .pairingImporter: return "pairingImporter"
        case .pairingGuide: return "pairingGuide"
        case .pairingCreator: return "pairingCreator"
        case .editCard(let card): return "edit:\(card.id)"
        case .manualAddCard: return "manualAddCard"
        case .archiveImportCard: return "archiveImportCard"
        case .addCustomFlag: return "addCustomFlag"
        }
    }
}

private struct AirLiftAlert: Identifiable {
    enum Kind {
        case message(title: String, body: String)
        case confirmApplyCallSilence
        case confirmRestoreCallSilence
        case confirmRestoreFeatureFlags
        case confirmRespring
    }

    let id = UUID()
    let kind: Kind
}

struct AirLiftTweaksView: View {
    @Environment(\.appLanguage) private var language

    let onOpenSettings: () -> Void
    let onOpenLogs: () -> Void

    private let transport = AirliftTransportManager.shared
    private let walletStore = AppleWalletStore.shared
    private let silenceService = CallRecordingSilenceService()
    private let flagsService = FeatureFlagsService()

    // Transport & Pairing State
    @State private var pairingMetadata: AirliftPairingMetadata?
    @State private var externalProviderName: String?
    @State private var detectedInterfaces: [AirliftDetectedInterface] = []
    @State private var customHostText: String = ""
    @State private var preferLoopback: Bool = true
    @State private var activeSheet: AirLiftSheet?

    // Apple Wallet State
    @State private var walletCards: [AppleWalletCard] = []
    @State private var isScanningCardID: Bool = false
    @State private var scanTask: Task<Void, Never>?

    // Call Recording Silence State
    @State private var callAudioStatus: CallRecordingAudioStatus = .unknown
    @State private var hasCallBackup: Bool = false

    // Feature Flags State
    @State private var featureFlags: [FeatureFlagDefinition] = []
    @State private var hasFlagsBackup: Bool = false

    // Execution State
    @State private var isBusy: Bool = false
    @State private var statusMessage: String?
    @State private var alert: AirLiftAlert?

    private static var pairingContentTypes: [UTType] {
        var types: [UTType] = [.item, .propertyList, .xml, .json, .data]
        if let mdp = UTType(filenameExtension: "mobiledevicepairing") {
            types.insert(mdp, at: 0)
        }
        return types
    }

    init(
        onOpenSettings: @escaping () -> Void = {},
        onOpenLogs: @escaping () -> Void = {}
    ) {
        self.onOpenSettings = onOpenSettings
        self.onOpenLogs = onOpenLogs
    }

    var body: some View {
        NavigationStack {
            List {
                transportSection
                walletSection
                callRecordingSection
                featureFlagsSection
                actionsSection
            }
            .listStyle(.insetGrouped)
            .m7cList()
            .navigationTitle(language.text("m7c.airlift.title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                AppUtilityToolbar(
                    language: language,
                    onOpenSettings: onOpenSettings,
                    onOpenLogs: onOpenLogs
                )
            }
            .overlay {
                if isBusy {
                    ZStack {
                        Color.black.opacity(0.45).ignoresSafeArea()
                        VStack(spacing: 12) {
                            ProgressView()
                            Text(statusMessage ?? language.text("tweaks.working"))
                                .font(.m7c(.subheadline))
                                .foregroundStyle(.primary)
                                .multilineTextAlignment(.center)
                        }
                        .padding(20)
                        .background(AppTheme.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(AppCardBorder())
                    }
                }
            }
            .alert(item: $alert) { item in
                buildAlert(item)
            }
            .sheet(item: $activeSheet) { sheet in
                switch sheet {
                case .pairingImporter:
                    FileDocumentPicker(
                        allowedContentTypes: Self.pairingContentTypes,
                        copiesSelectedDocument: true,
                        allowsMultipleSelection: false,
                        onSelection: { result in
                            let importedResult: Result<AirliftPairingMetadata, Error>
                            switch result {
                            case .failure(let error):
                                importedResult = .failure(error)
                            case .success(let urls):
                                if let first = urls.first {
                                    importedResult = Result { try transport.importPairingFile(from: first) }
                                } else {
                                    importedResult = .failure(AirliftServiceError.missingPairingFile)
                                }
                            }
                            activeSheet = nil
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                                switch importedResult {
                                case .failure(let error):
                                    showMessage(title: language.text("m7c.airlift.error"), body: error.localizedDescription)
                                case .success(let meta):
                                    pairingMetadata = meta
                                    refreshInterfaces()
                                    showMessage(title: language.text("m7c.airlift.done"), body: language.text("m7c.airlift.pairing_imported"))
                                }
                            }
                        },
                        onCancel: {
                            activeSheet = nil
                        }
                    )
                    .ignoresSafeArea()
                case .pairingGuide:
                    PairingGuideSheet()
                case .pairingCreator:
                    PairingFileView(onClose: { activeSheet = nil })
                case .editCard(let card):
                    WalletCardEditorSheet(card: card) { updated in
                        saveWalletCard(updated)
                    }
                case .manualAddCard:
                    WalletManualAddSheet(
                        isScanning: $isScanningCardID,
                        onStartScan: { onDetected in
                            startSyslogScan(onDetected: onDetected)
                        },
                        onCancelScan: {
                            scanTask?.cancel()
                            isScanningCardID = false
                        },
                        onSave: { newCard in
                            saveWalletCard(newCard)
                        }
                    )
                case .archiveImportCard:
                    WalletArchiveImportSheet { newCard in
                        saveWalletCard(newCard)
                    }
                case .addCustomFlag:
                    FeatureFlagCustomSheet { customFlag in
                        featureFlags.append(customFlag)
                        try? flagsService.saveFlags(featureFlags)
                    }
                }
            }
            .onAppear {
                reloadState()
            }
            .onReceive(M7CPairingController.shared.$hasPairingFile) { _ in
                pairingMetadata = transport.inspectPairingFile()
            }
            .onDisappear {
                scanTask?.cancel()
            }
        }
    }

    // MARK: - Sections

    private var transportSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    AppRowIcon(
                        systemName: externalProviderName != nil
                            ? "bolt.horizontal.circle.fill"
                            : (pairingMetadata != nil ? "doc.fill" : "antenna.radiowaves.left.and.right"),
                        tint: externalProviderName != nil ? .green : (pairingMetadata != nil ? AppTheme.accent : .orange)
                    )
                    VStack(alignment: .leading, spacing: 2) {
                        Text(transportStatusTitle)
                            .font(.m7c(.headline))
                        Text(transportStatusSubtitle)
                            .font(.m7c(.caption))
                            .foregroundStyle(.secondary)
                    }
                }

                if let meta = pairingMetadata {
                    VStack(alignment: .leading, spacing: 2) {
                        if let udid = meta.udid {
                            Text("UDID: \(udid)")
                                .font(.m7c(.caption2))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                        let certText = language.text(meta.hasHostCertificate ? "m7c.airlift.cert_ok" : "m7c.airlift.cert_missing")
                        Text("\(meta.fileURL.lastPathComponent) · \(certText)")
                            .font(.m7c(.caption2))
                            .foregroundStyle(.secondary)
                    }
                }

                if !detectedInterfaces.isEmpty {
                    Text(
                        detectedInterfaces.map { iface in
                            "\(iface.name) (\(iface.address))\(iface.isReachable ? " ✓" : "")"
                        }.joined(separator: "  ·  ")
                    )
                    .font(.m7c(.caption2))
                    .foregroundStyle(AppTheme.textMuted)
                }
            }
            .padding(.vertical, 2)

            Button {
                activeSheet = .pairingImporter
            } label: {
                Label(language.text("m7c.airlift.import_pairing"), systemImage: "doc.badge.plus")
            }

            Button {
                activeSheet = .pairingGuide
            } label: {
                Label(language.text("m7c.airlift.pairing_guide_btn"), systemImage: "questionmark.circle")
            }

            Button {
                activeSheet = .pairingCreator
            } label: {
                Label(language.text("m7c.pairing.start"), systemImage: "qrcode.viewfinder")
            }

            HStack {
                Text(language.text("m7c.airlift.custom_host"))
                    .font(.m7c(.subheadline))
                Spacer()
                TextField("127.0.0.1 / 10.7.0.1", text: $customHostText)
                    .font(.m7c(.subheadline))
                    .multilineTextAlignment(.trailing)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .onChange(of: customHostText) { _, newValue in
                        transport.customTargetHost = newValue
                    }
            }

            Toggle(isOn: $preferLoopback) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(language.text("m7c.airlift.loopback_probe"))
                        .font(.m7c(.subheadline))
                    Text(language.text("m7c.airlift.loopback_hint"))
                        .font(.m7c(.caption2))
                        .foregroundStyle(.secondary)
                }
            }
            .onChange(of: preferLoopback) { _, newValue in
                transport.preferLoopbackProbe = newValue
            }

            Button {
                refreshInterfaces()
            } label: {
                Label(language.text("m7c.airlift.probe_hosts"), systemImage: "arrow.triangle.2.circlepath")
            }
        } header: {
            Text(language.text("m7c.airlift.section.transport"))
        } footer: {
            Text(language.text("m7c.airlift.footer.transport"))
        }
    }

    private var walletSection: some View {
        Section {
            if walletCards.isEmpty {
                HStack(spacing: 10) {
                    AppRowIcon(systemName: "wallet.pass", tint: AppTheme.textMuted)
                    Text(language.text("m7c.airlift.wallet.empty"))
                        .font(.m7c(.subheadline))
                        .foregroundStyle(.secondary)
                }
            } else {
                ForEach($walletCards) { $card in
                    HStack(spacing: 12) {
                        AppRowIcon(
                            systemName: card.hasAnyImage ? "creditcard.fill" : "wallet.pass.fill",
                            tint: card.enabled ? AppTheme.accent : AppTheme.textMuted
                        )
                        VStack(alignment: .leading, spacing: 2) {
                            Text(card.name)
                                .font(.m7c(.subheadline))
                            Text(cardSubtitle(card))
                                .font(.m7c(.caption2))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                        Spacer()
                        Button {
                            activeSheet = .editCard(card)
                        } label: {
                            Image(systemName: "slider.horizontal.3")
                                .foregroundStyle(AppTheme.accent)
                        }
                        .buttonStyle(.borderless)

                        Toggle("", isOn: $card.enabled)
                            .labelsHidden()
                            .onChange(of: card.enabled) { _, _ in
                                try? walletStore.saveCards(walletCards)
                            }
                    }
                    .swipeActions(edge: .trailing) {
                        Button(role: .destructive) {
                            deleteWalletCard(id: card.id)
                        } label: {
                            Label(language.text("common.delete"), systemImage: "trash")
                        }
                    }
                }
            }

            HStack(spacing: 12) {
                Button {
                    activeSheet = .manualAddCard
                } label: {
                    Label(language.text("m7c.airlift.wallet.add_manual"), systemImage: "plus.circle")
                }

                Spacer()

                Button {
                    activeSheet = .archiveImportCard
                } label: {
                    Label(language.text("m7c.airlift.wallet.import_zip"), systemImage: "doc.zipper")
                }
                .buttonStyle(.bordered)
            }

            Button {
                applyWalletCards()
            } label: {
                Label(language.text("m7c.airlift.wallet.apply"), systemImage: "arrow.up.doc.fill")
            }
            .disabled(walletCards.filter(\.enabled).isEmpty || isBusy)
        } header: {
            Text(language.text("m7c.airlift.section.wallet"))
        } footer: {
            Text(language.text("m7c.airlift.footer.wallet"))
        }
    }

    private var callRecordingSection: some View {
        Section {
            HStack(spacing: 10) {
                AppRowIcon(
                    systemName: callAudioStatus == .silenced ? "speaker.slash.fill" : "waveform.path.ecg",
                    tint: callAudioStatus == .silenced ? .green : AppTheme.accent
                )
                VStack(alignment: .leading, spacing: 2) {
                    Text(callStatusTitle)
                        .font(.m7c(.subheadline))
                    Text(hasCallBackup ? language.text("m7c.airlift.backup_present") : language.text("m7c.airlift.backup_pending"))
                        .font(.m7c(.caption2))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button(language.text("m7c.airlift.check")) {
                    checkCallRecordingStatus()
                }
                .font(.m7c(.caption))
                .buttonStyle(.bordered)
            }

            Button {
                alert = AirLiftAlert(kind: .confirmApplyCallSilence)
            } label: {
                Label(language.text("m7c.airlift.call.apply"), systemImage: "speaker.slash")
            }
            .disabled(isBusy)

            Button(role: .destructive) {
                alert = AirLiftAlert(kind: .confirmRestoreCallSilence)
            } label: {
                Label(language.text("m7c.airlift.call.restore"), systemImage: "arrow.uturn.backward")
            }
            .disabled(!hasCallBackup || isBusy)
        } header: {
            Text(language.text("m7c.airlift.section.call"))
        } footer: {
            Text(language.text("m7c.airlift.footer.call"))
        }
    }

    private var featureFlagsSection: some View {
        Section {
            ForEach($featureFlags) { $flag in
                Toggle(isOn: $flag.enabled) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(flag.localizedTitle(language))
                            .font(.m7c(.subheadline))
                        Text("\(flag.domain): \(flag.keys.joined(separator: ", "))")
                            .font(.m7c(.caption2))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                }
                .onChange(of: flag.enabled) { _, _ in
                    try? flagsService.saveFlags(featureFlags)
                }
            }

            Button {
                activeSheet = .addCustomFlag
            } label: {
                Label(language.text("m7c.airlift.flags.add_custom"), systemImage: "plus")
            }

            Button {
                applyFeatureFlags()
            } label: {
                Label(language.text("m7c.airlift.flags.apply"), systemImage: "checkmark.seal.fill")
            }
            .disabled(isBusy)

            if hasFlagsBackup {
                Button(role: .destructive) {
                    alert = AirLiftAlert(kind: .confirmRestoreFeatureFlags)
                } label: {
                    Label(language.text("m7c.airlift.flags.restore"), systemImage: "arrow.uturn.backward")
                }
                .disabled(isBusy)
            }
        } header: {
            Text(language.text("m7c.airlift.section.flags"))
        } footer: {
            Text(language.text("m7c.airlift.footer.flags"))
        }
    }

    private var actionsSection: some View {
        Section {
            Button {
                alert = AirLiftAlert(kind: .confirmRespring)
            } label: {
                Label(language.text("m7c.airlift.respring"), systemImage: "arrow.clockwise.circle")
            }
            .disabled(isBusy)
        } footer: {
            Text(language.text("m7c.airlift.ios_limit_note"))
        }
    }

    // MARK: - Helpers & Derived Text

    private var transportStatusTitle: String {
        if let name = externalProviderName {
            return "\(language.text("m7c.airlift.provider_active")): \(name)"
        }
        if pairingMetadata != nil {
            return language.text("m7c.airlift.pairing_ready")
        }
        return language.text("m7c.airlift.pairing_needed")
    }

    private var transportStatusSubtitle: String {
        if externalProviderName != nil {
            return language.text("m7c.airlift.provider_external_subtitle")
        }
        if !customHostText.isEmpty {
            return "\(language.text("m7c.airlift.custom_host")): \(customHostText)"
        }
        if let reachable = detectedInterfaces.first(where: \.isReachable) {
            return "\(reachable.name) · \(reachable.address)"
        }
        return language.text(pairingMetadata != nil ? "m7c.pairing.saved" : "m7c.airlift.waiting_provider")
    }

    private var callStatusTitle: String {
        switch callAudioStatus {
        case .unknown:
            return language.text("m7c.airlift.call.status_unknown")
        case .stock:
            return language.text("m7c.airlift.call.status_stock")
        case .silenced:
            return language.text("m7c.airlift.call.status_silenced")
        case .partial(let silenced, let total):
            return "\(language.text("m7c.airlift.call.status_partial")) (\(silenced)/\(total))"
        }
    }

    private func cardSubtitle(_ card: AppleWalletCard) -> String {
        var parts = [card.id]
        if let suffix = card.primaryAccountSuffix, !suffix.isEmpty {
            parts.append("•••• \(suffix)")
        }
        return parts.joined(separator: " · ")
    }

    private func reloadState() {
        externalProviderName = transport.activeExternalProvider?.displayName
        pairingMetadata = transport.inspectPairingFile()
        customHostText = transport.customTargetHost
        preferLoopback = transport.preferLoopbackProbe
        walletCards = walletStore.loadCards()
        hasCallBackup = silenceService.hasBackup
        featureFlags = flagsService.loadFlags()
        hasFlagsBackup = flagsService.hasBackup
        refreshInterfaces()
    }

    private func refreshInterfaces() {
        DispatchQueue.global(qos: .userInitiated).async {
            let detected = AirliftTransportManager.detectTunnelInterfaces(probePorts: true)
            DispatchQueue.main.async {
                detectedInterfaces = detected
                externalProviderName = transport.activeExternalProvider?.displayName
                pairingMetadata = transport.inspectPairingFile()
            }
        }
    }

    private func saveWalletCard(_ card: AppleWalletCard) {
        do {
            walletCards = try walletStore.upsertCard(card)
        } catch {
            showMessage(title: language.text("m7c.airlift.error"), body: error.localizedDescription)
        }
    }

    private func deleteWalletCard(id: String) {
        do {
            walletCards = try walletStore.deleteCard(id: id)
        } catch {
            showMessage(title: language.text("m7c.airlift.error"), body: error.localizedDescription)
        }
    }

    private func startSyslogScan(onDetected: @escaping (String) -> Void) {
        scanTask?.cancel()
        isScanningCardID = true
        scanTask = Task {
            do {
                let cardID = try await AppleWalletService.scanCardID(timeout: 45, transport: transport)
                await MainActor.run {
                    isScanningCardID = false
                    onDetected(cardID)
                }
            } catch {
                await MainActor.run {
                    isScanningCardID = false
                    if !Task.isCancelled {
                        showMessage(title: language.text("m7c.airlift.error"), body: error.localizedDescription)
                    }
                }
            }
        }
    }

    private func applyWalletCards() {
        let cards = walletCards
        runAirLiftWork(status: language.text("m7c.airlift.wallet.applying")) {
            try AppleWalletService.applyCards(cards, transport: transport) { line in
                m7c_log(line)
            }
        } onSuccess: {
            showMessage(title: language.text("m7c.airlift.done"), body: language.text("m7c.airlift.wallet.applied"))
        }
    }

    private func checkCallRecordingStatus() {
        runAirLiftWork(status: language.text("m7c.airlift.checking")) {
            try silenceService.inspectStatus { line in
                m7c_log(line)
            }
        } onSuccessValue: { status in
            callAudioStatus = status
            hasCallBackup = silenceService.hasBackup
        }
    }

    private func applyCallRecordingSilence() {
        runAirLiftWork(status: language.text("m7c.airlift.call.applying")) {
            try silenceService.applySilence { line in
                m7c_log(line)
            }
        } onSuccess: {
            callAudioStatus = .silenced
            hasCallBackup = silenceService.hasBackup
            showMessage(title: language.text("m7c.airlift.done"), body: language.text("m7c.airlift.call.applied"))
        }
    }

    private func restoreCallRecordingOriginals() {
        runAirLiftWork(status: language.text("m7c.airlift.call.restoring")) {
            try silenceService.restoreOriginals { line in
                m7c_log(line)
            }
        } onSuccess: {
            callAudioStatus = .stock
            showMessage(title: language.text("m7c.airlift.done"), body: language.text("m7c.airlift.call.restored"))
        }
    }

    private func applyFeatureFlags() {
        let current = featureFlags
        runAirLiftWork(status: language.text("m7c.airlift.flags.applying")) {
            try flagsService.apply(flags: current) { line in
                m7c_log(line)
            }
        } onSuccess: {
            hasFlagsBackup = flagsService.hasBackup
            showMessage(title: language.text("m7c.airlift.done"), body: language.text("m7c.airlift.flags.applied"))
        }
    }

    private func restoreFeatureFlags() {
        runAirLiftWork(status: language.text("m7c.airlift.flags.restoring")) {
            try flagsService.restoreOriginal { line in
                m7c_log(line)
            }
        } onSuccess: {
            showMessage(title: language.text("m7c.airlift.done"), body: language.text("m7c.airlift.flags.restored"))
        }
    }

    private func performRespring() {
        isBusy = true
        statusMessage = language.text("tweaks.respringing")
        RespringHelper.respringBestAvailable {
            isBusy = false
            statusMessage = nil
        }
    }

    private func runAirLiftWork(
        status: String,
        work: @escaping () throws -> Void,
        onSuccess: @escaping () -> Void
    ) {
        isBusy = true
        statusMessage = status
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                try work()
                DispatchQueue.main.async {
                    isBusy = false
                    statusMessage = nil
                    onSuccess()
                }
            } catch {
                DispatchQueue.main.async {
                    isBusy = false
                    statusMessage = nil
                    showMessage(title: language.text("m7c.airlift.error"), body: error.localizedDescription)
                }
            }
        }
    }

    private func runAirLiftWork<T>(
        status: String,
        work: @escaping () throws -> T,
        onSuccessValue: @escaping (T) -> Void
    ) {
        isBusy = true
        statusMessage = status
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                let value = try work()
                DispatchQueue.main.async {
                    isBusy = false
                    statusMessage = nil
                    onSuccessValue(value)
                }
            } catch {
                DispatchQueue.main.async {
                    isBusy = false
                    statusMessage = nil
                    showMessage(title: language.text("m7c.airlift.error"), body: error.localizedDescription)
                }
            }
        }
    }

    private func showMessage(title: String, body: String) {
        alert = AirLiftAlert(kind: .message(title: title, body: body))
    }

    private func buildAlert(_ item: AirLiftAlert) -> Alert {
        switch item.kind {
        case .message(let title, let body):
            return Alert(
                title: Text(title),
                message: Text(body),
                dismissButton: .default(Text(language.text("common.ok")))
            )
        case .confirmApplyCallSilence:
            return Alert(
                title: Text(language.text("m7c.airlift.call.apply")),
                message: Text(language.text("m7c.airlift.call.confirm_apply")),
                primaryButton: .default(Text(language.text("m7c.airlift.apply"))) { applyCallRecordingSilence() },
                secondaryButton: .cancel(Text(language.text("common.cancel")))
            )
        case .confirmRestoreCallSilence:
            return Alert(
                title: Text(language.text("m7c.airlift.call.restore")),
                message: Text(language.text("m7c.airlift.call.confirm_restore")),
                primaryButton: .destructive(Text(language.text("m7c.airlift.restore"))) { restoreCallRecordingOriginals() },
                secondaryButton: .cancel(Text(language.text("common.cancel")))
            )
        case .confirmRestoreFeatureFlags:
            return Alert(
                title: Text(language.text("m7c.airlift.flags.restore")),
                message: Text(language.text("m7c.airlift.flags.confirm_restore")),
                primaryButton: .destructive(Text(language.text("m7c.airlift.restore"))) { restoreFeatureFlags() },
                secondaryButton: .cancel(Text(language.text("common.cancel")))
            )
        case .confirmRespring:
            return Alert(
                title: Text(language.text("m7c.airlift.respring")),
                message: Text(language.text("m7c.airlift.confirm_respring")),
                primaryButton: .destructive(Text(language.text("m7c.airlift.respring"))) { performRespring() },
                secondaryButton: .cancel(Text(language.text("common.cancel")))
            )
        }
    }
}

// MARK: - Sheets

private struct PairingGuideSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appLanguage) private var language

    var body: some View {
        NavigationStack {
            List {
                Section(header: Text(language.text("m7c.airlift.guide.opt1_title"))) {
                    Text(language.text("m7c.airlift.guide.opt1_body"))
                        .font(.m7c(.subheadline))
                }
                Section(header: Text(language.text("m7c.airlift.guide.opt2_title"))) {
                    Text(language.text("m7c.airlift.guide.opt2_body"))
                        .font(.m7c(.subheadline))
                }
            }
            .listStyle(.insetGrouped)
            .m7cList()
            .navigationTitle(language.text("m7c.airlift.pairing_guide_btn"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(language.text("common.done")) { dismiss() }
                }
            }
        }
    }
}

private struct WalletCardEditorSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appLanguage) private var language

    @State private var card: AppleWalletCard
    @State private var suffixText: String
    @State private var showImageImporter = false
    @State private var previewImage: UIImage?

    let onSave: (AppleWalletCard) -> Void

    init(card: AppleWalletCard, onSave: @escaping (AppleWalletCard) -> Void) {
        _card = State(initialValue: card)
        _suffixText = State(initialValue: card.primaryAccountSuffix ?? "")
        if let data = card.backgroundImageData ?? card.frontFaceImageData {
            _previewImage = State(initialValue: UIImage(data: data))
        }
        self.onSave = onSave
    }

    var body: some View {
        NavigationStack {
            Form {
                Section(header: Text(language.text("m7c.airlift.wallet.card_section"))) {
                    TextField(language.text("m7c.airlift.wallet.name_placeholder"), text: $card.name)
                    Text(card.id)
                        .font(.m7c(.caption))
                        .foregroundStyle(.secondary)
                    Toggle(language.text("m7c.airlift.wallet.enabled"), isOn: $card.enabled)
                    Toggle(language.text("m7c.airlift.wallet.retina"), isOn: $card.useRetina)
                }

                Section(header: Text("pass.json")) {
                    TextField(language.text("m7c.airlift.wallet.suffix_placeholder"), text: $suffixText)
                        .keyboardType(.numbersAndPunctuation)
                }

                Section(header: Text(language.text("m7c.airlift.wallet.artwork_section"))) {
                    if let previewImage {
                        Image(uiImage: previewImage)
                            .resizable()
                            .scaledToFit()
                            .frame(maxHeight: 180)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    Button(language.text("m7c.airlift.wallet.pick_image")) {
                        showImageImporter = true
                    }
                }
            }
            .navigationTitle(card.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(language.text("common.cancel")) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(language.text("m7c.airlift.save")) {
                        card.setPrimaryAccountSuffix(suffixText)
                        onSave(card)
                        dismiss()
                    }
                }
            }
            .fileImporter(isPresented: $showImageImporter, allowedContentTypes: [.image]) { result in
                if case .success(let url) = result {
                    let accessed = url.startAccessingSecurityScopedResource()
                    defer { if accessed { url.stopAccessingSecurityScopedResource() } }
                    if let data = try? Data(contentsOf: url),
                       let img = UIImage(data: data),
                       let png = img.pngData() {
                        previewImage = img
                        card.backgroundImageData = png
                        card.frontFaceImageData = png
                        card.placeHolderImageData = png
                        card.previewImageData = png
                    }
                }
            }
        }
    }
}

private struct WalletManualAddSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appLanguage) private var language

    @Binding var isScanning: Bool
    let onStartScan: (@escaping (String) -> Void) -> Void
    let onCancelScan: () -> Void
    let onSave: (AppleWalletCard) -> Void

    @State private var cardID = ""
    @State private var cardName = ""

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField(language.text("m7c.airlift.wallet.id_placeholder"), text: $cardID)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                    TextField(language.text("m7c.airlift.wallet.name_optional"), text: $cardName)
                }

                Section {
                    if isScanning {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text(language.text("m7c.airlift.wallet.scanning"))
                                .font(.m7c(.subheadline))
                            Spacer()
                            Button(language.text("common.cancel")) {
                                onCancelScan()
                            }
                        }
                    } else {
                        Button {
                            onStartScan { detected in
                                cardID = detected
                                if cardName.isEmpty {
                                    cardName = "Card \(detected.prefix(8))"
                                }
                            }
                        } label: {
                            Label(language.text("m7c.airlift.wallet.scan_syslog"), systemImage: "wave.3.right")
                        }
                    }
                } footer: {
                    Text(language.text("m7c.airlift.wallet.scan_hint"))
                }
            }
            .navigationTitle(language.text("m7c.airlift.wallet.add_manual"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(language.text("common.cancel")) {
                        onCancelScan()
                        dismiss()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(language.text("m7c.airlift.save")) {
                        let id = cardID.trimmingCharacters(in: .whitespacesAndNewlines)
                        let name = cardName.trimmingCharacters(in: .whitespacesAndNewlines)
                        onSave(AppleWalletCard(id: id, name: name.isEmpty ? "Card \(id.prefix(8))" : name))
                        dismiss()
                    }
                    .disabled(cardID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }
}

private struct WalletArchiveImportSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appLanguage) private var language

    let onSave: (AppleWalletCard) -> Void

    @State private var cardID = ""
    @State private var cardName = ""
    @State private var showPicker = false
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField(language.text("m7c.airlift.wallet.id_placeholder"), text: $cardID)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                    TextField(language.text("m7c.airlift.wallet.name_optional"), text: $cardName)
                }
                Section {
                    Button(language.text("m7c.airlift.wallet.select_zip")) {
                        showPicker = true
                    }
                    .disabled(cardID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                if let errorMessage {
                    Section {
                        Text(errorMessage).foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle(language.text("m7c.airlift.wallet.import_zip"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(language.text("common.cancel")) { dismiss() }
                }
            }
            .fileImporter(isPresented: $showPicker, allowedContentTypes: [.zip, .data]) { result in
                switch result {
                case .failure(let error):
                    errorMessage = error.localizedDescription
                case .success(let url):
                    do {
                        let card = try AppleWalletStore.shared.importCardArchive(
                            from: url,
                            cardID: cardID,
                            cardName: cardName
                        )
                        onSave(card)
                        dismiss()
                    } catch {
                        errorMessage = error.localizedDescription
                    }
                }
            }
        }
    }
}

private struct FeatureFlagCustomSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appLanguage) private var language

    let onAdd: (FeatureFlagDefinition) -> Void

    @State private var name = ""
    @State private var domain = ""
    @State private var keysCSV = ""
    @State private var useNested = true

    var body: some View {
        NavigationStack {
            Form {
                TextField(language.text("m7c.airlift.flags.display_name"), text: $name)
                TextField(language.text("m7c.airlift.flags.domain_placeholder"), text: $domain)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                TextField(language.text("m7c.airlift.flags.keys_placeholder"), text: $keysCSV)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                Toggle(language.text("m7c.airlift.flags.nested_toggle"), isOn: $useNested)
            }
            .navigationTitle(language.text("m7c.airlift.flags.add_custom"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(language.text("common.cancel")) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(language.text("m7c.airlift.save")) {
                        let keys = keysCSV
                            .split(separator: ",")
                            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                            .filter { !$0.isEmpty }
                        let def = FeatureFlagDefinition(
                            name: name.isEmpty ? domain : name,
                            domain: domain.trimmingCharacters(in: .whitespacesAndNewlines),
                            keys: keys,
                            enabled: true,
                            disableOnEnable: false,
                            useNestedEnabledDict: useNested
                        )
                        onAdd(def)
                        dismiss()
                    }
                    .disabled(domain.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || keysCSV.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }
}
