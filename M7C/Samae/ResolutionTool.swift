// SPDX-License-Identifier: GPL-3.0-only
//
//  ResolutionTool.swift
//  Change the device render resolution (canvas_width/height), with a preset
//  picker from Displays.json, custom dimensions, backup and restore.
//

import SwiftUI

struct ResolutionTool: View {
    @AppStorage(AppThemeStore.key) private var themeID = "default"
    @EnvironmentObject private var app: AppModel
    @State private var width = ""
    @State private var height = ""
    @State private var currentOverride: (width: Int, height: Int)?
    @State private var hasBackup = false
    @State private var busy = false
    @State private var showPresets = false
    @State private var confirmApply = false
    @State private var confirmRestore = false
    @State private var confirmReset = false
    @State private var alert: AlertKind?

    private enum AlertKind: Identifiable {
        case message(String, respring: Bool), error(String)
        var id: String {
            switch self { case .message(let m, _): return "m" + m; case .error(let m): return "e" + m }
        }
    }

    private var native: DisplayPreset { ResolutionStore.nativePreset }
    private var selectedID: String? {
        guard let w = Int(width), let h = Int(height) else { return nil }
        return "\(w) × \(h)"
    }
    private var canApply: Bool {
        guard let w = Int(width), let h = Int(height) else { return false }
        return w >= 320 && h >= 480 && w <= 4096 && h <= 4096
    }

    var body: some View {
        List {
            Section {
                Label(L("Changing the resolution can make the UI blurry or unusable. Respring or reboot to apply, and use Restore if anything looks wrong."),
                      systemImage: "exclamationmark.triangle.fill")
                    .font(.footnote).foregroundStyle(.orange)
                Label(L("Before applying, connect your device to your Mac and tap Trust. If the screen ever goes black, open QuickTime Player on the Mac (File ▸ New Movie Recording, then pick your device) to see the screen so you can restore the resolution — or at least back up your files."),
                      systemImage: "desktopcomputer")
                    .font(.footnote).foregroundStyle(.orange)
            }
            .themedCard()

            Section {
                LabeledContent(L("This device"), value: "\(native.width) × \(native.height)")
                if let c = currentOverride {
                    LabeledContent(L("Current override"), value: "\(c.width) × \(c.height)")
                } else {
                    LabeledContent(L("Current override"), value: L("None"))
                }
            } header: {
                Label(L("Resolution"), systemImage: "rectangle.ratio.3.to.4")
            }
            .themedCard()

            Section {
                Button {
                    showPresets = true
                } label: {
                    Label(L("Choose a preset"), systemImage: "list.bullet.rectangle")
                }
                HStack {
                    TextField(L("Width"), text: $width).keyboardType(.numberPad)
                    Text(verbatim: "×").foregroundStyle(.secondary)
                    TextField(L("Height"), text: $height).keyboardType(.numberPad)
                }
                .monospacedDigit()
            } header: {
                Text(L("New resolution"))
            } footer: {
                Text(L("Width 320–4096, height 480–4096. Portrait pixel values (e.g. 1179 × 2556)."))
            }
            .themedCard()

            Section {
                Button {
                    confirmApply = true
                } label: {
                    Label(L("Apply resolution"), systemImage: "wand.and.stars")
                }
                .disabled(busy || !canApply)
            }
            .themedCard()

            if hasBackup || currentOverride != nil {
                Section {
                    Button(role: .destructive) { confirmRestore = true } label: {
                        Label(L("Restore original resolution"), systemImage: "arrow.uturn.backward")
                    }
                    .disabled(busy)
                }
                .themedCard()
            }

            Section {
                Button(role: .destructive) { confirmReset = true } label: {
                    Label(L("Reset resolution"), systemImage: "trash")
                }
                .disabled(busy)
            } footer: {
                Text(L("Reset fully deletes the resolution plist so iOS falls back to the device's native resolution."))
            }
            .themedCard()
        }
        .navigationTitle(L("Change Resolution"))
        .navigationBarTitleDisplayMode(.inline)
        .themedScreenBackground(themeID)
        .overlay {
            if busy {
                ProgressView().padding(20)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12))
            }
        }
        .task { await refresh() }
        .sheet(isPresented: $showPresets) {
            DisplayPresetPicker(native: native, selectedID: selectedID) { choice in
                if let choice {
                    width = String(choice.width)
                    height = String(choice.height)
                }
            }
        }
        .alert(L("Apply this resolution?"), isPresented: $confirmApply) {
            Button(L("Apply")) { apply() }
            Button(L("Cancel"), role: .cancel) {}
        } message: {
            Text(L("The original plist is backed up first. Respring or reboot to see the change."))
        }
        .alert(L("Reset resolution?"), isPresented: $confirmReset) {
            Button(L("Reset"), role: .destructive) { reset() }
            Button(L("Cancel"), role: .cancel) {}
        } message: {
            Text(L("Deletes the resolution plist entirely and clears its backup. Respring or reboot to apply."))
        }
        .alert(L("Restore original resolution?"), isPresented: $confirmRestore) {
            Button(L("Restore"), role: .destructive) { restore() }
            Button(L("Cancel"), role: .cancel) {}
        } message: {
            Text(L("Writes back the original plist (or removes it if it did not exist). Respring or reboot to apply."))
        }
        .alert(item: $alert) { kind in
            switch kind {
            case .message(let message, let respring):
                if respring {
                    return Alert(title: Text(Brand.name), message: Text(message),
                                 primaryButton: .default(Text(L("Respring now"))) { app.respring() },
                                 secondaryButton: .cancel(Text(L("Later"))))
                }
                return Alert(title: Text(Brand.name), message: Text(message), dismissButton: .default(Text(L("OK"))))
            case .error(let message):
                return Alert(title: Text(Brand.name), message: Text(message), dismissButton: .default(Text(L("OK"))))
            }
        }
    }

    private func refresh() async {
        let result = await Task.detached(priority: .userInitiated) {
            (ResolutionStore.currentOverride(), ResolutionStore.hasBackup)
        }.value
        currentOverride = result.0
        hasBackup = result.1
        if width.isEmpty, let c = result.0 { width = String(c.width); height = String(c.height) }
    }

    private func apply() {
        guard let w = Int(width), let h = Int(height), !busy else { return }
        busy = true
        Task {
            let result: Result<Void, Error> = await Task.detached(priority: .userInitiated) {
                do { try ResolutionStore.setResolution(width: w, height: h) { SamaeLog.shared.append("[res] \($0)") }
                    return .success(()) }
                catch { return .failure(error) }
            }.value
            busy = false
            await refresh()
            switch result {
            case .success:
                alert = .message(L("Resolution set to ") + "\(w) × \(h). " + L("Respring or reboot to apply."), respring: true)
            case .failure(let error):
                alert = .error(error.localizedDescription)
            }
        }
    }

    private func reset() {
        guard !busy else { return }
        busy = true
        Task {
            let result: Result<Void, Error> = await Task.detached(priority: .userInitiated) {
                do { try ResolutionStore.resetResolution { SamaeLog.shared.append("[res] \($0)") }; return .success(()) }
                catch { return .failure(error) }
            }.value
            busy = false
            await refresh()
            if case .failure(let error) = result { alert = .error(error.localizedDescription); return }
            alert = .message(L("Resolution plist deleted. Respring or reboot to apply."), respring: true)
        }
    }

    private func restore() {
        guard !busy else { return }
        busy = true
        Task {
            let result: Result<Void, Error> = await Task.detached(priority: .userInitiated) {
                do { try ResolutionStore.restore { SamaeLog.shared.append("[res] \($0)") }; return .success(()) }
                catch { return .failure(error) }
            }.value
            busy = false
            await refresh()
            if case .failure(let error) = result { alert = .error(error.localizedDescription); return }
            alert = .message(L("Original resolution restored. Respring or reboot to apply."), respring: true)
        }
    }
}

