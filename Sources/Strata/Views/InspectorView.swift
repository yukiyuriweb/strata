import SwiftUI

public struct InspectorView: View {
    @Bindable var store: StrataStore

    public init(store: StrataStore) {
        self.store = store
    }

    public var body: some View {
        List {
            Section(String(localized: "Nearest Structures")) {
                if store.effectiveSeed == nil {
                    Text(String(localized: "Set a world seed to locate nearest structures."))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                } else if store.nearestStructures.isEmpty {
                    Text(String(localized: "No structures enabled for this dimension."))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(store.nearestStructures) { structure in
                        NearestStructureRow(
                            structure: structure,
                            isHighlighted: store.highlightedStructureID == structure.id,
                            onSelect: { store.highlightStructure(structure) },
                            onFocus: { store.focusStructure(structure) }
                        )
                    }
                }
            }

            Section(String(localized: "Target Player")) {
                if let player = store.selectedPlayer {
                    LabeledContent(String(localized: "Name"), value: player.name)
                    LabeledContent(String(localized: "Position")) {
                        Text(String(format: "%.1f, %.1f, %.1f", player.x, player.y, player.z))
                            .monospacedDigit()
                    }
                    LabeledContent(String(localized: "Facing")) {
                        Text("\(compassHeading(for: player.yaw)) (\(Int(player.yaw.rounded()))°)")
                            .monospacedDigit()
                    }
                } else {
                    Text(String(localized: "Select a player in the sidebar to follow."))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }

            Section(String(localized: "World")) {
                LabeledContent(String(localized: "Name")) {
                    Text(store.worldMetadata?.worldName ?? "—")
                }
                LabeledContent(String(localized: "Seed")) {
                    if let seed = store.effectiveSeed {
                        Text("\(seed)")
                            .monospacedDigit()
                            .textSelection(.enabled)
                    } else {
                        Text("—")
                            .foregroundStyle(.secondary)
                    }
                }
                LabeledContent(String(localized: "Regions")) {
                    Text("\(store.regions.count)")
                        .monospacedDigit()
                }
                LabeledContent(String(localized: "Chunks")) {
                    Text("\(store.loadedChunkCount)")
                        .monospacedDigit()
                }
            }
        }
        .inspectorColumnWidth(min: 250, ideal: 290, max: 360)
    }

    private func compassHeading(for yaw: Double) -> String {
        let normalized = ((yaw.truncatingRemainder(dividingBy: 360)) + 360).truncatingRemainder(dividingBy: 360)
        switch normalized {
        case 337.5..<360, 0..<22.5: return String(localized: "S")
        case 22.5..<67.5: return String(localized: "SW")
        case 67.5..<112.5: return String(localized: "W")
        case 112.5..<157.5: return String(localized: "NW")
        case 157.5..<202.5: return String(localized: "N")
        case 202.5..<247.5: return String(localized: "NE")
        case 247.5..<292.5: return String(localized: "E")
        default: return String(localized: "SE")
        }
    }
}

private struct NearestStructureRow: View {
    let structure: LocatedStructure
    let isHighlighted: Bool
    let onSelect: () -> Void
    let onFocus: () -> Void

    var body: some View {
        Button(action: onSelect) {
            HStack(spacing: 10) {
                Image(systemName: structure.category.systemImage)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 24, height: 24)
                    .background(
                        structure.category.tintColor.gradient,
                        in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                    )

                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(structure.category.localizedName)
                            .font(.callout.weight(isHighlighted ? .semibold : .regular))
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        Text("\(structure.compassDirection.localizedLabel) \(Int(structure.distance.rounded()))m")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(isHighlighted ? structure.category.tintColor : .secondary)
                            .monospacedDigit()
                    }
                    Text("X: \(structure.x), Z: \(structure.z)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }
            .padding(.vertical, 3)
            .padding(.horizontal, 4)
            .background(
                isHighlighted ? structure.category.tintColor.opacity(0.14) : Color.clear,
                in: RoundedRectangle(cornerRadius: 7, style: .continuous)
            )
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .simultaneousGesture(
            TapGesture(count: 2).onEnded {
                onFocus()
            }
        )
        .contextMenu {
            Button(String(localized: "Highlight on Map")) { onSelect() }
            Button(String(localized: "Center Map on Structure")) { onFocus() }
        }
    }
}
