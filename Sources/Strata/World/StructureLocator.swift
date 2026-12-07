import Foundation

public struct LocatedStructure: Identifiable, Hashable, Sendable {
    public let category: StructureCategory
    public let x: Int
    public let z: Int
    public let distance: Double
    public let compassDirection: CompassDirection

    public var id: String { "\(category.rawValue):\(x):\(z)" }

    public init(
        category: StructureCategory,
        x: Int,
        z: Int,
        distance: Double,
        compassDirection: CompassDirection
    ) {
        self.category = category
        self.x = x
        self.z = z
        self.distance = distance
        self.compassDirection = compassDirection
    }
}

public enum CompassDirection: String, Sendable {
    case north = "N"
    case northEast = "NE"
    case east = "E"
    case southEast = "SE"
    case south = "S"
    case southWest = "SW"
    case west = "W"
    case northWest = "NW"

    public var localizedLabel: String {
        switch self {
        case .north: return String(localized: "N")
        case .northEast: return String(localized: "NE")
        case .east: return String(localized: "E")
        case .southEast: return String(localized: "SE")
        case .south: return String(localized: "S")
        case .southWest: return String(localized: "SW")
        case .west: return String(localized: "W")
        case .northWest: return String(localized: "NW")
        }
    }

    /// Computes compass bearing from `(originX, originZ)` to `(targetX, targetZ)` in Minecraft coordinates (+X east, +Z south).
    public static func from(dx: Double, dz: Double) -> CompassDirection {
        // Angle in degrees where 0 = North (-Z), 90 = East (+X), 180 = South (+Z), 270 = West (-X)
        let rad = atan2(dx, -dz)
        var deg = rad * 180.0 / .pi
        if deg < 0 { deg += 360.0 }
        switch deg {
        case 337.5..<360, 0..<22.5: return .north
        case 22.5..<67.5: return .northEast
        case 67.5..<112.5: return .east
        case 112.5..<157.5: return .southEast
        case 157.5..<202.5: return .south
        case 202.5..<247.5: return .southWest
        case 247.5..<292.5: return .west
        default: return .northWest
        }
    }
}

/// Java's 48-bit Linear Congruential Generator matching `java.util.Random` used by Minecraft structure placement.
public struct JavaRandom: Sendable {
    private static let multiplier: UInt64 = 0x5DEECE66D
    private static let addend: UInt64 = 0xB
    private static let mask: UInt64 = (1 << 48) - 1

    private var state: UInt64

    public init(seed: Int64) {
        self.state = (UInt64(bitPattern: seed) ^ Self.multiplier) & Self.mask
    }

    public mutating func setRegionSeed(worldSeed: Int64, regX: Int, regZ: Int, salt: Int64) {
        let rx = Int64(regX) &* 341_873_128_712
        let rz = Int64(regZ) &* 132_897_987_541
        let combined = rx &+ rz &+ worldSeed &+ salt
        self.state = (UInt64(bitPattern: combined) ^ Self.multiplier) & Self.mask
    }

    private mutating func next(_ bits: Int) -> UInt32 {
        state = (state &* Self.multiplier &+ Self.addend) & Self.mask
        return UInt32(state >> (48 - bits))
    }

    public mutating func nextInt(_ bound: Int) -> Int {
        precondition(bound > 0)
        let ubound = UInt32(bound)
        if (ubound & (ubound &- 1)) == 0 {
            return Int((UInt64(ubound) &* UInt64(next(31))) >> 31)
        }
        while true {
            let bits = next(31)
            let val = bits % ubound
            if Int32(bitPattern: bits &- val &+ (ubound &- 1)) >= 0 {
                return Int(val)
            }
        }
    }

    public mutating func nextDouble() -> Double {
        let hi = UInt64(next(26)) << 27
        let lo = UInt64(next(27))
        return Double(hi + lo) / Double(UInt64(1) << 53)
    }
}

public enum StructureLocator {
    private struct GridConfig {
        let spacing: Int
        let separation: Int
        let salt: Int64
        let triangular: Bool
    }

    private static func gridConfig(for category: StructureCategory) -> GridConfig? {
        switch category {
        case .village:
            return GridConfig(spacing: 34, separation: 8, salt: 10_387_312, triangular: false)
        case .ruinedPortal:
            return GridConfig(spacing: 40, separation: 15, salt: 34_222_645, triangular: false)
        case .pillagerOutpost:
            return GridConfig(spacing: 32, separation: 8, salt: 165_745_296, triangular: false)
        case .oceanMonument:
            return GridConfig(spacing: 32, separation: 5, salt: 10_387_313, triangular: true)
        case .ancientCity:
            return GridConfig(spacing: 24, separation: 8, salt: 20_083_232, triangular: false)
        case .temple:
            return GridConfig(spacing: 32, separation: 8, salt: 14_357_617, triangular: false)
        case .netherFortress, .bastionRemnant:
            return GridConfig(spacing: 27, separation: 4, salt: 30_084_232, triangular: false)
        case .stronghold:
            return nil
        }
    }

    public static func nearestStructures(
        seed: Int64,
        dimension: Dimension,
        originX: Double,
        originZ: Double,
        enabledCategories: Set<StructureCategory>
    ) -> [LocatedStructure] {
        let biomeGen = SeedBiomeGenerator(seed: seed)
        let categories = StructureCategory.categories(for: dimension).filter { enabledCategories.contains($0) }
        var results: [LocatedStructure] = []
        results.reserveCapacity(categories.count)

        for category in categories {
            if let found = nearest(
                category: category,
                seed: seed,
                dimension: dimension,
                originX: originX,
                originZ: originZ,
                biomeGen: biomeGen
            ) {
                results.append(found)
            }
        }

        return results.sorted { $0.distance < $1.distance }
    }

