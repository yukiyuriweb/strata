import CoreGraphics
import Foundation

public enum MapViewMode: String, CaseIterable, Identifiable, Sendable {
    case topDown2D
    case isometric25D

    public var id: String { rawValue }
}

public enum IsometricRotation: Int, CaseIterable, Identifiable, Sendable {
    case northEast = 0
    case southEast = 1
    case southWest = 2
    case northWest = 3

    public var id: Int { rawValue }

    public var nextClockwise: IsometricRotation {
        IsometricRotation(rawValue: (rawValue + 1) & 3) ?? .northEast
    }

    public var nextCounterClockwise: IsometricRotation {
        IsometricRotation(rawValue: (rawValue + 3) & 3) ?? .northEast
    }

    public var shortLabel: String {
        switch self {
        case .northEast: return String(localized: "NE")
        case .southEast: return String(localized: "SE")
        case .southWest: return String(localized: "SW")
        case .northWest: return String(localized: "NW")
        }
    }

    /// Rotates relative world offset `(dx, dz)` by 90-degree increments.
    public func rotate(dx: Double, dz: Double) -> (rx: Double, rz: Double) {
        switch self {
        case .northEast: return (dx, dz)
        case .southEast: return (dz, -dx)
        case .southWest: return (-dx, -dz)
        case .northWest: return (-dz, dx)
        }
    }

    /// Inverse rotation from rotated plane `(rx, rz)` back to world offset `(dx, dz)`.
    public func unrotate(rx: Double, rz: Double) -> (dx: Double, dz: Double) {
        switch self {
        case .northEast: return (rx, rz)
        case .southEast: return (-rz, rx)
        case .southWest: return (-rx, -rz)
        case .northWest: return (rz, -rx)
        }
    }
}

public struct IsometricProjection: Sendable {
    public let cameraX: Double
    public let cameraZ: Double
    public let baseY: Double
    public let rotation: IsometricRotation
    public let tileWidth: Double
    public let tileHeight: Double
    public let heightScale: Double
    public let centerX: Double
    public let centerY: Double

    public init(
        cameraX: Double,
        cameraZ: Double,
        baseY: Double = 64.0,
        zoom: Double,
        rotation: IsometricRotation,
        viewportSize: CGSize
    ) {
        self.cameraX = cameraX
        self.cameraZ = cameraZ
        self.baseY = baseY
        self.rotation = rotation
        self.tileWidth = zoom * 0.85
        self.tileHeight = zoom * 0.425
        self.heightScale = zoom * 1.35
        self.centerX = viewportSize.width * 0.5
        self.centerY = viewportSize.height * 0.5
    }

    /// Projects world `(x, y, z)` to screen coordinates:
    /// `screenX = centerX + (rx - rz) * tileWidth`
    /// `screenY = centerY + (rx + rz) * tileHeight - (y - baseY) * heightScale`
    public func project(x: Double, y: Double, z: Double) -> CGPoint {
        let (rx, rz) = rotation.rotate(dx: x - cameraX, dz: z - cameraZ)
        let sx = centerX + (rx - rz) * tileWidth
        let sy = centerY + (rx + rz) * tileHeight - (y - baseY) * heightScale
        return CGPoint(x: sx, y: sy)
    }

    /// Converts screen drag delta `(dsx, dsy)` on the horizontal ground plane into world `(dWorldX, dWorldZ)`.
    public func screenDeltaToWorld(dsx: Double, dsy: Double) -> (dx: Double, dz: Double) {
        let drxMinusRz = dsx / max(tileWidth, 0.001)
        let drxPlusRz = dsy / max(tileHeight, 0.001)
        let drx = 0.5 * (drxMinusRz + drxPlusRz)
        let drz = 0.5 * (drxPlusRz - drxMinusRz)
        return rotation.unrotate(rx: drx, rz: drz)
    }
}

/// Fast painter's-algorithm 2.5D isometric terrain renderer with 3-face shading (100% top / 80% left / 65% right)
/// and Y-level slicing.
public enum IsometricRenderer {
    public struct RenderInput: Sendable {
        public let viewportSize: CGSize
        public let cameraX: Double
        public let cameraZ: Double
        public let zoom: Double
        public let rotation: IsometricRotation
        public let maxY: Int
        public let dimension: Dimension
        public let seed: Int64?
        public let regions: [RegionCoord: RenderedRegion]
    }

