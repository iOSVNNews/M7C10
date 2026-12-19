// SPDX-License-Identifier: GPL-3.0-or-later
//
//  TerminalCompat.swift
//  M7C10 sandbox-aware shell session, telemetry bridge, and Terminal_Jailed compatibility layer.
//

import Foundation
import Darwin
import Combine
import UIKit

// Darwin's S_ISxxx macros are not imported into Swift.
private func S_ISDIR(_ m: mode_t) -> Bool { m & S_IFMT == S_IFDIR }
private func S_ISLNK(_ m: mode_t) -> Bool { m & S_IFMT == S_IFLNK }
private func S_ISREG(_ m: mode_t) -> Bool { m & S_IFMT == S_IFREG }

enum EngineLog {
    static let shared = EngineLogImpl()
}

final class EngineLogImpl {
    func add(_ message: String) {
        m7c_log("[Terminal] \(message)")
    }
}

enum L10n {
    static func t(_ key: String) -> String { m7c_localized(key) }
    static func pick(zh: String, en: String) -> String {
        m7c_language_code().hasPrefix("zh") ? zh : en
    }
}

enum WorkspaceError: LocalizedError {
    case readOnly
    case denied(String)
    case message(String)

    var errorDescription: String? {
        switch self {
        case .readOnly: return "Read-only workspace."
        case .denied(let p): return "Permission denied: \(p)"
        case .message(let m): return m
        }
    }
}

@MainActor
final class WorkspaceManager: ObservableObject {
    enum Tier {
        case full
        var canWrite: Bool { true }
    }
    struct RootEntry { let path: String }

    let tier: Tier = .full
    let appWorkspacePath: String
    var selectedRoot: RootEntry?

    init() {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let rootDir = docs.appendingPathComponent("TerminalRoot", isDirectory: true)
        try? FileManager.default.createDirectory(at: rootDir, withIntermediateDirectories: true)
        appWorkspacePath = rootDir.path
        selectedRoot = RootEntry(path: rootDir.path)
        Self.ensureShortcuts(in: rootDir)
    }

    func isAllowed(_ path: String) -> Bool {
        if path.hasPrefix(appWorkspacePath) { return true }
        if path.hasPrefix("/") {
            return m7c_grant(path) || m7c_grant((path as NSString).deletingLastPathComponent)
        }
        return false
    }

    private static func ensureShortcuts(in rootDir: URL) {
        let fm = FileManager.default
        let shortcuts: [(String, String)] = [
            ("Applications", "/private/var/mobile/Containers/Data/Application"),
            ("AppGroups", "/private/var/mobile/Containers/Shared/AppGroup"),
            ("Media", "/private/var/mobile/Media"),
            ("MobileLibrary", "/private/var/mobile/Library"),
            ("SystemData", "/private/var/containers/Data/System"),
            ("SystemGroups", "/private/var/containers/Shared/SystemGroup"),
        ]
        for (name, target) in shortcuts {
            let link = rootDir.appendingPathComponent(name)
            if (try? fm.destinationOfSymbolicLink(atPath: link.path)) == nil && !fm.fileExists(atPath: link.path) {
                try? fm.createSymbolicLink(atPath: link.path, withDestinationPath: target)
            }
        }
    }
}

@MainActor
final class TerminalSession: ObservableObject {
    @Published var transcript: String = ""
    @Published var prompt: String = "~/TerminalRoot"
    @Published var busy: Bool = false
    @Published var history: [String] = []

    let workspace = WorkspaceManager()
    private(set) var cwd: String
    private var envVars: [String: String] = [
        "TERM": "xterm-256color",
        "SHELL": "/bin/m7c-sh",
        "USER": "mobile",
        "LOGNAME": "mobile",
        "PATH": "/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin",
    ]
    private var runningTask: Task<Void, Never>?
    private var interrupted = false

    init() {
        cwd = workspace.appWorkspacePath
        envVars["HOME"] = workspace.appWorkspacePath
        envVars["PWD"] = cwd
        updatePrompt()
        transcript = """
        M7C10 Jailed Shell · \(UIDevice.current.systemName) \(UIDevice.current.systemVersion) · \(m7c_device_machine())
        Backend: \(m7c_access_backend_name()) · Type 'help' for commands.
        Root shortcuts: Applications · AppGroups · Media · MobileLibrary · SystemData · SystemGroups

        """
    }

    func clear() {
        transcript = ""
    }

    func appendNotice(_ text: String) {
        if text.isEmpty {
            transcript += "\(prompt) $\n"
        } else {
            transcript += "\(prompt) $ \(text)\n"
        }
    }

    func interruptCurrent() {
        interrupted = true
        runningTask?.cancel()
        transcript += "^C\n"
    }

