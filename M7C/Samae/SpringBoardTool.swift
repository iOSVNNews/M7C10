// SPDX-License-Identifier: GPL-3.0-only
//
//  SpringBoardTool.swift
//

import SwiftUI
import UIKit

struct SpringBoardTool: View {
    @AppStorage(AppThemeStore.key) private var themeID = "default"
    @EnvironmentObject private var model: SpringBoardModel
    @EnvironmentObject private var app: AppModel
    var domains: Set<PlistDomain> = [.springboard, .globalPreferences]
    var titleKey: String = "System Tweaks"
    var hiddenGroups: Set<String> = []
    @State private var expanded: Set<String> = []

    var body: some View {
        List {
            ForEach(SBCatalog.availableGroups(for: domains).filter { !hiddenGroups.contains($0) }, id: \.self) { group in
                Section {
                    DisclosureGroup(isExpanded: expandedBinding(for: group)) {
                        ForEach(SBCatalog.tweaks(in: group, domains: domains)) { tweak in
                            VStack(alignment: .leading, spacing: 8) {
                                if tweak.textField {
                                    VStack(alignment: .leading, spacing: 6) {
                                        Text(L(tweak.titleKey))
                                        Text(L(tweak.detailKey))
                                            .font(.caption).foregroundStyle(.secondary)
                                        if let options = tweak.stringOptions {
                                            Picker(L(tweak.titleKey), selection: textBinding(for: tweak.key)) {
                                                ForEach(options, id: \.self) { opt in
                                                    Text(L(opt.capitalized)).tag(opt)
                                                }
                                            }
                                            .pickerStyle(.segmented)
                                            .labelsHidden()
                                        } else {
                                            TextField(L(tweak.placeholderKey ?? "Value"), text: textBinding(for: tweak.key))
                                                .textFieldStyle(.roundedBorder)
                                                .autocorrectionDisabled(true)
                                                .textInputAutocapitalization(.words)
                                        }
                                    }
                                } else if tweak.explicitTriState {
                                    HStack(alignment: .top, spacing: 12) {
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(L(tweak.titleKey))
                                            Text(L(tweak.detailKey))
                                                .font(.caption).foregroundStyle(.secondary)
                                        }
                                        Spacer(minLength: 0)
                                        let state = model.explicitState[tweak.key] ?? "unset"
                                        Button {
                                            // Cycle: unset → true → false → unset.
                                            model.explicitState[tweak.key] =
                                                state == "unset" ? "true" : (state == "true" ? "false" : "unset")
                                        } label: {
                                            Text(verbatim: state == "unset" ? "—" : state)
                                                .font(.caption.monospaced().weight(.semibold))
                                                .frame(minWidth: 52)
                                        }
                                        .buttonStyle(.bordered)
                                        .buttonBorderShape(.capsule)
                                        .tint(state == "true" ? .green : (state == "false" ? .red : .secondary))
                                        .fixedSize()
                                    }
                                } else {
                                Toggle(isOn: binding(for: tweak.key)) {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(L(tweak.titleKey))
                                        Text(L(tweak.detailKey))
                                            .font(.caption).foregroundStyle(.secondary)
                                        if tweak.internalOnly {
                                            Text(L("iOS 27 gates this key to internal builds; customer builds may ignore it."))
                                                .font(.caption2).foregroundStyle(.orange)
                                        }
                                        if tweak.domain == .springboard && !SBCatalog.springboardDomainWritable {
                                            Text(L("iOS 27 may ignore SpringBoard writes from a sandboxed app — test and verify it sticks."))
                                                .font(.caption2).foregroundStyle(.orange)
                                        }
                                    }
                                }
                                }
                                if let spec = tweak.slider, model.state[tweak.key] == true {
                                    HStack {
                                        Slider(value: sliderBinding(for: tweak.key, spec: spec),
                                               in: spec.minValue...spec.maxValue, step: spec.step)
                                        Text(spec.isFloat
                                             ? String(format: "%.2f", model.sliderValues[tweak.key] ?? spec.defaultValue)
                                                 + (spec.unitKey.isEmpty ? "" : " " + L(spec.unitKey))
                                             : "\(Int((model.sliderValues[tweak.key] ?? spec.defaultValue).rounded())) \(L(spec.unitKey))")
                                            .font(.caption.monospacedDigit())
                                            .foregroundStyle(.secondary)
                                            .frame(width: 64, alignment: .trailing)
                                    }
                                }
                            }
                        }
                        if group == "Experimental" {
                            Text(L("These keys are from iOS 27.3. They are unlocked here for every user to try, but may have no effect on earlier versions."))
                                .font(.caption).foregroundStyle(.orange)
                        }
                        if group == "Control Center" {
                            Text(L("Experimental — these Control Center icon-layout values may have no effect on some builds. Enable a key, adjust it, then Apply and force-restart."))
                                .font(.caption).foregroundStyle(.orange)
                        }
                        if group == "Demo Mode" {
                            Text(L("Dangerous — Apple Store demo-mode flags. They can lock your Home Screen, block Control Center and delete web clips on reboot. Only enable if you know what you are doing. To undo, turn every demo key off, Apply, then force-restart."))
                                .font(.caption).foregroundStyle(.red)
                        }
                    } label: {
                        Label(L(group), systemImage: icon(for: group))
                            .font(.headline)
                    }
                }
                .themedCard()
            }