// MARK: - Preset picker (ported from ResSet's DisplayPicker)

private struct DisplayPresetPicker: View {
    @AppStorage(AppThemeStore.key) private var themeID = "default"
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""
    @State private var padsExpanded = false
    let native: DisplayPreset
    let selectedID: String?
    let choose: (DisplayPreset?) -> Void

    var body: some View {
        NavigationStack {
            List {
                let current = DisplayPreset.catalog.first { $0.id == native.id } ?? native
                let others = DisplayPreset.catalog.filter { $0.id != native.id && matches($0) }
                let similar = others.filter { abs($0.ratio / native.ratio - 1) <= 0.005 }
                let rest = others.filter { abs($0.ratio / native.ratio - 1) > 0.005 }
                let pads = rest.filter { $0.names.hasPrefix("iPad") }

                if matches(current) {
                    group(L("This device"), [current])
                }
                group(L("Similar aspect ratio"), similar)
                group(L("Other iPhones"), rest.filter { $0.names.hasPrefix("iPhone") })
                if !pads.isEmpty {
                    if search.isEmpty {
                        DisclosureGroup(L("iPads"), isExpanded: $padsExpanded) { rows(pads) }
                    } else {
                        group(L("iPads"), pads)
                    }
                }
                if search.isEmpty {
                    Button(L("Custom dimensions")) { choose(nil); dismiss() }
                }
            }
            .searchable(text: $search, prompt: Text(L("Model or dimensions")))
            .navigationTitle(L("Presets"))
            .navigationBarTitleDisplayMode(.inline)
            .themedScreenBackground(themeID)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button(L("Done")) { dismiss() } } }
        }
    }

    private func matches(_ row: DisplayPreset) -> Bool {
        func normalize(_ s: String) -> String {
            s.lowercased().replacingOccurrences(of: "×", with: "x").replacingOccurrences(of: " ", with: "")
        }
        return search.isEmpty || normalize(row.names + " " + row.id).contains(normalize(search))
    }

    @ViewBuilder private func group(_ title: String, _ items: [DisplayPreset]) -> some View {
        if !items.isEmpty { Section(title) { rows(items) } }
    }

    private func rows(_ items: [DisplayPreset]) -> some View {
        ForEach(items) { row in
            let selected = row.id == selectedID
            Button {
                choose(row)
                UISelectionFeedbackGenerator().selectionChanged()
                dismiss()
            } label: {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(row.id).monospacedDigit()
                        if !row.names.isEmpty {
                            Text(row.names).font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    if selected { Image(systemName: "checkmark").foregroundStyle(.tint) }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(selected ? .isSelected : [])
        }
    }
}
