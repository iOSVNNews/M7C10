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
        scheme == .dark ? Color(red: 0.54, green: 0.85, blue: 0.76)
                        : Color(red: 0.06, green: 0.34, blue: 0.31)
    }

    private var paper: Color {
        scheme == .dark ? Color(red: 0.06, green: 0.09, blue: 0.10)
                        : Color(red: 0.96, green: 0.95, blue: 0.92)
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

// A small edition stamp: seven terrace contours, ten registration marks.
// All artwork and colors are confined to the non-interactive About header.
private struct M7CEditionCard: View {
    let version: String

    private var title: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(verbatim: "M7C10")
                .font(.system(.title, design: .serif).weight(.bold))
                .foregroundStyle(.white)
            Text(verbatim: version)
                .font(.system(.footnote, design: .monospaced))
                .foregroundStyle(Color(red: 0.81, green: 0.91, blue: 0.87))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var mark: some View {
        Canvas { context, size in
            let w = size.width
            let h = size.height
            var terraces = Path()
            for index in 0..<7 {
                let offset = CGFloat(index) * h * 0.085
                terraces.move(to: CGPoint(x: 1, y: offset + h * 0.27))
                terraces.addCurve(
                    to: CGPoint(x: w - 1, y: offset + h * 0.04),
                    control1: CGPoint(x: w * 0.52, y: offset + h * 0.27),
                    control2: CGPoint(x: w * 0.38, y: offset + h * 0.04)
                )
            }
            context.stroke(terraces, with: .color(Color(red: 0.54, green: 0.85, blue: 0.76)), lineWidth: 1.5)
            var ticks = Path()
            for index in 0..<10 {
                let x = 1 + CGFloat(index) * (w - 2) / 9
                ticks.move(to: CGPoint(x: x, y: h * 0.9))
                ticks.addLine(to: CGPoint(x: x, y: h - 1))
            }
            context.stroke(ticks, with: .color(Color(red: 1.0, green: 0.73, blue: 0.48)), lineWidth: 2)
        }
        .frame(width: 72, height: 56)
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
        .background(Color(red: 0.055, green: 0.18, blue: 0.19))
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}
