// SPDX-License-Identifier: GPL-3.0-only
//
//  IconThemeRepoBrowser.swift
//  Online theme repos (Cowabunga format) for both app-icon themes (.zip) and
//  passcode themes (.passthm), with a custom JSON URL, grid/list views, and
//  on-device saving of downloaded themes.
//

import SwiftUI
import UIKit
import ImageIO
import UniformTypeIdentifiers

// MARK: - Model

struct IconTheme: Codable, Identifiable, Hashable {
    let name: String
    let description: String?
    let url: String
    let preview: String?
    let version: String?
    struct Contact: Codable, Hashable { let Twitter: String?; let GitHub: String? }
    let contact: Contact?

    var id: String { name }

    /// Developer handle to credit (Twitter preferred, then GitHub).
    var authorHandle: String? {
        if let t = contact?.Twitter, !t.trimmingCharacters(in: .whitespaces).isEmpty { return t }
        if let g = contact?.GitHub, !g.trimmingCharacters(in: .whitespaces).isEmpty { return g }
        return nil
    }
    var authorIsTwitter: Bool { !(contact?.Twitter ?? "").trimmingCharacters(in: .whitespaces).isEmpty }
    /// Tappable profile URL built from the handle (bare handle, @handle, or URL).
    var authorURL: URL? {
        func normalize(_ raw: String, host: String) -> URL? {
            let v = raw.trimmingCharacters(in: .whitespaces)
            if v.isEmpty { return nil }
            if v.hasPrefix("http://") || v.hasPrefix("https://") { return URL(string: v) }
            let handle = v.hasPrefix("@") ? String(v.dropFirst()) : v
            return URL(string: "https://\(host)/\(handle)")
        }
        if let t = contact?.Twitter, let u = normalize(t, host: "x.com") { return u }
        if let g = contact?.GitHub, let u = normalize(g, host: "github.com") { return u }
        return nil
    }
}

// MARK: - Theme kind

enum ThemeKind {
    case icon, passcode

    var defaultRepoURL: String {
        switch self {
        case .icon:
            return "https://raw.githubusercontent.com/sourcelocation/Cowabunga-theme-repo/refs/heads/main/icon-themes.json"
        case .passcode:
            return "https://raw.githubusercontent.com/sourcelocation/Cowabunga-theme-repo/refs/heads/main/passcode-themes.json"
        }
    }
    var customURLKey: String { self == .icon ? "iconThemeRepoURL" : "passcodeThemeRepoURL" }
    var savedSubdir: String { self == .icon ? "icon" : "passcode" }
    var fileExtension: String { self == .icon ? "zip" : "passthm" }
    var title: String { self == .icon ? "Icon Themes" : "Passcode Themes" }
}

// MARK: - Saved themes on disk

enum ThemeStorage {
    static func dir(_ kind: ThemeKind) -> URL {
        let d = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Samae/SavedThemes/\(kind.savedSubdir)", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }

    static func saved(_ kind: ThemeKind) -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(
            at: dir(kind), includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? [])
            .sorted { $0.lastPathComponent.localizedCaseInsensitiveCompare($1.lastPathComponent) == .orderedAscending }
    }

    @discardableResult
    static func save(_ src: URL, kind: ThemeKind, name: String) throws -> URL {
        let ext = src.pathExtension.isEmpty ? kind.fileExtension : src.pathExtension
        let safe = name.replacingOccurrences(of: "/", with: "-").trimmingCharacters(in: .whitespaces)
        let dest = dir(kind).appendingPathComponent("\(safe.isEmpty ? "theme" : safe).\(ext)")
        try? FileManager.default.removeItem(at: dest)
        try FileManager.default.copyItem(at: src, to: dest)
        return dest
    }

    static func delete(_ url: URL) { try? FileManager.default.removeItem(at: url) }
}

// MARK: - Repo service + theme reading

enum IconThemeRepo {
    static let defaultRepoURL = ThemeKind.icon.defaultRepoURL

    static func savedCustomURL(_ kind: ThemeKind) -> String {
        UserDefaults.standard.string(forKey: kind.customURLKey) ?? ""
    }
    static func setCustomURL(_ value: String, _ kind: ThemeKind) {
        UserDefaults.standard.set(value, forKey: kind.customURLKey)
    }

