// SPDX-License-Identifier: GPL-3.0-only
//
//  LiquidGlassPreview.swift
//  Shows a small notification + two action buttons on a sample wallpaper so
//  the user can see what the Disable / Fallback switches do before they
//  apply. Self-contained: no asset image required — falls back to a gradient.
//

import SwiftUI

struct LiquidGlassPreview: View {
    @Binding var lgDisabled: Bool
    @Binding var lgFallback: Bool

    var body: some View {
        VStack(spacing: 20) {
            HStack(spacing: 12) {
                Image(systemName: "wrench.and.screwdriver")
                    .foregroundStyle(.white)
                    .frame(width: 45, height: 45)
                    .background(.blue)
                    .clipShape(RoundedRectangle(cornerRadius: 14))
                VStack(alignment: .leading) {
                    Text(L("App Notification")).fontWeight(.medium)
                    Text(L("This is a notification!"))
                }
                .font(.system(size: 14))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .modifier(NotificationBG(lgDisabled: lgDisabled, lgFallback: lgFallback))

            HStack {
                Image(systemName: "flashlight.off.fill")
                    .resizable().scaledToFit()
                    .frame(width: 26, height: 26).padding()
                    .modifier(ActionBG(lgDisabled: lgDisabled, lgFallback: lgFallback))
                Spacer()
                Image(systemName: "camera.fill")
                    .resizable().scaledToFit()
                    .frame(width: 26, height: 26).padding()
                    .modifier(ActionBG(lgDisabled: lgDisabled, lgFallback: lgFallback))
            }
            .padding(.horizontal, 30)

            Capsule().frame(width: 145, height: 4)
        }
        .foregroundStyle(.white)
        .padding(.horizontal).padding(.top).padding(.bottom, 10)
        .background(previewBackground)
    }

    /// Prefer the "solarium" image when the asset is bundled; otherwise fall
    /// back to a warm gradient so the preview is always readable.
    @ViewBuilder
    private var previewBackground: some View {
        if UIImage(named: "solarium") != nil {
            Image("solarium").resizable().scaledToFill().brightness(-0.1)
        } else {
            LinearGradient(
                colors: [
                    Color(red: 0.95, green: 0.55, blue: 0.20),
                    Color(red: 0.60, green: 0.25, blue: 0.55),
                    Color(red: 0.15, green: 0.20, blue: 0.45),
                ],
                startPoint: .topLeading, endPoint: .bottomTrailing)
                .brightness(-0.05)
        }
    }
}

private struct ActionBG: ViewModifier {
    var lgDisabled: Bool
    var lgFallback: Bool

    func body(content: Content) -> some View {
        if lgDisabled {
            content.background(.ultraThinMaterial).clipShape(Capsule())
        } else if lgFallback {
            content.background(Color(.systemGray)).clipShape(Capsule())
        } else {
            if #available(iOS 26.0, *) {
                content.samaeGlassSurface(cornerRadius: 999, tint: .white.opacity(0.18))
            } else {
                content.background(.ultraThinMaterial).clipShape(Capsule())
            }
        }
    }
}

private struct NotificationBG: ViewModifier {
    var lgDisabled: Bool
    var lgFallback: Bool

    func body(content: Content) -> some View {
        if lgDisabled {
            content.background(.black).clipShape(RoundedRectangle(cornerRadius: 26))
        } else if lgFallback {
            content.background(Color(.systemGray)).clipShape(RoundedRectangle(cornerRadius: 26))
        } else {
            if #available(iOS 26.0, *) {
                content.samaeGlassSurface(cornerRadius: 26, tint: .white.opacity(0.18))
            } else {
                content.background(.ultraThinMaterial).clipShape(RoundedRectangle(cornerRadius: 26))
            }
        }
    }
}
