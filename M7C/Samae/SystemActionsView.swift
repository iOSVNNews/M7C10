// SPDX-License-Identifier: GPL-3.0-only
//
//  SystemActionsView.swift
//  Neutralize ScreenTimeAgent and write the NanoRegistry watchOS pairing keys.
//

import SwiftUI

struct SystemActionsView: View {
    @AppStorage(AppThemeStore.key) private var themeID = "default"
    @State private var busy = false
    @State private var message: String?
    @State private var screenTimeBackup = SystemActionsStore.hasAnyScreenTimeBackup()
    @State private var watchBackup = SystemActionsStore.hasBackup("com.apple.NanoRegistry.plist")

    var body: some View {
        List {
            Section {
                Button {
                    run(L("Screen Time Agent neutralized.")) {
                        try SystemActionsStore.neutralizeScreenTime()
                    } after: { screenTimeBackup = true }
                } label: {
                    Label(L("Neutralize Screen Time Agent"), systemImage: "hourglass.badge.xmark")
                }
                if screenTimeBackup {
                    Button(role: .destructive) {
                        run(L("Screen Time Agent restored.")) {
                            try SystemActionsStore.restoreScreenTime()
                        } after: { screenTimeBackup = false }
                    } label: {
                        Label(L("Restore Screen Time Agent"), systemImage: "arrow.uturn.backward")
                    }
                }
            } header: {
                Text(L("Screen Time"))
            } footer: {
                Text(L("Moves ScreenTimeAgent.plist aside to ScreenTimeAgent.plist.bak so Screen Time cannot load. A full power-off restart is required for it to take effect. Restore puts the original file back."))
            }
            .themedCard()

            Section {
                Button {
                    run(L("watchOS compatibility keys written.")) {
                        try SystemActionsStore.enableWatchCompatibility()
                    } after: { watchBackup = true }
                } label: {
                    Label(L("Enable watchOS Compatibility"), systemImage: "applewatch")
                }
                if watchBackup {
                    Button(role: .destructive) {
                        run(L("NanoRegistry restored.")) {
                            try SystemActionsStore.restoreWatchCompatibility()
                        } after: { watchBackup = false }
                    } label: {
                        Label(L("Restore NanoRegistry"), systemImage: "arrow.uturn.backward")
                    }
                }
            } header: {
                Text(L("watchOS Compatibility"))
            } footer: {
                Text(L("Writes the NanoRegistry pairing keys to com.apple.NanoRegistry.plist, creating the file if it is missing. A reboot is required."))
            }
            .themedCard()
        }
        .navigationTitle(L("System Actions"))
        .navigationBarTitleDisplayMode(.inline)
        .themedScreenBackground(themeID)
        .disabled(busy)
        .overlay { if busy { ProgressView() } }
        .alert(Brand.name, isPresented: Binding(
            get: { message != nil }, set: { if !$0 { message = nil } }
        )) {
            Button(L("OK")) { message = nil }
        } message: {
            Text(message ?? "")
        }
    }

    private func run(_ success: String, _ work: @escaping () throws -> Void, after: @escaping () -> Void) {
        busy = true
        Task.detached(priority: .userInitiated) {
            let result: String
            do { try work(); result = success }
            catch { result = error.localizedDescription }
            await MainActor.run {
                busy = false
                message = result
                after()
            }
        }
    }
}
