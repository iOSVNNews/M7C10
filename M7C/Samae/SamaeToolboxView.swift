// SPDX-License-Identifier: GPL-3.0-only
//
//  SamaeToolboxView.swift
//  Unified M7C10 Toolbox hub hosting Samae customization modules + CarCanvas.
//

import SwiftUI

@MainActor
struct SamaeToolboxView: View {
    let onClose: () -> Void
    let onOpenLogs: () -> Void

    @StateObject private var app = AppModel()
    @StateObject private var sbModel = SpringBoardModel()
    @StateObject private var statusModel = StatusBarModel()
    @StateObject private var badgeModel = BadgeModel()
    @StateObject private var iconModel = IconThemeModel()

    var body: some View {
        NavigationStack {
            List {
                Section {
                    NavigationLink {
                        IconThemeTool()
                    } label: {
                        toolRow("app.badge.fill", .pink, L("Custom App Icons"),
                                L("Icon packs, WebClips & hide labels"))
                    }

                    NavigationLink {
                        CarCanvasRootView(embedded: true)
                    } label: {
                        toolRow("car.fill", .orange, L("CarCanvas (CarPlay)"),
                                L("CarPlay wallpaper replacement, lock & backups"))
                    }

                    NavigationLink {
                        LockScreenTool { app.respring() }
                    } label: {
                        toolRow("lock.fill", .indigo, L("Passcode Theme"),
                                L("Custom keypad artwork (.passthm / .zip)"))
                    }

                    NavigationLink {
                        VideoWallpaperTool()
                    } label: {
                        toolRow("film.fill", .purple, L("Video Wallpaper"),
                                L("Turn a short video into a Lock Screen wallpaper"))
                    }

                    NavigationLink {
                        StatusBarTool()
                    } label: {
                        toolRow("antenna.radiowaves.left.and.right", .blue, L("Status Bar"),
                                L("Carrier name, clock, battery & signal bars"))
                    }

                    NavigationLink {
                        BadgeTool()
                    } label: {
                        toolRow("app.badge", .red, L("App Badges"),
                                L("Edit or clear Home Screen notification badges"))
                    }
                } header: {
                    Text(L("Visual & Personalization"))
                }

                Section {
                    NavigationLink {
                        SpringBoardTool(titleKey: "SpringBoard (21 Groups)")
                    } label: {
                        toolRow("slider.horizontal.3", .teal, L("SpringBoard (21 Groups)"),
                                L("Dock, folders, Control Center, Lock Screen & more"))
                    }

                    NavigationLink {
                        LiquidGlassTool()
                    } label: {
                        toolRow("sparkles.rectangle.stack", .cyan, L("Liquid Glass"),
                                L("iOS Glass switches & X (Twitter) redesign"))
                    }

                    NavigationLink {
                        ResolutionTool()
                    } label: {
                        toolRow("rectangle.ratio.3.to.4", .mint, L("Resolution"),
                                L("Custom render canvas_width / canvas_height"))
                    }

                    NavigationLink {
                        OTATool()
                    } label: {
                        toolRow("arrow.down.circle.dotted", .green, L("OTA Blocker"),
                                L("Block over-the-air iOS software updates"))
                    }

                    NavigationLink {
                        ProfilesTool()
                    } label: {
                        toolRow("checkmark.shield.fill", .blue, L("Configuration Profiles"),
                                L("Restrictions & Lock Screen footnote"))
                    }

                    NavigationLink {
                        SystemActionsView()
                    } label: {
                        toolRow("hourglass.badge.xmark", .orange, L("System Actions"),
                                L("Screen Time Agent & watchOS pairing"))
                    }

                    NavigationLink {
                        ProcessMonitorView(embedded: true)
                    } label: {
                        toolRow("waveform.path.ecg", .indigo, L("m7c.tool.processes"),
                                L("m7c.tool.processes_meta"))
                    }
                } header: {
                    Text(L("System & Preferences"))
                }

                Section {
                    NavigationLink {
                        LaunchImagesView()
                    } label: {
                        toolRow("photo.artframe", .indigo, L("App Launch Images"),
                                L("Replace app SplashBoard launch snapshots"))
                    }

                    NavigationLink {
                        AppSoundsView()
                    } label: {
                        toolRow("speaker.wave.2.fill", .pink, L("App Sound Files"),
                                L("Replace in-app bundle audio files"))
                    }
                } header: {
                    Text(L("Per-App Customization"))
                }

                Section {
                    Button {
                        app.respring()
                    } label: {
                        Label(L("Refresh SpringBoard"), systemImage: "arrow.trianglehead.2.clockwise.rotate.90")
                    }
                }
            }
            .navigationTitle(L("m7c.tool.toolbox"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(action: onClose) {
                        Image(systemName: "xmark")
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button(action: onOpenLogs) {
                        Image(systemName: "doc.plaintext")
                    }
                }
            }
            .fullScreenCover(isPresented: $app.isRespringing) {
                NeoSpringOverlay()
            }
        }
        .environmentObject(app)
        .environmentObject(sbModel)
        .environmentObject(statusModel)
        .environmentObject(badgeModel)
        .environmentObject(iconModel)
    }

    private func toolRow(_ symbol: String, _ color: Color, _ title: String, _ subtitle: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 32, height: 32)
                .background(color, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.body.weight(.medium))
                Text(subtitle).font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
    }
}
