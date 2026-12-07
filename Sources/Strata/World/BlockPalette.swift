import Foundation

public enum BlockKind: UInt8, Sendable {
    case air = 0
    case solid = 1
    case water = 2
    case leaves = 3
}

public struct BlockAppearance: Sendable, Equatable {
    public let r: UInt8
    public let g: UInt8
    public let b: UInt8
    public let sideR: UInt8
    public let sideG: UInt8
    public let sideB: UInt8
    public let kind: BlockKind
    public let hasGrassCap: Bool

    public var isVisibleSurface: Bool {
        kind != .air
    }

    public var packedRGBA: UInt32 {
        (UInt32(r) << 24) | (UInt32(g) << 16) | (UInt32(b) << 8) | 0xFF
    }

    public init(
        r: UInt8,
        g: UInt8,
        b: UInt8,
        sideR: UInt8? = nil,
        sideG: UInt8? = nil,
        sideB: UInt8? = nil,
        kind: BlockKind = .solid,
        hasGrassCap: Bool = false
    ) {
        self.r = r
        self.g = g
        self.b = b
        self.sideR = sideR ?? r
        self.sideG = sideG ?? g
        self.sideB = sideB ?? b
        self.kind = kind
        self.hasGrassCap = hasGrassCap
    }
}

public enum BlockPalette {
    private static let exactAppearances: [String: BlockAppearance] = [
        "grass_block": BlockAppearance(r: 112, g: 168, b: 64, sideR: 134, sideG: 96, sideB: 67, kind: .solid, hasGrassCap: true),
        "short_grass": BlockAppearance(r: 102, g: 158, b: 58, kind: .leaves),
        "tall_grass": BlockAppearance(r: 102, g: 158, b: 58, kind: .leaves),
        "podzol": BlockAppearance(r: 122, g: 86, b: 52, sideR: 134, sideG: 96, sideB: 67, kind: .solid, hasGrassCap: true),
        "mycelium": BlockAppearance(r: 132, g: 114, b: 126, sideR: 134, sideG: 96, sideB: 67, kind: .solid, hasGrassCap: true),
        "dirt": BlockAppearance(r: 134, g: 96, b: 67),
        "coarse_dirt": BlockAppearance(r: 119, g: 85, b: 59),
        "rooted_dirt": BlockAppearance(r: 144, g: 103, b: 76),
        "dirt_path": BlockAppearance(r: 164, g: 136, b: 84, sideR: 134, sideG: 96, sideB: 67),
        "farmland": BlockAppearance(r: 108, g: 72, b: 46),
        "wheat": BlockAppearance(r: 208, g: 184, b: 78, kind: .leaves),
        "mud": BlockAppearance(r: 60, g: 57, b: 61),
        "clay": BlockAppearance(r: 158, g: 164, b: 176),
        "sand": BlockAppearance(r: 222, g: 210, b: 164),
        "red_sand": BlockAppearance(r: 190, g: 102, b: 33),
        "sandstone": BlockAppearance(r: 216, g: 203, b: 155),
        "gravel": BlockAppearance(r: 131, g: 127, b: 126),
        "stone": BlockAppearance(r: 128, g: 128, b: 130),
        "cobblestone": BlockAppearance(r: 114, g: 114, b: 116),
        "stone_bricks": BlockAppearance(r: 122, g: 122, b: 126),
        "mossy_cobblestone": BlockAppearance(r: 104, g: 121, b: 98),
        "deepslate": BlockAppearance(r: 76, g: 76, b: 82),
        "deepslate_tiles": BlockAppearance(r: 56, g: 56, b: 62),
        "deepslate_bricks": BlockAppearance(r: 68, g: 68, b: 74),
        "granite": BlockAppearance(r: 149, g: 103, b: 85),
        "diorite": BlockAppearance(r: 188, g: 188, b: 190),
        "andesite": BlockAppearance(r: 136, g: 136, b: 138),
        "tuff": BlockAppearance(r: 108, g: 109, b: 102),
        "calcite": BlockAppearance(r: 223, g: 224, b: 220),
        "dripstone_block": BlockAppearance(r: 134, g: 107, b: 92),
        "bedrock": BlockAppearance(r: 48, g: 48, b: 52),
        "obsidian": BlockAppearance(r: 26, g: 20, b: 38),
        "crying_obsidian": BlockAppearance(r: 46, g: 22, b: 74),
        "water": BlockAppearance(r: 46, g: 102, b: 194, kind: .water),
        "ice": BlockAppearance(r: 145, g: 183, b: 253),
        "packed_ice": BlockAppearance(r: 141, g: 180, b: 250),
        "blue_ice": BlockAppearance(r: 116, g: 167, b: 253),
        "snow": BlockAppearance(r: 242, g: 247, b: 252),
        "snow_block": BlockAppearance(r: 242, g: 247, b: 252),
        "powder_snow": BlockAppearance(r: 238, g: 244, b: 250),
        "lava": BlockAppearance(r: 232, g: 98, b: 28),
        "magma_block": BlockAppearance(r: 166, g: 72, b: 36),
        "netherrack": BlockAppearance(r: 110, g: 44, b: 44),
        "crimson_nylium": BlockAppearance(r: 138, g: 46, b: 56, sideR: 110, sideG: 44, sideB: 44, hasGrassCap: true),
        "warped_nylium": BlockAppearance(r: 42, g: 118, b: 112, sideR: 110, sideG: 44, sideB: 44, hasGrassCap: true),
        "soul_sand": BlockAppearance(r: 82, g: 62, b: 50),
        "soul_soil": BlockAppearance(r: 75, g: 57, b: 46),
        "basalt": BlockAppearance(r: 78, g: 78, b: 84),
        "blackstone": BlockAppearance(r: 46, g: 42, b: 48),
        "nether_bricks": BlockAppearance(r: 54, g: 28, b: 34),
        "glowstone": BlockAppearance(r: 232, g: 198, b: 110),
        "end_stone": BlockAppearance(r: 219, g: 222, b: 158),
        "end_stone_bricks": BlockAppearance(r: 212, g: 218, b: 150),
        "purpur_block": BlockAppearance(r: 169, g: 125, b: 169),
        "moss_block": BlockAppearance(r: 98, g: 132, b: 46),
        "terracotta": BlockAppearance(r: 152, g: 94, b: 67),
        "bricks": BlockAppearance(r: 154, g: 90, b: 74),
        "red_terracotta": BlockAppearance(r: 146, g: 54, b: 46),
        "red_concrete": BlockAppearance(r: 156, g: 42, b: 40),
        "white_wool": BlockAppearance(r: 236, g: 238, b: 240),
        "white_concrete": BlockAppearance(r: 232, g: 235, b: 238),
        "black_concrete": BlockAppearance(r: 36, g: 38, b: 44),
        "oak_log": BlockAppearance(r: 158, g: 128, b: 78, sideR: 108, sideG: 84, sideB: 52),
        "spruce_log": BlockAppearance(r: 116, g: 86, b: 50, sideR: 64, sideG: 44, sideB: 26),
        "birch_log": BlockAppearance(r: 192, g: 176, b: 124, sideR: 224, sideG: 220, sideB: 212),
        "dark_oak_log": BlockAppearance(r: 72, g: 50, b: 28, sideR: 56, sideG: 38, sideB: 22),
        "oak_planks": BlockAppearance(r: 166, g: 134, b: 82),
        "spruce_planks": BlockAppearance(r: 114, g: 84, b: 48),
        "birch_planks": BlockAppearance(r: 196, g: 178, b: 122),
        "jungle_planks": BlockAppearance(r: 160, g: 115, b: 80),
        "acacia_planks": BlockAppearance(r: 168, g: 90, b: 50),
        "dark_oak_planks": BlockAppearance(r: 68, g: 44, b: 22),
        "mangrove_planks": BlockAppearance(r: 117, g: 54, b: 48),
        "cherry_planks": BlockAppearance(r: 226, g: 178, b: 172),
        "bamboo_planks": BlockAppearance(r: 194, g: 174, b: 82),
        "oak_leaves": BlockAppearance(r: 66, g: 128, b: 42, kind: .leaves),
        "spruce_leaves": BlockAppearance(r: 52, g: 96, b: 54, kind: .leaves),
        "birch_leaves": BlockAppearance(r: 86, g: 138, b: 56, kind: .leaves),
        "jungle_leaves": BlockAppearance(r: 60, g: 134, b: 38, kind: .leaves),
        "acacia_leaves": BlockAppearance(r: 84, g: 128, b: 44, kind: .leaves),
        "dark_oak_leaves": BlockAppearance(r: 48, g: 104, b: 34, kind: .leaves),
        "cherry_leaves": BlockAppearance(r: 234, g: 164, b: 188, kind: .leaves),
        "azalea_leaves": BlockAppearance(r: 86, g: 132, b: 50, kind: .leaves),
        "mangrove_leaves": BlockAppearance(r: 72, g: 124, b: 44, kind: .leaves),
    ]

