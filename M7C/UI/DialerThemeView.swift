import SwiftUI
import UniformTypeIdentifiers

private enum DialerThemePicker {
    static let allowedTypes: [UTType] = [
        UTType(filenameExtension: "passthm") ?? .data,
        UTType(filenameExtension: "3105pass") ?? .data,
        .zip
    ]
}

struct DialerThemeView: View {
    @Environment(\.appLanguage) private var language
    @State private var packages: [DialerThemePackage] = []
    @State private var selectedPackageID: UUID?
    @State private var target = DialerCacheTarget.telephony10
    @State private var accessAvailable: Bool?
    @State private var hasInstalledTheme = false
    @State private var isBusy = false
    @State private var showImporter = false
    @State private var showApplyConfirmation = false
    @State private var showRestoreConfirmation = false
    @State private var showAlert = false
    @State private var alertMessage = ""
    let onOpenSettings: () -> Void
    let onOpenLogs: () -> Void

    private var selectedPackage: DialerThemePackage? {
        packages.first { $0.id == selectedPackageID }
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
                accessSection
                targetSection
                packagesSection
                actionsSection
                informationSection
            }
            .listStyle(.insetGrouped)
            .navigationTitle(language.text("dialer.title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button { showImporter = true } label: {
                        Image(systemName: "plus")
                    }
                    .disabled(isBusy)
                    .accessibilityLabel(language.text("dialer.import"))
                }
                AppUtilityToolbar(
                    language: language,
                    onOpenSettings: onOpenSettings,
                    onOpenLogs: onOpenLogs
                )
            }
            .fileImporter(
                isPresented: $showImporter,
                allowedContentTypes: DialerThemePicker.allowedTypes,
                allowsMultipleSelection: false,
                onCompletion: importResult
            )
            .confirmationDialog(
                language.text("dialer.apply_confirm_title"),
                isPresented: $showApplyConfirmation,
                titleVisibility: .visible
            ) {
                Button(language.text("dialer.apply"), role: .destructive) { applySelectedPackage() }
                Button(language.text("common.cancel"), role: .cancel) {}
            } message: {
                Text(language.text("dialer.apply_confirm_message"))
            }
            .confirmationDialog(
                language.text("dialer.restore_confirm_title"),
                isPresented: $showRestoreConfirmation,
                titleVisibility: .visible
            ) {
                Button(language.text("dialer.restore"), role: .destructive) { restoreOriginals() }
                Button(language.text("common.cancel"), role: .cancel) {}
            } message: {
                Text(language.text("dialer.restore_confirm_message"))
            }
            .alert(language.text("dialer.title"), isPresented: $showAlert) {
                Button(language.text("common.ok"), role: .cancel) {}
            } message: {
                Text(alertMessage)
            }
            .overlay {
                if isBusy {
                    ZStack {
                        Color.black.opacity(0.12).ignoresSafeArea()
                        VStack(spacing: 12) {
                            ProgressView()
                            Text(language.text("dialer.working"))
                                .font(.subheadline.weight(.medium))
                        }
                        .padding(.horizontal, 24)
                        .padding(.vertical, 18)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
                    }
                }
            }
            .onAppear(perform: reloadAndProbe)
        }
    }

    private var accessSection: some View {
        Section {
            HStack(spacing: 10) {
                Image(systemName: accessAvailable == true ? "checkmark.shield.fill" : "exclamationmark.triangle.fill")
                    .foregroundStyle(accessAvailable == true ? .green : .orange)
                Text(language.text(accessAvailable == true ? "dialer.access_ready" : "dialer.access_unavailable"))
                    .font(.subheadline.weight(.medium))
                Spacer()
                Button {
                    probeAccess()
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .disabled(isBusy)
                .accessibilityLabel(language.text("dialer.check_access"))
            }
        } header: {
            Text(language.text("dialer.access"))
        } footer: {
            Text(language.text("dialer.access_footer"))
        }
    }

    private var targetSection: some View {
        Section {
            Picker(language.text("dialer.target"), selection: $target) {
                ForEach(DialerCacheTarget.allCases) { option in
                    Text(option.displayName).tag(option)
                }
            }
            .onChange(of: target) { _, _ in probeAccess() }
        } footer: {
            Text(language.text("dialer.target_footer"))
        }
    }

    private var packagesSection: some View {
        Section {
            if packages.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "circle.grid.3x3.fill")
                        .font(.system(size: AppTheme.emptyIconSize, weight: .light))
                        .foregroundStyle(AppTheme.accent)
                    Text(language.text("dialer.empty_title"))
                        .font(.headline)
                    Text(language.text("dialer.empty_message"))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 18)
            } else {
                ForEach(packages) { package in
                    Button {
                        selectedPackageID = package.id
                    } label: {
                        HStack(spacing: 12) {
                            preview(for: package)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(package.name)
                                    .font(.body.weight(.semibold))
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                Text(language.text("dialer.digits_ready"))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            if selectedPackageID == package.id {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundStyle(AppTheme.accent)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                .onDelete(perform: deletePackages)
            }
        } header: {
            Text(language.text("dialer.themes"))
        } footer: {
            Text(language.text("dialer.package_footer"))
        }
    }

    private var actionsSection: some View {
        Section {
            Button {
                showApplyConfirmation = true
            } label: {
                Label(language.text("dialer.apply"), systemImage: "checkmark.circle")
            }
            .disabled(isBusy || accessAvailable != true || selectedPackage == nil)

            if hasInstalledTheme {
                Button(role: .destructive) {
                    showRestoreConfirmation = true
                } label: {
                    Label(language.text("dialer.restore"), systemImage: "arrow.uturn.backward.circle")
                }
                .disabled(isBusy)
            }
        } footer: {
            Text(language.text("dialer.backup_footer"))
        }
    }

    private var informationSection: some View {
        Section {
            Label(language.text("dialer.no_reboot"), systemImage: "iphone.gen3.radiowaves.left.and.right")
                .font(.footnote)
                .foregroundStyle(.secondary)
        } footer: {
            Text(language.text("dialer.uninstall_footer"))
        }
    }

    @ViewBuilder
    private func preview(for package: DialerThemePackage) -> some View {
        if let url = package.previewURL,
           let image = UIImage(contentsOfFile: url.path) {
            Image(uiImage: image)
                .resizable()
                .scaledToFit()
                .frame(width: 42, height: 42)
                .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 9))
        } else {
            AppRowIcon(systemName: "circle.grid.3x3.fill")
        }
    }

    private func reloadAndProbe() {
        packages = DialerThemeLibrary.packages()
        hasInstalledTheme = DialerThemeLibrary.hasInstalledTheme
        if selectedPackageID == nil { selectedPackageID = packages.first?.id }
        probeAccess(autoSelect: true)
    }

    private func probeAccess(autoSelect: Bool = false) {
        guard !isBusy else { return }
        isBusy = true
        let selectedTarget = target
        Task {
            let result = await Task.detached(priority: .utility) { () -> (Bool, DialerCacheTarget) in
                if DialerThemeLibrary.probeAccess(to: selectedTarget) {
                    return (true, selectedTarget)
                }
                if autoSelect {
                    for candidate in [DialerCacheTarget.telephony10, .telephony9, .telephony8] where candidate != selectedTarget {
                        if DialerThemeLibrary.probeAccess(to: candidate) {
                            return (true, candidate)
                        }
                    }
                }
                return (false, selectedTarget)
            }.value
            if result.1 != target {
                target = result.1
            }
            accessAvailable = result.0
            isBusy = false
        }
    }

    private func importResult(_ result: Result<[URL], Error>) {
        guard case .success(let urls) = result, let url = urls.first else { return }
        isBusy = true
        Task {
            do {
                let package = try await Task.detached(priority: .userInitiated) {
                    try DialerThemeLibrary.importPackage(from: url)
                }.value
                packages = DialerThemeLibrary.packages()
                selectedPackageID = package.id
                alertMessage = language.text("dialer.import_success")
            } catch {
                alertMessage = message(for: error)
            }
            isBusy = false
            showAlert = true
        }
    }

    private func applySelectedPackage() {
        guard let package = selectedPackage else { return }
        runOperation(successKey: "dialer.apply_success") {
            try DialerThemeLibrary.apply(package, to: target)
        }
    }

    private func restoreOriginals() {
        runOperation(successKey: "dialer.restore_success") {
            try DialerThemeLibrary.restore()
        }
    }

    private func runOperation(successKey: String, operation: @escaping () throws -> Void) {
        guard !isBusy else { return }
        isBusy = true
        Task {
            do {
                try await Task.detached(priority: .userInitiated) {
                    try operation()
                }.value
                alertMessage = language.text(successKey)
                hasInstalledTheme = DialerThemeLibrary.hasInstalledTheme
            } catch {
                alertMessage = message(for: error)
            }
            isBusy = false
            showAlert = true
        }
    }

    private func deletePackages(at offsets: IndexSet) {
        for index in offsets {
            let package = packages[index]
            if let selectedPackageID, package.id == selectedPackageID {
                self.selectedPackageID = packages.first(where: { $0.id != package.id })?.id
            }
            try? FileManager.default.removeItem(at: package.packageURL)
        }
        packages = DialerThemeLibrary.packages()
    }

    private func message(for error: Error) -> String {
        guard let error = error as? DialerThemeError else {
            return language.text("dialer.error.generic")
        }
        switch error {
        case .unsupportedFormat: return language.text("dialer.error.format")
        case .invalidArchive: return language.text("dialer.error.archive")
        case .missingDigits: return language.text("dialer.error.digits")
        case .missingSystemAssets: return language.text("dialer.error.system_assets")
        case .accessUnavailable: return language.text("dialer.error.access")
        case .targetUnavailable(let version): return language.text("dialer.error.target", version)
        case .unsafeTarget: return language.text("dialer.error.unsafe")
        case .backupTooLarge: return language.text("dialer.error.backup_size")
        case .backupFailed: return language.text("dialer.error.backup")
        case .applyFailed: return language.text("dialer.error.apply")
        case .restoreFailed: return language.text("dialer.error.restore")
        case .restoreConflict: return language.text("dialer.error.conflict")
        }
    }
}