            Section {
                Button {
                    openReduceMotionSettings()
                } label: {
                    Label(L("Open Reduce Motion settings"), systemImage: "arrow.up.forward.app")
                }
            } footer: {
                Text(L("If a tweak doesn’t take effect after Apply: apply it, open Reduce Motion, turn it on then off, and reboot your device."))
            }
            .themedCard()

            Section {
                if model.hasBackup(for: domains) {
                    Button(role: .destructive) {
                        Task { await model.restoreOriginal(domains: domains) }
                    } label: {
                        Label(L("Restore original preferences"), systemImage: "arrow.uturn.backward")
                    }
                    .disabled(model.busy)
                }
            }
            .themedCard()
        }
        .navigationTitle(L(titleKey))
        .navigationBarTitleDisplayMode(.inline)
        .themedScreenBackground(themeID)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(L("Apply")) { Task { await model.apply(domains: domains) } }
                    .fontWeight(.semibold)
                    .disabled(model.busy || !model.isDirty(for: domains))
            }
        }
        .task { await model.load() }
        .overlay { if model.busy { BusyOverlay(title: model.busyTitle, log: model.log) } }
        .animation(.easeInOut(duration: 0.18), value: model.busy)
        .alert(Brand.name, isPresented: Binding(
            get: { model.alertMessage != nil },
            set: { if !$0 { model.alertMessage = nil; model.suggestRespring = false } }
        )) {
            if model.suggestRespring {
                Button(L("Refresh SpringBoard")) { model.alertMessage = nil; model.suggestRespring = false; app.respring() }
                Button(L("Later"), role: .cancel) { model.alertMessage = nil; model.suggestRespring = false }
            } else {
                Button(L("OK")) { model.alertMessage = nil }
            }
        } message: {
            Text(model.alertMessage ?? "")
        }
    }

    private func textBinding(for key: String) -> Binding<String> {
        Binding(
            get: { model.textValues[key] ?? "" },
            set: { model.textValues[key] = $0 }
        )
    }

    private func expandedBinding(for group: String) -> Binding<Bool> {
        Binding(
            get: { expanded.contains(group) },
            set: { if $0 { expanded.insert(group) } else { expanded.remove(group) } }
        )
    }

    private func icon(for group: String) -> String {
        switch group {
        case "Dynamic Island": return "capsule.portrait"
        case "Lock Screen": return "lock"
        case "Power": return "bolt"
        case "Date & Time": return "clock"
        case "Status Bar": return "rectangle.topthird.inset.filled"
        case "AirDrop": return "dot.radiowaves.left.and.right"
        case "Writing Direction": return "text.alignright"
        case "Liquid Glass": return "drop"
        case "Animations": return "wand.and.stars"
        case "Experimental": return "flask"
        case "Gestures": return "hand.tap"
        case "Diagnostics": return "waveform.path.ecg"
        case "Camera": return "camera"
        case "Control Center": return "slider.horizontal.3"
        case "Demo Mode": return "storefront"
        case "Display": return "display"
        case "Safari": return "safari"
        case "Clipboard": return "doc.on.clipboard"
        case "Accessibility": return "accessibility"
        case "Developer": return "hammer"
        case "Wi-Fi": return "wifi"
        default: return "gearshape"
        }
    }

    private func sliderBinding(for key: String, spec: SBSliderSpec) -> Binding<Double> {
        Binding(
            get: { model.sliderValues[key] ?? spec.defaultValue },
            set: { model.sliderValues[key] = $0 }
        )
    }

    private func openReduceMotionSettings() {
        guard let motion = URL(string: "prefs:root=ACCESSIBILITY&path=MOTION_TITLE") else { return }
        UIApplication.shared.open(motion, options: [:]) { ok in
            if !ok, let fallback = URL(string: UIApplication.openSettingsURLString) {
                UIApplication.shared.open(fallback)
            }
        }
    }

    private func binding(for key: String) -> Binding<Bool> {
        Binding(
            get: { model.state[key] ?? false },
            set: { model.state[key] = $0 }
        )
    }
}
