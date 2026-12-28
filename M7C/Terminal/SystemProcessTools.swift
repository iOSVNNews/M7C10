import Darwin
import Foundation

struct ProcessRow {
    var pid: Int32
    var ppid: Int32
    var name: String
    var path: String
    var threads: Int
    var memory: UInt64
}

struct ProcessSnapshot {
    let rows: [ProcessRow]
    let notice: String?
}

@MainActor
enum SystemProcessTools {
    private static let telemetry = SystemTelemetrySampler()
    private static var cachedRows: [ProcessRow] = []
    private static var cachedNotice: String?
    private static var cachedAt = Date.distantPast
    private static var refreshTask: Task<Void, Never>?
    private static let freshSeconds: TimeInterval = 30

    // MARK: - Process list

    static func processes(query: String?, limit: Int) async throws -> String {
        let rows = try await loadRows()
        let needle = query?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
        let filtered = rows.filter { row in
            guard !needle.isEmpty else { return true }
            return row.name.lowercased().contains(needle)
                || String(row.pid).contains(needle)
                || row.path.lowercased().contains(needle)
        }
        guard !filtered.isEmpty else {
            return L10n.pick(
                zh: "没有匹配的进程（共 \(rows.count) 个）",
                en: "No matching processes (total \(rows.count))",
                vi: "Không có tiến trình phù hợp (tổng \(rows.count))"
            )
        }
        let sorted = filtered.sorted {
            if $0.memory == $1.memory { return $0.pid < $1.pid }
            return $0.memory > $1.memory
        }
        let count = max(1, min(limit, 300))
        let lines = sorted.prefix(count).map { row in
            "\(row.pid)\t\(row.ppid)\t\(row.threads)\t\(formatBytes(row.memory))\t\(row.name)\t\(row.path)"
        }
        let header = "PID\tPPID\tTHREADS\tFOOTPRINT\tNAME\tPATH"
        let note = filtered.count > count
            ? "\n" + L10n.pick(
                zh: "仅显示前 \(count) 个，共匹配 \(filtered.count) 个。",
                en: "Showing first \(count) of \(filtered.count) matched.",
                vi: "Hiển thị \(count) / \(filtered.count) tiến trình khớp."
            )
            : ""
        return ([header] + lines).joined(separator: "\n") + note
    }

    static func psOutput(filter: String?) async -> String {
        let snapshot = await loadSnapshot(forceTrace: false)
        let rows = snapshot.rows
        let needle = filter?.lowercased() ?? ""
        let filtered = rows.filter {
            needle.isEmpty
                || $0.name.lowercased().contains(needle)
                || $0.path.lowercased().contains(needle)
                || String($0.pid) == needle
        }
        let sorted = filtered.sorted { $0.pid < $1.pid }
        var lines = ["  PID  PPID THR    RSS COMMAND"]
        for row in sorted {
            let pid = String(row.pid).leftPadded(to: 5)
            let ppid = String(row.ppid).leftPadded(to: 5)
            let threads = String(row.threads).leftPadded(to: 4)
            let memory = formatBytes(row.memory).leftPadded(to: 7)
            lines.append("\(pid) \(ppid) \(threads) \(memory) \(row.name)\t\(row.path)")
        }
        if let notice = snapshot.notice {
            lines.append(notice)
        }
        lines.append(
            L10n.pick(
                zh: "共 \(filtered.count) 个进程" + (filtered.count == rows.count ? "" : "（总计 \(rows.count) 个）"),
                en: "\(filtered.count) process(es)" + (filtered.count == rows.count ? "" : " (total \(rows.count))"),
                vi: "Tổng \(filtered.count) tiến trình" + (filtered.count == rows.count ? "" : " (trong \(rows.count))")
            )
        )
        return lines.joined(separator: "\n")
    }

    static func topOutput() async -> String {
        let metrics = await aggregateMetrics()
        let snapshot = await loadSnapshot(forceTrace: false)
        let sorted = snapshot.rows.sorted {
            if $0.memory == $1.memory { return $0.pid < $1.pid }
            return $0.memory > $1.memory
        }
        var lines = [metrics, "", "PID\tTHREADS\tFOOTPRINT\tNAME\tPATH"]
        for row in sorted {
            lines.append("\(row.pid)\t\(row.threads)\t\(formatBytes(row.memory))\t\(row.name)\t\(row.path)")
        }
        if let notice = snapshot.notice {
            lines.append(notice)
        }
        lines.append(L10n.pick(
            zh: "共 \(sorted.count) 个进程",
            en: "\(sorted.count) process(es)",
            vi: "Tổng \(sorted.count) tiến trình"
        ))
        return lines.joined(separator: "\n")
    }

