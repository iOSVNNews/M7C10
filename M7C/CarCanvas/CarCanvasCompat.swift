// SPDX-License-Identifier: GPL-3.0-or-later
//
//  CarCanvasCompat.swift
//  Bridges CarCanvas CarPlay Wallpaper features onto M7C10's WQAccess/WQHotdog/M7CAccess layer.
//

import Foundation
import SwiftUI
import Darwin

enum CCLog {
    static func info(_ message: String) {
        m7c_log("[CarCanvas] \(message)")
    }

    static func error(_ message: String) {
        m7c_log("[CarCanvas][ERR] \(message)")
    }
}

final class CacheAccess {
    static let shared = CacheAccess()
    private init() {}

    private let accessLock = NSRecursiveLock()
    private static let extensionScopeKey = "CarCanvas.CacheAccess.extensionScope"

    static var hasActiveExtensionOnCurrentThread: Bool {
        Thread.current.threadDictionary[extensionScopeKey] != nil
    }

    func withAccess<T>(containerPath: String, _ body: () throws -> T) throws -> T {
        accessLock.lock()
        defer { accessLock.unlock() }
        guard let canonical = WQWhitelist.canonicalContainerPath(containerPath),
              WQWhitelist.isAllowedContainer(canonical, identifier: WQWhitelist.carPlayWallpaperBundleID) else {
            throw CCError.outsideWhitelist(containerPath)
        }
        guard m7c_grant(containerPath) || m7c_grant(canonical) else {
            CCLog.error("grant failed for CarPlay container \(containerPath)")
            throw CCError.accessFailed(-1)
        }
        let cacheDir = canonical + "/" + WQWhitelist.cacheRelativePath
        _ = m7c_grant(cacheDir)
        Thread.current.threadDictionary[CacheAccess.extensionScopeKey] = true
        defer { Thread.current.threadDictionary.removeObject(forKey: CacheAccess.extensionScopeKey) }
        return try body()
    }
}

final class ContainerResolver {
    struct Resolved {
        let containerPath: String
        let cacheDirectory: String
        let files: [WallpaperTarget]
    }

    private static let cacheLock = NSLock()
    private static var cachedResult: Resolved?

    static func invalidateCache() {
        cacheLock.lock()
        cachedResult = nil
        cacheLock.unlock()
    }

    func resolve(forceRefresh: Bool = false) throws -> Resolved {
        if !forceRefresh {
            Self.cacheLock.lock()
            let existing = Self.cachedResult
            Self.cacheLock.unlock()
            if let existing { return existing }
        }

        guard let rawContainer = m7c_app_data_container(WQWhitelist.carPlayWallpaperBundleID),
              let container = WQWhitelist.canonicalContainerPath(rawContainer) else {
            throw CCError.cacheNotFound
        }
        let resolved: Resolved = try CacheAccess.shared.withAccess(containerPath: container) {
            let cacheDir = container + "/" + WQWhitelist.cacheRelativePath
            guard try WQWhitelist.cacheDirectoryExists(cacheDir) else {
                throw CCError.cacheNotFound
            }
            let files = try Self.cacheFiles(in: cacheDir)
            HistoryStore.shared.backUpMissingOriginals(files)
            var locked: Set<String> = []
            for file in files {
                if CacheLockFile.readLocked(file.path) == true {
                    locked.insert(file.fileName)
                }
            }
            DispatchQueue.main.async {
                CacheLockStore.shared.setAll(locked)
            }
            return Resolved(containerPath: container, cacheDirectory: cacheDir, files: files)
        }
        Self.cacheLock.lock()
        Self.cachedResult = resolved
        Self.cacheLock.unlock()
        return resolved
    }

    static func cacheFiles(in directory: String) throws -> [WallpaperTarget] {
        guard CacheAccess.hasActiveExtensionOnCurrentThread,
              WQWhitelist.isAllowedCacheDirectory(directory) else {
            throw CCError.outsideWhitelist(directory)
        }
        let entries = try FileManager.default.contentsOfDirectory(atPath: directory)
        var targets: [WallpaperTarget] = []
        for name in entries.sorted() {
            let path = directory + "/" + name
            guard WQWhitelist.isAllowedCacheFile(path, in: directory) else { continue }
            var info = stat()
            guard lstat(path, &info) == 0 else {
                let code = errno
                if code == ENOENT { continue }
                throw NSError(domain: NSPOSIXErrorDomain, code: Int(code),
                              userInfo: [NSLocalizedDescriptionKey: "Cache file lstat failed (errno \(code))."])
            }
            guard (info.st_mode & UInt16(S_IFMT)) == UInt16(S_IFREG) else { continue }
            targets.append(WallpaperTarget(path: path, fileName: name,
                                           appearance: WQWhitelist.appearance(of: name), byteCount: Int(info.st_size)))
        }
        return targets
    }
}

