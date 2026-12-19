// SPDX-License-Identifier: GPL-3.0-only
//
//  GlassStore.swift
//  Drives the X (Twitter) Liquid Glass toggle. On = write the app's local
//  override config; Off = clear it. X must be fully quit first and the device
//  force-restarted after, or the app rewrites its in-memory copy.
//

import Foundation
import Combine

@MainActor
final class GlassStore: ObservableObject {
    enum Phase: Equatable { case idle, checking, ready, needsAccess }

    @Published var phase: Phase = .idle
    @Published var busy = false
    @Published var available = false
    @Published var enabled = false
    @Published var detail = ""
    @Published var name = "X"
    @Published var message: String?
    @Published var errorText: String?

    private var hasAccess: Bool {
        Hotd0g.isUnsandboxed || Hotd0g.hasBroadToken || Hotd0g.carrierHasFpid
    }

    func bootstrap() async {
        if busy { return }
        busy = true
        if phase != .ready { phase = .checking }
        errorText = nil; message = nil
        defer { busy = false }

        let result = await Task.detached { TwitterGlass.probe() }.value
        available = result.available
        enabled = result.enabled
        detail = result.detail
        name = result.displayName
        phase = hasAccess ? .ready : .needsAccess
    }

    func setEnabled(_ on: Bool) async {
        guard available, !busy else { enabled = !on; return }
        busy = true
        defer { busy = false }
        errorText = nil; message = nil
        enabled = on
        do {
            try await Task.detached { try TwitterGlass.setEnabled(on) }.value
            let r = await Task.detached { TwitterGlass.probe() }.value
            enabled = r.enabled
            detail = r.detail
            name = r.displayName
            message = on
                ? L("X turned on. Fully quit X, then force-restart your device.")
                : L("X turned off. Fully quit X, then force-restart your device.")
        } catch {
            enabled = !on
            errorText = (error as? TwitterGlassError)?.errorDescription
                ?? L("Couldn't apply the change. Make sure X is fully closed and try again.")
        }
    }
}