    static func loadSnapshot(forceTrace: Bool = false) async -> ProcessSnapshot {
        if !forceTrace, !cachedRows.isEmpty {
            let age = Date().timeIntervalSince(cachedAt)
            if age >= freshSeconds {
                startRefresh()
            }
            return ProcessSnapshot(rows: cachedRows, notice: cachedNotice)
        }

        let result = await fetchRowsWithFallback(forceTrace: forceTrace)
        cachedRows = result.rows
        cachedNotice = result.notice
        cachedAt = Date()
        EngineLog.shared.add("PROC \(result.rows.count)")
        return result
    }

    static func loadRows(forceTrace: Bool = false) async throws -> [ProcessRow] {
        await loadSnapshot(forceTrace: forceTrace).rows
    }

    private static func fetchRowsWithFallback(forceTrace: Bool) async -> ProcessSnapshot {
        let fast = fastRows() ?? []
        if !forceTrace, fast.count > 5 {
            return ProcessSnapshot(rows: fast, notice: nil)
        }
        do {
            let url = try await captureTrace()
            let parsed = try await Task.detached(priority: .userInitiated) {
                try ATRCProcessParser.parse(url: url)
            }.value
            let rows = parsed.map { process in
                ProcessRow(pid: process.pid,
                           ppid: process.parentPID ?? 0,
                           name: process.name,
                           path: process.executablePath ?? "",
                           threads: process.threadSummary.count,
                           memory: process.snapshot.physicalFootprintBytes)
            }
            if !rows.isEmpty {
                return ProcessSnapshot(rows: rows, notice: nil)
            }
        } catch {
            EngineLog.shared.add("PROC trace unavailable: \(error.localizedDescription)")
        }

        let fallback = fast.isEmpty ? [selfProcessRow()] : fast
        let onlySelf = fallback.count == 1 && fallback.first?.pid == getpid()
        let notice = L10n.t(onlySelf ? "process.only_self" : "process.partial")
        return ProcessSnapshot(rows: fallback, notice: notice)
    }

    private static func startRefresh() {
        guard refreshTask == nil else { return }
        refreshTask = Task { @MainActor in
            defer { refreshTask = nil }
            let result = await fetchRowsWithFallback(forceTrace: false)
            cachedRows = result.rows
            cachedNotice = result.notice
            cachedAt = Date()
            EngineLog.shared.add("PROC refresh \(result.rows.count)")
        }
    }

    private static func fastRows() -> [ProcessRow]? {
        let raw: [[String: Any]] = FastProcessList()
        guard !raw.isEmpty else {
            return nil
        }
        return raw.compactMap { item in
            guard let pid = (item["pid"] as? NSNumber)?.int32Value else { return nil }
            let ppid = (item["ppid"] as? NSNumber)?.int32Value ?? 0
            let threads = (item["threads"] as? NSNumber)?.intValue ?? 0
            let memory = (item["resident"] as? NSNumber)?.uint64Value ?? 0
            let name = item["name"] as? String ?? "pid-\(pid)"
            let path = item["path"] as? String ?? ""
            return ProcessRow(pid: pid,
                              ppid: ppid,
                              name: name.isEmpty ? "pid-\(pid)" : name,
                              path: path,
                              threads: threads,
                              memory: memory)
        }
    }

    // MARK: - Metrics

    static func metrics(pid: Int32) async throws -> String {
        // Use our own task counters directly when the system-wide sample is unavailable.
        if pid == getpid(), cachedNotice != nil {
            return selfMetricsReport(row: selfProcessRow())
        }
        do {
            let sections: [[String: Any]] = try await withCheckedThrowingContinuation { continuation in
                ProcessMetricSampler.fetch(forProcessIdentifier: pid) { sections, error in
                    if let error {
                        continuation.resume(throwing: error)
                    } else {
                        continuation.resume(returning: sections ?? [])
                    }
                }
            }
            if !sections.isEmpty {
                var lines: [String] = [L10n.pick(
                    zh: "PID \(pid) 指标：",
                    en: "PID \(pid) metrics:",
                    vi: "Thông số PID \(pid):"
                )]
                for section in sections {
                    let identifier = section["identifier"] as? String ?? "unknown"
                    let samples = section["samples"] as? [[String: Any]] ?? []
                    guard !samples.isEmpty else { continue }
                    lines.append("[\(identifier)]")
                    for sample in samples {
                        let tag = sample["tag"] as? String ?? "?"
                        let value = (sample["value"] as? NSNumber)?.stringValue ?? "\(sample["value"] ?? "")"
                        let unit = sample["unit"] as? String ?? ""
                        lines.append("  \(tag) = \(value)\(unit.isEmpty ? "" : " \(unit)")")
                    }
                }
                return lines.joined(separator: "\n")
            }
        } catch {
            if pid == getpid() {
                return selfMetricsReport(row: selfProcessRow())
            }
            throw error
        }
        if pid == getpid() {
            return selfMetricsReport(row: selfProcessRow())
        }
        return L10n.pick(
            zh: "PID \(pid) 没有返回指标",
            en: "No metrics returned for PID \(pid)",
            vi: "PID \(pid) không trả về thông số"
        )
    }