    private static let invisibleNames: Set<String> = [
        "air",
        "cave_air",
        "void_air",
        "light",
        "barrier",
        "structure_void",
    ]

    public static func appearance(for blockName: String) -> BlockAppearance {
        let shortName: String
        if let colon = blockName.firstIndex(of: ":") {
            shortName = String(blockName[blockName.index(after: colon)...])
        } else {
            shortName = blockName
        }

        if invisibleNames.contains(shortName) {
            return BlockAppearance(r: 0, g: 0, b: 0, kind: .air)
        }

        if let exact = exactAppearances[shortName] {
            return exact
        }

        if shortName.contains("leaves") {
            return BlockAppearance(r: 68, g: 124, b: 44, kind: .leaves)
        }
        if shortName.contains("log") || shortName.contains("wood") || shortName.contains("stem") {
            return BlockAppearance(r: 136, g: 108, b: 68, sideR: 102, sideG: 78, sideB: 48)
        }
        if shortName.contains("planks") || shortName.contains("fence") || shortName.contains("stairs") || shortName.contains("slab") {
            return BlockAppearance(r: 158, g: 126, b: 78)
        }
        if shortName.contains("ore") {
            return BlockAppearance(r: 118, g: 122, b: 126)
        }
        if shortName.contains("terracotta") {
            return BlockAppearance(r: 164, g: 102, b: 74)
        }
        if shortName.contains("concrete") || shortName.contains("wool") {
            return BlockAppearance(r: 186, g: 186, b: 186)
        }
        if shortName.contains("stone") || shortName.contains("brick") || shortName.contains("slate") {
            return BlockAppearance(r: 120, g: 120, b: 124)
        }
        if shortName.contains("copper") {
            return BlockAppearance(r: 176, g: 106, b: 78)
        }
        if shortName.contains("ice") {
            return BlockAppearance(r: 145, g: 183, b: 253)
        }
        if shortName.contains("snow") {
            return BlockAppearance(r: 242, g: 247, b: 252)
        }

        var hash: UInt32 = 2166136261
        for byte in shortName.utf8 {
            hash ^= UInt32(byte)
            hash &*= 16777619
        }
        let r = UInt8(80 + (hash & 0x7F))
        let g = UInt8(80 + ((hash >> 8) & 0x7F))
        let b = UInt8(80 + ((hash >> 16) & 0x7F))
        return BlockAppearance(r: r, g: g, b: b)
    }

