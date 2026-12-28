//
//  SystemTweaksView.swift
//  M7C10
//
//  MobileGestalt Tweaks, CacheExtra Editor, Config Tweaks (Footnote &
//  Supervision), and NeoSpring Respring in M7C10's GitHub-dark UI.
//  GPL-3.0-or-later.
//

import SwiftUI

private struct TweaksAlert: Identifiable {
    enum Kind {
        case message(title: String, body: String)
        case confirmResetGestalt
        case confirmRestoreGestalt
        case confirmRespring
    }
    let id = UUID()
    let kind: Kind
}

struct SystemTweaksView: View {
    @Environment(\.appLanguage) private var language

    let onOpenSettings: () -> Void
    let onOpenLogs: () -> Void

    private let service = SystemTweaksService()

    @State private var snapshot: MGDeviceSnapshot?
    @State private var gestaltError: String?
    @State private var configError: String?
    @State private var readingStatus = true

    @State private var selectedSubtypeID: Int = 0
    @State private var customSubtypeText: String = ""
    @State private var useCustomSubtype: Bool = false
    @State private var modelNameText: String = ""

    @State private var unlockChina: Bool = false
    @State private var wapiToWifi: Bool = false
    @State private var featureStates: [String: Bool] = [:]

    @State private var footnoteText: String = ""
    @State private var isSupervised: Bool = false
    @State private var organizationName: String = "M7C10"