    public static func nearest(
        category: StructureCategory,
        seed: Int64,
        dimension: Dimension,
        originX: Double,
        originZ: Double,
        biomeGen: SeedBiomeGenerator? = nil
    ) -> LocatedStructure? {
        if category == .stronghold {
            guard dimension == .overworld else { return nil }
            return nearestStronghold(seed: seed, originX: originX, originZ: originZ)
        }

        guard let config = gridConfig(for: category) else { return nil }
        let gen = biomeGen ?? SeedBiomeGenerator(seed: seed)
        let spacingBlocks = Double(config.spacing * 16)
        let centerRegX = Int(floor(originX / spacingBlocks))
        let centerRegZ = Int(floor(originZ / spacingBlocks))
        let spread = config.spacing - config.separation

        var best: LocatedStructure?
        var bestDistSq = Double.infinity

        for radius in 0...10 {
            if best != nil {
                let minPossible = max(0.0, (Double(radius) - 1.5) * spacingBlocks)
                if minPossible * minPossible > bestDistSq {
                    break
                }
            }

            for dz in -radius...radius {
                for dx in -radius...radius {
                    if radius > 0 && abs(dx) != radius && abs(dz) != radius {
                        continue
                    }
                    let rx = centerRegX + dx
                    let rz = centerRegZ + dz
                    var rng = JavaRandom(seed: 0)
                    rng.setRegionSeed(worldSeed: seed, regX: rx, regZ: rz, salt: config.salt)

                    let offsetX: Int
                    let offsetZ: Int
                    if config.triangular {
                        offsetX = (rng.nextInt(spread) + rng.nextInt(spread)) / 2
                        offsetZ = (rng.nextInt(spread) + rng.nextInt(spread)) / 2
                    } else {
                        offsetX = rng.nextInt(spread)
                        offsetZ = rng.nextInt(spread)
                    }

                    // Nether complex shares one grid: 2/5 Fortress, 3/5 Bastion
                    if category == .netherFortress || category == .bastionRemnant {
                        let isFortress = rng.nextInt(5) < 2
                        if category == .netherFortress && !isFortress { continue }
                        if category == .bastionRemnant && isFortress { continue }
                    }

                    let chunkX = rx * config.spacing + offsetX
                    let chunkZ = rz * config.spacing + offsetZ
                    let blockX = chunkX * 16 + 8
                    let blockZ = chunkZ * 16 + 8

                    guard isViableBiome(category: category, blockX: blockX, blockZ: blockZ, dimension: dimension, gen: gen) else {
                        continue
                    }

                    let ddx = Double(blockX) - originX
                    let ddz = Double(blockZ) - originZ
                    let distSq = ddx * ddx + ddz * ddz
                    if distSq < bestDistSq {
                        bestDistSq = distSq
                        best = LocatedStructure(
                            category: category,
                            x: blockX,
                            z: blockZ,
                            distance: sqrt(distSq),
                            compassDirection: CompassDirection.from(dx: ddx, dz: ddz)
                        )
                    }
                }
            }
        }

        return best
    }

    private static func isViableBiome(
        category: StructureCategory,
        blockX: Int,
        blockZ: Int,
        dimension: Dimension,
        gen: SeedBiomeGenerator
    ) -> Bool {
        let biome = gen.biome(atBlockX: blockX, z: blockZ, dimension: dimension)
        switch category {
        case .village:
            return biome == .plains || biome == .desert || biome == .savanna || biome == .taiga || biome == .snowyPlains
        case .pillagerOutpost:
            return biome.isLand && biome != .jungle && biome != .badlands
        case .oceanMonument:
            return biome == .deepOcean || biome == .ocean
        case .ancientCity:
            return biome == .mountains || biome == .taiga || biome == .snowyPlains
        case .temple:
            return biome == .desert || biome == .jungle
        case .ruinedPortal:
            return true
        case .netherFortress:
            return true
        case .bastionRemnant:
            return biome != .basaltDeltas
        case .stronghold:
            return true
        }
    }

    /// Computes Minecraft Java Edition's 128 concentric stronghold rings and returns the nearest one.
    private static func nearestStronghold(seed: Int64, originX: Double, originZ: Double) -> LocatedStructure? {
        var rng = JavaRandom(seed: seed)
        var angle = rng.nextDouble() * .pi * 2.0
        var ring = 0
        var countInRing = 3
        var placedInRing = 0
        let totalStrongholds = 128
        let spread = 3
        let distance = 32.0

        var best: LocatedStructure?
        var bestDistSq = Double.infinity

        for i in 0..<totalStrongholds {
            let rChunks = (4.0 * distance + distance * Double(ring) * 6.0)
                + (rng.nextDouble() - 0.5) * distance * 2.5
            let chunkX = Int(round(cos(angle) * rChunks))
            let chunkZ = Int(round(sin(angle) * rChunks))
            let blockX = chunkX * 16 + 8
            let blockZ = chunkZ * 16 + 8

            let dx = Double(blockX) - originX
            let dz = Double(blockZ) - originZ
            let distSq = dx * dx + dz * dz
            if distSq < bestDistSq {
                bestDistSq = distSq
                best = LocatedStructure(
                    category: .stronghold,
                    x: blockX,
                    z: blockZ,
                    distance: sqrt(distSq),
                    compassDirection: CompassDirection.from(dx: dx, dz: dz)
                )
            }

            angle += (.pi * 2.0) / Double(countInRing)
            placedInRing += 1
            if placedInRing == countInRing {
                ring += 1
                placedInRing = 0
                countInRing += 2 * countInRing / (ring + 1)
                countInRing = min(countInRing, totalStrongholds - (i + 1))
                angle += rng.nextDouble() * .pi * 2.0
            }
            _ = spread
        }

        return best
    }
}