    public static func render(input: RenderInput) -> CGImage? {
        let width = Int(max(1, input.viewportSize.width.rounded()))
        let height = Int(max(1, input.viewportSize.height.rounded()))
        guard width > 0, height > 0 else { return nil }

        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(
                  data: nil,
                  width: width,
                  height: height,
                  bitsPerComponent: 8,
                  bytesPerRow: width * 4,
                  space: colorSpace,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              )
        else { return nil }

        // Flip to top-left origin so coordinates match SwiftUI Canvas
        ctx.translateBy(x: 0, y: CGFloat(height))
        ctx.scaleBy(x: 1, y: -1)
        ctx.setAllowsAntialiasing(false)

        // Background
        let bg: (CGFloat, CGFloat, CGFloat) = switch input.dimension {
        case .overworld: (0.07, 0.10, 0.14)
        case .nether: (0.15, 0.06, 0.06)
        case .end: (0.08, 0.06, 0.13)
        }
        ctx.setFillColor(red: bg.0, green: bg.1, blue: bg.2, alpha: 1.0)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))

        let projection = IsometricProjection(
            cameraX: input.cameraX,
            cameraZ: input.cameraZ,
            baseY: Double(min(64, input.maxY)),
            zoom: input.zoom,
            rotation: input.rotation,
            viewportSize: CGSize(width: width, height: height)
        )

        // Adaptive LOD step so frame time stays fast across all zoom levels
        let blockStep: Int
        if input.zoom >= 5.0 {
            blockStep = 1
        } else if input.zoom >= 2.2 {
            blockStep = 2
        } else if input.zoom >= 1.0 {
            blockStep = 4
        } else if input.zoom >= 0.45 {
            blockStep = 8
        } else {
            blockStep = 16
        }

        let stepD = Double(blockStep)
        let halfTileW = projection.tileWidth * stepD
        let halfTileH = projection.tileHeight * stepD

        // Determine rotated grid bounds covering the viewport
        let diagBlocks = Int(ceil(hypot(Double(width), Double(height)) / max(projection.tileHeight * 2.0, 0.2)))
        let maxGrid = min(56, max(16, diagBlocks / max(blockStep, 1)))
        let floorY = input.dimension == .overworld ? -64 : 0
        let biomeGen = input.seed.map { SeedBiomeGenerator(seed: $0) }

        let baseCamX = floor(input.cameraX / stepD) * stepD
        let baseCamZ = floor(input.cameraZ / stepD) * stepD

        // Painter's algorithm: iterate in ascending (rx + rz) order from back to front
        for sum in (-maxGrid * 2)...(maxGrid * 2) {
            let minGX = max(-maxGrid, sum - maxGrid)
            let maxGX = min(maxGrid, sum + maxGrid)
            if minGX > maxGX { continue }

            for gx in minGX...maxGX {
                let gz = sum - gx
                let relRX = Double(gx) * stepD
                let relRZ = Double(gz) * stepD
                let (dx, dz) = input.rotation.unrotate(rx: relRX, rz: relRZ)
                let wx = Int(baseCamX + dx)
                let wz = Int(baseCamZ + dz)

                guard let sample = sampleColumn(
                    wx: wx,
                    wz: wz,
                    maxY: input.maxY,
                    floorY: floorY,
                    dimension: input.dimension,
                    regions: input.regions,
                    biomeGen: biomeGen
                ) else { continue }

                let topCenter = projection.project(x: Double(wx), y: Double(sample.y), z: Double(wz))
                let columnDepthBlocks = max(1.0, Double(sample.y - sample.baseY))
                let wallPx = max(2.0, min(Double(height), columnDepthBlocks * projection.heightScale))

                // Quick viewport culling
                if topCenter.x + halfTileW < 0 || topCenter.x - halfTileW > Double(width) { continue }
                if topCenter.y - halfTileH > Double(height) || topCenter.y + halfTileH + wallPx < 0 { continue }

                let topPt = CGPoint(x: topCenter.x, y: topCenter.y - halfTileH)
                let rightPt = CGPoint(x: topCenter.x + halfTileW, y: topCenter.y)
                let bottomPt = CGPoint(x: topCenter.x, y: topCenter.y + halfTileH)
                let leftPt = CGPoint(x: topCenter.x - halfTileW, y: topCenter.y)

                let rightLow = CGPoint(x: rightPt.x, y: rightPt.y + wallPx)
                let bottomLow = CGPoint(x: bottomPt.x, y: bottomPt.y + wallPx)
                let leftLow = CGPoint(x: leftPt.x, y: leftPt.y + wallPx)

                // Subtle per-tile checker variance so flat surfaces (like oceans) show scale clearly when zooming
                let checker: CGFloat = ((gx &+ gz) & 1) == 0 ? 1.0 : 0.94
                let r = CGFloat(sample.r) / 255.0 * checker
                let g = CGFloat(sample.g) / 255.0 * checker
                let b = CGFloat(sample.b) / 255.0 * checker
                let alpha: CGFloat = sample.isExplored ? 1.0 : 0.78

                // Left face (80% brightness)
                ctx.setFillColor(red: r * 0.80, green: g * 0.80, blue: b * 0.80, alpha: alpha)
                ctx.beginPath()
                ctx.move(to: leftPt)
                ctx.addLine(to: bottomPt)
                ctx.addLine(to: bottomLow)
                ctx.addLine(to: leftLow)
                ctx.closePath()
                ctx.fillPath()

                // Right face (65% brightness)
                ctx.setFillColor(red: r * 0.65, green: g * 0.65, blue: b * 0.65, alpha: alpha)
                ctx.beginPath()
                ctx.move(to: bottomPt)
                ctx.addLine(to: rightPt)
                ctx.addLine(to: rightLow)
                ctx.addLine(to: bottomLow)
                ctx.closePath()
                ctx.fillPath()

                // Top face (100% brightness)
                ctx.setFillColor(red: r, green: g, blue: b, alpha: alpha)
                ctx.beginPath()
                ctx.move(to: topPt)
                ctx.addLine(to: rightPt)
                ctx.addLine(to: bottomPt)
                ctx.addLine(to: leftPt)
                ctx.closePath()
                ctx.fillPath()
            }
        }

        return ctx.makeImage()
    }

    private struct ColumnSample {
        let y: Int
        let baseY: Int
        let r: UInt8
        let g: UInt8
        let b: UInt8
        let isExplored: Bool
    }

    private static func sampleColumn(
        wx: Int,
        wz: Int,
        maxY: Int,
        floorY: Int,
        dimension: Dimension,
        regions: [RegionCoord: RenderedRegion],
        biomeGen: SeedBiomeGenerator?
    ) -> ColumnSample? {
        // 1. Prefer real explored Anvil block data when available
        let rx = wx >= 0 ? (wx >> 9) : ((wx + 1) / 512 - 1)
        let rz = wz >= 0 ? (wz >> 9) : ((wz + 1) / 512 - 1)
        if let region = regions[RegionCoord(rx: rx, rz: rz)] {
            let lx = wx - rx * 512
            let lz = wz - rz * 512
            let idx = lz * RegionSurface.size + lx
            let h = region.surface.heights[idx]
            let packed = region.surface.colors[idx]
            if h != Int16.min && packed != 0 {
                let clampedY = min(Int(h), maxY)
                guard clampedY >= floorY else { return nil }
                return ColumnSample(
                    y: clampedY,
                    baseY: max(floorY, clampedY - 24),
                    r: UInt8((packed >> 24) & 0xFF),
                    g: UInt8((packed >> 16) & 0xFF),
                    b: UInt8((packed >> 8) & 0xFF),
                    isExplored: true
                )
            }
        }

        // 2. Fall back to seed-predicted terrain relief with strata cross-section coloring when sliced
        guard let biomeGen else { return nil }
        let surfaceY = biomeGen.predictedHeight(atBlockX: wx, z: wz, dimension: dimension)
        if dimension == .end && surfaceY == 0 { return nil }
        guard maxY >= floorY else { return nil }

        let displayY = min(surfaceY, maxY)
        let baseY = max(floorY, displayY - 22)

        if maxY < surfaceY {
            // Sliced underground strata: dirt/stone/deepslate layers
            if displayY <= 0 {
                return ColumnSample(y: displayY, baseY: baseY, r: 74, g: 76, b: 84, isExplored: false)
            } else if surfaceY - displayY <= 4 {
                return ColumnSample(y: displayY, baseY: baseY, r: 134, g: 98, b: 70, isExplored: false)
            } else {
                return ColumnSample(y: displayY, baseY: baseY, r: 122, g: 124, b: 128, isExplored: false)
            }
        }

        let b = biomeGen.biome(atBlockX: wx, z: wz, dimension: dimension)
        let (r, g, bCol) = biomeGen.elevationTintedColor(
            biome: b,
            elevation: Double(surfaceY),
            dimension: dimension
        )
        return ColumnSample(y: displayY, baseY: baseY, r: r, g: g, b: bCol, isExplored: false)
    }
}
