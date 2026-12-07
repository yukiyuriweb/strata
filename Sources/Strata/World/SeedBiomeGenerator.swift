import CoreGraphics
import Foundation

public enum PredictedBiome: Sendable {
    // Overworld
    case deepOcean
    case ocean
    case beach
    case plains
    case forest
    case taiga
    case desert
    case savanna
    case jungle
    case snowyPlains
    case mountains
    case badlands
    // Nether
    case netherWastes
    case crimsonForest
    case warpedForest
    case soulSandValley
    case basaltDeltas
    // End
    case endHighlands
    case endVoid

    public var rgba: (UInt8, UInt8, UInt8) {
        switch self {
        case .deepOcean: return (24, 52, 108)
        case .ocean: return (42, 84, 152)
        case .beach: return (210, 198, 146)
        case .plains: return (122, 168, 82)
        case .forest: return (76, 128, 62)
        case .taiga: return (66, 104, 84)
        case .desert: return (216, 196, 134)
        case .savanna: return (168, 162, 88)
        case .jungle: return (62, 136, 48)
        case .snowyPlains: return (216, 228, 236)
        case .mountains: return (130, 134, 140)
        case .badlands: return (188, 104, 62)
        case .netherWastes: return (120, 48, 46)
        case .crimsonForest: return (150, 42, 62)
        case .warpedForest: return (36, 126, 118)
        case .soulSandValley: return (84, 66, 56)
        case .basaltDeltas: return (72, 72, 80)
        case .endHighlands: return (204, 206, 146)
        case .endVoid: return (22, 16, 34)
        }
    }

    public var isOcean: Bool {
        self == .ocean || self == .deepOcean
    }

    public var isLand: Bool {
        !isOcean && self != .endVoid
    }
}

/// Deterministic, seed-driven multi-noise biome predictor modeled after Minecraft 1.18+ climate parameters.
public struct SeedBiomeGenerator: Sendable {
    public let seed: Int64

    private let contSeed: UInt64
    private let tempSeed: UInt64
    private let humidSeed: UInt64
    private let ridgeSeed: UInt64

    public init(seed: Int64) {
        self.seed = seed
        let base = UInt64(bitPattern: seed)
        self.contSeed = Self.mix64(base ^ 0x9E37_79B9_7F4A_7C15)
        self.tempSeed = Self.mix64(base ^ 0xBF58_476D_1CE4_E5B9)
        self.humidSeed = Self.mix64(base ^ 0x94D0_49BB_1331_11EB)
        self.ridgeSeed = Self.mix64(base ^ 0xD6E8_FEB8_6659_FD93)
    }

    public func biome(atBlockX x: Int, z: Int, dimension: Dimension) -> PredictedBiome {
        let fx = Double(x)
        let fz = Double(z)

        switch dimension {
        case .overworld:
            let cont = fbm2D(x: fx * 0.00055, z: fz * 0.00055, seed: contSeed, octaves: 4)
            if cont < -0.26 { return .deepOcean }
            if cont < -0.08 { return .ocean }
            if cont < -0.02 { return .beach }

            let temp = fbm2D(x: fx * 0.00045, z: fz * 0.00045, seed: tempSeed, octaves: 3)
            let humid = fbm2D(x: fx * 0.00045, z: fz * 0.00045, seed: humidSeed, octaves: 3)
            let ridge = fbm2D(x: fx * 0.00085, z: fz * 0.00085, seed: ridgeSeed, octaves: 3)

            if cont > 0.34 || ridge > 0.42 {
                return .mountains
            }
            if temp < -0.28 {
                return humid > 0.05 ? .taiga : .snowyPlains
            }
            if temp > 0.28 {
                if humid < -0.22 { return .desert }
                if humid < 0.06 { return cont > 0.16 ? .badlands : .savanna }
                return .jungle
            }
            if humid > 0.14 {
                return .forest
            }
            return .plains

        case .nether:
            let temp = fbm2D(x: fx * 0.0014, z: fz * 0.0014, seed: tempSeed, octaves: 3)
            let humid = fbm2D(x: fx * 0.0014, z: fz * 0.0014, seed: humidSeed, octaves: 3)
            if temp < -0.22 && humid < 0.0 { return .soulSandValley }
            if temp > 0.24 && humid < 0.0 { return .basaltDeltas }
            if humid > 0.22 { return temp > 0 ? .crimsonForest : .warpedForest }
            return .netherWastes

        case .end:
            let distSq = fx * fx + fz * fz
            if distSq < 180.0 * 180.0 {
                return .endHighlands
            }
            if distSq < 960.0 * 960.0 {
                return .endVoid
            }
            let island = fbm2D(x: fx * 0.0032, z: fz * 0.0032, seed: contSeed, octaves: 3)
            return island > 0.08 ? .endHighlands : .endVoid
        }
    }

