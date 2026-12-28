// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI
import UIKit
import Combine

@MainActor
struct DeviceSummaryView: View {
    @Environment(\.appLanguage) private var language
    @Environment(\.scenePhase) private var phase
    @State private var enabledMonitoring = false
    @State private var level: Float?
    @State private var charging: UIDevice.BatteryState = .unknown
    @State private var thermal: ProcessInfo.ThermalState = .nominal
    @State private var lowPower = false
    @State private var availableMemory: Int64?
    @State private var capacity: (free: Int64, total: Int64)?
    let onClose: () -> Void

    private var chargingKey: String {
        switch charging {
        case .charging: return "device.charging"
        case .full: return "device.full"
        case .unplugged: return "device.unplugged"
        default: return "device.unknown"
        }
    }

    private var thermalKey: String {
        switch thermal {
        case .nominal: return "device.nominal"
        case .fair: return "device.fair"
        case .serious: return "device.serious"
        case .critical: return "device.critical"
        @unknown default: return "device.unknown"
        }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack(spacing: 16) {
                        AppRowIcon(systemName: UIDevice.current.userInterfaceIdiom == .pad ? "ipad" : "iphone",
                                   tint: AppTheme.accent, symbolSize: 28, frameSize: 54)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(UIDevice.current.model).font(.m7c(.title2).bold())
                            Text("\(UIDevice.current.systemName) \(UIDevice.current.systemVersion)")
                                .foregroundStyle(.secondary)
                        }
                    }
                    LabeledContent(language.text("device.cores"), value: "\(ProcessInfo.processInfo.processorCount)")
                    LabeledContent(language.text("device.memory"),
                                   value: bytes(Int64(clamping: ProcessInfo.processInfo.physicalMemory), .memory))
                    LabeledContent(
                        language.text("device.app_memory_available"),
                        value: availableMemory.map { bytes($0, .memory) } ?? language.text("device.unknown")
                    )
                }
                Section(language.text("device.power")) {
                    if let level {
                        let color: Color = lowPower ? .yellow : (level < 0.2 ? .red : .green)
                        VStack(spacing: 8) {
                            LabeledContent(language.text(chargingKey),
                                           value: Double(level).formatted(.percent.precision(.fractionLength(0))))
                            ProgressView(value: Double(level)).tint(color)
                                .accessibilityLabel(language.text("device.power"))
                        }
                    } else {
                        LabeledContent(language.text("device.battery"), value: language.text("device.unknown"))
                    }
                    LabeledContent(language.text("device.saver"),
                                   value: language.text(lowPower ? "device.on" : "device.off"))
                    LabeledContent(language.text("device.thermal"), value: language.text(thermalKey))
                }
                Section {
                    if let capacity {
                        let used = capacity.total - capacity.free
                        LabeledContent(language.text("device.used"), value: bytes(used))
                        ProgressView(value: Double(used), total: Double(capacity.total))
                            .tint(AppTheme.accent).accessibilityLabel(language.text("device.used"))
                        LabeledContent(language.text("device.free"), value: bytes(capacity.free))
                        LabeledContent(language.text("device.total"), value: bytes(capacity.total))
                    } else {
                        Text(language.text("device.unknown")).foregroundStyle(.secondary)
                    }
                } header: {
                    Text(language.text("device.storage"))
                } footer: {
                    Text(language.text("device.storage_note"))
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle(language.text("m7c.tool.device"))
            .navigationBarTitleDisplayMode(.inline)
            .refreshable { refresh() }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(action: onClose) { Image(systemName: "xmark") }
                        .accessibilityLabel(language.text("m7c.close"))
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button(action: refresh) { Image(systemName: "arrow.clockwise") }
                        .accessibilityLabel(language.text("folder.refresh"))
                }
            }
        }
        .onAppear { beginMonitoring() }
        .onDisappear { endMonitoring() }
        .onChange(of: phase) { _, next in
            if next == .active { beginMonitoring() } else { endMonitoring() }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIDevice.batteryLevelDidChangeNotification)) { _ in readPower() }
        .onReceive(NotificationCenter.default.publisher(for: UIDevice.batteryStateDidChangeNotification)) { _ in readPower() }
        .onReceive(NotificationCenter.default.publisher(for: ProcessInfo.thermalStateDidChangeNotification)) { _ in readPower() }
        .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange)) { _ in readPower() }
    }

    private func beginMonitoring() {
        if !UIDevice.current.isBatteryMonitoringEnabled {
            UIDevice.current.isBatteryMonitoringEnabled = true
            enabledMonitoring = true
        }
        refresh()
    }

    private func endMonitoring() {
        if enabledMonitoring {
            UIDevice.current.isBatteryMonitoringEnabled = false
            enabledMonitoring = false
        }
    }

    private func readPower() {
        let value = UIDevice.current.batteryLevel
        level = (0...1).contains(value) ? value : nil
        charging = UIDevice.current.batteryState
        lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
        thermal = ProcessInfo.processInfo.thermalState
    }

    private func refresh() {
        readPower()
        availableMemory = Int64(clamping: os_proc_available_memory())
        let info = try? FileManager.default.attributesOfFileSystem(forPath: NSHomeDirectory())
        if let free = (info?[.systemFreeSize] as? NSNumber)?.int64Value,
           let total = (info?[.systemSize] as? NSNumber)?.int64Value,
           total > 0, (0...total).contains(free) {
            capacity = (free, total)
        } else {
            capacity = nil
        }
    }

    private func bytes(_ count: Int64, _ style: ByteCountFormatter.CountStyle = .file) -> String {
        ByteCountFormatter.string(fromByteCount: count, countStyle: style)
    }
}