    static func fetch(from urlString: String) async throws -> (themes: [IconTheme], base: URL) {
        guard let url = URL(string: urlString.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            throw IconThemeError.invalidInput(L("Invalid repository URL."))
        }
        let (data, response) = try await URLSession.shared.data(from: url)
        guard let http = response as? HTTPURLResponse, 200..<300 ~= http.statusCode else {
            throw IconThemeError.io(L("Could not load the repository."))
        }
        let themes = try JSONDecoder().decode([IconTheme].self, from: data)
        return (themes, url.deletingLastPathComponent())
    }

    static func absoluteURL(_ relative: String, base: URL) -> URL? {
        if let direct = URL(string: relative), direct.scheme != nil { return direct }
        return URL(string: relative, relativeTo: base)?.absoluteURL
    }

    /// Downloads a theme file to a temporary location.
    static func download(from url: URL) async throws -> URL {
        let (data, response) = try await URLSession.shared.data(from: url)
        guard let http = response as? HTTPURLResponse, 200..<300 ~= http.statusCode else {
            throw IconThemeError.io(L("Could not download the theme."))
        }
        let dest = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathExtension(url.pathExtension.isEmpty ? "dat" : url.pathExtension)
        try data.write(to: dest, options: .atomic)
        return dest
    }

    // MARK: Icon extraction (.zip / theme folder)

    static func icons(fromZipAt zipURL: URL) throws -> [IconImport] {
        let out = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: out) }
        let extracted: ZIPArchiveExtractionResult
        do {
            extracted = try ZIPArchiveExtractor.extract(archiveURL: zipURL, into: out)
        } catch {
            throw IconThemeError.io(L("The theme archive could not be opened."))
        }
        return try icons(fromFolder: extracted.destinationURL, scoped: false)
    }

    static func icons(fromFolder folder: URL, scoped: Bool = true) throws -> [IconImport] {
        let stop = scoped ? folder.startAccessingSecurityScopedResource() : false
        defer { if stop { folder.stopAccessingSecurityScopedResource() } }

        guard let walker = FileManager.default.enumerator(
            at: folder, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles]) else {
            throw IconThemeError.io(L("The folder could not be read."))
        }
        var seen = Set<String>()
        var result: [IconImport] = []
        for case let file as URL in walker {
            guard file.pathExtension.lowercased() == "png",
                  let bundleID = bundleID(fromFileName: file.lastPathComponent),
                  seen.insert(bundleID.lowercased()).inserted,
                  let png = render(file) else { continue }
            result.append(IconImport(id: bundleID, title: IconThemeStore.friendlyName(for: bundleID), png: png))
        }
        guard !result.isEmpty else {
            throw IconThemeError.invalidInput(L("No icons named by Bundle ID were found."))
        }
        return result.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
    }

    static func bundleID(fromFileName name: String) -> String? {
        var base = (name as NSString).deletingPathExtension.trimmingCharacters(in: .whitespaces)
        for suffix in ["-large", "@3x", "@2x"] where base.hasSuffix(suffix) {
            base = String(base.dropLast(suffix.count)); break
        }
        base = base.trimmingCharacters(in: .whitespaces)
        return IconLayout.validBundleID(base) ? base : nil
    }

    static func render(_ fileURL: URL) -> Data? {
        autoreleasepool {
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 512,
            ]
            guard let source = CGImageSourceCreateWithURL(fileURL as CFURL, nil),
                  let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
            return Skins.png(from: UIImage(cgImage: cg), size: CGSize(width: 256, height: 256))
        }
    }
}

// MARK: - Generic theme browser (grid / list + saved)

struct ThemeRepoBrowser: View {
    @AppStorage(AppThemeStore.key) private var themeID = "default"
    let kind: ThemeKind
    var onIcons: (([IconImport]) -> Void)? = nil
    var onPasscode: ((URL) -> Void)? = nil

    @Environment(\.dismiss) private var dismiss
    @AppStorage("Samae.themeRepoGrid") private var gridMode = true
    @State private var repoURL: String
    @State private var themes: [IconTheme] = []
    @State private var base: URL?
    @State private var loading = false
    @State private var working: String?
    @State private var error: String?
    @State private var savedURLs: [URL] = []

