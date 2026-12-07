import SwiftUI

public struct SidebarView: View {
    @Bindable var store: StrataStore

    public init(store: StrataStore) {
        self.store = store
    }

    public var body: some View {
        VStack(spacing: 0) {
            DimensionGlassBar(selection: $store.selectedDimension)
                .padding(.horizontal, 12)
                .padding(.top, 8)
                .padding(.bottom, 6)

            List(selection: $store.selectedPlayerID) {
                Section(String(localized: "Online Players")) {
                    if store.onlinePlayers.isEmpty {
                        Label {
                            Text(String(localized: "No online players"))
                                .foregroundStyle(.secondary)
                        } icon: {
                            Image(systemName: "person.slash")
                                .foregroundStyle(.tertiary)
                        }
                        .font(.callout)
                    } else {
                        ForEach(store.onlinePlayers) { player in
                            PlayerSidebarRow(
                                player: player,
                                isFollowing: store.isFollowing && store.selectedPlayerID == player.id
                            )
                            .tag(player.id)
                        }
                    }
                }

                let categories = StructureCategory.categories(for: store.selectedDimension)
                if !categories.isEmpty {
                    Section(String(localized: "Structures")) {
                        ForEach(categories) { category in
                            StructureFilterRow(
                                category: category,
                                isEnabled: store.enabledStructures.contains(category)
                            ) {
                                store.toggleStructure(category)
                            }
                        }
                    }
                }
            }
            .listStyle(.sidebar)
        }
        .navigationSplitViewColumnWidth(min: 220, ideal: 250, max: 320)
    }
}

/// macOS 26 Liquid Glass dimension selector modeled after native Tahoe sidebar bars.
private struct DimensionGlassBar: View {
    @Binding var selection: Dimension
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GlassEffectContainer(spacing: 6) {
            HStack(spacing: 6) {
                ForEach(Dimension.allCases, id: \.self) { dim in
                    let selected = selection == dim
                    Button {
                        selection = dim
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: symbol(for: dim))
                                .font(.system(size: 13, weight: .semibold))
                            if selected {
                                Text(label(for: dim))
                                    .font(.callout.weight(.semibold))
                                    .lineLimit(1)
                                    .transition(.opacity)
                            }
                        }
                        .foregroundStyle(selected ? .primary : .secondary)
                        .frame(minWidth: 38, maxWidth: selected ? .infinity : 38, minHeight: 30)
                        .contentShape(.rect(cornerRadius: 10))
                        .glassEffect(
                            .regular.tint(selected ? tint(for: dim).opacity(0.35) : nil).interactive(),
                            in: .rect(cornerRadius: 10)
                        )
                    }
                    .buttonStyle(.plain)
                    .help(label(for: dim))
                    .accessibilityLabel(label(for: dim))
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
        }
        .animation(reduceMotion ? nil : .smooth(duration: 0.22), value: selection)
    }

    private func symbol(for dim: Dimension) -> String {
        switch dim {
        case .overworld: return "globe.americas.fill"
        case .nether: return "flame.fill"
        case .end: return "sparkles"
        }
    }

    private func label(for dim: Dimension) -> String {
        switch dim {
        case .overworld: return String(localized: "Overworld")
        case .nether: return String(localized: "Nether")
        case .end: return String(localized: "End")
        }
    }

    private func tint(for dim: Dimension) -> Color {
        switch dim {
        case .overworld: return .green
        case .nether: return .red
        case .end: return .purple
        }
    }
}

private struct PlayerSidebarRow: View {
    let player: PlayerState
    let isFollowing: Bool

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "person.fill")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 24, height: 24)
                .background(dimensionColor(player.dimension).gradient, in: RoundedRectangle(cornerRadius: 7, style: .continuous))

            VStack(alignment: .leading, spacing: 1) {
                Text(player.name)
                    .font(.body)
                    .lineLimit(1)
                Text(dimensionName(player.dimension))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            if isFollowing {
                Image(systemName: "location.fill")
                    .font(.caption)
                    .foregroundStyle(Color.accentColor)
            }
        }
        .padding(.vertical, 2)
    }

    private func dimensionColor(_ dim: Dimension) -> Color {
        switch dim {
        case .overworld: return .green
        case .nether: return .red
        case .end: return .purple
        }
    }

    private func dimensionName(_ dim: Dimension) -> String {
        switch dim {
        case .overworld: return String(localized: "Overworld")
        case .nether: return String(localized: "Nether")
        case .end: return String(localized: "End")
        }
    }
}

private struct StructureFilterRow: View {
    let category: StructureCategory
    let isEnabled: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: category.systemImage)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(isEnabled ? category.tintColor : .secondary.opacity(0.5))
                    .frame(width: 18)

                Text(category.localizedName)
                    .font(.callout)
                    .foregroundStyle(isEnabled ? .primary : .secondary)
                    .lineLimit(1)

                Spacer(minLength: 4)

                Image(systemName: isEnabled ? "checkmark" : "eye.slash")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(isEnabled ? Color.accentColor : Color.secondary.opacity(0.45))
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}
