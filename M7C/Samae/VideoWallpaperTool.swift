// SPDX-License-Identifier: GPL-3.0-only
//
//  VideoWallpaperTool.swift
//  Creates a PosterBoard animated video lock-screen wallpaper using VideoCAML.
//

import SwiftUI
import PhotosUI

@MainActor
struct VideoWallpaperTool: View {
    @EnvironmentObject private var app: AppModel
    @State private var videoItem: PhotosPickerItem?
    @State private var videoReverses = false
    @State private var busy = false
    @State private var statusMessage: String?
    @State private var canOpenPosterBoard = false

    var body: some View {
        List {
            Section {
                Toggle(L("Loop back and forth"), isOn: $videoReverses)
                    .disabled(busy)
                PhotosPicker(selection: $videoItem, matching: .videos, photoLibrary: .shared()) {
                    Label(L("Import a video"), systemImage: "film.fill")
                }
                .disabled(busy)
            } header: {
                Text(L("Video wallpaper"))
            } footer: {
                Text(L("Short clips up to 12 seconds are converted into a Core Animation wallpaper and installed into PosterBoard Collections."))
            }

            if busy {
                Section {
                    HStack(spacing: 12) {
                        ProgressView()
                        Text(L("Creating video wallpaper…"))
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .navigationTitle(L("Video Wallpaper"))
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: videoItem) { _, item in
            guard let item else { return }
            videoItem = nil
            Task { await importVideo(item) }
        }
        .alert(Brand.name, isPresented: Binding(
            get: { statusMessage != nil },
            set: { if !$0 { statusMessage = nil; canOpenPosterBoard = false } }
        )) {
            if canOpenPosterBoard {
                Button(L("Open Wallpaper Switcher")) {
                    statusMessage = nil
                    canOpenPosterBoard = false
                    _ = m7c_open_application("com.apple.PosterBoard")
                }
                Button(L("Refresh SpringBoard")) {
                    statusMessage = nil
                    canOpenPosterBoard = false
                    app.respring()
                }
            }
            Button(L("OK"), role: .cancel) {
                statusMessage = nil
                canOpenPosterBoard = false
            }
        } message: {
            Text(statusMessage ?? "")
        }
    }

    private func importVideo(_ item: PhotosPickerItem) async {
        busy = true
        defer { busy = false }
        do {
            guard let movie = try await item.loadTransferable(type: Movie.self) else {
                statusMessage = L("Could not load that video from Photos.")
                return
            }
            defer { try? FileManager.default.removeItem(at: movie.url) }
            let reverses = videoReverses
            let id = try await Task.detached(priority: .userInitiated) {
                try await VideoWallpaperStore.importVideo(from: movie.url, autoReverses: reverses) { line in
                    SamaeLog.shared.append("[video] \(line)")
                }
            }.value
            canOpenPosterBoard = true
            statusMessage = LF("Installed video wallpaper (%@). Open Wallpaper Switcher or refresh SpringBoard to select it.", id)
        } catch {
            canOpenPosterBoard = false
            statusMessage = error.localizedDescription
        }
    }
}