    static func systemMetrics() async -> String {
        let metrics = await aggregateMetrics()
        let snapshot = await loadSnapshot(forceTrace: false)
        let sorted = snapshot.rows.sorted {
            if $0.memory == $1.memory { return $0.pid < $1.pid }
            return $0.memory > $1.memory
        }
        var lines = [metrics, "", "PID\tPPID\tTHREADS\tFOOTPRINT\tNAME\tPATH"]
        for row in sorted {
            lines.append("\(row.pid)\t\(row.ppid)\t\(row.threads)\t\(formatBytes(row.memory))\t\(row.name)\t\(row.path)")
        }
        if let notice = snapshot.notice {
            lines.append(notice)
        }
        lines.append(L10n.pick(
            zh: "共 \(sorted.count) 个进程",
            en: "\(sorted.count) process(es)",
            vi: "Tổng \(sorted.count) tiến trình"
        ))
        return lines.joined(separator: "\n")
    }

    static func aggregateMetrics() async -> String {
        _ = await telemetry.sample()
        try? await Task.sleep(nanoseconds: 550_000_000)
        let reading = await telemetry.sample()
        let physical = Int64(clamping: ProcessInfo.processInfo.physicalMemory)
        var lines: [String] = []
        if let cpu = reading.cpuUsage {
            lines.append("CPU \(String(format: "%.1f%%", cpu * 100))")
        } else {
            lines.append(L10n.pick(
                zh: "CPU 暂不可用",
                en: "CPU unavailable",
                vi: "CPU chưa khả dụng"
            ))
        }
        if let used = reading.usedMemoryBytes {
            let formatter = ByteCountFormatter()
            formatter.countStyle = .memory
            let prefix = L10n.pick(zh: "内存已用", en: "Memory", vi: "RAM đã dùng")
            lines.append("\(prefix) \(formatter.string(fromByteCount: used)) / \(formatter.string(fromByteCount: physical))")
        } else {
            lines.append(L10n.pick(
                zh: "内存暂不可用",
                en: "Memory unavailable",
                vi: "RAM chưa khả dụng"
            ))
        }
        return lines.joined(separator: "\n")
    }

    // MARK: - Helpers

    private static func selfProcessRow() -> ProcessRow {
        let info = ProcessInfo.processInfo
        var vmInfo = task_vm_info_data_t()
        var vmCount = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let vmStatus = withUnsafeMutablePointer(to: &vmInfo) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(vmCount)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &vmCount)
            }
        }
        let footprint: UInt64 = vmStatus == KERN_SUCCESS ? vmInfo.phys_footprint : 0

        var threadList: thread_act_array_t?
        var threadCount: mach_msg_type_number_t = 0
        var threads = 0
        if task_threads(mach_task_self_, &threadList, &threadCount) == KERN_SUCCESS {
            threads = Int(threadCount)
            if let threadList {
                // task_threads returns a send right for each thread as well as the array.
                for i in 0..<threads {
                    mach_port_deallocate(mach_task_self_, threadList[i])
                }
                let bytes = vm_size_t(threadCount) * vm_size_t(MemoryLayout<thread_t>.stride)
                vm_deallocate(mach_task_self_, vm_address_t(bitPattern: threadList), bytes)
            }
        }
        return ProcessRow(
            pid: getpid(),
            ppid: getppid(),
            name: info.processName,
            path: Bundle.main.executablePath ?? "",
            threads: threads,
            memory: footprint
        )
    }

    private static func selfMetricsReport(row: ProcessRow) -> String {
        [
            L10n.pick(zh: "PID \(row.pid) 本进程遥测：", en: "PID \(row.pid) task telemetry:", vi: "Thông số tiến trình hiện tại (PID \(row.pid)):"),
            "name = \(row.name)",
            "ppid = \(row.ppid)",
            "threads = \(row.threads)",
            "footprint = \(formatBytes(row.memory))",
            "path = \(row.path)"
        ].joined(separator: "\n")
    }

    private static func formatBytes(_ bytes: UInt64) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(clamping: bytes), countStyle: .memory)
    }

    private static func captureTrace() async throws -> URL {
        try await withCheckedThrowingContinuation { continuation in
            TraceCapture.capture { url, error in
                if let url {
                    continuation.resume(returning: url)
                } else {
                    continuation.resume(throwing: error ?? NSError(
                        domain: "Terminal_Jailed.ProcessTrace",
                        code: 1,
                        userInfo: [NSLocalizedDescriptionKey: L10n.pick(
                            zh: "进程 trace 捕获失败",
                            en: "Process trace capture failed",
                            vi: "Không thể thu thập trace tiến trình"
                        )]
                    ))
                }
            }
        }
    }
}

private extension String {
    func leftPadded(to width: Int) -> String {
        count >= width ? self : String(repeating: " ", count: width - count) + self
    }
}
