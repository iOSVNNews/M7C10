// SPDX-License-Identifier: GPL-3.0-only
//
//  IconThemeTool.swift
//  Custom app icons via WebClips + automatic in-place swap in IconState.plist.
//

import SwiftUI
import PhotosUI
import UIKit

struct IconThemeTool: View {
    @AppStorage(AppThemeStore.key) private var themeID = "default"
    @EnvironmentObject private var model: IconThemeModel
    @EnvironmentObject private var app: AppModel
    @State private var showBatch = false
    @State private var showEditor = false
    @State private var confirmRestoreAll = false
    @State private var restoreLayout = false
    @State private var showSaveSheet = false
    @State private var presetName = ""
    @State private var showThemes = false
    @State private var showFolder = false
    @State private var importError: String?
    @AppStorage("Samae.skipClockTheme") private var skipClock = true
    @AppStorage("Samae.skipCalendarTheme") private var skipCalendar = true
    @AppStorage("Samae.icon.hideLabels") private var hideLabels = false

    var body: some View {
        List {
            Section {
                Button {
                    showThemes = true
                } label: {
                    Label {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(L("Browse icon themes"))
                            Text(L("Online themes and your saved ones, in one place"))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    } icon: {
                        Image(systemName: "square.grid.2x2.fill").foregroundStyle(.tint)
                    }
                }
                .disabled(model.busy)
                Button {
                    showFolder = true
                } label: {
                    Label(L("Import theme from a folder"), systemImage: "folder")
                }
                .disabled(model.busy)
                Button {
                    showEditor = true
                } label: {
                    Label(L("Set one app\u{2019}s icon"), systemImage: "plus.app")
                }
                .disabled(model.busy)
                Button {
                    showBatch = true
                } label: {
                    Label(L("Advanced: pick PNG files"), systemImage: "doc.badge.gearshape")
                }
                .disabled(model.busy)
            } header: {
                Label(L("Icon Themes"), systemImage: "paintpalette")
            } footer: {
                Text(L("Tap a theme to apply it. Only apps you have installed are themed, and your layout is backed up first."))
            }
            .themedCard()

            Section {
                Toggle(L("Hide labels on themed apps"), isOn: $hideLabels)
            } footer: {
                Text(L("Removes the name under each themed icon. Applies to icons you theme from now on; re-apply a theme to update existing ones."))
            }
            .themedCard()

            Section {
                Toggle(L("Skip Clock"), isOn: $skipClock)
                Toggle(L("Skip Calendar"), isOn: $skipCalendar)
            } header: {
                Label(L("Leave These Apps Alone"), systemImage: "hand.raised")
            } footer: {
                Text(L("Clock and Calendar animate their icons (seconds hand, today\u{2019}s date). Theming them freezes that, so they are skipped by default."))
            }
            .themedCard()

            if !model.records.isEmpty {
                Section(L("Themed Icons")) {
                    ForEach(model.records) { rec in
                        HStack(spacing: 12) {
                            IconThumb(data: IconThemeStore.shared.thumbnailData(for: rec))
                            VStack(alignment: .leading, spacing: 2) {
                                Text(rec.title)
                                    .font(.body.weight(.medium))
                                    .lineLimit(1)
                                Text(rec.bundleID)
                                    .font(.caption.monospaced())
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            Spacer(minLength: 8)
                            Button(L("Restore"), role: .destructive) {
                                Task { await model.restore(rec) }
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .disabled(model.busy)
                        }
                        .padding(.vertical, 3)
                    }
                }
                .themedCard()
            }

            if model.hasLayoutBackup || !model.records.isEmpty {
                Section {
                    if !model.records.isEmpty {
                        Button(L("Remove custom icons and keep current layout")) {
                            restoreLayout = false
                            confirmRestoreAll = true
                        }
                        .disabled(model.busy)
                    }
                    if model.hasLayoutBackup {
                        Button(role: .destructive) {
                            restoreLayout = true
                            confirmRestoreAll = true
                        } label: {
                            Label(L("Restore All & Original Layout"), systemImage: "arrow.uturn.backward")
                        }
                        .disabled(model.busy)
                        Button {
                            Task { await model.forceRestoreIconState() }
                        } label: {
                            Label(L("Restore icon layout from backup"), systemImage: "clock.arrow.circlepath")
                        }
                        .disabled(model.busy)
                    }
                }
                .themedCard()
            }

            Section {
                Button {
                    presetName = Self.defaultPresetName()
                    showSaveSheet = true
                } label: {
                    Label(L("Save current Home Screen"), systemImage: "square.and.arrow.down.on.square")
                }
                .disabled(model.busy)
                ForEach(model.presets) { preset in
                    HStack(spacing: 12) {
                        Image(systemName: "rectangle.on.rectangle.angled")
                            .foregroundStyle(.secondary)
                            .frame(width: 30)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(preset.name).font(.body.weight(.medium)).lineLimit(1)
                            Text(preset.date.formatted(date: .abbreviated, time: .shortened))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 8)
                        Button(L("Apply")) { Task { await model.restorePreset(preset) } }
                            .buttonStyle(.bordered).controlSize(.small).disabled(model.busy)
                    }
                    .padding(.vertical, 3)
                }
                .onDelete { idx in for i in idx { model.deletePreset(model.presets[i]) } }
            } header: {
                Text(L("Home Screen Presets"))
            } footer: {
                Text(L("Save the whole Home Screen \u{2014} including the current theme \u{2014} then switch back anytime."))
            }
            .themedCard()
        }
        .navigationTitle(L("Icon Themes"))
        .navigationBarTitleDisplayMode(.inline)
        .themedScreenBackground(themeID)
        .task { await model.refreshApps() }
        .sheet(isPresented: $showBatch) {
            IconBatchView()
        }
        .sheet(isPresented: $showThemes) {
            ThemeRepoBrowser(kind: .icon, onIcons: { imported in
                Task { await model.applyBatch(imported, hideOriginal: true) }
            })
        }
        .sheet(isPresented: $showFolder) {
            ThemeFolderPicker { url in readFolder(url) }
                .ignoresSafeArea()
        }
        .alert(L("Import Failed"), isPresented: Binding(
            get: { importError != nil }, set: { if !$0 { importError = nil } }
        )) {
            Button(L("OK"), role: .cancel) {}
        } message: { Text(importError ?? "") }
        .sheet(isPresented: $showEditor) {
            IconThemeEditorSheet(homeApps: model.homeApps) { bundleID, title, png, hideOriginal in
                Task { await model.apply(bundleID: bundleID, title: title, iconPNG: png, hideOriginal: hideOriginal) }
            }
        }
        .overlay { if model.busy { BusyOverlay(title: model.busyTitle, log: model.log) } }
        .animation(.easeInOut(duration: 0.18), value: model.busy)
        .alert(Brand.name, isPresented: Binding(
            get: { model.alertMessage != nil },
            set: { if !$0 { model.alertMessage = nil; model.offerRespring = false } }
        )) {
            if model.offerRespring {
                Button(L("Refresh SpringBoard")) {
                    model.alertMessage = nil
                    model.offerRespring = false
                    app.respring()
                }
                Button(L("Later"), role: .cancel) {
                    model.alertMessage = nil
                    model.offerRespring = false
                }
            } else {
                Button(L("OK")) { model.alertMessage = nil }
            }
        } message: {
            Text(model.alertMessage ?? "")
        }
        .background(
            Color.clear.alert(L("Restore all custom icons?"), isPresented: $confirmRestoreAll) {
                Button(L("Restore"), role: .destructive) {
                    Task { await model.restoreAll(originalLayout: restoreLayout) }
                }
                Button(L("Cancel"), role: .cancel) {}
            } message: {
                if restoreLayout {
                    Text(L("Restore the first layout backup? Later Home Screen changes will be lost."))
                } else {
                    Text(L("Remove only custom icons and keep your current Home Screen layout?"))
                }
            }
        )
        .alert(L("Save Home Screen"), isPresented: $showSaveSheet) {
            TextField(L("Name"), text: $presetName)
            Button(L("Save")) {
                let name = presetName
                Task { await model.savePreset(name: name) }
            }
            Button(L("Cancel"), role: .cancel) {}
        } message: {
            Text(L("Save the current Home Screen layout and applied theme under a name."))
        }
    }

    private func readFolder(_ url: URL) {
        importError = nil
        Task {
            do {
                let icons = try await Task.detached(priority: .userInitiated) {
                    try IconThemeRepo.icons(fromFolder: url)
                }.value
                await model.applyBatch(icons, hideOriginal: true)
            } catch {
                importError = error.localizedDescription
            }
        }
    }

    static func defaultPresetName() -> String {
        let df = DateFormatter(); df.dateFormat = "MMM d, HH:mm"
        return L("Home Screen") + " " + df.string(from: Date())
    }
}

struct IconThumb: View {
    @AppStorage(AppThemeStore.key) private var themeID = "default"
    let data: Data?

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(Color(uiColor: .secondarySystemFill))
            if let data, let image = UIImage(data: data) {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                Image(systemName: "app").foregroundStyle(.secondary)
            }
        }
        .frame(width: 44, height: 44)
        .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
        )
    }
}

