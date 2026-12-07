import AppKit
import SwiftUI

public struct WorldSettingsSheet: View {
    @Bindable var store: StrataStore
    @Environment(\.dismiss) private var dismiss

    public init(store: StrataStore) {
        self.store = store
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(String(localized: "World & Live State Settings"))
                .font(.headline)

            Form {
                Section(String(localized: "Live State JSON")) {
                    TextField(String(localized: "JSON Path"), text: $store.liveStatePath)
                        .textFieldStyle(.roundedBorder)
                }

                Section(String(localized: "Manual Fallback")) {
                    Toggle(String(localized: "Override world path and seed manually"), isOn: $store.useManualOverride)

                    HStack {
                        TextField(String(localized: "World Folder Path"), text: $store.manualWorldPath)
                            .textFieldStyle(.roundedBorder)
                            .disabled(!store.useManualOverride)
                        Button(String(localized: "Choose…")) {
                            chooseWorldFolder()
                        }
                        .disabled(!store.useManualOverride)
                    }

                    TextField(String(localized: "Seed (Int64)"), text: $store.manualSeedText)
                        .textFieldStyle(.roundedBorder)
                        .disabled(!store.useManualOverride)
                }
            }
            .formStyle(.grouped)

            HStack {
                Spacer()
                Button(String(localized: "Done")) {
                    store.refreshWorldMetadataIfNeeded()
                    Task { await store.refreshRegionsNow() }
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 480)
    }

    private func chooseWorldFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url {
            store.manualWorldPath = url.path
            store.useManualOverride = true
        }
    }
}
