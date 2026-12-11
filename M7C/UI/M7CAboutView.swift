// M7C10: About.
// GPL-3.0-or-later.

import SwiftUI

struct M7CAboutView: View {
    @Environment(\.appLanguage) private var language
    let onClose: () -> Void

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
                }
                Section(language.text("m7c.about.license_title")) {
                    Text(language.text("m7c.about.license"))
                        .font(.m7c(.footnote))
                        .foregroundStyle(AppTheme.textMuted)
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
