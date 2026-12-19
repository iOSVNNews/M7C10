import SwiftUI

// M7C10: iOSVN palette (charcoal + orange) and Open Sans (see M7C/Host/M7CStyle.m for UIKit).
enum AppTheme {
    static func rgb(_ value: UInt32) -> Color {
        Color(
            red: Double((value >> 16) & 0xff) / 255,
            green: Double((value >> 8) & 0xff) / 255,
            blue: Double(value & 0xff) / 255
        )
    }

    static let accent = rgb(0xFF6A13)
    static let pageBackground = rgb(0x111113)
    static let surface = rgb(0x1B1B1F)
    static let raised = rgb(0x26262C)
    static let border = rgb(0x34343C)
    static let textMuted = rgb(0xA8A8B3)
    static let copper = rgb(0xFFA31A)   // iOSVN amber, top of the orange gradient
    static let accentDeep = rgb(0xFF4D00)
    static let brandGradient = LinearGradient(colors: [copper, accentDeep], startPoint: .topLeading, endPoint: .bottomTrailing)
    static let consoleBackground = rgb(0x0B0B0D)
    static let pageInset: CGFloat = 16
    static let rowIconSize: CGFloat = 17
    static let rowIconFrame: CGFloat = 28
    static let fileRowIconSize: CGFloat = 17
    static let fileRowIconFrame: CGFloat = 30
    static let fileRowHeight: CGFloat = 60
    static let appIconSize: CGFloat = 32
    static let emptyIconSize: CGFloat = 30
    static let selectionIconSize: CGFloat = 18
    static let contentCardCornerRadius: CGFloat = 20
    static let contentCardInset: CGFloat = 16
    static let contentCardPadding: CGFloat = 16
}

struct AppCardBorder: View {
    var body: some View {
        RoundedRectangle(
            cornerRadius: AppTheme.contentCardCornerRadius,
            style: .continuous
        )
        // A short iOSVN-orange highlight on the card edge, not a control state.
        .strokeBorder(
            LinearGradient(
                stops: [
                    .init(color: AppTheme.border, location: 0),
                    .init(color: AppTheme.border, location: 0.78),
                    .init(color: AppTheme.accent.opacity(0.55), location: 0.9),
                    .init(color: AppTheme.border, location: 1)
                ],
                startPoint: .bottomLeading,
                endPoint: .topTrailing
            ),
            lineWidth: 1
        )
        .accessibilityHidden(true)
    }
}

struct AppRowIcon: View {
    let systemName: String
    var tint: Color = AppTheme.accent
    var symbolSize: CGFloat = AppTheme.rowIconSize
    var frameSize: CGFloat = AppTheme.rowIconFrame

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(tint.opacity(0.16))
            Image(systemName: systemName)
                .font(.system(size: symbolSize, weight: .medium))
                .foregroundStyle(tint)
        }
        .frame(width: frameSize, height: frameSize)
        .accessibilityHidden(true)
    }
}

struct AppSearchField: View {
    @Binding var text: String
    let prompt: String
    let clearLabel: String

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)

            TextField(prompt, text: $text)
                .font(.m7c(.body))
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)

            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(clearLabel)
            }
        }
        .padding(.horizontal, 11)
        .frame(minHeight: 36)
        .background(AppTheme.pageBackground, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(AppTheme.border, lineWidth: 1))
        .padding(.horizontal, AppTheme.pageInset)
        .padding(.vertical, 8)
        .background(AppTheme.pageBackground)
    }
}

struct AppLogo: View {
    var size: CGFloat = 44

    var body: some View {
        Group {
            if let icon = UIImage(named: "AppIcon60x60")
                ?? Bundle.main.path(forResource: "AppIcon60x60@2x", ofType: "png").flatMap(UIImage.init(contentsOfFile:))
                ?? UIImage(named: "AppIcon") {
                Image(uiImage: icon)
                    .resizable()
                    .scaledToFill()
            } else {
                Image(systemName: "slider.horizontal.3")
                    .font(.m7c(.title2).weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(AppTheme.accent)
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.22, style: .continuous))
        .accessibilityHidden(true)
    }
}

// M7C10: Open Sans for every text style, following Dynamic Type.
extension Font {
    static func m7c(_ style: Font.TextStyle) -> Font {
        let size: CGFloat
        var weight: Font.Weight = .regular
        switch style {
        case .largeTitle: size = 34; weight = .heavy
        case .title: size = 28; weight = .heavy
        case .title2: size = 22; weight = .bold
        case .title3: size = 20; weight = .semibold
        case .headline: size = 17; weight = .semibold
        case .subheadline: size = 15
        case .callout: size = 16
        case .footnote: size = 13
        case .caption: size = 12
        case .caption2: size = 11
        default: size = 17
        }
        return .custom("Open Sans", size: size * 0.95, relativeTo: style).weight(weight)
    }
}

// M7C10: charcoal canvas with raised list sections.
extension View {
    func m7cList() -> some View {
        scrollContentBackground(.hidden)
            .background(AppTheme.pageBackground)
    }
}