    /// Maps Minecraft 1.21+ / 26.x global block state IDs (used in PumpkinMC `.pump` / `PCHK` v1) to appearances.
    public static func appearance(forStateID id: UInt16) -> BlockAppearance {
        switch id {
        case 0, 26809, 26810: // air, cave_air, void_air
            return BlockAppearance(r: 0, g: 0, b: 0, kind: .air)
        case 1: // stone
            return BlockAppearance(r: 128, g: 128, b: 130)
        case 2, 3: // granite
            return BlockAppearance(r: 149, g: 103, b: 85)
        case 4, 5: // diorite
            return BlockAppearance(r: 188, g: 188, b: 190)
        case 6, 7: // andesite
            return BlockAppearance(r: 136, g: 136, b: 138)
        case 8: // snowy grass_block
            return BlockAppearance(r: 242, g: 247, b: 252, sideR: 134, sideG: 96, sideB: 67, hasGrassCap: true)
        case 9: // grass_block
            return BlockAppearance(r: 112, g: 168, b: 64, sideR: 134, sideG: 96, sideB: 67, hasGrassCap: true)
        case 10: // dirt
            return BlockAppearance(r: 134, g: 96, b: 67)
        case 11: // coarse_dirt
            return BlockAppearance(r: 119, g: 85, b: 59)
        case 12, 13: // podzol
            return BlockAppearance(r: 122, g: 86, b: 52, sideR: 134, sideG: 96, sideB: 67, hasGrassCap: true)
        case 14: // cobblestone
            return BlockAppearance(r: 114, g: 114, b: 116)
        case 15...24: // wood planks
            return BlockAppearance(r: 166, g: 134, b: 82)
        case 88: // bedrock
            return BlockAppearance(r: 48, g: 48, b: 52)
        case 89...104: // water
            return BlockAppearance(r: 46, g: 102, b: 194, kind: .water)
        case 105...120: // lava
            return BlockAppearance(r: 232, g: 98, b: 28)
        case 121...124: // sand
            return BlockAppearance(r: 222, g: 210, b: 164)
        case 125...126: // red_sand
            return BlockAppearance(r: 190, g: 102, b: 33)
        case 127: // gravel
            return BlockAppearance(r: 131, g: 127, b: 126)
        case 128...155: // ores & coal/iron/gold/copper/stone variants
            return BlockAppearance(r: 122, g: 124, b: 128)
        case 156...235: // logs & wood
            return BlockAppearance(r: 146, g: 116, b: 74, sideR: 102, sideG: 78, sideB: 48)
        case 236...490: // stripped logs, wood, glass, sandstone
            return BlockAppearance(r: 176, g: 156, b: 112)
        case 491...760: // leaves (oak, spruce, birch, jungle, acacia, dark_oak, mangrove, cherry)
            return BlockAppearance(r: 64, g: 128, b: 44, kind: .leaves)
        case 761...920: // sandstone, lapis, wool, beds
            return BlockAppearance(r: 214, g: 200, b: 152)
        case 2350...2460: // short_grass, fern, flowers, seagrass
            return BlockAppearance(r: 96, g: 154, b: 56, kind: .leaves)
        case 6800...6950: // clay / terracotta / mud
            return BlockAppearance(r: 158, g: 162, b: 170)
        case 8500...8750: // snow / ice / packed_ice
            return BlockAppearance(r: 238, g: 244, b: 250)
        case 18400...18500: // kelp / seagrass underwater plants
            return BlockAppearance(r: 46, g: 102, b: 194, kind: .water)
        case 27600...28100: // tuff / calcite / dripstone / copper
            return BlockAppearance(r: 114, g: 112, b: 106)
        case 29200...29350: // moss / azalea / rooted_dirt
            return BlockAppearance(r: 96, g: 130, b: 48)
        case 31100...31250: // deepslate ores / cobbled deepslate
            return BlockAppearance(r: 82, g: 82, b: 88)
        case 33750...33850: // deepslate
            return BlockAppearance(r: 76, g: 76, b: 82)
        default:
            // Deterministic muted block color for remaining decorative/redstone/building states
            let h = UInt32(id) &* 2654435761
            let r = UInt8(96 + ((h >> 16) & 0x5F))
            let g = UInt8(92 + ((h >> 8) & 0x5F))
            let b = UInt8(88 + (h & 0x5F))
            return BlockAppearance(r: r, g: g, b: b)
        }
    }
}