    /// Estimates terrain surface elevation (Y) for unexplored areas with multi-scale hills, ridges, and valleys.
    public func predictedHeight(atBlockX x: Int, z: Int, dimension: Dimension) -> Int {
        let elev = continuousElevation(atBlockX: x, z: z, dimension: dimension)
        switch dimension {
        case .overworld:
            if elev <= 62.0 { return 62 }
            return min(240, max(62, Int(elev.rounded())))
        case .nether:
            return min(120, max(31, Int(elev.rounded())))
        case .end:
            if biome(atBlockX: x, z: z, dimension: .end) == .endVoid { return 0 }
            return min(96, max(44, Int(elev.rounded())))
        }
    }

    /// Renders a `tileWorldSize x tileWorldSize` world-block area as a 128x128 shaded predicted biome & bathymetry tile.
    public func renderBiomeTile(
        coord: RegionCoord,
        dimension: Dimension,
        tileWorldSize: Int = RegionSurface.size
    ) -> CGImage? {
        let tilePixels = 128
        let blocksPerPixel = max(1, tileWorldSize / tilePixels)
        let originX = coord.rx * tileWorldSize
        let originZ = coord.rz * tileWorldSize

        // Precompute heights (including ocean bathymetry) for northwest relief shading
        var heights = [Double](repeating: 0, count: tilePixels * tilePixels)
        for pz in 0..<tilePixels {
            let wz = originZ + pz * blocksPerPixel + blocksPerPixel / 2
            let row = pz * tilePixels
            for px in 0..<tilePixels {
                let wx = originX + px * blocksPerPixel + blocksPerPixel / 2
                heights[row + px] = continuousElevation(atBlockX: wx, z: wz, dimension: dimension)
            }
        }

        var pixels = [UInt8](repeating: 0, count: tilePixels * tilePixels * 4)
        for pz in 0..<tilePixels {
            let wz = originZ + pz * blocksPerPixel + blocksPerPixel / 2
            let row = pz * tilePixels
            for px in 0..<tilePixels {
                let wx = originX + px * blocksPerPixel + blocksPerPixel / 2
                let idx = row + px
                let b = biome(atBlockX: wx, z: wz, dimension: dimension)
                let h = heights[idx]
                let (br, bg, bb) = elevationTintedColor(biome: b, elevation: h, dimension: dimension)

                // Strong northwest hillshade so hills, ridges, and valleys read clearly in 2D
                let hN = pz > 0 ? heights[idx - tilePixels] : h
                let hW = px > 0 ? heights[idx - 1] : h
                let slope = (h - hN) + (h - hW)
                var shade = 1.0 + max(-0.38, min(0.38, slope * 0.09))

                if dimension == .overworld && h < 62.0 {
                    let depthFactor = max(0.58, min(1.15, 0.65 + (h - 20.0) / 80.0))
                    shade *= depthFactor
                }

                // Contour lines every 12 blocks of elevation
                let band = Int(floor(h / 12.0))
                let bandN = pz > 0 ? Int(floor(hN / 12.0)) : band
                let bandW = px > 0 ? Int(floor(hW / 12.0)) : band
                if band != bandN || band != bandW {
                    shade *= 0.88
                }

                let out = idx * 4
                pixels[out] = UInt8(max(0, min(255, Double(br) * shade)))
                pixels[out + 1] = UInt8(max(0, min(255, Double(bg) * shade)))
                pixels[out + 2] = UInt8(max(0, min(255, Double(bb) * shade)))
                pixels[out + 3] = 255
            }
        }

        let data = Data(pixels)
        guard let provider = CGDataProvider(data: data as CFData),
              let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)
        else { return nil }