// MARK: - Editor & Interactive Square Crop

private struct IconThemeEditorSheet: View {
    @AppStorage(AppThemeStore.key) private var themeID = "default"
    let homeApps: [HomeScreenApp]
    let onApply: (String, String, Data, Bool) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var bundleID = ""
    @State private var title = ""
    @State private var hideOriginal = true
    @State private var showAppPicker = false
    @State private var pickerItem: PhotosPickerItem?
    @State private var showPhotoPicker = false
    @State private var normalized: UIImage?
    @State private var zoom: CGFloat = 1.0
    @State private var lastZoom: CGFloat = 1.0
    @State private var offset: CGSize = .zero
    @State private var lastOffset: CGSize = .zero
    @State private var viewportSize: CGSize = .zero
    @State private var isInteracting = false
    @State private var rendering = false

    private let minZoom: CGFloat = 1.0
    private let maxZoom: CGFloat = 5.0

    private var canApply: Bool {
        !bundleID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        normalized != nil && !rendering
    }

    var body: some View {
        NavigationStack {
            List {
                Section(L("Target App")) {
                    if !homeApps.isEmpty {
                        Button {
                            showAppPicker = true
                        } label: {
                            Label(L("Choose from Home Screen"), systemImage: "square.grid.2x2")
                        }
                    }
                    TextField(L("Bundle ID (e.g. com.tencent.xin)"), text: $bundleID)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .font(.subheadline.monospaced())
                    TextField(L("Display Name"), text: $title)
                }
                .themedCard()

                Section {
                    if let img = normalized {
                        HStack {
                            Spacer()
                            GeometryReader { geo in
                                let vp = geo.size
                                ZStack {
                                    Color(uiColor: .secondarySystemBackground)
                                    let base = max(vp.width / img.size.width, vp.height / img.size.height)
                                    let w = img.size.width * base * zoom
                                    let h = img.size.height * base * zoom
                                    Image(uiImage: img)
                                        .resizable()
                                        .frame(width: w, height: h)
                                        .offset(offset)
                                }
                                .frame(width: vp.width, height: vp.height)
                                .clipped()
                                .clipShape(RoundedRectangle(cornerRadius: vp.width * 0.225, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: vp.width * 0.225, style: .continuous)
                                        .strokeBorder(Color.primary.opacity(isInteracting ? 0.35 : 0.12), lineWidth: 1)
                                )
                                .contentShape(Rectangle())
                                .gesture(
                                    DragGesture(minimumDistance: 0)
                                        .onChanged { value in
                                            isInteracting = true
                                            let candidate = CGSize(
                                                width: lastOffset.width + value.translation.width,
                                                height: lastOffset.height + value.translation.height
                                            )
                                            offset = clampedOffset(candidate, zoom: zoom, viewport: vp)
                                        }
                                        .onEnded { _ in
                                            lastOffset = offset
                                            isInteracting = false
                                        }
                                )
                                .simultaneousGesture(
                                    MagnificationGesture()
                                        .onChanged { value in
                                            isInteracting = true
                                            let nextZoom = min(maxZoom, max(minZoom, lastZoom * value))
                                            zoom = nextZoom
                                            offset = clampedOffset(offset, zoom: nextZoom, viewport: vp)
                                        }
                                        .onEnded { _ in
                                            lastZoom = zoom
                                            lastOffset = offset
                                            isInteracting = false
                                        }
                                )
                                .onAppear { viewportSize = vp }
                                .onChange(of: vp) { _, newSize in
                                    viewportSize = newSize
                                    offset = clampedOffset(offset, zoom: zoom, viewport: newSize)
                                    lastOffset = offset
                                }
                            }
                            .frame(width: 180, height: 180)
                            Spacer()
                        }
                        .padding(.vertical, 8)

                        HStack {
                            Text(L("Zoom"))
                            Slider(value: Binding(
                                get: { zoom },
                                set: { next in
                                    zoom = next
                                    lastZoom = next
                                    offset = clampedOffset(offset, zoom: next, viewport: viewportSize)
                                    lastOffset = offset
                                }
                            ), in: minZoom...maxZoom)
                            Text(String(format: "%.1f×", zoom))
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                                .frame(width: 36, alignment: .trailing)
                        }

                        if zoom > 1.001 || offset != .zero {
                            Button(L("Reset Crop")) {
                                withAnimation(.easeOut(duration: 0.2)) {
                                    zoom = 1.0; lastZoom = 1.0
                                    offset = .zero; lastOffset = .zero
                                }
                            }
                        }
                    }

                    Button {
                        showPhotoPicker = true
                    } label: {
                        Label(normalized == nil ? L("Choose Icon Image") : L("Change Icon Image"),
                              systemImage: "photo.on.rectangle")
                    }
                } header: {
                    Text(L("Icon Image"))
                } footer: {
                    if normalized != nil {
                        Text(L("Drag to reposition and pinch to zoom."))
                    }
                }
                .themedCard()

                Section {
                    Toggle(L("Auto-hide original app & replace in place"), isOn: $hideOriginal)
                } footer: {
                    Text(L("Moves the original app icon into the App Library and places the custom icon in its exact Home Screen spot after a SpringBoard refresh."))
                }
                .themedCard()
            }
            .navigationTitle(L("New Custom Icon"))
            .navigationBarTitleDisplayMode(.inline)
            .themedScreenBackground(themeID)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(L("Cancel")) { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button(L("Apply")) {
                        guard let img = normalized, !rendering else { return }
                        rendering = true
                        let z = zoom, off = offset, vp = viewportSize
                        let bid = bundleID, name = title, hide = hideOriginal
                        Task {
                            let png = await Task.detached(priority: .userInitiated) {
                                Skins.cropAndRender(img, zoom: z, offset: off,
                                                    viewportSize: vp,
                                                    outputSize: CGSize(width: 256, height: 256))
                            }.value
                            rendering = false
                            if let png {
                                onApply(bid, name, png, hide)
                                dismiss()
                            }
                        }
                    }
                    .fontWeight(.semibold)
                    .disabled(!canApply)
                }
            }
            .photosPicker(isPresented: $showPhotoPicker, selection: $pickerItem, matching: .images)
            .onChange(of: pickerItem) { _, item in
                guard let item else { return }
                Task {
                    if let data = try? await item.loadTransferable(type: Data.self),
                       let image = UIImage(data: data) {
                        let prep = await Task.detached(priority: .userInitiated) {
                            Skins.normalize(image, maxDimension: 1024)
                        }.value
                        normalized = prep
                        zoom = 1.0; lastZoom = 1.0
                        offset = .zero; lastOffset = .zero
                    }
                    pickerItem = nil
                }
            }
            .sheet(isPresented: $showAppPicker) {
                HomeScreenAppPickerSheet(apps: homeApps) { selected in
                    bundleID = selected.bundleID
                    if title.isEmpty {
                        // Use the concise part after "·" if present, otherwise displayName
                        let parts = selected.displayName.components(separatedBy: " · ")
                        title = parts.last ?? selected.displayName
                    }
                }
            }
        }
    }

    private func clampedOffset(_ proposed: CGSize, zoom: CGFloat, viewport: CGSize) -> CGSize {
        guard let img = normalized,
              img.size.width > 0, img.size.height > 0,
              viewport.width > 0, viewport.height > 0 else { return .zero }
        let base = max(viewport.width / img.size.width, viewport.height / img.size.height)
        let displayedW = img.size.width * base * zoom
        let displayedH = img.size.height * base * zoom
        let maxX = max(0, (displayedW - viewport.width) / 2)
        let maxY = max(0, (displayedH - viewport.height) / 2)
        return CGSize(
            width: min(maxX, max(-maxX, proposed.width)),
            height: min(maxY, max(-maxY, proposed.height))
        )
    }
}

private struct HomeScreenAppPickerSheet: View {
    @AppStorage(AppThemeStore.key) private var themeID = "default"
    let apps: [HomeScreenApp]
    let onSelect: (HomeScreenApp) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    private var filtered: [HomeScreenApp] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return apps }
        return apps.filter {
            $0.displayName.localizedCaseInsensitiveContains(q) ||
            $0.bundleID.localizedCaseInsensitiveContains(q)
        }
    }

    var body: some View {
        NavigationStack {
            List(filtered) { app in
                Button {
                    onSelect(app)
                    dismiss()
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(app.displayName).foregroundStyle(.primary)
                        Text(app.bundleID).font(.caption.monospaced()).foregroundStyle(.secondary)
                    }
                }
            }
            .searchable(text: $query, prompt: L("Search apps or Bundle ID"))
            .navigationTitle(L("Home Screen Apps"))
            .navigationBarTitleDisplayMode(.inline)
            .themedScreenBackground(themeID)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(L("Cancel")) { dismiss() }
                }
            }
        }
    }
}
