// M7C10: About.
// GPL-3.0-or-later.

import SwiftUI

private struct M7CCredit: Identifiable {
    let name: String
    let detailKey: String
    let url: String
    var id: String { name }
}

struct M7CAboutView: View {
    @Environment(\.appLanguage) private var language
    @Environment(\.openURL) private var openURL
    let onClose: () -> Void

    private let credits: [M7CCredit] = [
        M7CCredit(name: "WQ Files — kolbicz", detailKey: "m7c.credit.wqfiles", url: "https://github.com/kolbicz/WQFiles"),
        M7CCredit(name: "3105 — YangJiii", detailKey: "m7c.credit.3105", url: "https://github.com/YangJiiii/3105"),
        M7CCredit(name: "EnsWilde — nguyenls3005-cell", detailKey: "m7c.credit.passthm", url: "https://github.com/nguyenls3005-cell/EnsWilde"),
        M7CCredit(name: "FilzaSlop — 0xjohnnydev", detailKey: "m7c.credit.filza_paths", url: "https://github.com/0xjohnnydev/FilzaSlop"),
        M7CCredit(name: "FilzaJailedDS — 34306", detailKey: "m7c.credit.filza_jailbreak", url: "https://github.com/34306/FilzaJailedDS"),
        M7CCredit(name: "worse_query — Taj C (forcequit)", detailKey: "m7c.credit.worse_query", url: "https://github.com/forcequitOS/worse_query"),
        M7CCredit(name: "hotd0g — Simon Münch (lostfnm)", detailKey: "m7c.credit.hotd0g", url: "https://github.com/lostfnm/hotd0g"),
        M7CCredit(name: "blobswap — roooot", detailKey: "m7c.credit.blobswap_roooot", url: "https://github.com/rooootdev/blobswap"),
        M7CCredit(name: "blobswap UI & Guide — YangJiii", detailKey: "m7c.credit.blobswap_yangjiii", url: "https://github.com/YangJiiii/blobswap"),
        M7CCredit(name: "KAMUI — murk-sus", detailKey: "m7c.credit.kamui", url: "https://github.com/murk-sus"),
        M7CCredit(name: "Pocket Poster / Nugget — leminlimez", detailKey: "m7c.credit.tendies", url: "https://github.com/leminlimez/Pocket-Poster"),
    ]

    private var version: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return "\(short) (\(build))"
    }

    @Environment(\.colorScheme) private var scheme

    private var ink: Color {
        scheme == .dark ? AppTheme.accent : AppTheme.accentDeep
    }

    private var paper: Color {
        scheme == .dark ? AppTheme.pageBackground : Color(red: 0.97, green: 0.975, blue: 0.98)
    }

    private func note(_ titleKey: String, _ bodyKey: String) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(language.text(titleKey))
                .font(.m7c(.subheadline).weight(.semibold))
                .foregroundStyle(ink)
                .accessibilityAddTraits(.isHeader)
            Text(language.text(bodyKey))
                .font(.m7c(.footnote))
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    M7CEditionCard(version: version)

                    VStack(alignment: .leading, spacing: 14) {
                        Text(language.text("m7c.about.summary"))
                            .font(.m7c(.subheadline))
                            .lineSpacing(3)
                            .fixedSize(horizontal: false, vertical: true)
                        Divider()
                        Button {
                            if let url = URL(string: "https://github.com/iOSVNNews/M7C10") { openURL(url) }
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(language.text("m7c.about.copyright"))
                                    .font(.m7c(.footnote).weight(.semibold))
                                    .foregroundStyle(.primary)
                                Text("https://github.com/iOSVNNews/M7C10")
                                    .font(.caption.monospaced())
                                    .fixedSize(horizontal: false, vertical: true)
                                    .foregroundStyle(ink)
                            }
                        }
                        .buttonStyle(.plain)
                        .multilineTextAlignment(.leading)
                    }
                    .m7cEditionPaper()

                    VStack(alignment: .leading, spacing: 16) {
                        note("m7c.about.ios_title", "m7c.about.ios_support")
                        Divider()
                        note("m7c.about.access_title", "m7c.about.access_limits")
                        Divider()
                        note("m7c.about.cert_title", "m7c.about.cert_guide")
                    }
                    .m7cEditionPaper()

                    note("m7c.about.license_title", "m7c.about.license")
                        .m7cEditionPaper()

                    VStack(alignment: .leading, spacing: 14) {
                        Text(language.text("m7c.about.credits"))
                            .font(.m7c(.title2).weight(.bold))
                            .accessibilityAddTraits(.isHeader)
                        ForEach(credits) { credit in
                            Divider()
                            Button {
                                if let url = URL(string: credit.url) { openURL(url) }
                            } label: {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(credit.name)
                                        .font(.m7c(.subheadline).weight(.semibold))
                                        .foregroundStyle(.primary)
                                    Text(language.text(credit.detailKey))
                                        .font(.m7c(.footnote))
                                        .foregroundStyle(AppTheme.textMuted)
                                }
                            }
                            .buttonStyle(.plain)
                            .multilineTextAlignment(.leading)
                        }
                    }
                    .m7cEditionPaper()
                }
                .frame(maxWidth: 640, alignment: .leading)
                .padding(.horizontal, 18)
                .padding(.vertical, 16)
                .frame(maxWidth: .infinity)
            }
            .background(paper.ignoresSafeArea())
            .navigationTitle(language.text("m7c.about.title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button(action: onClose) {
                        Image(systemName: "xmark")
                    }
                    .accessibilityLabel(language.text("m7c.close"))
                }
            }
        }
    }
}