    @State private var isBusy: Bool = false
    @State private var alert: TweaksAlert?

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
                statusSection
                mobileGestaltSection
                configTweaksSection
                actionsSection
            }
            .listStyle(.insetGrouped)
            .m7cList()
            .navigationTitle(language.text("tweaks.title"))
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
                            Text(language.text(readingStatus ? "tweaks.reading" : "tweaks.working"))
                                .font(.m7c(.subheadline))
                                .foregroundStyle(.primary)
                        }
                        .padding(20)
                        .background(AppTheme.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(AppCardBorder())
                    }
                }
            }
            .alert(item: $alert) { item in
                switch item.kind {
                case .message(let title, let body):
                    return Alert(
                        title: Text(title),
                        message: Text(body),
                        dismissButton: .default(Text(language.text("common.ok")))
                    )
                case .confirmRestoreGestalt:
                    return Alert(
                        title: Text(language.text("tweaks.mg.restore_title")),
                        message: Text(language.text("tweaks.mg.restore_message")),
                        primaryButton: .destructive(Text(language.text("tweaks.mg.restore"))) {
                            performRestoreGestalt()
                        },
                        secondaryButton: .cancel(Text(language.text("common.cancel")))
                    )
                case .confirmResetGestalt:
                    return Alert(
                        title: Text(language.text("tweaks.mg.reset_title")),
                        message: Text(language.text("tweaks.mg.reset_message")),
                        primaryButton: .destructive(Text(language.text("tweaks.mg.reset"))) {
                            performResetGestalt()
                        },
                        secondaryButton: .cancel(Text(language.text("common.cancel")))
                    )
                case .confirmRespring:
                    return Alert(
                        title: Text(language.text("tweaks.respring")),
                        message: Text(language.text("tweaks.respring_confirm")),
                        primaryButton: .destructive(Text(language.text("tweaks.respring"))) {
                            RespringHelper.respringBestAvailable()
                        },
                        secondaryButton: .cancel(Text(language.text("common.cancel")))
                    )
                }
            }
            .onAppear {
                loadAll()
            }
        }
    }

    private var bothLoaded: Bool {
        !readingStatus && snapshot != nil && configError == nil
    }

    // A missing or malformed file is not evidence of a permission failure.
    nonisolated private static func statusKey(for error: Error, denied: String) -> String {
        if let reason = error as? SystemTweaksError {
            switch reason {
            case .accessDenied: return denied
            case .missingFile: return "tweaks.status.missing"
            case .invalidPlist: return "tweaks.status.invalid"
            default: break
            }
        }
        return "tweaks.status.failed"
    }

    private var statusSection: some View {
        Section(language.text("tweaks.section.status")) {
            HStack(spacing: 12) {
                AppRowIcon(
                    systemName: readingStatus ? "hourglass" : (bothLoaded ? "checkmark.shield.fill" : "exclamationmark.triangle.fill"),
                    tint: bothLoaded ? .green : .orange
                )
                VStack(alignment: .leading, spacing: 2) {
                    Text(m7c_access_backend_name())
                        .font(.m7c(.headline))
                    Text("\(m7c_device_machine()) · iOS \(AppInfo.osVersion) (\(AppInfo.osBuild))")
                        .font(.caption.monospaced())
                        .foregroundStyle(AppTheme.textMuted)
                }
            }
            if readingStatus {
                Text(language.text("tweaks.reading"))
            } else if let snapshot {
                HStack {
                    Text(language.text("tweaks.mg.cache_status"))
                        .font(.m7c(.subheadline))
                    Spacer()
                    Text("\(snapshot.byteCount) B · \(snapshot.layout?.slotCount ?? 0) \(language.text("tweaks.mg.slots"))")
                        .font(.caption.monospaced())
                        .foregroundStyle(AppTheme.textMuted)
                }
            }
            if !readingStatus && !bothLoaded {
                Text(language.text("tweaks.status.limited"))
                    .font(.m7c(.footnote))
                    .foregroundStyle(.orange)
            }
            Button {
                loadAll()
            } label: {
                Label(language.text("tweaks.reload"), systemImage: "arrow.clockwise")
            }
            .disabled(isBusy || readingStatus)
        }
    }

    private var mobileGestaltSection: some View {
        Section {
            if readingStatus {
                ProgressView()
            } else if let snapshot {
                Picker(language.text("tweaks.mg.subtype"), selection: $selectedSubtypeID) {
                    ForEach(MGDeviceSubtypePreset.presets) { preset in
                        Text(preset.title).tag(preset.id)
                    }
                    Text(language.text("tweaks.mg.subtype_custom")).tag(-1)
                }
                .onChange(of: selectedSubtypeID) { _, newValue in
                    useCustomSubtype = (newValue == -1)
                }

                if useCustomSubtype {
                    TextField(language.text("tweaks.mg.subtype_placeholder"), text: $customSubtypeText)
                        .keyboardType(.numberPad)
                        .font(.body.monospaced())
                }

                HStack {
                    Text(language.text("tweaks.mg.model_name"))
                        .font(.m7c(.subheadline))
                    TextField(language.text("tweaks.mg.model_name_placeholder"), text: $modelNameText)
                        .multilineTextAlignment(.trailing)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }

                if let layout = snapshot.layout {
                    Toggle(language.text("tweaks.mg.unlock_china"), isOn: $unlockChina)
                    if layout.wapiIndex != nil {
                        Toggle(language.text("tweaks.mg.wapi_to_wifi"), isOn: $wapiToWifi)
                    }
                    ForEach(MGFeatureToggleDescriptor.curatedToggles) { item in
                        if layout.slotIndex(forKey: item.key) != nil {
                            Toggle(
                                language.text(item.titleKey),
                                isOn: Binding(
                                    get: { featureStates[item.key] ?? false },
                                    set: { featureStates[item.key] = $0 }
                                )
                            )
                        }
                    }
                } else {
                    Text(language.text("tweaks.mg.slots_unavailable"))
                        .font(.m7c(.footnote))
                        .foregroundStyle(AppTheme.textMuted)
                }

                NavigationLink {
                    CacheExtraEditorView(
                        initialEntries: Self.buildCacheExtraEntries(from: snapshot.cacheExtra),
                        service: service,
                        onApplied: { loadAll() }
                    )
                } label: {
                    Label(
                        language.text("tweaks.mg.manual_editor"),
                        systemImage: "list.bullet.rectangle"
                    )
                }

                Button {
                    performApplyMobileGestalt()
                } label: {
                    Label(language.text("tweaks.mg.apply"), systemImage: "checkmark.circle.fill")
                }
                .disabled(isBusy)

                if snapshot.hasOriginalBackup {
                    Button(role: .destructive) {
                        alert = TweaksAlert(kind: .confirmRestoreGestalt)
                    } label: {
                        Label(language.text("tweaks.mg.restore"), systemImage: "arrow.uturn.backward")
                    }
                    .disabled(isBusy)
                }

                Button(role: .destructive) {
                    alert = TweaksAlert(kind: .confirmResetGestalt)
                } label: {
                    Label(language.text("tweaks.mg.reset"), systemImage: "trash")
                }
                .disabled(isBusy)
            } else {
                Text(language.text(gestaltError ?? "tweaks.status.failed"))
                    .font(.m7c(.footnote))
                    .foregroundStyle(AppTheme.textMuted)
            }
        } header: {
            Text(language.text("tweaks.section.mobilegestalt"))
        } footer: {
            if !readingStatus && snapshot != nil {
                Text(language.text("tweaks.mg.footer"))
                    .font(.m7c(.footnote))
            }
        }
    }

    private var configTweaksSection: some View {
        Section {
            if readingStatus {
                ProgressView()
            } else if let configError {
                Text(language.text(configError))
                    .font(.m7c(.footnote))
                    .foregroundStyle(AppTheme.textMuted)
            } else {
                TextField(language.text("tweaks.config.footnote_placeholder"), text: $footnoteText)
                    .autocorrectionDisabled()

                Toggle(language.text("tweaks.config.supervised"), isOn: $isSupervised)

                if isSupervised {
                    TextField(language.text("tweaks.config.org_placeholder"), text: $organizationName)
                        .autocorrectionDisabled()
                }

                Button {
                    performApplyConfigTweaks()
                } label: {
                    Label(language.text("tweaks.config.apply"), systemImage: "slider.horizontal.3")
                }
                .disabled(isBusy)
            }
        } header: {
            Text(language.text("tweaks.section.config"))
        } footer: {
            if !readingStatus && configError == nil {
                Text(language.text("tweaks.config.footer"))
                    .font(.m7c(.footnote))
            }
        }
    }

    private var actionsSection: some View {
        Section {
            Button {
                alert = TweaksAlert(kind: .confirmRespring)
            } label: {
                Label(language.text("tweaks.respring"), systemImage: "arrow.triangle.2.circlepath")
                    .foregroundStyle(AppTheme.accent)
            }
        } header: {
            Text(language.text("tweaks.section.actions"))
        } footer: {
            Text(language.text("tweaks.respring_footer"))
                .font(.m7c(.footnote))
        }
    }

    private func loadAll() {
        guard !isBusy else { return }
        readingStatus = true
        isBusy = true
        DispatchQueue.global(qos: .userInitiated).async {
            var loadedSnap: MGDeviceSnapshot?
            var loadedMGError: String?
            do {
                loadedSnap = try service.loadMobileGestalt()
            } catch {
                loadedMGError = Self.statusKey(for: error, denied: "tweaks.mg.unavailable")
            }

            var loadedConfig: ConfigTweaksState?
            var loadedCfgError: String?
            do {
                loadedConfig = try service.loadConfigTweaks()
            } catch {
                loadedCfgError = Self.statusKey(for: error, denied: "tweaks.config.unavailable")
            }

            DispatchQueue.main.async {
                isBusy = false
                snapshot = loadedSnap
                gestaltError = loadedMGError
                configError = loadedCfgError
                readingStatus = false
                if let snap = loadedSnap {
                    hydrateMobileGestalt(snap)
                }
                if let cfg = loadedConfig {
                    footnoteText = cfg.footnoteText
                    isSupervised = cfg.isSupervised
                    organizationName = cfg.organizationName
                }
            }
        }
    }

    private func hydrateMobileGestalt(_ snap: MGDeviceSnapshot) {
        let extra = snap.cacheExtra
        if let subtype = (extra[MGWellKnownKey.artworkDeviceSubType] as? NSNumber)?.intValue {
            if MGDeviceSubtypePreset.presets.contains(where: { $0.id == subtype }) {
                selectedSubtypeID = subtype
                useCustomSubtype = false
            } else {
                selectedSubtypeID = -1
                useCustomSubtype = true
                customSubtypeText = String(subtype)
            }
        } else {
            selectedSubtypeID = 0
            useCustomSubtype = false
        }
        modelNameText = (extra[MGWellKnownKey.modelNameOuter2] as? String)
            ?? (extra[MGWellKnownKey.modelNameOuter1] as? String)
            ?? ""

        guard let layout = snap.layout, let cacheData = snap.cacheData else { return }
        if let gt = layout.readBooleanSlot(key: MGWellKnownKey.greenTea, in: cacheData),
           let ngt = layout.readBooleanSlot(key: MGWellKnownKey.notGreenTea, in: cacheData) {
            unlockChina = (!gt && ngt)
        }
        if let wapi = layout.readBooleanSlot(key: MGWellKnownKey.wapi, in: cacheData) {
            wapiToWifi = !wapi
        }
        var nextStates: [String: Bool] = [:]
        for item in MGFeatureToggleDescriptor.curatedToggles {
            if let val = layout.readBooleanSlot(key: item.key, in: cacheData) {
                nextStates[item.key] = item.invertValue ? !val : val
            }
        }
        featureStates = nextStates
    }

    private func performApplyMobileGestalt() {
        let subtype: Int? = {
            if selectedSubtypeID == -1 {
                return Int(customSubtypeText.trimmingCharacters(in: .whitespacesAndNewlines))
            }
            return selectedSubtypeID > 0 ? selectedSubtypeID : nil
        }()
        var slotUpdates: [String: Bool] = [:]
        if let layout = snapshot?.layout {
            for item in MGFeatureToggleDescriptor.curatedToggles where layout.slotIndex(forKey: item.key) != nil {
                if let uiState = featureStates[item.key] {
                    slotUpdates[item.key] = item.invertValue ? !uiState : uiState
                }
            }
        }
        let applyUnlock = snapshot?.layout != nil ? unlockChina : nil
        let applyWapi = snapshot?.layout?.wapiIndex != nil ? wapiToWifi : nil
        let model = modelNameText
        isBusy = true
        DispatchQueue.global(qos: .userInitiated).async {
            var errorMessage: String?
            do {
                try service.applyMobileGestalt(
                    subtypeOverride: subtype,
                    modelNameOverride: model,
                    unlockChinaRestrictions: applyUnlock,
                    wapiToWifi: applyWapi,
                    booleanSlotUpdates: slotUpdates,
                    cacheExtraUpdates: [:],
                    cacheExtraRemovals: []
                )
            } catch {
                errorMessage = error.localizedDescription
            }
            DispatchQueue.main.async {
                isBusy = false
                if let errorMessage {
                    alert = TweaksAlert(kind: .message(title: language.text("common.failed"), body: errorMessage))
                } else {
                    loadAll()
                    alert = TweaksAlert(kind: .message(
                        title: language.text("common.done"),
                        body: language.text("tweaks.mg.applied_message")
                    ))
                }
            }
        }
    }

    private func performRestoreGestalt() {
        isBusy = true
        DispatchQueue.global(qos: .userInitiated).async {
            var errorMessage: String?
            do {
                try service.restoreOriginalMobileGestalt()
            } catch {
                errorMessage = error.localizedDescription
            }
            DispatchQueue.main.async {
                isBusy = false
                if let errorMessage {
                    alert = TweaksAlert(kind: .message(title: language.text("common.failed"), body: errorMessage))
                } else {
                    loadAll()
                    alert = TweaksAlert(kind: .message(
                        title: language.text("common.done"),
                        body: language.text("tweaks.mg.restored_message")
                    ))
                }
            }
        }
    }

    private func performResetGestalt() {
        isBusy = true
        DispatchQueue.global(qos: .userInitiated).async {
            var errorMessage: String?
            do {
                try service.resetMobileGestaltCache()
            } catch {
                errorMessage = error.localizedDescription
            }
            DispatchQueue.main.async {
                isBusy = false
                if let errorMessage {
                    alert = TweaksAlert(kind: .message(title: language.text("common.failed"), body: errorMessage))
                } else {
                    loadAll()
                    alert = TweaksAlert(kind: .message(
                        title: language.text("common.done"),
                        body: language.text("tweaks.mg.reset_done_message")
                    ))
                }
            }
        }
    }

    private func performApplyConfigTweaks() {
        let state = ConfigTweaksState(
            footnoteText: footnoteText,
            isSupervised: isSupervised,
            organizationName: organizationName
        )
        isBusy = true
        DispatchQueue.global(qos: .userInitiated).async {
            var errorMessage: String?
            do {
                try service.applyConfigTweaks(state)
            } catch {
                errorMessage = error.localizedDescription
            }
            DispatchQueue.main.async {
                isBusy = false
                if let errorMessage {
                    alert = TweaksAlert(kind: .message(title: language.text("common.failed"), body: errorMessage))
                } else {
                    alert = TweaksAlert(kind: .message(
                        title: language.text("common.done"),
                        body: language.text("tweaks.config.applied_message")
                    ))
                }
            }
        }
    }

    private static func buildCacheExtraEntries(from dict: [String: Any]) -> [MGCacheExtraEntry] {
        dict.keys.sorted().compactMap { key in
            guard let val = dict[key] else { return nil }
            let kind = MGValueKind.detect(val)
            return MGCacheExtraEntry(key: key, kind: kind, text: kind.format(val))
        }
    }
}

