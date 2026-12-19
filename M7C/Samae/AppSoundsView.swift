// SPDX-License-Identifier: GPL-3.0-only
//
//  AppSoundsView.swift
//  Lists every installed user app, then shows the audio files in its bundle
//  and lets the user replace any of them with a file from the Files picker.
//

import SwiftUI
import UniformTypeIdentifiers

struct AppSoundsView: View {
    @AppStorage(AppThemeStore.key) private var themeID = "default"
    @State private var apps: [AppSoundApp] = []
    @State private var query = ""
    @State private var loading = true

    private var filtered: [AppSoundApp] {
        guard !query.isEmpty else { return apps }
        return apps.filter { $0.name.localizedCaseInsensitiveContains(query)
                          || $0.bundleID.localizedCaseInsensitiveContains(query) }
    }

    var body: some View {
        List {
            if loading {
                HStack(spacing: 10) {
                    ProgressView()
                    Text(L("Reading installed apps…"))
                }
                .themedCard()
            } else if apps.isEmpty {
                Text(L("No user apps found."))
                    .foregroundStyle(.secondary)
                    .themedCard()
            } else {
                Section {
                    ForEach(filtered) { app in
                        NavigationLink {
                            AppSoundsDetailView(app: app)
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(app.name).font(.body)
                                Text(app.bundleID).font(.caption).foregroundStyle(.secondary)
                            }
                            .padding(.vertical, 4)
                        }
                        .themedCard()
                    }
                } header: {
                    Text(String(format: L("%d apps"), filtered.count))
                } footer: {
                    Text(L("Replace any audio file an app ships with your own sound. Samae keeps the original so you can restore it later."))
                }
            }
        }
        .navigationTitle(L("App Sound Files"))
        .navigationBarTitleDisplayMode(.inline)
        .themedScreenBackground(themeID)
        .searchable(text: $query, prompt: L("Search apps"))
        .task { await reload() }
        .refreshable { await reload() }
    }

    private func reload() async {
        loading = true
        defer { loading = false }
        apps = await Task.detached(priority: .userInitiated) {
            AppSoundsStore.applications()
        }.value
    }
}

// MARK: - Detail

struct AppSoundsDetailView: View {
    let app: AppSoundApp
    @AppStorage(AppThemeStore.key) private var themeID = "default"
    @StateObject private var player = AppSoundPreviewPlayer()
    @State private var files: [AppSoundFile] = []
    @State private var loading = true
    @State private var loadError: String?
    @State private var toast: String?
    @State private var busyPath: String?
    @State private var pickerTarget: AppSoundFile?

