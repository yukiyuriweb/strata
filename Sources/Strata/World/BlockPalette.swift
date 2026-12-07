import Foundation

public struct BlockAppearance: Sendable {
    public let r: UInt8
    public let g: UInt8
    public let b: UInt8
    public let isVisibleSurface: Bool

    public var packedRGBA: UInt32 {
        (UInt32(r) << 24) | (UInt32(g) << 16) | (UInt32(b) << 8) | 0xFF
    }
}

public enum BlockPalette {
    private static let exactColors: [String: (UInt8, UInt8, UInt8)] = [
        "grass_block": (118, 168, 76),
        "short_grass": (106, 156, 68),
        "tall_grass": (106, 156, 68),
        "podzol": (122, 86, 52),
        "mycelium": (132, 114, 126),
        "dirt": (134, 96, 67),
        "coarse_dirt": (119, 85, 59),
        "rooted_dirt": (144, 103, 76),
        "dirt_path": (158, 134, 84),
        "farmland": (116, 78, 52),
        "mud": (60, 57, 61),
        "clay": (158, 164, 176),
        "sand": (219, 207, 163),
        "red_sand": (190, 102, 33),
        "sandstone": (216, 203, 155),
        "gravel": (131, 127, 126),
        "stone": (125, 125, 125),
        "cobblestone": (114, 114, 114),
        "mossy_cobblestone": (104, 121, 98),
        "deepslate": (76, 76, 82),
        "granite": (149, 103, 85),
        "diorite": (188, 188, 190),
        "andesite": (136, 136, 138),
        "tuff": (108, 109, 102),
        "calcite": (223, 224, 220),
        "dripstone_block": (134, 107, 92),
        "bedrock": (52, 52, 52),
        "obsidian": (26, 20, 38),
        "crying_obsidian": (46, 22, 74),
        "water": (56, 108, 188),
        "ice": (145, 183, 253),
        "packed_ice": (141, 180, 250),
        "blue_ice": (116, 167, 253),
        "snow": (244, 248, 250),
        "snow_block": (244, 248, 250),
        "powder_snow": (240, 245, 248),
        "lava": (228, 98, 28),
        "magma_block": (166, 72, 36),
        "netherrack": (110, 44, 44),
        "crimson_nylium": (138, 46, 56),
        "warped_nylium": (42, 118, 112),
        "soul_sand": (82, 62, 50),
        "soul_soil": (75, 57, 46),
        "basalt": (78, 78, 84),
        "blackstone": (46, 42, 48),
        "nether_bricks": (54, 28, 34),
        "glowstone": (226, 190, 106),
        "end_stone": (219, 222, 158),
        "end_stone_bricks": (212, 218, 150),
        "purpur_block": (169, 125, 169),
        "moss_block": (98, 126, 46),
        "terracotta": (152, 94, 67),
        "bricks": (150, 97, 83),
        "oak_planks": (162, 130, 78),
        "spruce_planks": (114, 84, 48),
        "birch_planks": (192, 175, 121),
        "jungle_planks": (160, 115, 80),
        "acacia_planks": (168, 90, 50),
        "dark_oak_planks": (66, 43, 20),
        "mangrove_planks": (117, 54, 48),
        "cherry_planks": (226, 178, 172),
        "bamboo_planks": (194, 174, 82),
        "oak_leaves": (74, 126, 48),
        "spruce_leaves": (58, 94, 58),
        "birch_leaves": (92, 134, 62),
        "jungle_leaves": (66, 132, 42),
        "acacia_leaves": (86, 128, 46),
        "dark_oak_leaves": (54, 104, 38),
        "cherry_leaves": (232, 166, 186),
        "azalea_leaves": (88, 130, 54),
        "mangrove_leaves": (76, 122, 46),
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
            return BlockAppearance(r: 0, g: 0, b: 0, isVisibleSurface: false)
        }

        if let rgb = exactColors[shortName] {
            return BlockAppearance(r: rgb.0, g: rgb.1, b: rgb.2, isVisibleSurface: true)
        }

        // Pattern fallbacks for broad Minecraft block families
        if shortName.contains("leaves") {
            return BlockAppearance(r: 72, g: 122, b: 48, isVisibleSurface: true)
        }
        if shortName.contains("log") || shortName.contains("wood") || shortName.contains("stem") {
            return BlockAppearance(r: 108, g: 82, b: 52, isVisibleSurface: true)
        }
        if shortName.contains("planks") || shortName.contains("fence") || shortName.contains("stairs") {
            return BlockAppearance(r: 158, g: 126, b: 78, isVisibleSurface: true)
        }
        if shortName.contains("ore") {
            return BlockAppearance(r: 118, g: 122, b: 126, isVisibleSurface: true)
        }
        if shortName.contains("terracotta") {
            return BlockAppearance(r: 164, g: 102, b: 74, isVisibleSurface: true)
        }
        if shortName.contains("concrete") || shortName.contains("wool") {
            return BlockAppearance(r: 186, g: 186, b: 186, isVisibleSurface: true)
        }
        if shortName.contains("stone") || shortName.contains("brick") || shortName.contains("slate") {
            return BlockAppearance(r: 120, g: 120, b: 124, isVisibleSurface: true)
        }
        if shortName.contains("copper") {
            return BlockAppearance(r: 176, g: 106, b: 78, isVisibleSurface: true)
        }
        if shortName.contains("ice") {
            return BlockAppearance(r: 145, g: 183, b: 253, isVisibleSurface: true)
        }
        if shortName.contains("snow") {
            return BlockAppearance(r: 244, g: 248, b: 250, isVisibleSurface: true)
        }

        // Deterministic fallback color for uncommon blocks
        var hash: UInt32 = 2166136261
        for byte in shortName.utf8 {
            hash ^= UInt32(byte)
            hash &*= 16777619
        }
        let r = UInt8(80 + (hash & 0x7F))
        let g = UInt8(80 + ((hash >> 8) & 0x7F))
        let b = UInt8(80 + ((hash >> 16) & 0x7F))
        return BlockAppearance(r: r, g: g, b: b, isVisibleSurface: true)
    }
}
