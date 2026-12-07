import SwiftUI

public enum StructureCategory: String, CaseIterable, Identifiable, Hashable, Sendable {
    // Overworld
    case village
    case ruinedPortal
    case pillagerOutpost
    case oceanMonument
    case ancientCity
    case stronghold
    case temple
    // Nether
    case netherFortress
    case bastionRemnant

    public var id: String { rawValue }

    public var dimension: Dimension {
        switch self {
        case .village, .ruinedPortal, .pillagerOutpost, .oceanMonument, .ancientCity, .stronghold, .temple:
            return .overworld
        case .netherFortress, .bastionRemnant:
            return .nether
        }
    }

    public var localizedName: String {
        switch self {
        case .village: return String(localized: "Village")
        case .ruinedPortal: return String(localized: "Ruined Portal")
        case .pillagerOutpost: return String(localized: "Pillager Outpost")
        case .oceanMonument: return String(localized: "Ocean Monument")
        case .ancientCity: return String(localized: "Ancient City")
        case .stronghold: return String(localized: "Stronghold")
        case .temple: return String(localized: "Desert / Jungle Temple")
        case .netherFortress: return String(localized: "Nether Fortress")
        case .bastionRemnant: return String(localized: "Bastion Remnant")
        }
    }

    public var systemImage: String {
        switch self {
        case .village: return "house.fill"
        case .ruinedPortal: return "sparkles"
        case .pillagerOutpost: return "flag.fill"
        case .oceanMonument: return "water.waves"
        case .ancientCity: return "building.columns.fill"
        case .stronghold: return "eye.fill"
        case .temple: return "pyramid.fill"
        case .netherFortress: return "flame.fill"
        case .bastionRemnant: return "shield.lefthalf.filled"
        }
    }

    public var tintColor: Color {
        switch self {
        case .village: return .green
        case .ruinedPortal: return .purple
        case .pillagerOutpost: return .orange
        case .oceanMonument: return .cyan
        case .ancientCity: return .indigo
        case .stronghold: return .mint
        case .temple: return .yellow
        case .netherFortress: return .red
        case .bastionRemnant: return .pink
        }
    }

    public static func categories(for dimension: Dimension) -> [StructureCategory] {
        allCases.filter { $0.dimension == dimension }
    }
}
