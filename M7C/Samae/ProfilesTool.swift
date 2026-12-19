// SPDX-License-Identifier: GPL-3.0-only
//
//  ProfilesTool.swift
//  Edit the on-device configuration-profile "allow*" switches.
//

import SwiftUI

struct ProfilesTool: View {
    @AppStorage(AppThemeStore.key) private var themeID = "default"
    var body: some View {
        List {
            Section {
                ForEach(ProfileFile.allCases) { file in
                    NavigationLink {
                        ProfileEditor(file: file)
                    } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(file.title)
                            Text(verbatim: file.rawValue)
                                .font(.caption.monospaced())
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            } footer: {
                Text(L("Edit the restriction and supervision switches stored in the device configuration profiles. Originals are backed up before the first change."))
            }
            .themedCard()

            Section {
                NavigationLink {
                    FootnoteEditor()
                } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(L("Lock Screen Footnote"))
                        Text(verbatim: "SharedDeviceConfiguration.plist")
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                    }
                }
            } footer: {
                Text(L("Set the text shown at the bottom of the Lock Screen (LockScreenFootnote)."))
            }
            .themedCard()
        }
        .navigationTitle(L("Configuration Profiles"))
        .navigationBarTitleDisplayMode(.inline)
        .themedScreenBackground(themeID)
    }
}

private struct ProfileEditor: View {
    @AppStorage(AppThemeStore.key) private var themeID = "default"
    let file: ProfileFile

    @State private var options: [ProfileOption] = []
    @State private var working: [String: Bool] = [:]
    @State private var original: [String: Bool] = [:]
    @State private var query = ""
    @State private var loading = true
    @State private var busy = false
    @State private var hasBackup = false
    @State private var confirmRestore = false
    @State private var alert: AlertKind?

    private enum AlertKind: Identifiable {
        case applied, error(String)
        var id: String { switch self { case .applied: return "a"; case .error(let m): return "e" + m } }
    }

    private var changes: [String: Bool] {
        working.filter { key, value in original[key] != value }
    }

