// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI
import QuickLook
import UIKit
import UniformTypeIdentifiers

// A scan keeps the grant alive even if cancellation races with dismissal.
// No bookmark, file contents or search history is stored.
private final class PickedFolder: Sendable {
    let url: URL

    init?(_ url: URL) {
        guard url.isFileURL, url.startAccessingSecurityScopedResource() else { return nil }
        self.url = url
    }

    deinit { url.stopAccessingSecurityScopedResource() }

    func scan() throws -> PickedFolderIndex {
        var outcome: Result<PickedFolderIndex, Error>?
        var error: NSError?
        NSFileCoordinator().coordinate(readingItemAt: url, options: .withoutChanges, error: &error) { folder in
            outcome = Result { try PickedFolderIndex.read(folder) }
        }
        if let error { throw error }
        guard let outcome else { throw CocoaError(.fileReadUnknown) }
        return try outcome.get()
    }
}

@MainActor
struct PickedFolderView: View {
    @Environment(\.appLanguage) private var language
    @State private var folder: PickedFolder?
    @State private var picking = false
    @State private var scanID = UUID()
    @State private var scanning = false
    @State private var index: PickedFolderIndex?
    @State private var ordered: [PickedFolderIndex.Entry] = []
    @State private var query = ""
    @State private var order = PickedFolderIndex.Order.name
    @State private var pageSize = 100
    @State private var preview: URL?
    @State private var shareEntry: PickedFolderIndex.Entry?
    @State private var problem: String?
    let onClose: () -> Void

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button { picking = true } label: {
                        Label(folder?.url.lastPathComponent ?? language.text("folder.choose"),
                              systemImage: "folder.badge.plus")
                    }
                    if scanning {
                        HStack {
                            ProgressView()
                            Text(language.text("folder.scanning"))
                            Spacer()
                            Button(language.text("common.cancel")) { clear() }
                        }
                    } else if folder != nil {
                        Button(language.text("folder.forget")) { clear() }
                    }
                } footer: {
                    Text(language.text("folder.scope"))
                }
                if let index { results(index) }
            }
            .navigationTitle(language.text("m7c.tool.folder"))
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, prompt: language.text("folder.prompt"))
            .autocorrectionDisabled()
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(action: onClose) { Image(systemName: "xmark") }
                        .accessibilityLabel(language.text("m7c.close"))
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { startScan() } label: { Image(systemName: "arrow.clockwise") }
                        .disabled(folder == nil || scanning)
                        .accessibilityLabel(language.text("folder.refresh"))
                }
            }
            .fileImporter(isPresented: $picking, allowedContentTypes: [.folder]) { result in
                guard case .success(let url) = result, let selection = PickedFolder(url) else {
                    problem = "folder.read_error"
                    return
                }
                folder = selection
                query = ""
                startScan()
            }
            .task(id: scanID) { await load(id: scanID) }
            .onChange(of: order) { _, value in
                ordered = index?.ordered(value) ?? []
                pageSize = 100
            }
            .onChange(of: query) { _, _ in pageSize = 100 }
            .quickLookPreview($preview)
            .sheet(item: $shareEntry) { entry in
                if let folder { PickedFolderShareSheet(folder: folder, entry: entry) }
            }
            .alert(language.text(problem ?? "folder.read_error"), isPresented: Binding(
                get: { problem != nil }, set: { if !$0 { problem = nil } }
            )) {
                Button(language.text("m7c.close"), role: .cancel) { problem = nil }
            }
        }
    }

    @ViewBuilder
    private func results(_ index: PickedFolderIndex) -> some View {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let matches = needle.isEmpty ? ordered : ordered.filter { $0.matches(needle) }
        Section {
            Picker(language.text("folder.sort"), selection: $order) {
                ForEach(PickedFolderIndex.Order.allCases, id: \.self) { value in
                    Text(language.text(value.rawValue)).tag(value)
                }
            }.pickerStyle(.segmented)
            if index.limited || index.incomplete {
                Label(language.text(index.limited ? "folder.limit" : "folder.skipped"),
                      systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
            }
            if matches.isEmpty {
                Text(language.text(needle.isEmpty ? "folder.empty" : "folder.no_matches"))
                    .foregroundStyle(.secondary)
            }
            ForEach(matches.prefix(pageSize)) { entry in
                HStack {
                    Button {
                        guard let folder, let url = PickedFolderIndex.fileURL(for: entry, in: folder.url),
                              QLPreviewController.canPreview(url as NSURL) else {
                            problem = "folder.preview_error"
                            return
                        }
                        preview = url
                    } label: {
                        fileRow(entry)
                    }
                    Button {
                        guard let folder, PickedFolderIndex.fileURL(for: entry, in: folder.url) != nil else {
                            problem = "folder.share_error"
                            return
                        }
                        shareEntry = entry
                    } label: {
                        Image(systemName: "square.and.arrow.up")
                            .foregroundStyle(AppTheme.accent)
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel(language.text("folder.share_file_for", entry.name))
                }
                .buttonStyle(.plain)
            }
            if matches.count > pageSize {
                Button(language.text("folder.more")) { pageSize += 100 }
            }
        } header: {
            Text(language.text("folder.results", matches.count))
        }
    }

    private func fileRow(_ entry: PickedFolderIndex.Entry) -> some View {
        HStack(spacing: 12) {
            AppRowIcon(systemName: "doc.text.magnifyingglass", tint: .cyan)
            VStack(alignment: .leading, spacing: 4) {
                Text(entry.name).font(.m7c(.body).weight(.semibold)).foregroundStyle(.primary)
                if entry.path != entry.name {
                    Text(entry.path).lineLimit(2).truncationMode(.middle)
                }
                HStack {
                    if let bytes = entry.bytes {
                        Text(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file))
                    }
                    if let modified = entry.modified {
                        Text(modified.formatted(date: .abbreviated, time: .shortened))
                    }
                }
            }
            .font(.m7c(.caption))
            .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }

    private func clear() {
        shareEntry = nil
        folder = nil
        scanID = UUID()
        index = nil
        ordered = []
        scanning = false
        query = ""
    }

    private func startScan() {
        scanID = UUID()
        index = nil
        ordered = []
        pageSize = 100
        scanning = true
    }

    private func load(id: UUID) async {
        guard let folder, scanning else { return }
        let sort = order
        let task = Task.detached(priority: .userInitiated) {
            let snapshot = try folder.scan()
            try Task.checkCancellation()
            return (snapshot, snapshot.ordered(sort))
        }
        let outcome = await withTaskCancellationHandler {
            await task.result
        } onCancel: { task.cancel() }
        guard !Task.isCancelled, scanID == id else { return }
        scanning = false
        switch outcome {
        case .success(let value):
            index = value.0
            ordered = value.1
        case .failure:
            problem = "folder.read_error"
        }
    }
}

private struct PickedFolderShareSheet: UIViewControllerRepresentable {
    let folder: PickedFolder
    let entry: PickedFolderIndex.Entry

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let provider = NSItemProvider()
        provider.suggestedName = entry.name
        let type = UTType(filenameExtension: entry.url.pathExtension, conformingTo: .data) ?? .data
        provider.registerFileRepresentation(for: type, openInPlace: false) { [folder, entry] complete in
            // Keep the picker grant alive and resolve the file again when iOS requests the copy.
            guard let url = PickedFolderIndex.fileURL(for: entry, in: folder.url) else {
                complete(nil, false, CocoaError(.fileNoSuchFile))
                return nil
            }
            complete(url, true, nil)
            return nil
        }
        let configuration = UIActivityItemsConfiguration(itemProviders: [provider])
        return UIActivityViewController(activityItemsConfiguration: configuration)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