    var body: some View {
        List {
            if loading {
                HStack(spacing: 10) {
                    ProgressView()
                    Text(L("Scanning bundle…"))
                }
                .themedCard()
            } else if files.isEmpty {
                Text(L("No audio files found in this app."))
                    .foregroundStyle(.secondary)
                    .themedCard()
            } else {
                Section {
                    ForEach(files) { file in
                        fileRow(file).themedCard()
                    }
                } header: {
                    Text(L("Audio files"))
                } footer: {
                    Text(L("Supported formats: caf, aif, m4a, m4r, wav, mp3, aac."))
                }
            }

            if let loadError {
                Section { Text(loadError).foregroundStyle(.red).themedCard() }
            }
        }
        .navigationTitle(app.name)
        .navigationBarTitleDisplayMode(.inline)
        .themedScreenBackground(themeID)
        .task { await reload() }
        .refreshable { await reload() }
        .sheet(item: $pickerTarget) { target in
            DocumentPicker(contentTypes: documentTypes) { url in
                Task { await apply(url: url, to: target) }
            }
        }
        .overlay(alignment: .bottom) {
            if let toast {
                Text(toast)
                    .font(.footnote)
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 10))
                    .padding(.bottom, 20)
                    .transition(.opacity)
            }
        }
        .onDisappear { player.stop() }
    }

    private var documentTypes: [UTType] {
        [.audio, .mp3, .mpeg4Audio, .wav, .aiff, UTType("com.apple.coreaudio-format") ?? .audio]
    }

    @ViewBuilder private func fileRow(_ file: AppSoundFile) -> some View {
        HStack(spacing: 10) {
            Button {
                togglePlay(file)
            } label: {
                Image(systemName: player.playingPath == file.path ? "stop.circle.fill" : "play.circle.fill")
                    .font(.title2)
            }
            .buttonStyle(.plain)

            VStack(alignment: .leading, spacing: 2) {
                Text(file.fileName).font(.footnote).lineLimit(1).truncationMode(.middle)
                Text("\(file.fileExtension.uppercased()) • \(sizeString(file.bytes))")
                    .font(.caption).foregroundStyle(.secondary)
                Text(file.relativePath).font(.caption2).foregroundStyle(.tertiary)
                    .lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: 0)
            if busyPath == file.path {
                ProgressView()
            } else {
                Menu {
                    Button {
                        pickerTarget = file
                    } label: {
                        Label(L("Replace with file"), systemImage: "arrow.down.doc")
                    }
                    if AppSoundsStore.hasBackup(for: file, in: app) {
                        Button(role: .destructive) {
                            Task { await restore(file) }
                        } label: {
                            Label(L("Restore original"), systemImage: "arrow.uturn.backward")
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
            }
        }
        .padding(.vertical, 4)
    }

    // MARK: - Actions

    private func reload() async {
        loading = true
        defer { loading = false }
        do {
            let found = try await Task.detached(priority: .userInitiated) {
                try AppSoundsStore.scan(app)
            }.value
            files = found
            loadError = nil
        } catch {
            loadError = error.localizedDescription
        }
    }

    private func togglePlay(_ file: AppSoundFile) {
        if player.playingPath == file.path { player.stop(); return }
        guard let bytes = try? Hotd0g.readOptional(file.path) else { return }
        player.toggle(path: file.path, data: bytes)
    }

    private func apply(url: URL, to file: AppSoundFile) async {
        busyPath = file.path
        defer { busyPath = nil }
        do {
            try await Task.detached(priority: .userInitiated) {
                try AppSoundsStore.replace(file, with: url, in: app)
            }.value
            showToast(L("Replaced."))
            await reload()
        } catch {
            showToast(error.localizedDescription)
        }
    }

    private func restore(_ file: AppSoundFile) async {
        busyPath = file.path
        defer { busyPath = nil }
        do {
            try await Task.detached(priority: .userInitiated) {
                try AppSoundsStore.restore(file, in: app)
            }.value
            showToast(L("Restored."))
            await reload()
        } catch {
            showToast(error.localizedDescription)
        }
    }

    private func showToast(_ text: String) {
        withAnimation(.easeOut(duration: 0.2)) { toast = text }
        Task {
            try? await Task.sleep(nanoseconds: 1_600_000_000)
            withAnimation(.easeIn(duration: 0.2)) { toast = nil }
        }
    }

    private func sizeString(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}

// MARK: - Document picker

private struct DocumentPicker: UIViewControllerRepresentable {
    let contentTypes: [UTType]
    let onPick: (URL) -> Void

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let vc = UIDocumentPickerViewController(forOpeningContentTypes: contentTypes, asCopy: true)
        vc.allowsMultipleSelection = false
        vc.delegate = context.coordinator
        return vc
    }
    func updateUIViewController(_ uiViewController: UIDocumentPickerViewController, context: Context) {}
    func makeCoordinator() -> Coord { Coord(onPick: onPick) }

    final class Coord: NSObject, UIDocumentPickerDelegate {
        let onPick: (URL) -> Void
        init(onPick: @escaping (URL) -> Void) { self.onPick = onPick }
        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            guard let url = urls.first else { return }
            onPick(url)
        }
    }
}
