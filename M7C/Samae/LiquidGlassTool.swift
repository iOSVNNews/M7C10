// SPDX-License-Identifier: GPL-3.0-only
//
//  LiquidGlassTool.swift
//  Liquid Glass: the native iOS glass switches (moved here from System Tweaks)
//  plus the X (Twitter) in-app glass redesign. Data-layer only — no injection,
//  no re-signing.
//

import SwiftUI

struct LiquidGlassTool: View {
    @AppStorage(AppThemeStore.key) private var themeID = "default"
    @StateObject private var store = GlassStore()
    @EnvironmentObject private var sb: SpringBoardModel
    @EnvironmentObject private var app: AppModel

    private let glassGroup = "Liquid Glass"

    private var disableGlassBinding: Binding<Bool> {
        Binding(get: { sb.state["com.apple.SwiftUI.DisableSolarium"] ?? false },
                set: { sb.state["com.apple.SwiftUI.DisableSolarium"] = $0 })
    }
    private var fallbackBinding: Binding<Bool> {
        Binding(get: { sb.state["SolariumForceFallback"] ?? false },
                set: { sb.state["SolariumForceFallback"] = $0 })
    }

    var body: some View {
        List {
            previewSection
            warningSection
            systemGlassSection
            xSection
        }
        .navigationTitle(L("Liquid Glass"))
        .navigationBarTitleDisplayMode(.inline)
        .themedScreenBackground(themeID)
        .task { if store.phase == .idle { await store.bootstrap() } }
        .task { await sb.load() }
        .refreshable { await store.bootstrap() }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(L("Apply")) { Task { await sb.apply(domains: [.globalPreferences, .uiKit]) } }
                    .fontWeight(.semibold)
                    .disabled(sb.busy || !sb.isDirty(for: [.globalPreferences, .uiKit]))
            }
        }
        .overlay { if sb.busy { BusyOverlay(title: sb.busyTitle, log: sb.log) } }
        .alert(L("Liquid Glass"), isPresented: Binding(
            get: { store.message != nil || store.errorText != nil },
            set: { if !$0 { store.message = nil; store.errorText = nil } }
        )) {
            Button(L("OK")) { store.message = nil; store.errorText = nil }
        } message: {
            Text(store.errorText ?? store.message ?? "")
        }
        .alert(Brand.name, isPresented: Binding(
            get: { sb.alertMessage != nil },
            set: { if !$0 { sb.alertMessage = nil; sb.suggestRespring = false } }
        )) {
            if sb.suggestRespring {
                Button(L("Refresh SpringBoard")) { sb.alertMessage = nil; sb.suggestRespring = false; app.respring() }
                Button(L("Later"), role: .cancel) { sb.alertMessage = nil; sb.suggestRespring = false }
            } else {
                Button(L("OK")) { sb.alertMessage = nil }
            }
        } message: {
            Text(sb.alertMessage ?? "")
        }
    }

    /// Live preview of what Disable / Fallback do to a notification and two
    /// action buttons on a sample wallpaper.
    @ViewBuilder
    private var previewSection: some View {
        Section {
            LiquidGlassPreview(lgDisabled: disableGlassBinding, lgFallback: fallbackBinding)
                .listRowInsets(EdgeInsets())
        } header: {
            Label(L("Preview"), systemImage: "eye")
        }
        .themedCard()
    }

    /// Visible compatibility note about iOS 27 behaviour.
    @ViewBuilder
    private var warningSection: some View {
        Section {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                Text(L("Some Liquid Glass keys don\'t take effect on iOS 27. Disable Liquid Glass and Solarium Fallback are the two most reliable switches; the Solarium HDR, outer refraction, build-check and specular toggles may be ignored depending on your build. Force-restart your device after applying."))
                    .font(.footnote)
            }
            .padding(.vertical, 2)
        }
        .themedCard()
    }

    /// Native iOS Liquid Glass switches (moved here from System Tweaks).
    @ViewBuilder
    private var systemGlassSection: some View {
        Section {
            ForEach(SBCatalog.tweaks(in: glassGroup)) { tweak in
                if tweak.explicitTriState {
                    HStack(alignment: .top, spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(L(tweak.titleKey))
                            Text(L(tweak.detailKey)).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                        let triState = sb.explicitState[tweak.key] ?? "unset"
                        Button {
                            sb.explicitState[tweak.key] =
                                triState == "unset" ? "true" : (triState == "true" ? "false" : "unset")
                        } label: {
                            Text(verbatim: triState == "unset" ? "—" : triState)
                                .font(.caption.monospaced().weight(.semibold))
                                .frame(minWidth: 52)
                        }
                        .buttonStyle(.bordered)
                        .buttonBorderShape(.capsule)
                        .tint(triState == "true" ? .green : (triState == "false" ? .red : .secondary))
                        .fixedSize()
                    }
                } else {
                    Toggle(isOn: Binding(
                        get: { sb.state[tweak.key] ?? false },
                        set: { sb.state[tweak.key] = $0 })) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(L(tweak.titleKey))
                            Text(L(tweak.detailKey)).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
        } header: {
            Label(L("System glass"), systemImage: "drop")
        } footer: {
            Text(L("Native iOS Liquid Glass switches. Tap Apply, then force-restart your device."))
                .font(.footnote)
        }
        .themedCard()
    }

    /// X (Twitter) in-app Liquid Glass redesign.
    @ViewBuilder
    private var xSection: some View {
        switch store.phase {
        case .idle, .checking:
            Section("X") {
                HStack(spacing: 10) {
                    ProgressView()
                    Text(L("Checking installed apps…")).foregroundStyle(.secondary)
                }
            }
            .themedCard()
        case .needsAccess:
            Section("X") {
                Label(L("File access isn't set up yet."), systemImage: "lock.trianglebadge.exclamationmark")
                    .foregroundStyle(.orange)
                Text(L("Open Settings → Set Up Access and pick any folder under On My iPhone, or import a Sandbox Token. Samae tries to find one automatically first."))
                    .font(.footnote).foregroundStyle(.secondary)
            }
            .themedCard()
        case .ready:
            Section {
                if store.available {
                    Toggle(isOn: Binding(
                        get: { store.enabled },
                        set: { v in Task { await store.setEnabled(v) } })) {
                        glassRow("xmark", .primary, store.name, store.detail)
                    }
                    .disabled(store.busy)
                } else {
                    Text(L("X not found, or never signed in.")).foregroundStyle(.secondary)
                }
            } header: {
                Text(store.name)
            } footer: {
                if store.available {
                    Text(L("Fully quit X before toggling, then force-restart your device so the system doesn't write the old values back."))
                        .font(.footnote)
                }
            }
            .themedCard()
        }
    }

    @ViewBuilder
    private func glassRow(_ icon: String, _ tint: Color, _ title: String, _ detail: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 28, height: 28)
                .samaeGlassSurface(cornerRadius: 7, tint: tint.opacity(0.25))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).foregroundStyle(.primary)
                if !detail.isEmpty { Text(detail).font(.caption).foregroundStyle(.secondary) }
            }
        }
        .padding(.vertical, 2)
    }
}