    private var filtered: [ProfileOption] {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return options }
        return options.filter {
            $0.key.localizedCaseInsensitiveContains(q) || Self.title(for: $0.key).localizedCaseInsensitiveContains(q)
        }
    }

    var body: some View {
        List {
            if file.needsReboot {
                Section {
                    Label(L("Changes here take effect after you reboot the device."), systemImage: "arrow.clockwise.circle")
                        .font(.footnote)
                        .foregroundStyle(.orange)
                }
                .themedCard()
            }
            if loading {
                Section { HStack { ProgressView(); Text(L("Loading…")) } }
                .themedCard()
            } else if options.isEmpty {
                Section { Text(L("No editable switches were found.")).foregroundStyle(.secondary) }
                .themedCard()
            } else {
                Section {
                    ForEach(filtered) { option in
                        Toggle(isOn: binding(for: option.key)) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(verbatim: Self.title(for: option.key))
                                Text(verbatim: option.key)
                                    .font(.caption2.monospaced())
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                } header: {
                    Text(String(format: L("%d switches"), options.count))
                }
                .themedCard()
            }

            if hasBackup {
                Section {
                    Button(role: .destructive) { confirmRestore = true } label: {
                        Label(L("Restore original"), systemImage: "arrow.uturn.backward")
                    }
                    .disabled(busy)
                }
                .themedCard()
            }
        }
        .searchable(text: $query, prompt: Text(L("Search switches")))
        .navigationTitle(Text(verbatim: file.rawValue))
        .navigationBarTitleDisplayMode(.inline)
        .themedScreenBackground(themeID)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(L("Apply")) { apply() }
                    .fontWeight(.semibold)
                    .disabled(busy || changes.isEmpty)
            }
        }
        .overlay {
            if busy {
                ProgressView().padding(20)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12))
            }
        }
        .task { await load() }
        .alert(L("Restore original profile?"), isPresented: $confirmRestore) {
            Button(L("Restore"), role: .destructive) { restore() }
            Button(L("Cancel"), role: .cancel) {}
        } message: {
            Text(L("Writes the backed-up copy from before your first edit.")
                 + (file.needsReboot ? " " + L("Reboot to apply.") : ""))
        }
        .alert(item: $alert) { kind in
            switch kind {
            case .applied:
                return Alert(title: Text(Brand.name),
                             message: Text(file.needsReboot
                                            ? L("Saved. Reboot your device to apply the changes.")
                                            : L("Saved.")),
                             dismissButton: .default(Text(L("OK"))))
            case .error(let message):
                return Alert(title: Text(Brand.name), message: Text(message),
                             dismissButton: .default(Text(L("OK"))))
            }
        }
    }

    private func binding(for key: String) -> Binding<Bool> {
        Binding(
            get: { working[key] ?? false },
            set: { working[key] = $0 }
        )
    }

    private func load() async {
        loading = true
        let target = file
        let result: Result<[ProfileOption], Error> = await Task.detached(priority: .userInitiated) {
            do { return .success(try ProfileStore.options(target)) }
            catch { return .failure(error) }
        }.value
        hasBackup = ProfileStore.hasBackup(file)
        loading = false
        switch result {
        case .success(let opts):
            options = opts
            let map = Dictionary(uniqueKeysWithValues: opts.map { ($0.key, $0.value) })
            original = map
            working = map
        case .failure(let error):
            alert = .error(error.localizedDescription)
        }
    }

    private func apply() {
        guard !busy else { return }
        let target = file, delta = changes
        busy = true
        Task {
            let result: Result<Void, Error> = await Task.detached(priority: .userInitiated) {
                do { try ProfileStore.apply(target, changes: delta) { SamaeLog.shared.append("[profile] \($0)") }
                    return .success(()) }
                catch { return .failure(error) }
            }.value
            busy = false
            switch result {
            case .success:
                original = working
                hasBackup = ProfileStore.hasBackup(file)
                alert = .applied
            case .failure(let error):
                alert = .error(error.localizedDescription)
            }
        }
    }

    private func restore() {
        guard !busy else { return }
        let target = file
        busy = true
        Task {
            let result: Result<Void, Error> = await Task.detached(priority: .userInitiated) {
                do { try ProfileStore.restore(target) { SamaeLog.shared.append("[profile] \($0)") }
                    return .success(()) }
                catch { return .failure(error) }
            }.value
            busy = false
            if case .failure(let error) = result { alert = .error(error.localizedDescription); return }
            await load()
            alert = .applied
        }
    }

    /// Apple product words that must stay whole, with their display form.
    private static let appleTokens: [(match: String, display: String)] = [
        ("iPhone", "iPhone"), ("iPadOS", "iPadOS"), ("iPad", "iPad"), ("iPod", "iPod"),
        ("iTunes", "iTunes"), ("ITunes", "iTunes"), ("iCloud", "iCloud"), ("iMessage", "iMessage"),
        ("iBeacon", "iBeacon"), ("iMac", "iMac"), ("WiFi", "Wi-Fi"),
    ]

    /// Turns a camelCase restriction key into a readable label, keeping Apple
    /// product words (iPhone, iTunes, Wi-Fi…), acronyms (VPN, NFC…) and numbers intact.
    /// "allowiPhoneMirroring" → "Allow iPhone Mirroring", "safariAllowPopups" → "Safari Allow Popups".
    static func title(for key: String) -> String {
        let chars = Array(key)
        var words: [String] = []
        var current = ""
        func flush() { if !current.isEmpty { words.append(current); current = "" } }

        var i = 0
        outer: while i < chars.count {
            for token in appleTokens {
                let tc = Array(token.match)
                if i + tc.count <= chars.count, Array(chars[i ..< i + tc.count]) == tc {
                    flush()
                    words.append(token.display)
                    i += tc.count
                    continue outer
                }
            }
            let c = chars[i]
            let next: Character? = i + 1 < chars.count ? chars[i + 1] : nil
            if c.isNumber {
                if let last = current.last, !last.isNumber { flush() }
                current.append(c); i += 1; continue
            }
            if c.isUppercase {
                if let last = current.last, last.isUppercase, let n = next, n.isLowercase {
                    flush()                 // acronym → word boundary (VPN|Creation)
                } else if let last = current.last, !last.isUppercase {
                    flush()                 // lowercase/digit → uppercase (new word)
                }
            }
            current.append(c); i += 1
        }
        flush()

        let titled = words.map { word -> String in
            if word.contains("-") { return word }                                                  // Wi-Fi
            if word.count > 1, word.allSatisfy({ $0.isUppercase || $0.isNumber }) { return word }   // acronym
            if word.first == "i", word.count > 1, word.dropFirst().first?.isUppercase == true { return word }  // iPhone
            return word.prefix(1).uppercased() + word.dropFirst()
        }
        return titled.joined(separator: " ")
    }
}