// MARK: - Root Container View for M7C10

@MainActor
struct CarCanvasRootView: View {
    var embedded: Bool = false
    var onClose: (() -> Void)? = nil
    var onOpenLogs: (() -> Void)? = nil

    @StateObject private var history = HistoryStore.shared
    @StateObject private var settings = SettingsStore.shared
    @State private var showGuide = false
    @State private var showClearConfirm = false
    @State private var clearError: String?
    @State private var clearedCount: Int?
    @State private var isRespringing = false

    private var pickerImage: UIImage? {
        guard let url = Bundle.main.url(forResource: "CarPlayWallpaperPicker", withExtension: "png") else {
            return nil
        }
        return UIImage(contentsOfFile: url.path)
    }

    var body: some View {
        Group {
            if embedded {
                browserContent
            } else {
                NavigationStack {
                    browserContent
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
        .environmentObject(history)
        .environmentObject(settings)
        .sheet(isPresented: $showGuide) { guideSheet }
        .fullScreenCover(isPresented: $isRespringing) { NeoSpringOverlay() }
        .confirmationDialog(L("WALLPAPER_CLEAR_CONFIRM_TITLE"), isPresented: $showClearConfirm) {
            Button(L("WALLPAPER_CLEAR"), role: .destructive) { clearAllCaches() }
            Button(L("COMMON_CANCEL"), role: .cancel) {}
        } message: {
            Text(L("WALLPAPER_CLEAR_CONFIRM_MESSAGE"))
        }
        .alert(L("COMMON_ERROR"), isPresented: Binding(get: { clearError != nil }, set: { if !$0 { clearError = nil } })) {
            Button(L("COMMON_OK")) { clearError = nil }
        } message: {
            Text(clearError ?? "")
        }
        .alert(L("CACHE_CLEAR_RESPRING_TITLE"), isPresented: Binding(get: { clearedCount != nil }, set: { if !$0 { clearedCount = nil } })) {
            Button(L("CACHE_CLEAR_RESPRING_NOW")) { clearedCount = nil; isRespringing = true }
            Button(L("CACHE_CLEAR_RESPRING_LATER"), role: .cancel) { clearedCount = nil }
        } message: {
            Text(LF("CACHE_CLEAR_DONE", clearedCount ?? 0))
        }
    }

    private var browserContent: some View {
        CarPlayBrowserView()
            .navigationTitle(L("m7c.tool.carcanvas"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    NavigationLink {
                        BackupListView()
                            .environmentObject(history)
                            .environmentObject(settings)
                    } label: {
                        Image(systemName: "clock.arrow.circlepath")
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Picker(L("SETTINGS_CHANNEL_ORDER"), selection: $settings.channelOrder) {
                            ForEach(CPBitmapTemplate.ChannelOrder.allCases) { order in
                                Text(order.label).tag(order)
                            }
                        }
                        Button { showGuide = true } label: {
                            Label(L("GUIDE_TITLE"), systemImage: "questionmark.circle")
                        }
                        if let onOpenLogs {
                            Button(action: onOpenLogs) {
                                Label(L("m7c.log"), systemImage: "doc.plaintext")
                            }
                        }
                        Divider()
                        Button(role: .destructive) { showClearConfirm = true } label: {
                            Label(L("WALLPAPER_CLEAR"), systemImage: "trash")
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                }
            }
    }

    private var guideSheet: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if let pickerImage {
                        Image(uiImage: pickerImage)
                            .resizable()
                            .scaledToFit()
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                    }
                    Text(L("GUIDE_STEP1_TITLE")).font(.headline)
                    Text(L("GUIDE_STEP1_BODY")).font(.subheadline)
                    Text(L("GUIDE_STEP2_TITLE")).font(.headline)
                    Text(L("GUIDE_STEP2_BODY")).font(.subheadline)
                    Text(L("GUIDE_STEP3_TITLE")).font(.headline)
                    Text(L("GUIDE_STEP3_BODY")).font(.subheadline)
                    Text(L("GUIDE_STEP4_TITLE")).font(.headline)
                    Text(L("GUIDE_STEP4_BODY")).font(.subheadline)
                    Text(L("GUIDE_STEP5_TITLE")).font(.headline)
                    Text(L("GUIDE_STEP5_BODY")).font(.subheadline)
                }
                .padding()
            }
            .navigationTitle(L("GUIDE_TITLE"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(L("COMMON_OK")) { showGuide = false }
                }
            }
        }
    }

    private func clearAllCaches() {
        Task.detached(priority: .userInitiated) {
            do {
                let count = try CacheWriter().clearCacheAndBackups()
                await MainActor.run { clearedCount = count }
            } catch {
                await MainActor.run { clearError = error.localizedDescription }
            }
        }
    }
}