private struct CacheExtraEditorView: View {
    @Environment(\.appLanguage) private var language

    @State private var entries: [MGCacheExtraEntry]
    @State private var searchText: String = ""
    @State private var showAddSheet: Bool = false
    @State private var newKey: String = ""
    @State private var newKind: MGValueKind = .string
    @State private var newValueText: String = ""
    @State private var pendingUpdates: [String: Any] = [:]
    @State private var pendingRemovals: Set<String> = []
    @State private var editingEntry: MGCacheExtraEntry?
    @State private var statusMessage: String?

    let service: SystemTweaksService
    let onApplied: () -> Void

    init(initialEntries: [MGCacheExtraEntry], service: SystemTweaksService, onApplied: @escaping () -> Void) {
        _entries = State(initialValue: initialEntries)
        self.service = service
        self.onApplied = onApplied
    }

    private var filteredEntries: [MGCacheExtraEntry] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return entries }
        return entries.filter {
            $0.key.localizedCaseInsensitiveContains(q) || $0.text.localizedCaseInsensitiveContains(q)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            AppSearchField(
                text: $searchText,
                prompt: language.text("tweaks.mg.search_keys"),
                clearLabel: language.text("common.clear")
            )
            Divider()
            List {
                ForEach(filteredEntries) { entry in
                    Button {
                        editingEntry = entry
                    } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            HStack {
                                Text(entry.key)
                                    .font(.subheadline.monospaced())
                                    .foregroundStyle(.primary)
                                Spacer()
                                Text(entry.kind.rawValue)
                                    .font(.caption.monospaced())
                                    .foregroundStyle(AppTheme.accent)
                            }
                            Text(entry.text)
                                .font(.caption.monospaced())
                                .foregroundStyle(AppTheme.textMuted)
                                .lineLimit(2)
                        }
                    }
                    .swipeActions {
                        Button(role: .destructive) {
                            pendingRemovals.insert(entry.key)
                            pendingUpdates.removeValue(forKey: entry.key)
                            entries.removeAll { $0.key == entry.key }
                        } label: {
                            Label(language.text("common.delete"), systemImage: "trash")
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .m7cList()
        }
        .navigationTitle(language.text("tweaks.mg.cache_extra_title"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .navigationBarTrailing) {
                Button {
                    newKey = ""
                    newKind = .string
                    newValueText = ""
                    showAddSheet = true
                } label: {
                    Image(systemName: "plus")
                }
                Button(language.text("tweaks.mg.save")) {
                    applyManualChanges()
                }
                .disabled(pendingUpdates.isEmpty && pendingRemovals.isEmpty)
            }
        }
        .sheet(isPresented: $showAddSheet) {
            NavigationStack {
                Form {
                    TextField(language.text("tweaks.mg.key_placeholder"), text: $newKey)
                        .font(.body.monospaced())
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Picker(language.text("tweaks.mg.type_label"), selection: $newKind) {
                        ForEach(MGValueKind.allCases) { kind in
                            Text(kind.rawValue).tag(kind)
                        }
                    }
                    TextEditor(text: $newValueText)
                        .font(.body.monospaced())
                        .frame(minHeight: 120)
                }
                .m7cList()
                .navigationTitle(language.text("tweaks.mg.add_key_title"))
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(language.text("common.cancel")) { showAddSheet = false }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button(language.text("common.done")) {
                            let key = newKey.trimmingCharacters(in: .whitespacesAndNewlines)
                            guard !key.isEmpty else { return }
                            do {
                                let parsed = try newKind.parse(newValueText)
                                pendingUpdates[key] = parsed
                                pendingRemovals.remove(key)
                                entries.removeAll { $0.key == key }
                                entries.append(MGCacheExtraEntry(key: key, kind: newKind, text: newKind.format(parsed)))
                                entries.sort { $0.key < $1.key }
                                showAddSheet = false
                            } catch {
                                statusMessage = error.localizedDescription
                            }
                        }
                    }
                }
            }
        }
        .sheet(item: $editingEntry) { entry in
            CacheExtraValueEditSheet(entry: entry) { updatedKind, parsed, formatted in
                pendingUpdates[entry.key] = parsed
                pendingRemovals.remove(entry.key)
                if let idx = entries.firstIndex(where: { $0.id == entry.id }) {
                    entries[idx] = MGCacheExtraEntry(key: entry.key, kind: updatedKind, text: formatted)
                }
            }
        }
        .alert(
            language.text("tweaks.section.mobilegestalt"),
            isPresented: Binding(get: { statusMessage != nil }, set: { if !$0 { statusMessage = nil } })
        ) {
            Button(language.text("common.ok"), role: .cancel) { statusMessage = nil }
        } message: {
            Text(statusMessage ?? "")
        }
    }

    private func applyManualChanges() {
        let updates = pendingUpdates
        let removals = pendingRemovals
        DispatchQueue.global(qos: .userInitiated).async {
            var errorText: String?
            do {
                try service.applyMobileGestalt(
                    subtypeOverride: nil,
                    modelNameOverride: nil,
                    unlockChinaRestrictions: nil,
                    wapiToWifi: nil,
                    booleanSlotUpdates: [:],
                    cacheExtraUpdates: updates,
                    cacheExtraRemovals: removals
                )
            } catch {
                errorText = error.localizedDescription
            }
            DispatchQueue.main.async {
                if let errorText {
                    statusMessage = errorText
                } else {
                    pendingUpdates.removeAll()
                    pendingRemovals.removeAll()
                    onApplied()
                    statusMessage = language.text("tweaks.mg.applied_message")
                }
            }
        }
    }
}