private struct FootnoteEditor: View {
    @AppStorage(AppThemeStore.key) private var themeID = "default"
    @State private var text = ""
    @State private var original = ""
    @State private var loading = true
    @State private var busy = false
    @State private var hasBackup = false
    @State private var confirmRestore = false
    @State private var alert: AlertKind?

    private enum AlertKind: Identifiable {
        case applied, error(String)
        var id: String { switch self { case .applied: return "a"; case .error(let m): return "e" + m } }
    }

    var body: some View {
        List {
            Section {
                TextField(L("Footnote text"), text: $text)
                    .textInputAutocapitalization(.sentences)
            } header: {
                Text(L("Lock Screen Footnote"))
            } footer: {
                Text(L("Leave empty to remove the footnote. Changes take effect after you reboot."))
            }
            .themedCard()
            if hasBackup {
                Section {
                    Button(role: .destructive) { confirmRestore = true } label: {
                        Label(L("Restore original"), systemImage: "arrow.uturn.backward")
                    }
                    .disabled(busy)
                }
                .themedCard()
            }
        }
        .navigationTitle(L("Lock Screen Footnote"))
        .navigationBarTitleDisplayMode(.inline)
        .themedScreenBackground(themeID)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(L("Apply")) { apply() }
                    .fontWeight(.semibold)
                    .disabled(busy || loading || text == original)
            }
        }
        .overlay { if busy || loading { ProgressView() } }
        .task { await load() }
        .alert(L("Restore original profile?"), isPresented: $confirmRestore) {
            Button(L("Restore"), role: .destructive) { restore() }
            Button(L("Cancel"), role: .cancel) {}
        } message: {
            Text(L("Writes the backed-up copy from before your first edit.") + " " + L("Reboot to apply."))
        }
        .alert(item: $alert) { kind in
            switch kind {
            case .applied:
                return Alert(title: Text(Brand.name),
                             message: Text(L("Saved. Reboot your device to apply the changes.")),
                             dismissButton: .default(Text(L("OK"))))
            case .error(let message):
                return Alert(title: Text(Brand.name), message: Text(message),
                             dismissButton: .default(Text(L("OK"))))
            }
        }
    }

    private func load() async {
        loading = true
        let current = await Task.detached(priority: .userInitiated) { ProfileStore.lockScreenFootnote() }.value
        hasBackup = ProfileStore.hasFootnoteBackup
        text = current
        original = current
        loading = false
    }

    private func apply() {
        guard !busy else { return }
        let value = text
        busy = true
        Task {
            let result: Result<Void, Error> = await Task.detached(priority: .userInitiated) {
                do { try ProfileStore.setLockScreenFootnote(value) { SamaeLog.shared.append("[profile] \($0)") }
                    return .success(()) }
                catch { return .failure(error) }
            }.value
            busy = false
            switch result {
            case .success:
                original = value
                hasBackup = ProfileStore.hasFootnoteBackup
                alert = .applied
            case .failure(let error):
                alert = .error(error.localizedDescription)
            }
        }
    }

    private func restore() {
        guard !busy else { return }
        busy = true
        Task {
            let result: Result<Void, Error> = await Task.detached(priority: .userInitiated) {
                do { try ProfileStore.restoreFootnote() { SamaeLog.shared.append("[profile] \($0)") }
                    return .success(()) }
                catch { return .failure(error) }
            }.value
            busy = false
            if case .failure(let error) = result { alert = .error(error.localizedDescription); return }
            await load()
            alert = .applied
        }
    }
}