    init(kind: ThemeKind, onIcons: (([IconImport]) -> Void)? = nil, onPasscode: ((URL) -> Void)? = nil) {
        self.kind = kind
        self.onIcons = onIcons
        self.onPasscode = onPasscode
        let saved = IconThemeRepo.savedCustomURL(kind)
        _repoURL = State(initialValue: saved.isEmpty ? kind.defaultRepoURL : saved)
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    // URL card — link icon, monospaced text, clear button inside a pill.
                    HStack(spacing: 10) {
                        Image(systemName: "link")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .frame(width: 20)
                        TextField(L("Repository JSON URL"), text: $repoURL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .font(.system(size: 13, design: .monospaced))
                            .lineLimit(1)
                            .truncationMode(.middle)
                        if !repoURL.isEmpty {
                            Button { repoURL = "" } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.vertical, 2)

                    // Primary action row — Load fills the row, Paste sits to its right.
                    HStack(spacing: 10) {
                        Button {
                            Task { await load() }
                        } label: {
                            HStack(spacing: 6) {
                                if loading {
                                    ProgressView().controlSize(.mini).tint(.white)
                                } else {
                                    Image(systemName: "arrow.down.circle.fill")
                                }
                                Text(L("Load"))
                                    .fontWeight(.semibold)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                        }
                        .buttonStyle(.borderedProminent)
                        .buttonBorderShape(.capsule)
                        .controlSize(.regular)
                        .disabled(loading || repoURL.trimmingCharacters(in: .whitespaces).isEmpty)

                        Button {
                            if let s = UIPasteboard.general.string {
                                repoURL = s.trimmingCharacters(in: .whitespacesAndNewlines)
                            }
                        } label: {
                            Image(systemName: "doc.on.clipboard")
                                .font(.system(size: 15, weight: .semibold))
                                .frame(width: 44, height: 34)
                        }
                        .buttonStyle(.bordered)
                        .buttonBorderShape(.capsule)
                        .accessibilityLabel(L("Paste"))
                    }
                    .listRowSeparator(.hidden)

                    // Secondary: reset to built-in source, as a quiet text link.
                    Button {
                        repoURL = kind.defaultRepoURL
                        IconThemeRepo.setCustomURL("", kind)
                        Task { await load() }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "arrow.uturn.backward")
                            Text(L("Reset to default source"))
                        }
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    }
                } header: {
                    Label(L("Theme source"), systemImage: "shippingbox")
                } footer: {
                    Text(L("Paste any Cowabunga-format themes JSON URL, or use the built-in repo."))
                        .font(.footnote)
                }
                .themedCard()

                if let error { Text(error).foregroundStyle(.red) }

                if !savedURLs.isEmpty {
                    Section {
                        ForEach(savedURLs, id: \.self) { url in
                            Button { Task { await useSaved(url) } } label: {
                                Label(url.deletingPathExtension().lastPathComponent, systemImage: "arrow.down.doc")
                            }
                            .disabled(working != nil)
                        }
                        .onDelete { idx in
                            for i in idx { ThemeStorage.delete(savedURLs[i]) }
                            savedURLs = ThemeStorage.saved(kind)
                        }
                    } header: {
                        Label(L("Saved"), systemImage: "tray.full")
                    }
                    .themedCard()
                }

                Section {
                    if loading && themes.isEmpty {
                        HStack { ProgressView(); Text(L("Loading themes…")) }
                    } else if gridMode {
                        gridContent
                    } else {
                        listContent
                    }
                } header: {
                    Text(L("Online"))
                }
                .themedCard()
            }
            .navigationTitle(Text(verbatim: kind.title))
            .navigationBarTitleDisplayMode(.inline)
        .themedScreenBackground(themeID)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(L("Done")) { dismiss() } }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        withAnimation { gridMode.toggle() }
                    } label: {
                        Image(systemName: gridMode ? "list.bullet" : "square.grid.2x2")
                    }
                }
            }
            .overlay {
                if let working {
                    VStack(spacing: 10) { ProgressView(); Text(working).font(.footnote).foregroundStyle(.secondary) }
                        .padding(20).background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14))
                }
            }
            .task {
                savedURLs = ThemeStorage.saved(kind)
                if themes.isEmpty { await load() }
            }
        }
    }

    // Grid of preview tiles.
    private var gridContent: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
            ForEach(themes) { theme in
                VStack(alignment: .leading, spacing: 6) {
                    Button { Task { await pick(theme) } } label: {
                        preview(theme).frame(height: 150).frame(maxWidth: .infinity)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                    }
                    .buttonStyle(.plain)
                    .disabled(working != nil)
                    Text(theme.name).font(.subheadline).lineLimit(1).foregroundStyle(.primary)
                    authorCredit(theme)
                }
            }
        }
        .padding(.vertical, 4)
    }

    // Vertical list rows.
    private var listContent: some View {
        ForEach(themes) { theme in
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 12) {
                    preview(theme).frame(width: 52, height: 52).clipShape(RoundedRectangle(cornerRadius: 10))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(theme.name).font(.body.weight(.medium)).foregroundStyle(.primary)
                        if let d = theme.description, !d.isEmpty {
                            Text(d).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                        }
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "arrow.down.circle.fill").foregroundStyle(.tint).imageScale(.large)
                }
                .contentShape(Rectangle())
                .onTapGesture { if working == nil { Task { await pick(theme) } } }
                authorCredit(theme)
            }
        }
    }

    /// Tappable developer credit — opens the theme author's X or GitHub profile.
    @ViewBuilder
    private func authorCredit(_ theme: IconTheme) -> some View {
        if let handle = theme.authorHandle, let url = theme.authorURL {
            let shown = theme.authorIsTwitter
                ? (handle.hasPrefix("@") ? handle : "@\(handle)")
                : handle
            Link(destination: url) {
                Label(shown, systemImage: theme.authorIsTwitter ? "at" : "chevron.left.forwardslash.chevron.right")
                    .font(.caption2).foregroundStyle(.tint).lineLimit(1)
            }
            .buttonStyle(.plain)
        }
    }

    @ViewBuilder
    private func preview(_ theme: IconTheme) -> some View {
        if let p = theme.preview, let b = base, let url = IconThemeRepo.absoluteURL(p, base: b) {
            AsyncImage(url: url) { phase in
                if let image = phase.image { image.resizable().scaledToFill() }
                else { Color(.secondarySystemFill) }
            }
        } else {
            ZStack { Color(.secondarySystemFill); Image(systemName: "paintpalette").foregroundStyle(.secondary) }
        }
    }

    // MARK: Actions

    private func load() async {
        loading = true; error = nil
        defer { loading = false }
        do {
            let trimmed = repoURL.trimmingCharacters(in: .whitespaces)
            let (list, baseURL) = try await IconThemeRepo.fetch(from: trimmed)
            themes = list; base = baseURL
            IconThemeRepo.setCustomURL(trimmed == kind.defaultRepoURL ? "" : trimmed, kind)
        } catch { self.error = error.localizedDescription }
    }

    private func pick(_ theme: IconTheme) async {
        guard let b = base, let url = IconThemeRepo.absoluteURL(theme.url, base: b) else {
            error = L("This theme has no valid download URL."); return
        }
        working = L("Downloading") + " \(theme.name)…"
        defer { working = nil }
        do {
            let tmp = try await IconThemeRepo.download(from: url)
            let saved = try ThemeStorage.save(tmp, kind: kind, name: theme.name)
            try? FileManager.default.removeItem(at: tmp)
            savedURLs = ThemeStorage.saved(kind)
            try await handle(saved)
        } catch { self.error = error.localizedDescription }
    }

    private func useSaved(_ url: URL) async {
        working = L("Loading") + "…"
        defer { working = nil }
        do { try await handle(url) }
        catch { self.error = error.localizedDescription }
    }

    private func handle(_ fileURL: URL) async throws {
        switch kind {
        case .icon:
            let icons = try await Task.detached(priority: .userInitiated) {
                try IconThemeRepo.icons(fromZipAt: fileURL)
            }.value
            onIcons?(icons)
        case .passcode:
            onPasscode?(fileURL)
        }
        dismiss()
    }
}

// MARK: - Theme folder picker (On My iPhone / Files)

struct ThemeFolderPicker: UIViewControllerRepresentable {
    let onPick: @MainActor (URL) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onPick: onPick) }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.folder], asCopy: false)
        picker.allowsMultipleSelection = false
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ controller: UIDocumentPickerViewController, context: Context) {}

    @MainActor
    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        private let onPick: @MainActor (URL) -> Void
        private var done = false
        init(onPick: @escaping @MainActor (URL) -> Void) { self.onPick = onPick }
        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            guard !done, let url = urls.first else { return }
            done = true
            onPick(url)
        }
    }
}
