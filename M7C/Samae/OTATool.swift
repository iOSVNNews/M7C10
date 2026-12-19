// SPDX-License-Identifier: GPL-3.0-only
//
//  OTATool.swift
//  Block or restore iOS OTA (over-the-air) software updates.
//

import SwiftUI

@MainActor
final class OTAModel: ObservableObject {
    @Published var wantBlock = false
    @Published var useGestalt = false
    @Published var prefsBlocked = false
    @Published var gestaltBlocked = false
    @Published var busy = false
    @Published var alert: String?

    func load() async {
        let p = await Task.detached { OTAStore.isPrefsBlocked }.value
        let g = await Task.detached { OTAStore.isGestaltBlocked }.value
        prefsBlocked = p
        gestaltBlocked = g
        wantBlock = p
        useGestalt = g || (MGCompat.isSupported && p)
    }

    func apply() async {
        guard !busy else { return }
        busy = true
        let block = wantBlock, mg = useGestalt
        let result: Result<(Bool, Bool), Error> = await Task.detached(priority: .userInitiated) {
            do {
                if block {
                    return .success(try OTAStore.block(useGestalt: mg) { line in
                        SamaeLog.shared.append("[ota] " + line)
                    })
                } else {
                    return .success(try OTAStore.unblock(useGestalt: mg) { line in
                        SamaeLog.shared.append("[ota] " + line)
                    })
                }
            } catch {
                return .failure(error)
            }
        }.value
        busy = false
        switch result {
        case .success(let (p, g)):
            if block {
                alert = p ? (g ? L("OTA updates are now blocked. Preference plists and MobileGestalt flags are set. Respring to apply.")
                              : L("OTA preference plists are set. Respring to apply."))
                          : L("The change didn't stick. Nothing was saved.")
            } else {
                alert = L("OTA block cleared. Respring to apply.")
            }
        case .failure(let e):
            alert = L("Couldn't apply: ") + "\(e.localizedDescription)"
        }
        await load()
    }
}

struct OTATool: View {
    @AppStorage(AppThemeStore.key) private var themeID = "default"
    @StateObject private var model = OTAModel()

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 10) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.title3).foregroundStyle(.orange)
                        Text(L("Block OTA software updates"))
                            .font(.headline)
                    }
                    Text(L("Prevents iOS from offering over-the-air updates. Writes SUQueryCustomerBuilds to the two Software Update preference plists, and (on supported iOS) sets the three MobileGestalt internal flags so iOS queries internal Apple catalogs that don't ship signed OTAs. Does not stop updating through iTunes/Finder or IPSW — only OTA."))
                        .font(.footnote).foregroundStyle(.secondary)
                }
                .padding(.vertical, 4)
            }
            .themedCard()

            Section {
                Toggle(L("Block OTA updates"), isOn: $model.wantBlock)
                    .disabled(model.busy)
            } footer: {
                Text(L("Affects com.apple.softwareupdateservicesd.plist and com.apple.MobileSoftwareUpdate.plist."))
                    .font(.footnote)
            }
            .themedCard()

            Section {
                Toggle(L("Also use MobileGestalt"), isOn: $model.useGestalt)
                    .disabled(model.busy || !MGCompat.isSupported)
                if !MGCompat.isSupported {
                    Label(L("MobileGestalt layer: only supported on iOS 26.0 – 27.3 beta 1."),
                          systemImage: "info.circle")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            } header: {
                Text(L("MobileGestalt layer"))
            } footer: {
                Text(L("Sets InternalBuild, InternalInstall and InternalSettings flags in the device-capability cache. A full power-off restart is required for this layer to take effect. A backup is captured automatically before the first change — use the MobileGestalt tool's Restore if anything goes wrong."))
                    .font(.footnote)
            }
            .themedCard()

            Section {
                HStack {
                    Text(L("Preference plists"))
                    Spacer()
                    Image(systemName: model.prefsBlocked ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(model.prefsBlocked ? .green : .secondary)
                }
                HStack {
                    Text(L("MobileGestalt"))
                    Spacer()
                    Image(systemName: model.gestaltBlocked ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(model.gestaltBlocked ? .green : .secondary)
                }
            } header: {
                Text(L("Current status"))
            }
            .themedCard()
        }
        .navigationTitle(L("OTA Update"))
        .navigationBarTitleDisplayMode(.inline)
        .themedScreenBackground(themeID)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(L("Apply")) { Task { await model.apply() } }
                    .fontWeight(.semibold)
                    .disabled(model.busy)
            }
        }
        .overlay { if model.busy { BusyOverlay(title: L("Applying…"), log: []) } }
        .task { await model.load() }
        .alert(L("OTA Update"), isPresented: Binding(
            get: { model.alert != nil }, set: { if !$0 { model.alert = nil } }
        )) {
            Button(L("OK")) { model.alert = nil }
        } message: {
            Text(model.alert ?? "")
        }
    }
}