        return CGImage(
            width: tilePixels,
            height: tilePixels,
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            bytesPerRow: tilePixels * 4,
            space: colorSpace,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
            provider: provider,
            decode: nil,
            shouldInterpolate: true,
            intent: .defaultIntent
        )
    }

    public func elevationTintedColor(biome: PredictedBiome, elevation: Double, dimension: Dimension) -> (UInt8, UInt8, UInt8) {
        if dimension == .overworld {
            if elevation < 62.0 {
                return elevation < 42.0 ? PredictedBiome.deepOcean.rgba : PredictedBiome.ocean.rgba
            }
            if elevation < 64.0 && biome != .mountains && biome != .snowyPlains {
                return PredictedBiome.beach.rgba
            }
            if elevation > 124.0 {
                return (236, 242, 248) // Snow-capped peaks
            }
            if elevation > 102.0 {
                return (132, 136, 142) // Exposed mountain rock
            }
        }
        return biome.rgba
    }

    private func continuousElevation(atBlockX x: Int, z: Int, dimension: Dimension) -> Double {
        let fx = Double(x)
        let fz = Double(z)
        switch dimension {
        case .overworld:
            let cont = fbm2D(x: fx * 0.0009, z: fz * 0.0009, seed: contSeed, octaves: 4)
            let hills = fbm2D(x: fx * 0.0065, z: fz * 0.0065, seed: ridgeSeed, octaves: 4)
            let detail = fbm2D(x: fx * 0.022, z: fz * 0.022, seed: humidSeed, octaves: 2)

            // Sharp mountain ridges using ridged multifractal (1 - |noise|)^2
            let rawRidge = fbm2D(x: fx * 0.0045, z: fz * 0.0045, seed: ridgeSeed ^ 0x5555_AAAA, octaves: 3)
            let ridged = pow(max(0.0, 1.0 - abs(rawRidge) * 1.8), 2.0)

            // River valley carving
            let riverNoise = abs(fbm2D(x: fx * 0.0022, z: fz * 0.0022, seed: tempSeed ^ 0x3333_CCCC, octaves: 3))
            let riverCarve = riverNoise < 0.055 ? (1.0 - riverNoise / 0.055) * 24.0 : 0.0

            if cont < -0.14 {
                // Ocean basin with underwater seamounts and trenches (Y ~ 20..61)
                return max(16.0, 61.0 + (cont + 0.14) * 85.0 + hills * 14.0 + detail * 4.0)
            }

            let landFactor = min(1.0, (cont + 0.14) * 2.4)
            let baseLand = 63.0 + landFactor * 26.0
            let hillRelief = hills * (16.0 + landFactor * 18.0)
            let peakRelief = ridged * landFactor * 68.0
            let localBump = detail * 6.0

            return max(52.0, baseLand + hillRelief + peakRelief + localBump - riverCarve)

        case .nether:
            let broad = fbm2D(x: fx * 0.005, z: fz * 0.005, seed: ridgeSeed, octaves: 4)
            let crags = fbm2D(x: fx * 0.02, z: fz * 0.02, seed: humidSeed, octaves: 2)
            return 60.0 + broad * 42.0 + crags * 10.0

        case .end:
            let island = fbm2D(x: fx * 0.006, z: fz * 0.006, seed: contSeed, octaves: 3)
            let crag = fbm2D(x: fx * 0.022, z: fz * 0.022, seed: ridgeSeed, octaves: 2)
            return 56.0 + island * 26.0 + crag * 6.0
        }
    }

    // MARK: - Fast deterministic 2D value/gradient noise

    private func fbm2D(x: Double, z: Double, seed: UInt64, octaves: Int) -> Double {
        var total = 0.0
        var amplitude = 0.55
        var frequency = 1.0
        var norm = 0.0
        for i in 0..<octaves {
            total += valueNoise2D(x: x * frequency, z: z * frequency, seed: seed &+ UInt64(i) &* 0x9E37_79B9) * amplitude
            norm += amplitude
            amplitude *= 0.5
            frequency *= 2.02
        }
        return (total / norm) * 2.0 - 1.0
    }

    private func valueNoise2D(x: Double, z: Double, seed: UInt64) -> Double {
        let xi = Int64(floor(x))
        let zi = Int64(floor(z))
        let xf = x - Double(xi)
        let zf = z - Double(zi)

        let u = xf * xf * (3.0 - 2.0 * xf)
        let v = zf * zf * (3.0 - 2.0 * zf)

        let aa = hash01(xi, zi, seed)
        let ba = hash01(xi &+ 1, zi, seed)
        let ab = hash01(xi, zi &+ 1, seed)
        let bb = hash01(xi &+ 1, zi &+ 1, seed)

        let x1 = aa + (ba - aa) * u
        let x2 = ab + (bb - ab) * u
        return x1 + (x2 - x1) * v
    }

    private func hash01(_ x: Int64, _ z: Int64, _ seed: UInt64) -> Double {
        var h = seed
        h ^= UInt64(bitPattern: x) &* 0x9E37_79B9_7F4A_7C15
        h ^= UInt64(bitPattern: z) &* 0xBF58_476D_1CE4_E5B9
        h = Self.mix64(h)
        return Double(h >> 11) * (1.0 / Double(UInt64(1) << 53))
    }

    private static func mix64(_ z: UInt64) -> UInt64 {
        var x = z
        x = (x ^ (x >> 30)) &* 0xBF58_476D_1CE4_E5B9
        x = (x ^ (x >> 27)) &* 0x94D0_49BB_1331_11EB
        return x ^ (x >> 31)
    }
}

