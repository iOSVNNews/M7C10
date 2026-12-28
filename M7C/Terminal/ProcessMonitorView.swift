// SPDX-License-Identifier: GPL-3.0-or-later
//
//  ProcessMonitorView.swift
//  Live iOS Process list (FastProcessList + ATRC stackshot fallback) and per-PID telemetry.
//

import SwiftUI

@MainActor
struct ProcessMonitorView: View {
    var embedded: Bool = false
    var onClose: (() -> Void)? = nil

    @State private var rows: [ProcessRow] = []
    @State private var aggregateText: String = ""
    @State private var query: String = ""
    @State private var loading = true
    @State private var errorText: String?
    @State private var selectedRow: ProcessRow?
    @State private var metricsDetail: String = ""
    @State private var metricsLoading = false
    @State private var refreshID = UUID()
    @State private var detailID = UUID()

    private var filtered: [ProcessRow] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let base = rows.sorted {
            if $0.memory == $1.memory { return $0.pid < $1.pid }
            return $0.memory > $1.memory
        }
        guard !q.isEmpty else { return base }
        return base.filter {
            $0.name.lowercased().contains(q) || $0.path.lowercased().contains(q) || String($0.pid).contains(q)
        }
    }

    var body: some View {
        Group {
            if embedded {
                content
            } else {
                NavigationStack {
                    content
                        .toolbar {
                            if let onClose {
                                ToolbarItem(placement: .topBarLeading) {
                                    Button(action: onClose) {
                                        Image(systemName: "xmark")
                                    }
                                }
                            }
                        }
                }
            }
        }
    }

    private var content: some View {
        List {
            if !aggregateText.isEmpty {
                Section(L("System Telemetry")) {
                    Text(aggregateText)
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                }
            }
            if let errorText {
                Section {
                    Text(errorText).foregroundStyle(.secondary).font(.footnote)
                }
            }
            Section(processHeading) {
                if loading && rows.isEmpty {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text(L("Sampling running processes…"))
                    }
                } else if filtered.isEmpty {
                    Text(L("process.no_matches")).foregroundStyle(.secondary)
                } else {
                    ForEach(filtered, id: \.pid) { row in
                        Button {
                            metricsDetail = ""
                            metricsLoading = true
                            selectedRow = row
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(row.name).font(.body.weight(.medium)).foregroundStyle(.primary)
                                    Text("PID \(row.pid) · PPID \(row.ppid) · \(row.threads) \(L10n.pick(zh: "线程", en: "thr", vi: "luồng"))")
                                        .font(.caption.monospaced()).foregroundStyle(.secondary)
                                    if !row.path.isEmpty {
                                        Text(row.path).font(.caption2.monospaced()).foregroundStyle(.tertiary).lineLimit(1)
                                    }
                                }
                                Spacer()
                                Text(ByteCountFormatter.string(fromByteCount: Int64(clamping: row.memory), countStyle: .memory))
                                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
        }
        .searchable(text: $query, prompt: L("Search process name, PID or path"))
        .navigationTitle(L("m7c.tool.processes"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    Task { await refresh(forceTrace: true) }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .disabled(loading)
            }
        }
        .task { await refresh(forceTrace: false) }
        .refreshable { await refresh(forceTrace: false) }
        .sheet(item: Binding(
            get: { selectedRow.map { SelectedPID(row: $0) } },
            set: { if $0 == nil { selectedRow = nil } }
        )) { item in
            NavigationStack {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        if metricsLoading {
                            ProgressView(L("Sampling process metrics…"))
                        } else {
                            Text(metricsDetail)
                                .font(.caption.monospaced())
                                .textSelection(.enabled)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding()
                }
                .task(id: item.row.pid) { await loadMetrics(pid: item.row.pid) }
                .navigationTitle("\(item.row.name) (\(item.row.pid))")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button(L("COMMON_OK")) { selectedRow = nil }
                    }
                }
            }
        }
    }

    private var processHeading: String {
        if loading && rows.isEmpty { return L("Processes") }
        let title = errorText == nil ? L("Processes") : L("process.visible")
        return "\(title) (\(filtered.count))"
    }

    private struct SelectedPID: Identifiable {
        let row: ProcessRow
        var id: Int32 { row.pid }
    }

    private func refresh(forceTrace: Bool) async {
        let id = UUID()
        refreshID = id
        loading = true
        defer { if refreshID == id { loading = false } }
        async let agg = SystemProcessTools.aggregateMetrics()
        let snapshot = await SystemProcessTools.loadSnapshot(forceTrace: forceTrace)
        let reading = await agg
        guard refreshID == id, !Task.isCancelled else { return }
        aggregateText = reading
        rows = snapshot.rows
        errorText = snapshot.notice
    }

    private func loadMetrics(pid: Int32) async {
        let id = UUID()
        detailID = id
        metricsLoading = true
        defer { if detailID == id { metricsLoading = false } }
        do {
            let text = try await SystemProcessTools.metrics(pid: pid)
            guard detailID == id, !Task.isCancelled else { return }
            metricsDetail = text
        } catch {
            guard detailID == id, !Task.isCancelled else { return }
            metricsDetail = L("process.detail_unavailable")
        }
    }
}