    func forceTerminateCurrent() {
        interrupted = true
        runningTask?.cancel()
        busy = false
        transcript += "\n[terminated]\n"
    }

    func run(_ rawCommand: String) async {
        let trimmed = rawCommand.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if history.last != trimmed { history.append(trimmed) }
        transcript += "\(prompt) $ \(trimmed)\n"
        busy = true
        interrupted = false

        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            let parts = Self.splitSequence(trimmed)
            for part in parts {
                if self.interrupted || Task.isCancelled { break }
                let out = await self.executeSingle(part)
                if !out.isEmpty {
                    self.transcript += out.hasSuffix("\n") ? out : out + "\n"
                }
            }
            self.busy = false
        }
        runningTask = task
        await task.value
        runningTask = nil
    }

    // MARK: - Execution

    private func updatePrompt() {
        let home = workspace.appWorkspacePath
        if cwd == home {
            prompt = "~"
        } else if cwd.hasPrefix(home + "/") {
            prompt = "~/" + String(cwd.dropFirst(home.count + 1))
        } else {
            prompt = cwd
        }
        envVars["PWD"] = cwd
    }

    private func resolvePath(_ arg: String) throws -> String {
        if arg == "~" { return workspace.appWorkspacePath }
        if arg.hasPrefix("~/") {
            return (workspace.appWorkspacePath as NSString).appendingPathComponent(String(arg.dropFirst(2)))
        }
        let raw = arg.hasPrefix("/") ? arg : (cwd as NSString).appendingPathComponent(arg)
        let standardized = (raw as NSString).standardizingPath
        if !standardized.hasPrefix(workspace.appWorkspacePath) {
            _ = m7c_grant(standardized)
            _ = m7c_grant((standardized as NSString).deletingLastPathComponent)
        }
        return standardized
    }

    private func executeSingle(_ line: String) async -> String {
        let tokens = Self.tokenize(line)
        guard let cmd = tokens.first else { return "" }
        let args = Array(tokens.dropFirst())

        if let native = NativeSystemCommands.handle(name: cmd, args: args) {
            return native
        }

        if let fileResult = try? WorkspaceFileCommands.run(cmd, args: args, workspace: workspace,
                                                           cwd: cwd, home: workspace.appWorkspacePath,
                                                           resolve: { try self.resolvePath($0) }) {
            return fileResult
        }

        switch cmd {
        case "help":
            return """
            Navigation & Files:  ls [-la], cd, pwd, cat, head [-n N], tail [-n N], find, grep, stat, du, df
            Editing & POSIX:     mkdir, rmdir, touch, cp, mv, rm, ln, readlink, chmod, chown, chflags, xattr, truncate
            Sandbox & Apps:      grant <path>, apps [filter]
            System & Telemetry:  ps [filter], top, metrics <pid>, uname, sw_vers, hostname, whoami, id, env, clear
            """
        case "clear":
            transcript = ""
            return ""
        case "pwd":
            return cwd
        case "cd":
            let target = args.first ?? "~"
            do {
                let resolved = try resolvePath(target)
                var isDir: ObjCBool = false
                guard FileManager.default.fileExists(atPath: resolved, isDirectory: &isDir), isDir.boolValue else {
                    return "cd: \(target): Not a directory"
                }
                cwd = resolved
                updatePrompt()
                return ""
            } catch {
                return "cd: \(error.localizedDescription)"
            }
        case "echo":
            return args.map { arg in
                if arg.hasPrefix("$") {
                    return envVars[String(arg.dropFirst())] ?? ""
                }
                return arg
            }.joined(separator: " ")
        case "env", "printenv":
            if let key = args.first { return envVars[key] ?? "" }
            return envVars.keys.sorted().map { "\($0)=\(envVars[$0] ?? "")" }.joined(separator: "\n")
        case "which":
            let known: Set<String> = [
                "ls", "cd", "pwd", "cat", "head", "tail", "grep", "find", "stat", "du", "df",
                "mkdir", "rmdir", "touch", "cp", "mv", "rm", "ln", "readlink", "chmod", "chown",
                "chflags", "xattr", "truncate", "mktemp", "install", "grant", "apps", "ps", "top",
                "metrics", "uname", "sw_vers", "hostname", "whoami", "id", "env", "printenv", "echo", "clear", "help"
            ]
            return args.compactMap { known.contains($0) ? "/bin/\($0)" : "\($0): not found" }.joined(separator: "\n")
        case "grant":
            guard let p = args.first else { return "usage: grant <path>" }
            let target = (try? resolvePath(p)) ?? p
            return m7c_grant(target) ? "granted: \(target)" : "grant failed: \(target)"
        case "apps":
            let filter = args.first?.lowercased() ?? ""
            let entries = AppCatalog.entries().filter {
                filter.isEmpty || $0.bundleID.lowercased().contains(filter) || $0.name.lowercased().contains(filter)
            }.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
            if entries.isEmpty { return "No matching apps." }
            return entries.map { "\($0.bundleID)\t\($0.name)\t\($0.containerPath)" }.joined(separator: "\n")
        case "ls":
            return lsCmd(args)
        case "cat":
            return catCmd(args)
        case "head":
            return headTailCmd(args, isHead: true)
        case "tail":
            return headTailCmd(args, isHead: false)
        case "stat":
            return statCmd(args)
        case "grep":
            return grepCmd(args)
        case "find":
            return findCmd(args)
        case "du":
            return duCmd(args)
        case "df":
            return dfCmd()
        case "ps":
            return await SystemProcessTools.psOutput(filter: args.first)
        case "top":
            return await SystemProcessTools.topOutput()
        case "metrics":
            guard let pidStr = args.first, let pid = Int32(pidStr) else {
                return "usage: metrics <pid>"
            }
            do { return try await SystemProcessTools.metrics(pid: pid) }
            catch { return "metrics: \(error.localizedDescription)" }
        default:
            return "\(cmd): command not found (type 'help' for built-in commands)"
        }
    }

    private func lsCmd(_ args: [String]) -> String {
        var showAll = false
        var longFmt = false
        var paths: [String] = []
        for a in args {
            if a.hasPrefix("-") && a.count > 1 {
                if a.contains("a") { showAll = true }
                if a.contains("l") { longFmt = true }
            } else {
                paths.append(a)
            }
        }
        if paths.isEmpty { paths = ["."] }
        let fm = FileManager.default
        var output: [String] = []
        for p in paths {
            guard let full = try? resolvePath(p) else { continue }
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: full, isDirectory: &isDir) else {
                output.append("ls: \(p): No such file or directory")
                continue
            }
            if !isDir.boolValue {
                output.append(longFmt ? formatLong(full, name: p) : p)
                continue
            }
            guard let items = try? fm.contentsOfDirectory(atPath: full) else {
                output.append("ls: \(p): Permission denied")
                continue
            }
            let visible = items.filter { showAll || !$0.hasPrefix(".") }.sorted()
            if paths.count > 1 { output.append("\(p):") }
            if longFmt {
                for item in visible {
                    output.append(formatLong((full as NSString).appendingPathComponent(item), name: item))
                }
            } else {
                output.append(visible.joined(separator: "  "))
            }
        }
        return output.joined(separator: "\n")
    }

    private func formatLong(_ fullPath: String, name: String) -> String {
        var st = stat()
        guard lstat(fullPath, &st) == 0 else { return "? \(name)" }
        let kind: Character = S_ISDIR(st.st_mode) ? "d" : (S_ISLNK(st.st_mode) ? "l" : "-")
        let perm = String(format: "%03o", st.st_mode & 0o777)
        let size = String(format: "%8lld", st.st_size)
        if S_ISLNK(st.st_mode), let dest = try? FileManager.default.destinationOfSymbolicLink(atPath: fullPath) {
            return "\(kind)\(perm) \(size) \(name) -> \(dest)"
        }
        return "\(kind)\(perm) \(size) \(name)"
    }

    private func catCmd(_ args: [String]) -> String {
        guard !args.isEmpty else { return "usage: cat <file>..." }
        return args.map { arg -> String in
            guard let path = try? resolvePath(arg) else { return "cat: \(arg): invalid path" }
            do {
                let data = try Data(contentsOf: URL(fileURLWithPath: path))
                return String(data: data.prefix(262_144), encoding: .utf8) ?? "<binary \(data.count) bytes>"
            } catch {
                return "cat: \(arg): \(error.localizedDescription)"
            }
        }.joined(separator: "\n")
    }

    private func headTailCmd(_ args: [String], isHead: Bool) -> String {
        var count = 20
        var files: [String] = []
        var i = 0
        while i < args.count {
            if args[i] == "-n", i + 1 < args.count, let n = Int(args[i + 1]) {
                count = max(0, n)
                i += 2
                continue
            }
            files.append(args[i])
            i += 1
        }
        guard let target = files.first, let path = try? resolvePath(target) else {
            return "usage: \(isHead ? "head" : "tail") [-n N] <file>"
        }
        guard let text = try? String(contentsOfFile: path, encoding: .utf8) else {
            return "\(isHead ? "head" : "tail"): cannot read \(target)"
        }
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        return (isHead ? Array(lines.prefix(count)) : Array(lines.suffix(count))).joined(separator: "\n")
    }

    private func statCmd(_ args: [String]) -> String {
        guard let target = args.first, let path = try? resolvePath(target) else { return "usage: stat <path>" }
        var st = stat()
        guard lstat(path, &st) == 0 else { return "stat: \(target): \(String(cString: strerror(errno)))" }
        return String(format: "File: %@\nSize: %lld\tMode: %04o\tUID: %u GID: %u\tInode: %llu\tFlags: 0x%x",
                      path, st.st_size, st.st_mode & 0o7777, st.st_uid, st.st_gid, st.st_ino, st.st_flags)
    }

    private func grepCmd(_ args: [String]) -> String {
        guard args.count >= 2 else { return "usage: grep <pattern> <file>..." }
        let pattern = args[0]
        var matches: [String] = []
        for file in args.dropFirst() {
            guard let path = try? resolvePath(file),
                  let text = try? String(contentsOfFile: path, encoding: .utf8) else { continue }
            for (idx, line) in text.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
                if line.localizedCaseInsensitiveContains(pattern) {
                    let prefix = args.count > 2 ? "\(file):\(idx + 1):" : "\(idx + 1):"
                    matches.append("\(prefix)\(line)")
                    if matches.count >= 200 { return matches.joined(separator: "\n") }
                }
            }
        }
        return matches.isEmpty ? "(no matches)" : matches.joined(separator: "\n")
    }

    private func findCmd(_ args: [String]) -> String {
        let target = args.first ?? "."
        guard let root = try? resolvePath(target),
              let en = FileManager.default.enumerator(atPath: root) else {
            return "find: \(target): cannot open"
        }
        var results: [String] = []
        let filter = args.count >= 3 && args[1] == "-name" ? args[2] : nil
        while let rel = en.nextObject() as? String {
            if let filter, !(rel as NSString).lastPathComponent.localizedCaseInsensitiveContains(filter.replacingOccurrences(of: "*", with: "")) {
                continue
            }
            results.append((root as NSString).appendingPathComponent(rel))
            if results.count >= 500 {
                results.append("... (truncated at 500 entries)")
                break
            }
        }
        return results.joined(separator: "\n")
    }

    private func duCmd(_ args: [String]) -> String {
        let target = args.first ?? "."
        guard let root = try? resolvePath(target) else { return "du: invalid path" }
        var total: Int64 = 0
        if let en = FileManager.default.enumerator(atPath: root) {
            while let rel = en.nextObject() as? String {
                let p = (root as NSString).appendingPathComponent(rel)
                var st = stat()
                if lstat(p, &st) == 0 && S_ISREG(st.st_mode) { total += Int64(st.st_size) }
            }
        } else {
            var st = stat()
            if lstat(root, &st) == 0 { total = Int64(st.st_size) }
        }
        return "\(ByteCountFormatter.string(fromByteCount: total, countStyle: .file))\t\(root)"
    }

    private func dfCmd() -> String {
        guard let attrs = try? FileManager.default.attributesOfFileSystem(forPath: "/private/var/mobile"),
              let size = (attrs[.systemSize] as? NSNumber)?.int64Value,
              let free = (attrs[.systemFreeSize] as? NSNumber)?.int64Value else {
            return "df: unavailable"
        }
        let fmt = ByteCountFormatter()
        fmt.countStyle = .file
        return "Filesystem: /private/var\nTotal: \(fmt.string(fromByteCount: size))\nUsed:  \(fmt.string(fromByteCount: size - free))\nFree:  \(fmt.string(fromByteCount: free))"
    }

    // MARK: - Tokenizer

    private static func splitSequence(_ command: String) -> [String] {
        var result: [String] = []
        var cur = ""
        var quote: Character?
        for ch in command {
            if let q = quote {
                if ch == q { quote = nil }
                cur.append(ch)
            } else if ch == "\"" || ch == "'" {
                quote = ch
                cur.append(ch)
            } else if ch == ";" {
                let t = cur.trimmingCharacters(in: .whitespacesAndNewlines)
                if !t.isEmpty { result.append(t) }
                cur = ""
            } else {
                cur.append(ch)
            }
        }
        let t = cur.trimmingCharacters(in: .whitespacesAndNewlines)
        if !t.isEmpty { result.append(t) }
        return result
    }

    private static func tokenize(_ line: String) -> [String] {
        var tokens: [String] = []
        var cur = ""
        var quote: Character?
        var escaped = false
        for ch in line {
            if escaped { cur.append(ch); escaped = false; continue }
            if ch == "\\" { escaped = true; continue }
            if let q = quote {
                if ch == q { quote = nil }
                else { cur.append(ch) }
                continue
            }
            if ch == "\"" || ch == "'" { quote = ch; continue }
            if ch.isWhitespace {
                if !cur.isEmpty { tokens.append(cur); cur = "" }
                continue
            }
            cur.append(ch)
        }
        if !cur.isEmpty { tokens.append(cur) }
        return tokens
    }
}