public actor BiomeTileCache {
    private struct Key: Hashable {
        let seed: Int64
        let dimension: Dimension
        let tileWorldSize: Int
        let coord: RegionCoord
    }

    private var cache: [Key: CGImage] = [:]
    private let maxEntries = 512

    public init() {}

    public func tiles(
        seed: Int64,
        dimension: Dimension,
        coords: [RegionCoord],
        tileWorldSize: Int = RegionSurface.size
    ) async -> [RegionCoord: CGImage] {
        var result: [RegionCoord: CGImage] = [:]
        var missing: [RegionCoord] = []

        for coord in coords {
            let key = Key(seed: seed, dimension: dimension, tileWorldSize: tileWorldSize, coord: coord)
            if let existing = cache[key] {
                result[coord] = existing
            } else {
                missing.append(coord)
            }
        }

        if !missing.isEmpty {
            let generator = SeedBiomeGenerator(seed: seed)
            let generated: [(RegionCoord, CGImage)] = await withTaskGroup(of: (RegionCoord, CGImage)?.self) { group in
                for coord in missing {
                    group.addTask {
                        guard let img = generator.renderBiomeTile(
                            coord: coord,
                            dimension: dimension,
                            tileWorldSize: tileWorldSize
                        ) else { return nil }
                        return (coord, img)
                    }
                }
                var list: [(RegionCoord, CGImage)] = []
                for await pair in group {
                    if let pair { list.append(pair) }
                }
                return list
            }

            if cache.count + generated.count > maxEntries {
                cache.removeAll(keepingCapacity: true)
            }
            for (coord, img) in generated {
                cache[Key(seed: seed, dimension: dimension, tileWorldSize: tileWorldSize, coord: coord)] = img
                result[coord] = img
            }
        }

        return result
    }
}
