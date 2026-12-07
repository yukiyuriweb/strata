import Foundation

public struct WorldMetadata: Equatable, Sendable {
    public let worldPath: String
    public let worldName: String
    public let seed: Int64?
    public let spawnX: Int32
    public let spawnY: Int32
    public let spawnZ: Int32

    public init(
        worldPath: String,
        worldName: String,
        seed: Int64?,
        spawnX: Int32 = 0,
        spawnY: Int32 = 64,
        spawnZ: Int32 = 0
    ) {
        self.worldPath = worldPath
        self.worldName = worldName
        self.seed = seed
        self.spawnX = spawnX
        self.spawnY = spawnY
        self.spawnZ = spawnZ
    }

    /// Resolves the region directory for a given dimension, supporting both
    /// Minecraft 26.1+ (`dimensions/minecraft/.../region`) and classic Anvil (`region`, `DIM-1/region`, `DIM1/region`).
    public static func regionDirectory(worldURL: URL, dimension: Dimension) -> URL {
        let fm = FileManager.default
        let modernSubpath: String
        let legacySubpath: String
        switch dimension {
        case .overworld:
            modernSubpath = "dimensions/minecraft/overworld/region"
            legacySubpath = "region"
        case .nether:
            modernSubpath = "dimensions/minecraft/the_nether/region"
            legacySubpath = "DIM-1/region"
        case .end:
            modernSubpath = "dimensions/minecraft/the_end/region"
            legacySubpath = "DIM1/region"
        }

        let modernURL = worldURL.appendingPathComponent(modernSubpath, isDirectory: true)
        if fm.fileExists(atPath: modernURL.path) {
            return modernURL
        }
        let legacyURL = worldURL.appendingPathComponent(legacySubpath, isDirectory: true)
        if fm.fileExists(atPath: legacyURL.path) {
            return legacyURL
        }
        return modernURL
    }

    public static func load(from worldURL: URL) -> WorldMetadata {
        let fm = FileManager.default
        var seed: Int64?
        var worldName = worldURL.lastPathComponent
        var spawnX: Int32 = 0
        var spawnY: Int32 = 64
        var spawnZ: Int32 = 0

        // 1. Minecraft 26.1+ / PumpkinMC stores seed in data/minecraft/world_gen_settings.dat
        let genSettingsURL = worldURL.appendingPathComponent("data/minecraft/world_gen_settings.dat")
        if fm.fileExists(atPath: genSettingsURL.path),
           let raw = try? Data(contentsOf: genSettingsURL),
           let root = try? NBTParser.parse(raw)
        {
            seed = root["data"]?["seed"]?.int64Value ?? root["seed"]?.int64Value
        }

        // 2. Classic level.dat metadata
        let levelDatURL = worldURL.appendingPathComponent("level.dat")
        if fm.fileExists(atPath: levelDatURL.path),
           let raw = try? Data(contentsOf: levelDatURL),
           let root = try? NBTParser.parse(raw),
           let dataTag = root["Data"]
        {
            if let name = dataTag["LevelName"]?.stringValue, !name.isEmpty {
                worldName = name
            }
            if seed == nil {
                seed = dataTag["WorldGenSettings"]?["seed"]?.int64Value
                    ?? dataTag["RandomSeed"]?.int64Value
            }
            if let sx = dataTag["SpawnX"]?.int32Value { spawnX = sx }
            if let sy = dataTag["SpawnY"]?.int32Value { spawnY = sy }
            if let sz = dataTag["SpawnZ"]?.int32Value { spawnZ = sz }
        }

        return WorldMetadata(
            worldPath: worldURL.path,
            worldName: worldName,
            seed: seed,
            spawnX: spawnX,
            spawnY: spawnY,
            spawnZ: spawnZ
        )
    }
}
