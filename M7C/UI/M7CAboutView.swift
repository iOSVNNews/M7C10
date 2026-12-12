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
        M7CCredit(name: "idevice — jkcoxson", detailKey: "m7c.credit.idevice_pairing", url: "https://github.com/jkcoxson/idevice"),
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

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack(spacing: 14) {
                        AppLogo(size: 56)
                        VStack(alignment: .leading, spacing: 4) {
                            Text("M7C10")
                                .font(.m7c(.title2).weight(.bold))
                            Text(version)
                                .font(.m7c(.footnote))
                                .foregroundStyle(AppTheme.textMuted)
                        }
                    }
                    .padding(.vertical, 6)
                    Text(language.text("m7c.about.summary"))
                        .font(.m7c(.subheadline))
                        .foregroundStyle(AppTheme.textMuted)
                    Button {
                        if let url = URL(string: "https://github.com/iOSVNNews/M7C10") { openURL(url) }
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(language.text("m7c.about.copyright"))
                                .font(.m7c(.footnote).weight(.semibold))
                                .foregroundStyle(.primary)
                            Text("https://github.com/iOSVNNews/M7C10")
                                .font(.caption.monospaced())
                                .foregroundStyle(AppTheme.accent)
                        }
                    }
                }
                Section(language.text("m7c.about.ios_title")) {
                    Text(language.text("m7c.about.ios_support"))
                        .font(.m7c(.footnote))
                        .foregroundStyle(AppTheme.textMuted)
                }
                Section(language.text("m7c.about.access_title")) {
                    Text(language.text("m7c.about.access_limits"))
                        .font(.m7c(.footnote))
                        .foregroundStyle(AppTheme.textMuted)
                }
                Section(language.text("m7c.about.cert_title")) {
                    Text(language.text("m7c.about.cert_guide"))
                        .font(.m7c(.footnote))
                        .foregroundStyle(AppTheme.textMuted)
                }
                Section(language.text("m7c.about.license_title")) {
                    Text(language.text("m7c.about.license"))
                        .font(.m7c(.footnote))
                        .foregroundStyle(AppTheme.textMuted)
                }
                Section(language.text("m7c.about.credits")) {
                    ForEach(credits) { credit in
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
                    }
                }
            }
            .listStyle(.insetGrouped)
            .m7cList()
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
