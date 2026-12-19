// SPDX-License-Identifier: GPL-3.0-only
// Preview PNGs named after bundle identifiers before applying a theme.
import SwiftUI
import ImageIO
import UniformTypeIdentifiers

struct IconImport: Identifiable {
    let id: String
    var title: String
    let png: Data

    /// Downsample while the picker URL is scoped. Keep only the rendered icon in memory.
    static func read(_ urls: [URL], titles: [String: String]) throws -> [IconImport] {
        var seen = Set<String>()
        var icons: [IconImport] = []
        for url in urls {
            try Task.checkCancellation()
            let id = url.deletingPathExtension().lastPathComponent
            guard IconLayout.validBundleID(id), seen.insert(id.lowercased()).inserted else {
                throw IconThemeError.invalidInput(L("Invalid or duplicate Bundle ID") + " · " + id)
            }
            let png = try autoreleasepool {
                let scoped = url.startAccessingSecurityScopedResource()
                defer {
                    if scoped {
                        url.stopAccessingSecurityScopedResource()
                    }
                }
                let options: [CFString: Any] = [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: 512,
                ]
                guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                      CGImageSourceGetType(source) as String? == UTType.png.identifier,
                      let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
                      let data = Skins.png(from: UIImage(cgImage: cg), size: CGSize(width: 256, height: 256)) else {
                    throw IconThemeError.invalidInput(L("Cannot read PNG") + " · " + url.lastPathComponent)
                }
                return data
            }
            let title = titles[id] ?? IconThemeStore.friendlyName(for: id)
            icons.append(IconImport(id: id, title: title, png: png))
        }
        return icons
    }
}

struct IconBatchView: View {
    @AppStorage(AppThemeStore.key) private var themeID = "default"
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var model: IconThemeModel
    @State private var picking = false
    @State private var showRepo = false
    @State private var showFolder = false
    @State private var reading = false
    @State private var icons: [IconImport] = []
    @State private var hideOriginal = true
    @State private var failure: String?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button(L("Browse Theme Repo")) {
                        showRepo = true
                    }
                    .disabled(reading)
                    Button(L("Import Theme Folder")) {
                        showFolder = true
                    }
                    .disabled(reading)
                    Button(L("Select PNG files")) {
                        picking = true
                    }
                    .disabled(reading)
                    if reading {
                        ProgressView()
                    }
                    Toggle(L("Auto-hide original app & replace in place"), isOn: $hideOriginal)
                } footer: {
                    Text(L("Pick an online theme, a theme folder (files named by Bundle ID such as com.apple.Maps-large.png), or individual PNGs. Review titles before applying."))
                }
                .themedCard()
                if let failure {
                    Text(failure).foregroundStyle(.red)
                }
                ForEach($icons) { $icon in
                    HStack {
                        IconThumb(data: icon.png)
                        VStack(alignment: .leading) {
                            TextField(L("Title"), text: $icon.title)
                            Text(icon.id).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                .onDelete { offsets in
                    icons.remove(atOffsets: offsets)
                }
            }
            .navigationTitle(L("Import icon theme"))
            .navigationBarTitleDisplayMode(.inline)
        .themedScreenBackground(themeID)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L("Cancel")) {
                        dismiss()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("Apply") + " (\(icons.count))") {
                        let selected = icons
                        let hide = hideOriginal
                        dismiss()
                        Task {
                            await model.applyBatch(selected, hideOriginal: hide)
                        }
                    }
                    .disabled(reading || model.busy || icons.isEmpty || icons.contains {
                        $0.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    })
                }
            }
            .fileImporter(isPresented: $picking, allowedContentTypes: [.png], allowsMultipleSelection: true) { result in
                reading = true
                icons = []
                failure = nil
                var titles: [String: String] = [:]
                for record in model.records {
                    titles[record.bundleID] = record.title
                }
                let existing = titles
                Task {
                    defer { reading = false }
                    do {
                        let urls = try result.get()
                        icons = try await Task.detached(priority: .userInitiated) {
                            try IconImport.read(urls, titles: existing)
                        }.value
                    } catch {
                        failure = error.localizedDescription
                    }
                }
            }
            .sheet(isPresented: $showRepo) {
                ThemeRepoBrowser(kind: .icon, onIcons: { imported in
                    icons = imported
                    failure = nil
                })
            }
            .sheet(isPresented: $showFolder) {
                ThemeFolderPicker { url in
                    readFolder(url)
                }
                .ignoresSafeArea()
            }
        }
    }
    private func readFolder(_ url: URL) {
        reading = true
        icons = []
        failure = nil
        Task {
            defer { reading = false }
            do {
                icons = try await Task.detached(priority: .userInitiated) {
                    try IconThemeRepo.icons(fromFolder: url)
                }.value
            } catch {
                failure = error.localizedDescription
            }
        }
    }

}
