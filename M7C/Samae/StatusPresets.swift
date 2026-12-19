// SPDX-License-Identifier: GPL-3.0-only
// Presets edit the same draft as the individual switches. Apply remains explicit.
import SwiftUI

struct StatusPresets: View {
    @EnvironmentObject private var model: StatusBarModel
    @State private var naming = false
    @State private var name = ""
    @State private var failure: String?

    private var active: [(String, WritableKeyPath<StatusBarConfig, Bool>)] {
        StatusBarConfig.items.filter { model.config[keyPath: $0.1] }
    }

    var body: some View {
        Section {
            Menu {
                ForEach(model.presets) { preset in
                    Button(preset.name) {
                        model.config = preset.config
                    }
                }
                Button(L("Save current preset")) {
                    name = ""
                    naming = true
                }
                if !model.presets.isEmpty {
                    Menu(L("Delete")) {
                        ForEach(model.presets) { preset in
                            Button(preset.name, role: .destructive) {
                                save(model.presets.filter { $0.id != preset.id })
                            }
                        }
                    }
                }
            } label: {
                Label(L("Status bar presets"), systemImage: "square.stack")
            }
            .disabled(model.presetError != nil)
            if let error = model.presetError ?? failure {
                Text(error).foregroundStyle(.red)
            }
            if !active.isEmpty {
                Menu {
                    ForEach(active, id: \.0) { key, flag in
                        Button(L(key)) {
                            model.config[keyPath: flag] = false
                        }
                    }
                } label: {
                    Label(L("Reset one item"), systemImage: "arrow.uturn.backward")
                }
            }
        } footer: {
            Text(L("Select a preset or reset an item, then tap Apply."))
        }
        .themedCard()
        .disabled(model.busy)
        .alert(L("Save current preset"), isPresented: $naming) {
            TextField(L("Preset name"), text: $name)
            Button(L("Save")) {
                let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
                save(model.presets + [StatusPreset(name: title, config: model.config)])
            }
            .disabled(invalidName)
            Button(L("Cancel"), role: .cancel) {}
        } message: {
            Text(L("Use a unique name of up to 48 characters."))
        }
    }

    private var invalidName: Bool {
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return title.isEmpty || title.count > 48 || model.presets.contains { $0.id == title.lowercased() }
    }

    private func save(_ presets: [StatusPreset]) {
        do {
            try model.replacePresets(presets)
            failure = nil
        } catch {
            failure = error.localizedDescription
        }
    }
}