private struct CacheExtraValueEditSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appLanguage) private var language

    let entry: MGCacheExtraEntry
    let onSave: (MGValueKind, Any, String) -> Void

    @State private var kind: MGValueKind
    @State private var valueText: String
    @State private var errorMessage: String?

    init(entry: MGCacheExtraEntry, onSave: @escaping (MGValueKind, Any, String) -> Void) {
        self.entry = entry
        self.onSave = onSave
        _kind = State(initialValue: entry.kind)
        _valueText = State(initialValue: entry.text)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section(entry.key) {
                    Picker(language.text("tweaks.mg.type"), selection: $kind) {
                        ForEach(MGValueKind.allCases) { k in
                            Text(k.rawValue).tag(k)
                        }
                    }
                    TextEditor(text: $valueText)
                        .font(.body.monospaced())
                        .frame(minHeight: 140)
                }
                if let errorMessage {
                    Text(errorMessage).foregroundStyle(.red).font(.m7c(.footnote))
                }
            }
            .m7cList()
            .navigationTitle(language.text("tweaks.mg.edit_value_title"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(language.text("common.cancel")) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(language.text("common.done")) {
                        do {
                            let parsed = try kind.parse(valueText)
                            onSave(kind, parsed, kind.format(parsed))
                            dismiss()
                        } catch {
                            errorMessage = error.localizedDescription
                        }
                    }
                }
            }
        }
    }
}
