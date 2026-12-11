// M7C10: About, with the projects M7C10 is made of.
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
        M7CCredit(name: "WQ Files — kolbicz", detailKey: "m7c.credit.wqfiles",
                  url: "https://github.com/kolbicz/WQFiles"),
        M7CCredit(name: "3105 — YangJiii", detailKey: "m7c.credit.3105",
                  url: "https://github.com/YangJiiii/3105"),
        M7CCredit(name: "worse_query — Taj C (forcequit)", detailKey: "m7c.credit.worse_query",
                  url: "https://github.com/forcequitOS/worse_query"),
        M7CCredit(name: "KAMUI — murk-sus", detailKey: "m7c.credit.kamui",
                  url: "https://github.com/murk-sus"),
        M7CCredit(name: "Pocket Poster / Nugget — leminlimez", detailKey: "m7c.credit.tendies",
                  url: "https://github.com/leminlimez/Pocket-Poster"),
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
                    VStack(alignment: .leading, spacing: 6) {
                        Text("M7C10")
                            .font(.title.weight(.bold))
                        Text(language.text("m7c.about.summary"))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        Text(version)
                            .font(.caption.monospaced())
                            .foregroundStyle(.tertiary)
                    }
                    .padding(.vertical, 6)
                }
                Section(language.text("m7c.about.credits")) {
                    ForEach(credits) { credit in
                        Button {
                            if let url = URL(string: credit.url) { openURL(url) }
                        } label: {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(credit.name)
                                    .font(.body.weight(.semibold))
                                    .foregroundStyle(.primary)
                                Text(language.text(credit.detailKey))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                Section {
                    Text(language.text("m7c.about.license"))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .listStyle(.insetGrouped)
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
