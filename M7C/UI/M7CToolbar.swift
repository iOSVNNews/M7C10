// M7C10: replaces 3105's AppUtilityToolbar (views/RepositoryMarketplaceView.swift).
// These screens open inside WQ Files, which has its own Settings and Log:
// the first button closes the screen, the second opens WQ Files' Log.
// GPL-3.0-or-later.

import SwiftUI

struct AppUtilityToolbar: ToolbarContent {
    let language: AppLanguage
    /// M7C10: closes the screen.
    let onOpenSettings: () -> Void
    let onOpenLogs: () -> Void

    var body: some ToolbarContent {
        ToolbarItem(placement: .navigationBarLeading) {
            Button(action: onOpenSettings) {
                Image(systemName: "xmark")
            }
            .accessibilityLabel(language.text("m7c.close"))
        }
        ToolbarItem(placement: .navigationBarTrailing) {
            Button(action: onOpenLogs) {
                Image(systemName: "doc.plaintext")
            }
            .accessibilityLabel(language.text("m7c.log"))
        }
    }
}