private extension View {
    func m7cEditionPaper() -> some View {
        padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(uiColor: .secondarySystemGroupedBackground),
                        in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }
}

// The About header: app name and build on charcoal, with the iOSVN bolt.
private struct M7CEditionCard: View {
    let version: String

    private var title: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 0) {
                Text(verbatim: "M7C")
                    .foregroundStyle(.white)
                Text(verbatim: "10")
                    .foregroundStyle(AppTheme.brandGradient)
            }
            .font(.custom("OpenSans-ExtraBold", size: 30, relativeTo: .title))
            Text(verbatim: "iOSVN · " + version)
                .font(.system(.footnote, design: .monospaced))
                .foregroundStyle(Color.white.opacity(0.62))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var mark: some View {
        Canvas { context, size in
            let w = size.width
            let h = size.height
            var bolt = Path()
            bolt.move(to: CGPoint(x: w * 0.62, y: 0))
            bolt.addLine(to: CGPoint(x: w * 0.14, y: h * 0.58))
            bolt.addLine(to: CGPoint(x: w * 0.47, y: h * 0.58))
            bolt.addLine(to: CGPoint(x: w * 0.36, y: h))
            bolt.addLine(to: CGPoint(x: w * 0.86, y: h * 0.40))
            bolt.addLine(to: CGPoint(x: w * 0.53, y: h * 0.40))
            bolt.closeSubpath()
            context.fill(bolt, with: .linearGradient(
                Gradient(colors: [AppTheme.copper, AppTheme.accentDeep]),
                startPoint: .zero, endPoint: CGPoint(x: w, y: h)))
        }
        .frame(width: 44, height: 56)
        .accessibilityHidden(true)
    }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                AppLogo(size: 52).accessibilityHidden(true)
                title.fixedSize()
                Spacer(minLength: 4)
                mark
            }
            // Keep the name and build readable at accessibility text sizes.
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    AppLogo(size: 52).accessibilityHidden(true)
                    Spacer(minLength: 4)
                    mark
                }
                title
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            ZStack {
                Color(red: 0.086, green: 0.086, blue: 0.098)
                RadialGradient(colors: [AppTheme.accent.opacity(0.35), .clear],
                               center: .topTrailing, startRadius: 0, endRadius: 220)
            }
        )
        .overlay(alignment: .bottom) {
            AppTheme.brandGradient.frame(height: 3)
        }
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}
